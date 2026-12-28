defmodule BezgelorWorld.Quest.DiceyDeliveriesTest.Recipients do
  @moduledoc false
  use BezgelorWorld.Script

  # A Human and two Chua, a metre apart: closer together than a gift's 4 m splash.
  @impl true
  def on_add_to_map(%{type: :player}, _ctx) do
    [
      {:spawn, 67_677, {3.0, 0.0, 0.0}},
      {:spawn, 67_869, {3.0, 0.0, 1.0}},
      {:spawn, 67_869, {3.0, 0.0, -1.0}}
    ]
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.DiceyDeliveriesTest do
  @moduledoc """
  Dicey Deliveries, the Winterfest daily of Thayd (Exile 9758) and Illium (Dominion 9759). A player
  puts on the Delivery Worker's Uniform (QuestObjective 21177 Exile / 21178 Dominion, SucceedCSI on
  the uniform 67652 / 67866), delivers packages to the eight package recipients (18688 Thayd, 18728
  Illium: ActivateEntity, `data` 0, count 8, TargetGroup 12220 / 12256), and is re-outfitted if the
  uniform comes off (18733 / 18730). Turned in at the delivery clerk (creature 67511), the quest pays
  10 ColdCash (Quest2Reward 9374 / 9375, type 3 objectId 9).

  The units stand only while Winterfest is on (`designed_live_event_spawns.json`,
  `events.winterfest.spawns`). The quests are two of the holiday dailies the rotation offers, so the
  test moves the wall clock (`BezgelorCore.WallClock`) to a day that offers the quest — on any other
  day the giver does not offer it and the accept is refused (`Quest.HolidayDailies`). The test looks
  for a day among the next 14, which covers the rotation with room to spare: a side's six dailies are
  two groups (one of two offering one a day, one of four offering two), each drawn in id order and
  turned by one a day, so every daily comes up within four days.

  Presentation, as the client's tables give it (Spell4 76240 Exile / 76588 Dominion, the uniform's
  activate spell, whose four rows are ActionBarSet 23, Activate 7, DisguiseOutfit 112 and
  UnitPropertyModifier 11): the outfit is Creature2OutfitInfo 10465 (head 7921 in slot 3, chest 7922
  in slot 4), worn over the player's gear with ServerEntityVisualUpdate; the delivery bar is
  ActionBarShortcutSet 1574 (Exile) / 1575 (Dominion), shown by its ActionBarSet in the action bar's
  place (shortcut set 0, the VehicleBar), as every suit's is; and the spell's own ServerSpellGo goes out. All three are checked below.
  The client has no sound or animation row for these spells: the uniform's look is the outfit, and its
  cast is instant.

  The deliveries are made with the bar's buttons, as a player makes them: the recipients have no
  activate spell, so the client offers nothing to press on them. Each gift has the one recipient its
  SetBusy effect names (Spell4Effects prerequisiteIdTargetApply, IsCreature).

  The bar covers the player's own, so each way the uniform goes off has a test that the slot is given back
  (ServerShowActionBar with set 0): the bar's last button, the quest handed in or dropped, leaving the zone
  and logging out. Death leaves the uniform on, and its bar with it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.WallClock
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog}
  alias BezgelorWorld.Death
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.DiceyDeliveriesUniformOff
  alias BezgelorWorld.Zone.{Pets, PlayerAuras}

  @exile_quest 9758
  @dominion_quest 9759
  @exile 167
  @dominion 166
  @thayd 51
  @illium 22
  @cold_cash 9

  # The uniform's activate spell and the outfit and bar it puts on the player (Spell4Effects
  # effectType 112 DisguiseOutfit dataBits00, effectType 23 ActionBarSet dataBits00 / dataBits02).
  @exile_uniform_spell 76_240
  @dominion_uniform_spell 76_588
  @exile_bar 1_574
  @dominion_bar 1_575
  # The bar's slot: ActionSetLib.CodeEnumShortcutSet 0, the VehicleBar, in the action bar's place, as the row's
  # own word (1) says (`BezgelorWorld.Spell.AuraEffects`).
  @bar_slot 0

  # The delivery clerk who gives and receives both quests (WorldLocation2 48356 Thayd, 48492 Illium).
  @clerk 67_511
  @clerk_at_thayd {3745.33, -837.962, -1654.21}
  @clerk_at_illium {-3501.77, -884.964, -953.068}

  # The uniform the player puts on, at its marker.
  @exile_uniform 67_652
  @exile_uniform_at {3745.74, -840.391, -1650.84}
  @dominion_uniform 67_866
  @dominion_uniform_at {-3500.78, -884.964, -958.333}

  # The package recipients of each city (TargetGroup 12220 / 12256), each on one of the objective's
  # markers (worldLocationsIdIndicator00-03; Illium's four share WorldLocation2 48630).
  @thayd_recipients [67_660, 67_671, 67_674, 67_676]
  @illium_recipients [67_677, 67_867, 67_868, 67_869]

  # The button of each recipient's gift (ActionBarShortcutSet 1574 / 1575, counted from 0) and the last
  # one, "Remove the Outfit" (76759).
  @gift_button %{
    67_660 => 0,
    67_671 => 1,
    67_674 => 2,
    67_676 => 3,
    67_869 => 0,
    67_868 => 1,
    67_867 => 2,
    67_677 => 3
  }
  @remove_button 4
  @bar_spells [76_260, 76_294, 76_296, 76_297, 76_589, 76_590, 76_591, 76_592, 76_759]
  @gift_spells [76_260, 76_294, 76_296, 76_297, 76_589, 76_590, 76_591, 76_592]

  # The deliveries each step counts (QuestObjective 18688 / 18728 count 8).
  @deliveries 8

  # What the uniform's button says when the player is delivering, and what coming back without it says
  # (docs/design/designed-values.md, "Dicey Deliveries' bar").
  @how "Target a package recipient, then press the gift that suits their race on your bar."
  @back %{
    51 => "Put the Delivery Worker's Uniform on again in Shindig Hollow to go on delivering.",
    22 => "Put the Delivery Worker's Uniform on again in the Parade Grounds to go on delivering."
  }

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)
    LiveEvents.override("winterfest", :on)

    clock = WallClock.offset()

    on_exit(fn ->
      WallClock.reset!()
      LiveEvents.override("winterfest", :auto)

      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    # `start_zone` hands back a capital that a session test of an earlier file left running. That one was started without
    # Winterfest and is not told of it here (the set above has it already, so the override changes nothing): it has no
    # clerk, no uniform and no recipients.
    for world <- [@thayd, @illium], do: BezgelorWorld.TestHelpers.stop_zone(world)

    {:ok, clock: clock}
  end

  # Move the clock onto a day on which the rotation offers `quest_id`, out of the next fortnight,
  # from one reading of the clock (so a run across the 10:00 UTC reset still lands on that day).
  defp offered_day!(quest_id, faction) do
    now = WallClock.now()

    day =
      Enum.find_value(1..14, fn offset ->
        at = DateTime.add(now, offset, :day)

        if quest_id in HolidayDailies.offers(faction, at, QuestLog.new()), do: at
      end) || flunk("the rotation never offers #{quest_id} for #{faction} in the next 14 days")

    WallClock.put_offset!(WallClock.offset_to_day(day, now))
    day
  end

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  defp quest_state(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:state]

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # The character id this test plays, fresh per test (the store is an ETS table of its own).
  defp setup_character(zone) do
    id = 975_800_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, zone}
  end

  test "Exile: put on the uniform, deliver to the eight recipients in Thayd, hand in for 10 ColdCash",
       %{clock: _clock} do
    day = offered_day!(@exile_quest, @exile)
    assert HolidayDailies.offered?(@exile_quest, day)

    # The real open world, instance 1: a live event's units stand on an open world's instance 1
    # (`Zone.LiveEventHooks.sync/1`). `ScriptCase.start_zone/1` stops it when the test ends, and
    # the module is not async, so no other test holds it while this one runs.
    zone = start_zone(world_id: @thayd, instance_id: 1, scripts: scripts())
    {id, _} = setup_character(zone)

    {x, y, z} = @clerk_at_thayd

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12, faction_id: @exile, race: 1]
      )

    collect_packets(300)

    [%{entity: %{guid: clerk}}] = creatures_of(zone, @clerk, @clerk_at_thayd, 5.0)
    Instance.entity_interact(zone, guid, clerk)
    Instance.quest_accept(zone, guid, @exile_quest)
    assert eventually(fn -> quest_state(id, @exile_quest) == 1 end, 5_000), "accepted"

    # Step 1: the Delivery Worker's Uniform. It is a ClientSideInteraction; the client's window is
    # answered yes. Putting it on is the spell's outfit (DisguiseOutfit 10465), its delivery bar
    # (ActionBarSet, set 1574) and the RavelSignal the client plays.
    {ux, uy, uz} = @exile_uniform_at
    Instance.player_moved(zone, guid, {ux, uy, uz}, nil)
    [uniform] = creatures_of(zone, @exile_uniform, @exile_uniform_at, 2.0)
    packets = press_with_csi(zone, guid, uniform.entity.guid)

    assert eventually(fn -> Enum.at(objectives(id, @exile_quest), 0) == 1 end, 8_000),
           "the uniform is on: #{inspect(objectives(id, @exile_quest))}"

    # The outfit and the bar come in the packets after the cast: the visual update once the wardrobe
    # is read back (a cast later than the bar), so the wait covers the zone's own quiet.
    packets = packets ++ collect_packets(2_000)
    assert_worn_as_delivery_worker(packets, guid, @exile_uniform_spell, @exile_bar)
    assert chats(packets) == [@how]

    # The eight deliveries: each of the four markers holds two package recipients (the objective
    # counts 8 and its TargetGroup holds 4; the second stands on the marker's ring).
    deliver(zone, guid, id, @exile_quest, @thayd_recipients)

    assert eventually(fn -> quest_state(id, @exile_quest) == 2 end, 8_000),
           "achieved: #{inspect(objectives(id, @exile_quest))}"

    # Step 3, the re-outfit warning (18733), is done with the deliveries.
    assert Enum.at(objectives(id, @exile_quest), 2) == 1

    # Hand in at the clerk.
    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    Instance.quest_complete(zone, guid, @exile_quest, 0, false)
    assert eventually(fn -> quest_state(id, @exile_quest) == 3 end, 8_000), "handed in"
    assert_uniform_off(zone, guid, @exile_uniform_spell)
    assert eventually(fn -> cold_cash(id) == 10 end, 5_000), "10 ColdCash"

    assert script_errors(zone) == []
  end

  test "Dominion: the same in Illium, where all four recipients share one marker",
       %{clock: _clock} do
    day = offered_day!(@dominion_quest, @dominion)
    assert HolidayDailies.offered?(@dominion_quest, day)

    zone = start_zone(world_id: @illium, instance_id: 1, scripts: scripts())
    {id, _} = setup_character(zone)

    {x, y, z} = @clerk_at_illium

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12, faction_id: @dominion, race: 35]
      )

    collect_packets(300)

    [%{entity: %{guid: clerk}}] = creatures_of(zone, @clerk, @clerk_at_illium, 5.0)
    Instance.entity_interact(zone, guid, clerk)
    Instance.quest_accept(zone, guid, @dominion_quest)
    assert eventually(fn -> quest_state(id, @dominion_quest) == 1 end, 5_000), "accepted"

    {ux, uy, uz} = @dominion_uniform_at
    Instance.player_moved(zone, guid, {ux, uy, uz}, nil)
    [uniform] = creatures_of(zone, @dominion_uniform, @dominion_uniform_at, 2.0)
    packets = press_with_csi(zone, guid, uniform.entity.guid)

    assert eventually(fn -> Enum.at(objectives(id, @dominion_quest), 0) == 1 end, 8_000),
           "the uniform is on: #{inspect(objectives(id, @dominion_quest))}"

    packets = packets ++ collect_packets(2_000)
    assert_worn_as_delivery_worker(packets, guid, @dominion_uniform_spell, @dominion_bar)
    assert chats(packets) == [@how]

    deliver(zone, guid, id, @dominion_quest, @illium_recipients)

    assert eventually(fn -> quest_state(id, @dominion_quest) == 2 end, 8_000),
           "achieved: #{inspect(objectives(id, @dominion_quest))}"

    # Step 3 (18730) too: the quest is done when all of it is, not only the deliveries.
    assert Enum.at(objectives(id, @dominion_quest), 2) == 1

    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    Instance.quest_complete(zone, guid, @dominion_quest, 0, false)
    assert eventually(fn -> quest_state(id, @dominion_quest) == 3 end, 8_000), "handed in"
    assert_uniform_off(zone, guid, @dominion_uniform_spell)
    assert eventually(fn -> cold_cash(id) == 10 end, 5_000), "10 ColdCash"

    assert script_errors(zone) == []
  end

  for {side, quest, world, faction, race, uniform, uniform_at, bar, recipients} <- [
        {"Exile", @exile_quest, @thayd, @exile, 1, @exile_uniform, @exile_uniform_at, @exile_bar,
         @thayd_recipients},
        {"Dominion", @dominion_quest, @illium, @dominion, 35, @dominion_uniform,
         @dominion_uniform_at, @dominion_bar, @illium_recipients}
      ] do
    test "#{side}: the bar comes with the uniform and goes with it, and a holder can put it on again" do
      quest = unquote(quest)
      bar = unquote(bar)
      zone = start_zone(world_id: unquote(world), instance_id: 1, scripts: scripts())
      {id, _} = setup_character(zone)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      player = [
        id: id,
        position: unquote(Macro.escape(uniform_at)),
        character: [level: 12, faction_id: unquote(faction), race: unquote(race)]
      ]

      wear = fn guid ->
        Instance.player_moved(zone, guid, unquote(Macro.escape(uniform_at)), nil)

        [unit] = creatures_of(zone, unquote(uniform), unquote(Macro.escape(uniform_at)), 2.0)
        uniform = unit.entity.guid
        wait_out_cooldown()
        shown = bars(press_with_csi(zone, guid, uniform))
        # The uniform stays in the player's view, to be put on again.
        refute_received {:connection_message, {:hide_creature, ^uniform}}
        shown
      end

      # "Remove the Outfit" takes the uniform off, and its bar with it.
      take_off = fn guid ->
        wait_out_cooldown()
        assert press(zone, guid, @remove_button, 0) == :cast
        assert bar_payload(0, guid) in bars(collect_packets(1_500)), "the bar is not hidden"
        assert press(zone, guid, @remove_button, 0) == :none
      end

      guid = enter(zone, connection(), player)
      assert bar_payload(bar, guid) in wear.(guid)
      assert Enum.at(objectives(id, quest), 0) == 1

      # The wrong gift is cast and counts nothing; the right one counts.
      first = hd(unquote(recipients))
      [unit, other | _] = recipients(zone, [first])
      stand_by(zone, guid, unit)
      wait_out_cooldown()
      wrong = rem(@gift_button[first] + 1, 4)
      assert press(zone, guid, wrong, unit.entity.guid) == :cast
      assert_cast(bar, wrong)
      assert Enum.at(objectives(id, quest), 1) == 0, "the wrong gift counted"
      give(zone, guid, id, quest, unit, 1)

      # Taken off and put on again: the bar is back, more than once.
      take_off.(guid)
      assert bar_payload(bar, guid) in wear.(guid)
      take_off.(guid)
      assert bar_payload(bar, guid) in wear.(guid)

      # A player who leaves with the uniform on comes back without it (its aura is not persistent, so it
      # is not carried from a zone), with the deliveries kept; the uniform puts the bar back without taking the quest again.
      {:ok, _} = Instance.leave(zone, guid)

      assert bar_payload(0, guid) in bars(collect_packets(300)),
             "the bar is not hidden on leaving"

      ^guid = enter(zone, connection(), player)
      assert bars(collect_packets(1_000)) == []
      assert press(zone, guid, 0, 0) == :none
      assert Enum.take(objectives(id, quest), 2) == [1, 1]
      assert bar_payload(bar, guid) in wear.(guid)

      stand_by(zone, guid, other)
      give(zone, guid, id, quest, other, 2)

      assert script_errors(zone) == []
    end
  end

  for {side, quest, world, faction, race, steps, uniform, uniform_at, bar, recipients, clerk_at} <-
        [
          {"Exile", @exile_quest, @thayd, @exile, 1, {21_177, 18_733}, @exile_uniform,
           @exile_uniform_at, @exile_bar, @thayd_recipients, @clerk_at_thayd},
          {"Dominion", @dominion_quest, @illium, @dominion, 35, {21_178, 18_730},
           @dominion_uniform, @dominion_uniform_at, @dominion_bar, @illium_recipients,
           @clerk_at_illium}
        ] do
    test "#{side}: a quest held since before the bar worked goes on without being taken again" do
      quest = unquote(quest)
      uniform_at = unquote(Macro.escape(uniform_at))
      zone = start_zone(world_id: unquote(world), instance_id: 1, scripts: scripts())
      {id, _} = setup_character(zone)

      # The uniform's steps are ticked and six deliveries counted; the uniform is recorded as used a
      # moment ago, in a life of it that ended with the server's restart. No uniform is worn.
      {ux, uy, uz} = uniform_at
      {first_step, last_step} = unquote(Macro.escape(steps))
      life = {unquote(uniform), [ux, uy, uz, -1]}
      now = System.system_time(:millisecond)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [1, @deliveries - 2, 1],
        reset: nil,
        used_units: [{first_step, life, now}, {last_step, life, now}]
      })

      guid =
        enter(zone, connection(),
          id: id,
          position: uniform_at,
          character: [level: 12, faction_id: unquote(faction), race: unquote(race)]
        )

      collect_packets(300)
      assert press(zone, guid, 0, 0) == :none

      [unit] = creatures_of(zone, unquote(uniform), uniform_at, 2.0)
      shown = bars(press_with_csi(zone, guid, unit.entity.guid))
      assert bar_payload(unquote(bar), guid) in shown

      # (two recipients, so that no gift is on cooldown)
      [one, two | _] = unquote(recipients)

      for {creature_id, count} <- [{one, @deliveries - 1}, {two, @deliveries}] do
        recipient = zone |> recipients([creature_id]) |> hd()
        stand_by(zone, guid, recipient)
        give(zone, guid, id, quest, recipient, count)
      end

      assert eventually(fn -> quest_state(id, quest) == 2 end, 5_000), "achieved"
      {x, y, z} = unquote(Macro.escape(clerk_at))
      Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
      Instance.quest_complete(zone, guid, quest, 0, false)
      assert eventually(fn -> quest_state(id, quest) == 3 end, 8_000), "handed in"
      assert script_errors(zone) == []
    end
  end

  describe "the delivery bar beside what else shows a bar" do
    # An empty zone is enough: the uniform's spell is cast at the player, as its prop does.
    setup do
      {id, zone} = setup_character(start_zone(scripts: scripts()))
      {:ok, id: id, zone: zone}
    end

    test "a gift is for the recipient it is aimed at, not for one beside them", %{id: id} do
      recipients = {:map, :all, BezgelorWorld.Quest.DiceyDeliveriesTest.Recipients, nil}
      zone = start_zone(scripts: [recipients | scripts()])

      MemoryStore.save_quest(id, %{
        id: @dominion_quest,
        state: 1,
        flags: 2,
        objectives: [1, 0, 1],
        reset: nil
      })

      character = [level: 20, faction_id: @dominion, race: 35]
      guid = enter(zone, connection(), id: id, character: character)
      assert eventually(fn -> length(recipients(zone, [67_677, 67_869])) == 3 end, 5_000)
      [human] = recipients(zone, [67_677])
      [chua, other_chua] = recipients(zone, [67_869])
      cast(zone, guid, @dominion_uniform_spell)
      assert {@bar_slot, @dominion_bar, guid} in shown(collect_packets(1_000))

      # The Chua's gift at the Human: cast, and nothing counts though two Chua stand in its splash.
      assert press(zone, guid, @gift_button[67_869], human.entity.guid) == :cast
      assert_cast(@dominion_bar, @gift_button[67_869])
      assert objectives(id, @dominion_quest) == [1, 0, 1]

      # Each recipient counts for the gift aimed at them, the second Chua beside a used one too.
      for {unit, count} <- [{human, 1}, {chua, 2}, {other_chua, 3}],
          do: give(zone, guid, id, @dominion_quest, unit, count)

      assert script_errors(zone) == []
    end

    test "an engineer's bot bar stays in its slot, with the uniform on and off", %{
      id: id,
      zone: zone
    } do
      guid = enter(zone, connection(), id: id, character: [level: 20, class: 2])
      # Artillerybot: ActionBarShortcutSet 299 in the pet bar slot (1).
      cast(zone, guid, 42_814)
      assert eventually(fn -> Pets.shown_bar(info(zone, guid), 1) == 299 end, 5_000), "a bot"
      assert Enum.any?(shown(collect_packets(500)), &match?({1, 299, _}, &1))

      cast(zone, guid, @exile_uniform_spell)
      assert shown(collect_packets(1_000)) == [{@bar_slot, @exile_bar, guid}]
      assert Pets.shown_bar(info(zone, guid), 1) == 299

      assert press(zone, guid, @remove_button, 0) == :cast
      assert shown(collect_packets(1_000)) == [{@bar_slot, 0, 0}]
      assert Pets.shown_bar(info(zone, guid), 1) == 299

      # The bot bar's fourth button (Go To, 41693) is still read from it.
      assert bar_button(zone, guid, 1, 3, 0) == :cast
      assert script_errors(zone) == []
    end

    # Equivar (a mount without a bar) and the Mark IX Rocket Bike, whose own bar (set 320) shows in the same slot
    # while it is ridden.
    for {ride, spell, bars} <- [
          {"a mount leaves the delivery bar where it is", 2_823, {nil, nil}},
          {"a vehicle with its own bar covers the delivery bar and gives it back", 39_310,
           {320, @exile_bar}}
        ] do
      test "#{ride}", %{id: id, zone: zone} do
        guid = enter(zone, connection(), id: id, character: [level: 20])
        cast(zone, guid, @exile_uniform_spell)
        assert {@bar_slot, @exile_bar, guid} in shown(collect_packets(1_000))

        cast(zone, guid, unquote(spell))
        assert eventually(fn -> info(zone, guid)[:mount] != nil end, 6_000), "aboard"
        aboard = for {@bar_slot, set, _} <- shown(collect_packets(500)), do: set
        Instance.dismount(zone, guid)
        assert eventually(fn -> info(zone, guid)[:mount] == nil end, 6_000), "off again"
        off = for {@bar_slot, set, _} <- shown(collect_packets(500)), do: set

        # (nil: nothing is sent for the slot)
        assert {List.last(aboard), List.last(off)} == unquote(bars)

        assert press(zone, guid, @remove_button, 0) == :cast
        assert {@bar_slot, 0, 0} in shown(collect_packets(1_000))
      end
    end

    test "a player who goes to another zone with the uniform on has neither there", %{
      id: id,
      zone: zone
    } do
      guid = enter(zone, connection(), id: id, character: [level: 20])
      cast(zone, guid, @exile_uniform_spell)
      assert {@bar_slot, @exile_bar, guid} in shown(collect_packets(1_000))

      assert {:ok, _, _} = Instance.transfer_out(zone, guid)
      assert {@bar_slot, 0, 0} in shown(collect_packets(300)), "the own bar is not back"
      other = start_zone(scripts: scripts())
      ^guid = enter(other, connection(), id: id, character: [level: 20])
      packets = collect_packets(1_000)

      assert shown(packets) == []
      refute worn?(packets, guid)
      refute wearing?(other, guid, @exile_uniform_spell)
      assert press(other, guid, 0, 0) == :none
    end

    test "a player who logs out with the uniform on has the slot given back", %{
      id: id,
      zone: zone
    } do
      guid = enter(zone, connection(), id: id, character: [level: 20])
      cast(zone, guid, @exile_uniform_spell)
      assert {@bar_slot, @exile_bar, guid} in shown(collect_packets(1_000))

      assert {:ok, _, _} = Instance.leave_status(zone, guid)
      assert shown(collect_packets(500)) == [{@bar_slot, 0, 0}]
    end

    for {side, quest, spell, bar, faction, race} <- [
          {"Exile", @exile_quest, @exile_uniform_spell, @exile_bar, @exile, 1},
          {"Dominion", @dominion_quest, @dominion_uniform_spell, @dominion_bar, @dominion, 35}
        ] do
      test "#{side}: the uniform comes off when the quest is dropped", %{id: id, zone: zone} do
        MemoryStore.save_quest(id, %{
          id: unquote(quest),
          state: 1,
          flags: 2,
          objectives: [1, 3, 1],
          reset: nil
        })

        character = [level: 20, faction_id: unquote(faction), race: unquote(race)]
        guid = enter(zone, connection(), id: id, character: character)
        cast(zone, guid, unquote(spell))
        assert {@bar_slot, unquote(bar), guid} in shown(collect_packets(1_000))

        Instance.quest_abandon(zone, guid, unquote(quest))
        assert_uniform_off(zone, guid, unquote(spell))
        assert press(zone, guid, @remove_button, 0) == :none
        assert script_errors(zone) == []
      end
    end

    test "a player who dies keeps the uniform and its bar, and can still take it off", %{id: id} do
      # Wake Here without its countdown and cost.
      for {key, value} <- [
            death_penalty: :gentle,
            death_overrides: %{countdown_ms: 0, cost: 0},
            ability_store: :memory
          ] do
        before = Application.fetch_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, value)

        on_exit(fn ->
          case before do
            {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
            :error -> Application.delete_env(:bezgelor_world, key)
          end
        end)
      end

      # (Northern Wilds: a world of the client's, which a death needs)
      instance_id = 800_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: 426, instance_id: instance_id, scripts: scripts())
      guid = enter(zone, connection(), id: id, character: [level: 20])
      cast(zone, guid, @exile_uniform_spell)
      assert {@bar_slot, @exile_bar, guid} in shown(collect_packets_for(1_500))

      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      collect_packets_for(500)
      Instance.resurrect(zone, guid, Death.flag(:wake_here))

      alive? = fn ->
        match?({:ok, %{health: health}} when health > 0, Instance.get_entity(zone, guid))
      end

      assert eventually(alive?, 3_000), "awake"

      assert wearing?(zone, guid, @exile_uniform_spell)
      assert PlayerAuras.shown_bar(info(zone, guid), @bar_slot) == @exile_bar
      wait_out_cooldown()
      assert press(zone, guid, @remove_button, 0) == :cast
      assert_uniform_off(zone, guid, @exile_uniform_spell)
    end

    for {side, spell, bar} <- [
          {"Exile", @exile_uniform_spell, @exile_bar},
          {"Dominion", @dominion_uniform_spell, @dominion_bar}
        ] do
      test "#{side}: Remove the Outfit ends the uniform, its outfit and its bar", %{
        id: id,
        zone: zone
      } do
        guid = enter(zone, connection(), id: id, character: [level: 20])
        cast(zone, guid, unquote(spell))
        packets = collect_packets(2_000)
        assert {@bar_slot, unquote(bar), guid} in shown(packets)
        assert worn?(packets, guid)

        assert press(zone, guid, @remove_button, 0) == :cast
        packets = collect_packets(2_000)
        assert shown(packets) == [{@bar_slot, 0, 0}]
        refute wearing?(zone, guid, unquote(spell))

        # The player's look is sent again, without the outfit's head and chest.
        assert Enum.any?(packets, &match?({:server_entity_visual_update, _}, &1))
        refute worn?(packets, guid)
        assert script_errors(zone) == []
      end
    end
  end

  describe "what the player is told" do
    # (An empty zone will do: the uniform's spell is cast at the player, as its prop does.)
    for {side, quest, uniform, bar, faction, race} <- [
          {"Thayd", @exile_quest, @exile_uniform_spell, @exile_bar, @exile, 1},
          {"Illium", @dominion_quest, @dominion_uniform_spell, @dominion_bar, @dominion, 35}
        ] do
      test "#{side}: the uniform says how to deliver, to the one delivering and to nobody else" do
        {id, zone} = setup_character(start_zone(scripts: scripts()))
        holder(id, unquote(quest), [0, 0, 1])
        character = [level: 20, faction_id: unquote(faction), race: unquote(race)]

        # A second player in the zone is sent nothing of it.
        bystander(zone, character)

        guid = enter(zone, connection(), id: id, character: character)
        cast(zone, guid, unquote(uniform))
        packets = collect_packets(2_000)

        assert shown(packets) == [{@bar_slot, unquote(bar), guid}]
        assert chats(packets) == [@how]

        # (their connection works: they are sent the zone's own packets)
        assert [_ | _] = beside = bystander_packets()
        assert chats(beside) == [], "the player beside them was sent a line"

        assert script_errors(zone) == []
      end

      test "#{side}: a uniform with no quest of the steps says nothing" do
        character = [level: 20, faction_id: unquote(faction), race: unquote(race)]

        # No quest, and the quest with its eight deliveries in.
        for {state, objectives} <- [{nil, nil}, {1, [1, @deliveries, 1]}] do
          {id, zone} = setup_character(start_zone(scripts: scripts()))
          if state, do: holder(id, unquote(quest), objectives)

          guid = enter(zone, connection(), id: id, character: character)
          cast(zone, guid, unquote(uniform))

          assert chats(collect_packets(2_000)) == [],
                 "the uniform says its line with #{inspect(objectives)}"

          assert script_errors(zone) == []
        end
      end
    end

    # The arrival needs its city's world: WorldZone 122 is Thayd's and 2191 Illium's.
    for {side, world, outside, quest, uniform, faction, race, city} <- [
          {"Thayd", @thayd, 137, @exile_quest, @exile_uniform_spell, @exile, 1, 122},
          {"Illium", @illium, 1_753, @dominion_quest, @dominion_uniform_spell, @dominion, 35,
           2_191}
        ] do
      test "#{side}: coming back to the city without the uniform says to put it on again" do
        # (the arrival script as the game binds it to this world)
        module = BezgelorWorld.Scripts.DiceyDeliveriesArrival

        arrival =
          for {^module, args} <- Registry.lookup(:map, unquote(world)),
              do: {:map, :all, module, args}

        assert [_] = arrival
        zone = start_zone(world_id: unquote(world), instance_id: 1, scripts: arrival ++ scripts())

        character = [level: 20, faction_id: unquote(faction), race: unquote(race)]
        back = @back[unquote(world)]

        # The player on the quest at the deliveries.
        {id, _} = setup_character(zone)
        holder(id, unquote(quest), [1, 3, 1])
        guid = enter(zone, connection(), id: id, character: character)

        # The city, then the city again: one line, the once.
        Instance.zone_entered(zone, guid, unquote(city))
        assert chats(collect_packets(1_000)) == [back]
        Instance.zone_entered(zone, guid, unquote(city))
        assert chats(collect_packets(1_000)) == []

        # Another zone and back: told again.
        Instance.zone_entered(zone, guid, unquote(outside))
        assert chats(collect_packets(1_000)) == []
        Instance.zone_entered(zone, guid, unquote(city))
        assert chats(collect_packets(1_000)) == [back]

        # The uniform on, out of the world and in again: the uniform is gone, and the player is told.
        cast(zone, guid, unquote(uniform))
        assert chats(collect_packets(2_000)) == [@how]
        {:ok, _} = Instance.leave(zone, guid)
        guid = enter(zone, connection(), id: id, character: character)
        refute wearing?(zone, guid, unquote(uniform))
        collect_packets(500)
        Instance.zone_entered(zone, guid, unquote(city))
        assert chats(collect_packets(1_000)) == [back]

        # Winterfest off: nothing.
        :ok = LiveEvents.override("winterfest", :off)
        Instance.zone_entered(zone, guid, unquote(outside))
        collect_packets(500)
        Instance.zone_entered(zone, guid, unquote(city))
        assert chats(collect_packets(1_000)) == []
        :ok = LiveEvents.override("winterfest", :on)

        # A player who needs no uniform: none of the quest, its first step not done, its deliveries
        # in, and the uniform worn.
        for {state, objectives, worn} <- [
              {nil, nil, false},
              {1, [0, 0, 1], false},
              {1, [1, @deliveries, 1], false},
              {1, [1, 3, 1], true}
            ] do
          {other, _} = setup_character(zone)
          if state, do: holder(other, unquote(quest), objectives)
          player = enter(zone, connection(), id: other, character: character)

          if worn do
            cast(zone, player, unquote(uniform))
            assert chats(collect_packets(2_000)) == [@how]
            # (the uniform is on and its line said; the arrival says none)
            Instance.zone_entered(zone, player, unquote(city))
            assert chats(collect_packets(1_000)) == []
            Instance.scripts(zone, {:gm_aura, player, unquote(uniform), :off})
          else
            Instance.zone_entered(zone, player, unquote(city))

            assert chats(collect_packets(1_000)) == [],
                   "#{inspect(objectives)} is told to put the uniform on again"
          end

          # (out of the city again)
          Instance.zone_entered(zone, player, unquote(outside))
          collect_packets(500)
        end

        assert script_errors(zone) == []
      end
    end

    test "a gift at the wrong recipient says so, in the client's own words" do
      recipients = {:map, :all, BezgelorWorld.Quest.DiceyDeliveriesTest.Recipients, nil}
      zone = start_zone(scripts: [recipients | scripts()])

      {id, _} = setup_character(zone)
      holder(id, @dominion_quest, [1, 0, 1])

      guid =
        enter(zone, connection(),
          id: id,
          character: [level: 20, faction_id: @dominion, race: 35]
        )

      assert eventually(fn -> length(recipients(zone, [67_677, 67_869])) == 3 end, 5_000)
      [human] = recipients(zone, [67_677])

      cast(zone, guid, @dominion_uniform_spell)
      packets = collect_packets(2_000)
      assert {@bar_slot, @dominion_bar, guid} in shown(packets)
      assert chats(packets) == [@how]

      # The Chua's gift at the Human: the client's failure text of that gift's own row, and
      # nothing counts.
      Instance.set_target(zone, guid, human.entity.guid)
      assert press(zone, guid, @gift_button[67_869], human.entity.guid) == :cast
      assert chats(collect_packets(2_000)) == [wrong_text(76_589)]
      assert objectives(id, @dominion_quest) == [1, 0, 1]

      # The Human's own gift: no line, and one counts.
      assert press(zone, guid, @gift_button[67_677], human.entity.guid) == :cast
      assert chats(collect_packets(2_000)) == []
      assert objectives(id, @dominion_quest) == [1, 1, 1]

      # With nobody selected a gift hits what stands beside the player, and none of them is the
      # Draken this one is for: the player is told how deliveries are made, not that a recipient is wrong.
      Instance.set_target(zone, guid, 0)
      assert press(zone, guid, @gift_button[67_867], guid) == :cast
      packets = collect_packets(2_000)
      assert [_ | _] = for({:server_spell_go, _} = packet <- packets, do: packet)
      assert chats(packets) == [@how]
      assert objectives(id, @dominion_quest) == [1, 1, 1]

      assert script_errors(zone) == []
    end

    test "each gift's own row has the client's text for the wrong recipient" do
      for gift <- @gift_spells do
        text = wrong_text(gift)

        assert text == "That's not the right recipient!",
               "#{gift} says #{inspect(text)}"
      end
    end
  end

  test "the uniform comes off when the quest is no longer held, and not before" do
    off =
      for uniform <- [@exile_uniform_spell, @dominion_uniform_spell],
          do: {:remove_aura, 7, uniform}

    # QuestState: accepted 1, achieved 2, completed 3; nil for a quest that is not in the log.
    for {new, old, effects} <- [
          {3, 2, off},
          {nil, 1, off},
          {nil, 2, off},
          {1, nil, :ok},
          {2, 1, :ok},
          {1, 2, :ok},
          {nil, 3, :ok}
        ] do
      assert DiceyDeliveriesUniformOff.on_quest_state_change(
               %{guid: 7},
               @exile_quest,
               new,
               old,
               nil
             ) == effects,
             "from #{inspect(old)} to #{inspect(new)}"
    end
  end

  # The uniform is off, and the last the client hears of its slot is that no bar is in it: the stock
  # ActionBarFrame then shows the player's own.
  defp assert_uniform_off(zone, guid, spell) do
    assert eventually(fn -> not wearing?(zone, guid, spell) end, 5_000), "the uniform is still on"
    sets = for {@bar_slot, set, _} <- shown(collect_packets_for(1_000)), do: set
    assert List.last(sets) == 0, "the slot is not given back: #{inspect(sets)}"
    assert PlayerAuras.shown_bar(info(zone, guid), @bar_slot) == nil
  end

  # A uniform's spell is a ClientSideInteraction: the client answers its window yes.
  defp cast(zone, guid, spell4_id)
       when spell4_id in [@exile_uniform_spell, @dominion_uniform_spell] do
    cast_at_self(zone, guid, spell4_id)
    answer_yes(zone, guid)
  end

  defp cast(zone, guid, spell4_id), do: cast_at_self(zone, guid, spell4_id)

  defp cast_at_self(zone, guid, spell4_id) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      target_id: guid,
      user_initiated: false
    })
  end

  defp answer_yes(zone, guid) do
    <<cast_id::little-32, _::binary>> =
      await_spell_start([@exile_uniform_spell, @dominion_uniform_spell], 2_000)

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp info(zone, guid), do: :sys.get_state(zone_pid(zone)).player_info[guid]

  defp wearing?(zone, guid, spell4_id),
    do: Enum.any?(Map.values(info(zone, guid)[:auras] || %{}), &(&1.spell4_id == spell4_id))

  # Does a ServerEntityVisualUpdate of the player show the outfit (Creature2OutfitInfo 10465)?
  defp worn?(packets, guid) do
    Enum.any?(packets, fn
      {:server_entity_visual_update, data} ->
        {unit, visuals} = visual_update(data)
        unit == guid and ({3, 7_921, 0, 0} in visuals or {4, 7_922, 0, 0} in visuals)

      _ ->
        false
    end)
  end

  # Each ServerShowActionBar as `{slot, set, unit}`.
  defp shown(packets) do
    for data <- bars(packets) do
      reader = PacketReader.new(data)
      {:ok, slot, reader} = PacketReader.read_bits(reader, 4)
      {:ok, set, reader} = PacketReader.read_bits(reader, 14)
      {:ok, unit, _reader} = PacketReader.read_bits(reader, 32)
      {slot, set, unit}
    end
  end

  # The scripts the game binds to the bar's spells, the uniform's spells and the two quests, as a running
  # world has them.
  defp scripts do
    keys =
      for(spell <- @bar_spells, do: {:spell, spell}) ++
        [
          spell: @exile_uniform_spell,
          spell: @dominion_uniform_spell,
          quest: @exile_quest,
          quest: @dominion_quest
        ]

    for {type, id} <- keys,
        {module, args} <- Registry.lookup(type, id),
        do: {type, [id], module, args}
  end

  # A character on `quest` at `objectives` (a fresh one per test; the store is an ETS table of its own).
  defp holder(id, quest, objectives) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  # The System chat lines among `packets`, each as the packet's own reader reads it (ServerChat: the
  # channel 14 bits, the chat id 64, three flags, the sender's realm 14 bits and id 64, its name and
  # realm, the presence 3 bits, then the line).
  defp chats(packets) do
    for {:server_chat, data} <- packets, do: chat_text(data)
  end

  defp chat_text(data) do
    r = PacketReader.new(data)
    {:ok, _channel, r} = PacketReader.read_bits(r, 14 + 64 + 3 + 14 + 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  # A second player in the zone, whose packets come to the test as `{:bystander, packet}`.
  defp bystander(zone, character) do
    id = 975_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    test = self()

    enter(zone, connection(spawn_link(fn -> bystander_loop(test) end)),
      id: id,
      character: character
    )
  end

  defp bystander_loop(test) do
    receive do
      {:sent, op, data, _verdict} ->
        send(test, {:bystander, {op, data}})
        bystander_loop(test)

      _other ->
        bystander_loop(test)
    end
  end

  # What the bystander was sent.
  defp bystander_packets do
    receive do
      {:bystander, packet} -> [packet | bystander_packets()]
    after
      200 -> []
    end
  end

  # The failure text of a gift's SetBusy row (Spell4Effects effectType 107, targetFlags 2): the
  # client's own words for the wrong recipient, its prerequisite's localizedTextIdFailure.
  defp wrong_text(gift) do
    %{prerequisiteIdTargetApply: id} =
      Enum.find(BezgelorData.Store.get_spell4_effects(gift), &(Map.get(&1, :effectType) == 107))

    {:ok, %{localizedTextIdFailure: text_id}} = BezgelorData.Store.get_prerequisite(id)
    {:ok, text} = BezgelorData.get_text(text_id)
    text
  end

  defp bars(packets), do: for({:server_show_action_bar, data} <- packets, do: data)

  # ClientGameCommand: the button `index` (from 0) of the delivery bar, aimed at `target`.
  defp press(zone, guid, index, target), do: bar_button(zone, guid, @bar_slot, index, target)

  defp bar_button(zone, guid, slot, index, target) do
    Instance.bar_button(zone, guid, %{
      set: slot,
      index: index,
      target: target,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The uniform and "Remove the Outfit" start a global cooldown of 3.5 s (SpellCoolDown 66), and a
  # uniform has 3 s of its own: a press within it waits, or is refused, for a player as here.
  defp wait_out_cooldown, do: collect_packets_for(3_600)

  # The spell of button `index` of `bar` starts (not just any spell of the city); its effects have landed
  # when this returns.
  defp assert_cast(bar, index) do
    {_type, spell4_id} = BezgelorData.Store.action_bar_shortcut(bar, index)
    packets = collect_packets_for(2_000)

    started =
      for {:server_spell_start, <<_cast_id::little-32, rest::binary>>} <- packets do
        {:ok, spell, _reader} = PacketReader.read_bits(PacketReader.new(rest), 18)
        spell
      end

    assert spell4_id in started, "#{spell4_id} is not cast: #{inspect(started)}"
  end

  # The right gift for `unit`, pressed again each second until the delivery counts: a gift has a cooldown
  # of 6 s.
  defp give(zone, guid, id, quest, unit, count, tries \\ 10) do
    button = @gift_button[unit.entity.creature_id]
    assert press(zone, guid, button, unit.entity.guid) == :cast

    cond do
      eventually(fn -> Enum.at(objectives(id, quest), 1) == count end, 1_000) ->
        :ok

      tries > 1 ->
        give(zone, guid, id, quest, unit, count, tries - 1)

      true ->
        flunk("gift #{button} for #{unit.entity.creature_id}: #{inspect(objectives(id, quest))}")
    end
  end

  # The uniform's presentation, as the client's own tables give it: the Delivery Worker's outfit
  # over the player's gear (ServerEntityVisualUpdate with the outfit's head and chest visuals), the
  # delivery bar in the action bar's place, and the spell's RavelSignal in its ServerSpellGo.
  defp assert_worn_as_delivery_worker(packets, guid, spell, bar) do
    visuals =
      for {:server_entity_visual_update, data} <- packets,
          {unit, item_visuals} = visual_update(data),
          unit == guid,
          do: item_visuals

    assert visuals != [], "no ServerEntityVisualUpdate for the player"

    # Creature2OutfitInfo 10465: slot 3 (ArmorHead) display 7921, slot 4 (ArmorChest) display 7922.
    assert Enum.any?(visuals, &({3, 7_921, 0, 0} in &1)),
           "the outfit's head is not worn: #{inspect(visuals)}"

    assert Enum.any?(visuals, &({4, 7_922, 0, 0} in &1)),
           "the outfit's chest is not worn: #{inspect(visuals)}"

    bars = bars(packets)

    assert bar_payload(bar, guid) in bars,
           "the delivery bar #{bar} is not shown: #{inspect(bars)}"

    # The spell itself went out (its outfit and bar are its effects; the client has no sound or
    # animation row for it: its four rows are ActionBarSet 23, Activate 7, DisguiseOutfit 112 and
    # UnitPropertyModifier 11).
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1)),
           "no ServerSpellGo for the uniform's spell #{spell}"
  end

  # The unit and its visuals of a ServerEntityVisualUpdate, read as the packet's own reader reads
  # them (the writer and the reader are one layout, as the client's parser checks).
  defp visual_update(data) do
    {:ok, packet, _reader} = ServerEntityVisualUpdate.read(PacketReader.new(data))

    {packet.unit_id, packet.item_visuals}
  end

  # A ServerShowActionBar payload: `{shortcut_set, set_id, unit}`.
  defp bar_payload(set, unit) do
    {:ok, writer} =
      BezgelorProtocol.Packets.World.Housing.ServerShowActionBar.write(
        %BezgelorProtocol.Packets.World.Housing.ServerShowActionBar{
          shortcut_set: @bar_slot,
          shortcut_set_id: set,
          unit_id: if(set == 0, do: 0, else: unit)
        },
        BezgelorProtocol.PacketWriter.new()
      )

    BezgelorProtocol.PacketWriter.to_binary(writer)
  end

  # The eight deliveries, as a player makes them: stand two metres from each package recipient on
  # the floor of its marker and press its gift's button. Each counts once (a used unit counts once
  # until it respawns), so the objective's eight need eight units standing: the four the client's
  # TargetGroup names, twice each, on the four markers (`tools/designed_spawns/live_event_top_ups.py`).
  #
  # The floor of a marker is where the design placed the first unit of that creature there, not the
  # marker's own height and not the client's terrain: a city district is a storey over its ground
  # (Illium's WorldLocation2 48630 hangs 14.6 m under its plaza), and the unit the design placed is
  # the one a player reaches. A recipient standing anywhere else (a top-up that kept the marker's
  # height) is out of the client's reach from the floor and fails here, which is the failure the
  # top-up rows themselves are checked for (`apps/bezgelor_data/test/live_event_spawns_test.exs`).
  defp deliver(zone, guid, id, quest, creature_ids) do
    units = recipients(zone, creature_ids)

    assert length(units) >= @deliveries,
           "#{length(units)} package recipients stand for the eight deliveries"

    # Every one of them is in reach, not only the eight used below.
    for unit <- units, do: beside(zone, unit)

    # Two of each recipient, one of each first: a gift is on cooldown for 6 s.
    pairs =
      for {_, of_one} <- Enum.group_by(units, & &1.entity.creature_id), do: Enum.take(of_one, 2)

    eight = for n <- 0..1, pair <- pairs, do: Enum.at(pair, n)
    assert length(eight) == @deliveries and nil not in eight, "two of each recipient"

    for {unit, count} <- Enum.with_index(eight, 1) do
      stand_by(zone, guid, unit)
      give(zone, guid, id, quest, unit, count)
    end

    assert objectives(id, quest) |> Enum.at(1) == @deliveries,
           "eight deliveries: #{inspect(objectives(id, quest))}"
  end

  # The recipients standing in the zone, wherever the event put them (the zone is the capital).
  defp recipients(zone, creature_ids) do
    for {_guid, unit} <- :sys.get_state(zone_pid(zone)).zone_creatures.creatures,
        Map.get(unit.entity, :creature_id) in creature_ids,
        do: unit
  end

  defp stand_by(zone, guid, unit), do: Instance.player_moved(zone, guid, beside(zone, unit), nil)

  # Two metres from the unit, on the floor it is reached from.
  defp beside(zone, unit) do
    {x, y, z} = unit.entity.position
    at = {x + 2.0, floor_of(zone, unit.entity.creature_id, {x, y, z}), z}

    assert :ok =
             BezgelorWorld.Zone.ReachLog.check(
               :activate,
               at,
               {x, y, z},
               unit.entity.creature_id,
               nil,
               nil
             ),
           "the package recipient #{unit.entity.guid} at #{inspect({x, y, z})} is out of reach " <>
             "from the floor of its marker, #{inspect(at)}"

    at
  end

  # Where the design placed the unit of `creature_id` standing at `position`: the floor a player reaches it
  # on. The city's captured places put the same recipient on several storeys (Illium's streets and plazas
  # differ by up to 34 m), so each unit has its own floor, found by its own spawn row. (The check that a
  # top-up copy keeps its source's height is `apps/bezgelor_data/test/live_event_spawns_test.exs`.)
  defp floor_of(zone, creature_id, {x, _y, z}) do
    %{position: [_, y, _]} =
      zone
      |> zone_world()
      |> LiveEvents.spawn_defs()
      |> Enum.filter(&(&1.creature_id == creature_id))
      |> Enum.min_by(fn %{position: [px, _, pz]} -> (px - x) * (px - x) + (pz - z) * (pz - z) end)

    y
  end

  defp zone_world({world, _instance}), do: world

  defp zone_pid({world, instance}),
    do: BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance})

  # ClientActivateUnitCast, with the ClientSideInteraction window answered yes as the client does;
  # returns the packets the spell sent.
  defp press_with_csi(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    answer_yes(zone, guid)
    collect_packets(1_500)
  end
end
