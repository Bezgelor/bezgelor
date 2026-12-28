defmodule BezgelorWorld.LiveEvents.EventQuestsInSeasonTest do
  @moduledoc """
  A quest of a live event is offered only while the event is on (`BezgelorWorld.Quest.LiveEventGivers`),
  whichever way it could come: its giver, the client's own task list, a share, a communicator call, a push.
  A player who holds one keeps it.

  Shade's Eve is the case: its givers stand in Thayd and Illium all year, so its quests were offered at
  Winterfest, and a holder finds the giver and the units of the quest whatever the date. Winterfest's own givers
  come and go with the event.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.WallClock
  alias BezgelorData.Store
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.LiveEvents

  alias BezgelorWorld.Quest.{
    ClientActivation,
    HolidayDailies,
    Info,
    LiveEventGivers,
    MemoryStore,
    QuestLog,
    Relations
  }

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
