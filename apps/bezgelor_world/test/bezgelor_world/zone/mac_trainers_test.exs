defmodule BezgelorWorld.Zone.MacTrainersTest do
  @moduledoc """
  The M.A.C.s (Mechanized Ability Coach) of Settler's Reach, Crimson Isle and Levian Bay (GitHub #1306; reports 468,
  524, 1245, 2577, 2936): the client's ability trainer window throws an error when it closes. Their only purpose is
  "Ability Training 101" (8944, 9166, 9034), which the client keeps from everyone. Each is shown only to a player who
  holds its quest, for the hand-in.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  # {world, the M.A.C., its quest}
  @coaches [{426, 54_658, 8944}, {870, 54_661, 9166}, {1387, 54_662, 9034}]

  # The ability trainer's bit in Creature2 `activationFlags`.
  @trainer 0x10

  # The zone's own M.A.C. spawn, from the world's spawn data.
  defp zone(world, coach) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    spawns = Enum.filter(defs, &(&1.creature_id == coach))
    assert [_] = spawns
    {1, creatures} = Creatures.load_spawns(Creatures.new(world), spawns: spawns)
    creatures
  end

  defp hidden(zone, log),
    do: zone |> VisibilityGates.hidden(VisibilityGates.index(zone), log) |> MapSet.size()

  defp log(quest, state),
    do: QuestLog.new([%{id: quest, state: state, flags: 0, objectives: [], reset: nil}])

  for {world, coach, quest} <- @coaches do
    test "the M.A.C. #{coach} is there for a holder of #{quest} only" do
      {world, coach, quest} = {unquote(world), unquote(coach), unquote(quest)}
      assert coach in Relations.receivers(quest)
      zone = zone(world, coach)

      assert hidden(zone, QuestLog.new()) == 1
      # Accepted, and achieved: the hand-in.
      assert hidden(zone, log(quest, 1)) == 0
      assert hidden(zone, log(quest, 2)) == 0
      # Handed in.
      assert hidden(zone, log(quest, 3)) == 1
    end
  end

  test "no other creature of their worlds is an ability trainer" do
    coaches = for {_, coach, _} <- @coaches, do: coach

    for {world, _, _} <- @coaches do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

      for id <- defs |> Enum.map(& &1.creature_id) |> Enum.uniq(),
          {:ok, row} <- [Store.get_creature_full(id)],
          Bitwise.band(Map.get(row, :activationFlags) || 0, @trainer) != 0,
          do: assert(id in coaches, "#{id} in world #{world}")
    end
  end
end
