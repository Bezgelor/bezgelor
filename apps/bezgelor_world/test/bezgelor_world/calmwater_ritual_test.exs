defmodule BezgelorWorld.CalmwaterRitualTest do
  @moduledoc """
  "The Calmwater Ritual" (5853), objective 8895: "Give the ritual scales to the Calmwater
  Lightningchanter" (a TalkToTargetGroup, count 3). Its TargetGroup 2787 is of type 9 and lists
  25575, a Creature2 row that is a Graveyard wheelbarrow prop; the text names the chanters,
  Creature2 34846. The group lists the unit name id of the chanters, not their creature id, so the
  chanters were never spawned, the wheelbarrow was spawned in their place, and the client and the
  server could not match a talk to them (issue 1036: 9 characters held the quest, none finished
  it).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.UnitNameGroups
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{ChecklistIndex, ObjectiveRules, Relations}

  @chanter 34_846
  @group 2787
  @wheelbarrow 25_575
  @objective %{id: 8895, type: 18, data: @group, target_group: @group, count: 3}

  test "the chanters carry the group's unit name id" do
    assert UnitNameGroups.name_id(@chanter) == @wheelbarrow
    assert UnitNameGroups.name_id(1) == 0
    # a creature a type 9 group lists keeps its own id
    assert UnitNameGroups.name_id(30_923) == 30_923
  end

  test "the entity-create packet of a chanter sends that unit name id" do
    state = %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 30,
        position: {2724.0, -1072.8, 1189.0},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: @chanter,
        faction: 219
      },
      template: %{display_info: 28_125, max_health: 100, level: 30},
      spawn_def: %{entity_type: 0, faction1: 219, faction2: 219}
    }

    assert %{unit_name_id: @wheelbarrow} = ServerEntityCreate.from_creature(state)
  end

  test "a talk to a chanter credits objective 8895" do
    groups = Relations.target_groups(@chanter)
    assert @group in groups
    assert ObjectiveRules.matches?(@objective, {:interact, @chanter}, groups)
  end

  test "three chanters stand in Calmwater Commune and no wheelbarrow is spawned for the quest" do
    spawns = DesignedSpawns.for_world(51)
    chanters = Enum.filter(spawns, &(&1.creature_id == @chanter))
    assert length(chanters) >= 3

    for %{position: [x, _y, z]} <- chanters do
      # the objective's marker (WorldLocation2 19605) is at about {2724, 1189}
      assert abs(x - 2724.0) < 40 and abs(z - 1189.0) < 40
    end

    refute Enum.any?(spawns, &(&1.creature_id == @wheelbarrow and Map.get(&1, :quest_id) == 5853))
  end

  test "the chanters stand where Jabbithole's users saw them, 12 m north of the crystal and beside it" do
    places =
      for %{creature_id: @chanter, position: [x, _y, z]} <- DesignedSpawns.for_world(51),
          do: {trunc(x), trunc(z)}

    assert Enum.sort(places) == [{2714, 1184}, {2724, 1177}, {2734, 1183}]
  end

  test "the three chanters get three distinct checklist indices" do
    defs =
      for %{creature_id: @chanter} = spawn <- DesignedSpawns.for_world(51), do: spawn

    assert length(defs) == 3

    indices =
      defs |> ChecklistIndex.assign() |> Enum.map(& &1.quest_checklist_idx)

    assert length(Enum.uniq(indices)) == 3
    assert Enum.all?(indices, &(&1 in 0..31))
  end

  test "a creature that is neither listed nor aliased still sends unit name id 0" do
    # Creature2 1, the test unit: no type 9 group lists it and no text names it.
    refute UnitNameGroups.member?(1)
    assert UnitNameGroups.alias_of(1) == nil

    state = %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0002,
        type: :creature,
        level: 7,
        position: {1177.8, -933.2, -3078.6},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: 1,
        faction: 363
      },
      template: %{display_info: 28_125, max_health: 100, level: 7},
      spawn_def: %{entity_type: 0, faction1: 363, faction2: 363}
    }

    assert %{unit_name_id: 0} = ServerEntityCreate.from_creature(state)
  end
end
