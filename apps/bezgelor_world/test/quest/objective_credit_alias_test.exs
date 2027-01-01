defmodule BezgelorWorld.Quest.ObjectiveCreditAliasTest do
  @moduledoc """
  Objectives whose own data names a unit other than the one players use or kill in the world
  (player reports 185, 189, 194, 201, 251, 253):

    * "Stitched Together" (6623), 10298: VirtualCollect over TargetGroup 3556, the Murdered Aurin
      31009/31010, which have no activate spell. At 24 of their 25 spawns stands an Aurin Remains
      (48395 or 48396, activate spell 1817), whose Creature2 row ties it to the quest's objective 0
      (`questAnimStateId` 6623, `questAnimObjectiveIndex` 0); the objective's text names 48395.
    * "Seeing is Believing" (6913), 12693: ActivateEntity over TargetGroup 7597, the Disabled
      Augmentation Engine 32955 (no activate spell, an empty prompt). Beside it stands the
      Augmentation Engine Main Control 51747 (spell 1817, "Enabling Power"), tied to the quest
      (`questAnimStateId` 6913, every objective) and offered while objective 1 or 2 is active
      (`prerequisiteIdAnimState` 23786, type 43).
    * "Vigilance" (6604), 11553: "Break up the fighting", TargetGroup 7574 = Cadet Catian 31007, whom
      a live client can neither use, talk to nor fight: the step is done by coming up to him
      (`ObjectiveRules.approach_radius/1`, the zone's side in `VigilanceBrawlTest`). Designed.
    * "Out For Lunch" (6887), 12584: "Rescue ... from Webwood Cocoons", ActivateEntity with `data` the
      cocoon 32512, which nothing can use: a kill of it counts.
    * "The Root of Treachery" (6047), 9252: ActivateEntity with `data` and TargetGroup 7021 both
      Mercenary Arkos 33767, a fighter with nothing to use; the step's short text says to defeat him,
      so his kill counts (player reports 358, 536, 919: killed twice, no credit). The same holds for
      every ActivateEntity step whose short text begins with "Defeat" and names its own unit.

  Negatives check that nothing else starts counting.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @accepted 1

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    index = Enum.find_index(info.objectives, &(&1.id == objective_id))
    {Enum.at(info.objectives, index), index}
  end

  defp matches?(objective, kind, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {kind, creature_id},
        Relations.target_groups(creature_id)
      )

  defp info(quest_id, progress),
    do: %{
      character: %{id: nil, level: 20},
      quests: QuestLog.new([%{id: quest_id, state: @accepted, objectives: progress}]),
      guid: 1
    }

  defp progress(info, quest_id) do
    %{objectives: objectives} = Enum.find(QuestLog.active(info.quests), &(&1.id == quest_id))
    objectives
  end

  describe "Stitched Together (6623), objective 10298" do
    test "the data is as described" do
      {o, 0} = objective(6623, 10_298)
      assert {o.type, o.data, o.target_group, o.count} == {32, 152, 3556, 4}
    end

    test "using an Aurin Remains (48395 or 48396) counts; killing one does not" do
      {o, _} = objective(6623, 10_298)
      assert matches?(o, :activate, 48_395)
      assert matches?(o, :activate, 48_396)
      refute matches?(o, :kill, 48_395)
      # The objective's own units still count.
      assert matches?(o, :activate, 31_009)
    end

    test "the Recombinator of the quest's last step (31604, objective index 2) does not count" do
      {o, _} = objective(6623, 10_298)
      refute matches?(o, :activate, 31_604)
    end

    test "four Aurin Remains complete the objective in the quest log" do
      info =
        Enum.reduce([48_395, 48_396, 48_395, 48_396], info(6623, [0, 0, 0]), fn id, info ->
          {info, _out} = PlayerQuests.activated(info, id)
          info
        end)

      assert [4, 0, 0] = progress(info, 6623)
    end
  end

  describe "Seeing is Believing (6913), objective 12693" do
    test "the data is as described" do
      {o, 1} = objective(6913, 12_693)
      assert {o.type, o.data, o.target_group} == {5, 0, 7597}
    end

    test "using the Main Control (51747) counts for 12693 and for no other step of the quest" do
      {o, _} = objective(6913, 12_693)
      assert matches?(o, :activate, 51_747)
      refute matches?(o, :kill, 51_747)

      {collect, _} = objective(6913, 12_692)
      refute matches?(collect, :activate, 51_747)
      {kill, _} = objective(6913, 12_694)
      refute matches?(kill, :activate, 51_747)
    end

    test "using the Main Control completes the step after the components are collected" do
      {info, _out} = PlayerQuests.activated(info(6913, [6, 0, 0]), 51_747)
      assert [6, 1, 0] = progress(info, 6913)
    end
  end

  describe "Vigilance (6604), objective 11553" do
    test "the data is as described" do
      {o, 4} = objective(6604, 11_553)
      assert {o.type, o.data, o.target_group} == {5, 0, 7574}
    end

    # 1.1.1 credited a talk to Defender Velio for the step; a live client never sends one while the step
    # is active (players' reports on 1.1.1), so only the bots finished it. Velio is the guard who calls
    # for help, not a brawler: the other brawler is Cadet Eborian 52474.
    test "Defender Velio (31830) counts only for his own TalkTo, 10515" do
      {o, _} = objective(6604, 11_553)
      refute matches?(o, :interact, 31_830)
      refute matches?(o, :activate, 31_830)
      refute matches?(o, :kill, 31_830)
      refute Faction.kill_target?(31_830)

      {:ok, info} = Info.get(6604)
      counted = for o <- info.objectives, matches?(o, :interact, 31_830), do: o.id
      assert counted == [10_515]
    end

    test "Cadet Catian (31007) is the step's unit, done by coming up to him: the client cannot fight him" do
      {o, _} = objective(6604, 11_553)
      assert matches?(o, :activate, 31_007)
      # Dominion NPC (170) as the Dominion player (166) sees it: Beloved, so no attack is offered.
      assert Faction.client_disposition(166, 170) == :friendly
      assert ObjectiveRules.approach_unit?(31_007)
      assert ObjectiveRules.approach_radius(31_007) == 5.0
      # Nobody else is reached that way: Velio, Eborian, the quest's other units.
      for creature_id <- [31_830, 52_474, 30_240, 30_612],
          do: assert(ObjectiveRules.approach_radius(creature_id) == nil, "#{creature_id}")
    end

    test "talking to Velio while the brawl goes on does nothing; after it, he answers the question" do
      info = info(6604, [1, 1, 1, 1, 0, 0])
      {info, _out} = PlayerQuests.interacted(info, 31_830)
      assert [1, 1, 1, 1, 0, 0] = progress(info, 6604)
      {info, _out} = PlayerQuests.activated(info, 31_007)
      assert [1, 1, 1, 1, 1, 0] = progress(info, 6604)
      {info, _out} = PlayerQuests.interacted(info, 31_830)
      assert [1, 1, 1, 1, 1, 1] = progress(info, 6604)
    end
  end

  describe "A Narrow Escape (6641), objective 11557" do
    test "the data is as described: the only required step names no unit of its world" do
      {o, 0} = objective(6641, 11_557)
      assert {o.type, o.data, o.target_group, Map.get(o, :locations, [])} == {5, 3834, 0, []}
      # 3834 as a TargetGroup is the wildlife of an Exile quest (6957), nothing in Ellevar.
      assert 32_661 in BezgelorData.Paths.target_group_creatures(3834)
      {hijack, 1} = objective(6641, 11_538)
      assert {hijack.type, hijack.data} == {12, 31_663}
    end

    test "using the Ikthian Transport Controls (31663) counts the escape; fighting or talking does not" do
      {o, _} = objective(6641, 11_557)
      assert matches?(o, :activate, 31_663)
      refute matches?(o, :kill, 31_663)
      refute matches?(o, :interact, 31_663)
      assert ObjectiveRules.designed_use_units(11_557) == [31_663]
    end

    test "one use of the controls completes the escape and the hijack, and the quest is achieved" do
      info = info(6641, [0, 0, 0])
      {info, _out} = PlayerQuests.activated(info, 31_663)
      # (The hidden optional "Gas Trigger - Invis", 13217, goes with them.)
      assert [1, 1, _gas_trigger] = progress(info, 6641)
      assert QuestLog.quest_state(info.quests, 6641) == QuestLog.state(:achieved)
    end

    test "the levelling bot plans the escape at the controls" do
      {o, _} = objective(6641, 11_557)
      assert {:activate, [31_663]} = BezgelorWorld.DayOne.Knowledge.plan(o)
    end
  end

  describe "Out For Lunch (6887), objective 12584" do
    test "the data is as described" do
      {o, 0} = objective(6887, 12_584)
      assert {o.type, o.data, o.target_group, o.count} == {5, 32_512, 4306, 6}
    end

    test "killing a Webwood Cocoon (32512) counts, and the cocoon can be fought" do
      {o, _} = objective(6887, 12_584)
      assert matches?(o, :kill, 32_512)
      assert Faction.kill_target?(32_512)
      # The captive inside (32771) is not a target.
      refute matches?(o, :kill, 32_771)
      refute matches?(o, :activate, 32_771)
    end

    test "six cocoons complete the objective in the quest log" do
      info =
        Enum.reduce(1..6, info(6887, [0]), fn _, info ->
          {info, _out} = PlayerQuests.creature_killed(info, 32_512)
          info
        end)

      assert [6] = progress(info, 6887)
    end
  end

  describe "The Amenities of Lightreach (9165), objectives 16585-16587" do
    # objective => {data, the unit its marker stands on}
    @amenities %{16_585 => {7029, 47_108}, 16_586 => {7030, 33_199}, 16_587 => {7031, 34_955}}

    test "the data is as described: data names no unit of Lightreach, no TargetGroup" do
      for {objective_id, {data, _unit}} <- @amenities do
        {o, _} = objective(9165, objective_id)
        assert {o.type, o.data, o.target_group} == {5, data, 0}
      end
    end

    test "using the mailbox, the taxi kiosk or the terminal counts for its own step only" do
      for {objective_id, {data, unit}} <- @amenities do
        {o, _} = objective(9165, objective_id)
        assert matches?(o, :interact, unit), "#{objective_id} by interact"
        assert matches?(o, :activate, unit), "#{objective_id} by activate"
        refute matches?(o, :kill, unit)
        # (The creature `data` names still counts by the general rule; it is no longer placed.)
        assert data in [7029, 7030, 7031]

        for {other, {_, other_unit}} <- @amenities, other != objective_id do
          refute matches?(o, :interact, other_unit), "#{other_unit} for #{objective_id}"
        end
      end
    end

    test "the three uses complete their steps in the quest log; the mount vendor and guard steps wait" do
      info = info(9165, [0, 0, 0, 0, 0])
      {info, _out} = PlayerQuests.interacted(info, 47_108)
      {info, _out} = PlayerQuests.interacted(info, 33_199)
      {info, _out} = PlayerQuests.activated(info, 34_955)
      assert [1, 1, 1, 0, 0] = progress(info, 9165)
    end

    test "no creature is placed for the steps' data in Lightreach Mission" do
      placed =
        for s <- BezgelorWorld.DesignedSpawns.for_world(22),
            s.creature_id in [7029, 7030, 7031],
            do: s

      # 7030, Governor Aluviel, keeps his own spawn as the receiver of 5621 in Auroria.
      assert Enum.map(placed, &{&1.creature_id, &1.quest_id}) == [{7030, 5621}]
    end
  end

  describe "So, Ye Wanna Be a Pirate (10587), 21444: a VirtualCollect with no TargetGroup" do
    # "Steal Marauder Pantaloons from the Deadstar Clothesline": TargetGroup 0, data the virtual
    # item 1227; the Clothesline 75495 (spell 116) is tied to it by `questAnimStateId` 10587, index 0.
    test "the data is as described" do
      {o, 0} = objective(10_587, 21_444)
      assert {o.type, o.data, o.target_group} == {32, 1227, 0}

      {:ok, row} = BezgelorData.Store.get_creature_full(75_495)
      assert row.questAnimStateId == 10_587
      assert (Map.get(row, :questAnimObjectiveIndex) || 0) == 0
    end

    test "the Clothesline stands in for the step, but using it drops the Pantaloons rather than counting" do
      {o, _} = objective(10_587, 21_444)
      assert ObjectiveRules.anim_stand_in?(o, 75_495)
      assert ObjectiveRules.looted?(o)
      refute matches?(o, :activate, 75_495)
      refute matches?(o, :kill, 75_495)
      # The Footlocker 75358 is tied to step 2, not this one.
      refute ObjectiveRules.anim_stand_in?(o, 75_358)
    end

    test "using the Clothesline drops the Pantaloons for the player until they are looted" do
      info = info(10_587, [0, 0, 0, 0, 0, 0])
      assert PlayerQuests.virtual_drops(info, 75_495) == [1227]

      # The use itself counts for nothing.
      {info, _out} = PlayerQuests.activated(info, 75_495, 1_073_816_180, nil)
      assert [0, 0, 0, 0, 0, 0] = progress(info, 10_587)

      # Looting the Pantaloons (VirtualCollect, data 1227) completes the step, and the Clothesline
      # drops nothing more.
      {info, _out} = PlayerQuests.objective(info, 32, 1227, 1)
      assert [1, 0, 0, 0, 0, 0] = progress(info, 10_587)
      assert PlayerQuests.virtual_drops(info, 75_495) == []
    end

    test "the pieces come in order: the Footlocker's Boots wait for the Pugilist's Gloves" do
      # The client marks the Gloves, Boots and Jacket Sequential (flags 131) and offers each piece's
      # unit only while its step is active.
      {boots, 2} = objective(10_587, 21_458)
      assert Info.sequential?(boots)

      info = info(10_587, [1, 0, 0, 0, 0, 0])
      assert PlayerQuests.virtual_drops(info, 75_358) == []

      info = info(10_587, [1, 1, 0, 0, 0, 0])
      assert PlayerQuests.virtual_drops(info, 75_358) == [1228]
      {info, _out} = PlayerQuests.objective(info, 32, 1228, 1)
      assert [1, 1, 1, 0, 0, 0] = progress(info, 10_587)
    end

    test "the Dominion's quest (10592) works the same way" do
      # The Footlocker's Boots (step 2) wait for the Gloves (step 1), as in 10587.
      for {objective_id, creature_id, virtual_id, progress} <- [
            {21_460, 75_485, 1227, [0, 0, 0, 0, 0, 0]},
            {21_462, 75_359, 1228, [1, 1, 0, 0, 0, 0]}
          ] do
        {o, _} = objective(10_592, objective_id)
        assert ObjectiveRules.looted?(o)
        assert o.data == virtual_id

        assert PlayerQuests.virtual_drops(info(10_592, progress), creature_id) == [
                 virtual_id
               ]
      end
    end

    test "the Recruiter's step still waits for the four pieces" do
      {recruiter, 4} = objective(10_587, 21_445)
      assert Info.sequential?(recruiter)
      log = QuestLog.new([%{id: 10_587, state: @accepted, objectives: [1, 0, 1, 1, 0, 0]}])
      refute QuestLog.objective_active?(log, 10_587, 4)
    end
  end

  describe "nothing else starts counting" do
    test "the client-tied stand-ins reach 53 objectives through 59 units, all ActivateEntity or VirtualCollect" do
      stand_ins = ObjectiveRules.anim_stand_ins()

      pairs =
        for {creature, objectives} <- stand_ins,
            objective <- objectives,
            do: {creature, objective}

      assert length(pairs) == 59
      assert pairs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 53

      # 1.1.6 (reports 409, 737, 1845): Burn the Vermin Out's (5360) Turret Locations Alpha to Delta do its hidden
      # steps 7876-7879 (`anim_unit_steps/0`). Client data: each has questAnimStateId 5360 and
      # questAnimObjectiveIndex 1-4, is shown only while that step is active (Prerequisite 7735-7738, type 43), and
      # is a unit of TargetGroup 7608 of "Place Incendiary Turrets" (7848). The other 55 pairs, over 49 objectives,
      # are 1.1.5's, without the Cipher and the One-Time Pad (57108, 57109) of 9185's step 17874: that step is done
      # at the Exanite Resonance Tower now (#2742, designed_quest_areas.json) and names no unit.
      assert Enum.filter(pairs, fn {_, objective} -> objective == 17_874 end) == []
      turrets = [{22_696, 7876}, {22_697, 7877}, {22_698, 7878}, {22_699, 7879}]
      assert turrets -- pairs == []
      before = pairs -- turrets
      assert length(before) == 55
      assert before |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 49

      rows =
        for {creature, objective_id} <- pairs do
          {:ok, row} = BezgelorData.Store.get_quest_objective(objective_id)
          assert row.type in [5, 32], "#{creature} => #{objective_id}"
          row
        end

      # 30 of the units stand in for a VirtualCollect that names no unit (TargetGroup 0), as 10587's do.
      assert Enum.count(rows, &(&1.type == 32 and (&1.targetGroupIdRewardPane || 0) == 0)) == 30
    end

    test "killing a stand-in or a designed unit does not make anything else a kill target" do
      # The Webwood Cocoon (12584) and the Squirg Egg (8282, 8538).
      assert ObjectiveRules.designed_kill_units() == MapSet.new([32_512, 24_352])

      refute Faction.kill_target?(51_747)
      refute Faction.kill_target?(48_396)
    end

    test "a quest's flavour units do not stand in when the objective's own unit can be used" do
      # "Inspect Toric's schedule" (10306): the Schedule 30612 has its own activate spell; the books
      # of the command post (31123, 32124) are tied to the same step but are not the schedule.
      {o, _} = objective(6604, 10_306)
      assert matches?(o, :activate, 30_612)
      refute matches?(o, :activate, 31_123)
      refute matches?(o, :activate, 32_124)
    end

    test "an ActivateEntity that names a quest giver as data does not make him a kill target" do
      # "Confront Toric Antevian" (10314): data 30238, the quest giver.
      {o, _} = objective(6605, 10_314)
      refute matches?(o, :kill, 30_238)
      refute Faction.kill_target?(30_238)
    end

    test "a TalkTo target of another quest does not count for 11553" do
      {o, _} = objective(6604, 11_553)
      refute matches?(o, :interact, 30_240)
    end
  end

  describe "The Root of Treachery (6047), objective 9252" do
    test "the data is as described" do
      {o, 1} = objective(6047, 9252)
      assert {o.type, o.data, o.target_group, o.count} == {5, 33_767, 7021, 1}
    end

    test "killing Mercenary Arkos (33767) counts" do
      {o, _} = objective(6047, 9252)
      assert matches?(o, :kill, 33_767)
      # Another unit's kill does not.
      refute matches?(o, :kill, 33_768)
    end

    test "the kill completes the step in the quest log" do
      {info, _out} = PlayerQuests.creature_killed(info(6047, [1, 0]), 33_767)
      assert progress(info, 6047) == [1, 1]
    end

    test "the rule is the step's own unit and its words: other ActivateEntity steps on a unit keep the old rule" do
      # Krag's Hoverbike (8727, "Take ..."): a ride, not a fight; its unit's kill does not count.
      {o, _} = objective(5529, 8727)
      assert {o.type, o.data} == {5, 25_119}
      refute matches?(o, :kill, 25_119)
    end
  end
end
