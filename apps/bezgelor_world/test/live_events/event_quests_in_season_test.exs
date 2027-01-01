defmodule BezgelorWorld.LiveEvents.EventQuestsInSeasonTest do
  @moduledoc """
  A quest of a live event is offered only while the event is on (`BezgelorWorld.Quest.LiveEventGivers`),
  whichever way it could come: its giver, the client's own task list, a share, a communicator call, a push.
  A player who holds one keeps it.

  Shade's Eve is the case: its givers stand in Thayd and Illium all year, so its quests were offered at
  Winterfest, and a holder finds the giver and the units of the quest whatever the date. Winterfest's own givers
  come and go with the event. Thayd also holds a crowd of Shade's Eve all year, 317 people: they are in view by the same
  rule (`LiveEventGivers.crowd_gate/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorCore.WallClock
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.Calendar, as: EventCalendar

  alias BezgelorWorld.Quest.{
    ClientActivation,
    HolidayDailies,
    Info,
    LiveEventGivers,
    MemoryStore,
    QuestLog,
    Relations
  }

  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Sweep.VisibilityAudit
  alias BezgelorWorld.Zone.{PlayerQuests, VisibilityGates}

  @moduletag timeout: 600_000

  @thayd 51
  @illium 22
  # WorldZone of Thayd, where the Game Facilitator's call (7277, for 9645) rings.
  @thayd_zone 122
  @dominion 166
  @exile 167

  @accepted 1
  @achieved 2
  @completed 3
  @mentioned 5

  # QuestCategory 68, and the two "Trick or Treat", which the client files under Housing.
  @shades_eve [
                9565,
                9578,
                9586,
                9587,
                9588,
                9589,
                9590,
                9591,
                9592,
                9593,
                9633,
                9645,
                9686,
                9687,
                9688
              ] ++
                [9689, 9705, 9706, 9717, 9732, 9737, 9744, 9760, 9761, 9772, 9970]
  # QuestCategory 69 without the SuperMall's two, and the two "Commercial Caroling" (Housing).
  @winterfest [
                9752,
                9753,
                9754,
                9755,
                9756,
                9757,
                9758,
                9759,
                10_034,
                10_035,
                10_414,
                10_415,
                10_416
              ] ++
                [10_417, 10_418, 10_432, 10_447, 10_448, 10_459, 10_460]
  @supermall [9829, 9830]
  @starfall [10_496, 10_502, 10_503, 10_504, 10_505, 10_506] ++ Enum.to_list(10_534..10_539)
  @zprix [10_115, 10_116, 10_117]
  @renovation [10_614, 10_615] ++ Enum.to_list(10_632..10_643)

  # The Shade's Eve quests an Exile can take in Thayd, and who gives each.
  @givers %{
    9586 => 63_140,
    9588 => 63_142,
    9590 => 63_144,
    9592 => 66_131,
    9645 => 65_383,
    9686 => 65_410,
    9688 => 65_407,
    9705 => 66_036,
    9744 => 67_347,
    9772 => 67_865
  }
  # Those a Dominion player can take in Illium. Each giver takes its quest in.
  @dominion_givers %{9587 => 63_141, 9687 => 65_409}
  # The Winterfest quests somebody gives here, and who.
  @winterfest_givers %{
    @exile => %{
      9758 => 67_511,
      10_035 => 70_909,
      10_415 => 72_417,
      10_417 => 72_264,
      10_432 => 72_335,
      10_448 => 72_518,
      10_460 => 67_507
    },
    @dominion => %{
      9759 => 67_511,
      10_034 => 70_909,
      10_414 => 72_417,
      10_416 => 72_263,
      10_418 => 72_334,
      10_447 => 72_416,
      10_459 => 67_507
    }
  }
  # Doctor Pryzraka's quest (9578) is refused for a reason of its own, but the client still marks him.
  @pryzraka 62_909
  # Another creature takes in what the Flaming Gourd gives.
  @receivers Map.put(@givers, 9744, 67_356)

  # What the steps of a held quest use, and how many of each the step asks for.
  @step_units %{
    9586 => [{[63_430], 1}, {[63_745], 6}, {[63_746], 6}],
    9587 => [{[63_430], 1}, {[63_745], 6}, {[63_746], 6}],
    9588 => [{[63_228], 15}],
    9590 => [{[62_672], 12}],
    9592 => [{[67_382], 1}, {[63_388, 63_389, 63_390, 63_391], 15}],
    9686 => [{[65_430], 8}],
    9687 => [{[65_425], 8}],
    9688 => [{[65_411], 1}, {[65_412], 1}, {[65_413], 1}, {[65_415], 1}],
    9705 => [{[66_038], 1}],
    9744 => [{[67_348], 1}]
  }

  # Shade's Eve's crowd in Thayd: who, how many stand there, and the Exile quest whose holder sees them out of season.
  @hooligan 62_672
  @revelers [63_388, 63_389, 63_390, 63_391]
  @crowd [
    {[@hooligan, 65_078], 150, 9590},
    {@revelers, 129, 9592},
    {[66_008, 66_009, 66_011, 66_012, 66_016, 66_018], 24, 9688},
    {[67_980, 67_981, 67_983, 67_984, 67_985, 68_020, 68_021, 68_022, 68_032] ++
       [66_028, 66_029, 66_030, 66_031, 67_395], 14, nil}
  ]
  # Its objects for Settlers in Algoroc, Celestion and Galeras, which no quest names: how many of each stand there.
  @settler_objects %{
    65_201 => 1,
    65_205 => 14,
    65_209 => 2,
    65_326 => 2,
    65_342 => 21,
    65_343 => 63,
    65_346 => 1
  }
  # The player of the report, beside the Uncut Topiary of Tremor Ridge.
  @tremor_ridge {3694.1, -1026.7, -4596.1}
  # The Revelers' own prerequisiteIdVisibility.
  @revelers_seen 31_361
  @peddler_cal 68_080

  # Beside Lyratha Pricklethorn (63140) in Shindig Hollow.
  @lyratha 63_140
  @hollow {3702.0, -838.4, -1650.0}

  setup do
    keys = [
      :live_events,
      :live_event_calendar_on,
      :live_event_overrides,
      :communicator_call_gap_ms
    ]

    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}

    on_exit(fn ->
      WallClock.reset!()

      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    Application.put_env(:bezgelor_world, :live_events, [])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)
    :ok
  end

  describe "which quests belong to which event" do
    test "the client's holiday categories, and the steps that need an event's decoration" do
      by_event =
        LiveEventGivers.index()
        |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
        |> Map.new(fn {event, quests} -> {event, Enum.sort(quests)} end)

      assert by_event == %{
               "shades_eve" => @shades_eve,
               "winterfest" => @winterfest,
               "supermall" => @supermall,
               "starfall" => @starfall,
               "hoverboard_zprix" => @zprix,
               "residence_renovation" => @renovation
             }
    end

    test "every quest the client files under a live event has one" do
      live =
        for category <- Store.list(:quest_categories),
            String.starts_with?(category.description, "Live Events - "),
            into: %{},
            do: {row_id(category), category.description}

      assert map_size(live) == 6

      homeless =
        for quest <- Store.list(:quests),
            description = live[quest.questCategoryId],
            LiveEventGivers.event_of(row_id(quest)) == nil,
            do: {row_id(quest), description}

      assert homeless == []
    end

    test "the givers held back are those that stand all year and mark an offer" do
      gated = for {_quest, giver} <- @givers, do: giver

      for giver <- [@pryzraka | gated] do
        assert {:event_giver, ["shades_eve"], [_ | _]} = VisibilityGates.gate(giver)
      end

      # Winterfest's stand only while it is on: the Delivery Clerk, the Troubleshooter, the Cheer Coordinator,
      # Papa Phineas. The client itself keeps the offers of the effigy engineers and Doc Zemmet back.
      for giver <- [67_511, 70_909, 67_507, 68_648, 68_652, 66_082, 66_258, 71_683],
          do: assert(VisibilityGates.gate(giver) == nil)
    end

    # A holder sees them out of season: for the hand-in, and for a step of any quest that names one.
    test "a giver held back is in view for every step and hand-in that names it" do
      held_back =
        for {quest, _event} <- LiveEventGivers.index(),
            giver <- Relations.givers(quest),
            LiveEventGivers.giver_gate(giver) != nil,
            into: MapSet.new(),
            do: giver

      assert MapSet.size(held_back) > 5

      quests =
        for quest <- Store.list(:quests),
            id = row_id(quest),
            {:ok, info} <- [Info.get(id)],
            steps = Enum.flat_map(info.objectives, &named_units(Map.put(&1, :quest_id, id))),
            Enum.any?(steps ++ Relations.receivers(id), &MapSet.member?(held_back, &1)),
            do: %{id: id, info: info, title: "", zone: nil}

      assert length(quests) > 5

      failures =
        for failure <- VisibilityAudit.run(quests).failures,
            Enum.any?(failure.units, &MapSet.member?(held_back, &1.creature_id)),
            do: failure

      assert failures == [], Enum.map_join(failures, "\n", &VisibilityAudit.format/1)
    end
  end

  describe "the crowd that stands all year" do
    test "each is gated by the event and its quests, and the vendor is not among them" do
      for {creatures, _count, quest} <- @crowd, creature <- creatures do
        assert {:event_giver, ["shades_eve"], quests} = VisibilityGates.gate(creature)
        if quest, do: assert(quest in quests), else: assert(quests == [])
        for held <- quests, do: assert(LiveEventGivers.event_of(held) == "shades_eve")
      end

      assert VisibilityGates.gate(@peddler_cal) == nil
    end

    test "the event's list names each of them once, and nobody else" do
      listed =
        for row <- LiveEvents.get("shades_eve").crowd, creature <- row.creature_ids, do: creature

      crowd = for {creatures, _, _} <- @crowd, creature <- creatures, do: creature
      assert Enum.sort(listed) == Enum.sort(crowd ++ Map.keys(@settler_objects))
    end

    test "a row of the list that isn't right is left out with a line in the log, and the others stay" do
      good = %{"creature_ids" => [1, 2], "quest_ids" => [9590]}

      for bad <- [
            "x",
            nil,
            %{},
            %{"creature_ids" => 5, "quest_ids" => []},
            %{"creature_ids" => [], "quest_ids" => []},
            %{"creature_ids" => ["5"], "quest_ids" => []},
            %{"creature_ids" => [5]},
            %{"creature_ids" => [5], "quest_ids" => 9590}
          ] do
        log =
          capture_log(fn ->
            assert LiveEvents.parse_crowd("shades_eve", [bad, good]) ==
                     [%{creature_ids: [1, 2], quest_ids: [9590]}]
          end)

        assert log =~ "a crowd row of shades_eve is not right", inspect(bad)
      end

      assert capture_log(fn -> assert LiveEvents.parse_crowd("shades_eve", %{}) == [] end) =~
               "is no list"
    end

    test "no quest names one of them whose holder would not see them" do
      named =
        for {creatures, _count, _quest} <- @crowd,
            creature <- creatures,
            groups = Relations.target_groups(creature),
            quest <- Store.list(:quests),
            id = row_id(quest),
            {:ok, info} <- [Info.get(id)],
            Enum.any?(info.objectives, &(&1.data == creature or &1.target_group in groups)) or
              creature in Relations.receivers(id) or creature in Relations.givers(id),
            do: {id, creature}

      for id <- [9590, 9592], do: assert(List.keymember?(named, id, 0), "#{id} names nobody")

      for {quest, creature} <- named do
        {:event_giver, _events, quests} = VisibilityGates.gate(creature)
        assert quest in quests, "#{quest} names #{creature}, and its holder does not see them"
      end
    end

    # So the event's gate can take its place.
    test "the client's own condition on the Revelers holds for everybody" do
      logs =
        for state <- [@accepted, @achieved, @completed],
            do: QuestLog.new([%{id: 9592, state: state, objectives: [0, 0]}])

      for log <- [QuestLog.new() | logs],
          do: assert(Prerequisite.met?(@revelers_seen, %{quests: log}))
    end
  end

  describe "taking one" do
    test "Winterfest on, Shade's Eve off: only Winterfest's" do
      LiveEvents.override("winterfest", :on)

      for {quest, giver} <- @givers do
        assert {:error, :event_closed} = accept(quest, [giver])
        assert ClientActivation.dialog(giver, %{}) |> Enum.filter(&match?({:new, _}, &1)) == []
      end

      for {faction, quests} <- @winterfest_givers, {quest, giver} <- quests do
        # Twelve of them rotate: the clock is moved to a day that offers the quest.
        day = day_offering(quest, faction)
        WallClock.put_offset!(DateTime.diff(day, DateTime.utc_now(), :millisecond))

        assert {^quest, {:ok, _, _}} =
                 {quest, accept(quest, [giver], level: 15, faction: faction, now: day)}

        assert {:new, quest} in ClientActivation.dialog(giver, %{}),
               "#{giver} does not offer #{quest}"
      end
    end

    test "those are all the Winterfest quests a unit of the event gives" do
      standing = for %{creature_id: id} <- LiveEvents.event_spawn_defs("winterfest"), do: id

      given =
        for quest <- @winterfest, Enum.any?(Relations.givers(quest), &(&1 in standing)), do: quest

      assert given ==
               @winterfest_givers |> Map.values() |> Enum.flat_map(&Map.keys/1) |> Enum.sort()

      assert length(given) == 14
    end

    test "Shade's Eve on, Winterfest off: only Shade's Eve's" do
      LiveEvents.override("shades_eve", :on)

      for {quest, giver} <- @givers do
        assert {:ok, log, _} = accept(quest, [giver])
        assert QuestLog.quest_state(log, quest) == @accepted
      end

      for quest <- @winterfest, do: assert({:error, :event_closed} = accept(quest, [67_507]))
    end

    test "no other way in while the event is off" do
      # The client's own task list asks with no giver near; a share and a push need none.
      assert {:error, :event_closed} = accept(9586, [])
      assert {:error, :event_closed} = accept(9586, [], shared: true)
      assert {:error, :event_closed} = QuestLog.push(QuestLog.new(), 9586, ctx([], []))
      assert {:error, :event_closed} = accept(9752, [])

      # A daily done in season does not come back with the daily reset.
      yesterday = DateTime.add(DateTime.utc_now(), -86_400, :second)
      done = QuestLog.new([%{id: 9586, state: @completed, reset: yesterday}])
      assert {:error, :event_closed} = QuestLog.accept(done, 9586, ctx([@lyratha], []))

      LiveEvents.override("shades_eve", :on)
      assert {:ok, _, _} = QuestLog.accept(done, 9586, ctx([@lyratha], []))
      assert {:ok, _, _} = QuestLog.push(QuestLog.new(), 9586, ctx([], []))
    end

    test "/c why names the event" do
      snap = %{
        log: QuestLog.new(),
        character: %{level: 20, race: 1, class: 1, faction_id: @exile},
        level: 20,
        unit: %{},
        visible: []
      }

      {:ok, reasons} = BezgelorWorld.Why.Quest.blockers(9586, snap)
      assert Enum.any?(reasons, &(&1.text =~ "Shade's Eve"))

      LiveEvents.override("shades_eve", :on)
      assert {:ok, []} = BezgelorWorld.Why.Quest.blockers(9586, snap)
    end
  end

  describe "the Game Facilitator's call (7277, Rock 'Em Shock 'Em 9645)" do
    setup do
      Application.put_env(:bezgelor_world, :communicator_call_gap_ms, 0)
      :ok
    end

    test "rings in Thayd only while Shade's Eve is on" do
      {info, _out} = in_thayd()
      refute 7277 in rung(info)

      LiveEvents.override("shades_eve", :on)
      {info, _out} = in_thayd()
      assert 7277 in rung(info)
    end

    test "rings where the player stands when the event starts, and is taken back when it ends" do
      {info, _out} = in_thayd()

      LiveEvents.override("shades_eve", :on)
      info = until_rung(info, 7277)

      {info, _} = PlayerQuests.communicator_action(info, 9645, true)
      assert QuestLog.quest_state(info.quests, 9645) == @mentioned

      LiveEvents.override("shades_eve", :off)
      {info, out} = PlayerQuests.live_events_changed(info)
      assert QuestLog.quest_state(info.quests, 9645) == nil
      assert Enum.any?(out, &match?({:player, :server_quest_state_change, _}, &1))

      # The client's own word that it rang does not bring it back.
      {info, _} = PlayerQuests.communicator_action(info, 9645, true)
      assert QuestLog.quest_state(info.quests, 9645) == nil
    end

    test "a call kept from last season is not in the log at login, and is there again next season" do
      id = character()
      save(id, 9645, @mentioned, [0])
      assert QuestLog.quest_state(PlayerQuests.load(%{id: id}), 9645) == nil

      LiveEvents.override("shades_eve", :on)
      assert QuestLog.quest_state(PlayerQuests.load(%{id: id}), 9645) == @mentioned
    end

    test "an abandoned one is a call again only in season" do
      held = QuestLog.new([%{id: 9645, state: @accepted, objectives: [1]}])

      assert {:ok, log, _} = QuestLog.abandon(held, 9645)
      assert QuestLog.quest_state(log, 9645) == nil

      LiveEvents.override("shades_eve", :on)
      assert {:ok, log, _} = QuestLog.abandon(held, 9645)
      assert QuestLog.quest_state(log, 9645) == @mentioned
    end

    test "a login with the quest in hand changes nothing" do
      id = character()
      save(id, 9645, @accepted, [1])
      assert QuestLog.quest_state(PlayerQuests.load(%{id: id}), 9645) == @accepted
    end
  end

  describe "in Thayd" do
    setup do
      {:ok, zone: start_zone(world_id: @thayd, load_timeout: 120_000)}
    end

    test "a giver, and with it the mark over the head, comes and goes with the event for a player who is there",
         %{zone: zone} do
      guid = come_in(zone, character(), @hollow)
      for giver <- hub(), do: refute(sees?(zone, guid, giver), "#{giver} is in view off season")

      # Winterfest starts: its people come, Shade's Eve's do not.
      LiveEvents.override("winterfest", :on)
      sync(zone)
      assert sees?(zone, guid, 67_507)
      for giver <- hub(), do: refute(sees?(zone, guid, giver), "#{giver} came with Winterfest")

      [lyratha] = units(zone, @lyratha)
      collect_packets(300)
      LiveEvents.override("shades_eve", :on)
      sync(zone)
      for giver <- hub(), do: assert(sees?(zone, guid, giver), "#{giver} did not come")
      assert sees?(zone, guid, 67_507)
      # On the wire: she is created for the client, which marks her by its own tables.
      assert created?(collect_packets(500), lyratha)

      LiveEvents.override("shades_eve", :off)
      sync(zone)
      for giver <- hub(), do: refute(sees?(zone, guid, giver), "#{giver} stayed")
      assert sees?(zone, guid, 67_507)
      assert destroyed?(collect_packets(500), lyratha)

      LiveEvents.override("winterfest", :off)
      sync(zone)
      refute sees?(zone, guid, 67_507)
      assert script_errors(zone) == []
    end

    test "a quest taken in season is still the player's when the event ends, giver and all", %{
      zone: zone
    } do
      LiveEvents.override("shades_eve", :on)
      sync(zone)
      id = character()
      guid = come_in(zone, id, @hollow)
      other = come_in(zone, character(), @hollow)

      Instance.quest_accept(zone, guid, 9586)
      assert eventually(fn -> state(id, 9586) == @accepted end, 5_000)

      LiveEvents.override("shades_eve", :off)
      sync(zone)
      assert state(id, 9586) == @accepted
      assert sees?(zone, guid, @lyratha)
      refute sees?(zone, guid, @givers[9592])
      refute sees?(zone, other, @lyratha)

      # Given up out of season, it is gone, and she with it: it cannot be taken again.
      Instance.quest_abandon(zone, guid, 9586)
      assert eventually(fn -> state(id, 9586) == nil end, 5_000)
      refute sees?(zone, guid, @lyratha)
      Instance.quest_accept(zone, guid, 9586)
      sync(zone)
      assert state(id, 9586) == nil
      assert script_errors(zone) == []
    end

    test "Shade's Eve's crowd is there for everybody in season, and out of season for the holder of its quest",
         %{zone: zone} do
      other = come_in(zone, character(), @hollow)

      holders =
        for {creatures, _count, quest} <- @crowd,
            quest != nil,
            {state, progress} <- [{@accepted, [0, 0, 0, 0]}, {@achieved, done(quest)}] do
          id = character()
          save(id, quest, state, progress)
          {come_in(zone, id, @hollow), creatures}
        end

      out_of_season = fn ->
        assert in_view(zone, other) == [0, 0, 0, 0]

        for {guid, theirs} <- holders,
            do:
              assert(
                in_view(zone, guid) ==
                  for({who, count, _} <- @crowd, do: if(who == theirs, do: count, else: 0))
              )
      end

      out_of_season.()

      LiveEvents.override("shades_eve", :on)
      sync(zone)

      for guid <- [other | Enum.map(holders, &elem(&1, 0))],
          do: assert(in_view(zone, guid) == [150, 129, 24, 14])

      LiveEvents.override("shades_eve", :off)
      sync(zone)
      out_of_season.()
      assert script_errors(zone) == []
    end

    test "its objects for Settlers are out of view outside the event", %{zone: zone} do
      guid = come_in(zone, character(), @tremor_ridge, active_path: 1)

      in_view = fn ->
        Map.new(@settler_objects, fn {c, _} -> {c, length(seen(zone, guid, c))} end)
      end

      none = Map.new(@settler_objects, fn {c, _} -> {c, 0} end)

      LiveEvents.override("winterfest", :on)
      sync(zone)
      assert in_view.() == none

      LiveEvents.override("shades_eve", :on)
      sync(zone)
      assert in_view.() == @settler_objects

      LiveEvents.override("shades_eve", :off)
      sync(zone)
      assert in_view.() == none
      assert script_errors(zone) == []
    end

    test "by the shipped calendar the crowd and the offers come on 19 October and leave after 2 November, with no restart",
         %{zone: zone} do
      {:ok, clock} = Agent.start_link(fn -> ~U[2026-10-19 06:59:59Z] end)

      calendar =
        start_supervised!(
          {EventCalendar,
           name: nil, interval_ms: 3_600_000, clock: fn -> Agent.get(clock, & &1) end}
        )

      at = fn time ->
        Agent.update(clock, fn _ -> time end)
        send(calendar, :check)
        :sys.get_state(calendar)
        sync(zone)
      end

      id = character()
      guid = come_in(zone, id, @hollow)
      holder = character()
      save(holder, 9590, @accepted, [0])
      holding = come_in(zone, holder, @hollow)

      at.(~U[2026-10-19 06:59:59Z])
      assert in_view(zone, guid) == [0, 0, 0, 0]
      refute sees?(zone, guid, @lyratha)
      Instance.quest_accept(zone, guid, 9586)
      sync(zone)
      assert state(id, 9586) == nil

      at.(~U[2026-10-19 07:00:00Z])
      for player <- [guid, holding], do: assert(in_view(zone, player) == [150, 129, 24, 14])
      assert sees?(zone, guid, @lyratha)
      Instance.quest_accept(zone, guid, 9586)
      assert eventually(fn -> state(id, 9586) == @accepted end, 5_000)

      at.(~U[2026-11-03 07:59:59Z])
      assert in_view(zone, guid) == [150, 129, 24, 14]

      # Over: each keeps the people of the quest in hand, and only those.
      at.(~U[2026-11-03 08:00:00Z])
      assert in_view(zone, guid) == [0, 0, 0, 0]
      assert in_view(zone, holding) == [150, 0, 0, 0]
      assert sees?(zone, guid, @lyratha)
      refute sees?(zone, holding, @lyratha)

      # Given up, they are gone too.
      Instance.quest_abandon(zone, holding, 9590)
      assert eventually(fn -> in_view(zone, holding) == [0, 0, 0, 0] end, 3_000)
      assert script_errors(zone) == []
    end

    test "once its quest is handed in the crowd is gone", %{zone: zone} do
      id = character()
      save(id, 9590, @achieved, done(9590))
      [%{entity: %{position: {x, y, z}}}] = units(zone, @givers[9590])
      guid = come_in(zone, id, {x + 1.5, y, z})
      assert [150, 0, 0, 0] = in_view(zone, guid)

      Instance.quest_complete(zone, guid, 9590, 0, false)
      assert eventually(fn -> state(id, 9590) == @completed end, 5_000)
      assert eventually(fn -> in_view(zone, guid) == [0, 0, 0, 0] end, 3_000)
      assert script_errors(zone) == []
    end

    test "a player who does not see a Hooligan is sent nothing of him, also while he fights", %{
      zone: zone
    } do
      # The one nearest to Shindig Hollow, and both players beside him.
      {hx, _, hz} = @hollow

      hooligan =
        zone
        |> units(@hooligan)
        |> Enum.min_by(fn %{entity: %{position: {a, _, b}}} ->
          :math.pow(a - hx, 2) + :math.pow(b - hz, 2)
        end)

      {x, y, z} = hooligan.entity.position
      beside = {x + 3.0, y, z}
      crowd = for {who, _, _} <- @crowd, c <- who, unit <- units(zone, c), do: unit.entity.guid

      them = enter(zone, connection(mailbox()), id: character(), position: beside)
      id = character()
      save(id, 9590, @accepted, [0])
      holder = enter(zone, connection(mailbox()), id: id, position: beside, health: 1_000_000)

      # Out of season the holder of the Hooligans' quest is sent him on entering, and the other player nobody of the crowd.
      # (The holder's client then has the creatures around it, so it is told of them.)
      {at_entry, seen} = entry_view(zone, holder, beside)
      assert created?(at_entry, hooligan), "the holder is not sent him on entering"
      watch(zone, holder, seen)

      {at_entry, seen} = entry_view(zone, them, beside)
      assert MapSet.size(seen) > 0
      refute Enum.any?(seen, &(&1 in crowd)), "the other player has somebody of the crowd"

      assert for(
               {:server_entity_create, <<unit::little-32, _::binary>>} <- at_entry,
               unit in crowd,
               do: unit
             ) == [],
             "the other player is sent somebody of the crowd on entering"

      # The event starts: he comes for the other player, and not a second time for the holder.
      mail(zone, holder)
      LiveEvents.override("shades_eve", :on)
      sync(zone)
      assert created?(mail(zone, them), hooligan), "the other player is not sent him at the start"
      refute created?(mail(zone, holder), hooligan), "the holder is sent him twice"

      # It ends: he goes for the other player alone.
      LiveEvents.override("shades_eve", :off)
      sync(zone)
      assert destroyed?(mail(zone, them), hooligan), "the other player keeps him"
      refute destroyed?(mail(zone, holder), hooligan), "the holder loses him"

      # He fights the holder, and the holder's client is told, in packets that name him.
      guid = hooligan.entity.guid
      damage(zone, guid, holder, 1)
      Process.sleep(4_000)
      told = for {op, data} <- mail(zone, holder), names?(data, [guid]), do: op
      assert told != [], "the holder is told nothing of the fight"

      assert for({op, data} <- mail(zone, them), names?(data, crowd), do: op) == [],
             "the other player is told of somebody of the crowd"

      assert script_errors(zone) == []
    end

    test "out of season every held quest has its units, and is handed in", %{zone: zone} do
      for {quest, receiver} <- @receivers,
          do: finish_out_of_season(zone, quest, @givers[quest], receiver, active_path: 3)

      assert script_errors(zone) == []
    end
  end

  test "in Illium the two Dominion quests are finished out of season as well" do
    zone = start_zone(world_id: @illium, load_timeout: 120_000)

    for {quest, giver} <- @dominion_givers,
        do: finish_out_of_season(zone, quest, giver, giver, faction_id: @dominion)

    assert script_errors(zone) == []
  end

  # A player who holds the quest off season finds its units and who takes it in, hands it in, and then has no more
  # of the giver.
  defp finish_out_of_season(zone, quest, giver, receiver, character) do
    id = character()
    save(id, quest, @accepted, [0, 0, 0, 0])
    [%{entity: %{position: {x, y, z}}} | _] = units(zone, receiver)
    guid = come_in(zone, id, {x + 1.5, y, z}, character)

    assert sees?(zone, guid, receiver), "#{quest}: #{receiver} is not there to take it in"

    for {creatures, count} <- Map.get(@step_units, quest, []) do
      found = for c <- creatures, unit <- seen(zone, guid, c), do: unit

      assert length(found) >= count,
             "#{quest}: #{length(found)} of #{count} #{inspect(creatures)}"
    end

    Instance.leave(zone, guid)
    save(id, quest, @achieved, done(quest))
    guid = come_in(zone, id, {x + 1.5, y, z}, character)
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(fn -> state(id, quest) == @completed end, 5_000),
           "#{quest} was not handed in to #{receiver}"

    # Then the giver has nothing more for this player until the event.
    assert eventually(fn -> not sees?(zone, guid, giver) end, 3_000),
           "#{quest}: #{giver} stayed after the hand-in"

    Instance.leave(zone, guid)
  end

  # -- the quest log -----------------------------------------------------------------------

  defp accept(quest, visible, opts \\ []),
    do: QuestLog.accept(QuestLog.new(), quest, ctx(visible, opts))

  defp ctx(visible, opts) do
    %{
      visible_creatures: MapSet.new(visible),
      level: opts[:level] || 50,
      race: 1,
      class: 1,
      faction: opts[:faction] || @exile,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      shared: opts[:shared] || false,
      now: opts[:now] || DateTime.utc_now()
    }
  end

  # Noon of the first day from today on which the quest can be taken; a daily of a rotation comes up within days.
  defp day_offering(quest, faction) do
    today = DateTime.to_date(DateTime.utc_now())

    Enum.find_value(0..30, fn n ->
      noon = today |> Date.add(n) |> DateTime.new!(~T[12:00:00])
      if HolidayDailies.available?(quest, faction, noon, QuestLog.new()), do: noon
    end) || flunk("no day of the next month offers #{quest}")
  end

  defp done(quest) do
    {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
    Enum.map(info.objectives, &BezgelorWorld.Quest.Info.max_progress/1)
  end

  defp in_thayd do
    character = %{id: character(), level: 14, race: 1, class: 1, faction_id: @exile}
    info = %{character: character, quests: QuestLog.new()}

    # One call rings at a zone entry: enter often enough for every call that is open.
    Enum.reduce(1..30, {info, []}, fn _, {info, _} ->
      PlayerQuests.zone_entered(info, @thayd, @thayd_zone)
    end)
  end

  defp until_rung(info, call) do
    info =
      Enum.reduce(1..30, info, fn _, info ->
        info |> PlayerQuests.live_events_changed() |> elem(0)
      end)

    assert call in rung(info)
    info
  end

  defp rung(info), do: Map.get(info, :rung_calls, MapSet.new())

  # -- the player in the zone ----------------------------------------------------------------

  defp character do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp save(id, quest, state, objectives) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp come_in(zone, id, position, character \\ []) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 20] ++ character
      )

    sync(zone)
    guid
  end

  # The event's change is a cast to the zone: a call after it is answered once it is done.
  defp sync(zone), do: Instance.info(zone)

  defp hub, do: [@pryzraka | Map.values(@givers)]

  defp units(zone, creature) do
    creatures_of(zone, creature, {3850.0, -840.0, -2000.0}, 20_000.0)
  end

  defp seen(zone, guid, creature) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.reject(units(zone, creature), &MapSet.member?(hidden, &1.entity.guid))
  end

  defp sees?(zone, guid, creature), do: seen(zone, guid, creature) != []

  # How many of each part of `@crowd` the player sees.
  defp in_view(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    for {creatures, _count, _quest} <- @crowd do
      creatures
      |> Enum.flat_map(&units(zone, &1))
      |> Enum.count(&(not MapSet.member?(hidden, &1.entity.guid)))
    end
  end

  # A process that keeps what a `connection/1` sends it, for a test with two players.
  defp mailbox, do: spawn_link(fn -> keep([]) end)

  defp keep(got) do
    receive do
      {:connection_message, {:read, from, ref}} ->
        send(from, {ref, Enum.reverse(got)})
        keep([])

      {:sent, op, data, verdict} ->
        keep([{op, data, verdict} | got])

      _ ->
        keep(got)
    end
  end

  # What a client is sent of the creatures around it as it enters, and which they are. A real connection does this itself
  # (`WorldEntryHandler`), a `connection/1` does not.
  defp entry_view({world_id, instance_id} = zone, guid, position) do
    sync(zone)
    session = %{entity_guid: guid, instance_id: instance_id}
    {packets, %{visible_creatures: seen}} = CreatureView.enter_world(session, world_id, position)
    CreatureView.clear(session)
    {packets, seen}
  end

  # The player's client has these creatures, so the zone tells it what they do.
  defp watch(zone, guid, creatures) do
    connection = client(zone, guid)
    on_exit(fn -> CreatureViewers.remove_all(connection) end)
    Enum.each(creatures, &CreatureViewers.add(&1, connection))
  end

  defp client({world_id, instance_id}, guid) do
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    state.player_info[guid].connection
  end

  # What the player's client was sent since the last look, each packet accepted by it. The question goes behind the
  # zone's packets (`ScriptCase.mark_packets/2`).
  defp mail(zone, guid) do
    ref = make_ref()
    send(client(zone, guid), {:read, self(), ref})
    assert_receive {^ref, packets}, 60_000

    for {op, data, verdict} <- packets do
      assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
      {op, data}
    end
  end

  defp names?(data, guids),
    do: Enum.any?(guids, &(:binary.match(data, <<&1::little-32>>) != :nomatch))

  defp created?(packets, %{entity: %{guid: guid}}),
    do: Enum.any?(packets, &match?({:server_entity_create, <<^guid::little-32, _::binary>>}, &1))

  defp destroyed?(packets, %{entity: %{guid: guid}}),
    do: Enum.any?(packets, &match?({:server_entity_destroy, <<^guid::little-32, _::binary>>}, &1))

  # The creatures a step asks the player to use, talk to or kill.
  defp named_units(objective) do
    case Knowledge.plan(objective) do
      {kind, ids} when kind in [:activate, :talk, :kill] and is_list(ids) -> ids
      _ -> []
    end
  end

  defp row_id(row), do: Map.get(row, :id) || Map.get(row, :ID)
end
