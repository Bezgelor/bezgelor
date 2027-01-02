defmodule BezgelorWorld.Quest.UncountedStepsTest do
  @moduledoc """
  A quest with a required step that nothing counts is not handed out, and is again as soon as a rule or a place counts
  the step (`BezgelorWorld.Quest.UncountedSteps`). The second half looks at every quest of the client a player could
  be offered: a new one with such a step fails here.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Names, Paths, Store}
  alias BezgelorWorld.{DesignedSpawns, Teleporters}
  alias BezgelorWorld.PublicEvent.Definitions

  alias BezgelorWorld.Quest.{
    ClientActivation,
    Communicator,
    Info,
    LiveEventGivers,
    QuestLog,
    Relations,
    UncountedSteps
  }

  alias BezgelorWorld.Sweep.Semantics
  alias BezgelorWorld.Why.{Quest, QuestRefusal}
  alias BezgelorWorld.Zone.Creatures

  # "Order of Snowflakes" (Murkmire): its giver, and "Collect samples from the microscopes".
  @snowflakes 8607
  @pattern_seeker 43_325
  @microscopes 15_367

  defp info(quest_id) do
    {:ok, info} = Info.get(quest_id)
    info
  end

  defp ctx(quest_id) do
    %{
      visible_creatures: MapSet.new(Relations.givers(quest_id)),
      level: 50,
      race: 1,
      class: 1,
      faction: 167,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      # (a quest of an event is asked for its steps, not for whether the event is on today)
      live_event_on: fn _event -> true end,
      now: ~U[2026-12-22 12:00:00Z]
    }
  end

  defp held(quest_id, objectives),
    do: QuestLog.new([%{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}])

  describe "Order of Snowflakes" do
    test "is refused, and says why" do
      assert {:error, :step_not_counted} =
               QuestLog.accept(QuestLog.new(), @snowflakes, ctx(@snowflakes))

      text = QuestRefusal.text(:accept, :step_not_counted, @snowflakes, %{})
      assert text =~ "not offered yet"

      assert {:ok, reasons} =
               Quest.blockers(@snowflakes, BezgelorWorld.WhyFixtures.snap(%{level: 50}))

      assert Enum.any?(reasons, &(&1.text =~ "not offered yet"))
    end

    test "its giver does not list it" do
      assert @pattern_seeker in Relations.givers(@snowflakes)
      refute {:new, @snowflakes} in ClientActivation.dialog(@pattern_seeker, %{})
    end

    test "who holds it keeps it, moves its other step and can give it up" do
      log = held(@snowflakes, [2, 0, 0])
      assert %{active: [%{quest_id: @snowflakes}]} = QuestLog.init_packet(log)

      assert {:error, :already_in_progress} =
               QuestLog.accept(log, @snowflakes, ctx(@snowflakes))

      assert {:ok, log, _} = QuestLog.abandon(log, @snowflakes)
      assert QuestLog.quest_state(log, @snowflakes) == nil
    end

    test "is offered by itself once the step has a place" do
      info = info(@snowflakes)
      assert [%{id: @microscopes}] = UncountedSteps.uncounted(info)

      placed =
        Enum.map(info.objectives, fn
          %{id: @microscopes} = o -> %{o | locations: [35_271]}
          o -> o
        end)

      assert UncountedSteps.offered?(%{info | objectives: placed})
    end
  end

  describe "a step with nothing to use is counted by" do
    for {quest_id, how} <- [
          {9829, "a designed place (To the Lofty Outlet)"},
          {9742, "the script that owns it (Scour the Sanctuary)"},
          {10_504, "the end of any expedition (Lend a Hand)"},
          {9865, "the end of its adventure (Veteran War of the Wilds)"},
          {9909, "its expedition on prime difficulty (Fragment Zero)"},
          {9516, "a challenge (Bobbing for Bob)"},
          {10_510, "an item of the store (Learning to Shop)"},
          {10_500, "an item to equip (Attuning the Key)"},
          {6963, "a spell of the quest (Indigenous Mapping)"},
          {5618, "the step before it (The New Plague)"},
          {10_425, "the step before it (Forging Ahead)"},
          {3766, "the accept (They're Back!)"}
        ] do
      test how do
        assert UncountedSteps.uncounted(info(unquote(quest_id))) == []
      end
    end
  end

  # Every quest a player could be offered that has a step nothing counts, by the way it would be offered. Whether the
  # quests before it can be done is not asked, so some of these are out of reach for another reason. A quest that
  # shows up here for the first time needs a rule or a place for its step, or a line here; one that a rule counts now
  # leaves the list.
  @withheld %{
    giver: [
      # Order of Snowflakes
      8607,
      # Beyond the Reach of Memory, An Ancient Test (Eldan gauntlets): the quests before them stop at the
      # Undiscovered Panel 58487, which stands nowhere
      9299,
      9442,
      # A Scroll Too Far (Arcterra): "Equip the ... disguise"
      10_031,
      10_422,
      # Weekly PVP Gladiator's Mark Bonus
      10_512,
      # PvP dailies (also in Quest.UnservedDailies)
      9855,
      9856,
      9857,
      9858,
      9859,
      9860,
      9861,
      9862,
      # World Story: OMNICore-1 and Vault of the Archon
      10_576,
      10_577,
      10_578,
      10_579,
      # Housing weeklies: Out of Harm's Way ("Complete a Housing Expedition") and Watch Party (five players round
      # a television)
      10_634,
      10_635,
      10_638,
      10_639
    ],
    # Code of the Convoy: its call waits for two quests (7806, 7807) whose giver stands nowhere
    call: [7809],
    # Rebooting OMNICore-1
    task: [10_574, 10_575],
    # Need Batteries (a Winterfest toy): nothing gives its item, the Toy Robot
    item: [9793]
  }

  describe "the client's quests" do
    test "the ones a player could be offered with a step that nothing counts are the known ones" do
      standing = standing_creatures()
      assert MapSet.size(standing) > 1000

      found =
        for quest <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest.id)],
            UncountedSteps.uncounted(info) != [],
            way = way(info, standing),
            reduce: %{} do
          acc -> Map.update(acc, way, [quest.id], &[quest.id | &1])
        end

      for {way, known} <- @withheld do
        ids = Enum.sort(Map.get(found, way, []))
        assert ids -- known == [], "new (#{way}): #{inspect(steps(ids -- known))}"

        assert known -- ids == [],
               "counted now, or not offered any more (#{way}): #{inspect(known -- ids)}"
      end
    end

    test "each is refused, can be given up, and is listed by no giver" do
      for quest_id <- @withheld |> Map.values() |> List.flatten() do
        info = info(quest_id)
        assert {:error, reason} = QuestLog.accept(QuestLog.new(), quest_id, ctx(quest_id))
        assert reason in [:step_not_counted, :daily_not_served], "quest #{quest_id}: #{reason}"
        refute Info.cannot_abandon?(info), "quest #{quest_id}"

        done = for p <- info.prerequisite_quests, into: %{}, do: {p, {3, []}}

        for giver <- Relations.givers(quest_id),
            do:
              refute(
                {:new, quest_id} in ClientActivation.dialog(giver, done),
                "quest #{quest_id}"
              )
      end
    end

    # The registry's own answer to "can a player's action do this step" (`Sweep.Semantics`), for the rows with no data:
    # it must know no way for a step this rule withholds a quest for.
    test "the semantic registry knows no way to do such a step either" do
      ctx = %{
        members: %{},
        effects: Semantics.advanced_by_spell_effects(),
        events: Definitions.all()
      }

      for quest <- Store.list(:quests),
          {:ok, info} <- [Info.get(quest.id)],
          o <- UncountedSteps.uncounted(info),
          o.data == 0 do
        assert is_nil(Semantics.route(o, ctx)), "quest #{quest.id}, step #{o.id}"
      end
    end
  end

  # Arcterra holds only what we placed, so there the rule also asks whether a step's units and the receiver stand.
  # Every quest that takes a player there, by what the accept says to one who has done the quests before it.
  @arcterra %{
    handed_out: [
      # An Invitation to Arcterra, Venture into Arcterra!, Forging Ahead, Clues in the Ice
      10_024,
      10_025,
      10_029,
      10_419,
      10_420,
      10_421,
      10_425,
      10_431,
      # [WEEKLY] Tundra Tyrants: the Iceblood Coven's event brings Darkwitch Kulgha; handed in by communicator
      10_059,
      10_060,
      # [DAILY] A Frozen Frontier: a place
      10_061,
      10_062,
      # [DAILY] If It's Not One Threat, It's Another: the one Rimetusk 70455 of Arcterra, three times
      10_057,
      10_058,
      # [DAILY] Spirited Snowdrift Sprint, A Chilling Challenge: the challenge Diabolic Drift Dash needs no unit
      10_446,
      10_449,
      10_450,
      10_451,
      # [DAILY] Shudder-Step Giants, Savory Shore, Dead Snow, Pride of the North: the units of three challenges
      10_046,
      10_047,
      10_048,
      10_049,
      10_050,
      10_051,
      10_052,
      10_053,
      10_055,
      10_056,
      10_092,
      10_093
    ],
    step_not_counted: [
      # A Scroll Too Far, The Flow of Power, Priming the Pillar
      10_031,
      10_412,
      10_413,
      10_422,
      10_423,
      10_424,
      # The Secret of Shiverskull Tower to The Vault of the Archon
      10_433,
      10_434,
      10_435,
      10_436,
      10_437,
      10_438,
      10_439,
      10_440,
      10_441,
      10_442,
      10_443,
      10_444,
      10_445,
      # Expedition: Arcterra, OPERATION: White Storm
      10_470,
      10_471
    ],
    # [DAILY] The Survivalist's Handbook
    work_order_unknown: [10_081, 10_082],
    daily_not_served: [
      10_063,
      10_064,
      10_079,
      10_080,
      10_452,
      10_453,
      10_454,
      10_456
    ]
  }

  # The other quests that wait for what does not stand: Breaching the Core and With Great Power (handed in in the
  # Techno-Core, world 1982), Journey into OMNICore-1 (Exile, Dominion). By quest: the world that is asked, and one who
  # takes it there; nil for the last two, which are handed in over the datachron (Quest2 flag 0x8).
  @techno_core 1982
  @waiting %{
    8356 => {@techno_core, 41_756},
    8357 => {@techno_core, 41_756},
    9716 => {:all, nil},
    9729 => {:all, nil}
  }

  describe "a quest that waits for people who stand nowhere" do
    test "is refused with the rule's own words, by the accept and by /c why" do
      for quest <- Map.keys(@waiting) do
        assert {:error, :step_not_counted} = accept(quest), "quest #{quest}"

        done = for p <- info(quest).prerequisite_quests, do: done(p)
        snap = BezgelorWorld.WhyFixtures.snap(%{level: 50, log: QuestLog.new(done)})
        assert {:ok, reasons} = Quest.blockers(quest, snap)
        assert Enum.any?(reasons, &(&1.text =~ "one of its steps cannot be done")), "#{quest}"
      end
    end

    test "is listed by no giver and brought by no call" do
      for quest <- Map.keys(@waiting) do
        refute UncountedSteps.offerable?(quest)
        before = for p <- info(quest).prerequisite_quests, into: %{}, do: {p, {3, []}}

        for giver <- Relations.givers(quest), log <- [before, Map.put(before, quest, {5, []})] do
          refute {:new, quest} in ClientActivation.dialog(giver, log), "quest #{quest}"
        end
      end
    end

    test "stays with who holds it, and can be given up" do
      for quest <- Map.keys(@waiting) do
        log = held(quest, List.duplicate(0, length(info(quest).objectives)))
        assert %{active: [%{quest_id: ^quest}]} = QuestLog.init_packet(log)
        assert {:error, :already_in_progress} = QuestLog.accept(log, quest, ctx(quest))
        assert QuestLog.quest_state(log, quest) == 1
        assert {:ok, log, _} = QuestLog.abandon(log, quest)
        assert QuestLog.init_packet(log).active == []
      end
    end

    test "is offered by itself once they stand, and not before the last of them does" do
      for {quest, {world, receiver}} <- @waiting do
        waits = if receiver, do: [:receiver], else: []

        {people, named} =
          quest |> info() |> UncountedSteps.unplaced() |> Enum.split_with(&(&1 == :receiver))

        assert people == waits, "quest #{quest}"
        assert named != [] or waits != [], "quest #{quest}"
        units = named |> Enum.flat_map(&step_units/1) |> Map.new(&{&1, 99})

        stands = fn creatures ->
          fn
            ^world -> creatures
            other -> flunk("quest #{quest} asked for world #{inspect(other)}")
          end
        end

        taker = if receiver, do: %{receiver => 1}, else: %{}
        everyone = Map.merge(units, taker)
        assert UncountedSteps.unplaced(info(quest), stands.(everyone)) == [], "quest #{quest}"
        assert UncountedSteps.unplaced(info(quest), stands.(units)) == waits

        if named != [] do
          assert UncountedSteps.unplaced(info(quest), stands.(taker)) == named
        end
      end
    end

    test "Rotten to the Core and its sister, which end outside the Techno-Core, are still handed out" do
      for quest <- [8355, 8604],
          do: assert(UncountedSteps.offered?(info(quest)), "quest #{quest}")
    end

    # The rule asks whether the units stand, not whether a player gets there.
    test "nothing stands in the Techno-Core without a way in" do
      stands? = DesignedSpawns.for_world(@techno_core) != []
      way_in? = Enum.any?(Teleporters.list(), &(&1.to != nil and &1.to.world_id == @techno_core))
      assert way_in? or not stands?, "units stand in world 1982, and no pad leads there"
    end
  end

  defp done(quest), do: %{id: quest, state: 3, flags: 0, objectives: [], reset: nil}

  defp step_units(%{type: type, data: data, target_group: group}) do
    named = if type in [2, 3, 5, 12], do: [data], else: []
    grouped = if type in [8, 14, 16, 18], do: Paths.target_group_creatures(data), else: []
    Enum.reject(named ++ grouped ++ Paths.target_group_creatures(group), &(&1 in [0, nil]))
  end

  describe "Arcterra" do
    test "each quest that takes a player there is handed out or refused as listed" do
      listed = @arcterra |> Map.values() |> List.flatten()
      assert Enum.sort(listed) == Enum.sort(to_arcterra())

      for {answer, ids} <- @arcterra, id <- ids do
        got =
          case accept(id) do
            {:ok, _, _} -> :handed_out
            {:error, reason} -> reason
          end

        assert got == answer, "quest #{id}: #{got}"
      end
    end

    test "what is missing is named: the step's units, or who takes the quest" do
      # "Access the HOLOCUBE: Shiverskull Tower" (72286), and Dorian Walker
      assert [%{id: 21_118}, :receiver] = UncountedSteps.unplaced(info(10_433))
      assert [:receiver] = UncountedSteps.unplaced(info(10_434))
      # The three kinds of enemies of The Flow of Power; its Soulfrost Conduits stand
      assert [%{id: 21_273}, %{id: 21_274}, %{id: 21_275}] =
               UncountedSteps.unplaced(info(10_412))

      # Forging Ahead, Clues in the Ice: the Thought Forge, the terminals and the Caretaker stand
      for quest <- [10_425, 10_431, 10_029, 10_421],
          do: assert(UncountedSteps.unplaced(info(quest)) == [], "quest #{quest}")
    end

    test "the giver in Thayd does not list a dead end, and the refusal says why" do
      # Professor Rhoda Wellspring, Chancellor Juro Takigurian (Illium)
      for {quest, giver} <- [{10_433, 61_412}, {10_440, 61_415}] do
        assert giver in Relations.givers(quest)

        # Quest2 flag 0x400: the client offers it once it is Mentioned (state 5), after call 7945 or 7946, which the
        # client rings in Arcterra (WorldZone 4762)
        assert Info.needs_mention?(info(quest))
        refute {:new, quest} in ClientActivation.dialog(giver, %{quest => {5, []}})

        snap = BezgelorWorld.WhyFixtures.snap(%{level: 50})
        assert {:ok, reasons} = Quest.blockers(quest, snap)
        assert Enum.any?(reasons, &(&1.text =~ "not offered yet"))
      end
    end

    test "who holds one keeps it and can give it up" do
      # A call delivers these four, so abandoning one puts it back to Mentioned (state 5, `QuestLog.abandon/2`); the
      # others leave the log altogether.
      by_call = [10_413, 10_424, 10_433, 10_440]

      held = @arcterra.step_not_counted
      assert length(held) == 21
      assert length(Enum.uniq(held)) == 21
      assert by_call -- held == []

      assert Enum.sort(for q <- held, Communicator.delivered?(q), do: q) == Enum.sort(by_call)

      for quest <- held do
        steps = info(quest).objectives
        log = held(quest, List.duplicate(0, length(steps)))
        assert %{active: [%{quest_id: ^quest}]} = QuestLog.init_packet(log)
        assert {:error, :already_in_progress} = QuestLog.accept(log, quest, ctx(quest))
        assert {:ok, log, _} = QuestLog.abandon(log, quest)
        packet = QuestLog.init_packet(log)
        assert packet.active == []

        if quest in by_call do
          assert QuestLog.quest_state(log, quest) == 5

          assert [%{quest_id: ^quest, state: 5}] =
                   for(i <- packet.inactive, i.quest_id == quest, do: i)
        else
          assert QuestLog.quest_state(log, quest) == nil
          refute Enum.any?(packet.inactive, &(&1.quest_id == quest))
        end
      end
    end

    test "no other world is asked" do
      # Just Between Us (Western Grimvault): its Terminal 2112 stood nowhere either, and that is a fault to repair.
      for quest <- [7687, 9200, 10_472], do: assert(UncountedSteps.unplaced(info(quest)) == [])

      arcterra = to_arcterra()

      for quest <- Store.list(:quests),
          quest.id not in arcterra,
          quest.id not in Map.keys(@waiting),
          {:ok, info} <- [Info.get(quest.id)] do
        assert UncountedSteps.unplaced(info) == [], "quest #{quest.id}"
      end
    end
  end

  # The accept as a player of the quest's side meets it, the quests before it done.
  defp accept(quest_id) do
    info = info(quest_id)

    {race, faction} =
      if Info.field(info, :questPlayerFactionEnum) == 1, do: {5, 166}, else: {1, 167}

    done =
      for p <- info.prerequisite_quests,
          do: %{id: p, state: 3, flags: 0, objectives: [], reset: nil}

    ctx = Map.merge(ctx(quest_id), %{race: race, faction: faction})
    QuestLog.accept(QuestLog.new(done), quest_id, ctx)
  end

  # A step's marker or the receiver's place is in world 3335.
  defp to_arcterra do
    for quest <- Store.list(:quests),
        {:ok, info} <- [Info.get(quest.id)],
        places = [
          Info.field(info, :WorldLocation2IdReceiver)
          | Enum.flat_map(info.objectives, & &1.locations)
        ],
        Enum.any?(places, &match?({:ok, %{worldId: 3335}}, Store.get_world_location(&1))),
        into: MapSet.new(),
        do: quest.id
  end

  # How the client offers the quest to a player, or nil: a giver that stands somewhere, a call, an item, or, for a task
  # (type 11), its zone's own list. An imbuement (category 62) comes with the item worn (`Imbuements`), not from
  # that list. A zone without a name is no place a player can be in: WorldZone 12 has no map and no location, and holds
  # what is left of tests (Combat Training 9879, the gift components 9820 to 9827).
  @task 11
  @imbuements 62
  defp way(info, standing) do
    cond do
      LiveEventGivers.event_of(info.id) != nil -> :giver
      Enum.any?(Relations.givers(info.id), &(&1 in standing)) -> :giver
      Communicator.delivered?(info.id) -> :call
      Info.starter_items(info) != [] -> :item
      Info.field(info, :type) == @task and listed_task?(info) -> :task
      true -> nil
    end
  end

  defp listed_task?(info) do
    zone_name = Names.text(Names.text_id(:zone, Info.field(info, :worldZoneId)))

    zone_name != nil and Info.field(info, :questCategoryId) != @imbuements and
      Names.text(Info.field(info, :localizedTextIdTitle)) != nil
  end

  defp steps(ids) do
    for id <- ids,
        o <- UncountedSteps.uncounted(info(id)),
        do: {id, o.id, Map.take(o, [:type, :data, :count])}
  end

  defp standing_creatures do
    worlds =
      Enum.map(Store.get_all_spawn_zones(), & &1.world_id) ++ Map.keys(DesignedSpawns.all())

    open =
      for world <- Enum.uniq(worlds),
          {:ok, defs, _} <- [Creatures.world_spawn_defs(world)],
          spawn <- defs,
          do: spawn.creature_id

    instances =
      for file <- Path.wildcard(Application.app_dir(:bezgelor_data, "priv/data/instances/*.json")),
          spawn <- file |> File.read!() |> Jason.decode!() |> Map.get("spawns") |> List.wrap(),
          id <- creature_ids(spawn["creature_id"]),
          do: id

    MapSet.new(open ++ instances)
  end

  defp creature_ids(%{} = by_side), do: Map.values(by_side)
  defp creature_ids(id), do: List.wrap(id)
end
