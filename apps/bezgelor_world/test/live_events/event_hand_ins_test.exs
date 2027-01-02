defmodule BezgelorWorld.LiveEvents.EventHandInsTest do
  @moduledoc """
  A quest of a live event finished in time is handed in after the event's end
  (`BezgelorWorld.Zone.LiveEventHooks`, docs/design/live-events.md, "After the end"): the units that take in a
  quest stay, for the player who has such a quest finished and for nobody else.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{TimeScale, WallClock}
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.{ClientEntityInteract, ServerDialogStart}
  alias BezgelorWorld.{CreatureViewers, LiveEvents}
  alias BezgelorWorld.Group.QuestShare
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.LiveEvents.Calendar

  alias BezgelorWorld.Quest.{
    ClientActivation,
    HolidayDailies,
    Info,
    LiveEventGivers,
    MemoryStore,
    QuestLog,
    Relations
  }

  alias BezgelorWorld.Zone.{Creatures, LiveEventHooks}

  @moduletag timeout: 600_000

  @illium 22
  @thayd 51
  @mall 3094
  @dominion 166
  @exile 167

  @accepted 1
  @achieved 2
  @completed 3

  # The quests an event's unit takes in, and which: the 14 of Winterfest and the SuperMall's two, which
  # Papa Phineas (the SuperMall's unit) gives and takes in in the cities.
  @receivers %{
    @thayd => %{
      9758 => 67_511,
      9830 => 68_652,
      10_035 => 70_909,
      10_415 => 72_417,
      10_417 => 72_264,
      10_432 => 72_335,
      10_448 => 72_518,
      10_460 => 67_507
    },
    @illium => %{
      9759 => 67_511,
      9829 => 68_648,
      10_034 => 70_909,
      10_414 => 72_417,
      10_416 => 72_263,
      10_418 => 72_334,
      10_447 => 72_416,
      10_459 => 67_507
    }
  }
  @faction %{@thayd => @exile, @illium => @dominion}
  @phineas %{@thayd => {68_652, 9830}, @illium => {68_648, 9829}}

  # Characters that give and take in two quests, one for each faction.
  @twins %{
    67_507 => [10_459, 10_460],
    67_511 => [9758, 9759],
    70_909 => [10_034, 10_035],
    72_417 => [10_414, 10_415]
  }

  # Consumerism Converts (Exile): the Potential Customer Acquisitor in Shindig Hollow takes it in. Its one step
  # counts six of 72383.
  @converts 10_417
  @acquisitor 72_264
  @salesbot 72_585

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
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

  describe "the units a world keeps" do
    test "with every event off: the ones that take in a quest, each at its own place" do
      for {world, quests} <- @receivers do
        state = synced(world)
        assert Enum.sort(creatures(state)) == quests |> Map.values() |> Enum.sort()

        # All of them are kept for the quests they take in, and the quests are these.
        assert MapSet.new(Map.keys(state.event_hand_ins)) ==
                 MapSet.new(Map.keys(state.zone_creatures.creatures))

        for {quest, receiver} <- quests do
          assert [unit] = of(state, receiver)
          assert quest in state.event_hand_ins[unit.entity.guid]
        end

        LiveEvents.override("winterfest", :on)
        on = synced(world)

        for {_quest, receiver} <- quests do
          assert [unit] = of(state, receiver)
          assert [same] = of(on, receiver)
          assert unit.entity.position == same.entity.position
          assert unit.entity.rotation == same.entity.rotation
        end

        LiveEvents.override("winterfest", :off)
      end
    end

    test "each of them comes back when it is killed, with the event on or off, and no other unit is changed" do
      for mode <- [:on, :off], world <- [@illium, @thayd] do
        LiveEvents.override("winterfest", mode)
        state = synced(world)

        # (The index of `live_event` counts in each world by itself.)
        own =
          for %{world_id: ^world} = spawn_def <- LiveEvents.event_spawn_defs("winterfest"),
              into: %{},
              do: {spawn_def.live_event, spawn_def}

        for {_guid, %{spawn_def: spawn_def}} <- state.zone_creatures.creatures do
          expected =
            if spawn_def.creature_id in receivers(world),
              do: 30_000,
              else: own[spawn_def.live_event].respawn_time_ms

          assert spawn_def.respawn_time_ms == expected, "#{spawn_def.creature_id} (#{mode})"
        end
      end
    end

    test "none of them has a shop" do
      for {_world, quests} <- @receivers, {_quest, receiver} <- quests do
        refute match?({:ok, _}, Store.get_vendor_by_creature(receiver))
      end
    end

    test "with both events on: their units as they are placed, and none is kept from anyone" do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)

      for world <- [@illium, @thayd] do
        state = synced(world)
        assert Enum.sort(creatures(state)) == placed(world)
        assert state.event_hand_ins == %{}
      end
    end

    test "with Winterfest on and the mall shut: its units, and Papa Phineas kept for his quest alone" do
      LiveEvents.override("winterfest", :on)

      for {world, {phineas, quest}} <- @phineas do
        state = synced(world)
        refute phineas in placed(world)
        assert Enum.sort(creatures(state)) == Enum.sort([phineas | placed(world)])
        assert Relations.given_by(phineas) == [quest]

        assert [%{entity: %{guid: guid}}] = of(state, phineas)
        assert state.event_hand_ins == %{guid => Relations.received_by(phineas)}
        assert quest in state.event_hand_ins[guid]
      end
    end

    test "the same units stand through the end and the return, one of each" do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)
      on = synced(@thayd)
      all = Map.keys(on.zone_creatures.creatures)

      LiveEvents.override("winterfest", :off)
      LiveEvents.override("supermall", :off)
      {off, []} = LiveEventHooks.sync(on)
      kept = Map.keys(off.zone_creatures.creatures)
      assert length(kept) == map_size(@receivers[@thayd])
      assert kept -- all == []

      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :on)
      {again, added} = LiveEventHooks.sync(off)
      assert Enum.sort(creatures(again)) == Enum.sort(creatures(on))
      assert length(added) == length(all) - length(kept)
      assert kept -- Map.keys(again.zone_creatures.creatures) == []
      assert again.event_hand_ins == %{}
    end

    test "a unit the event had set aside is back at its own place after the end" do
      LiveEvents.override("winterfest", :on)
      on = synced(@thayd)
      [%{entity: %{guid: guid}}] = of(on, @acquisitor)

      aside =
        update_in(on.zone_creatures.creatures[guid].spawn_def, &%{&1 | position: [1.0, 2.0, 3.0]})

      LiveEvents.override("winterfest", :off)
      {off, [moved]} = LiveEventHooks.sync(aside)
      assert [%{entity: %{guid: ^moved, position: position}}] = of(off, @acquisitor)
      assert [%{position: own}] = defs(@thayd, @acquisitor)
      assert Tuple.to_list(position) == own
    end

    test "the rule is any event's: a unit of an event of another name that takes in a quest stays" do
      # Lyratha Pricklethorn takes in Shade's Eve's 9586; the salesbot of the same event takes in nothing.
      with_event("a_fair", [63_140, @salesbot])

      LiveEvents.override("a_fair", :on)
      on = synced(@thayd)
      assert 63_140 in creatures(on) and @salesbot in creatures(on)

      LiveEvents.override("a_fair", :off)
      {off, []} = LiveEventHooks.sync(on)
      assert [lyratha] = of(off, 63_140)
      assert 9586 in off.event_hand_ins[lyratha.entity.guid]
      assert of(off, @salesbot) == []
    end
  end

  describe "nothing new from them" do
    test "a player with one quest finished is not offered the other of the same character, nor given it" do
      for {creature, pair} <- @twins, {held, other} <- [List.to_tuple(pair), swap(pair)] do
        faction = if other in Map.keys(@receivers[@thayd]), do: @exile, else: @dominion

        # On a day the event would offer it: with the event on it does, so the event is what decides below.
        LiveEvents.override("winterfest", :on)
        day = day_offering(other, faction)
        WallClock.put_offset!(DateTime.diff(day, DateTime.utc_now(), :millisecond))
        log = QuestLog.new([quest(held, @achieved, done(held))])
        client = %{held => {@achieved, done(held)}}

        assert {:new, other} in ClientActivation.dialog(creature, client)
        assert {:ok, _, _} = QuestLog.accept(log, other, ctx(creature, faction, day))

        LiveEvents.override("winterfest", :off)
        dialog = ClientActivation.dialog(creature, client)
        assert {:receives, held} in dialog
        assert Enum.filter(dialog, &match?({:new, _}, &1)) == []

        assert {:error, :event_closed} =
                 QuestLog.accept(log, other, ctx(creature, faction, day))
      end
    end
  end

  describe "in Thayd, the event ending with players there" do
    setup do
      LiveEvents.override("winterfest", :on)
      {:ok, zone: start_zone(world_id: @thayd, load_timeout: 120_000)}
    end

    test "a finished quest is handed in after the end, and the character is there for that player alone",
         %{zone: zone} do
      [unit] = units(zone, @acquisitor)
      %{guid: unit_id, position: at} = unit.entity
      id = character()
      save(id, @converts, @achieved, done(@converts))
      holder_conn = connection()
      holder = come_in(zone, id, at, holder_conn)

      other_id = character()
      other_conn = connection(relay())
      other = come_in(zone, other_id, at, other_conn)

      # While the event is on both see it, as ever.
      assert sees?(zone, holder, @acquisitor) and sees?(zone, other, @acquisitor)
      for conn <- [holder_conn, other_conn], do: CreatureViewers.add(unit_id, conn)
      collect_packets_for(300)

      LiveEvents.override("winterfest", :off)
      sync(zone)
      assert [%{entity: %{guid: ^unit_id, position: ^at}}] = units(zone, @acquisitor)
      assert sees?(zone, holder, @acquisitor)
      refute sees?(zone, other, @acquisitor)
      refute destroyed?(collect_packets_for(500), unit_id)

      assert_receive {:other,
                      {:sent, :server_entity_destroy, <<^unit_id::little-32, _::binary>>, _}},
                     2_000

      # The rest of the event is gone for the holder too, and the other hand-ins are not theirs.
      assert units(zone, @salesbot) == []
      for r <- receivers(@thayd) -- [@acquisitor], do: refute(sees?(zone, holder, r))

      assert reaches_nothing(zone, other, other_id, unit, @converts)

      Instance.set_target(zone, holder, unit_id)
      sync(zone)
      assert target(zone, holder) == unit_id

      Instance.quest_complete(zone, holder, @converts, 0, false)
      assert eventually(fn -> state(id, @converts) == @completed end, 5_000)
      refute sees?(zone, holder, @acquisitor)
      assert destroyed?(collect_packets_for(500), unit_id)

      # It cannot be taken again before the event is back, and then there is one of it, for both.
      Instance.quest_accept(zone, holder, @converts)
      sync(zone)
      assert state(id, @converts) == @completed

      LiveEvents.override("winterfest", :on)
      sync(zone)
      assert [%{entity: %{guid: ^unit_id}}] = units(zone, @acquisitor)
      assert sees?(zone, holder, @acquisitor) and sees?(zone, other, @acquisitor)
      assert created?(collect_packets_for(500), unit_id)
      assert script_errors(zone) == []
    end

    # Nothing but the quest's state changes between the last two looks: a zone that keeps the answer of the
    # first one (what the gates read has not changed) must count the quests of `:event_hand_ins` too.
    test "a quest still in progress shows nobody; finished later, the character is there", %{
      zone: zone
    } do
      [%{entity: %{guid: unit_id, position: at}} = unit] = units(zone, @acquisitor)
      id = character()
      save(id, @converts, @accepted, [5])
      guid = come_in(zone, id, at, connection())

      LiveEvents.override("winterfest", :off)
      sync(zone)
      refute sees?(zone, guid, @acquisitor)
      assert reaches_nothing(zone, guid, id, unit, @converts, @accepted)
      collect_packets_for(300)

      Instance.quest_objective(zone, guid, 5, 72_383)
      assert eventually(fn -> state(id, @converts) == @achieved end, 5_000)
      assert sees?(zone, guid, @acquisitor)
      assert created?(collect_packets_for(500), unit_id)

      Instance.quest_complete(zone, guid, @converts, 0, false)
      assert eventually(fn -> state(id, @converts) == @completed end, 5_000)
      refute sees?(zone, guid, @acquisitor)
      assert script_errors(zone) == []
    end
  end

  describe "on the wire and by the calendar" do
    test "the calendar ends the event: the holder's client gets the character when the quest is finished" do
      zone = start_zone(world_id: @thayd, load_timeout: 120_000)
      {:ok, clock} = Agent.start_link(fn -> ~U[2027-01-02 07:59:00Z] end)

      calendar =
        start_supervised!(
          {Calendar, name: nil, interval_ms: 600_000, clock: fn -> Agent.get(clock, & &1) end}
        )

      :sys.get_state(calendar)
      assert LiveEvents.active?("winterfest")
      sync(zone)
      [%{entity: %{guid: unit_id, position: at}}] = units(zone, @acquisitor)
      id = character()
      save(id, @converts, @accepted, [5])
      conn = connection()
      guid = come_in(zone, id, at, conn)
      assert sees?(zone, guid, @acquisitor)
      CreatureViewers.add(unit_id, conn)
      collect_packets_for(300)

      # 00:00 Pacific on 2 January.
      Agent.update(clock, fn _ -> ~U[2027-01-02 08:00:00Z] end)
      send(calendar, :check)
      :sys.get_state(calendar)
      refute LiveEvents.active?("winterfest")
      sync(zone)
      assert units(zone, @salesbot) == []
      refute sees?(zone, guid, @acquisitor)
      assert until(:hide, unit_id) == [:destroy, :hide]

      # Created first, then no longer hidden: the connection drops nothing of it.
      Instance.quest_objective(zone, guid, 5, 72_383)
      assert eventually(fn -> state(id, @converts) == @achieved end, 5_000)
      assert until(:unhide, unit_id) == [:create, :unhide]

      Instance.quest_complete(zone, guid, @converts, 0, false)
      assert eventually(fn -> state(id, @converts) == @completed end, 5_000)
      assert until(:hide, unit_id) == [:destroy, :hide]
      assert script_errors(zone) == []
    end
  end

  # Winterfest runs and the SuperMall is shut (1.2.7 to 1.2.9): Papa Phineas has nothing to give, so he stands
  # only for a player who comes to hand his quest in, and for everyone as soon as the mall opens.
  describe "Papa Phineas while Winterfest is on and the mall is shut" do
    setup do
      LiveEvents.override("winterfest", :on)
      LiveEvents.override("supermall", :off)
      :ok
    end

    for {name, world} <- [{"Illium", @illium}, {"Thayd", @thayd}] do
      test "in #{name} only the player who has his quest finished sees him; the mall opens and all do" do
        world = unquote(world)
        {phineas, quest} = @phineas[world]
        zone = start_zone(world_id: world, load_timeout: 120_000)
        [%{entity: %{guid: unit_id, position: at}} = unit] = units(zone, phineas)

        # The salesbot, a Winterfest unit three metres from him, is there: the event is on.
        assert [_] = units(zone, @salesbot)

        # A player without the quest: he is not there, whatever the client asks of him.
        none = character()
        none_conn = connection(relay())
        none_guid = come_in(zone, none, at, none_conn, faction_id: @faction[world])
        assert sees?(zone, none_guid, @salesbot)
        refute sees?(zone, none_guid, phineas)
        assert reaches_nothing(zone, none_guid, none, unit, quest)

        # A player with the quest in progress: it stays in the log, and he is not there, also after a relog.
        busy = character()
        save(busy, quest, @accepted, Enum.map(done(quest), fn _ -> 0 end))

        for _login <- 1..2 do
          guid = come_in(zone, busy, at, connection(), faction_id: @faction[world])
          assert state(busy, quest) == @accepted
          refute sees?(zone, guid, phineas)
          Instance.leave(zone, guid)
        end

        busy_guid = come_in(zone, busy, at, connection(), faction_id: @faction[world])
        assert reaches_nothing(zone, busy_guid, busy, unit, quest, @accepted)
        held = QuestLog.new([%{id: quest, state: @accepted}])
        refute QuestShare.can_share?(held, quest)
        assert {:error, reason} = QuestLog.mention(QuestLog.new(), quest)
        assert reason in [:not_offered, :event_closed]

        # A player with the quest finished: he is there and takes it, and is gone for them after that.
        holder = character()
        save(holder, quest, @achieved, done(quest))
        holder_guid = come_in(zone, holder, at, connection(), faction_id: @faction[world])
        assert sees?(zone, holder_guid, phineas)
        Instance.quest_complete(zone, holder_guid, quest, 0, false)
        assert eventually(fn -> state(holder, quest) == @completed end, 5_000)
        refute sees?(zone, holder_guid, phineas)

        # The mall opens: the same unit stands for all three, with nobody logging in again, and is sent.
        flush_others()
        collect_packets_for(300)
        LiveEvents.override("supermall", :on)
        sync(zone)
        assert [%{entity: %{guid: ^unit_id, position: ^at}}] = units(zone, phineas)

        for guid <- [none_guid, busy_guid, holder_guid],
            do: assert(sees?(zone, guid, phineas))

        assert created?(collect_packets_for(500), unit_id)

        assert_receive {:other,
                        {:sent, :server_entity_create, <<^unit_id::little-32, _::binary>>, _}},
                       2_000

        # And he gives his quest again: the player without it takes it from him.
        assert {:new, quest} in ClientActivation.dialog(phineas, %{})
        assert QuestShare.can_share?(held, quest)
        Instance.quest_accept(zone, none_guid, quest)
        assert eventually(fn -> state(none, quest) == @accepted end, 5_000)

        # It shuts again: he leaves the two who have nothing to hand in.
        LiveEvents.override("supermall", :off)
        sync(zone)
        for guid <- [none_guid, busy_guid], do: refute(sees?(zone, guid, phineas))
        assert state(none, quest) == @accepted
        Instance.quest_abandon(zone, busy_guid, quest)
        assert eventually(fn -> state(busy, quest) == nil end, 5_000)
        assert state(none, quest) == @accepted
        assert script_errors(zone) == []
      end
    end
  end

  describe "a character the other faction kills" do
    setup do
      # 30 s are 3 s here.
      TimeScale.put_factor!(10)
      on_exit(fn -> TimeScale.put_factor!(1) end)
    end

    # (The first is a corpse as the event ends, the second is killed after the end.)
    for {name, world, first, second} <- [
          {"Thayd", @thayd, {72_518, 10_448}, {68_652, 9830}},
          {"Illium", @illium, {72_416, 10_447}, {68_648, 9829}}
        ] do
      test "in #{name} comes back for the hand-in, killed as the event ends or after it" do
        world = unquote(world)
        LiveEvents.override("winterfest", :on)
        zone = start_zone(world_id: world, load_timeout: 120_000)

        for {{receiver, quest}, killed} <- [
              {unquote(first), :at_the_end},
              {unquote(second), :after_it}
            ] do
          [%{entity: %{guid: unit_id, position: at}}] = units(zone, receiver)
          foe = if world == @thayd, do: @dominion, else: @exile
          killer = come_in(zone, character(), at, connection(), faction_id: foe)
          id = character()
          save(id, quest, @achieved, done(quest))
          guid = come_in(zone, id, at, connection(), faction_id: @faction[world])

          damage(zone, unit_id, killer, 1_000_000_000)
          assert dead?(zone, unit_id), "#{receiver} was not killed"
          if killed == :at_the_end, do: LiveEvents.override("winterfest", :off)

          assert eventually(fn -> dead?(zone, unit_id) == false end, 20_000),
                 "#{receiver} did not come back"

          assert [%{entity: %{guid: ^unit_id}}] = units(zone, receiver)
          assert sees?(zone, guid, receiver)
          refute sees?(zone, killer, receiver)

          Instance.quest_complete(zone, guid, quest, 0, false)
          assert eventually(fn -> state(id, quest) == @completed end, 5_000), "#{quest}"
          for player <- [guid, killer], do: Instance.leave(zone, player)
        end

        assert script_errors(zone) == []
      end
    end
  end

  describe "a city loaded after the end" do
    test "in Thayd every finished quest finds its receiver, also after a relog, and is handed in" do
      hand_in_all(@thayd)
    end

    test "in Illium as well" do
      hand_in_all(@illium)
    end

    test "a character with one of two quests finished is given nothing in the zone either" do
      zone = start_zone(world_id: @thayd, load_timeout: 120_000)

      for {creature, pair} <- @twins, {held, other} <- [List.to_tuple(pair), swap(pair)] do
        [%{entity: %{position: at}}] = units(zone, creature)
        faction = if other in Map.keys(@receivers[@thayd]), do: @exile, else: @dominion
        id = character()
        save(id, held, @achieved, done(held))
        guid = come_in(zone, id, at, connection(), faction_id: faction)
        assert sees?(zone, guid, creature)

        Instance.quest_accept(zone, guid, other)
        sync(zone)
        assert state(id, other) == nil, "#{creature} gave #{other}"
        Instance.leave(zone, guid)
      end

      assert script_errors(zone) == []
    end
  end

  # Every quest a unit of the city takes in: the zone starts with every event off, and the mall is shut.
  defp hand_in_all(world) do
    refute LiveEvents.world_open?(@mall)
    zone = start_zone(world_id: world, load_timeout: 120_000)

    for {quest, receiver} <- @receivers[world] do
      [%{entity: %{position: at}}] = units(zone, receiver)
      id = character()
      save(id, quest, @achieved, done(quest))

      # In, out and in again: a relog.
      guid = come_in(zone, id, at, connection(), faction_id: @faction[world])
      assert sees?(zone, guid, receiver), "#{quest}: #{receiver} is not there"
      Instance.leave(zone, guid)
      guid = come_in(zone, id, at, connection(), faction_id: @faction[world])
      assert sees?(zone, guid, receiver), "#{quest}: #{receiver} is not there after a relog"

      Instance.quest_complete(zone, guid, quest, 0, false)

      assert eventually(fn -> state(id, quest) == @completed end, 5_000),
             "#{quest} was not handed in to #{receiver}"

      refute sees?(zone, guid, receiver), "#{quest}: #{receiver} stayed after the hand-in"
      Instance.leave(zone, guid)
    end

    # And a player who has none of them sees none of these units.
    guid = come_in(zone, character(), {0.0, 0.0, 0.0}, connection(), faction_id: @faction[world])
    for receiver <- receivers(world), do: refute(sees?(zone, guid, receiver))
    assert script_errors(zone) == []
  end

  # Whatever a client asks of a unit kept from its player, nothing comes of it: no view, no target, no dialog,
  # no shop, no credit, no hand-in.
  defp reaches_nothing(zone, guid, id, unit, quest, held \\ nil) do
    %{guid: unit_id, position: at} = unit.entity
    log = MemoryStore.dump(id)[:quests]

    {entering, _} =
      Instance.view_diff(zone, at, 200.0, 250.0, MapSet.new(), MapSet.new(), guid)

    refute List.keymember?(entering, unit_id, 0)

    Instance.set_target(zone, guid, unit_id)
    Instance.entity_interact(zone, guid, unit_id)
    for mode <- [:plain, :cast], do: Instance.activate_unit(zone, guid, unit_id, mode)
    Instance.quest_complete(zone, guid, quest, 0, false)
    Instance.quest_accept(zone, guid, quest)
    sync(zone)
    assert target(zone, guid) == nil
    assert state(id, quest) == held
    assert MemoryStore.dump(id)[:quests] == log

    {world, instance} = zone

    session = %{
      world_id: world,
      instance_id: instance,
      entity_guid: guid,
      hidden_creatures: Instance.hidden_units(zone, guid)
    }

    for type <- [ClientEntityInteract.talk_to(), ClientEntityInteract.vendor()] do
      packet = %ClientEntityInteract{unit_id: unit_id, type: type}
      NpcHandler.handle_interact(self(), packet, session)
      refute_received {:send_packet, _}

      # (The same request from one it is not kept from: the talk is answered.)
      if type == ClientEntityInteract.talk_to() do
        NpcHandler.handle_interact(self(), packet, %{session | hidden_creatures: MapSet.new()})
        assert_received {:send_packet, %ServerDialogStart{dialog_unit_id: ^unit_id}}
      end
    end

    true
  end

  # -- a world without its zone ------------------------------------------------------------------

  defp synced(world) do
    {state, _added} =
      LiveEventHooks.sync(%{
        zone_id: world,
        instance_id: 1,
        zone_creatures: %Creatures{world_id: world}
      })

    state
  end

  defp creatures(state),
    do: for({_guid, c} <- state.zone_creatures.creatures, do: c.entity.creature_id)

  # The creatures of the events that are on, as the file places them.
  defp placed(world),
    do: world |> LiveEvents.spawn_defs() |> Enum.map(& &1.creature_id) |> Enum.sort()

  defp of(state, creature),
    do:
      for(
        {_guid, %{entity: %{creature_id: ^creature}} = c} <- state.zone_creatures.creatures,
        do: c
      )

  defp defs(world, creature),
    do: Enum.filter(LiveEventHooks.hand_in_defs(world), &(&1.creature_id == creature))

  # An event of our own in Thayd with one unit of each of `creatures`, beside the server's.
  defp with_event(id, creatures) do
    LiveEvents.definitions()
    key = {LiveEvents, :data}
    data = :persistent_term.get(key)

    on_exit(fn ->
      :persistent_term.put(key, data)
      LiveEventGivers.reset()
    end)

    event = %{
      hd(data.events)
      | id: id,
        name: id,
        public_event_ids: [],
        world_ids: [],
        quest_ids: []
    }

    [like] = defs(@thayd, @acquisitor)

    units =
      for {creature, n} <- Enum.with_index(creatures),
          do: %{like | creature_id: creature, live_event: {id, n}}

    :persistent_term.put(key, %{
      data
      | events: data.events ++ [event],
        spawns: Map.put(data.spawns, id, %{@thayd => units})
    })
  end

  # -- the quest log -----------------------------------------------------------------------------

  defp swap([a, b]), do: {b, a}

  defp quest(id, state, objectives),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}

  defp save(id, quest, state, objectives),
    do: MemoryStore.save_quest(id, quest(quest, state, objectives))

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp done(quest) do
    {:ok, info} = Info.get(quest)
    Enum.map(info.objectives, &Info.max_progress/1)
  end

  defp ctx(creature, faction, now) do
    %{
      visible_creatures: MapSet.new([creature]),
      level: 50,
      race: 1,
      class: 1,
      faction: faction,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: now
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

  # -- the players in the zone -------------------------------------------------------------------

  defp character do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp come_in(zone, id, {x, y, z}, conn, character \\ []) do
    guid =
      enter(zone, conn, id: id, position: {x + 1.5, y, z}, character: [level: 20] ++ character)

    sync(zone)
    guid
  end

  defp flush_others do
    receive do
      {:other, _} -> flush_others()
    after
      0 -> :ok
    end
  end

  # A second player's packets, apart from the first's: `{:other, message}`.
  defp relay do
    test = self()
    spawn_link(fn -> relay(test) end)
  end

  defp relay(test) do
    receive do
      message -> send(test, {:other, message})
    end

    relay(test)
  end

  # The event's change and a client's requests are casts to the zone: a call after them is answered once they
  # are done.
  defp sync(zone), do: Instance.info(zone)

  defp receivers(world), do: @receivers[world] |> Map.values() |> Enum.uniq()

  defp units(zone, creature), do: creatures_of(zone, creature, {0.0, -850.0, 0.0}, 20_000.0)

  defp sees?(zone, guid, creature) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.any?(units(zone, creature), &(not MapSet.member?(hidden, &1.entity.guid)))
  end

  defp target({world, instance}, guid) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance})
    :sys.get_state(pid).player_info[guid].target
  end

  # nil: no such unit.
  defp dead?({world, instance}, unit_id) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance})

    case :sys.get_state(pid).zone_creatures.creatures[unit_id] do
      nil -> nil
      creature -> creature.ai.state == :dead
    end
  end

  # What a connection gets about the unit, in order, up to the first `last`.
  defp until(last, unit_id, deadline \\ System.monotonic_time(:millisecond) + 10_000) do
    receive do
      message ->
        case about([message], unit_id) do
          [^last] -> [last]
          seen -> seen ++ until(last, unit_id, deadline)
        end
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  defp about(messages, unit_id) do
    Enum.flat_map(messages, fn
      {:sent, :server_entity_create, <<^unit_id::little-32, _::binary>>, verdict} ->
        assert verdict == :ok
        [:create]

      {:sent, :server_entity_destroy, <<^unit_id::little-32, _::binary>>, _} ->
        [:destroy]

      {:connection_message, {:hide_creature, ^unit_id}} ->
        [:hide]

      {:connection_message, {:unhide_creature, ^unit_id}} ->
        [:unhide]

      _ ->
        []
    end)
  end

  defp created?(packets, guid),
    do: Enum.any?(packets, &match?({:server_entity_create, <<^guid::little-32, _::binary>>}, &1))

  defp destroyed?(packets, guid),
    do: Enum.any?(packets, &match?({:server_entity_destroy, <<^guid::little-32, _::binary>>}, &1))
end
