defmodule BezgelorWorld.Quest.BringingInTheHarvestTest do
  @moduledoc """
  "Bringing in the Harvest" (Dominion, Auroria, quest 2581; its daily, Dominion too, is 3892): "Collect
  Bingberries using a Gravitic Destabilizer in the Bingberry Orchard" (QuestObjective 3050:
  ActivateEntity, `data` 5569, count 15; and the hidden VirtualCollect 14706, Bingberry 554, count
  15). Both name TargetGroup 7556 ("q2581 - bingberries quest object"): the Ripe Bingberry 25214 (a
  Simple entity with nothing to press, high in the orchard trees) and the Gravitic Destabilizer 25167
  (activate spell 24580 "Gravity Destabilization System", two 45 s unit property modifiers on the
  player). The quest text: "Use the Gravitic Destabilizer to jump into the trees and harvest
  bingberries."

  Player reports 227, 962, 1043, 1114 (issue #997): jumping into the berries collected nothing, and
  each use of a Destabilizer counted one berry instead, so players waited for the Destabilizers to
  respawn. The Destabilizer is the means the objective names ("using a ..."), not a berry: its use
  counts nothing, and a berry counts when the player moves into it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DayOne.Bot
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}

  @quest 2581
  @collect 3050
  @destabilizer 25_167
  @berry 25_214
  @destabilization 24_580
  # A Gravitic Destabilizer and a Ripe Bingberry 8 m above the ground beside it, at the Bingberry
  # Orchard, Auroria (creature_spawns.json, world 22).
  @destabilizer_at {-2435.284, -928.043, -1602.05}
  @berry_at {-2432.556, -919.7281, -1607.959}
  # A berry 42 m above the ground near the orchard's middle (creature_spawns.json).
  @high_berry_at {-2344.218, -887.0101, -1645.452}

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  test "the Destabilizer is the means of the step, the berries its targets" do
    assert ObjectiveRules.means_unit?(7556, @destabilizer)
    refute ObjectiveRules.means_unit?(7556, @berry)
    {:ok, row} = BezgelorData.Store.get_quest_objective(@collect)
    step = %{id: @collect, type: row.type, data: row.data, target_group: 7556}
    refute ObjectiveRules.matches?(step, {:activate, @destabilizer}, [7556])
    assert ObjectiveRules.matches?(step, {:activate, @berry}, [7556])
    assert ObjectiveRules.pass_through_unit?(@berry)
    assert ObjectiveRules.means_target?(@berry)
    refute ObjectiveRules.means_target?(@destabilizer)
    # A unit whose own text says to move through it keeps its column.
    refute ObjectiveRules.means_target?(47_687)
    refute ObjectiveRules.pass_through_unit?(@destabilizer)
  end

  describe "in the Bingberry Orchard" do
    setup do
      id = 75_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

      zone = start_zone(world_id: 22, instance_id: 842_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    defp enter_orchard(zone, id, position) do
      guid =
        enter(zone, connection(),
          id: id,
          position: position,
          character: [level: 13, faction_id: 166, race: 5]
        )

      collect_packets(200)
      guid
    end

    test "using a Destabilizer collects no berry", %{id: id, zone: zone} do
      {x, y, z} = @destabilizer_at
      guid = enter_orchard(zone, id, {x + 1.0, y, z})
      assert [destabilizer] = creatures_of(zone, @destabilizer, @destabilizer_at, 1.0)

      Instance.activate_unit(zone, guid, destabilizer.entity.guid, :cast, 7)
      # The 3 s activation goes through: the player gets the low gravity (Spell4 24580's two unit
      # property modifiers, 129 and 130).
      packets = collect_packets_for(6_000)
      assert Bot.activation_of(packets, guid, 7, @destabilization) == :done
      assert Enum.count(packets, &match?({:server_entity_properties_update, _}, &1)) >= 2

      assert objectives(id) == [0, 0]
    end

    test "jumping into a berry collects it, once", %{id: id, zone: zone} do
      {x, y, z} = @berry_at
      assert [_] = creatures_of(zone, @berry, @berry_at, 1.0)
      guid = enter_orchard(zone, id, {x + 6.0, y - 8.0, z})

      # A low-gravity jump from the ground up through the berry and out the other side.
      Instance.player_moved(zone, guid, {x + 4.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x - 4.0, y, z}, nil)
      assert eventually(fn -> objectives(id) == [1, 1] end, 3_000)

      # Back through the same berry: it is picked already.
      Instance.player_moved(zone, guid, {x + 4.0, y, z}, nil)
      _ = Instance.info(zone)
      Process.sleep(300)
      assert objectives(id) == [1, 1]
    end

    # The recording of 2016-06-04 (youtube SmNwsCNnzAQ, 25:47 to 25:50): the player hangs over a berry
    # for two seconds without credit, then falls into it.
    test "hanging over or under a berry collects nothing until the player touches it", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @high_berry_at
      guid = enter_orchard(zone, id, {x + 9.0, y + 5.0, z})

      for height <- [5.0, -5.0] do
        Instance.player_moved(zone, guid, {x + 1.0, y + height, z}, nil)
        Instance.player_moved(zone, guid, {x + 9.0, y + height, z}, nil)
      end

      # The touch reaches 2.75 m: the berry's hit radius (0.75) and 2.0.
      Instance.player_moved(zone, guid, {x + 9.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x + 2.8, y, z}, nil)

      _ = Instance.info(zone)
      Process.sleep(300)
      assert objectives(id) == [0, 0]

      Instance.player_moved(zone, guid, {x + 2.7, y + 5.0, z}, nil)
      Instance.player_moved(zone, guid, {x + 2.7, y, z}, nil)
      assert eventually(fn -> objectives(id) == [1, 1] end, 3_000)
    end

    test "standing on the ground under a berry high in a tree collects nothing", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @high_berry_at
      guid = enter_orchard(zone, id, {x + 6.0, y - 40.0, z})
      Instance.player_moved(zone, guid, {x, y - 40.0, z}, nil)
      _ = Instance.info(zone)
      Process.sleep(300)
      assert objectives(id) == [0, 0]
    end
  end
end
