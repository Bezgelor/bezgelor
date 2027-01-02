defmodule BezgelorWorld.Quest.DenserThanDiamondsTest do
  @moduledoc """
  "Denser than Diamonds" (Farside, 6184 Exile and 6545 Dominion), GitHub #4527, on the world's own spawns (world 1421).

  "Collect spilled Loftite around the Dustrunner crash site" (VirtualCollect 9562 / 10160, count 14): the Loftite
  Crystals 28229 of its reward pane have no activate spell or prompt, and jumping into them gave nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}

  @farside 1421
  @crystal 28_229
  # Two crystals of the crash site, more than 80 m from each other.
  @first {3438.0, -723.5, -5757.0}
  @second {3326.0, -725.5, -5756.0}

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {quest, objective, faction} <- [{6184, 9562, 167}, {6545, 10_160, 166}] do
    test "#{quest}: each crystal jumped into counts once", %{id: id} do
      {quest, objective} = {unquote(quest), unquote(objective)}
      {:ok, info} = Info.get(quest)
      index = Enum.find_index(info.objectives, &(&1.id == objective))

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: List.duplicate(0, length(info.objectives)),
        reset: nil
      })

      collected = fn -> MemoryStore.dump(id).quests[quest].objectives |> Enum.at(index) end

      instance_id = 845_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: @farside, instance_id: instance_id, load_timeout: 120_000)
      {x, y, z} = @first

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 20.0, y, z},
          character: [level: 32, faction_id: unquote(faction)],
          health: 1_000_000
        )

      assert [_] = creatures_of(zone, @crystal, @first, 3.0)

      jump_through(zone, guid, @first)
      assert eventually(fn -> collected.() == 1 end, 3_000), "the crystal counted #{collected.()}"

      # The crystal is spent for the player and out of their view: it does not count again.
      jump_through(zone, guid, @first)
      assert collected.() == 1

      jump_through(zone, guid, @second)
      assert eventually(fn -> collected.() == 2 end, 3_000)
      assert script_errors(zone) == []
    end
  end

  test "both crystals of the step's reward pane are collected by moving through them" do
    for {quest, objective} <- [{6184, 9562}, {6545, 10_160}], crystal <- [@crystal, 28_233] do
      {:ok, info} = Info.get(quest)
      step = Enum.find(info.objectives, &(&1.id == objective))
      assert ObjectiveRules.pass_through_unit?(crystal)
      assert ObjectiveRules.jump_crystal?(crystal)

      assert ObjectiveRules.matches?(
               step,
               {:activate, crystal},
               BezgelorWorld.Quest.Relations.target_groups(crystal)
             )
    end
  end

  # One movement from one side of the crystal to the other.
  defp jump_through(zone, guid, {x, y, z}) do
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, {0.0, 0.0, 0.0})
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end
end
