defmodule BezgelorWorld.WhyTest do
  @moduledoc """
  `!why`: the reasons a quest cannot be taken or handed in, in the words a player reads; the
  prerequisite explanations (with "a condition we don't fully understand yet" for what the
  registry cannot read); the consistency with the server's own quest acceptance over every
  quest; targets, abilities and items; the lists and `!why <number>` (docs/design/player-commands.md).
  """
  use ExUnit.Case, async: true

  import BezgelorWorld.WhyFixtures

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Why
  alias BezgelorWorld.Why.{Ability, Hidden, Item, Prereq, Quest, Target}

  defp texts(reasons), do: Enum.map(reasons, & &1.text)

  describe "Why.Prereq" do
    test "a level condition says what level it needs" do
      {id, {1, 4, _, level}} = single_condition_prerequisite(fn t, c, _o, v, _ -> t == 1 and c == 4 and v in 5..40 end)
      assert texts(Prereq.explain(id, %{level: 2, quests: QuestLog.new()})) == ["needs level #{level}"]
      assert Prereq.explain(id, %{level: 50, quests: QuestLog.new()}) == []
    end

    test "a faction condition says Dominion only / Exile only" do
      found = single_condition_prerequisite(fn t, c, _o, v, _ -> t in [243, 250] and c == 1 and v == 166 end)

      if found do
        {id, _} = found
        assert texts(Prereq.explain(id, %{faction: 167, quests: QuestLog.new()})) == ["Dominion only"]
        assert Prereq.explain(id, %{faction: 166, quests: QuestLog.new()}) == []
      end
    end

    test "a quest-state condition names the quest by its title" do
      {id, {6, _cmp, quest_id, _}} = single_condition_prerequisite(fn t, c, o, v, _ -> t == 6 and c == 1 and v == 3 and o > 0 end)
      title = BezgelorWorld.BugReport.Context.quest_title(quest_id)

      if title do
        assert texts(Prereq.explain(id, %{quests: QuestLog.new()})) == ["finish '#{title}' first"]
      end
    end

    test "a condition type the evaluator has no rule for is never guessed at" do
      unhandled = fn t -> t not in Prerequisite.handled_types() end

      {id, {type, _, _, _}} = single_condition_prerequisite(fn t, _c, _o, _v, _ -> unhandled.(t) end)
      [reason] = Prereq.explain(id, %{level: 5, quests: QuestLog.new()})
      assert reason.kind == :unknown
      assert reason.text =~ "a condition we don't fully understand yet"
      assert is_integer(type)
    end

    test "a path mission count (61) names the missions and the episode" do
      # 33835: five or more missions of path episode 285 done.
      [reason] = Prereq.explain(33_835, %{level: 5, quests: QuestLog.new(), path_episode: 0, path_completed: MapSet.new()})
      assert reason.kind == :known
      assert reason.text =~ ~r/^needs 5 missions of the path episode '.+' done$/
    end

    test "a type the server decides with no sentence of its own gives the client's wording as known" do
      # PetFlair (190), NotEqual: the player has already unlocked the flair.
      {id, {190, 2, flair, _}} = single_condition_prerequisite(fn t, c, _o, _v, _ -> t == 190 and c == 2 end)
      [reason] = Prereq.explain(id, %{type: :player, level: 5, quests: QuestLog.new(), pet_flairs: [flair]})
      assert reason.kind == :known
      assert reason.text =~ ~r/^the game says ".+"$/
    end

    test "the client's own wording is quoted when the registry has it" do
      {id, _} = single_condition_prerequisite(fn t, _c, _o, _v, _ -> t == 4 end)
      [reason] = Prereq.explain(id, %{level: 5, quests: QuestLog.new()})
      assert reason.text =~ "Faction requirement not met"
    end

    test "the client's wording is also read from the evidence of an entry whose meaning does not quote it" do
      # SpellEffect (102), Equal: the effect is not on the player. The registry notes its failure text in
      # its PrerequisiteType.tbl evidence only.
      {id, _} = single_condition_prerequisite(fn t, c, _o, _v, _ -> t == 102 and c == 1 end)
      [reason] = Prereq.explain(id, %{level: 5, quests: QuestLog.new()})
      assert reason.kind == :known
      assert reason.text == ~s(the game says "Spell effect requirements not met")
    end

    test "no prerequisite is met" do
      assert Prereq.explain(0, %{}) == []
      assert Prereq.explain(nil, %{}) == []
    end
  end

  describe "Why.Quest.blockers/2" do
    test "a quest held back by level says so, with the player's level" do
      {id, _title, info} = level_gated_quest()
      need = Info.field(info, :preq_level)
      {:ok, reasons} = Quest.blockers(id, snap())
      assert "needs level #{need} (you are level 3)" in texts(reasons)
      assert Quest.blocked?(reasons)
      refute Quest.identity_only?(reasons)

      {:ok, reasons} = Quest.blockers(id, snap(%{level: need, character: %{level: need}}))
      refute "needs level #{need} (you are level 3)" in texts(reasons)
    end

    test "a quest that follows another says finish it first, by title" do
      {id, _title, info} = follow_up_quest()
      before_id = hd(info.prerequisite_quests)
      before_title = BezgelorWorld.BugReport.Context.quest_title(before_id)

      {:ok, reasons} = Quest.blockers(id, snap())
      assert "finish '#{before_title}' first" in texts(reasons)

      done = log([{before_id, 3, 0}])
      {:ok, reasons} = Quest.blockers(id, snap(%{log: done}))
      refute Quest.blocked?(reasons)
    end

    test "a quest for the other faction says so, and is closed for good" do
      {id, _, _} = dominion_quest()
      {:ok, reasons} = Quest.blockers(id, snap())
      assert texts(reasons) == ["Dominion only"]
      assert Quest.identity_only?(reasons)
      {:ok, []} = Quest.blockers(id, snap(%{character: %{faction_id: 166}, unit: %{faction: 166}}))
    end

    test "a quest the player already has or already finished says where it stands" do
      {id, _, _} = open_quest()
      {:ok, reasons} = Quest.blockers(id, snap(%{log: log([{id, 1, 0}])}))
      assert texts(reasons) == ["you already have this quest"]
      refute Quest.blocked?(reasons)

      {:ok, reasons} = Quest.blockers(id, snap(%{log: log([{id, 3, 0}])}))
      assert texts(reasons) == ["you have already finished it"]
    end

    test "a work order done in another town today says so; one of an earlier day is no reason" do
      # Capstone Crafts of Thermock Hold (10368, which names itself) and of Thayd (10369)
      reasons = fn id, reset ->
        done = QuestLog.new([%{id: 10_368, state: 3, flags: 0, objectives: [], reset: reset}])
        # An Apprentice Weaponsmith
        {:ok, reasons} =
          Quest.blockers(id, snap(%{log: done, unit: %{tradeskills: %{1 => 2}}}))

        texts(reasons)
      end

      now = BezgelorCore.WallClock.now()
      today = DateTime.add(now, 1, :hour)
      earlier = DateTime.add(now, -1, :hour)

      assert [other_town] = reasons.(10_369, today)
      assert other_town =~ "you did this order in another town today"
      assert reasons.(10_369, earlier) == []

      assert [wait] = reasons.(10_368, today)
      assert wait =~ "you can do it again later"
      assert reasons.(10_368, earlier) == []
    end

    test "an open quest has no reasons" do
      {id, _, _} = open_quest()
      assert {:ok, []} = Quest.blockers(id, snap())
    end

    test "an unknown quest is an error" do
      assert :error = Quest.blockers(999_999_999, snap())
    end

    test "agrees with the server over every quest: whenever acceptance would refuse, there is a reason" do
      for {character, unit} <- [
            {%{level: 3, race: 1, class: 1, faction_id: 167}, %{}},
            {%{level: 50, race: 2, class: 5, faction_id: 166}, %{}},
            {%{level: 1, race: 4, class: 3, faction_id: 167}, %{}}
          ] do
        snap = snap(%{level: character.level, character: character, unit: Map.put(unit, :faction, character.faction_id)})

        refused_without_reason =
          for q <- quests(),
              id = Map.get(q, :id) || Map.get(q, :ID),
              {:ok, info} <- [Info.get(id)],
              not BezgelorWorld.Quest.QuestLog.meets_prerequisites?(snap.log, info, server_ctx(snap)),
              {:ok, reasons} = Quest.blockers(id, snap),
              not Quest.blocked?(reasons) and not Enum.any?(reasons, &(&1.tag == :identity)),
              do: id

        assert refused_without_reason == [], "the server refuses these but !why finds no reason: #{inspect(Enum.take(refused_without_reason, 10))}"
      end
    end
  end

  defp server_ctx(snap) do
    c = snap.character
    %{faction: c.faction_id, race: c.race, class: c.class, level: snap.level, meets_prerequisite: &Prerequisite.met?(&1, snap.unit)}
  end

  describe "Why.Quest.hand_in/2" do
    setup do
      {id, title, info} = BezgelorWorld.BugReportFixtures.quest()
      {:ok, id: id, title: title, info: info}
    end

    test "an unfinished quest lists what is still to do", %{id: id} do
      {:ok, {:objectives, todo}} = Quest.hand_in(id, snap(%{log: log([{id, 1, 0}])}))
      assert todo != []
      assert Enum.all?(todo, &is_binary/1)
    end

    test "a step's text names the item of a schematic, without the client's markup" do
      # Weaponsmith Training (10348); 20277 is "Obtain $m(schematic=5619) to be delivered to Thayd"
      order = %{id: 10_348, state: 1, flags: 0, objectives: [2], reset: nil, drawn: 20_277}

      assert {:ok, {:objectives, todo}} =
               Quest.hand_in(10_348, snap(%{log: QuestLog.new([order])}))

      assert todo == ["Obtain Apprentice's Training Chargers to be delivered to Thayd (2 of 6)"]
    end

    test "a finished quest is ready, or its receiver is far", %{id: id} do
      log = QuestLog.new([%{id: id, state: 2, flags: 0, objectives: [], reset: nil}])
      assert {:ok, result} = Quest.hand_in(id, snap(%{log: log}))
      assert match?({:ready, _}, result) or match?({:far, _}, result)
    end

    test "a quest not in the log, and one already handed in" do
      assert :error = Quest.hand_in(1, snap())
      {id, _, _} = open_quest()
      assert {:ok, :handed_in} = Quest.hand_in(id, snap(%{log: log([{id, 3, 0}])}))
    end
  end

  describe "Why.run/3" do
    test "no target, nothing blocked nearby: says so and offers !bug" do
      {lines, offered, meta} = Why.run("", snap())
      assert Enum.join(lines, " ") =~ "/c bug"
      assert offered == []
      assert meta.answer == :nothing_wrong
    end

    test "no target: the quests of nearby creatures that cannot be taken, numbered, with the first reason" do
      {id, title, info} = level_gated_quest()
      giver = hd(BezgelorWorld.Quest.Relations.givers(id))
      need = Info.field(info, :preq_level)
      snap = snap(%{nearby: [%{guid: 5, creature_id: giver, name: "A giver", distance: 10.0}], visible: [giver]})

      {lines, offered, meta} = Why.run("", snap)
      text = Enum.join(lines, "\n")
      assert text =~ "Quests nearby you cannot take yet:"
      assert text =~ "'#{title}': needs level #{need}"
      assert text =~ "/c why <number>"
      assert %{kind: :take, id: ^id} = Enum.find(offered, &(&1.id == id))
      assert meta.answer == :blocked

      # !why 1 explains the first listed quest in full
      first = hd(offered)
      {detail, _, _} = Why.run("1", snap, %{offered: offered})
      assert Enum.join(detail, "\n") =~ "You cannot take #{Quest.quote_title(first.id)} because:"
    end

    test "!why <number> with no list asks for the list again" do
      {lines, _, meta} = Why.run("3", snap(), %{offered: []})
      assert Enum.join(lines, " ") =~ "no number 3"
      assert meta.answer == :not_found
    end

    test "!why <quest name>: an open quest says so and points at !bug; a gated one gives the reason" do
      {id, title, _} = open_quest()
      {lines, offered, meta} = Why.run(title, snap())
      assert Enum.join(lines, " ") =~ "Nothing stops you from taking '#{title}'"
      assert Enum.join(lines, " ") =~ "/c bug"
      assert meta.answer == :nothing_wrong and meta.quest_id == id
      assert [%{kind: :quest}] = offered

      {gid, gtitle, ginfo} = level_gated_quest()
      {lines, _, meta} = Why.run(String.upcase(gtitle), snap())
      assert Enum.join(lines, "\n") =~ "needs level #{Info.field(ginfo, :preq_level)}"
      assert meta.quest_id == gid and meta.answer == :blocked
    end

    test "!why <quest in the log> says what is left to do" do
      {id, title, _} = BezgelorWorld.BugReportFixtures.quest()
      {lines, _, meta} = Why.run(title, snap(%{log: log([{id, 1, 0}])}))
      assert Enum.join(lines, "\n") =~ "cannot be handed in yet. Still to do:"
      assert meta.answer == :blocked
    end

    test "a name that matches nothing says so" do
      {lines, [], meta} = Why.run("zzzz no such thing", snap())
      assert Enum.join(lines, " ") =~ "could not find"
      assert meta.answer == :not_found and meta.about == :nothing_found
    end

    test "an unknown condition is reported as such" do
      # a quest whose prerequisite entry holds a condition type with no rule: found in the data
      found =
        find_quest(fn q, _info ->
          pid = Map.get(q, :prerequisiteId, 0)

          pid != 0 and
            case Prerequisite.trace(pid, snap().unit) do
              {:ok, _flags, results} -> Enum.any?(results, fn {_c, v} -> v == :unhandled end)
              _ -> false
            end
        end)

      if found do
        {id, _, _} = found
        {:ok, reasons} = Quest.blockers(id, snap())
        assert Enum.any?(reasons, &(&1.kind == :unknown and &1.text =~ "a condition we don't fully understand yet"))
        {lines, _, meta} = Why.run(Quest.quote_title(id) |> String.trim("'"), snap())
        assert Enum.join(lines, "\n") =~ "a condition we don't fully understand yet"
        assert meta.answer == :unknown_condition
      end
    end

    test "help names the four things it answers" do
      text = Enum.join(Why.help(), " ")
      assert text =~ "quest" and text =~ "ability" and text =~ "item" and text =~ "/c bug"
    end
  end

  describe "targets" do
    defp creature(overrides) do
      Map.merge(
        %{guid: 9, type: :creature, creature_id: 1, name: "Grunt", level: 5, faction: 0, dead?: false, ai_state: :idle, distance: 4.0, loot: nil, tag: nil},
        overrides
      )
    end

    test "a quest giver says why its quest cannot be taken" do
      {id, title, info} = level_gated_quest()
      giver = hd(BezgelorWorld.Quest.Relations.givers(id))
      {lines, offered, meta} = Why.run("", snap(%{target: creature(%{creature_id: giver, name: "Quest Giver"})}))
      text = Enum.join(lines, "\n")
      assert text =~ "About Quest Giver (level 5):"
      assert text =~ "'#{title}': " or text =~ "cannot"
      assert Enum.any?(offered, &(&1.kind == :quest))
      assert meta.creature_id == giver
      assert Info.field(info, :preq_level) > 3
    end

    test "a friendly creature cannot be attacked" do
      friendly = BezgelorData.Store.list(:factions2) |> Enum.find(&(BezgelorWorld.Faction.client_disposition(167, &1.id) == :friendly))
      {lines, _, meta} = Why.run("", snap(%{target: creature(%{faction: friendly.id})}))
      assert Enum.join(lines, "\n") =~ "friendly to your faction"
      assert meta.answer == :blocked
    end

    test "a neutral quest giver cannot be attacked" do
      # 13646 Senior Security Specialist, Protostar (255).
      {lines, _, _} = Why.run("", snap(%{target: creature(%{creature_id: 13_646, faction: 255})}))
      assert Enum.join(lines, "\n") =~ "neutral and offers quests or wares"
    end

    test "a local faction's creature the player has no reputation with is at peace" do
      # 13821 Protostar Bot (255).
      {lines, _, _} = Why.run("", snap(%{target: creature(%{creature_id: 13_821, faction: 255})}))
      assert Enum.join(lines, "\n") =~ "are at peace with you"
    end

    test "a unit the player's quest ability is for says so first, before its peace (Rowsdower at Stake 7000)" do
      # Retest r12 N6: an Exile at 0/3 on QuestObjective 12751 targeted a Rowsdower and read only
      # "at peace with you, so you cannot attack it". Rowsdower Roundup (36312, 15 m) is the step's
      # tool: it works on the wild 32882 (faction 367, neutral); 33385 and 33411 (faction 368) are friendly already,
      # as a rounded-up one is, and it does not work on them.
      open = QuestLog.new([%{id: 7000, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil}])

      for {creature_id, faction, works?} <- [
            {32_882, 367, true},
            {33_385, 368, false},
            {33_411, 368, false}
          ] do
        target =
          creature(%{creature_id: creature_id, name: "Rowsdower", faction: faction, level: 9})

        {lines, _, _} = Why.run("", snap(%{level: 9, log: open, target: target}))
        text = Enum.join(lines, "\n")
        # The first line after the heading, ahead of whatever it says about attacking or clicking it.
        assert [_heading, first | _] = lines, "#{creature_id}: #{text}"
        assert first =~ "Your quest ability for"

        if works?,
          do:
            assert(first =~ "within 15 m, press the button beside that step on the quest tracker"),
          else: assert(first =~ "does not work on it: it is already friendly to you")

        refute first =~ "<text"
      end

      # Rounded up (3/3): the button is gone, and so is the line.
      done = QuestLog.new([%{id: 7000, state: 1, flags: 2, objectives: [3, 0, 0], reset: nil}])
      target = creature(%{creature_id: 32_882, name: "Rowsdower", faction: 367, level: 9})
      {lines, _, _} = Why.run("", snap(%{level: 9, log: done, target: target}))
      refute Enum.join(lines, "\n") =~ "Your quest ability for"
    end

    test "a unit an emote objective counts says which emote to type (Shout at Tempest Refuge Citizens 5207)" do
      # Objective 7562, TargetGroup 7619: creatures 21039, 21041 and 21053; /shout is its emote.
      open = QuestLog.new([%{id: 5207, state: 1, flags: 2, objectives: [0], reset: nil}])

      for creature_id <- [21_039, 21_041, 21_053] do
        target = creature(%{creature_id: creature_id, name: "Tempest Refuge Citizen", distance: 3.0})
        {lines, offered, meta} = Why.run("", snap(%{log: open, target: target}))
        text = Enum.join(lines, "\n")
        refute text =~ "nothing is wrong that I can see", "#{creature_id}: #{text}"
        assert text =~ "type /shout while you target it", "#{creature_id}: #{text}"
        assert text =~ "'Evacuate Tempest Refuge' (\"Shout at Tempest Refuge Citizen to warn them in Tempest Refuge\"): type /shout while you target it. Each one counts once."
        assert meta.answer == :nothing_wrong
        assert Enum.any?(offered, &(&1.kind == :quest and &1.id == 5207))
      end

      # Another creature, a quest not taken, and a finished step say nothing of an emote.
      {lines, _, _} = Why.run("", snap(%{log: open, target: creature(%{creature_id: 1})}))
      refute Enum.join(lines, "\n") =~ "/shout"
      {lines, _, _} = Why.run("", snap(%{target: creature(%{creature_id: 21_039})}))
      refute Enum.join(lines, "\n") =~ "/shout"
      done = QuestLog.new([%{id: 5207, state: 1, flags: 2, objectives: [5], reset: nil}])
      {lines, _, _} = Why.run("", snap(%{log: done, target: creature(%{creature_id: 21_039})}))
      refute Enum.join(lines, "\n") =~ "/shout"
    end

    test "the still-to-do line of an emote step names the command" do
      open = QuestLog.new([%{id: 5207, state: 1, flags: 2, objectives: [1], reset: nil}])
      {lines, _meta} = Why.explain_quest(5207, snap(%{log: open}))
      text = Enum.join(lines, "\n")
      assert text =~ "Still to do:"
      assert text =~ "(1 of 5) (type /shout at them)"
    end

    test "an emote step whose text names its command gets no second hint (Perform a /kneel, 18563)" do
      # Quest 9689, its one objective 18563 "Perform a /kneel before the Spectre of Despair".
      open = QuestLog.new([%{id: 9689, state: 1, flags: 2, objectives: [0], reset: nil}])
      {lines, _meta} = Why.explain_quest(9689, snap(%{log: open}))
      text = Enum.join(lines, "\n")
      assert text =~ "/kneel"
      refute text =~ "(type /kneel at them)"
    end

    test "a Friendly To All creature no content asks to kill is at peace (report 26)" do
      # 11172 Crash Survivor, Northern Wilds.
      {lines, _, meta} = Why.run("", snap(%{target: creature(%{creature_id: 11_172, faction: 219})}))
      assert Enum.join(lines, "\n") =~ "Friendly To All and no quest, challenge or event asks you to kill it"
      assert meta.answer == :blocked
    end

    test "an evading creature cannot be hurt" do
      {lines, _, _} = Why.run("", snap(%{target: creature(%{ai_state: :evade})}))
      assert Enum.join(lines, "\n") =~ "evading"
    end

    test "a corpse: its loot is yours, someone else's, or there is none" do
      mine = Why.run("", snap(%{target: creature(%{dead?: true, loot: :mine})})) |> elem(0) |> Enum.join(" ")
      others = Why.run("", snap(%{target: creature(%{dead?: true, loot: :others})})) |> elem(0) |> Enum.join(" ")
      none = Why.run("", snap(%{target: creature(%{dead?: true, loot: :none})})) |> elem(0) |> Enum.join(" ")
      assert mine =~ "dropped loot for you"
      assert others =~ "tagged by someone else"
      assert none =~ "Nothing dropped for you"
    end

    test "a hostile creature with nothing wrong says so and suggests !bug" do
      hostile = BezgelorData.Store.list(:factions2) |> Enum.find(&(BezgelorWorld.Faction.client_disposition(167, &1.id) == :hostile))
      {lines, [], meta} = Why.run("", snap(%{target: creature(%{faction: hostile.id})}))
      assert Enum.join(lines, " ") =~ "nothing is wrong that I can see"
      assert Enum.join(lines, " ") =~ "/c bug"
      assert meta.answer == :nothing_wrong
    end

    test "a unit whose AnimState prerequisite fails for the player offers nothing: the Rowsdowers of 7000 to an Exile" do
      # Creature2 33385 (Q7000 Rowsdower, Celestion): prerequisiteIdAnimState 18 = BaseFaction (250) Equal 166.
      {:ok, rowsdower} = BezgelorData.Store.get_creature_full(33_385)
      assert rowsdower.prerequisiteIdAnimState == 18
      target = creature(%{creature_id: 33_385, name: "Rowsdower", faction: 368})

      {lines, _, meta} = Why.run("", snap(%{target: target}))
      text = Enum.join(lines, "\n")
      assert text =~ "The game offers you no use of it (no click and no talk)"
      assert text =~ "only targeting: Dominion only."
      assert meta.answer == :blocked

      {dominion_lines, _, _} = Why.run("", snap(%{target: target, character: %{faction_id: 166}}))
      refute Enum.join(dominion_lines, "\n") =~ "offers you no use of it"
    end

    test "a unit whose AnimState prerequisite holds says nothing about it: the Exile War Room lever to an Exile" do
      # Creature2 62142 (Thayd lever to the Exile War Room): prerequisiteIdAnimState 19 = BaseFaction Equal 167,
      # used by an Exile on the test server (2026-12-03).
      {:ok, lever} = BezgelorData.Store.get_creature_full(62_142)
      assert lever.prerequisiteIdAnimState == 19
      target = creature(%{creature_id: 62_142, name: "Lever", faction: 219})
      {lines, _, _} = Why.run("", snap(%{target: target}))
      refute Enum.join(lines, "\n") =~ "offers you no use of it"
    end

    test "another player is not explained" do
      {lines, _, _} = Why.run("", snap(%{target: creature(%{type: :player})}))
      assert Enum.join(lines, " ") =~ "another player"
    end

    test "given_by/received_by read the creature's quest columns" do
      {id, _, _} = open_quest()
      giver = hd(BezgelorWorld.Quest.Relations.givers(id))
      assert id in Target.given_by(giver)
      assert Target.given_by(nil) == []
    end
  end

  describe "units the quest state hides" do
    # Report 52: Artemis Zin 50949 ("Post Q8826") is shown once "The Elder Cube" (8826) is achieved,
    # completed or its objective done (gate 19189); Zala had "Unlocking Knowledge" (5861) to hand in.
    @artemis_after 50_949
    @unlocking_knowledge 5861
    @the_elder_cube 8826

    defp zala, do: log([{@unlocking_knowledge, 2, 0}])
    # Zala is a Dominion Cassian, so the Exo-Lab's quests are hers to take.
    defp dominion, do: %{character: %{faction_id: 166, race: 2}, unit: %{faction: 166, race: 2}}

    test "a quest unit nearby that the player's gates hide says what it is waiting for" do
      nearby = [%{guid: 7, creature_id: @artemis_after, name: "Artemis Zin", distance: 5.0}]

      {lines, [], meta} =
        Why.run(
          "",
          snap(Map.merge(dominion(), %{log: zala(), nearby: nearby, hidden: MapSet.new([7])}))
        )

      text = Enum.join(lines, "\n")

      assert text =~ "Artemis Zin is hidden from you until you finish"
      assert text =~ "'The Elder Cube'"
      assert meta.about == :hidden and meta.answer == :blocked

      # Not hidden from this player: she is a giver like any other (her quests wait for 8826).
      {lines, _, meta} = Why.run("", snap(Map.merge(dominion(), %{log: zala(), nearby: nearby})))
      refute Enum.join(lines, "\n") =~ "hidden"
      assert meta.about == :quest
    end

    test "of the ways to the same quest the nearest is named" do
      {:ok, accepted, _} = QuestLog.force_accept(zala(), @the_elder_cube)
      sentence = Hidden.sentence(@artemis_after, "Artemis Zin", accepted)
      # Its objective done comes before the quest is finished or handed in.
      refute sentence =~ "hand in"

      assert sentence =~
               ~r/^Artemis Zin is hidden from you until you finish ".+" in 'The Elder Cube'\.$/

      {:ok, achieved, _} = QuestLog.achieve(accepted, @the_elder_cube)
      assert Hidden.sentence(@artemis_after, "Artemis Zin", achieved) == nil
    end

    test "a unit hidden while a step is open is shown once the step is done" do
      # Conservationist Caius 26119 (gate 12251: not "Delivering the Bad News" 5914 accepted with
      # its objective 1 not done) is turned round: done, the step shows him.
      {:ok, accepted, _} = QuestLog.force_accept(QuestLog.new(), 5914)
      sentence = Hidden.sentence(26_119, "Conservationist Caius", accepted)

      assert sentence =~
               ~r/^Conservationist Caius is hidden from you until you finish ".+" in 'Delivering the Bad News'\.$/
    end

    test "a unit that stands there for one step only: before the step, and once it is done" do
      # RIX by Security Terminal Beta (42367, gate 13626: the second step of "Artificial Mastermind" 7212 is the current one)
      log = &QuestLog.new([%{id: 7212, state: 1, objectives: &1}])

      assert Hidden.sentence(42_367, "RIX", log.([0, 0, 0, 0])) =~
               ~r/^RIX is hidden from you until you reach .+'Artificial Mastermind'\.$/

      assert Hidden.sentence(42_367, "RIX", log.([1, 0, 0, 0])) == nil

      assert Hidden.sentence(42_367, "RIX", log.([1, 1, 1, 0])) =~
               ~r/^RIX is hidden from you while you have done .+'Artificial Mastermind'\.$/
    end

    test "a hidden target is explained" do
      target = creature(%{guid: 7, creature_id: @artemis_after, name: "Artemis Zin", faction: 0})

      {lines, _, meta} =
        Why.run("", snap(%{log: zala(), target: target, hidden: MapSet.new([7])}))

      assert Enum.join(lines, "\n") =~ "- Artemis Zin is hidden from you until you finish"
      assert meta.answer == :blocked
    end
  end

  describe "abilities and items" do
    test "an ability the player has not learned: the level it is learned at" do
      snap = snap(%{level: 1})
      [strike | _] = Ability.find("strike", snap)
      reasons = Ability.blockers(%{strike | level: 40}, snap)
      assert texts(reasons) == ["you learn it at level 40 (you are level 1)"]
    end

    test "known but not on the action bar, then on cooldown" do
      snap = snap(%{unit: %{abilities: [1111], action_set: []}})
      match = %{base_id: 1111, name: "Test", level: 1}
      assert texts(Ability.blockers(match, snap)) == ["it is not on your action bar; put it there in the abilities window"]
      assert Ability.blockers(match, snap(%{unit: %{abilities: [1111], action_set: [1111]}})) == []
    end

    test "!why <ability name> through run/3, and the nothing-wrong answer" do
      {:ok, snap} = {:ok, snap(%{level: 40})}
      [match | _] = Ability.find("strike", snap)
      known = snap(%{level: 40, unit: %{abilities: [match.base_id], action_set: [match.base_id]}})
      {lines, _, meta} = Why.run(match.name, known)
      assert Enum.join(lines, " ") =~ "Nothing stops you from using"
      assert meta.about == :ability and meta.answer == :nothing_wrong
    end

    test "an item the class, level or faction forbids" do
      item = BezgelorData.Store.list(:items) |> Enum.find(&(Map.get(&1, :required_level, 0) in 20..30 and Map.get(&1, :class_required, 0) == 0 and Map.get(&1, :race_required, 0) == 0 and Map.get(&1, :faction_required, 0) == 0 and Item.name(&1.id) != nil))
      reasons = Item.blockers(%{item_id: item.id, name: "x"}, snap())
      assert texts(reasons) == ["needs level #{item.required_level} (you are level 3)"]

      by_class = BezgelorData.Store.list(:items) |> Enum.find(&(Map.get(&1, :class_required, 0) == 16 and Map.get(&1, :required_level, 0) <= 3 and Map.get(&1, :race_required, 0) == 0 and Map.get(&1, :faction_required, 0) == 0))
      assert texts(Item.blockers(%{item_id: by_class.id, name: "x"}, snap())) == ["Stalker only"]
    end

    test "a class-only item is usable by its class and /c why names that class to another" do
      for {item_id, class, name} <- [{74_907, 3, "Esper"}, {74_908, 1, "Warrior"}, {74_909, 4, "Medic"}, {74_910, 2, "Engineer"}, {74_911, 5, "Stalker"}, {74_912, 7, "Spellslinger"}] do
        mine = snap(%{character: %{class: class}, unit: %{class: class}})
        assert Item.blockers(%{item_id: item_id, name: "x"}, mine) == [], "item #{item_id} should be usable by #{name}"

        for other <- [1, 2, 3, 4, 5, 7], other != class do
          theirs = snap(%{character: %{class: other}, unit: %{class: other}})
          assert texts(Item.blockers(%{item_id: item_id, name: "x"}, theirs)) == ["#{name} only"],
                 "class #{other} should be told item #{item_id} is #{name} only"
        end
      end
    end

    test "/c why names every class of a two-class item" do
      esper = snap(%{character: %{class: 3}, unit: %{class: 3}})
      assert texts(Item.blockers(%{item_id: 8514, name: "x"}, esper)) == ["Medic or Stalker only"]
      for class <- [4, 5], do: assert(Item.blockers(%{item_id: 8514, name: "x"}, snap(%{character: %{class: class}, unit: %{class: class}})) == [])

      medic = snap(%{character: %{class: 4}, unit: %{class: 4}})
      assert texts(Item.blockers(%{item_id: 8520, name: "x"}, medic)) == ["Esper or Spellslinger only"]
      for class <- [3, 7], do: assert(Item.blockers(%{item_id: 8520, name: "x"}, snap(%{character: %{class: class}, unit: %{class: class}})) == [])
    end

    test "!why <item name> looks only at what the player carries" do
      item = BezgelorData.Store.list(:items) |> Enum.find(&(Map.get(&1, :required_level, 0) in 20..30 and Map.get(&1, :class_required, 0) == 0 and Map.get(&1, :race_required, 0) == 0 and Map.get(&1, :faction_required, 0) == 0 and Item.name(&1.id) != nil))
      name = Item.name(item.id)
      {lines, _, _} = Why.run(name, snap(), %{item_ids: [item.id]})
      # (a quest or ability of that name would be found first; an item name is mostly unique)
      assert Enum.join(lines, " ") =~ "cannot use #{name}" or Enum.join(lines, " ") =~ "Which"
      {lines, _, meta} = Why.run(name, snap(), %{item_ids: []})
      assert Enum.join(lines, " ") =~ "could not find" or meta.about in [:quest, :ability]
    end
  end
end
