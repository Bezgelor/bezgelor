# Creature tick cost, walk against the culled tick (`Zone.Creatures.tick/4`), in one static zone with players placed
# among its creatures. Measures the tick alone: no instance process, no sockets.
#
#   cd apps/bezgelor_world && BENCH_WORLD=51 BENCH_PLAYERS=13 scripts/limited.sh mix run bench/creature_tick/bench_tick.exs
#
# Env: BENCH_WORLD (51), BENCH_PLAYERS (13), BENCH_TICKS (200; every 4th is an idle tick, as the zone runs it),
# BENCH_MODES ("walk,relevant"). Prints the median and 90th percentile of each mode's tick in ms, and the creature count.
# BENCH_SPARRING=1 has the staged fighters spar (Zone.Sparring), with the players where most of them stand, and prints how
# many there are and the packets sent.
# Both modes tick the same creatures from the same start; the states are not kept between runs.

alias BezgelorWorld.Zone.Creatures

world = String.to_integer(System.get_env("BENCH_WORLD", "51"))
n_players = String.to_integer(System.get_env("BENCH_PLAYERS", "13"))
ticks = String.to_integer(System.get_env("BENCH_TICKS", "200"))
modes = for m <- String.split(System.get_env("BENCH_MODES", "walk,relevant"), ","), do: String.to_atom(m)

for app <- [:bezgelor_core, :bezgelor_data, :bezgelor_world], {:ok, mods} = :application.get_key(app, :modules), m <- mods,
    do: Code.ensure_loaded(m)

base = Creatures.new(world)
{spawned, base} = Creatures.load_spawns(base, [])
sparring? = System.get_env("BENCH_SPARRING") == "1"
Application.put_env(:bezgelor_world, :sparring, sparring?)
base = if sparring?, do: BezgelorWorld.Zone.Sparring.mark(base), else: base
fighters = for c <- Map.values(base.creatures), Map.has_key?(c, :spar_partner), do: c
if sparring?, do: IO.puts("staged fighters #{length(fighters)}")
creatures = if fighters == [], do: Map.values(base.creatures), else: fighters
IO.puts("world #{world}: #{spawned} creatures spawned")

# Players where the creatures are: one per cell of 150 m that holds creatures, the most crowded first.
spots =
  creatures
  |> Enum.group_by(fn c -> {x, _y, z} = c.entity.position; {trunc(x / 150), trunc(z / 150)} end)
  |> Enum.sort_by(fn {cell, cs} -> {-length(cs), cell} end)
  |> Enum.take(n_players)
  |> Enum.map(fn {_cell, cs} -> cs |> Enum.min_by(& &1.entity.guid) |> then(& &1.entity.position) end)

players =
  for {pos, i} <- Enum.with_index(spots), into: %{} do
    {i, %{position: pos, hit_radius: 1.0, faction: 166, alive?: true, level: 15, connection: nil, stealthed?: false}}
  end

IO.puts("players #{map_size(players)}, creatures #{map_size(base.creatures)}")

# A connection that only counts what it is sent; every player is it.
counter = :counters.new(1, [])

sink =
  spawn(fn ->
    loop = fn loop ->
      receive do
        {:"$gen_cast", {:send_packet, _, _}} -> :counters.add(counter, 1, 1)
        _ -> :ok
      end

      loop.(loop)
    end

    loop.(loop)
  end)

for c <- fighters, do: BezgelorWorld.CreatureViewers.add(c.entity.guid, sink)

players =
  if sparring?, do: Map.new(players, fn {i, p} -> {i, %{p | connection: sink}} end), else: players

for mode <- modes do
  sent = :counters.get(counter, 1)
  # Warm up, then time the same number of ticks in the same clock steps.
  {_, _} = Creatures.tick(base, players, 0, idle: true, mode: mode)

  times =
    Enum.reduce(1..ticks, {base, []}, fn n, {cs, acc} ->
      now = n * 250
      t0 = System.monotonic_time(:microsecond)
      {cs, _casts} = Creatures.tick(cs, players, now, idle: rem(n, 4) == 0, mode: mode)
      {cs, [System.monotonic_time(:microsecond) - t0 | acc]}
    end)
    |> elem(1)
    |> Enum.sort()

  pct = fn p -> Enum.at(times, min(length(times) - 1, trunc(length(times) * p))) / 1000 end

  IO.puts(
    "#{mode}: median #{Float.round(pct.(0.5), 2)} ms, p90 #{Float.round(pct.(0.9), 2)} ms over #{ticks} ticks"
  )

  if sparring?,
    do:
      IO.puts(
        "#{mode}: #{Float.round((:counters.get(counter, 1) - sent) / (ticks / 4), 1)} packets a second to the one connection the players share"
      )
end
