defmodule BezgelorWorld.WarmupTest do
  @moduledoc """
  The lookup tables that a zone's first enter, quest accept or class pet cast used to build in
  its own process are built at start-up (`BezgelorWorld.Warmup`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Challenge, CreatureManager, Faction, ScriptCase, Warmup}

  alias BezgelorWorld.Quest.{
    Abilities,
    Communicator,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations,
    ScanSteps,
    StarterItems,
    StepForms,
    TagAuras
  }

  alias BezgelorData.Paths
  alias BezgelorWorld.Path.SettlerStructures
  alias BezgelorWorld.Spell.AuraEffects
  alias BezgelorWorld.Zone.{Instance, Pets}

  @moduletag timeout: 300_000

  # The modules whose tables Warmup builds (their `:persistent_term` keys start with the module).
  @modules [
    Pets,
    BezgelorWorld.BindPoint,
    Abilities,
    ObjectiveRules,
    BezgelorWorld.Quest.ChecklistIndex,
    BezgelorWorld.Quest.DesignedCalls,
    BezgelorWorld.Quest.KillClusters,
    ScanSteps,
    TagAuras,
    StarterItems,
    Communicator,
    Challenge,
    Faction,
    BezgelorWorld.Zone.CreatureCombat,
    AuraEffects,
    SettlerStructures,
    StepForms,
    BezgelorWorld.DesignedSpawns,
    BezgelorWorld.Harvest.Tools,
    BezgelorWorld.Crafting.QuestSalvage,
    BezgelorWorld.Scripts.CombatTrainingRoom,
    BezgelorWorld.TeleportShortcuts
  ]

  # Tables of modules whose others are built elsewhere at start-up, or are none of the warm-up's.
  @keys [
    {Relations, :faction_groups},
    {Relations, :faction_group_creatures}
  ]

  # Static data read from JSON files at the first use (the loot tables are 10 MB of JSON: 0.3 s in the
  # zone that rolled the first drop).
  @data_modules [
    BezgelorData.Instances,
    BezgelorData.Loot,
    BezgelorData.CreatureAbilities,
    BezgelorData.AmbientEmotes,
    BezgelorData.CreatureVisualEffects,
    BezgelorData.CreatureRespawns,
    BezgelorData.UnitFlags,
    BezgelorData.UnitNameGroups
  ]

  defp reset_tables do
    for {key, _} <- :persistent_term.get(), owned?(key), do: :persistent_term.erase(key)
  end

  defp owned?(key) when key in @keys, do: true

  defp owned?(key),
    do: is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) in (@modules ++ @data_modules)

  # The tables read whole (`BezgelorData.Store.list/1`, `list_referencing/2`) while `fun` runs in this process.
  defp scans(fun) do
    parent = self()

    collector =
      spawn_link(fn ->
        receive do
          :stop -> send(parent, {:scans, collect([])})
        end
      end)

    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    :erlang.trace_pattern({BezgelorData.Store, :list_referencing, 2}, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    try do
      fun.()
    after
      :erlang.trace(self(), false, [:call])
    end

    send(collector, :stop)
    assert_receive {:scans, tables}, 5_000
    tables
  end

  defp collect(acc) do
    receive do
      {:trace, _pid, :call, {BezgelorData.Store, :list, [table]}} -> collect([table | acc])
      {:trace, _pid, :call, {BezgelorData.Store, :list_referencing, [table, _field]}} -> collect([table | acc])
    after
      200 -> acc
    end
  end

  # What a zone does with them on the first enter, quest accept, use of a quest unit, creature swing and pet cast.
  defp first_uses do
    Abilities.wanted(QuestLog.new())
    Faction.kill_target?(1)
    Faction.protected_defender?(%{creature_id: 1, faction: 0})
    Faction.protected_escort?(%{creature_id: 1, faction: 0})
    ObjectiveRules.inert_steps()
    ObjectiveRules.anim_unit_steps()
    ObjectiveRules.touch_collectables()
    ObjectiveRules.press_collectables()
    ObjectiveRules.event_success_objectives()
    BezgelorWorld.Quest.KillClusters.mates(1)
    ScanSteps.unit?(1)
    TagAuras.for_activation(1, QuestLog.new())
    StarterItems.items(1)
    Communicator.delivered?(1)
    Challenge.creature_groups(1)
    Challenge.area_index()
    Pets.pet_attack(33_353)
    Pets.swing_phase(33_353, 1)
    StarterItems.items(1)
    StepForms.wanted(QuestLog.new())
    Relations.faction_group_creatures(3513)
    AuraEffects.activate_spell?(1)
    SettlerStructures.units(Paths.row(:improvement_group, 733), 0)
    BezgelorWorld.DesignedSpawns.all()
    BezgelorData.Instances.all()
    BezgelorWorld.Harvest.Tools.tool_spell?(1)
    BezgelorWorld.Crafting.QuestSalvage.all()
    BezgelorWorld.Scripts.CombatTrainingRoom.quests()
  end

  # The cold controls clear the same keys that the application built before its zones.
  # Leave the next test module the tables it would have had without this one.
  setup_all do
    :ok = BezgelorWorld.StartUp.await_tables(:infinity)
    saved = for {key, value} <- :persistent_term.get(), owned?(key), do: {key, value}

    on_exit(fn ->
      reset_tables()
      for {key, value} <- saved, do: :persistent_term.put(key, value)
    end)
  end

  setup do
    reset_tables()
    on_exit(&reset_tables/0)
  end

  test "without it, those first uses read the client tables whole" do
    assert scans(&first_uses/0) != []
  end

  test "after run/0 the first uses read no table" do
    timings = Warmup.run()
    assert Enum.map(timings, &elem(&1, 0)) == Enum.map(Warmup.steps(), &elem(&1, 0))

    assert scans(&first_uses/0) == []
  end

  # The lists added for the first gather, crafting window, training room visit, instance entry and
  # connection `/c tp`: after the warm-up their first call reads no table whole.
  test "after run/0 the first use of each added list reads no table" do
    reset_tables()
    Warmup.run()

    for first_use <- [
          fn -> BezgelorWorld.DesignedSpawns.all() end,
          fn -> BezgelorWorld.DesignedSpawns.for_world(51) end,
          fn -> BezgelorData.Instances.all() end,
          fn -> BezgelorData.Instances.for_world(51) end,
          fn -> BezgelorWorld.Harvest.Tools.tool_spell?(1) end,
          fn -> BezgelorWorld.Crafting.QuestSalvage.all() end,
          fn -> BezgelorWorld.Scripts.CombatTrainingRoom.quests() end,
          fn -> BezgelorWorld.Zone.Creatures.encounter_armor_ids() end,
          fn -> BezgelorWorld.Tutorial.unit_objective?(1) end
        ] do
      assert scans(first_use) == []
    end
  end

  # The `/c tp` command tables (the spawn index reads every world's spawns).
  test "after run/0 the first /c tp lookup reads no table" do
    reset_tables()
    Warmup.run()

    for first_use <- [
          fn -> BezgelorWorld.TeleportShortcuts.to_npc(1, %{}) end,
          fn -> BezgelorWorld.TeleportShortcuts.resolve_quest("test", %{}) end,
          fn -> BezgelorWorld.TeleportShortcuts.run(["challenge", "test"], %{}) end,
          fn -> BezgelorWorld.TeleportShortcuts.place_of(1, :giver, %{world_id: 51, instance_id: 1, position: nil}) end
        ] do
      assert scans(first_use) == []
    end
  end

  # The first Holo-Crypt wake after a start: the zone built the bind points for it and answered nobody for
  # 0.35 to 0.6 s (DeadPoseTest).
  test "after run/0 the bind points are built" do
    refute loaded?(BezgelorWorld.BindPoint)
    Warmup.run()
    assert loaded?(BezgelorWorld.BindPoint)
  end

  test "before the late warm-up, the first activation already has both quest tag rules" do
    # A first ride can reach this lookup before the low-priority task, even with no tag quest.
    refute loaded?(TagAuras)
    BezgelorWorld.StartUp.run(BezgelorWorld.StartUp.tables(false))
    assert loaded?(TagAuras), "the first activation would build the giver map in the zone"

    log = QuestLog.new([%{id: 5343, state: 1}, %{id: 5707, state: 1}])

    assert scans(fn ->
             assert TagAuras.for_activation(34_645, log) == [29_564]
             assert TagAuras.for_activation(45_445, log) == [44_437]
           end) == []
  end

  # The first use of a quest unit after a start: the zone read the 53,000 creatures whole for each of these, and
  # answered nobody for over a second (a Power Regulator, RegulatorFreezeTest).
  test "after run/0 the first use of a unit reads no table" do
    for first_use <- [
          fn -> ScanSteps.unit?(24_999) end,
          fn -> TagAuras.for_activation(24_999, QuestLog.new()) end
        ] do
      assert :creatures_full in scans(first_use)
    end

    reset_tables()
    Warmup.run()

    assert scans(fn -> ScanSteps.unit?(24_999) end) == []
    assert scans(fn -> TagAuras.for_activation(24_999, QuestLog.new()) end) == []
  end

  # Quest 6296 of the Everstar Grove and the creature that gives it.
  @quest 6296
  @giver 27_755

  # The first quest accepted after a restart held zone 990 for 1,228 ms, after the warm-up had ended:
  # the accept built the starter items and the faction groups from the creature table.
  test "after the start-up tables and run/0 the first quest accept in a zone reads no table" do
    {zone, pid, guid} = zone_with_player()
    boot_tables()
    reset_tables()
    assert :creatures_full in zone_scans(zone, pid, fn -> accept(zone, guid) end)

    {zone, pid, guid} = zone_with_player()
    reset_tables()
    Warmup.run()
    assert zone_scans(zone, pid, fn -> accept(zone, guid) end) == []
  end

  # What `BezgelorWorld.Application` builds before `Warmup.run/0`.
  defp boot_tables do
    Relations.warm()
    ObjectiveRules.pass_through_units()
    Info.warm()
  end

  defp zone_with_player do
    id = 7_000_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = ScriptCase.start_zone()
    {:ok, giver} = CreatureManager.spawn_creature(1, {1.0, 0.0, 0.0}, elem(zone, 0))
    :ok = Instance.update_creature(zone, giver, &put_in(&1.entity.creature_id, @giver))
    guid = ScriptCase.enter(zone, ScriptCase.connection(), id: id, character: [race: 4])
    {zone, GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), {guid, id}}
  end

  defp accept(zone, {guid, id}) do
    Instance.quest_accept(zone, guid, @quest)
    _ = Instance.info(zone)
    assert %{state: 1} = MemoryStore.dump(id).quests[@quest]
  end

  # As `scans/1`, for the zone process.
  defp zone_scans(zone, pid, fun) do
    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    :erlang.trace_pattern({BezgelorData.Store, :list_referencing, 2}, true, [:local])
    1 = :erlang.trace(pid, true, [:call])
    fun.()
    _ = Instance.info(zone)
    1 = :erlang.trace(pid, false, [:call])
    ref = :erlang.trace_delivered(pid)
    assert_receive {:trace_delivered, ^pid, ^ref}, 5_000
    zone_tables([])
  end

  defp zone_tables(acc) do
    receive do
      {:trace, _pid, :call, {BezgelorData.Store, :list, [table]}} -> zone_tables([table | acc])
      {:trace, _pid, :call, {BezgelorData.Store, :list_referencing, [table, _field]}} -> zone_tables([table | acc])
    after
      0 -> acc
    end
  end

  # The first bag change of a player with a quest accepted (StarterItems, every Creature2 row: 37 million words
  # and 0.9 to 1.5 s in zone 51) and the first communicator call (every CommunicatorMessages row).
  test "after run/0 the first starter item and communicator lookups read no table" do
    assert :creatures_full in scans(fn -> StarterItems.items(1) end)
    assert :communicator_messages in scans(fn -> Communicator.delivered?(1) end)

    reset_tables()
    Warmup.run()

    assert scans(fn -> StarterItems.items(1) end) == []
    assert scans(fn -> Communicator.delivered?(1) end) == []
  end

  # The first accept of a quest that asks for a faction group's kills ("Reporting for Duty" 3480, Quest.Foes):
  # every Creature2 row in zone 51, 2 s and 118 million words. Only that key is reset here: Relations' other
  # tables are built by the application's start task, not by run/0.
  test "after run/0 the creatures of the faction groups are built" do
    :persistent_term.erase({Relations, :faction_group_creatures})
    assert :creatures_full in scans(fn -> Relations.faction_group_creatures(1) end)

    :persistent_term.erase({Relations, :faction_group_creatures})
    Warmup.run()

    assert scans(fn -> Relations.faction_group_creatures(1) end) == []
  end

  # The first timed control effect a player casts on themselves (AuraEffects, every Creature2 row: 0.8 to 1.2 s
  # in the zone).
  test "after run/0 the first look for an activate spell reads no table" do
    assert :creatures_full in scans(fn -> AuraEffects.activate_spell?(1) end)

    reset_tables()
    Warmup.run()

    assert scans(fn -> AuraEffects.activate_spell?(1) end) == []
  end

  # The first depot a player builds on after a start: the improvement creatures (every Creature2 row) and the
  # data file of the structures the client names no creature for. Group 733 is the Maximum Health Booster.
  test "after run/0 the first look for a settler structure reads no table" do
    group = Paths.row(:improvement_group, 733)
    assert :creatures_full in scans(fn -> SettlerStructures.units(group, 0) end)
    # A mailbox, away from its display point: whether another depot stands nearer to that.
    mailbox = Paths.row(:improvement_group, 33)
    place = fn -> SettlerStructures.place(mailbox, [mailbox], {0.0, 0.0, 0.0}, 51) end
    assert :creature_spawns in scans(place)

    reset_tables()
    Warmup.run()

    assert scans(fn -> SettlerStructures.units(group, 0) end) == []
    assert scans(place) == []
    assert :persistent_term.get({SettlerStructures, :overrides}, nil) != nil
  end

  # The first change of a quest log in a zone (Quest.StepForms.wanted/1: every Spell4Effect row, 66 to 150 ms).
  test "after run/0 the first quest log change reads no table" do
    assert :spell4_effects in scans(fn -> StepForms.wanted(QuestLog.new()) end)

    reset_tables()
    Warmup.run()

    assert scans(fn -> StepForms.wanted(QuestLog.new()) end) == []
  end

  test "after run/0 the loot tables and the creature data files are loaded" do
    for module <- @data_modules do
      refute loaded?(module), "#{inspect(module)} is loaded before run/0"
    end

    Warmup.run()

    for module <- @data_modules do
      assert loaded?(module), "#{inspect(module)} is not loaded by run/0"
    end
  end

  defp loaded?(module) do
    Enum.any?(:persistent_term.get(), fn {key, _} ->
      is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) == module
    end)
  end

  test "a second run reads nothing: what the first built is kept" do
    Warmup.run()
    assert scans(&Warmup.run/0) == []
  end
end
