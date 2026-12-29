defmodule BezgelorWorld.Quest.InstanceReceiversTest do
  @moduledoc """
  Quests handed in at the arrival of an instance whose only receiver was not in the instance's file, so nobody took the
  hand-in. GitHub #2714 (report 3259): "Inspecting Skullcano Island" (7598) ends with "Check the Bounty Board on
  Skullcano Island"; its only receiver is the Bounty Board 24285, at WorldLocation2 17870 in Skullcano (world 1263).

  The same gap: "Expedition: Into Deep Space" (8874 Exile, 8875 Dominion) ends with "Speak to Flight Recruiter Adra"
  (50371) or Reginald (50372) on the Galactic Observer, WorldLocation2 38906 in Deep Space Exploration (world 2188).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  # {quest, receiver, world, receiver location, the quest's objectives done, faction, level, the instance's kind}
  @hand_ins [
    {7598, 24_285, 1263, 17_870, [1, 1], 167, 35, :dungeon},
    {8874, 50_371, 2188, 38_906, [1], 167, 35, :expedition},
    {8875, 50_372, 2188, 38_906, [1], 166, 35, :expedition}
  ]

  for {quest, receiver, world, location, done, faction, level, kind} <- @hand_ins do
    describe "quest #{quest}" do
      test "its only receiver #{receiver} stands at its receiver location in world #{world}" do
        {:ok, row} = Store.get_quest(unquote(quest))
        assert Map.get(row, :WorldLocation2IdReceiver) == unquote(location)
        assert Relations.receivers(unquote(quest)) == [unquote(receiver)]

        assert [spawn] =
                 unquote(world)
                 |> Instances.for_world()
                 |> Instances.spawns(:normal)
                 |> Enum.filter(&(&1.creature_id == unquote(receiver)))

        assert spawn.phase == 0
        assert dist(spawn.position, location(unquote(location))) < 1.0
      end

      test "a player who arrives with it done sees #{receiver} and hands it in" do
        id = 72_400 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        at = location(unquote(location))

        MemoryStore.save_quest(id, %{
          id: unquote(quest),
          state: 2,
          flags: 2,
          objectives: unquote(done),
          reset: nil
        })

        zone =
          start_zone(
            world_id: unquote(world),
            instance_id: 852_000 + System.unique_integer([:positive]),
            # The file's units come with an instance only.
            instance: %{kind: unquote(kind), owner: nil, difficulty: 0, defeated: []}
          )

        guid =
          enter(zone, connection(),
            id: id,
            position: at,
            character: [level: unquote(level), class: 4, faction_id: unquote(faction)]
          )

        assert [receiver] = creatures_of(zone, unquote(receiver), at, 10.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), receiver.entity.guid)

        Instance.quest_complete(zone, guid, unquote(quest), 0, false)

        assert eventually(
                 fn ->
                   match?(%{state: 3}, get_in(MemoryStore.dump(id), [:quests, unquote(quest)]))
                 end,
                 5_000
               )

        assert script_errors(zone) == []
      end
    end
  end

  test "the Bounty Board 24285 stands in veteran Skullcano too, at the same place" do
    skullcano = Instances.for_world(1263)
    assert [normal] = boards(skullcano, :normal)
    assert [veteran] = boards(skullcano, :veteran)
    assert veteran.position == normal.position
  end

  defp boards(instance, difficulty),
    do: instance |> Instances.spawns(difficulty) |> Enum.filter(&(&1.creature_id == 24_285))

  defp location(id) do
    {:ok, wl} = Store.get(:world_locations, id)
    {wl.position0, wl.position1, wl.position2}
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
end
