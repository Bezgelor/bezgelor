defmodule BezgelorWorld.Quest.ToolOnlyStepsTest do
  @moduledoc """
  Steps the client has a tool for, on units the player can fight (GitHub #923): "Implant Tracking Chips on Dusktail
  Harts" (Conservation Efforts 5881), "Scan a Blackrock Pummeler" (Extreme Adaptations 7738), "Play the Caretaker's
  message to SCS constructs" (Don't Shoot the Messenger! 9376) and others. An ActivateEntity step counts a kill of its
  TargetGroup's units too, and nothing gave the player the tool, so they were done by killing. Now the tool is on the
  quest tracker (`tools/quest_zone_abilities.py`, the rule for units the player can fight) and it alone counts.

  Each tool is cast here at a unit of its step, in a zone of its own, at a distance and in a state the client accepts
  (Spell4 min and max range, `targetBeginInnateRequirement`, Spell4Conditions 17 and 7: nobody is fighting).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, zone_state: 1]

  alias BezgelorData.Store

  alias BezgelorWorld.Quest.{
    Abilities,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    ZoneAbilities
  }

  alias BezgelorWorld.Zone.PlayerQuests

  # {quest, objective, spell, a unit of the step, the player's faction (Exile 167, Dominion 166)}
  @steps [
    {4951, 7009, 27_392, 20_795, 167},
    {5056, 7224, 28_353, 19_949, 167},
    {5056, 7225, 28_315, 19_892, 167},
    {5395, 7961, 29_724, 23_656, 166},
    {5825, 8753, 31_748, 25_997, 167},
    {5881, 8855, 31_721, 26_441, 166},
    {5881, 8965, 31_721, 26_103, 166},
    {5881, 8966, 31_721, 26_100, 166},
    {6332, 9690, 32_748, 27_456, 166},
    {6540, 10_147, 33_961, 27_857, 166},
    {6583, 10_479, 39_908, 30_944, 166},
    {6616, 10_277, 34_275, 30_146, 166},
    {6650, 13_480, 39_690, 30_266, 166},
    {6710, 10_337, 34_626, 30_303, 166},
    {6916, 12_742, 46_283, 33_424, 166},
    {7191, 13_189, 38_856, 34_773, 167},
    {7402, 13_544, 39_619, 35_889, 167},
    {7722, 14_106, 41_754, 38_096, 167},
    {7723, 14_107, 41_754, 38_100, 166},
    {7738, 14_206, 40_996, 38_140, 167},
    {7738, 14_207, 40_996, 38_130, 167},
    {7738, 14_208, 40_996, 62_032, 167},
    {7738, 14_209, 40_996, 61_784, 167},
    {7739, 14_211, 40_996, 38_141, 166},
    {7739, 14_212, 40_996, 38_132, 166},
    {7739, 14_213, 40_996, 62_032, 166},
    {7739, 14_214, 40_996, 38_134, 166},
    {7797, 14_017, 40_779, 38_019, 167},
    {7925, 14_156, 40_913, 38_109, 167},
    {8000, 14_488, 41_780, 38_113, 166},
    {8214, 15_133, 42_792, 41_486, 167},
    {9376, 17_912, 65_242, 57_168, 166},
    {9752, 18_683, 76_172, 67_543, 167}
  ]

  # The client refuses this tool until the unit's health is at 45 % or less (Spell4 28447, targetBeginInnateRequirement
  # 1, value 45), and a strong player kills the unit with one hit: the tool and the kill both count.
  @weakened {5041, 7367, 28_447, 19_897, 167}

  # The client allows this tool only in the quest's own subzones (Spell4 40913, Prerequisite 31637: InSubZone 2035 or
  # 2036): the player stands in the first.
  @subzones %{40_913 => 2035}

  # Steps whose tool is a quest item: {quest, objective, a unit of the step, the item}
  @item_steps [
    {3769, 4849, 20_795, 6938},
    {4748, 6589, 17_520, 12_448},
    {4766, 6606, 21_644, 12_464}
  ]

  # Steps that keep their kills: {objective, a unit of the step}. Their tool is for a corpse (7411, 6966), a weapon
  # that only does damage (7668, 8058), for the step before the kill (9308), for another unit than the kill's (8582) or
  # for a unit whose health is low (5041).
  @killed [
    {13_777, 35_917},
    {12_664, 32_508},
    {14_232, 37_962},
    {14_583, 37_962},
    {17_793, 26_374},
    {15_351, 50_557},
    {7367, 19_897}
  ]

  @at {0.0, 0.0, 0.0}

  defp objective(quest, id) do
    {:ok, info} = Info.get(quest)
    index = Enum.find_index(info.objectives, &(&1.id == id))
    {info, Enum.at(info.objectives, index), index}
  end

  # The quest with every step before `objective` done and nothing after them.
  defp entry(quest, objective) do
    {info, _, index} = objective(quest, objective)

    progress =
      for {o, i} <- Enum.with_index(info.objectives),
          do: if(i < index, do: Info.max_progress(o), else: 0)

    %{id: quest, state: 1, flags: 2, objectives: progress, reset: nil}
  end

  defp kill_counts?(o, creature),
    do:
      ObjectiveRules.matches?(
        o,
        {:kill, creature},
        BezgelorWorld.Quest.Relations.target_groups(creature)
      )

  defp objective(id) do
    {:ok, row} = Store.get_quest_objective(id)

    %{
      id: id,
      type: row.type,
      data: row.data || 0,
      target_group: row.targetGroupIdRewardPane || 0,
      flags: row.flags || 0,
      count: row.count || 1,
      locations: []
    }
  end

  test "each step has its tool, and a kill of its unit counts nothing" do
    for {quest, id, spell, creature, _faction} <- @steps do
      {_, o, _} = objective(quest, id)
      assert ZoneAbilities.spell_for(id) == spell, "objective #{id}"
      refute kill_counts?(o, creature), "objective #{id}: a kill of #{creature}"
      groups = BezgelorWorld.Quest.Relations.target_groups(creature)

      assert ObjectiveRules.matches?(o, {:activate, creature}, groups),
             "objective #{id}: a use of #{creature}"
    end
  end

  test "a killed animal of Conservation Efforts leaves the count alone" do
    info = %{character: %{id: nil, faction_id: 166}, quests: QuestLog.new([entry(5881, 8855)])}
    {after_kill, _} = PlayerQuests.creature_killed(info, 26_441, {26_441, 1})
    assert [%{objectives: [0, 0, 0]}] = QuestLog.active(PlayerQuests.quest_log(after_kill))
  end

  test "the tool is there at login for a quest taken long ago, with nothing in the bags" do
    # Only the quest log goes in: no item, no bag space, no action bar.
    for {quest, id, spell, _creature, _faction} <- [@weakened | @steps] do
      log = QuestLog.new([entry(quest, id)])
      assert {spell, id} in Abilities.wanted(log), "objective #{id}"
      assert Abilities.allowed?(log, spell)
      assert [_ | _] = Abilities.entry_packets(log)
    end
  end

  test "a step whose tool is a quest item counts its use alone, and the quest supplies the item" do
    for {quest, id, creature, item} <- @item_steps do
      {info, o, _} = objective(quest, id)
      refute kill_counts?(o, creature), "objective #{id}: a kill of #{creature}"
      # The items the accept hands out are the ones a player who lost them is given again
      # (`PlayerQuests.items_changed/2`; `ActivationItemsTest`).
      assert item in Info.activation_items(info), "quest #{quest}"
    end
  end

  test "a step whose tool is not sure to be had keeps its kills" do
    for {id, creature} <- @killed,
        do:
          assert(kill_counts?(objective(id), creature), "objective #{id}: a kill of #{creature}")
  end

  for {{quest, id, _spell, _creature, _faction} = step, index} <-
        Enum.with_index([@weakened | @steps]) do
    @step step
    @index index
    test "#{quest}: the tool counts for step #{id}, once" do
      {quest, id, spell, creature, faction} = @step
      character = 91_000 + @index + 100 * System.unique_integer([:positive])
      {zone, guid} = play(character, entry(quest, id), faction)
      if subzone = @subzones[spell], do: Instance.zone_entered(zone, guid, subzone)
      place = {distance(spell), 0.0, 0.0}
      target = foe(zone, creature, place)
      if id == elem(@weakened, 1), do: weaken(zone, target)

      # The client refuses Tracking Chip Implantation on an animal that is fighting, and the Caretaker's message to a
      # player who is.
      refute BezgelorCore.AI.in_combat?(Instance.get_creature(zone, target).ai)
      refute MapSet.member?(zone_state(zone).players_in_combat, guid)
      cast(zone, guid, spell, target, place)
      {_, _, at} = objective(quest, id)

      count = fn -> Enum.at(progress(character, quest), at) end

      assert eventually(fn -> count.() == 1 end, 10_000),
             "#{quest}: #{inspect(progress(character, quest))}"

      # A spell that advances a step itself as well does so within the cast, or 4 s later (Extinguishing the
      # Embers 6710, a hidden step on the same embers). The steps before this one are done from the start.
      %{objectives: before} = entry(quest, id)

      twice? = fn ->
        before
        |> Enum.zip(progress(character, quest))
        |> Enum.any?(fn {was, now} -> now - was > 1 end)
      end

      if Enum.any?(0..5, &ZoneAbilities.counted_by_unit?(quest, &1)),
        do:
          refute(
            eventually(twice?, 6_000),
            "#{quest}: #{inspect(progress(character, quest))} for one unit"
          )

      assert script_errors(zone) == []
    end
  end

  # A living unit never leaves the view of the player who used the tool on it: 28170 attacks on sight, and the Razortails
  # of 5924 are the units of its second step (8932) as well.
  for {quest, id, spell, creature} <- [
        {6332, 9690, 32_748, 27_456},
        {6332, 9690, 32_748, 28_170},
        {5924, 8920, 31_756, 26_073}
      ] do
    @unit {quest, id, spell, creature}
    test "#{quest}: unit #{creature} stays in view once the tool was used on it" do
      {quest, id, spell, creature} = @unit
      character = 96_000 + 100 * System.unique_integer([:positive])
      {zone, guid} = play(character, entry(quest, id), 166)
      place = {distance(spell), 0.0, 0.0}
      target = foe(zone, creature, place)
      cast(zone, guid, spell, target, place)
      {_, _, at} = objective(quest, id)

      assert eventually(fn -> Enum.at(progress(character, quest), at) == 1 end, 10_000),
             inspect(progress(character, quest))

      # (The Activate effect of 32748 comes a second after the cast.)
      hidden? = fn ->
        zone_state(zone).player_info[guid]
        |> Map.get(:hidden_units, MapSet.new())
        |> MapSet.member?(target)
      end

      refute eventually(hidden?, 2_500), "unit #{target} (#{creature}) left the player's view"
      assert Instance.get_creature(zone, target).ai.state != :dead
    end
  end

  # Report: "Shocking a prowler should only advance the shocking objective" (GitHub #4953).
  test "a shocked prowler of A Shocking Solution counts for the shock alone; the provisions are what a dead one leaves" do
    character = 97_000 + 100 * System.unique_integer([:positive])
    {_, provisions, 1} = objective(5924, 8932)
    {zone, guid} = play(character, entry(5924, 8920), 166)
    place = {distance(31_756), 0.0, 0.0}
    target = foe(zone, 26_073, place)
    cast(zone, guid, 31_756, target, place)

    assert eventually(fn -> hd(progress(character, 5924)) == 1 end, 10_000),
           inspect(progress(character, 5924))

    assert progress(character, 5924) == [1, 0]

    assert kill_counts?(provisions, 26_073)
    assert BezgelorWorld.Quest.KillDrops.drops?(provisions)
    info = %{character: %{id: nil, faction_id: 166}, quests: QuestLog.new([entry(5924, 8920)])}
    assert [{58, 1}] = PlayerQuests.kill_drops(info, 26_073, {26_073, 1})
  end

  test "the units of the steps with a quest item stay as well" do
    for {quest, id, _creature, _item} <- @item_steps do
      {_, o, _} = objective(quest, id)
      assert ObjectiveRules.keeps_unit?(o), "objective #{id}"
    end

    # A thawed animal goes (5061).
    {_, thaw, _} = objective(5061, 7231)
    refute ObjectiveRules.keeps_unit?(thaw)
  end

  test "a flare thrown among three scavengers frightens all three" do
    character = 94_000 + 100 * System.unique_integer([:positive])
    {zone, guid} = play(character, entry(6616, 10_277), 166)

    [first | _] =
      for x <- [6.0, 7.0, 8.0], do: foe(zone, 30_146, {x, 0.0, 0.0})

    cast(zone, guid, 34_275, first, {7.0, 0.0, 0.0})

    assert eventually(fn -> progress(character, 6616) == [3] end, 10_000),
           inspect(progress(character, 6616))
  end

  test "a grenade that kills its target counts it" do
    character = 95_000 + 100 * System.unique_integer([:positive])
    {zone, guid} = play(character, entry(4951, 7009), 167)
    target = foe(zone, 20_795, {4.0, 0.0, 0.0}, 1)
    cast(zone, guid, 27_392, target, {4.0, 0.0, 0.0})

    assert eventually(fn -> progress(character, 4951) == [1] end, 10_000),
           inspect(progress(character, 4951))
  end

  defp play(character, entry, faction) do
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    MemoryStore.save_quest(character, entry)
    zone = start_zone()

    guid =
      enter(zone, connection(),
        id: character,
        position: @at,
        health: 1_000_000,
        character: [level: 50, faction_id: faction]
      )

    {zone, guid}
  end

  defp foe({world_id, 1}, creature, at, health \\ 1_000_000) do
    {:ok, row} = Store.get_creature_full(creature)

    spawn_creature(world_id, at,
      creature_id: creature,
      faction: row.factionId,
      level: 20,
      health: health
    )
  end

  # A distance the client casts `spell` from: three quarters of its range and at most 20 m, which is above the one
  # minimum here (5 m, Tracking Chip Implantation 31721).
  defp distance(spell) do
    %{max_range: max} = row = BezgelorData.get_spell!(spell)
    distance = min(max * 0.75, 20.0)
    assert distance > Map.get(row, :min_range, 0.0)
    distance
  end

  defp weaken(zone, target) do
    :ok =
      Instance.update_creature(zone, target, fn c ->
        %{c | entity: %{c.entity | health: div(c.entity.max_health * 40, 100)}}
      end)
  end

  defp cast(zone, guid, spell, target, at) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target,
      client_cast_id: 7,
      ground_position: at
    })

    _ = Instance.info(zone)
  end

  defp progress(character, quest),
    do: character |> MemoryStore.dump() |> get_in([:quests, quest, :objectives])
end
