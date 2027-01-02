defmodule BezgelorWorld.Quest.FlankTanksTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.FlankTanksTest do
  @moduledoc """
  "Gates of Fire" (Quest2 7664 Dominion, 8054 Exile; Southern Grimvault, GitHub #963): the Flank Tank puts the player in a
  tank of their own in the Desolate Highlands, with a bar, health and stats of its own; roots hold it near each
  Flank Point; it blows up and another can be called.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, FlankTanks, MemoryStore}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts
  alias BezgelorWorld.Zone.{Mounts, PlayerResources}

  @moduletag timeout: 300_000

  @dominion 7664
  @exile 8054
  @vehicle_slot 0
  @propane 57_794
  @stomp 42_050
  @root 40_961
  @call 61_038
  @leacher 54_697
  @corrupted_root 54_698
  # A drain of the caster's own health, and a heal on the caster.
  @to_the_pain 41_137
  @heal 32_659
  @arrow 54_696
  @peep 58_557
  @mauler 48_892
  # CreatureLevel 46 x archetype 28 x difficulty 2, with 14 health for each point of stamina.
  @tank_health 10_046

  @sides %{
    @dominion => %{faction: 166, beside: {3088.0, -939.34, 263.0}, points: 30_706, zone: 2119},
    @exile => %{faction: 167, beside: {589.0, -917.85, -51.5}, points: 32_641, zone: 2687}
  }

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    BezgelorWorld.Quest.ObjectiveRules.pass_through_units()
    :ok
  end

  defp zone do
    creatures = [
      {Scripts.FlankTanks.Points, [38_456, 40_419]},
      {Scripts.FlankTanks.Stomp, [58_557, 46_330]}
    ]

    # As the registry binds them, so that a wrong id in a script shows here.
    scripts =
      for(
        {module, ids} <- creatures,
        id <- ids,
        {^module, args} <- Registry.lookup(:creature, id),
        do: {:creature, [id], module, args}
      ) ++
        for(
          {Scripts.FlankTanks.Call, args} <- Registry.lookup(:spell, @call),
          do: {:spell, [@call], Scripts.FlankTanks.Call, args}
        ) ++
        for(
          {Scripts.FlankTanks, args} <- Registry.lookup(:map, 1061),
          do: {:map, [1061], Scripts.FlankTanks, args}
        ) ++
        [{:map, [1061], __MODULE__.Hand, nil}]

    start_zone(
      world_id: 1061,
      instance_id: 820_000 + System.unique_integer([:positive]),
      scripts: scripts,
      load_timeout: 240_000
    )
  end

  defp player(zone, quest, objectives, position, level \\ 46) do
    id = 76_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [
          level: level,
          class: 5,
          faction_id: @sides[quest].faction,
          world_zone_id: @sides[quest].zone
        ]
      )

    {id, guid}
  end

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp steps(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])
  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount])
  defp entity(zone, guid), do: state(zone).entities[guid]

  defp auras(zone, guid),
    do: for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id)

  defp act(zone, actions), do: trigger(zone, "Hand", :on_signal, [:do, actions])

  defp walk(zone, guid, to) do
    Instance.update_entity_position(zone, guid, to)
    assert eventually(fn -> entity(zone, guid).position == to end, 2_000)
  end

  defp embark(zone, guid, quest) do
    tank = FlankTanks.tank(quest)
    [%{entity: %{guid: unit}}] = creatures_of(zone, tank.activator, @sides[quest].beside, 15.0)
    Instance.activate_unit(zone, guid, unit, :cast)
    assert eventually(fn -> match?(%{health: @tank_health}, riding(zone, guid)) end, 6_000)
    assert riding(zone, guid).creature_id == tank.vehicle
  end

  defp seat(zone, guid, quest) do
    act(zone, [{:mount, guid, FlankTanks.tank(quest).vehicle}])
    assert eventually(fn -> riding(zone, guid) != nil end, 2_000)
  end

  defp lose_tank(zone, guid) do
    act(zone, [{:hurt, guid, 2 * @tank_health, nil}])
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
  end

  # Call in Flank Tank from the tracker, and into the tank that comes.
  defp call_and_board(zone, guid, quest) do
    tank = FlankTanks.tank(quest)
    at = entity(zone, guid).position
    # (the call's own 30 s)
    act(zone, [{:reset_cooldowns, guid}])
    Instance.cast_objective_ability(zone, guid, %{spell4_id: @call})
    assert eventually(fn -> creatures_of(zone, tank.vehicle, at, 12.0) != [] end, 7_000)
    [%{entity: %{guid: parked, position: beside}}] = creatures_of(zone, tank.vehicle, at, 12.0)
    walk(zone, guid, beside)
    Instance.board_vehicle(zone, guid, parked)
    assert eventually(fn -> match?(%{health: @tank_health}, riding(zone, guid)) end, 3_000)
  end

  defp point(quest) do
    {:ok, w} = BezgelorData.Store.get(:world_locations, @sides[quest].points)
    {w.position0, w.position1, w.position2}
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  test "the client's rows of the two tanks" do
    for {quest, bar, wave} <- [{@dominion, 364, 40_918}, {@exile, 446, 47_598}] do
      tank = %{creature_id: FlankTanks.tank(quest).vehicle}
      assert Mounts.vehicle_bar(tank) == bar
      assert Mounts.fights?(tank)

      assert for(i <- 0..2, do: BezgelorData.Store.action_bar_shortcut(bar, i)) ==
               [{7, wave}, {7, 41_118}, {7, 57_794}]
    end

    refute Mounts.fights?(%{creature_id: 28_230})
    refute Mounts.fights?(nil)
  end

  test "Ring of Fire takes one share of the target's health, a smaller one of the Mauler's" do
    alias BezgelorWorld.Spell.Prerequisite
    met = fn id, creature -> Prerequisite.handled?(id) and Prerequisite.met?(id, %{creature_id: creature}, %{}) end
    assert for(id <- [20_339, 20_340, 33_930], do: met.(id, @leacher)) == [true, false, true]
    assert for(id <- [20_339, 20_340, 33_930], do: met.(id, @mauler)) == [false, true, true]
  end

  test "neither disembark nor the mount key lets the pilot out of a fighting vehicle" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    vehicle = riding(zone, guid).guid
    Instance.dismount(zone, guid)
    assert %{guid: ^vehicle} = riding(zone, guid)

    # The Equivar press from the mount slot, as in MountTest.
    {:ok, %{base_spell_id: base}} = BezgelorData.Store.get(:spells, 2823)

    Instance.cast_spell(zone, guid, %{
      spell4_base_id: base,
      tier: 1,
      target_id: guid,
      client_cast_id: 1509,
      confirm_cast: true,
      released: true,
      mount_slot: true
    })

    assert %{guid: ^vehicle} = riding(zone, guid)
  end

  test "a duel takes its pilot out of the tank" do
    zone = zone()
    {x, y, z} = at = FlankTanks.tank(@exile).arrival
    {_a, pilot} = player(zone, @exile, [1, 0, 0], at)
    {_b, other} = player(zone, @exile, [1, 0, 0], {x + 2.0, y, z})
    seat(zone, pilot, @exile)
    Instance.set_target(zone, other, pilot)
    Instance.duel(zone, other, :initiate)
    assert await_packet(:server_duel_challenge, 5_000)
    Instance.duel(zone, pilot, :accept)
    assert eventually(fn -> riding(zone, pilot) == nil end, 3_000)
  end

  test "a tank with somebody in it is in use, for its pilot and for who comes later" do
    alias BezgelorProtocol.Packets.World.ServerUnitInUse
    pilot = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, faction: 166}

    # Entity type 3 is a Vehicle, whose health the pilot's frame shows; 7 a mount.
    for {vehicle, type, used} <- [{38_378, 3, [{8, true}]}, {40_233, 3, [{8, true}]}, {28_230, 7, []}] do
      {mount, out} = Mounts.summon(pilot, %{spell4_id: 0, creature_id: vehicle, vehicle_id: 0}, 8)
      assert for({:all, %ServerUnitInUse{} = p} <- out, do: {p.unit_id, p.in_use}) == used
      assert for(%ServerUnitInUse{} = p <- Mounts.introduce(mount), do: {p.unit_id, p.in_use}) == used
      assert [{:all, %{entity_type: ^type}} | _] = out
    end
  end

  test "an arrow shows on its step until its point is secured" do
    alias BezgelorWorld.Zone.VisibilityGates
    assert VisibilityGates.checklist_gate(@arrow) == nil
    zone = zone()

    for quest <- [@dominion, @exile] do
      seen = fn objectives, state ->
        id = 76_900 + System.unique_integer([:positive])
        on_exit(fn -> MemoryStore.reset(id) end)

        if state,
          do:
            MemoryStore.save_quest(id, %{
              id: quest,
              state: state,
              flags: 2,
              objectives: objectives,
              reset: nil
            })

        guid =
          enter(zone, connection(),
            id: id,
            position: point(quest),
            character: [
              level: 46,
              class: 5,
              faction_id: @sides[quest].faction,
              world_zone_id: @sides[quest].zone
            ]
          )

        [%{entity: %{guid: arrow}} | _] = creatures_of(zone, @arrow, point(quest), 16.0)
        Process.sleep(400)
        not Instance.unseen?(state(zone).player_info[guid], arrow)
      end

      refute seen.(nil, nil)
      refute seen.([0, 0, 0], 1)
      assert seen.([1, 0, 0], 1)
      refute seen.([1, 3, 0], 1)
    end
  end

  test "six points a side, each with its arrow, which share a checklist number" do
    spawns = BezgelorWorld.DesignedSpawns.for_world(1061)

    for quest <- [@dominion, @exile] do
      point = FlankTanks.tank(quest).point

      places = fn id ->
        for s <- spawns, s.creature_id == id, into: %{}, do: {s.position, s.quest_checklist_idx}
      end

      points = places.(point)
      assert points |> Map.values() |> Enum.sort() == Enum.to_list(0..5)
      # The arrow points down at its point from the air.
      over = for {{x, y, z}, idx} <- points, into: %{}, do: {{x, Float.round(y + 15.0, 3), z}, idx}
      assert Map.take(places.(@arrow), Map.keys(over)) == over
    end
  end

  for {name, quest} <- [{"Dominion", 7664}, {"Exile", 8054}] do
    test "#{name}: the tank takes the player to the Highlands in one of their own" do
      quest = unquote(quest)
      zone = zone()
      {id, guid} = player(zone, quest, [0, 0, 0], @sides[quest].beside)
      embark(zone, guid, quest)

      assert await_packet(:server_cinematic_white_out)
      assert await_packet(:server_cinematic_end)
      assert steps(id, quest) == [1, 0, 0]
      assert entity(zone, guid).position == FlankTanks.tank(quest).arrival
      assert eventually(fn -> @stomp in auras(zone, guid) end, 2_000)
      # Its own pace, not that of a mount.
      refute 52_539 in auras(zone, guid)
      assert script_errors(zone) == []
    end

    test "#{name}: roots hold the tank near a point, and three Leachers come" do
      quest = unquote(quest)
      zone = zone()
      at = point(quest)
      {id, guid} = player(zone, quest, [1, 0, 0], beside(at, 40.0))
      seat(zone, guid, quest)
      health = entity(zone, guid).health

      walk(zone, guid, beside(at, 21.0))
      assert await_packet(:server_story_panel_custom_show)
      assert eventually(fn -> @root in auras(zone, guid) end, 2_000)
      assert eventually(fn -> creatures_of(zone, @corrupted_root, at, 30.0) != [] end, 2_000)
      assert eventually(fn -> length(creatures_of(zone, @leacher, at, 45.0)) == 3 end, 3_000)

      # The client moves the tank, so the root is the tank's too.
      vehicle = riding(zone, guid).guid
      assert eventually(fn -> cc_unit() == vehicle end, 2_000)

      # They hurt the tank, not who sits in it.
      assert eventually(fn -> riding(zone, guid).health < @tank_health end, 15_000)
      assert entity(zone, guid).health == health

      act(zone, [{:despawn, {:creature_id, @leacher}}])
      assert freed?(vehicle, 6)

      # The roots of a point are met once (the zone looks who is in range every 250 ms).
      walk(zone, guid, beside(at, 40.0))
      Process.sleep(700)
      walk(zone, guid, beside(at, 21.0))
      Process.sleep(1_800)
      assert creatures_of(zone, @leacher, at, 60.0) == []

      # (a movement update of the client's: a point counts for who passes its edge)
      Instance.player_moved(zone, guid, beside(at, 2.0), nil)
      assert eventually(fn -> steps(id, quest) == [1, 1, 0] end, 2_000)
      assert script_errors(zone) == []
    end
  end

  defp destroyed?(_vehicle, 0), do: false

  defp destroyed?(vehicle, tries) do
    <<unit::little-32, _::binary>> = await_packet(:server_entity_destroy, 6_000)
    unit == vehicle or destroyed?(vehicle, tries - 1)
  end

  # (the pilot's own comes too)
  defp freed?(_vehicle, 0), do: false

  defp freed?(vehicle, tries) do
    <<unit::little-32, _::binary>> = await_packet(:server_entity_cc_state_remove, 17_000)
    unit == vehicle or freed?(vehicle, tries - 1)
  end

  defp said do
    <<text::little-32, _::binary>> = await_packet(:server_story_text_communicator, 5_000)
    text
  end

  defp cc_unit do
    <<unit::little-32, _::binary>> = await_packet(:server_entity_cc_state_set, 100)
    unit
  rescue
    _ -> nil
  end

  test "one more Leacher at each next point; none for a player on foot" do
    zone = zone()
    at = point(@exile)
    {_id, guid} = player(zone, @exile, [1, 2, 0], beside(at, 40.0))
    walk(zone, guid, beside(at, 21.0))
    Process.sleep(1_800)
    assert creatures_of(zone, @leacher, at, 60.0) == []
    walk(zone, guid, beside(at, 40.0))
    Process.sleep(500)

    seat(zone, guid, @exile)
    walk(zone, guid, beside(at, 21.0))
    assert eventually(fn -> length(creatures_of(zone, @leacher, at, 45.0)) == 5 end, 4_000)
  end

  test "a destroyed tank leaves a wreck for some seconds and its player unhurt on foot" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    health = entity(zone, guid).health
    vehicle = riding(zone, guid).guid
    collect_packets(200)

    act(zone, [{:hurt, guid, 4_000, nil}])
    assert riding(zone, guid).health == @tank_health - 4_000
    act(zone, [{:hurt, guid, 9_000, nil}])
    assert riding(zone, guid) == nil
    assert entity(zone, guid).health == health

    <<dead::little-32, _::binary>> = await_packet(:server_entity_death_state)
    assert dead == vehicle

    destroyed =
      for {:server_entity_destroy, <<unit::little-32, _::binary>>} <- collect_packets_for(3_000),
          do: unit

    refute vehicle in destroyed
    assert destroyed?(vehicle, 6)
  end

  test "Ring of Fire strikes only the units of its group" do
    zone = zone()
    tank = FlankTanks.tank(@dominion)
    {_a, low} = player(zone, @dominion, [1, 0, 0], tank.arrival, 43)
    seat(zone, low, @dominion)

    # Both in Ring of Fire's band, 10 to 20 m off: a Leacher, and one of the strain that is in no group of the tank's spells.
    act(zone, [
      {:spawn, @leacher, beside(tank.arrival, 14.0), tag: :strain, level: 46},
      {:spawn, 37_963, beside(tank.arrival, -14.0), tag: :other},
      {:set_flags, {:spawned, :strain}, %{passive: true, stationary: true}},
      {:set_flags, {:spawned, :other}, %{passive: true, stationary: true}}
    ])

    [%{entity: %{guid: strain}}] = creatures_of(zone, @leacher, tank.arrival, 30.0)
    [%{entity: %{guid: other}}] = creatures_of(zone, 37_963, tank.arrival, 20.0)
    disable_deflection(zone, strain)
    disable_deflection(zone, other)
    start = state(zone).zone_creatures.creatures

    act(zone, [{:player_cast, low, 41_118, low}])

    hurt? = fn unit ->
      state(zone).zone_creatures.creatures[unit].entity.health < start[unit].entity.health
    end

    assert eventually(fn -> hurt?.(strain) end, 8_000)
    refute hurt?.(other)
  end

  # Gorge (57675) hits once: a second hit landed on the pilot whose tank the first one destroyed. Living Cannonball (57688)
  # knocks down and subdues, to which the Dominion's tank is immune (Creature2 38378 ccStateImmunitiesFlags: all but a Root).
  test "the Mauler's Gorge spares the pilot of the tank it destroys, and his Cannonball leaves the tank in control" do
    zone = zone()
    at = FlankTanks.tank(@dominion).arrival
    {_id, guid} = player(zone, @dominion, [1, 3, 0], at)
    seat(zone, guid, @dominion)

    act(zone, [
      {:spawn, @mauler, beside(at, 4.0), tag: :mauler, level: 46},
      {:set_flags, {:spawned, :mauler}, %{passive: true, stationary: true}}
    ])

    [%{entity: %{guid: mauler}}] = creatures_of(zone, @mauler, at, 12.0)

    act(zone, [{:cast, mauler, 57_688, guid}])
    assert eventually(fn -> riding(zone, guid).health < @tank_health end, 6_000)
    refute 57_688 in auras(zone, guid)

    act(zone, [{:hurt, guid, riding(zone, guid).health - 3_000, nil}])
    health = entity(zone, guid).health
    act(zone, [{:cast, mauler, 57_675, guid}])
    assert eventually(fn -> riding(zone, guid) == nil end, 6_000)
    # (time for a second hit of the same attack)
    Process.sleep(800)
    assert entity(zone, guid).health == health
    assert script_errors(zone) == []
  end

  test "a press of the bar whose target is the tank itself, as the client sends it, is the pilot's" do
    zone = zone()
    at = FlankTanks.tank(@exile).arrival
    {_id, guid} = player(zone, @exile, [1, 0, 0], at)
    seat(zone, guid, @exile)
    act(zone, [
      {:spawn, @leacher, beside(at, 14.0), tag: :strain, level: 46},
      {:set_flags, {:spawned, :strain}, %{passive: true, stationary: true}}
    ])

    [%{entity: %{guid: strain, health: full}}] = creatures_of(zone, @leacher, at, 30.0)

    disable_deflection(zone, strain)

    press = %{set: @vehicle_slot, index: 1, target: riding(zone, guid).guid, position: nil, client_cast_id: 1}
    assert Instance.bar_button(zone, guid, press) == :cast
    assert eventually(fn -> state(zone).zone_creatures.creatures[strain].entity.health < full end, 8_000)
  end

  # The bug: the client moves Tank Wave's shockwave to the vehicle of the unit the packets name, and a tank named itself has none.
  test "Tank Wave and Ring of Fire name the pilot, Propane Blast the tank" do
    zone = zone()

    for {quest, wave} <- [{@dominion, 40_918}, {@exile, 47_598}] do
      {_id, guid} = player(zone, quest, [1, 0, 0], FlankTanks.tank(quest).arrival)
      seat(zone, guid, quest)
      tank = riding(zone, guid).guid

      for {index, spell, caster} <- [{0, wave, guid}, {1, 41_118, guid}, {2, 57_794, tank}] do
        assert Instance.bar_button(zone, guid, %{set: @vehicle_slot, index: index, target: tank, position: nil, client_cast_id: 0}) == :cast
        assert start_caster(await_spell_start(spell)) == caster

        if index < 2 do
          assert eventually(
                   fn ->
                     caster = state(zone).player_info[guid].caster
                     until = BezgelorWorld.Spell.Caster.global_cooldown_until(caster)
                     is_nil(until) or until <= System.monotonic_time(:millisecond)
                   end,
                   1_600
                 )
        end
      end
    end
  end

  # A deflection could hide a hit on the wrong group or look like a missed target.
  defp disable_deflection(zone, guid) do
    :ok =
      Instance.update_creature(zone, guid, fn creature ->
        update_in(creature.entity, &Map.put(&1, :properties, %{33 => 0.0, 101 => 0.0}))
      end)
  end

  # ServerSpellStart's CasterId.
  defp start_caster(packet) do
    r = PacketReader.new(packet)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    r = Enum.reduce(1..3, r, fn _, r -> r |> PacketReader.read_bits(18) |> elem(2) end)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    caster
  end

  for ride <- [:intact, :destroyed, :replaced] do
    test "Propane Blast's next pulse with the tank #{ride}" do
      check_propane_pulse(unquote(ride))
    end
  end

  defp check_propane_pulse(ride) do
    {world, instance} = zone = zone()
    {x, y, z} = at = FlankTanks.tank(@exile).arrival
    {_id, guid} = player(zone, @exile, [1, 0, 0], at)
    seat(zone, guid, @exile)
    tank = riding(zone, guid)
    # TelegraphDamage 8478 points down -Z at yaw zero.
    act(zone, [{:spawn, @leacher, {x, y, z - 8.0}, tag: :strain, level: 46}])
    [%{entity: %{guid: foe, health: full}}] = creatures_of(zone, @leacher, at, 30.0)

    # Deliver the two executions in one zone turn. Neither a timer nor the Leacher's
    # movement can get between them. Send the packets straight to the test for that turn.
    test = self()

    state =
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
        connection = state.player_info[guid].connection
        state = put_in(state.player_info[guid].connection, test)

        # Remove deflect chance so both live pulses always land.
        state =
          update_in(state.zone_creatures.creatures[foe].entity, fn entity ->
            Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0})
          end)

        press = %{set: @vehicle_slot, index: 2, target: tank.guid, position: nil, client_cast_id: 1}
        {:reply, :cast, state} = Instance.handle_call({:bar_button, guid, press}, nil, state)
        cast = pending_id(state, guid, @propane)
        pulse = {:spell_execute, guid, cast}
        {:noreply, state} = Instance.handle_info(pulse, state)
        first = state.zone_creatures.creatures[foe].entity.health

        request = %{spell4_id: @to_the_pain, target_id: guid, user_initiated: false}
        state = Instance.script_effects(state, {:player_cast, guid, request})
        other = pending_id(state, guid, @to_the_pain)
        send(test, {:first_pulse, cast, first, other})

        state =
          if ride == :intact,
            do: state,
            else: Instance.script_effects(state, {:damage, guid, @tank_health, nil})

        state =
          if ride == :replaced,
            do: Instance.script_effects(state, {:mount, guid, tank.creature_id}),
            else: state

        {:noreply, state} = Instance.handle_info(pulse, state)
        put_in(state.player_info[guid].connection, connection)
      end)

    assert_received {:first_pulse, cast, first, other}
    assert first < full
    assert_received {:"$gen_cast", {:send_packet, :server_spell_go, <<^cast::little-32, _::binary>>}}
    assert pending_id(state, guid, @to_the_pain) == other
    second = state.zone_creatures.creatures[foe].entity.health
    mount = state.player_info[guid].mount

    if ride == :intact do
      assert mount.guid == tank.guid
      assert second < first
      assert_received {:"$gen_cast", {:send_packet, :server_spell_go, <<^cast::little-32, _::binary>>}}
      assert state.player_info[guid].caster.pending[cast].step == 2
    else
      if ride == :replaced do
        assert mount.creature_id == tank.creature_id
        assert mount.guid != tank.guid
      else
        assert mount == nil
      end

      assert second == first
      refute_received {:"$gen_cast", {:send_packet, :server_spell_go, <<^cast::little-32, _::binary>>}}
      refute state.player_info[guid].caster.pending[cast]
      assert_received {:"$gen_cast", {:send_packet, :server_spell_interrupted1, <<^cast::little-32, _::binary>>}}
    end
  end

  defp pending_id(state, guid, spell) do
    [id] = for {id, cast} <- state.player_info[guid].caster.pending, cast.spell4.id == spell, do: id
    id
  end

  test "a bar press waiting on the global cooldown cannot start from a replacement tank" do
    {world, instance} = zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    tank = riding(zone, guid)
    press = %{set: @vehicle_slot, index: 2, target: tank.guid, position: nil, client_cast_id: 1}
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    # Keep the abilities channel busy until after the tank is replaced.
    :sys.replace_state(pid, fn state ->
      put_in(state.player_info[guid].caster.global_cooldowns[0], System.monotonic_time(:millisecond) + 60_000)
    end)

    assert Instance.bar_button(zone, guid, press) == :cast
    assert %{spell4_id: @propane} = state(zone).player_info[guid].caster.queued[0]
    act(zone, [{:hurt, guid, @tank_health, nil}, {:mount, guid, tank.creature_id}])
    assert riding(zone, guid).guid != tank.guid

    state =
      :sys.replace_state(pid, fn state ->
        state = update_in(state.player_info[guid].caster.global_cooldowns, &Map.delete(&1, 0))
        {:noreply, state} = Instance.handle_info({:spell_queued, guid, 0}, state)
        state
      end)

    refute Enum.any?(state.player_info[guid].caster.pending, fn {_, cast} -> cast.spell4.id == @propane end)
  end

  test "the pilot fights with the stats of the tank, whatever their level" do
    zone = zone()
    {_a, low} = player(zone, @dominion, [1, 0, 0], FlankTanks.tank(@dominion).arrival, 43)
    {_b, high} = player(zone, @dominion, [1, 0, 0], FlankTanks.tank(@dominion).arrival, 50)
    seat(zone, low, @dominion)
    seat(zone, high, @dominion)
    unit = fn guid -> BezgelorWorld.Zone.Instance.spell_world(state(zone)).unit.(guid) end

    assert %{level: 46, max_health: @tank_health, shield: 0} = unit.(low)
    assert unit.(low).properties == unit.(high).properties

    # What they cast is the tank's too: the caster an aura keeps.
    act(zone, [{:player_cast, low, @to_the_pain, low}])

    casters = fn ->
      for {_, %{spell4_id: @to_the_pain, periodic: %{caster: caster}}} <-
            state(zone).player_info[low][:auras] || %{},
          do: caster
    end

    assert eventually(fn -> casters.() != [] end, 4_000)
    assert %{level: 46, max_health: @tank_health} = hd(casters.())

    act(zone, [{:dismount, low}])
    assert %{level: 43} = unit.(low)
  end

  test "a swing that connects late is the tank's too, not the shield's or the health's of its pilot" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    # A shield that would take a whole hit (ShieldCapacityMax 41, ShieldMitigationMax 175).
    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      fn state ->
        update_in(state.player_info[guid], fn info ->
          %{info | properties: Map.merge(info.properties, %{41 => 500, 175 => 1.0})}
          |> Map.put(:shield, 500)
        end)
      end
    )

    health = entity(zone, guid).health

    act(zone, [
      {:spawn, @leacher, {:around, guid, 3.0}, tag: :one},
      {:engage, {:spawned, :one}, guid}
    ])

    assert eventually(fn -> riding(zone, guid).health < @tank_health end, 15_000)
    assert entity(zone, guid).health == health
    assert PlayerResources.shield(state(zone).player_info[guid]) == 500
  end

  test "heals repair the tank, a fall costs it its own share, a drain is the pilot's" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    act(zone, [{:hurt, guid, 5_000, nil}])
    mount = riding(zone, guid)

    assert {:ok, %{health: 5_146}} = Mounts.heal(mount, 100)
    assert {:ok, %{health: @tank_health}} = Mounts.heal(mount, 1_000_000)
    assert Mounts.heal(%{creature_id: 28_230}, 100) == :other
    assert Mounts.health(mount, {700, 1_000}) == {5_046, @tank_health}
    assert Mounts.health(nil, {700, 1_000}) == {700, 1_000}

    taken = fn drop ->
      BezgelorWorld.Zone.FallDamage.landed(state(zone), guid, drop, {0.0, 0.0, 0.0}, fn _state,
                                                                                        _guid,
                                                                                        amount ->
        amount
      end)
    end

    # A quarter of the tank's health.
    assert taken.(25.0) == 2_511

    # A heal cast on the pilot, that connects some time after its cast.
    act(zone, [{:player_cast, guid, @heal, guid}])
    assert eventually(fn -> riding(zone, guid).health > 5_046 end, 4_000)

    repaired = riding(zone, guid).health
    health = entity(zone, guid).health
    act(zone, [{:player_cast, guid, @to_the_pain, guid}])
    assert eventually(fn -> entity(zone, guid).health < health end, 6_000)
    assert riding(zone, guid).health == repaired
  end

  test "the Leachers are for the pilot, not for who stands beside the tank" do
    zone = zone()
    at = point(@exile)
    {_a, guid} = player(zone, @exile, [1, 0, 0], beside(at, 40.0))
    {_b, other} = player(zone, @exile, [1, 0, 0], beside(at, 25.0))
    seat(zone, guid, @exile)
    walk(zone, guid, beside(at, 21.0))
    assert eventually(fn -> length(creatures_of(zone, @leacher, at, 45.0)) == 3 end, 4_000)
    targets = for c <- creatures_of(zone, @leacher, at, 45.0), do: c.ai.target_guid
    assert targets == [guid, guid, guid]
    refute other in targets
  end

  test "a point secured in an earlier tank holds no new one" do
    zone = zone()
    at = point(@exile)
    {id, guid} = player(zone, @exile, [1, 0, 0], beside(at, 40.0))
    # (Boarded beside the point, past the range in which the roots take hold of who comes.)
    walk(zone, guid, beside(at, 3.0))
    seat(zone, guid, @exile)
    Instance.player_moved(zone, guid, beside(at, 2.0), nil)
    assert eventually(fn -> steps(id, @exile) == [1, 1, 0] end, 2_000)
    lose_tank(zone, guid)
    [%{entity: %{guid: arrow}} | _] = creatures_of(zone, @arrow, at, 16.0)
    assert eventually(fn -> Instance.unseen?(state(zone).player_info[guid], arrow) end, 2_000)
    walk(zone, guid, beside(at, 40.0))
    Process.sleep(700)
    seat(zone, guid, @exile)
    walk(zone, guid, beside(at, 21.0))
    Process.sleep(1_800)
    assert creatures_of(zone, @leacher, at, 60.0) == []
    refute @root in auras(zone, guid)
  end

  test "two players in two tanks secure the same point, each for themselves" do
    zone = zone()
    at = point(@exile)

    [{one, first}, {two, second}] =
      for metres <- [3.0, -3.0] do
        {id, guid} = player(zone, @exile, [1, 0, 0], beside(at, metres))
        seat(zone, guid, @exile)
        {id, guid}
      end

    refute riding(zone, first).guid == riding(zone, second).guid
    Instance.player_moved(zone, first, beside(at, 2.0), nil)
    assert eventually(fn -> steps(one, @exile) == [1, 1, 0] end, 2_000)
    assert steps(two, @exile) == [1, 0, 0]

    # One tank's loss is not the other's.
    lose_tank(zone, first)
    assert riding(zone, second).health == @tank_health
    Instance.player_moved(zone, second, beside(at, -2.0), nil)
    assert eventually(fn -> steps(two, @exile) == [1, 1, 0] end, 2_000)
  end

  test "a tank taken out of the Highlands is lost, unless its pilot turns back" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    Instance.zone_entered(zone, guid, 4224)
    Process.sleep(500)
    Instance.zone_entered(zone, guid, 2687)
    Process.sleep(3_500)
    assert riding(zone, guid)
    collect_packets(100)
    Instance.zone_entered(zone, guid, 4224)
    # A second border does not start the 3 s again.
    Process.sleep(2_000)
    Instance.zone_entered(zone, guid, 2686)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert said() == FlankTanks.tank(@exile).taken_out
  end

  for view <- [:zone, :range] do
    test "a late observer sees the same Tank Root and its removal (#{view})" do
      previous = Application.fetch_env(:bezgelor_world, :player_view)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, :player_view, value)
          :error -> Application.delete_env(:bezgelor_world, :player_view)
        end
      end)

      settings = if unquote(view == :range), do: [range: 150.0], else: []
      Application.put_env(:bezgelor_world, :player_view, settings)
      zone = zone()
      at = FlankTanks.tank(@exile).arrival
      {_id, guid} = player(zone, @exile, [1, 0, 0], at)
      seat(zone, guid, @exile)
      vehicle = riding(zone, guid).guid
      act(zone, [{:player_cast, guid, @root, guid}])

      assert_receive {:sent, :server_entity_cc_state_set, <<^vehicle::little-32, _::binary>> = set,
                      :ok},
                     3_000

      # The observer has its own mailbox. No packet to the pilot can satisfy these checks.
      observer =
        Task.async(fn ->
          conn = connection()

          try do
            enter(zone, conn,
              id: 91_000 + System.unique_integer([:positive]),
              position: beside(at, 5.0)
            )

            assert <<^vehicle::little-32, _::binary>> = await_packet(:server_unit_in_use)
            assert await_packet(:server_entity_cc_state_set) == set
            # The pilot and vehicle both release the hold. Compare the vehicle on both clients.
            assert_receive {:sent, :server_entity_cc_state_remove,
                            <<^vehicle::little-32, _::binary>> = released, :ok},
                           17_000

            released
          after
            Process.unlink(conn)
            Process.exit(conn, :shutdown)
          end
        end)

      assert_receive {:sent, :server_entity_cc_state_remove,
                      <<^vehicle::little-32, _::binary>> = removal, :ok},
                     17_000

      assert Task.await(observer, 5_000) == removal
    end
  end

  test "a tank that roots hold outside the Highlands is not lost before they let go" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
    seat(zone, guid, @exile)
    act(zone, [{:player_cast, guid, @root, guid}])
    assert eventually(fn -> @root in auras(zone, guid) end, 3_000)
    Instance.zone_entered(zone, guid, 2686)
    Process.sleep(4_500)
    assert riding(zone, guid)
    assert eventually(fn -> riding(zone, guid) == nil end, 16_000)
  end

  test "the roots' attackers and the border timer belong to the ride that started them" do
    tank = FlankTanks.tank(@exile)
    {[], initial} = Scripts.FlankTanks.on_load(nil)

    context = fn ride, zone ->
      info = %{
        world_zone_id: zone,
        mount: %{creature_id: tank.vehicle, guid: ride},
        quests: with_quest(BezgelorWorld.Quest.QuestLog.new(), @exile, [1, 0, 0])
      }

      %Context{z: %{player_info: %{1 => info}}, state: initial}
    end

    here = context.(10, tank.zone)
    point = %{player: 1, point: 2}
    {actions, _} = Scripts.FlankTanks.on_signal("flank_point", point, here)
    [{:timer, attack, _, attackers}] = Enum.filter(actions, &match?({:timer, _, _, _}, &1))
    [{:timer, border, _, exit}] = Scripts.FlankTanks.on_enter_zone(%{guid: 1}, 4224, here)

    for {name, data} <- [{attack, attackers}, {border, exit}] do
      assert [_ | _] = Scripts.FlankTanks.on_timer(name, data, context.(10, 4224))
      assert :ok = Scripts.FlankTanks.on_timer(name, data, context.(11, 4224))
    end
  end

  test "who leaves during the fade gets their screen back" do
    zone = zone()
    {_id, guid} = player(zone, @exile, [0, 0, 0], @sides[@exile].beside)
    [%{entity: %{guid: unit}}] = creatures_of(zone, 40_234, @sides[@exile].beside, 15.0)

    trigger(zone, "FlankTanks", :on_activate, [
      %{guid: guid},
      %{creature_id: 40_234, guid: unit},
      :activate
    ])

    trigger(zone, "FlankTanks", :on_remove_from_map, [%{guid: guid}])
    assert await_packet(:server_cinematic_white_out, 5_000)
    assert await_packet(:server_cinematic_end, 5_000)
    Process.sleep(1_500)
    assert riding(zone, guid) == nil
  end

  # In the recordings a Peep that comes to the tank dies there and its health bar does not move; ours stopped to swing outside
  # Tank Stomp's circle and took the tank down (GitHub #4341).
  test "a Peep that comes to a standing tank is crushed before it swings" do
    zone = zone()
    at = FlankTanks.tank(@dominion).arrival
    {_id, guid} = player(zone, @dominion, [1, 0, 0], at)
    seat(zone, guid, @dominion)
    act(zone, [{:apply_aura, guid, @stomp}, {:spawn, @peep, beside(at, 12.0), tag: :peep, level: 46}])
    [%{entity: %{guid: peep}}] = creatures_of(zone, @peep, at, 13.0)
    disable_deflection(zone, peep)
    act(zone, [{:engage, {:spawned, :peep}, guid}])

    assert eventually(fn -> match?(%{ai: %{state: :dead}}, state(zone).zone_creatures.creatures[peep]) end, 6_000)
    # (a hit of its would land 334 ms after the swing)
    Process.sleep(800)
    assert riding(zone, guid).health == @tank_health
    assert script_errors(zone) == []
  end

  # Tank Stomp's circle reaches a Crawler at 3.8 m (3 m and half its hit radius). Set off farther out it missed, and did not
  # go off again while the Crawler stayed near.
  test "Tank Stomp waits until a Crawler is inside its circle" do
    zone = zone()
    at = FlankTanks.tank(@dominion).arrival
    {_id, guid} = player(zone, @dominion, [1, 0, 0], beside(at, 12.0))
    seat(zone, guid, @dominion)
    act(zone, [
      {:spawn, 46_330, at, tag: :crawler, level: 46},
      {:set_flags, {:spawned, :crawler}, %{passive: true, stationary: true}}
    ])
    [%{entity: %{guid: crawler}}] = creatures_of(zone, 46_330, at, 1.0)
    disable_deflection(zone, crawler)
    dead? = fn -> match?(%{ai: %{state: :dead}}, state(zone).zone_creatures.creatures[crawler]) end

    Instance.player_moved(zone, guid, beside(at, 3.9), nil)
    Process.sleep(600)
    refute dead?.()
    Instance.player_moved(zone, guid, beside(at, 3.0), nil)
    assert eventually(dead?, 3_000)
    assert script_errors(zone) == []
  end

  test "running over a Peep crushes it" do
    zone = zone()

    [%{entity: %{guid: peep, position: at}} | _] =
      creatures_of(zone, @peep, FlankTanks.tank(@dominion).arrival, 150.0)

    {_id, guid} = player(zone, @dominion, [1, 0, 0], beside(at, 30.0))
    seat(zone, guid, @dominion)
    act(zone, [{:apply_aura, guid, @stomp}])
    dead? = fn -> match?(%{ai: %{state: :dead}}, state(zone).zone_creatures.creatures[peep]) end

    # (a Peep can deflect one; the tank comes back)
    assert Enum.any?(1..4, fn _ ->
             walk(zone, guid, beside(at, 30.0))
             Process.sleep(600)
             walk(zone, guid, beside(at, 1.0))
             eventually(dead?, 1_500)
           end)
  end

  describe "Call in Flank Tank" do
    test "leaving the map cancels a call still in flight" do
      zone = zone()
      tank = FlankTanks.tank(@exile)
      {_id, guid} = player(zone, @exile, [1, 0, 0], tank.arrival)
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])
      assert {:tank_comes, guid} in script(zone, "FlankTanks").timers
      assert {:ok, _} = Instance.leave(zone, guid)
      refute {:tank_comes, guid} in script(zone, "FlankTanks").timers
      assert script_errors(zone) == []
    end

    test "is offered beside both steps after the ride" do
      wanted = fn objectives ->
        log = BezgelorWorld.Quest.QuestLog.new() |> with_quest(@dominion, objectives)
        for {@call, objective} <- Abilities.wanted(log), do: objective
      end

      assert wanted.([0, 0, 0]) == []
      assert wanted.([1, 1, 0]) == [14_042]
      assert wanted.([1, 3, 0]) == [14_043]
    end

    test "brings a tank, one at a time, that blows up when the quest is achieved" do
      zone = zone()
      tank = FlankTanks.tank(@exile)
      {id, guid} = player(zone, @exile, [1, 3, 0], tank.arrival)
      collect_packets(200)

      Instance.cast_objective_ability(zone, guid, %{spell4_id: @call})
      assert await_packet(:server_story_text_communicator, 4_000)

      assert eventually(
               fn -> creatures_of(zone, tank.vehicle, tank.arrival, 20.0) != [] end,
               6_000
             )

      [%{entity: %{guid: parked, position: beside}}] =
        creatures_of(zone, tank.vehicle, tank.arrival, 20.0)

      # A second call while it stands there brings none.
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])
      Process.sleep(3_000)
      assert [_] = creatures_of(zone, tank.vehicle, tank.arrival, 20.0)

      # A nearby player on the same step cannot board the caller's private tank.
      {_other_id, other} = player(zone, @exile, [1, 3, 0], beside)
      Instance.board_vehicle(zone, other, parked)
      assert riding(zone, other) == nil

      walk(zone, guid, beside)
      Instance.board_vehicle(zone, guid, parked)
      assert eventually(fn -> match?(%{health: @tank_health}, riding(zone, guid)) end, 3_000)

      assert eventually(
               fn -> creatures_of(zone, tank.vehicle, tank.arrival, 20.0) == [] end,
               2_000
             )

      assert eventually(fn -> @stomp in auras(zone, guid) end, 2_000)

      act(zone, [{:advance_objective, guid, 14_574, 1}])
      assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
      assert steps(id, @exile) == [1, 3, 1]
      refute @stomp in auras(zone, guid)
      assert script_errors(zone) == []
    end

    for {name, objectives} <- [{"the points", [1, 1, 0]}, {"the Mauler", [1, 3, 0]}] do
      test "a tank lost at #{name} is replaced, also after a death and after leaving the world" do
        zone = zone()
        pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
        tank = FlankTanks.tank(@dominion)
        {id, guid} = player(zone, @dominion, unquote(objectives), tank.arrival)
        seat(zone, guid, @dominion)
        lose_tank(zone, guid)
        call_and_board(zone, guid, @dominion)

        # Death on foot, after that tank is gone too.
        lose_tank(zone, guid)
        Instance.death_admin(zone, guid, :kill)
        assert eventually(fn -> entity(zone, guid).health == 0 end, 2_000)
        Instance.death_admin(zone, guid, :revive)
        assert eventually(fn -> entity(zone, guid).health > 0 end, 2_000)
        call_and_board(zone, guid, @dominion)

        # Out of the world in the tank (a logout, a teleport), and back on foot.
        assert {:ok, _} = Instance.leave(zone, guid)

        guid =
          enter(zone, connection(),
            id: id,
            position: tank.arrival,
            character: [level: 46, class: 5, faction_id: 166, world_zone_id: tank.zone]
          )

        assert riding(zone, guid) == nil
        assert steps(id, @dominion) == unquote(objectives)
        call_and_board(zone, guid, @dominion)
        assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
        assert script_errors(zone) == []
      end
    end

    test "is refused to who sits in a tank, and does not put them out of it" do
      zone = zone()
      {_id, guid} = player(zone, @exile, [1, 0, 0], FlankTanks.tank(@exile).arrival)
      seat(zone, guid, @exile)
      # The client sends its exit before such a cast.
      Instance.dismount(zone, guid)
      Instance.cast_objective_ability(zone, guid, %{spell4_id: @call})
      assert await_packet(:server_spell_cast_result)
      Process.sleep(2_500)
      assert riding(zone, guid)
    end

    test "brings none outside the Desolate Highlands" do
      zone = zone()
      tank = FlankTanks.tank(@exile)
      {_id, guid} = player(zone, @exile, [1, 0, 0], tank.arrival)
      Instance.zone_entered(zone, guid, 4224)
      collect_packets(200)
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])
      assert await_packet(:server_story_text_communicator, 2_000)
      Process.sleep(3_000)
      assert creatures_of(zone, tank.vehicle, tank.arrival, 20.0) == []
    end

    test "does not come to a player who has left the Highlands since, and one boarded outside them is lost" do
      zone = zone()
      tank = FlankTanks.tank(@exile)
      {_id, guid} = player(zone, @exile, [1, 0, 0], tank.arrival)
      collect_packets(200)
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])
      assert said() == tank.incoming
      Instance.zone_entered(zone, guid, 4224)
      assert said() == tank.not_here
      assert creatures_of(zone, tank.vehicle, tank.arrival, 20.0) == []

      Instance.zone_entered(zone, guid, 2687)
      assert said() == tank.may_call
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])
      assert said() == tank.incoming

      assert eventually(
               fn -> creatures_of(zone, tank.vehicle, tank.arrival, 20.0) != [] end,
               4_000
             )

      [%{entity: %{guid: parked, position: beside}}] =
        creatures_of(zone, tank.vehicle, tank.arrival, 20.0)

      Instance.zone_entered(zone, guid, 4224)
      walk(zone, guid, beside)
      Instance.board_vehicle(zone, guid, parked)
      assert eventually(fn -> riding(zone, guid) != nil end, 2_000)
      assert eventually(fn -> riding(zone, guid) == nil end, 5_000)
      assert said() == tank.taken_out
    end

    test "one nobody got into blows up with the quest's end" do
      zone = zone()
      tank = FlankTanks.tank(@exile)
      {_id, guid} = player(zone, @exile, [1, 0, 0], tank.arrival)
      trigger(zone, "FlankTanks", :on_signal, ["call_tank", guid])

      assert eventually(
               fn -> creatures_of(zone, tank.vehicle, tank.arrival, 20.0) != [] end,
               4_000
             )

      Instance.quest_abandon(zone, guid, @exile)

      assert eventually(
               fn ->
                 match?(
                   [%{ai: %{state: :dead}}],
                   creatures_of(zone, tank.vehicle, tank.arrival, 20.0)
                 )
               end,
               2_000
             )

      assert eventually(
               fn -> creatures_of(zone, tank.vehicle, tank.arrival, 20.0) == [] end,
               9_000
             )
    end
  end

  test "the Mauler's health is the client's formula, as the tank's" do
    assert BezgelorWorld.CreatureProperties.max_health(@mauler, 45) == 29_941
    assert BezgelorWorld.CreatureProperties.max_health(38_378, 46) == @tank_health
  end

  defp with_quest(log, id, objectives),
    do: %{
      log
      | quests:
          Map.put(log.quests, id, %{
            id: id,
            state: 1,
            flags: 2,
            objectives: objectives,
            reset: nil
          })
    }
end
