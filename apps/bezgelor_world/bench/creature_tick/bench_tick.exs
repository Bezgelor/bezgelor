# Creature tick cost (`Zone.Creatures.tick/4`), in one static zone with players placed among its creatures. Measures the tick alone: no instance process, no sockets.
#
#   cd apps/bezgelor_world && BENCH_WORLD=51 BENCH_PLAYERS=13 scripts/limited.sh mix run bench/creature_tick/bench_tick.exs
#
# Env: BENCH_WORLD (51), BENCH_PLAYERS (13), BENCH_TICKS (200; every 4th is an idle tick, as the zone runs it).
# Prints the median and 90th percentile of the tick in ms, and the creature count.

alias BezgelorWorld.Zone.Creatures

world = String.to_integer(System.get_env("BENCH_WORLD", "51"))
n_players = String.to_integer(System.get_env("BENCH_PLAYERS", "13"))
ticks = String.to_integer(System.get_env("BENCH_TICKS", "200"))

for app <- [:bezgelor_core, :bezgelor_data, :bezgelor_world], {:ok, mods} = :application.get_key(app, :modules), m <- mods,
    do: Code.ensure_loaded(m)

base = Creatures.new(world)
{spawned, base} = Creatures.load_spawns(base, [])
creatures = Map.values(base.creatures)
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

# Warm up, then time the ticks in the zone's clock steps.
{_, _} = Creatures.tick(base, players, 0, idle: true)

times =
  Enum.reduce(1..ticks, {base, []}, fn n, {cs, acc} ->
    now = n * 250
    t0 = System.monotonic_time(:microsecond)
    {cs, _casts} = Creatures.tick(cs, players, now, idle: rem(n, 4) == 0)
    {cs, [System.monotonic_time(:microsecond) - t0 | acc]}
  end)
  |> elem(1)
  |> Enum.sort()

pct = fn p -> Enum.at(times, min(length(times) - 1, trunc(length(times) * p))) / 1000 end

IO.puts(
  "tick: median #{Float.round(pct.(0.5), 2)} ms, p90 #{Float.round(pct.(0.9), 2)} ms over #{ticks} ticks"
)
