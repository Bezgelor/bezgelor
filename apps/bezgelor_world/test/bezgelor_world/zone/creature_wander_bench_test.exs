defmodule BezgelorWorld.Zone.CreatureWanderBenchTest do
  @moduledoc """
  What walking creatures cost a zone's tick (#1291). Not in the default run:

      mix test test/bezgelor_world/zone/creature_wander_bench_test.exs --include soak

  Alizar with its captured creatures and 1, 13, 40 and 100 players in its busiest places, and 100 in one crowd in
  the busiest of them, 200 seconds each, with the walks and without them (the same creatures, `:wander` taken
  off). Every player has a connection that is sent the walks of the creatures in its sight. It
  prints the median, the 99th percentile and the slowest of the ticks with the idle pass over the creatures (one a
  second, where the walks start) and of the ticks between them, how many creatures were due, and how many packets one
  player gets a second.

  A zone is a process of its own, and the time of its ticks holds the garbage collection of its own heap. So each
  half of the 200 seconds is measured in a new process, which holds that zone's creatures and nothing else, and the
  two take turns at being first (with, without, without, with): on one heap each would pay for what the other left.

  The players are seen: every creature near them looks for someone to fight. They are of level 50, too high
  for nearly all of Alizar's to attack.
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
         level: 50,
         connection: nil,
         stealthed?: false
       }}
    end
  end

  # A connection that counts the movements it is sent.
  defp sink(count) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, _data}} ->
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

  # What these seconds of a zone's creatures cost, in a process of their own, with those before.
  defp measure({cs, before}, players, seconds) do
    task = Task.async(fn -> run(cs, players, seconds) end)
    {cs, idle, between, due} = Task.await(task, :infinity)

    {cs,
     %{
       idle: idle ++ before.idle,
       between: between ++ before.between,
       due: due + before.due
     }}
  end

  # Microseconds of each tick with the idle pass and of each between two, and the number of due creatures.
  defp run(cs, players, seconds) do
    positions = for {_guid, p} <- players, do: p.position

    {cs, idle, between, due} =
      Enum.reduce(seconds, {cs, [], [], 0}, fn n, {cs, idle, between, due} ->
        now = 1_000_000 + n * 1_000
        due = due + length(CreatureWander.due(cs.wanderers, positions, @sight, now))
        {us, cs} = tick(cs, players, now, true)

        {cs, between} =
          Enum.reduce(1..3, {cs, between}, fn i, {cs, between} ->
            {us, cs} = tick(cs, players, now + i * 250, false)
            {cs, [us | between]}
          end)

        {cs, [us | idle], between, due}
      end)

    {cs, idle, between, due}
  end

  # The median, the 99th percentile and the slowest, and the mean number of due creatures.
  defp summary({_cs, %{idle: idle, between: between, due: due}}),
    do: %{idle: spread(idle), between: spread(between), due: due / @ticks}

  defp tick(cs, players, now, idle?) do
    {us, {cs, _casts}} =
      :timer.tc(fn -> Creatures.tick(cs, players, now, idle: idle?, seed: true) end)

    {us, cs}
  end

  defp spread(times) do
    sorted = Enum.sort(times)
    count = length(sorted)

    %{
      median: Enum.at(sorted, div(count, 2)),
      p99: Enum.at(sorted, div(count * 99, 100)),
      slowest: List.last(sorted)
    }
  end

  defp ms(us), do: Float.round(us / 1_000, 2)
  defp times(m), do: "#{ms(m.median)} ms (p99 #{ms(m.p99)}, slowest #{ms(m.slowest)})"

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

    for {name, positions} <- groups do
      players = players(positions)
      pids = watch(walkers, players)
      nothing = %{idle: [], between: [], due: 0}
      half = div(@ticks, 2)

      with_walks = measure({cs, nothing}, players, 1..half)
      without = measure({still, nothing}, players, 1..half)
      without = measure(without, players, (half + 1)..@ticks)
      with_walks = measure(with_walks, players, (half + 1)..@ticks)

      with_walks = summary(with_walks)
      without = summary(without)
      packets = sent(pids)
      for pid <- pids, do: CreatureViewers.remove_all(pid)

      IO.puts(
        "  #{name}: the idle pass #{times(without.idle)} before, #{times(with_walks.idle)} with walks; " <>
          "a tick between #{times(without.between)} before, #{times(with_walks.between)} with walks; " <>
          "#{Float.round(with_walks.due, 1)} creatures due, " <>
          "#{Float.round(packets / @ticks, 2)} walks a second to a player at the most"
      )

      # An idle tick stands for a second of the zone's time, and no player is sent more walks than that.
      assert packets / @ticks <= CreatureWander.starts_in_sight()

      # Generous (a build box is a busy place): the walks take under 5 ms of the 250 ms a tick has, and with a
      # hundred players under 25.
      most = if length(positions) < 100, do: 5_000, else: 25_000
      assert with_walks.idle.median - without.idle.median < most
    end

    {us, _} = :timer.tc(fn -> Creatures.tick(cs, %{}, 2_000_000, idle: true) end)
    IO.puts("  no players: #{us} us a tick")
  end
end
