defmodule BezgelorWorld.Zone.CreatureWanderBenchTest do
  @moduledoc """
  What walking creatures cost a zone's tick (#1291). Not in the default run:

      mix test test/bezgelor_world/zone/creature_wander_bench_test.exs --include soak

  Alizar with its captured creatures and 1, 13 and 40 players in its busiest places, 200 idle ticks each, with
  the walks and without them (the same creatures, `:wander` taken off), in both tick modes. It prints the time
  of a tick and, for the walks, how many creatures were filed near the players and how many were fetched.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.{Creatures, CreatureWander}

  @moduletag :soak
  @moduletag timeout: 1_800_000
  @alizar 51
  @ticks 200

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

  # `{median, slowest}` microseconds of an idle tick, and the mean number of due creatures.
  defp measure(cs, players, mode) do
    positions = for {_guid, p} <- players, do: p.position

    {_cs, times, due} =
      Enum.reduce(1..@ticks, {cs, [], 0}, fn n, {cs, times, due} ->
        now = 1_000_000 + n * 1_000
        due = due + length(CreatureWander.due(cs.wanderers, positions, 200.0, now))

        {us, {cs, _casts}} =
          :timer.tc(fn ->
            Creatures.tick(cs, players, now, idle: true, seed: true, mode: mode)
          end)

        {cs, [us | times], due}
      end)

    sorted = Enum.sort(times)
    {Enum.at(sorted, div(@ticks, 2)), List.last(sorted), due / @ticks}
  end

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

    for count <- [1, 13, 40], mode <- [:relevant, :walk] do
      players = players(Enum.take(places, count))
      {with_us, with_max, due} = measure(cs, players, mode)
      {without_us, without_max, _} = measure(still, players, mode)

      IO.puts(
        "  #{count} players, #{mode}: #{with_us} us a tick (slowest #{with_max}) with walks, " <>
          "#{without_us} (#{without_max}) without; #{Float.round(due, 1)} creatures due"
      )

      # Generous (a build box is a busy place): the walks take under 5 ms of the 250 ms a tick has.
      assert with_us - without_us < 5_000
    end

    {us, _} = :timer.tc(fn -> Creatures.tick(cs, %{}, 2_000_000, idle: true) end)
    IO.puts("  no players: #{us} us a tick")
  end
end
