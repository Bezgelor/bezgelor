defmodule BezgelorWorld.Quest.OpeningDoorsTest do
  @moduledoc """
  Both factions' Opening Doors lab encounter and epilogue must be played to
  earn credit. The test uses retail rows when they are installed and otherwise
  supplies only the fields the server needs.
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data

  alias BezgelorCore.EntityId
  alias BezgelorData.{PublicEvents, Store}
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic.{OpeningDoorsGenesis, OpeningDoorsRescue}
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.OpeningDoors
  alias BezgelorWorld.Sweep.Semantics
  alias BezgelorWorld.Teleporters

  @quest 8870
  @exile_quest 8869
  @factions %{@quest => 166, @exile_quest => 167}
  @event 444
  @world 2173
  @arrival 38_712
  @meeting 38_772
  @core 38_983
  @arena 38_965
  @west_pod {-29.537, -151.831, -217.15}
  @east_pod {30.196, -151.831, -217.15}
  @avatar_place 38_796
  @security 38_968
  @security_guide 38_782
  @personnel 38_967
  @personnel_guide 38_783
  @lab_cube 38_969
  @briefing 38_773
  @mainframe 39_022
  @enemies [48_130, 48_131, 48_132, 48_133, 48_135]
  @earth_fire 39_014
  @earth_room 39_015
  @water_air 39_017
  @water_room 39_018
  @life 39_162
  @life_boss 39_772
  @logic 39_161
  @logic_boss 39_771
  @primal_cube 39_024
  @lab_pad 38_959
  @chamber_pad 38_984
  @drusera_place 39_028
  @datacube_place 39_027
  @direction_marker 41_093
  @drusera 48_318
  @avatar 48_320
  @datacube 48_447
  @undiscovered_cube 48_448
  @player 156_301
  @other_player 156_302
  @report_position {-0.1, -152.1, -215.0}

  # The optional client parser checks every spawn and combat packet before the cast result.
  @cast_result_timeout if BezgelorProtocol.ClientOracle.available?(), do: 10_000, else: 1_000

  setup do
    fixtures()
    for id <- [@player, @other_player], do: MemoryStore.reset(id)
    on_exit(fn -> for id <- [@player, @other_player], do: MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:group, 1563}},
        scripts: [{:map, [@world], OpeningDoors, nil}]
      )

    {:ok, zone: zone}
  end

  test "the quest audit routes both final objectives to the rescue script" do
    for {quest, id} <- [{@quest, 15_939}, {@exile_quest, 15_936}] do
      assert {:ok, %{objectives: [_, _, %{id: ^id} = final]}} = Info.get(quest)

      assert Semantics.route(final, %{members: %{}, effects: MapSet.new(), events: %{}}) ==
               :quest_script
    end
  end

  test "arrival, the reported movement and leaving early do not discover the secrets", %{
    zone: zone
  } do
    assert {OpeningDoors, nil} in Registry.lookup(:map, @world)

    seed(@player)
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    move(zone, player, @report_position)
    assert_pending(@player)
    refute action?(zone, {:leave_instance, player})

    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(zone, player)
    assert_pending(@player)

    enter_lab(zone, @player, connection())
    assert_event_started()
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "a new run credits a previously collected cube only at its active step and pedestal", %{
    zone: zone
  } do
    seed(@player, @quest)
    seed(@other_player, @exile_quest)

    for {id, quest} <- [{@player, @quest}, {@other_player, @exile_quest}] do
      player = enter_lab(zone, id, connection(), quest)
      assert {:ok, _, _} = Instance.transfer_out(zone, player)
      refute script_state(zone, "OpeningDoors")[player]

      # The event restarts on entry, but the character retains all three discoveries.
      found = Map.new(573..575, &{{:datacube, &1}, 1})
      PlayerCache.put_datacubes(id, found)
      on_exit(fn -> PlayerCache.delete(id) end)
      player = enter_lab(zone, id, connection(), quest)
      event = script_state(zone, "OpeningDoors")[player]
      assert event.objectives[1769].status == :active

      for {objective, next, marker} <- [
            {1745, 2471, @lab_cube},
            {1754, 1755, @primal_cube},
            {1757, 1759, @datacube_place}
          ] do
        # Fast-forward a copy through the preceding steps, leaving the live run at the entrance.
        active =
          event.definition.sequence
          |> List.flatten()
          |> Enum.take_while(&(&1 != objective))
          |> Enum.reduce(event, fn step, run ->
            {run, _} = PublicEvent.advance(run, step, 100, event.started_at, player)
            {run, _} = PublicEvent.tick(run, event.started_at)
            run
          end)

        assert active.objectives[objective].status == :active

        check = fn at ->
          move(zone, player, at)
          state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
          ctx = %Context{z: state, now: event.started_at, state: %{player => active}}
          {_, runs} = OpeningDoors.on_timer(:check, nil, ctx)
          runs[player].objectives
        end

        assert check.(offset(position(marker), 10.0))[objective].status == :active
        assert check.(position(marker))[next].status == :active
      end

      assert PlayerCache.datacubes(id) == found
      assert {:ok, _, _} = Instance.transfer_out(zone, player)
    end
  end

  test "the shared lab pad stays usable without an event", %{zone: zone} do
    conn = connection()
    player = enter_lab(zone, @player, conn)
    refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
    through_pad(zone, player, conn, :in, @chamber_pad)
    assert script_errors(zone) == []
  end

  test "a quest from the other faction cannot start the event", %{zone: zone} do
    seed(@player, @exile_quest)
    player = enter_lab(zone, @player, connection())
    refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
    assert_pending(@player, @exile_quest)
  end

  test "the lab pad stays locked early and leaving at the pad clears the run", %{zone: zone} do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    assert_pad_locked(zone, player)
    assert script_state(zone, "OpeningDoors")[player].objectives[1769].status == :active
    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(zone, player)
    refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "the lab requires a nearby briefing and the correct console cast", %{zone: zone} do
    seed(@player)
    seed(@other_player)
    other = enter_lab(zone, @other_player, connection(other_player_relay()))
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    assert creatures_of(zone, @drusera, position(@meeting), 10.0) == []
    move(zone, player, offset(position(@meeting), 12.0))
    drusera = find_actor(zone, @drusera, @meeting, player)
    assert Instance.get_creature(zone, drusera).spawn_def.birth
    guide = {:spawned, {:guide, player}}
    assert_action(zone, {:cast, ^guide, 48_593, ^guide})
    assert script_state(zone, "OpeningDoors")[player].objectives[1769].status == :active
    move(zone, other, position(@meeting))
    move(zone, player, position(@meeting))
    assert_objective(1768, 1)
    assert ^drusera = find_actor(zone, @drusera, @meeting, player)
    other_guide = find_actor(zone, @drusera, @meeting, other)
    refute drusera == other_guide
    Instance.entity_interact(zone, player, other_guide)
    move(zone, player, offset(position(@meeting), 12.0))
    Instance.entity_interact(zone, player, drusera)
    move(zone, player, position(@lab_cube))
    Instance.activate_unit(zone, player, find_actor(zone, 48_443, @lab_cube), :plain)
    assert script_state(zone, "OpeningDoors")[player].objectives[1768].status == :active

    talk(zone, player, @meeting)
    assert_objective(1740, 1)
    core = find_actor(zone, 48_304, @core)
    Instance.activate_unit(zone, player, core, :cast, 1740)
    move(zone, player, position(@core))
    Instance.activate_unit(zone, player, core, :plain)
    assert script_state(zone, "OpeningDoors")[player].objectives[1740].status == :active
    assert_wave(zone, [])
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "the current wave survives a reload, resets on a wipe and ends on departure", %{zone: zone} do
    seed(@player)
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    start_combat(zone, player)
    clear_wave(zone, player, [48_130], 5)
    assert_wave(zone, [48_131, 48_132])

    player = transfer_within(zone, player, conn, position(@arena), 2597)
    assert_event_started()
    assert module_count(zone, player) == 5
    [first, _] = assert_wave(zone, [48_131, 48_132])
    kill(zone, player, first)
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert_wave(zone, [])
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    assert_wave(zone, [48_131, 48_132])
    assert module_count(zone, player) == 5

    assert {:ok, saved, _} = Instance.leave_status(zone, player)
    assert_wave(zone, [])
    assert module_count(zone, player) == 5
    conn = connection()
    assert ^player = reconnect(zone, saved, conn, @quest)
    assert_event_started()
    assert_wave(zone, [48_131, 48_132])
    trigger(zone, "OpeningDoors", :on_timer, [{:forget, player}, nil])
    assert module_count(zone, player) == 5

    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(zone, player)
    assert_wave(zone, [])
    refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
    enter_lab(zone, @player, conn)
    assert_event_started()
    assert script_state(zone, "OpeningDoors")[player].objectives[1769].status == :active
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  # The wake at a Holo-Crypt is a change of world into the same instance: the player's unit has its other id
  # (`BezgelorCore.EntityId.next_player/1`), and the run is still theirs (`BezgelorWorld.Zone.ReturningPlayer`).
  test "the current wave and the modules survive a wake that gives the player their other unit id",
       %{zone: zone} do
    on_exit(fn ->
      if EntityId.player(@player) != 0x2000_0000 + @player, do: EntityId.next_player(@player)
    end)

    seed(@player)
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    start_combat(zone, player)
    clear_wave(zone, player, [48_130], 5)
    assert_wave(zone, [48_131, 48_132])

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    assert {:ok, entity, cooldowns} = Instance.transfer_out(zone, player, true)
    woken = EntityId.next_player(@player)
    assert woken != player

    character = %{
      id: @player,
      name: "Scripted",
      race: 1,
      sex: 0,
      class: 1,
      level: 24,
      faction_id: @factions[@quest],
      login: false
    }

    assert :ok =
             Instance.enter(
               zone,
               %{entity | guid: woken, position: position(@arena)},
               character,
               conn,
               cooldowns
             )

    Instance.zone_entered(zone, woken, 2597)
    assert_event_started()
    runs = script_state(zone, "OpeningDoors")
    refute Map.has_key?(runs, player)
    assert %PublicEvent{} = runs[woken]
    assert module_count(zone, woken) == 5
    [first, _] = assert_wave(zone, [48_131, 48_132])
    kill(zone, woken, first)
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "an expired reconnect window discards the guide and event", %{zone: zone} do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    move(zone, player, position(@meeting))
    guide = find_actor(zone, @drusera, @meeting, player)
    assert {:ok, _} = Instance.leave(zone, player)
    grace = BezgelorWorld.Instances.Rules.relog_grace_ms()
    assert_action(zone, {:timer, {:forget, ^player}, ^grace})
    trigger(zone, "OpeningDoors", :on_timer, [{:forget, player}, nil])
    refute Map.has_key?(script_state(zone, "OpeningDoors"), player)
    refute Instance.get_creature(zone, guide)
    assert_pending(@player)
    assert script_errors(zone) == []
  end

  test "a late arrival shares the fight but must earn the missing modules", %{zone: zone} do
    seed(@player)
    first = enter_lab(zone, @player, connection())
    assert_event_started()
    start_combat(zone, first)
    clear_wave(zone, first, [48_130], 5)

    seed(@other_player)
    late = enter_lab(zone, @other_player, connection())
    assert_event_started()
    # The core's activation spell sets the shared terminal busy for its first user.
    core = find_actor(zone, 48_304, @core)
    assert eventually(fn -> Instance.get_creature(zone, core)[:busy] != true end, 6_000)
    start_combat(zone, late)
    assert module_count(zone, late) == 0

    for {ids, count} <- [{[48_131, 48_132], 10}, {[48_131, 48_133], 15}] do
      for enemy <- assert_wave(zone, ids), do: kill(zone, first, enemy)
      assert eventually(fn -> module_count(zone, first) == count end, 3_000)
      assert module_count(zone, late) == count - 5
    end

    assert script_state(zone, "OpeningDoors")[first].objectives[1743].status == :active
    assert script_state(zone, "OpeningDoors")[late].objectives[1741].status == :active
    clear_wave(zone, late, [48_131, 48_133], 15)
    assert script_state(zone, "OpeningDoors")[late].objectives[1743].status == :active
    assert module_count(zone, first) == 15
    assert script_errors(zone) == []
  end

  @tag timeout: 180_000
  test "the Dominion quest grants credit once when the rescue cinematic ends", %{zone: zone} do
    finish_episode(zone, @quest, :ended)
  end

  @tag timeout: 180_000
  test "the Exile quest grants credit once if the rescue cinematic times out", %{zone: zone} do
    finish_episode(zone, @exile_quest, :timeout)
  end

  defp finish_episode(zone, quest, ending) do
    seed(@player, quest)
    seed(@other_player)
    other = enter_lab(zone, @other_player, connection(other_player_relay()))
    conn = connection()
    player = enter_lab(zone, @player, conn, quest)
    assert_event_started()

    clear_lab(zone, player, quest)

    # Another player can be doing Core Control while this one uses a decanter.
    if quest == @quest do
      move(zone, other, position(@meeting))

      assert eventually(
               fn ->
                 script_state(zone, "OpeningDoors")[other].objectives[1768].status == :active
               end,
               3_000
             )

      talk(zone, other, @meeting)
      move(zone, other, position(@core))
      Instance.activate_unit(zone, other, find_actor(zone, 48_304, @core), :cast, 1740)
      assert_wave(zone, [48_130])
    end

    clear_elemental_rooms(zone, player, quest)

    if quest == @quest do
      assert module_count(zone, other) == 0
      assert_wave(zone, [48_130])
    else
      assert script_state(zone, "OpeningDoors")[other].objectives[1769].status == :active
    end

    assert_pending(@other_player)

    player = through_pad(zone, player, conn, "in", @chamber_pad, quest)
    assert_event_started()
    assert_objective(1756, 1)

    # Leaving before the conversation must let the player re-enter at the same step.
    player = through_pad(zone, player, conn, "out", @lab_pad, quest)
    assert_event_started()
    player = through_pad(zone, player, conn, "in", @chamber_pad, quest)
    assert_event_started()
    assert script_state(zone, "OpeningDoors")[player].objectives[1756].status == :active
    drusera = find_actor(zone, @drusera, @drusera_place)
    cube = find_actor(zone, @datacube, @datacube_place)

    assert drusera in Instance.hidden_units(zone, player)

    assert find_actor(zone, @undiscovered_cube, @datacube_place) in Instance.hidden_units(
             zone,
             player
           )

    refute drusera in Instance.hidden_units(zone, other)

    # Only the player approaching the platform sees the reveal. A distant talk does not count.
    move(zone, player, offset(position(@drusera_place), 20.0))
    assert_action(zone, {:cinematic, ^player, OpeningDoorsGenesis})
    refute action?(zone, {:cinematic, other, OpeningDoorsGenesis})

    # The camera can only hide units already known to the client. Check the
    # connection's packet order, including the opening and closing notifies.
    assert_receive {:sent, :server_cinematic_complete, _, :ok}, 3_000
    duration = OpeningDoorsGenesis.duration_ms()

    assert [:drusera, :notify, :notify] ==
             Enum.flat_map(collect_packets(0), fn
               {:server_entity_create, <<^drusera::little-32, _::binary>>} -> [:drusera]
               {:server_cinematic_notify, <<_::32, ^duration::little-32, _::binary>>} -> [:notify]
               _ -> []
             end)

    refute drusera in Instance.hidden_units(zone, player)
    Instance.cinematic_state(zone, player, 3)
    move(zone, player, offset(position(@drusera_place), 20.0))
    packets = refute_packet(:server_cinematic_notify, 400)
    duplicate? = &match?({:server_entity_create, <<^drusera::little-32, _::binary>>}, &1)
    refute Enum.any?(packets, duplicate?)
    refute drusera in Instance.hidden_units(zone, player)

    assert find_actor(zone, @undiscovered_cube, @datacube_place) in Instance.hidden_units(
             zone,
             player
           )

    Instance.entity_interact(zone, player, drusera)
    _ = Instance.info(zone)
    refute_objective(1757, 1)

    # Reaching the cube before the talk cannot advance the story.
    move(zone, player, position(@datacube_place))
    Instance.activate_unit(zone, player, cube, :plain)
    move(zone, player, position(@drusera_place))
    Instance.entity_interact(zone, player, drusera)
    assert_objective(1757, 1)
    assert_voice(zone, player, drusera, 505_692)
    assert_pending(@player, quest)
    refute action?(zone, {:leave_instance, player})

    move(zone, player, position(@datacube_place))
    undiscovered = find_actor(zone, @undiscovered_cube, @datacube_place)
    refute undiscovered in Instance.hidden_units(zone, player)
    cast(zone, player, @undiscovered_cube, undiscovered, 1757)
    assert_objective(1759, 1)
    assert_pending(@player, quest)

    # Logging back in at the chamber cube must not send the tracker to Core Control.
    assert {:ok, saved, _} = Instance.leave_status(zone, player)
    conn = connection()
    assert ^player = reconnect(zone, saved, conn, quest)
    assert_event_started()
    assert script_state(zone, "OpeningDoors")[player].objectives[1759].status == :active

    # Simply returning to the lab is not the escape and awards nothing.
    player = through_pad(zone, player, conn, "out", @lab_pad, quest)
    assert_event_started()
    assert_objective(1770, 1)
    assert_action(zone, {:apply_aura, ^player, 72_924})
    assert_action(zone, {:timer, {:lab_hazard, :escape, ^player}, _, _})

    if match?({:ok, _}, Store.get_creature_full(48_922)) do
      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerSpellStart{spell4_id: 47_111, telegraph_positions: [%{telegraph_id: 9331}]}}
      )
    end

    assert_pending(@player, quest)
    assert_pending(@other_player)
    move(zone, player, @report_position)
    assert_hazard(zone, player, :escape, :rock, @report_position, 48_756, 47_003)

    move(zone, player, {-0.4, -148.98, -244.02})
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    refute action?(zone, {:timer, {:rescue_scene, player}, 3_000})
    move(zone, player, {0.0, -148.21, -250.5})
    assert_action(zone, {:timer, {:rescue_scene, ^player}, 3_000})

    assert_action(
      zone,
      {:push, ^player, {0.0, -152.117, -222.0}, [flight: %{ms: 1000, height: 2.5}]}
    )

    assert_action(
      zone,
      {:packet, ^player,
       %World.ServerCinematicMissileActorAdd{to_unit_id: ^player, spell4_client_missile_id: 6671}}
    )

    assert_action(
      zone,
      {:packet, ^player,
       %World.ServerCinematicVisualEffectAdd{
         unit_id: ^player,
         visual_effect_id: 32_109,
         delay: 1000
       }}
    )

    refute action?(zone, {:cinematic, player, OpeningDoorsRescue})
    trigger(zone, "OpeningDoors", :on_timer, [{:evacuate, player}, nil])
    assert_pending(@player, quest)

    # A reload interrupts this rescue. Neither a late Ended nor the old timer can credit it.
    fires = fn ->
      for fire <- creatures_of(zone, 48_922, @report_position, 300.0),
          {x, _, z} = fire.entity.position,
          into: MapSet.new(),
          do: {x, z}
    end

    before_shot = fires.()
    trigger(zone, "OpeningDoors", :on_timer, [{:rescue_scene, player}, nil])
    assert_cinematic(zone, player, OpeningDoorsRescue)
    assert script_state(zone, "OpeningDoors")[:fires] == %{}

    if match?({:ok, _}, Store.get_creature_full(48_922)) do
      assert {-7.0, -222.0} in before_shot
      assert {7.0, -222.0} in before_shot
      assert fires.() == MapSet.delete(before_shot, {-7.0, -222.0})
    end

    assert_action(zone, {:timer, {:evacuate, ^player}, 35_000})
    assert_action(zone, {:cancel_timer, {:lab_hazard, :escape, ^player}})
    assert creatures_of(zone, 48_756, @report_position, 2.0) == []
    assert_pending(@player, quest)
    player = transfer_within(zone, player, conn, @report_position, 2597, quest)
    assert_event_started()
    Instance.cinematic_state(zone, player, 3)
    trigger(zone, "OpeningDoors", :on_timer, [{:evacuate, player}, nil])
    assert script_state(zone, "OpeningDoors")[player].objectives[1770].status == :active
    assert_pending(@player, quest)
    refute action?(zone, {:leave_instance, player})

    move(zone, player, position(@arrival))

    assert eventually(
             fn -> match?({:blasting, _}, script_state(zone, "OpeningDoors")[player]) end,
             2_000
           )

    trigger(zone, "OpeningDoors", :on_timer, [{:rescue_scene, player}, nil])
    assert_cinematic(zone, player, OpeningDoorsRescue)
    refute action?(zone, {:cinematic, other, OpeningDoorsRescue})
    assert_pending(@player, quest)

    case ending do
      :ended -> Instance.cinematic_state(zone, player, 3)
      :timeout -> trigger(zone, "OpeningDoors", :on_timer, [{:evacuate, player}, nil])
    end

    assert_action(zone, {:leave_instance, ^player})
    assert %{state: 2, objectives: [1, 1, 1]} = saved(@player, quest)
    assert_pending(@other_player)
    refute action?(zone, {:leave_instance, other})

    end_packet = await_packet(:server_public_event_end)
    assert {:ok, @event, r} = PacketReader.read_bits(PacketReader.new(end_packet), 14)
    assert {:ok, 1, _} = PacketReader.read_bits(r, 32)

    {:ok, ^quest, r} =
      :server_quest_objective_update
      |> await_packet()
      |> PacketReader.new()
      |> PacketReader.read_bits(15)

    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, count, _} = PacketReader.read_uint32(r)
    assert {index, count} == {2, 1}

    Instance.cinematic_state(zone, player, 3)
    trigger(zone, "OpeningDoors", :on_timer, [{:evacuate, player}, nil])
    move(zone, player, offset(position(@arrival), 10.0))
    move(zone, player, position(@arrival))
    refute_packet(:server_quest_objective_update, 100)

    assert Enum.count(actions(zone), fn {_, action} -> action == {:leave_instance, player} end) ==
             1

    # The micro instance can be reused. The first departure must not shut
    # the remaining player in a side room.
    assert {:ok, _, _} = Instance.transfer_out(zone, player)
    assert [door] = creatures_of(zone, 48_974, {-59.98, -147.44, -57.26}, 1.0)
    assert door.door_open
    assert {:ok, _, _} = Instance.transfer_out(zone, other)
    refute Instance.get_creature(zone, door.entity.guid).door_open
    assert script_errors(zone) == []
  end

  defp assert_cinematic(zone, player, module) do
    assert_action(zone, {:cinematic, ^player, ^module})
    await_cinematic_notify(module.duration_ms())
    await_packet(:server_cinematic_complete)
  end

  # Read through the blast and its Complete in wire order. The parser can still
  # be checking the escape effects when the zone queues the rescue.
  defp await_cinematic_notify(duration) do
    case await_packet(:server_cinematic_notify) do
      <<_flags::16, _cancel::16, ^duration::little-32, _::binary>> -> :ok
      _ -> await_cinematic_notify(duration)
    end
  end

  defp seed(id, quest \\ @quest) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 0,
      objectives: [1, 1, 0],
      reset: nil
    })
  end

  defp enter_lab(zone, id, conn, quest \\ @quest) do
    enter(zone, conn,
      id: id,
      position: position(@arrival),
      health: 100_000,
      character: %{faction_id: @factions[quest], level: 24}
    )
  end

  defp other_player_relay do
    # Keep the other player's packets out of the first player's assertions.
    spawn_link(fn -> drain() end)
  end

  defp reconnect(zone, saved, conn, quest) do
    enter(zone, conn,
      id: @player,
      position: saved.position,
      health: saved.health,
      character: %{faction_id: @factions[quest], level: 24}
    )
  end

  defp drain do
    receive do
      _ -> drain()
    end
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp talk(zone, player, marker) do
    move(zone, player, position(marker))
    Instance.entity_interact(zone, player, find_actor(zone, @drusera, marker, player))
  end

  defp activate(zone, player, id, marker, next) do
    unit = find_actor(zone, id, marker)
    move(zone, player, Instance.get_creature(zone, unit).entity.position)
    cast(zone, player, id, unit, next)
    assert_objective(next, 1)
  end

  defp cast(zone, player, id, unit, client_id) do
    Instance.activate_unit(zone, player, unit, :cast, client_id)

    # The fixtures have no spells. Retail casts must confirm this target and client cast.
    with {:ok, %{spell4IdActivate00: spell}} when is_integer(spell) and spell > 0 <-
           Store.get_creature_full(id) do
      r = PacketReader.new(await_packet(:server_spell_confirm_cast))
      assert {:ok, ^client_id, r} = PacketReader.read_uint32(r)
      assert {:ok, _server_id, r} = PacketReader.read_uint32(r)
      assert {:ok, ^unit, _} = PacketReader.read_uint32(r)
    end
  end

  defp start_combat(zone, player) do
    move(zone, player, position(@meeting))
    assert_objective(1768, 1)
    talk(zone, player, @meeting)
    assert_objective(1740, 1)
    activate(zone, player, 48_304, @core, 1741)
    move(zone, player, position(@arena))
  end

  defp clear_lab(zone, player, quest) do
    start_combat(zone, player)
    avatar = find_actor(zone, @avatar, @avatar_place)
    drusera = find_actor(zone, @drusera, @briefing, player)
    guide = {:spawned, {:guide, player}}
    target = find_actor(zone, 48_983, @core, player)
    beams = assert_contest(zone, player, drusera, avatar, target)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    refute_received {:sent, :server_cinematic_missile_actor_add, _, _}
    assert_voice(zone, player, drusera, 505_657)

    assert 1 ==
             Enum.count(actions(zone), fn
               {_,
                {:packet, ^player, %World.ServerStoryTextUnit{unit_id: ^avatar, text_id: 340_665}}} ->
                 true

               _ ->
                 false
             end)

    clear_wave(zone, player, [48_130], 5)
    clear_wave(zone, player, [48_131, 48_132], 10)
    clear_wave(zone, player, [48_131, 48_133], 15)
    assert_objective(1743, 1)

    for beam <- beams do
      assert_action(
        zone,
        {:packet, ^player, %World.ServerCinematicMissileActorRemove{missile_actor_unit_id: ^beam}}
      )
    end

    refute Instance.get_creature(zone, target)

    for actor <- [drusera, avatar] do
      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerEntityCommand{guid: ^actor, commands: [%{type: :set_rotation_defaults}]}}
      )

      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerEntityStandState{unit_id: ^actor, stand_state: 3, emote_id: 0}}
      )
    end

    find_actor(zone, @drusera, @security_guide, player)
    assert_action(zone, {:cast, ^guide, 47_159, {:creature_id, 48_303}, [hold_facing: true]})
    activate(zone, player, 48_303, @security, 1742)
    find_actor(zone, @drusera, @personnel_guide, player)
    assert_action(zone, {:cast, ^guide, 47_159, {:creature_id, 48_302}, [hold_facing: true]})
    activate(zone, player, 48_302, @personnel, 1744)
    find_actor(zone, @drusera, @briefing, player)
    move(zone, player, position(@arena))
    [boss] = assert_wave(zone, [48_135])
    assert Instance.get_creature(zone, avatar)
    kill(zone, player, boss)
    assert_objective(1745, 1)
    assert_action(zone, {:cast, ^guide, 47_158, {:spawned, :avatar}, [hold_facing: true]})

    if match?({:ok, _}, Store.get(:spells, 47_158)) do
      assert_receive {:sent, :server_spell_start,
                      <<cast::little-32, 47_158::little-16, _::binary>>, :ok},
                     1_000

      assert_receive {:sent, :server_spell_go, <<^cast::little-32, _::binary>> = data, :ok}, 3_500
      assert avatar in BezgelorWorld.Test.SpellPacketDecode.go(data).target_ids
    end

    assert_action(
      zone,
      {:cast, ^guide, 62_891, {:creature_id, 48_444}, [hold_facing: true]},
      4_000
    )

    assert eventually(fn -> is_nil(Instance.get_creature(zone, avatar)) end, 4_000)

    # A fresh player sees the undiscovered cube. The other variant cannot credit a use.
    move(zone, player, position(@lab_cube))
    discovered = find_actor(zone, 48_443, @lab_cube)
    hidden = Instance.hidden_units(zone, player)
    assert discovered in hidden
    refute find_actor(zone, 48_444, @lab_cube) in hidden
    Instance.activate_unit(zone, player, discovered, :plain)
    assert script_state(zone, "OpeningDoors")[player].objectives[1745].status == :active
    activate(zone, player, 48_444, @lab_cube, 2471)
    talk(zone, player, @briefing)
    assert_objective(1747, 1)
    assert_voice(zone, player, drusera, 505_467)

    gates =
      for {id, at} <- [{48_974, {-59.98, -147.44, -57.26}}, {48_973, {59.91, -147.44, -57.26}}] do
        assert [door] = creatures_of(zone, id, at, 1.0)
        refute door[:door_open]
        door.entity.guid
      end

    activate(zone, player, 48_305, @mainframe, 1777)
    for door <- gates, do: assert(Instance.get_creature(zone, door).door_open)
    assert_pending(@player, quest)
  end

  defp assert_voice(zone, player, unit, text) do
    assert_action(
      zone,
      {:packet, ^player, %World.ServerStoryTextUnit{unit_id: ^unit, text_id: ^text}}
    )
  end

  test "leaving before the beams start removes the pending target", %{zone: zone} do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    move(zone, player, position(@meeting))
    assert_objective(1768, 1)
    talk(zone, player, @meeting)
    assert_objective(1740, 1)

    assert eventually(
             fn -> creatures_of(zone, @drusera, position(@briefing), 0.5) != [] end,
             12_000
           )

    hold_timers(zone, script(zone, "OpeningDoors").id, 0)
    activate(zone, player, 48_304, @core, 1741)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    target = find_actor(zone, 48_983, @core, player)
    assert script_state(zone, "OpeningDoors")[:contests][player] == :pending
    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(zone, player)
    refute Instance.get_creature(zone, target)
    refute_received {:sent, :server_cinematic_missile_actor_add, _, _}
    assert script_errors(zone) == []
  end

  test "a long contest renews both beams without replaying the poses or leaking effects" do
    ctx = %Context{now: 0, spawned: %{{:beam_target, @player} => [33]}}
    {start, token} = OpeningDoors.Contest.tick(ctx, @player, 11, 22, :pending)
    notify = {:packet, @player, %World.ServerCinematicNotify{delay: 120_000}}
    assert Enum.count(start, &(&1 == notify)) == 2
    assert {[], ^token} = OpeningDoors.Contest.tick(%{ctx | now: 32_000}, @player, 11, 22, token)

    {renew, next} = OpeningDoors.Contest.tick(%{ctx | now: 119_000}, @player, 11, 22, token)
    assert Enum.count(renew, &(&1 == notify)) == 2
    refute Enum.any?(renew, &match?({:packet, _, %World.ServerEntityStandState{}}, &1))
    assert {[], ^next} = OpeningDoors.Contest.tick(%{ctx | now: 120_000}, @player, 11, 22, next)

    for {added, removed} <- [{start, renew}, {renew, OpeningDoors.Contest.stop(@player, next)}] do
      beams =
        for {:packet, @player, %World.ServerCinematicMissileActorAdd{to_unit_id: 33} = beam} <-
              added,
            do: beam.missile_actor_unit_id

      glows =
        for {:packet, @player, %World.ServerCinematicVisualEffectAdd{} = glow} <- added,
            do: glow.visual_effect_unique_id

      assert length(beams) == 2
      assert length(glows) == 2

      for id <- beams do
        packet = %World.ServerCinematicMissileActorRemove{missile_actor_unit_id: id}
        assert {:packet, @player, packet} in removed
      end

      for id <- glows do
        packet = %World.ServerCinematicVisualEffectEnd{visual_effect_unique_id: id}
        assert {:packet, @player, packet} in removed
      end
    end
  end

  defp assert_contest(zone, player, drusera, avatar, target) do
    clash = Instance.get_creature(zone, target)
    assert clash.spawn_def.keep_height
    assert Context.distance(clash.entity.position, {0.52, -148.11, -166.50}) < 0.3
    refute CreatureView.shown_to?(clash, player_guid(@other_player))
    assert BezgelorData.CreatureVisualEffects.get(48_983) == [24_178, 43_525]

    for {from, to, missile, emote, effect} <- [
          {drusera, avatar, 6697, 47, 24_180},
          {avatar, drusera, 6698, 280, 24_179}
        ] do
      assert_receive {:sent, :server_cinematic_missile_actor_add,
                      <<_delay::32, beam::little-32, ^from::little-32, ^target::little-32,
                        ^missile::little-32>>, :ok},
                     3_000

      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerEntityCommand{
           guid: ^from,
           commands: [%{type: :set_rotation_face_unit, unit_id: ^to}]
         }}
      )

      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerEntityStandState{unit_id: ^from, stand_state: 7, emote_id: ^emote}}
      )

      assert_action(
        zone,
        {:packet, ^player,
         %World.ServerCinematicVisualEffectAdd{visual_effect_id: ^effect, unit_id: ^from}}
      )

      beam
    end
  end

  defp clear_elemental_rooms(zone, player, quest) do
    activate(zone, player, 48_306, @earth_fire, 1748)
    assert_spent_monitor(zone, player, 48_306, @earth_fire)
    assert script_state(zone, "OpeningDoors")[player].objectives[1802].status == :active
    collect_cores(zone, player, quest)
    assert_objective(1778, 1)

    # Fire the long survival timer through the zone after the actual terminal cast.
    %{id: script_id} = script(zone, "OpeningDoors")
    hold_timers(zone, script_id)
    terminal = find_actor(zone, 48_307, @water_air)
    move(zone, player, offset(Instance.get_creature(zone, terminal).entity.position, -6.0))
    cast(zone, player, 48_307, terminal, 1749)
    assert_objective(1749, 1)

    # Neither activation nor a replay should ask the client to draw 39018's huge region.
    assert_action(
      zone,
      {:packet, ^player,
       %World.ServerPublicEventObjectiveUpdate{objective: %{id: 1749, locations: [@water_air]}}}
    )

    event = script_state(zone, "OpeningDoors")[player]
    packet = PublicEvent.start_packet(event, PublicEvent.team_of(event, player), event.started_at)
    assert %{locations: [@water_air]} = Enum.find(packet.objectives, &(&1.id == 1749))
    assert_spent_monitor(zone, player, 48_307, @water_air)
    assert terminal in Instance.hidden_units(zone, player)
    refute terminal in Instance.hidden_units(zone, player_guid(@other_player))
    Instance.activate_unit(zone, player, terminal, :cast, 9001)

    assert_receive {:sent, :server_spell_cast_result, <<9001::little-32, _::binary>>, :ok},
                   @cast_result_timeout

    refute_received {:sent, :server_spell_confirm_cast, <<9001::little-32, _::binary>>, _}
    move(zone, player, position(@water_room))
    assert_action(zone, {:timer, {:holdout, ^player}, 155_000})

    refute Enum.any?(
             actions(zone),
             &match?({_, {:timer, {:lab_hazard, :holdout, ^player}, _, _}}, &1)
           )

    assert_pressure(zone, player, 200, World.ServerHazardAction.enable())
    assert_action(zone, {:timer, {:water_light, ^player}, 250, 0})
    for _ <- 1..14, do: trigger(zone, "OpeningDoors", :on_timer, [:anomalies, 0])
    assert_pressure(zone, player, 340, World.ServerHazardAction.updated())
    await_pack(zone, @water_room, [48_071, 48_118], [])
    trigger(zone, "OpeningDoors", :on_timer, [:anomalies, 0])
    assert_pressure(zone, player, 350, World.ServerHazardAction.updated())
    await_pack(zone, @water_room, [48_071, 48_118], [48_071, 48_071])
    trigger(zone, "OpeningDoors", :on_timer, [:anomalies, 1])
    assert_pressure(zone, player, 10, World.ServerHazardAction.updated())
    move(zone, player, position(@mainframe))
    assert_action(zone, {:cancel_timer, {:holdout, ^player}})
    assert_pressure_removed(zone, player)
    assert creatures_of(zone, 48_852, position(@water_room), 2.0) == []
    trigger(zone, "OpeningDoors", :on_timer, [{:holdout, player}, nil])
    assert script_state(zone, "OpeningDoors")[player].objectives[1749].status == :active
    move(zone, player, position(@water_room))
    assert_pressure(zone, player, 200, World.ServerHazardAction.enable())

    for index <- 0..3 do
      assert_action(zone, {:timer, {:water_light, ^player}, 250, ^index})
    end

    for guid <- await_pack(zone, @water_room, [49_041], List.duplicate(49_041, 4)) do
      light = Instance.get_creature(zone, guid)
      assert light.spawn_def.only_for == player
      assert light.spawn_def.keep_height
    end

    await_pack(zone, @water_room, [48_071, 48_118], [])

    for text <- 444_178..444_180 do
      assert_action(zone, {:timer, {:transfer, ^player}, 38_750, ^text})
      trigger(zone, "OpeningDoors", :on_timer, [{:transfer, player}, text])

      assert_action(zone, {:talking_head, ^player, {:text, ^text, 48_307}})
    end

    for {id, index} <- Enum.with_index([48_071, 48_118, 48_071, 48_071]) do
      for _ <- 1..if(index == 0, do: 15, else: 35) do
        trigger(zone, "OpeningDoors", :on_timer, [:anomalies, index])
      end

      next = rem(index + 1, 4)
      assert_action(zone, {:timer, :anomalies, 1_000, ^next})

      for mob <- await_pack(zone, @water_room, [48_071, 48_118], [id, id]) do
        kill(zone, player, mob)
      end
    end

    trigger(zone, "OpeningDoors", :on_timer, [{:holdout, player}, nil])

    assert_action(
      zone,
      {:talking_head, ^player, [{:text, 444_181, 48_307} | _]}
    )

    release_timers(zone, script_id)
    assert_objective(1750, 1)
    assert_pressure_removed(zone, player)

    activate(zone, player, 48_979, @life, 1751)
    life = boss_on_pad(zone, 48_217, @life_boss)
    move(zone, player, position(@mainframe))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert Instance.get_creature(zone, life).entity.health > 0
    assert [^life] = await_pack(zone, @life_boss, [48_217], [48_217])
    kill(zone, player, life)
    assert_objective(1752, 1)
    activate(zone, player, 48_980, @logic, 1753)
    kill(zone, player, boss_on_pad(zone, 48_136, @logic_boss))
    assert_objective(1754, 1)
    assert_pad_locked(zone, player)
    activate(zone, player, 48_446, @primal_cube, 1755)
    assert_pending(@player, quest)
  end

  defp assert_pressure(zone, player, value, action) do
    assert eventually(
             fn ->
               script_state(zone, "OpeningDoors")[:holdout] == {MapSet.new([player]), value}
             end,
             3_000
           )

    assert_action(
      zone,
      {:packet, ^player,
       %World.ServerHazardList{hazards: [%{hazard_id: 168, type: 3, meter: ^value, max: 350}]}}
    )

    assert_action(
      zone,
      {:packet, ^player, %World.ServerHazardAction{hazard_id: 168, action: ^action}}
    )
  end

  defp assert_pressure_removed(zone, player) do
    assert eventually(fn -> is_nil(script_state(zone, "OpeningDoors")[:holdout]) end, 3_000)
    assert_action(zone, {:cancel_timer, {:water_light, ^player}})
    trigger(zone, "OpeningDoors", :on_timer, [{:water_light, player}, 1])
    assert creatures_of(zone, 49_041, position(@water_room), 35.0) == []
    assert_action(zone, {:packet, ^player, %World.ServerHazardList{hazards: []}})
    remove = World.ServerHazardAction.remove()

    assert_action(
      zone,
      {:packet, ^player, %World.ServerHazardAction{hazard_id: 168, action: ^remove}}
    )
  end

  # A telegraph is private to its participant. Missing client spell data must
  # still let the player finish the episode without an orphaned caster.
  defp assert_hazard(zone, player, stage, kind, at, creature, spell) do
    trigger(zone, "OpeningDoors", :on_timer, [{:lab_hazard, stage, player}, kind])

    if match?({:ok, _}, Store.get_creature_full(creature)) and
         match?({:ok, _}, Store.get(:spells, spell)) do
      other = player_guid(@other_player)
      caster = {:spawned, {:lab_hazard, player}}
      assert_action(zone, {:cast, ^caster, ^spell, ^caster, [spared: [^other]]})
      assert [hazard] = creatures_of(zone, creature, at, 2.0)
      assert CreatureView.shown_to?(hazard, player)
      refute CreatureView.shown_to?(hazard, other)
    else
      assert creatures_of(zone, creature, at, 2.0) == []
    end
  end

  defp boss_on_pad(zone, id, marker) do
    guid = find_actor(zone, id, marker)
    boss = Instance.get_creature(zone, guid)
    assert boss.spawn_def.keep_height
    assert boss.entity.position == position(marker)
    assert_action(zone, {:hold, {:alive, {:spawned, {:attackers, ^marker}}}, 4_000})
    guid
  end

  defp assert_spent_monitor(zone, player, id, marker) do
    panel = Instance.get_creature(zone, find_actor(zone, id, marker))
    monitor = Instance.get_creature(zone, find_actor(zone, 65_355, marker, player))
    refute CreatureView.shown_to?(monitor, player_guid(@other_player))
    assert monitor.entity.position == panel.entity.position
    assert monitor.spawn_def.active_prop_id == panel.spawn_def.active_prop_id
    assert monitor.spawn_def.display_info == 23_102
    assert %{stat_id: 12, value: 4} in monitor.spawn_def.stat_overrides
  end

  defp collect_cores(zone, player, quest) do
    for {before, count} <- [{0, 4}, {4, 7}],
        {id, objective} <- [{48_370, 1748}, {51_159, 1802}] do
      assert [first, second] = creatures_of(zone, id, position(@earth_room), 30.0)
      pod = if before == 0, do: first, else: second
      unit = pod.entity.guid
      refute unit in Instance.hidden_units(zone, player)
      move(zone, player, offset(pod.entity.position, 6.0))
      cast(zone, player, id, unit, objective * 10 + before)

      expected =
        case {id, before} do
          {48_370, 0} -> [48_086, 48_086]
          {48_370, _} -> [48_086, 48_268]
          {51_159, _} -> [48_059, 48_271]
        end

      [a, b] = await_pack(zone, @earth_room, [48_059, 48_086, 48_268, 48_271], expected)

      assert_action(zone, {:stand_state, ^unit, 5})

      for mob <- [a, b] do
        assert Context.distance(
                 Instance.get_creature(zone, mob).spawn_position,
                 pod.entity.position
               ) < 5.0
      end

      kill(zone, player, a)
      assert script_state(zone, "OpeningDoors")[player].objectives[objective].count == before
      kill(zone, player, b)
      assert_action(zone, {:stand_state, ^unit, 4})
      assert script_state(zone, "OpeningDoors")[player].objectives[objective].count == count

      if id == 48_370 and before == 0 do
        # (There and back: two reloads give the player the unit id they had.)
        away = transfer_within(zone, player, connection(), position(@earth_room), 2594, quest)

        assert ^player =
                 transfer_within(zone, away, connection(), position(@earth_room), 2594, quest)

        assert_event_started()
        refute second.entity.guid in Instance.hidden_units(zone, player)
      end

      assert unit in Instance.hidden_units(zone, player)
      refute unit in Instance.hidden_units(zone, player_guid(@other_player))
      Instance.activate_unit(zone, player, unit, :cast, 9002)

      assert_receive {:sent, :server_spell_cast_result, <<9002::little-32, _::binary>>, :ok},
                     @cast_result_timeout

      refute_received {:sent, :server_spell_confirm_cast, <<9002::little-32, _::binary>>, _}
    end
  end

  defp clear_wave(zone, player, ids, count) do
    for enemy <- assert_wave(zone, ids) do
      assert module_count(zone, player) == count - 5
      kill(zone, player, enemy)
    end

    if count < 15, do: assert(assert_objective(1741, 1) == count)
    assert eventually(fn -> module_count(zone, player) == count end, 3_000)
  end

  defp module_count(zone, player),
    do: script_state(zone, "OpeningDoors")[player].objectives[1741].count

  defp kill(zone, player, enemy) do
    assert {:ok, :killed, _} = damage(zone, enemy, player, 10_000_000)
    assert %{ai: %{state: :dead}} = Instance.get_creature(zone, enemy)
  end

  defp assert_wave(zone, ids) do
    guids = await_pack(zone, @arena, @enemies, ids)
    origins = Enum.map(guids, &Instance.get_creature(zone, &1).spawn_position)

    expected =
      case ids do
        [] -> []
        [48_130] -> [@west_pod]
        [48_131, 48_132] -> [@east_pod, @east_pod]
        [48_131, 48_133] -> [@west_pod, @east_pod]
        [48_135] -> [position(@arena)]
      end

    for {origin, marker} <- Enum.zip(Enum.sort(origins), expected) do
      assert Context.distance(origin, marker) < 6.0
    end

    guids
  end

  defp await_pack(zone, location, kinds, ids) do
    wave = fn ->
      enemies =
        for %{entity: %{creature_id: id, guid: guid}} <-
              Instance.creatures_in_range(zone, position(location), 70.0),
            id in kinds,
            do: {id, guid}

      {types, guids} = Enum.unzip(Enum.sort(enemies))
      if types == ids, do: guids
    end

    assert guids = eventually(wave, 3_000), "expected live creatures #{inspect(ids)}"
    guids
  end

  defp assert_pad_locked(zone, player) do
    from = position(@lab_pad)
    assert [%{to_marker: @chamber_pad}] = Teleporters.inside(Teleporters.live(@world), from)
    move(zone, player, offset(from, 12.0))
    move(zone, player, from)
    refute_receive {:teleport_to, %{source: :teleporter}}, Teleporters.carry_delay_ms() + 500
  end

  defp through_pad(zone, guid, conn, direction, target, quest \\ @quest) do
    assert %{position: from, to_marker: ^target, to: %{position: landing, world_zone: subzone}} =
             Teleporters.get("exo-lab-prime-genesis-chamber:#{direction}")

    move(zone, guid, offset(from, 12.0))
    move(zone, guid, from)

    assert_receive {:teleport_to,
                    %{
                      world_id: @world,
                      position: ^landing,
                      world_zone: ^subzone,
                      source: :teleporter
                    }},
                   2_000

    transfer_within(zone, guid, conn, landing, subzone, quest)
  end

  defp transfer_within(zone, guid, conn, landing, subzone, quest \\ @quest) do
    assert {:ok, entity, cooldowns} = Instance.transfer_out(zone, guid, true)

    character = %{
      id: @player,
      name: "Scripted",
      race: 1,
      sex: 0,
      class: 1,
      level: 24,
      faction_id: @factions[quest],
      login: false
    }

    # A reload of the instance is a change of world: the player's unit has its other id, which this answers.
    guid = change_unit_id(@player)
    entity = %{entity | guid: guid, position: landing}
    assert :ok = Instance.enter(zone, entity, character, conn, cooldowns)
    Instance.zone_entered(zone, guid, subzone)
    guid
  end

  defp find_actor(zone, creature_id, location, viewer \\ nil) do
    # The private guide travels between consoles and may still be on her way.
    {radius, timeout} =
      if creature_id == @drusera and not is_nil(viewer), do: {1.0, 12_000}, else: {10.0, 3_000}

    assert [%{entity: %{guid: guid}}] =
             eventually(
               fn ->
                 actors = creatures_of(zone, creature_id, position(location), radius)

                 case Enum.filter(actors, &CreatureView.shown_to?(&1, viewer)) do
                   [] -> false
                   found -> found
                 end
               end,
               timeout
             )

    guid
  end

  defp assert_event_started do
    payload = await_packet(:server_public_event_start)
    assert {:ok, @event, _} = PacketReader.read_bits(PacketReader.new(payload), 14)
  end

  defp assert_objective(id, status, deadline \\ System.monotonic_time(:millisecond) + 5_000) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)
    payload = await_packet(:server_public_event_objective_update, left)

    case decode_objective(payload) do
      {^id, ^status, count} -> count
      _ -> assert_objective(id, status, deadline)
    end
  end

  defp refute_objective(id, status) do
    refute Enum.any?(collect_packets(100), fn
             {:server_public_event_objective_update, data} ->
               match?({^id, ^status, _}, decode_objective(data))

             _other ->
               false
           end)
  end

  defp decode_objective(data) do
    {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, status, r} = PacketReader.read_bits(r, 32)
    {:ok, count, _} = PacketReader.read_bits(r, 32)
    {id, status, count}
  end

  defp assert_pending(id, quest \\ @quest),
    do: assert(%{state: 1, objectives: [1, 1, 0]} = saved(id, quest))

  defp saved(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])

  defp action?(zone, expected),
    do: Enum.any?(actions(zone), fn {_, action} -> action == expected end)

  defp offset({x, y, z}, dx), do: {x + dx, y, z}

  defp position(id) do
    {:ok, %{position0: x, position1: y, position2: z}} = Store.get_world_location(id)
    {x, y, z}
  end

  defp fixtures do
    fixture(:quests, @exile_quest, %{objective0: 15_934, objective01: 15_935, objective02: 15_936})

    fixture(:quest_objectives, 15_934, %{type: 22, data: 6063, count: 1})
    fixture(:quest_objectives, 15_935, %{type: 17, data: 2593, count: 1, flags: 3})

    fixture(:quest_objectives, 15_936, %{
      type: 5,
      count: 1,
      flags: 3,
      questDirectionId: 2099
    })

    fixture(:quests, @quest, %{objective0: 15_937, objective01: 15_938, objective02: 15_939})
    fixture(:quest_objectives, 15_937, %{type: 22, count: 1})
    fixture(:quest_objectives, 15_938, %{type: 17, data: 2593, count: 1, flags: 2})

    fixture(:quest_objectives, 15_939, %{
      type: 5,
      count: 1,
      flags: 2,
      worldLocationsIdIndicator00: @direction_marker
    })

    for {id, {x, y, z}, subzone, radius} <- [
          {@arrival, {0.0, -148.0, -304.0}, 2598, 3.0},
          {@meeting, {3.09, -150.47, -229.47}, 2597, 3.0},
          {@core, {-0.63, -151.64, -165.55}, 2597, 3.0},
          {@arena, {0.61, -152.12, -192.73}, 2597, 70.0},
          {@avatar_place, {10.48, -151.64, -166.12}, 2597, 1.0},
          {@security, {-29.66, -151.87, -187.13}, 2597, 3.0},
          {@security_guide, {-29.3, -152.1, -192.3}, 2597, 3.0},
          {@personnel, {29.0, -152.13, -187.17}, 2597, 3.0},
          {@personnel_guide, {28.2, -152.1, -191.6}, 2597, 3.0},
          {@lab_cube, {-0.25, -146.84, -149.99}, 2597, 5.0},
          {@briefing, {-9.44, -151.64, -166.88}, 2597, 3.0},
          {@mainframe, {-0.11, -147.41, -95.64}, 2596, 3.0},
          {@earth_fire, {-114.65, -144.74, -57.12}, 2594, 3.0},
          {@earth_room, {-104.72, -145.01, -56.87}, 2594, 1295.5},
          {@water_air, {115.16, -144.88, -57.38}, 2595, 3.0},
          {@water_room, {107.14, -144.9, -57.38}, 2595, 216_483.08},
          {@life, {34.43, -147.63, -74.89}, 2596, 5.0},
          {@life_boss, {46.01, -146.16, -91.12}, 2596, 1.0},
          {@logic, {-31.95, -147.49, -75.13}, 2596, 5.0},
          {@logic_boss, {-44.97, -146.19, -91.85}, 2596, 1.0},
          {@primal_cube, {-0.05, -144.53, -110.85}, 2596, 3.0},
          {@lab_pad, {0.0, -144.0, 0.0}, 2596, 1.0},
          {@chamber_pad, {0.0, -750.0, -4.0}, 2633, 13.0},
          {@drusera_place, {0.0, -767.0, 244.0}, 2633, 3.0},
          {@datacube_place, {0.0, -768.0, 270.0}, 2633, 3.0},
          {@direction_marker, {0.0, -142.0, -114.0}, 2596, 300.0}
        ] do
      fixture(:world_locations, id, %{
        worldId: @world,
        worldZoneId: subzone,
        position0: x,
        position1: y,
        position2: z,
        radius: radius
      })
    end

    actors = [@drusera, @avatar, 48_370, 51_159, 48_973, 48_974, 48_979, 48_980, 48_983]
    screens = [56_436, 56_440, 56_444, 56_445]

    groups = [
      actors,
      screens,
      [65_355, 49_041, 49_105, 49_106, 56_291, 56_292, 56_294, 56_295, 56_296, 56_297],
      48_302..48_307,
      48_204..48_212,
      48_311..48_313,
      48_323..48_326,
      48_443..48_448
    ]

    for group <- groups, id <- group do
      fixture(:creatures, id, %{})
      fixture(:creatures_full, id, %{factionId: 219, minLevel: 1, maxLevel: 1})
    end

    for id <- @enemies ++ [48_217, 48_136, 48_059, 48_071, 48_086, 48_118, 48_268, 48_271] do
      fixture(:creatures, id, %{})
      fixture(:creatures_full, id, %{factionId: 233, minLevel: 22, maxLevel: 22})
    end

    event_fixture()
  end

  defp event_fixture do
    if fixture(:public_events, @event, %{
         worldId: @world,
         worldZoneId: 2593,
         publicEventTypeEnum: 0,
         localizedTextIdName: 0,
         failureTimeMs: 0,
         worldLocation2Id: 0,
         publicEventIdParent: 0,
         minPlayerLevel: 0,
         publicEventFlags: 0
       }) do
      objectives = [
        {1740, 5, 0},
        {1741, 22, 844},
        {1742, 5, 0},
        {1743, 5, 0},
        {1744, 8, 0},
        {1745, 3, 6789},
        {1747, 3, 6788},
        {1748, 22, 846},
        {1749, 5, 849},
        {1750, 5, 6892},
        {1751, 8, 0},
        {1752, 5, 6894},
        {1753, 1, 0},
        {1754, 3, 6790},
        {1755, 6, 0},
        {1756, 17, 6787},
        {1757, 3, 6791},
        {1759, 6, 0},
        {1768, 17, 6787},
        {1769, 6, 5720},
        {1770, 6, 0},
        {1777, 5, 0},
        {1778, 5, 0},
        {1802, 22, 847},
        {2471, 17, 6787}
      ]

      for {id, type, target} <- objectives do
        fixture(:public_event_objectives, id, %{
          publicEventId: @event,
          publicEventObjectiveTypeEnum: type,
          objectId: target,
          count: Map.get(%{1741 => 15, 1748 => 7, 1802 => 7}, id, 1)
        })
      end

      index = :bezgelor_index_public_event_objectives_by_event
      assert :ets.insert_new(index, {@event, Enum.map(objectives, &elem(&1, 0))})

      on_exit(fn ->
        :ets.delete(index, @event)
        :persistent_term.erase({PublicEvents, :template, @event})
      end)
    end
  end

  defp fixture(table, id, record) do
    name = String.to_existing_atom("bezgelor_data_#{table}")

    if :ets.insert_new(name, {id, Map.put(record, :id, id)}) do
      on_exit(fn -> :ets.delete(name, id) end)
      true
    else
      false
    end
  end
end
