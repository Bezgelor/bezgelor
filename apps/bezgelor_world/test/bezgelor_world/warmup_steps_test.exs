defmodule BezgelorWorld.WarmupStepsTest do
  @moduledoc """
  The tables the first use of a unit reads are steps of `BezgelorWorld.Warmup`. `BezgelorWorld.WarmupTest` proves
  what the steps build, but needs the client tables; this holds the list where they are absent, so a step that
  is dropped is noticed there too.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Path.SettlerStructures

  alias BezgelorWorld.Quest.{
    Communicator,
    Relations,
    ScanSteps,
    StarterItems,
    StepForms,
    TagAuras
  }

  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Warmup

  test "the first Holo-Crypt wake finds the bind points built at start-up" do
    assert {:bind_points, &BezgelorWorld.BindPoint.all/0} in Warmup.steps()
  end

  test "the first use of a unit finds its tables built at start-up" do
    assert {:scan_steps, &ScanSteps.all/0} in Warmup.steps()
    assert {:tag_auras, &TagAuras.givers/0} in Warmup.steps()
  end

  test "the first quest accept, kill objective and caster-held spell find theirs" do
    assert {:starter_items, &StarterItems.by_quest/0} in Warmup.steps()
    assert {:step_forms, &StepForms.rules/0} in Warmup.steps()
    assert {:faction_group_creatures, &Relations.warm_faction_groups/0} in Warmup.steps()
    assert {:activate_spells, &AuraEffects.activate_spells/0} in Warmup.steps()
  end

  test "the first communicator call finds its table built at start-up" do
    assert {:communicator, &Communicator.warm/0} in Warmup.steps()
  end

  test "the first depot a player builds on finds the settler structure tables built at start-up" do
    assert {:settler_structures, &SettlerStructures.warm/0} in Warmup.steps()
  end

  test "the first zone entry finds the world auras of the live events built at start-up" do
    assert {:live_event_auras, &BezgelorWorld.Zone.LiveEventAuras.spells/0} in Warmup.steps()
  end

  test "the added earlier-use lists are warm-up steps" do
    assert {:designed_spawns, &BezgelorWorld.DesignedSpawns.all/0} in Warmup.steps()
    assert {:harvest_tools, &BezgelorWorld.Harvest.Tools.warm/0} in Warmup.steps()
    assert {:quest_salvage, &BezgelorWorld.Crafting.QuestSalvage.warm/0} in Warmup.steps()
    assert {:combat_training_room, &BezgelorWorld.Scripts.CombatTrainingRoom.warm/0} in Warmup.steps()
    assert {:instances, &BezgelorData.Instances.warm/0} in Warmup.steps()
    assert {:teleport_shortcuts, &BezgelorWorld.TeleportShortcuts.warm/0} in Warmup.steps()
    assert {:next_quests, &BezgelorWorld.NextQuests.warm/0} in Warmup.steps()
  end

  test "the first boss of a veteran dungeon finds the dungeons' item lists built at start-up" do
    assert {:dungeon_loot, &BezgelorData.DungeonLoot.warm/0} in Warmup.steps()
  end

  test "the activate spells and the step forms come before every other step" do
    assert [:activate_spells, :step_forms | _] = Enum.map(Warmup.steps(), &elem(&1, 0))
  end
end
