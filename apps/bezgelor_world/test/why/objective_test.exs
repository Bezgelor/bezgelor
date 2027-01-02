defmodule BezgelorWorld.Why.ObjectiveTest do
  @moduledoc """
  `/c why quest` (`BezgelorWorld.Why.Objective`): for each step of a quest, what it counts, what
  it still waits for, the units involved and where they are (near, hidden by the quest state,
  elsewhere in the area, defeated for now, in another world, nowhere), what blocks it, the known
  issues of the quest, and the tester details kept out of the player's words
  (docs/design/player-commands.md).
  """
  use ExUnit.Case, async: true

  import Bitwise
  import BezgelorWorld.WhyFixtures

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog, StepPlaces}
  alias BezgelorWorld.Why.Objective

  @kill_creature 2
  @sequential 0x02
  @hidden 0x08

  # A quest whose first step is "kill N of a creature" (N > 1), visible, not sequential.
  defp kill_quest do
    find_quest(fn _q, info ->
      case info.objectives do
        [%{type: @kill_creature, count: n, data: data, flags: flags} | _] ->
          n > 1 and data > 0 and (flags &&& (@sequential ||| @hidden)) == 0

        _ ->
          false
      end
    end)
  end

  # A quest whose second step follows the first (sequential), both visible.
  defp sequential_quest do
    find_quest(fn _q, info ->
      case info.objectives do
        [%{flags: f0} = first, %{flags: f1} | _] ->
          (f1 &&& @sequential) != 0 and (f0 &&& @hidden) == 0 and (f1 &&& @hidden) == 0 and
            not Info.optional?(first)

        _ ->
          false
      end
    end)
  end

  defp in_progress(id, progress \\ 0), do: log([{id, 1, progress}])

  # The objective's creature is `creature`; it spawns in `worlds`.
  defp opts(creature, worlds, extra \\ []) do
    [
      creatures: fn _objective -> [creature] end,
      spawn_worlds: fn _ids -> if(worlds == [], do: %{}, else: %{creature => worlds}) end
    ] ++ extra
  end

  defp first_step(result), do: hd(result.objectives)

  defp creature_name(id) do
    {:ok, %{name: name}} = BezgelorData.get_creature_with_name(id)
    String.trim(name)
  end

  # What the text says of who or what starts a holdout: the first words when it is the quest's first step.
  defp starts_text({:use, _creature}), do: ~r/Using .+ starts them\.|They come once you have used .+\./
  defp starts_text({:talk, _creature}), do: ~r/Talking to .+ starts them\.|They come once you have talked to .+\./
  defp starts_text(_accepted_or_step), do: nil

  test "the quiz of On Record, whose script owns the step, says to talk to the Formbot and answer" do
    {:ok, result} = Objective.explain(7419, 1, snap(%{log: in_progress(7419)}))

    counts = inspect(Enum.map(result.objectives, & &1.counts), printable_limit: :infinity)
    assert counts =~ "Talk to the Protostar Formbot and answer its question"
    refute counts =~ "I can't tell"
  end

  test "the quiz of The Intern, whose script owns the step, says to talk to the host and pick an answer" do
    {:ok, result} = Objective.explain(5832, 1, snap(%{log: in_progress(5832)}))

    counts = inspect(Enum.map(result.objectives, & &1.counts), printable_limit: :infinity)
    assert counts =~ "Talk to the Game Show Host and pick an answer"
    refute counts =~ "I can't tell"
  end

  test "the ride of On to Sylvan Glade, whose script owns the step, says to answer the dealer yes" do
    {:ok, result} = Objective.explain(7006, 0, snap(%{log: in_progress(7006)}))
    counts = inspect(Enum.map(result.objectives, & &1.counts), printable_limit: :infinity)
    assert counts =~ "Talk to the Kurg Caravan Dealer in Hijunga Village and answer yes"
    refute counts =~ "I can't tell"
  end

  test "the detonator of Death From Above, whose script owns the step, says where to stand and what to use" do
    {:ok, result} = Objective.explain(4984, 2, snap(%{log: log([{4984, 1, [3, 1, 0]}])}))
    counts = inspect(Enum.map(result.objectives, & &1.counts), printable_limit: :infinity)
    assert counts =~ "Stand near Mercenary Terek and use the detonator on the quest tracker"
    refute counts =~ "I can't tell"
  end

  test "the agents of The Black Hoods, whose script owns the step: whom to ask, and that a patron does not count" do
    {:ok, result} = Objective.explain(5070, 0, snap(%{log: in_progress(5070)}))
    counts = inspect(first_step(result), printable_limit: :infinity)
    assert counts =~ "two of them are the agents"
    assert counts =~ "The other patrons do not count"
    refute counts =~ "I can't tell"
  end

  test "Buried Shinies! Exploding Mines! says that the treasure counts and not the dig" do
    {:ok, result} = Objective.explain(7149, 0, snap(%{log: in_progress(7149)}))
    counts = inspect(first_step(result), printable_limit: :infinity)
    assert counts =~ "take the Darkspur Treasure"
    refute counts =~ "when you defeat: Dirt Pile"
  end

  test "a step that a use alone does names what to use, and says that a kill of the others does not count" do
    say = fn quest ->
      {:ok, result} = Objective.explain(quest, 0, snap(%{log: in_progress(quest)}))
      inspect(first_step(result), printable_limit: :infinity)
    end

    for {quest, use, kill} <- [
          {5324, "Osun Chains", "Vishal-Thun Soul Slaver"},
          {8059, "Dead Corrupted Cankertail", "Corrupted Cankertail"}
        ] do
      text = say.(quest)
      assert text =~ ~r/It counts when you use: [^.]*#{use}[^.]*\. Killing does not count: [^.]*#{kill}/
      refute text =~ "talk to"
    end
  end

  test "the song of Darkspur Karaoke, whose script owns the step, says what to use and when it counts" do
    {:ok, result} = Objective.explain(7154, 0, snap(%{log: in_progress(7154)}))
    assert result.answer == :nothing_wrong
    counts = inspect(first_step(result), printable_limit: :infinity)
    assert counts =~ "Darkspur Microphone"
    refute counts =~ "I can't tell"
  end

  test "the colours of Data Mining, whose script owns both steps, say what to use and what a hit is" do
    panel_used = [%{id: 7027, state: 1, flags: 0, objectives: [1, 0, 0], reset: nil}]
    {:ok, result} = Objective.explain(7027, 1, snap(%{log: QuestLog.new(panel_used)}))
    assert result.answer == :nothing_wrong
    counts = inspect(first_step(result), printable_limit: :infinity)
    assert counts =~ "Use the Datapad Interface"
    assert counts =~ "thirty hits"
    refute counts =~ "I can't tell"
  end

  test "the walk of Bringing Back the Bounty, whose script owns the step, says to smack Vlogg and not to kill him" do
    for quest <- [6182, 6472] do
      {:ok, result} = Objective.explain(quest, 0, snap(%{log: in_progress(quest)}))
      counts = inspect(first_step(result), printable_limit: :infinity)
      assert counts =~ "use Smack on the action bar"
      refute counts =~ "I can't tell"
    end
  end

  test "the step of somebody eaten says what to defeat, though its script owns it" do
    for {quest, step, objectives, beast, which} <- [
          {7964, 0, [0, 3], 48_126, "fifteenth"},
          {8044, 0, [0, 3], 48_126, "fifteenth"},
          {3297, 1, [250, 0], 61_490, "fourth"}
        ] do
      log = QuestLog.new([%{id: quest, state: 1, flags: 0, objectives: objectives, reset: nil}])
      {:ok, result} = Objective.explain(quest, step, snap(%{log: log}))
      refute inspect(result, printable_limit: :infinity) =~ "I can't tell", "#{quest}"
      assert first_step(result).counts =~ which, "#{quest}"

      ids = Objective.creature_ids(quest, step)
      assert beast in ids, "#{quest}"
      # (the Irontusk 61492 is in the group and stands nowhere)
      assert ids -- Map.keys(BezgelorWorld.TeleportShortcuts.spawn_worlds(ids)) == [], "#{quest}"
    end

    # The hidden tally of "Eaten!" counts each mammodin the same.
    log = QuestLog.new([%{id: 3297, state: 1, flags: 0, objectives: [250, 0], reset: nil}])
    {:ok, tally} = Objective.explain(3297, 0, snap(%{log: log}))
    refute inspect(tally, printable_limit: :infinity) =~ "tougher enemies"
  end

  test "the round-up of Rowsdower at Stake counts the wild Rowsdower, not the ones its ability refuses" do
    {:ok, result} = Objective.explain(7000, 0, snap(%{log: in_progress(7000)}))
    assert first_step(result).counts == "It counts when you use: Rowsdower."
  end

  test "the ritual of The Calmwater Ritual says to stay in the circle" do
    log = QuestLog.new([%{id: 5853, state: 1, flags: 0, objectives: [5, 3, 0], reset: nil}])
    {:ok, result} = Objective.explain(5853, 2, snap(%{log: log}))
    text = inspect(result, printable_limit: :infinity)
    assert text =~ "Stay in the ritual circle"
    refute text =~ "I can't tell from the game data"
  end

  test "a step that is a holdout says that its waves count" do
    for holdout <- BezgelorData.QuestHoldouts.all() do
      {:ok, info} = Info.get(holdout.quest_id)
      step = Enum.find_index(info.objectives, &(&1.id == holdout.objective_id))

      {:ok, result} =
        Objective.explain(holdout.quest_id, step, snap(%{log: in_progress(holdout.quest_id)}))

      assert result.answer == :nothing_wrong, holdout.name
      # (a timed one is won when its time is up, not when its waves are dead)
      counts_on =
        if BezgelorWorld.Path.Holdout.timed?(holdout),
          do: "the time is up in the fight against the waves of attackers",
          else: "defeat the waves of attackers"

      assert inspect(first_step(result)) =~ counts_on, holdout.name

      # (standing at the place starts nothing before that: the text names who or what does)
      counts = inspect(first_step(result), printable_limit: :infinity)
      assert counts =~ "Using Enemy Ground starts them" == (holdout.quest_id == 7404), holdout.name

      # (nor at a stone, whose use is the step: the text names it, and where it is)
      stone = holdout.quest_id == 6618 && creature_name(BezgelorData.QuestHoldouts.starter(holdout))
      assert !stone or counts =~ "Using #{stone} starts them", holdout.name
      assert !stone or Enum.map(first_step(result).units, & &1.name) == [stone], holdout.name

      # (standing at the crystals starts nothing: no step of the quest is done by using them)
      if holdout.objective_id in [5_281, 16_622, 18_275, 16_595, 18_186],
        do: assert(counts =~ ~r/Using .+ starts them/, holdout.name)

      starts =
        case holdout.objective_id do
          5281 -> "Using Chronicler Holt starts them."
          6751 -> "They come once you have used Exo-Lab Door Control Console 1."
          6852 -> "They come once you have used Exo-Lab Door Control Console 2."
          7260 -> nil
          8314 -> "They come once you have used Plagued Hycrest Guard."
          12_725 -> "They come once you have talked to Alchemist Polovic."
          12_928 -> "They come once you have used Chernobog's Last Charge."
          _ -> starts_text(holdout.start)
        end

      if starts,
        do: assert(counts =~ starts, "#{holdout.name}: #{counts}"),
        else: refute(counts =~ ~r/starts them|They come once/, holdout.name)

      assert counts =~ "Talking to Assistant Jr. Field Marketing Agent starts them" == (holdout.quest_id == 7166),
             holdout.name

      # (standing beside the Mineralogist starts nothing: the text names who does)
      assert counts =~ "Talking to Chief Mineralogist starts them" == (holdout.quest_id == 7426),
             holdout.name

      # (the map marks the entrance of the Exo-Lab, 160 m above the consoles, and nothing for "Terminated!")
      place =
        case holdout.objective_id do
          6751 -> "at Exo-Lab Door Control Console 1."
          6852 -> "at Exo-Lab Door Control Console 2."
          8494 -> "at Eldan Power Controller."
          _ when stone != false -> "at #{stone}."
          16_341 -> "at Altar Focus."
          # (the last of the four journals, not the device's areas the step marks)
          id when id in [18_396, 18_400] -> "at #{creature_name(63_334)}."
          id when id in [13_973, 14_619] -> "at Luring Flare."
          id when id in [13_816, 13_818, 13_819, 13_820] -> "at Rations Flare."
          id when id in [15_320, 16_210] -> "at Platform Control Panel."
          # (none of the three nodes is marked)
          id when id in [12_780, 12_961, 12_965] -> "at Godwood Node."
          _ -> "at the place marked on your map."
        end

      assert counts =~ place, holdout.name
    end
  end

  test "the step the player sees while hidden ones are the holdouts says so too" do
    {:ok, result} = Objective.explain(7443, 0, snap(%{log: in_progress(7443)}))
    assert first_step(result).counts =~ "when you defeat the waves of attackers at Rations Flare. Using Rations Flare starts them."
  end

  test "a stop of a quest's companion that its place does says so" do
    {:ok, result} = Objective.explain(9176, 3, snap(%{log: in_progress(9176)}))
    assert first_step(result).counts =~ "when you reach the place marked on your map"
  end

  test "a step that may not happen says so, and not that it finishes by itself" do
    # Get Along Little Dawngrazer 7191: the hidden step 17905.
    {:ok, result} = Objective.explain(7191, 1, snap(%{log: in_progress(7191)}))
    assert ["It may happen" <> _] = first_step(result).waiting
  end

  test "the two steps Deathbringer Kala's scene does say so, for both sides" do
    for {quest, defeat} <- [{6175, 2}, {6373, 3}] do
      {:ok, result} = Objective.explain(quest, defeat, snap(%{log: in_progress(quest)}))
      assert inspect(result) =~ "gives up the fight"
      {:ok, result} = Objective.explain(quest, defeat + 1, snap(%{log: in_progress(quest)}))
      assert inspect(result) =~ "gives you the sword"
    end
  end

  test "Raving Ravenok's Goldy: the bait, the rock and when it counts" do
    log = QuestLog.new([%{id: 6597, state: 1, flags: 2, objectives: [5, 0], reset: nil}])
    {:ok, result} = Objective.explain(6597, 1, snap(%{log: log}))
    assert first_step(result).counts =~ "Bait Rock"
    assert first_step(result).counts =~ "gives up the fight"
  end

  describe "a step in progress" do
    test "Calling the Arkship: the talk with Nanci counts when her scene ends" do
      {:ok, result} = Objective.explain(4926, 0, snap(%{log: in_progress(4926), world_id: 51}))
      assert [%{counts: counts} | _] = Objective.data(result).objectives
      assert counts =~ "Technician Nanci"
      assert counts =~ "when her scene ends"
    end

    test "says what it counts, how many are left and that the creatures are near you" do
      {id, _title, info} = kill_quest()
      [o | _] = info.objectives
      creature = o.data
      # One kill: a dynamic step keeps its progress in per mille (QuestLog).
      one = if Info.dynamic?(o), do: div(1000, o.count), else: 1

      snap =
        snap(%{
          log: in_progress(id, one),
          nearby: [%{guid: 900, creature_id: creature, name: "Some Beast", distance: 31.6}],
          counts: %{creature => %{alive: 3, dead: 1, nearest: 31.6}}
        })

      {:ok, result} = Objective.explain(id, 0, snap, opts(creature, [426]))
      step = first_step(result)

      assert result.state == "in_progress"
      assert step.counts =~ "It counts when you defeat"
      expected =
        if Info.dynamic?(o) do
          # A dynamic step reads as a percentage (kills are weighted by rank).
          done = div(one, 10)
          "Still to do: #{100 - done}% more (#{done}% so far; tougher enemies count for more)."
        else
          "Still to do: #{o.count - 1} more (1 of #{o.count} so far)."
        end

      assert hd(step.waiting) == expected
      assert [%{status: "near", distance: 31.6, text: near}] = step.units
      assert near =~ "near you (the closest is 32 m away)"
      refute step.blocked
      assert result.answer == :nothing_wrong

      lines = Objective.lines(result)
      assert hd(lines) =~ "About step 1 of"
      assert Enum.any?(lines, &(&1 =~ "/c bug"))

      refute Enum.any?(lines, &(&1 =~ "objective #{o.id}")),
             "internals stay out of the player's words"
    end

    test "Vital Harvest explains how to feed the farmers after collecting the berries" do
      {:ok, result} = Objective.explain(6215, 1, snap(%{log: in_progress(6215, 1), world_id: 22}))
      [step] = Objective.data(result).objectives

      assert step.counts =~ "Bingberry Toss"
      assert step.counts =~ "quest tracker"
      assert step.counts =~ "target an unfed Famished Farmer within 5 m"
      assert Enum.any?(Objective.lines(result), &(&1 =~ step.counts))
    end

    test "the two steps a script does in Where Have All the Groomsmen Gone? say what they count" do
      for {step, word} <- [{0, "caravan"}, {1, "snoglug"}] do
        {:ok, result} =
          Objective.explain(5539, step, snap(%{log: in_progress(5539), world_id: 51}))

        assert Enum.any?(Objective.lines(result), &(&1 =~ word)), "step #{step}"
        refute Enum.any?(Objective.lines(result), &(&1 =~ "I can't tell"))
      end
    end

    test "the units' places: elsewhere in the area, defeated for now, another world, nowhere" do
      {id, _title, info} = kill_quest()
      creature = hd(info.objectives).data
      base = %{log: in_progress(id)}

      here = snap(Map.put(base, :counts, %{creature => %{alive: 2, dead: 0, nearest: 140.2}}))
      {:ok, r} = Objective.explain(id, 0, here, opts(creature, [426]))
      assert [%{status: "here", text: text}] = first_step(r).units
      assert text =~ "2 in this area, not near you (the closest is 140 m away)"

      dead = snap(Map.put(base, :counts, %{creature => %{alive: 0, dead: 4, nearest: nil}}))
      {:ok, r} = Objective.explain(id, 0, dead, opts(creature, [426]))
      assert [%{status: "dead", text: text}] = first_step(r).units
      assert text =~ "all defeated for now"

      away = snap(base)
      {:ok, r} = Objective.explain(id, 0, away, opts(creature, [870]))
      assert [%{status: "elsewhere", text: text}] = first_step(r).units
      assert text =~ "not in this world; found in"
      refute first_step(r).blocked

      {:ok, r} = Objective.explain(id, 0, away, opts(creature, []))
      assert [%{status: "no_spawn"}] = first_step(r).units
      assert first_step(r).blocked
      assert Enum.any?(first_step(r).waiting, &(&1 =~ "cannot be done yet"))
      assert r.answer == :blocked
    end

    test "a creature the player's quest state hides is named as hidden" do
      {id, _title, info} = kill_quest()
      creature = hd(info.objectives).data

      snap =
        snap(%{
          log: in_progress(id),
          nearby: [%{guid: 901, creature_id: creature, name: "Some Beast", distance: 12.0}],
          hidden: MapSet.new([901])
        })

      {:ok, r} = Objective.explain(id, 0, snap, opts(creature, [426]))
      assert [%{status: "hidden", text: text}] = first_step(r).units
      assert text =~ "hidden"
      assert first_step(r).blocked
    end

    test "a step that follows another says which one it waits for" do
      {id, _title, _info} = sequential_quest()
      {:ok, r} = Objective.explain(id, 1, snap(%{log: in_progress(id)}), opts(1, []))
      step = first_step(r)
      assert step.index == 1
      assert [wait] = step.waiting
      assert wait =~ "It starts after step 1"
      refute step.blocked
    end

    test "a reading of the Progress Panel that is ahead names the reagent it waits for" do
      # "Synthesis" 8996: one reading, no reagent yet (`ObjectiveRules.waits_for_step/3`).
      quest = %{id: 8996, state: 1, flags: 0, objectives: [1, 1, 1, 1, 0, 0], reset: nil}

      {:ok, r} = Objective.explain(8996, 3, snap(%{log: QuestLog.new([quest])}), opts(1, []))
      assert [wait] = first_step(r).waiting
      assert wait =~ "First do step 5 once more"
      refute first_step(r).blocked
    end

    test "every visible step when no step is named; a step the quest does not have is an error" do
      {id, _title, info} = kill_quest()
      {:ok, r} = Objective.explain(id, nil, snap(%{log: in_progress(id)}), opts(1, []))
      visible = Enum.count(info.objectives, &(not Info.hidden?(&1)))
      assert length(r.objectives) == visible
      assert hd(Objective.lines(r)) =~ "About "

      assert {:error, :no_step} = Objective.explain(id, 9, snap(), opts(1, []))
      assert :error = Objective.explain(999_999_999, nil, snap(), opts(1, []))
    end

    test "a work order's step names the one item its row draws, not the others of its set" do
      # Weaponsmith Training (10348); 20277 is "Obtain Apprentice's Training Chargers to be delivered to Thayd"
      quest = %{id: 10_348, state: 1, flags: 0, objectives: [2], reset: nil, drawn: 20_277}
      {:ok, r} = Objective.explain(10_348, 0, snap(%{log: QuestLog.new([quest])}), opts(1, []))
      step = first_step(r)
      assert step.text == "Obtain Apprentice's Training Chargers to be delivered to Thayd"

      assert step.counts ==
               "It counts Apprentice's Training Chargers in your bags. The hand-in takes 6."

      assert {step.progress, step.max} == {2, 6}
    end

    test "an equip step says which item to equip (Celestion Mining Expedition 9031, \"Equip the $(item=12631)\")" do
      {:ok, r} = Objective.explain(9031, 1, snap(%{log: in_progress(9031)}), opts(1, []))
      step = first_step(r)
      assert step.counts =~ "It counts when you equip"
      refute step.unknown
    end
  end

  describe "the quest around the steps" do
    test "a quest you do not have says whether you can take it, and lists no steps" do
      {id, _title, _info} = open_quest()
      {:ok, r} = Objective.explain(id, nil, snap(), opts(1, []))
      assert r.state == "not_taken"
      assert r.objectives == []
      assert hd(r.quest_lines) =~ "You do not have"
    end

    test "a level-gated quest you do not have says what stops you" do
      {id, _title, info} = level_gated_quest()
      {:ok, r} = Objective.explain(id, nil, snap(), opts(1, []))
      assert r.answer == :blocked
      assert Enum.any?(r.quest_lines, &(&1 =~ "needs level #{Info.field(info, :preq_level)}"))
    end

    test "a finished quest says where to hand it in, and every step is done" do
      {id, _title, _info} = kill_quest()
      {:ok, r} = Objective.explain(id, nil, snap(%{log: log([{id, 2, 0}])}), opts(1, []))
      assert r.state == "ready"
      assert hd(r.quest_lines) =~ "Every step of"
      assert Enum.all?(r.objectives, & &1.done)
    end

    test "a quest handed in says so" do
      {id, _title, _info} = kill_quest()
      {:ok, r} = Objective.explain(id, nil, snap(%{log: log([{id, 3, 0}])}), opts(1, []))
      assert r.state == "done"
    end
  end

  describe "known issues and details" do
    test "a known issue of the whole quest shows on every step; one of a step only on that step" do
      {id, _title, _info} = sequential_quest()

      whole = %{
        bead_id: "bz-1",
        quest_id: id,
        objectives: [],
        summary: "The quest may not start.",
        workaround: nil,
        gm_workaround: nil
      }

      step2 = %{
        bead_id: "bz-2",
        quest_id: id,
        objectives: [1],
        summary: "Step two may not count.",
        workaround: "Skip it: hand the quest in.",
        gm_workaround: nil
      }

      other = %{whole | bead_id: "bz-3", quest_id: id + 1}
      known = [whole, step2, other]

      {:ok, r0} =
        Objective.explain(id, 0, snap(%{log: in_progress(id)}), opts(1, [], known: known))

      assert Enum.map(r0.known, & &1.bead_id) == ["bz-1"]

      {:ok, r1} =
        Objective.explain(id, 1, snap(%{log: in_progress(id)}), opts(1, [], known: known))

      assert Enum.map(r1.known, & &1.bead_id) == ["bz-1", "bz-2"]
      assert r1.answer == :blocked

      lines = Objective.lines(r1)

      assert Enum.any?(
               lines,
               &(&1 =~ "Known issue in" and &1 =~ "(step 2): Step two may not count.")
             )

      assert Enum.any?(lines, &(&1 =~ "What you can do: Skip it: hand the quest in."))

      data = Objective.data(r1)
      refute Enum.any?(data.known, &Map.has_key?(&1, :bead_id)), "the bead id stays on the server"
    end

    test "details only for testers: in lines with details?, in data only when asked" do
      {id, _title, info} = kill_quest()
      o = hd(info.objectives)
      {:ok, r} = Objective.explain(id, 0, snap(%{log: in_progress(id)}), opts(o.data, [426]))

      refute Enum.any?(Objective.lines(r, false), &(&1 =~ "objective #{o.id}"))
      assert Enum.any?(Objective.lines(r, true), &(&1 =~ "objective #{o.id}, type #{o.type}"))

      assert Objective.data(r, false).details == nil
      refute Map.has_key?(hd(Objective.data(r, false).objectives), :details)
      assert [_ | _] = Objective.data(r, true).details
      assert [_ | _] = hd(Objective.data(r, true).objectives).details
      assert Jason.encode!(Objective.data(r, true))
    end
  end

  describe "creature_ids/3" do
    test "the creatures of one step, or of every step" do
      {id, _title, info} = kill_quest()
      fun = fn o -> [o.id] end
      assert Objective.creature_ids(id, 0, creatures: fun) == [hd(info.objectives).id]

      assert Objective.creature_ids(id, nil, creatures: fun) ==
               Enum.uniq(Enum.map(info.objectives, & &1.id))

      assert Objective.creature_ids(999_999_999, nil, creatures: fun) == []
    end
  end

  test "QuestLog's view of the fixture agrees: the step is active" do
    {id, _title, _info} = kill_quest()
    assert QuestLog.objective_active?(in_progress(id), id, 0)
  end

  # Four steps in a row name the journal 63334, and each is done by the one at its own place (#3708).
  describe "a step that one unit out of several does (A Rose Forgotten 9614)" do
    @rose 9614
    @journal 63_334

    setup do
      {:ok, info} = Info.get(@rose)

      place = fn index ->
        {:ok, at} =
          info.objectives
          |> Enum.at(index)
          |> Map.fetch!(:id)
          |> StepPlaces.place()
          |> Store.get_world_location()

        {at.position0, at.position1, at.position2}
      end

      {:ok, first: place.(0), second: place.(1)}
    end

    defp rose(position, journals) do
      quest = %{id: @rose, state: 1, flags: 2, objectives: [1, 0, 0, 0, 0, 0], reset: nil}

      nearby =
        for {at, n} <- Enum.with_index(journals),
            do: %{
              guid: 900 + n,
              creature_id: @journal,
              name: "Journal",
              position: at,
              distance: away(position, at)
            }

      snap =
        snap(%{
          world_id: 1061,
          position: position,
          log: QuestLog.new([quest]),
          nearby: Enum.sort_by(nearby, & &1.distance),
          counts: %{@journal => %{alive: 4, dead: 0, nearest: 1.0}}
        })

      {:ok, result} = Objective.explain(@rose, 1, snap, opts(@journal, [1061]))
      Enum.flat_map(result.objectives, & &1.units)
    end

    defp away({x1, y1, z1}, {x2, y2, z2}),
      do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

    test "beside the finished journal, the second step names the next one's distance", ctx do
      assert [%{creature_id: @journal, status: "here", text: text}] = rose(ctx.first, [ctx.first])
      assert text =~ "the one of this step is #{round(away(ctx.first, ctx.second))} m away"
    end

    test "the step's own journal in sight is the one that is near, however close another is",
         ctx do
      {x, y, z} = ctx.second
      here = {x + 30.0, y, z}
      assert [%{status: "near", distance: 30.0}] = rose(here, [{x + 32.0, y, z}, ctx.second])
    end
  end
end
