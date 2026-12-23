defmodule BezgelorWorld.Zone.CreatureWanderBenchTest do
  @moduledoc """
  What walking creatures cost a zone's tick (#1291). Not in the default run:

      mix test test/bezgelor_world/zone/creature_wander_bench_test.exs --include soak

  Alizar with its captured creatures and 1, 13, 40 and 100 players in its busiest places, and 100 in one crowd in
  the busiest of them, 200 idle ticks each, with the walks and without them (the same creatures, `:wander` taken
  off), in both tick modes. Every player has a connection that is sent the walks of the creatures in its sight. It
  prints the median, the 99th percentile and the slowest tick, how many creatures were due, and how many packets
  one player gets a second.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, CreatureWander}

  @moduletag :soak
  @moduletag timeout: 1_800_000
  @alizar 51
  @ticks 200
  @sight 200.0

  defp players(positions) do
    for {position, i} <- Enum.with_index(positions), into: %{} do
      {7_000 + i,
       %{
         position: position,
         hit_radius: 1.0,
         faction: 166,
         alive?: true,
         level: 30,
         connection: nil,
         stealthed?: true
       }}
    end
  end

  # A connection that counts what it is sent.
  defp sink(count) do
    receive do
      {:"$gen_cast", {:send_packet, _opcode, _data}} ->
        sink(count + 1)

      {:sent, from} ->
        send(from, {:sent, count})
        sink(0)

      _other ->
        sink(count)
    end
  end

  # Each player's connection sees the walkers within its sight.
  defp watch(walkers, players) do
    for {_guid, %{position: {x, _, z}}} <- players do
      pid = spawn_link(fn -> sink(0) end)

      for %{spawn_position: {cx, _, cz}, entity: %{guid: guid}} <- walkers,
          (cx - x) ** 2 + (cz - z) ** 2 <= @sight * @sight,
          do: CreatureViewers.add(guid, pid)

      pid
    end
  end

  # The most packets one of the connections was sent since it was last asked.
  defp sent(pids) do
    for(pid <- pids, do: send(pid, {:sent, self()}))

    Enum.max(
      for _pid <- pids do
        assert_receive {:sent, count}, 60_000
        count
      end
    )
  end

  # Microseconds of an idle tick (median, 99th percentile, slowest), and the mean number of due creatures.
  defp measure(cs, players, mode) do
    positions = for {_guid, p} <- players, do: p.position

    {_cs, times, due} =
      Enum.reduce(1..@ticks, {cs, [], 0}, fn n, {cs, times, due} ->
        now = 1_000_000 + n * 1_000
        due = due + length(CreatureWander.due(cs.wanderers, positions, @sight, now))

        {us, {cs, _casts}} =
          :timer.tc(fn ->
            Creatures.tick(cs, players, now, idle: true, seed: true, mode: mode)
          end)

        {cs, [us | times], due}
      end)

    sorted = Enum.sort(times)

    %{
      median: Enum.at(sorted, div(@ticks, 2)),
      p99: Enum.at(sorted, div(@ticks * 99, 100)),
      slowest: List.last(sorted),
      due: due / @ticks
    }
  end

  defp ms(us), do: Float.round(us / 1_000, 2)
  defp times(m), do: "#{ms(m.median)} ms a tick (p99 #{ms(m.p99)}, slowest #{ms(m.slowest)})"

  test "the cost of a tick with and without the walks" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@alizar))
    walkers = Enum.filter(Creatures.list(cs), &Map.has_key?(&1, :wander))

    still =
      Enum.reduce(
        walkers,
        cs,
        &Creatures.update(&2, &1.entity.guid, fn c -> Map.drop(c, [:wander, :wander_at]) end)
      )

    assert still.wanderers == %{}

    # The busiest 100 m cells first.
    places =
      walkers
      |> Enum.group_by(fn %{spawn_position: {x, _, z}} -> {floor(x / 100), floor(z / 100)} end)
      |> Enum.sort_by(fn {_cell, units} -> -length(units) end)
      |> Enum.map(fn {_cell, [c | _]} -> c.spawn_position end)

    IO.puts("\n  Alizar: #{map_size(cs.creatures)} creatures, #{length(walkers)} of them walk")

    # A hundred players within some 10 m of the busiest place.
    {x, y, z} = hd(places)
    crowd = for i <- 0..99, do: {x + rem(i, 10) * 2.0 - 9.0, y, z + div(i, 10) * 2.0 - 9.0}

    groups =
      for(count <- [1, 13, 40, 100], do: {"#{count} players apart", Enum.take(places, count)}) ++
        [{"100 players in one crowd", crowd}]

    for {name, positions} <- groups, mode <- [:relevant, :walk] do
      players = players(positions)
      pids = watch(walkers, players)
      with_walks = measure(cs, players, mode)
      packets = sent(pids)
      without = measure(still, players, mode)
      for pid <- pids, do: CreatureViewers.remove_all(pid)

      IO.puts(
        "  #{name}, #{mode}: #{times(with_walks)} with walks, #{times(without)} without; " <>
          "#{Float.round(with_walks.due, 1)} creatures due, " <>
          "#{Float.round(packets / @ticks, 2)} walks a second to a player at the most"
      )

      # An idle tick stands for a second of the zone's time, and no player is sent more walks than that.
      assert packets / @ticks <= CreatureWander.starts_in_sight()

      # Generous (a build box is a busy place): the walks take under 5 ms of the 250 ms a tick has, and with a
      # hundred players under 25.
      most = if length(positions) < 100, do: 5_000, else: 25_000
      assert with_walks.median - without.median < most
    end

    {us, _} = :timer.tc(fn -> Creatures.tick(cs, %{}, 2_000_000, idle: true) end)
    IO.puts("  no players: #{us} us a tick")
  end
end
