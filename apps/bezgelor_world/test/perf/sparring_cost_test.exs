defmodule BezgelorWorld.Perf.SparringCostTest do
  @moduledoc """
  What the staged fights (`Zone.Sparring`, off by default, GitHub #1364) cost: how many creatures fight in each world,
  how many of them a player can stand among, and what they add to a zone's idle tick (one a second) and to a player's
  packets at the busiest place, Whitevale's prison riot (world 51). `bench/creature_tick/bench_tick.exs` with
  `BENCH_SPARRING=1` gives the times.
  """
  # async: false: the setting is the node's.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, Sparring}

  @moduletag timeout: 300_000

  # All the worlds that have any.
  @worlds [22, 51, 426, 990, 1061]
  @idle_ticks 60

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The fighter with the most others within `range` m, and how many they are.
  defp busiest(positions, range) do
    positions
    |> Enum.map(fn at -> {Enum.count(positions, &(distance(at, &1) <= range)), at} end)
    |> Enum.max()
  end

  test "about 180 creatures fight, and no player stands among more than 20 of them" do
    counts =
      for world <- @worlds do
        {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world)

        fighters =
          for {spawn, n} <- Enum.with_index(spawns), f = Sparring.spawn_fighter(spawn, n), do: f

        pairs = Sparring.pairs(fighters)
        spawn_ids = Map.new(Enum.with_index(spawns), fn {spawn, n} -> {n, spawn.creature_id} end)
        staged = for f <- fighters, is_map_key(pairs, f.guid), do: f.position
        ids = for f <- fighters, is_map_key(pairs, f.guid), do: Map.fetch!(spawn_ids, f.guid)
        assert staged != [], "nobody fights in world #{world}"
        {close, _at} = busiest(staged, 40.0)
        IO.puts("world #{world}: #{length(staged)} staged fighters, #{close} at most within 40 m")

        for {id, n} <- Enum.sort_by(Enum.frequencies(ids), &{-elem(&1, 1), elem(&1, 0)}),
            do: IO.puts("  #{n} x #{id} #{BezgelorData.Names.name(:creature, id)}")

        assert close <= 20
        length(staged)
      end

    assert Enum.sum(counts) in 140..230
  end

  test "at the busiest place they add little to an idle tick and at most 20 packets a second" do
    {_count, base} = Creatures.load_spawns(Creatures.new(51), [])
    Application.put_env(:bezgelor_world, :sparring, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :sparring, false) end)
    staged = Sparring.mark(base)

    fighters = for c <- Creatures.list(staged), Map.has_key?(c, :spar_partner), do: c
    {_close, at} = fighters |> Enum.map(& &1.entity.position) |> busiest(40.0)

    # The player sees all within the view range. A dead one, so that nothing starts a real fight.
    me = self()

    for c <- fighters, distance(c.entity.position, at) <= 200.0 do
      CreatureViewers.add(c.entity.guid, me)
      on_exit(fn -> CreatureViewers.remove(c.entity.guid, me) end)
    end

    player = %{
      position: at,
      hit_radius: 1.0,
      faction: 166,
      alive?: false,
      level: 50,
      connection: self(),
      stealthed?: false
    }

    run = fn cs ->
      start = System.monotonic_time(:millisecond)
      {:reductions, before} = Process.info(self(), :reductions)

      Enum.reduce(1..@idle_ticks, cs, fn n, cs ->
        {cs, _casts} =
          Creatures.tick(cs, %{1 => player}, start + n * 1_000, idle: true, mode: :relevant)

        cs
      end)

      {:reductions, spent} = Process.info(self(), :reductions)
      {div(spent - before, @idle_ticks), swings(0)}
    end

    {off, 0} = run.(base)
    {on, sent} = run.(staged)

    IO.puts(
      "idle tick of world 51 at the prison riot: #{off} reductions without, #{on} with the staged fights; " <>
        "#{Float.round(sent / @idle_ticks, 1)} spell packets a second to a player there"
    )

    assert sent > 0
    assert sent / @idle_ticks <= 20
    # (generous: some 13 fighters swing every 4 s there)
    assert on - off < 100_000
  end

  # The swings' packets this process was sent (start, go, finish), its others dropped.
  defp swings(n) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _data}}
      when opcode in [:server_spell_start, :server_spell_go, :server_spell_finish] ->
        swings(n + 1)

      {:"$gen_cast", {:send_packet, _opcode, _data}} ->
        swings(n)
    after
      0 -> n
    end
  end
end
