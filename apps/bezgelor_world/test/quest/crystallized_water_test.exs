defmodule BezgelorWorld.Quest.CrystallizedWaterTest do
  @moduledoc """
  "Into the Undertow" (Whitevale, 5887 Exile and 5888 Dominion), GitHub #1190, on the world's own spawns (world 51).

  "Collect Crystallized Primal Water samples around Silverscale Station" (VirtualCollect 8858 / 8859, count 25) counted
  only the Ikthians of its TargetGroup 4196. The 24 captured Crystallized Water (Creature2 26215, "Q5887 and Q5888 -
  Crystalized Water - Quest Objective") gave nothing: they have no activate spell and no column of the step names them.
  They are collected by jumping into them, as the Loftite Crystals that wear the same model.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}

  @whitevale 51
  @crystal 26_215
  # Two crystals of the station's west side, more than 80 m from each other and from every other one.
  @first {3662.551, -935.7813, 1310.78}
  @second {3724.398, -933.5851, 1247.812}

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {quest, objective, faction} <- [{5887, 8858, 167}, {5888, 8859, 166}] do
    test "#{quest}: each crystal jumped into is one sample, once", %{id: id} do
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

      samples = fn -> MemoryStore.dump(id).quests[quest].objectives |> Enum.at(index) end

      instance_id = 843_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: @whitevale, instance_id: instance_id, load_timeout: 120_000)
      {x, y, z} = @first

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 20.0, y, z},
          character: [level: 27, faction_id: unquote(faction)],
          health: 1_000_000
        )

      assert [_] = creatures_of(zone, @crystal, @first, 3.0)

      jump_through(zone, guid, @first)

      assert eventually(fn -> samples.() == 1 end, 3_000),
             "the crystal gave #{samples.()} samples"

      # The crystal is spent for the player and out of their view: it gives no second sample.
      jump_through(zone, guid, @first)
      assert samples.() == 1

      jump_through(zone, guid, @second)
      assert eventually(fn -> samples.() == 2 end, 3_000)
      assert script_errors(zone) == []
    end
  end

  test "the crystals are collected by moving through them, and the step's Ikthians still count" do
    assert ObjectiveRules.pass_through_unit?(@crystal)

    for quest <- [5887, 5888] do
      {:ok, info} = Info.get(quest)
      step = Enum.find(info.objectives, &(&1.id in [8858, 8859]))
      assert ObjectiveRules.matches?(step, {:activate, @crystal}, [])
      assert ObjectiveRules.matches?(step, {:kill, 26_034}, [4196])
      # No other step of the quest takes the crystals.
      for other <- info.objectives -- [step],
          do: refute(ObjectiveRules.matches?(other, {:activate, @crystal}, []))
    end
  end

  # One movement from one side of the crystal to the other.
  defp jump_through(zone, guid, {x, y, z}) do
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, {0.0, 0.0, 0.0})
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end
end
