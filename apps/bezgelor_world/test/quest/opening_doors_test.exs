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
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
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
  @apparition 50_421
  # The tracker names these steps some time after the console that leads to them.
  @named_later [1741, 1742, 1744, 1748, 1749, 1751, 1753]
  @avatar 48_320
  @avatar_back 39_041
  @drusera_back 39_042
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

  test "a new run credits a previously collected cube in its room, at its active step", %{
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

        {x, y, z} = position(marker)
        assert check.({x + 130.0, y, z})[objective].status == :active
        assert check.({x, y - 40.0, z})[objective].status == :active
        assert check.(position(marker))[next].status == :active
        # Running past on the floor beside the walkway, and where the last fight before it ends.
        assert check.({x + 8.0, y - 3.0, z})[next].status == :active
        assert check.({x + 45.0, y - 1.7, z + 19.0})[next].status == :active
        # As far as the pad that the second cube lights is from it.
        assert check.({x + 111.0, y - 3.0, z})[next].status == :active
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
    hold_timers(zone, script(zone, "OpeningDoors").id)
    move(zone, player, offset(position(@meeting), 12.0))
    apparition = find_actor(zone, @apparition, @meeting, player)
    assert Instance.get_creature(zone, apparition).spawn_def.birth
    unnamed = {:spawned, {:apparition, player}}
    assert_action(zone, {:cast, ^unnamed, 48_593, ^unnamed})
    assert script_state(zone, "OpeningDoors")[player].objectives[1769].status == :active
    move(zone, other, position(@meeting))
    move(zone, player, position(@meeting))
    assert_objective(1768, 1)
    assert ^apparition = find_actor(zone, @apparition, @meeting, player)

    # She says her name as the Mysterious Apparition, and is Drusera, on the same spot, 5.5 s later. Nobody can talk to
    # her before that.
    assert private(zone, @drusera, position(@meeting), 1.0, player) == []
    Instance.entity_interact(zone, player, apparition)
    assert [{300, _}, {2_500, {:say, _, 441_243}}, {8_000, _}] = scene_steps(player, :intro)
    introduce(zone, player)

    # The client would offer the talk with her: the step's target group has both.
    assert_action(
      zone,
      {:packet, ^player, %World.ServerUnitInUse{unit_id: ^apparition, in_use: true}}
    )

    assert says?(zone, player, 441_243)
    assert Instance.get_creature(zone, apparition) == nil
    introduce(zone, other)
    drusera = find_actor(zone, @drusera, @meeting, player)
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

  test "one Drusera stands at the entrance after a reload or a relog in her first scene",
       %{zone: zone} do
    seed(@player)

    for placed? <- [false, true], way <- [:reload, :relog] do
      conn = connection()
      player = enter_lab(zone, @player, conn)
      assert_event_started()
      hold_timers(zone, script(zone, "OpeningDoors").id)
      move(zone, player, position(@meeting))
      assert_objective(1768, 1)
      find_actor(zone, @apparition, @meeting, player)

      # Drusera waits below the floor already, where nobody can talk to her.
      if placed? do
        # (the scene's first step is too soon to be held: by hand as well, she would be there twice)
        assert eventually(
                 fn -> private(zone, @drusera, position(@meeting), 30.0, player) != [] end,
                 3_000
               )

        assert [below] = private(zone, @drusera, position(@meeting), 30.0, player)
        assert elem(below.entity.position, 1) < elem(position(@meeting), 1) - 15
        Instance.entity_interact(zone, player, below.entity.guid)
        refute_objective(1740, 1)
      end

      player =
        case way do
          :reload ->
            transfer_within(zone, player, conn, position(@meeting), 2597)

          :relog ->
            assert {:ok, saved, _} = Instance.leave_status(zone, player)
            reconnect(zone, saved, connection(), @quest)
        end

      assert private(zone, @apparition, position(@meeting), 3.0, player) == []
      assert [drusera] = private(zone, @drusera, position(@meeting), 3.0, player)

      Instance.entity_interact(zone, player, drusera.entity.guid)
      assert eventually(fn -> status(zone, player, 1740) == :active end, 3_000)

      assert {:ok, _, _} = Instance.transfer_out(zone, player)
      assert creatures_of(zone, @drusera, position(@meeting), 3.0) == []
      collect_packets(50)
    end

    assert script_errors(zone) == []
  end

  test "the escape leaves the tracker at the blast, and comes back when the rescue fails", %{
    zone: zone
  } do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    hold_timers(zone, script(zone, "OpeningDoors").id, 0)
    to_step(zone, player, 1770)

    # Dead as the scene should begin, then dead while it plays.
    for {phase, n} <- [{:rescue_scene, 1}, {:evacuate, 2}] do
      move(zone, player, @report_position)
      move(zone, player, {0.0, -148.21, -250.5})
      trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
      assert match?({:blasting, _}, script_state(zone, "OpeningDoors")[player])
      assert escape_updates(zone, player, :succeeded) == n

      if phase == :evacuate,
        do: trigger(zone, "OpeningDoors", :on_timer, [{:rescue_scene, player}, nil])

      assert escape_updates(zone, player, :active) == n - 1
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      trigger(zone, "OpeningDoors", :on_timer, [{phase, player}, nil])
      assert escape_updates(zone, player, :active) == n
      assert status(zone, player, 1770) == :active
      assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    end

    assert_pending(@player)
    assert script_errors(zone) == []
  end

  defp escape_updates(zone, player, status) do
    Enum.count(actions(zone), fn {_, action} ->
      match?(
        {:packet, ^player,
         %World.ServerPublicEventObjectiveStatusUpdate{
           objective_id: 1770,
           status: %{status: ^status}
         }},
        action
      )
    end)
  end

  # The tracker names the step after a console later than the step counts.
  test "what the tracker waits for is sent once, in order, and not after a reload", %{zone: zone} do
    seed(@player)
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    hold_timers(zone, script(zone, "OpeningDoors").id, 0)

    # A reload in the wait: the event as it stands, and nothing after it.
    to_step(zone, player, 1740)
    use_console(zone, player, 48_304, @core, 1741)
    refute_objective(1741, 1)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert [_ | _] = held(zone, player)
    player = transfer_within(zone, player, conn, position(@arena), 2597)
    assert_event_started()
    assert held(zone, player) == nil
    refute {:tracker, player} in timers(zone)
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
    refute_objective(1741, 1)

    # The next console within the wait of the one before.
    to_step(zone, player, 1743)
    use_console(zone, player, 48_303, @security, 1742)
    use_console(zone, player, 48_302, @personnel, 1744)
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
    assert [{1742, 1, 0}, {1744, 1, 0}] = updates([1742, 1744])
    assert held(zone, player) == nil
    assert script_errors(zone) == []
  end

  test "another member's kill first names the step it counts for", %{zone: zone} do
    seed(@player)
    seed(@other_player)
    fighter = enter_lab(zone, @other_player, connection(other_player_relay()))
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    hold_timers(zone, script(zone, "OpeningDoors").id, 0)
    to_step(zone, fighter, 1741)
    move(zone, fighter, position(@arena))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    [construct] = assert_wave(zone, [48_130])
    to_step(zone, player, 1740)
    use_console(zone, player, 48_304, @core, 1741)
    move(zone, player, position(@arena))
    kill(zone, fighter, construct)
    assert eventually(fn -> module_count(zone, player) == 5 end, 3_000)
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
    assert [{1741, 1, 0}, {1741, 1, 5}] = updates([1741])
    assert script_errors(zone) == []
  end

  defp use_console(zone, player, id, marker, next) do
    unit = find_actor(zone, id, marker)
    move(zone, player, Instance.get_creature(zone, unit).entity.position)
    cast(zone, player, id, unit, next)
    assert eventually(fn -> status(zone, player, next) == :active end, 6_000)
  end

  defp held(zone, player), do: (script_state(zone, "OpeningDoors")[:held] || %{})[player]

  # What the client has been told of these steps since the last look, in order.
  defp updates(ids) do
    for {:server_public_event_objective_update, data} <- collect_packets(300),
        {id, _, _} = update <- [decode_objective(data)],
        id in ids,
        do: update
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

  # The one place where a wait nobody ends would stop the quest.
  test "a reload while the first construct or the Command Construct waits brings it at once", %{
    zone: zone
  } do
    seed(@player)
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()

    {_, player} =
      for {before, terminal, waiting, construct} <- [
            {1740, {48_304, @core, 1741}, [:contest, :constructs], 48_130},
            {1742, {48_302, @personnel, 1744}, [:command], 48_135}
          ],
          way <- [:transfer, :relog],
          reduce: {conn, player} do
        {conn, player} ->
          to_step(zone, player, before)
          {id, marker, next} = terminal
          activate(zone, player, id, marker, next)
          assert script_state(zone, "OpeningDoors")[:hush][player] == waiting

          {conn, player} =
            if way == :transfer do
              {conn, transfer_within(zone, player, conn, position(@arena), 2597)}
            else
              move(zone, player, position(@arena))
              assert {:ok, saved, _} = Instance.leave_status(zone, player)
              conn = connection()
              {conn, reconnect(zone, saved, conn, @quest)}
            end

          assert_event_started()
          refute Enum.any?(timers(zone), &match?({:hush, _, _}, &1))
          assert_wave(zone, [construct])
          assert {:ok, _, _} = Instance.transfer_out(zone, player)
          player = enter_lab(zone, @player, conn)
          assert_event_started()
          {conn, player}
      end

    assert script_state(zone, "OpeningDoors")[player].objectives[1769].status == :active
    assert script_errors(zone) == []
  end

  # {console, its marker, its steps, the first of them, the step off the tracker meanwhile}
  @transfers [
    {48_306, @earth_fire, [1748, 1802], 1748, 1778},
    {48_307, @water_air, [1749], 1749, 1777}
  ]

  @tag timeout: 180_000
  test "the transfer that waits comes back after a reload, a death or a relog during the other one",
       %{zone: zone} do
    seed(@player)

    for {console, marker, steps, next, waiting} <- @transfers, way <- [:reload, :death, :relog] do
      conn = connection()
      player = enter_lab(zone, @player, conn)
      assert_event_started()
      to_step(zone, player, 1747)
      activate(zone, player, 48_305, @mainframe, 1777)
      assert status(zone, player, 1778) == :active

      terminal = find_actor(zone, console, marker)
      assert eventually(fn -> Instance.get_creature(zone, terminal)[:busy] != true end, 6_000)

      activate(zone, player, console, marker, next)
      pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))

      player =
        case way do
          :reload ->
            transfer_within(zone, player, conn, position(marker), 2597)

          :death ->
            assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
            trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
            assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
            player

          :relog ->
            assert {:ok, saved, _} = Instance.leave_status(zone, player)
            reconnect(zone, saved, connection(), @quest)
        end

      if way != :death, do: assert_event_started()
      assert GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) == pid
      for id <- steps, do: assert(status(zone, player, id) == :active)
      assert status(zone, player, waiting) == :inactive
      move(zone, player, position(marker))
      trigger(zone, "OpeningDoors", :on_timer, [:check, nil])

      if waiting == 1777 do
        trigger(zone, "OpeningDoors", :on_timer, [{:holdout, player}, nil])
      else
        # (the last cores fall: `clear_lab` plays the fights)
        finish_cores(zone, player)
      end

      assert eventually(fn -> status(zone, player, waiting) == :active end, 3_000)
      assert {:ok, _, _} = Instance.transfer_out(zone, player)
    end

    assert script_errors(zone) == []
  end

  # Both pairs of each core, from the decanters.
  defp finish_cores(zone, player) do
    for {id, objective} <- [{48_370, 1748}, {51_159, 1802}], index <- [0, 1] do
      pod = Enum.at(creatures_of(zone, id, position(@earth_room), 30.0), index)
      move(zone, player, offset(pod.entity.position, 6.0))
      cast(zone, player, id, pod.entity.guid, objective * 10 + index)

      pack = fn ->
        found =
          for kind <- [48_086, 48_059, 48_268, 48_271],
              c <- creatures_of(zone, kind, position(@earth_room), 70.0),
              c.entity.health > 0,
              do: c.entity.guid

        if length(found) == 2, do: found
      end

      for mob <- eventually(pack, 4_000), do: kill(zone, player, mob)
    end
  end

  @tag timeout: 120_000
  test "two players take the transfers at the same time, each their own", %{zone: zone} do
    seed(@player)
    seed(@other_player)
    earth = enter_lab(zone, @player, connection())
    water = enter_lab(zone, @other_player, connection(other_player_relay()))
    assert_event_started()

    for player <- [earth, water] do
      to_step(zone, player, 1747)
      to_step(zone, player, 1777)
    end

    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    activate(zone, earth, 48_306, @earth_fire, 1748)
    terminal = find_actor(zone, 48_307, @water_air)
    move(zone, water, offset(Instance.get_creature(zone, terminal).entity.position, -6.0))
    Instance.activate_unit(zone, water, terminal, :cast, 1749)
    name_step(zone, water, 1749)

    assert status(zone, earth, 1778) == :inactive
    assert status(zone, earth, 1749) == :inactive
    assert status(zone, water, 1777) == :inactive
    assert status(zone, water, 1748) == :inactive

    for {player, id} <- [{earth, 48_306}, {water, 48_307}] do
      marker = if id == 48_306, do: @earth_fire, else: @water_air
      assert [_] = private(zone, 65_355, position(marker), 10.0, player)
      other = if player == earth, do: water, else: earth
      assert private(zone, 65_355, position(marker), 10.0, other) == []
    end

    # The pressure and its hazard are the water player's, the decanters' pack the earth player's.
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert {holders, _} = script_state(zone, "OpeningDoors")[:holdout]
    assert MapSet.to_list(holders) == [water]
    refute action?(zone, {:timer, {:holdout, earth}, 155_000})
    finish_cores(zone, earth)
    assert eventually(fn -> status(zone, earth, 1778) == :active end, 3_000)
    assert status(zone, water, 1749) == :active
    assert status(zone, water, 1777) == :inactive
    trigger(zone, "OpeningDoors", :on_timer, [{:holdout, water}, nil])
    assert eventually(fn -> status(zone, water, 1777) == :active end, 3_000)
    assert status(zone, earth, 1778) == :active
    assert status(zone, earth, 1749) == :inactive
    assert script_errors(zone) == []
  end

  test "a run from before the free order goes on", %{zone: zone} do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    assert_event_started()
    # The first check sets up the fights; nobody is at a decanter before it.
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    to_step(zone, player, 1777)
    {world, instance} = zone

    # Earth and Fire alone was open, then its cores, then Water and Air; a cue was one stage.
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.scripts.instances[{:map, OpeningDoors, nil}], fn script ->
        run = script.state[player]
        water = %{run.objectives[1778] | status: :inactive}

        definition = %{
          Map.delete(run.definition, :script_activates)
          | sequence:
              Enum.flat_map(run.definition.sequence, fn
                [1777, 1778] -> [[1777], [1748, 1802], [1778], [1749]]
                [1748, 1802, 1749] -> []
                step -> [step]
              end)
        }

        old = %{run | definition: definition, objectives: Map.put(run.objectives, 1778, water)}
        %{script | state: Map.merge(script.state, %{player => old, cues: %{player => 1777}})}
      end)
    end)

    activate(zone, player, 48_306, @earth_fire, 1748)
    assert status(zone, player, 1778) == :inactive
    finish_cores(zone, player)
    assert eventually(fn -> status(zone, player, 1778) == :active end, 3_000)
    assert status(zone, player, 1749) == :inactive
    activate(zone, player, 48_307, @water_air, 1749)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    trigger(zone, "OpeningDoors", :on_timer, [{:holdout, player}, nil])
    assert eventually(fn -> status(zone, player, 1750) == :active end, 3_000)
    assert script_errors(zone) == []
  end

  test "the chamber's datacube waits for the line that offers it, for its owner too, but not after a reload",
       %{zone: zone} do
    seed(@player)
    on_exit(fn -> PlayerCache.delete(@player) end)
    conn = connection()

    # An owner passes the step by standing at the cube, once it is offered.
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    PlayerCache.put_datacubes(@player, %{{:datacube, 575} => 1})
    player = in_talk(zone, player, conn)
    move(zone, player, position(@datacube_place))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert script_state(zone, "OpeningDoors")[player].objectives[1757].status == :active
    drusera = find_actor(zone, @drusera, @drusera_place)
    epilogue(zone, player, {:reveal, 442_873}, {drusera, 442_873})
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert script_state(zone, "OpeningDoors")[player].objectives[1759].status == :active
    assert {:ok, _, _} = Instance.transfer_out(zone, player)

    # Somebody new who reloads before the line finds it there.
    PlayerCache.put_datacubes(@player, %{})
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    player = in_talk(zone, player, conn)
    cube = find_actor(zone, @undiscovered_cube, @datacube_place)
    assert cube in Instance.hidden_units(zone, player)
    player = transfer_within(zone, player, conn, position(@drusera_place), 2633)
    assert_event_started()
    refute cube in Instance.hidden_units(zone, player)
    move(zone, player, position(@datacube_place))
    cast(zone, player, @undiscovered_cube, cube, 1757)
    assert_objective(1759, 1)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "a whole visit with all three datacubes known: none stops a line, and no step stays held",
       %{
         zone: zone
       } do
    seed(@player)
    on_exit(fn -> PlayerCache.delete(@player) end)
    PlayerCache.put_datacubes(@player, Map.new(573..575, &{{:datacube, &1}, 1}))
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    start_combat(zone, player)

    # Core Control: his cube counts as the Command Construct falls, from the middle of the room, while Drusera is
    # still on her way back to the console, or as she is there already.
    to_step(zone, player, 1744)
    move(zone, player, position(@arena))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    [construct] = assert_wave(zone, [48_135])
    kill(zone, player, construct)
    assert eventually(fn -> status(zone, player, 2471) == :active end, 3_000)
    for id <- [441_259, 441_267, 532_278], do: assert_later(zone, player, id)

    assert eventually(
             fn -> creatures_of(zone, @avatar, position(@avatar_place), 40.0) == [] end,
             9_000
           )

    talk(zone, player, @briefing)
    assert eventually(fn -> status(zone, player, 1747) == :active end, 3_000)

    # The lab: with the last boss, and the pad is lit where the player stands.
    to_step(zone, player, 1753)
    move(zone, player, position(@mainframe))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    kill(zone, player, boss_on_pad(zone, 48_136, @logic_boss))
    assert eventually(fn -> status(zone, player, 1755) == :active end, 3_000)
    assert_action(zone, {:talking_head, ^player, [{:text, 442_833, _}, {:text, 442_834, _}]})

    # The chamber: only with the line that offers it, wherever the player stands by then.
    player = through_pad(zone, player, conn, "in", @chamber_pad)
    assert_event_started()
    assert eventually(fn -> status(zone, player, 1756) == :active end, 3_000)
    trigger(zone, "OpeningDoors", :on_timer, [{:chamber_guide, player}, nil])
    hold_timers(zone, script(zone, "OpeningDoors").id)
    move(zone, player, position(@drusera_place))
    drusera = find_actor(zone, @drusera, @drusera_place)
    Instance.entity_interact(zone, player, drusera)
    assert eventually(fn -> status(zone, player, 1757) == :active end, 3_000)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert status(zone, player, 1757) == :active
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
    epilogue(zone, player, {:reveal, 442_873}, {drusera, 442_873})
    assert_says(zone, player, 442_873)
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert status(zone, player, 1759) == :active
    epilogue(zone, player, :farewell, drusera)
    assert_says(zone, player, 442_874)
    assert held(zone, player) == nil
    assert script_errors(zone) == []
  end

  # Said within the scene's own time.
  defp assert_later(zone, player, id),
    do: assert(eventually(fn -> says?(zone, player, id) end, 14_000), "#{id} is not said")

  # In the chamber by its pad, and Drusera has been talked to.
  defp in_talk(zone, player, conn) do
    to_step(zone, player, 1755)
    player = through_pad(zone, player, conn, "in", @chamber_pad)
    assert_event_started()
    assert_objective(1756, 1)
    trigger(zone, "OpeningDoors", :on_timer, [{:chamber_guide, player}, nil])
    move(zone, player, position(@drusera_place))
    Instance.entity_interact(zone, player, find_actor(zone, @drusera, @drusera_place))
    name_step(zone, player, 1757)
    assert_objective(1757, 1)
    player
  end

  test "who leaves for good during the escape takes the Avatar and Drusera along, and who wakes finds both",
       %{zone: zone} do
    seed(@player)
    conn = connection()
    player = enter_lab(zone, @player, conn)
    assert_event_started()
    to_step(zone, player, 1759)
    move(zone, player, position(@lab_pad))
    assert_objective(1770, 1)
    assert [_] = private(zone, @avatar, position(@avatar_back), 2.0, player)
    assert private(zone, @drusera, position(@drusera_back), 2.0, player) == []

    # A wake before Drusera has come: both stand there, once, and the lines cut off stay unsaid.
    player = transfer_within(zone, player, conn, position(@lab_pad), 2596)
    assert [_] = private(zone, @avatar, position(@avatar_back), 2.0, player)
    assert [_] = private(zone, @drusera, position(@drusera_back), 2.0, player)
    refute Enum.any?(timers(zone), &match?({:epilogue, _, _}, &1))

    assert {:ok, _, _} = Instance.transfer_out(zone, player)
    assert creatures_of(zone, @avatar, position(@avatar_back), 2.0) == []
    assert creatures_of(zone, @drusera, position(@drusera_back), 2.0) == []
    assert script_errors(zone) == []
  end

  # The names of the script's running timers.
  defp timers(zone) do
    %{id: id} = script(zone, "OpeningDoors")
    {world, instance} = zone
    scripts = :sys.get_state(Instance.via_tuple(world, instance)).scripts

    [found] =
      for {key, s} <- scripts.instances, inspect(key) =~ "OpeningDoors" or s[:id] == id, do: s

    Map.keys(found.timers)
  end

  # The run at `objective`, the steps before it done.
  defp to_step(zone, player, objective) do
    {world, instance} = zone
    now = System.monotonic_time(:millisecond)

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      key = {:map, OpeningDoors, nil}
      script = state.scripts.instances[key]
      event = done_until(script.state[player], player, objective, now)

      put_in(state.scripts.instances[key], %{script | state: Map.put(script.state, player, event)})
    end)
  end

  defp done_until(event, player, objective, now) do
    active = for {id, %{status: :active} = o} <- event.objectives, do: {id, o}

    cond do
      event.objectives[objective].status == :active ->
        event

      # (the script opens the two transfers, the sequence does not)
      active == [] ->
        [1777, 1778]
        |> Enum.reduce(event, &(&2 |> PublicEvent.activate(&1, now) |> elem(0)))
        |> done_until(player, objective, now)

      true ->
        active
        |> Enum.reduce(event, fn {id, o}, event ->
          event |> PublicEvent.advance(id, PublicEvent.required(o), now, player) |> elem(0)
        end)
        |> PublicEvent.tick(now)
        |> elem(0)
        |> done_until(player, objective, now)
    end
  end

  test "an expired reconnect window discards the guide and event", %{zone: zone} do
    seed(@player)
    player = enter_lab(zone, @player, connection())
    move(zone, player, position(@meeting))
    guide = find_actor(zone, @apparition, @meeting, player)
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

      assert eventually(
               fn ->
                 script_state(zone, "OpeningDoors")[other].objectives[1741].status == :active
               end,
               6_000
             )

      trigger(zone, "OpeningDoors", :on_timer, [{:hush, :constructs, other}, nil])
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

    # She is not in the picture: the client is sent her as the scene ends, or as it is skipped (#2706).
    assert_receive {:sent, :server_cinematic_complete, _, :ok}, 3_000
    duration = OpeningDoorsGenesis.duration_ms()

    assert [:notify, :notify] ==
             Enum.flat_map(collect_packets(0), fn
               {:server_entity_create, <<^drusera::little-32, _::binary>>} -> [:drusera]
               {:server_cinematic_notify, <<_::32, ^duration::little-32, _::binary>>} -> [:notify]
               _ -> []
             end)

    assert drusera in Instance.hidden_units(zone, player)
    shown_after = duration - 3_000
    assert_action(zone, {:timer, {:chamber_guide, ^player}, ^shown_after})

    # The Dominion player skips it, the Exile's client never reports an end.
    if quest == @quest,
      do: Instance.cinematic_state(zone, player, 3),
      else: trigger(zone, "OpeningDoors", :on_timer, [{:chamber_guide, player}, nil])

    assert eventually(fn -> drusera not in Instance.hidden_units(zone, player) end, 2_000)
    # (sent now, and not again below)
    collect_packets(300)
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

    # The talk leaves the tracker at once, the datacube is named with the line that offers it.
    assert_action(zone, {:timer, {:tracker, ^player}, 12_000})
    refute_objective(1757, 1)
    name_step(zone, player, 1757)
    assert_objective(1757, 1)
    assert_voice(zone, player, drusera, 505_692)
    # Her three lines are her own words, not the Datachron's.
    assert_action(zone, {:timer, {:epilogue, {:reveal, 442_871}, ^player}, 1, _})
    epilogue(zone, player, {:reveal, 442_871}, {drusera, 442_871})
    assert_says(zone, player, 442_871)
    refute says?(zone, other, 442_871)
    assert_action(zone, {:timer, {:epilogue, {:reveal, 442_872}, ^player}, 6_000, _})
    assert_action(zone, {:timer, {:epilogue, {:reveal, 442_873}, ^player}, 12_200, _})
    assert_pending(@player, quest)
    refute action?(zone, {:leave_instance, player})

    # The datacube comes with the third line, which offers it.
    undiscovered = find_actor(zone, @undiscovered_cube, @datacube_place)
    assert undiscovered in Instance.hidden_units(zone, player)
    move(zone, player, position(@datacube_place))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert script_state(zone, "OpeningDoors")[player].objectives[1757].status == :active
    epilogue(zone, player, {:reveal, 442_873}, {drusera, 442_873})
    assert_says(zone, player, 442_873)
    refute undiscovered in Instance.hidden_units(zone, player)
    cast(zone, player, @undiscovered_cube, undiscovered, 1757)
    assert_objective(1759, 1)
    assert_pending(@player, quest)

    # What she had left to say of the reveal is dropped; she says the way back, dissolves, and waits at the pad.
    epilogue(zone, player, {:reveal, 442_872}, {drusera, 442_872})
    refute says?(zone, player, 442_872)
    assert_action(zone, {:timer, {:epilogue, :farewell, ^player}, 3_000, ^drusera})
    epilogue(zone, player, :farewell, drusera)
    assert_says(zone, player, 442_874)
    refute says?(zone, other, 442_874)
    epilogue(zone, player, :dissolve, drusera)
    assert drusera in Instance.hidden_units(zone, player)
    refute drusera in Instance.hidden_units(zone, other)
    epilogue(zone, player, :waits, nil)
    assert [_] = private(zone, @drusera, position(@chamber_pad), 6.0, player)

    # Logging back in at the chamber cube must not send the tracker to Core Control.
    assert {:ok, saved, _} = Instance.leave_status(zone, player)
    conn = connection()
    assert ^player = reconnect(zone, saved, conn, quest)
    assert_event_started()
    assert script_state(zone, "OpeningDoors")[player].objectives[1759].status == :active
    assert drusera in Instance.hidden_units(zone, player)
    assert [_] = private(zone, @drusera, position(@chamber_pad), 6.0, player)
    refute Enum.any?(timers(zone), &match?({:epilogue, _, _}, &1))

    # Simply returning to the lab is not the escape and awards nothing.
    player = through_pad(zone, player, conn, "out", @lab_pad, quest)

    # (first of all: 250 ms later the lanes are laid out, and the zone keeps its last 100 actions only)
    assert_action(zone, {:apply_aura, ^player, 72_924})
    assert_event_started()
    assert_objective(1770, 1)
    assert_lab_scene(zone, player, other)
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
      near_camera = MapSet.new([{-7.0, -222.0}, {7.0, -222.0}, {12.0, -192.73}])
      assert MapSet.subset?(near_camera, before_shot)
      assert fires.() == MapSet.difference(before_shot, near_camera)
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
    assert creatures_of(zone, @avatar, position(@avatar_back), 2.0) == []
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

  # The Avatar at the pad's foot at once, Drusera 6.5 s later, five lines in 15 s; for this player alone.
  defp assert_lab_scene(zone, player, other) do
    assert private(zone, @drusera, position(@chamber_pad), 6.0, player) == []
    assert [avatar] = private(zone, @avatar, position(@avatar_back), 2.0, player)
    refute CreatureView.shown_to?(avatar, other)
    places = {position(@drusera_back), position(@lab_pad)}

    # (the escape's fires and storms start in the same check and push the timers out of the action log)
    assert {:epilogue, :drusera, player} in timers(zone)
    epilogue(zone, player, :drusera, places)
    assert [_] = private(zone, @drusera, position(@drusera_back), 2.0, player)

    for {who, text} <- [
          avatar: 443_047,
          avatar: 443_049,
          drusera: 443_055,
          drusera: 443_056,
          avatar: 443_057
        ] do
      # (the first is said at once)
      assert text == 443_047 or {:epilogue, {:lab, text}, player} in timers(zone)
      epilogue(zone, player, {:lab, text}, {who, text})
      assert_says(zone, player, text)

      [unit] =
        if who == :avatar,
          do: private(zone, @avatar, position(@avatar_back), 2.0, player),
          else: private(zone, @drusera, position(@drusera_back), 2.0, player)

      {speaker, [said | _]} = {unit.entity.guid, said(text)}
      assert_action(zone, {:packet, ^player, %ServerChat{text: ^said, unit_id: ^speaker}})
    end
  end

  defp epilogue(zone, player, key, data),
    do: trigger(zone, "OpeningDoors", :on_timer, [{:epilogue, key, player}, data])

  defp private(zone, id, at, radius, player) do
    _ = Instance.info(zone)

    for unit <- creatures_of(zone, id, at, radius),
        CreatureView.shown_to?(unit, player),
        not CreatureView.shown_to?(unit, 1),
        do: unit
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
    guid =
      enter(zone, conn,
        id: id,
        position: position(@arrival),
        character: %{faction_id: @factions[quest], level: 24}
      )

    sturdy(zone, guid)
  end

  # The zone gives a player who enters the health of the class and level. Next to a construct that can last less than a
  # slow run takes, and the wave leaves with its last fighter.
  defp sturdy(zone, guid) do
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
    guid
  end

  defp other_player_relay do
    # Keep the other player's packets out of the first player's assertions.
    spawn_link(fn -> drain() end)
  end

  defp reconnect(zone, saved, conn, quest) do
    guid =
      enter(zone, conn,
        id: @player,
        position: saved.position,
        character: %{faction_id: @factions[quest], level: 24}
      )

    sturdy(zone, guid)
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
    if marker == @meeting, do: introduce(zone, player)
    Instance.entity_interact(zone, player, find_actor(zone, @drusera, marker, player))
  end

  defp activate(zone, player, id, marker, next) do
    unit = find_actor(zone, id, marker)
    move(zone, player, Instance.get_creature(zone, unit).entity.position)
    cast(zone, player, id, unit, next)
    if next in @named_later, do: name_step(zone, player, next)
    assert_objective(next, 1)
  end

  # The scene of the first meeting, at once.
  defp introduce(zone, player) do
    if private(zone, @drusera, position(@meeting), 1.0, player) == [] do
      find_actor(zone, @apparition, @meeting, player)
      [unnamed | rest] = scene_steps(player, :intro)

      # The scene's own first step lays her down once: unless it has run, it is played with those after it, whose
      # timer takes the place of its own.
      if private(zone, @drusera, position(@meeting), 30.0, player) == [],
        do: trigger(zone, "OpeningDoors", :on_timer, [{:scene, player}, [unnamed | rest]])

      for {_, step} <- rest,
          do: trigger(zone, "OpeningDoors", :on_timer, [{:scene, player}, [{0, step}]])
    end
  end

  # The tracker's wait after a console, or the talk in the chamber, at once.
  # (the script's own timer may have been first)
  defp name_step(zone, player, next) do
    assert eventually(fn -> status(zone, player, next) == :active end, 6_000)
    trigger(zone, "OpeningDoors", :on_timer, [{:tracker, player}, nil])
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

    # The Avatar speaks first: no beams and no construct before that.
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert private(zone, 48_983, position(@core), 40.0, player) == []

    for {what, ms} <- [contest: 12_000, constructs: 20_000] do
      assert_action(zone, {:timer, {:hush, ^what, ^player}, ^ms})
      trigger(zone, "OpeningDoors", :on_timer, [{:hush, what, player}, nil])
    end
  end

  # A scene's lines as its timer brings them: "[NPC Say]", for this player alone. The timer carries what is left.
  defp assert_scene(zone, player, [{first, _} | _] = lines) do
    [steps] =
      eventually(
        fn ->
          found =
            for {_, {:timer, {:scene, ^player}, _, [{^first, _} | _] = steps}} <- actions(zone),
                length(steps) == length(lines),
                do: steps

          found != [] and Enum.take(found, -1)
        end,
        12_000
      ) || flunk("no scene of #{inspect(lines)}")

    assert Enum.map(steps, &elem(&1, 0)) == Enum.map(lines, &elem(&1, 0))

    for {{_, id}, n} <- Enum.with_index(lines) do
      trigger(zone, "OpeningDoors", :on_timer, [{:scene, player}, Enum.drop(steps, n)])
      if id, do: assert_says(zone, player, id)
    end
  end

  defp scene_steps(player, scene) do
    [{:timer, {:scene, ^player}, _, steps}] = OpeningDoors.Scenes.play(player, scene)
    steps
  end

  defp assert_says(zone, player, id) do
    assert eventually(fn -> says?(zone, player, id) end, 3_000), "#{id} is not said"
  end

  defp says?(zone, player, id) do
    said = said(id)

    Enum.any?(actions(zone), fn
      {_, {:packet, ^player, %ServerChat{channel_type: 20, text: text}}} -> text in said
      _ -> false
    end)
  end

  # The line without the tag of its gesture, under the player's name: `enter/3` numbers it, a reload does not.
  defp said(id) do
    {:ok, text} = BezgelorData.get_text(id)
    text = ~r/\$\(self\.visual=\d+\)/ |> Regex.replace(text, "") |> String.trim()

    for name <- ["Scripted", "Scripted#{@player}"],
        do: String.replace(text, "$(player.name)", name)
  end

  defp assert_look(zone, player, creature, look) do
    [unit | _] = creatures_of(zone, creature, position(@arena), 120.0)
    guid = unit.entity.guid

    assert_action(
      zone,
      {:packet, ^player, %World.ServerEntityStandState{unit_id: ^guid, stand_state: ^look}}
    )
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
    # (she has come to the console since)
    assert_action(zone, {:packet, ^player, %World.ServerStoryTextUnit{text_id: 505_657}})
    refute says?(zone, player, 441_245)

    assert 1 ==
             Enum.count(actions(zone), fn
               {_,
                {:packet, ^player, %World.ServerStoryTextUnit{unit_id: ^avatar, text_id: 340_665}}} ->
                 true

               _ ->
                 false
             end)

    assert_scene(zone, player, [{1_500, 441_247}, {7_000, 441_248}, {14_000, nil}])

    assert_action(zone, {:talking_head, ^player, [{:text, 441_249, _}, {:text, 441_250, _}]})
    for id <- [48_302, 48_303, 48_304], do: assert_look(zone, player, id, 4)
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
    assert_says(zone, player, 441_251)
    activate(zone, player, 48_303, @security, 1742)

    assert_scene(zone, player, [
      {500, 443_922},
      {1_500, 441_252},
      {4_000, nil}
    ])

    find_actor(zone, @drusera, @personnel_guide, player)
    assert eventually(fn -> says?(zone, player, 441_253) end, 2_000)
    assert_action(zone, {:cast, ^guide, 47_159, {:creature_id, 48_302}, [hold_facing: true]})
    activate(zone, player, 48_302, @personnel, 1744)

    assert_scene(zone, player, [
      {1_500, 456_006},
      {6_000, 443_923},
      {6_000, nil},
      {6_400, 441_254},
      {10_000, nil},
      {19_000, nil}
    ])

    assert_look(zone, player, 48_302, 5)
    move(zone, player, position(@arena))

    # The Avatar names the Construct first.
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert creatures_of(zone, 48_135, position(@arena), 30.0) == []
    trigger(zone, "OpeningDoors", :on_timer, [{:hush, :command, player}, nil])
    [boss] = assert_wave(zone, [48_135])
    assert Instance.get_creature(zone, avatar)
    kill(zone, player, boss)
    assert_objective(1745, 1)
    # She goes back to the console first.
    assert eventually(
             fn ->
               action?(zone, {:cast, guide, 47_158, {:spawned, :avatar}, [hold_facing: true]})
             end,
             12_000
           )

    assert_scene(zone, player, [
      {1, 441_257},
      {1_500, 441_259},
      {3_000, 441_267},
      {7_500, 441_268}
    ])

    if match?({:ok, _}, Store.get(:spells, 47_158)) do
      assert_receive {:sent, :server_spell_start,
                      <<cast::little-32, 47_158::little-16, _::binary>>, :ok},
                     3_000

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
    assert_scene(zone, player, [{1_000, 532_278}])
    talk(zone, player, @briefing)
    assert_objective(1747, 1)
    assert_voice(zone, player, drusera, 505_467)

    assert_scene(zone, player, [
      {500, 532_302},
      {6_500, 532_304},
      {10_000, nil}
    ])

    assert eventually(fn -> Instance.get_creature(zone, drusera) == nil end, 2_000)

    gates =
      for {id, at} <- [{48_974, {-59.98, -147.44, -57.26}}, {48_973, {59.91, -147.44, -57.26}}] do
        assert [door] = creatures_of(zone, id, at, 1.0)
        refute door[:door_open]
        door.entity.guid
      end

    activate(zone, player, 48_305, @mainframe, 1777)
    for door <- gates, do: assert(Instance.get_creature(zone, door).door_open)

    assert_scene(zone, player, [
      {500, 469_964},
      {500, nil},
      {4_500, 441_269},
      {10_000, 441_270},
      {16_000, nil}
    ])

    assert_spent_monitor(zone, player, 48_305, @mainframe)
    # She met the player beside it, and has gone again.
    assert_action(zone, {:spawn, 48_318, {-3.8, _, -95.5}, [{:tag, {:guide, ^player}} | _]})
    assert private(zone, @drusera, position(@mainframe), 6.0, player) == []

    # Who goes on before she has gone does not keep her: either transfer's scene begins by taking her away.
    for scene <- [:earth_fire, :water_air] do
      trigger(zone, "OpeningDoors", :on_timer, [{:scene, player}, [{500, {:place, :mainframe}}]])
      assert [_] = private(zone, @drusera, position(@mainframe), 6.0, player)
      assert [{_, :dismiss} | _] = steps = scene_steps(player, scene)
      trigger(zone, "OpeningDoors", :on_timer, [{:scene, player}, Enum.take(steps, 1)])
      assert private(zone, @drusera, position(@mainframe), 6.0, player) == []
    end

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

    hold_timers(zone, script(zone, "OpeningDoors").id, 0)
    activate(zone, player, 48_304, @core, 1741)

    # Quicker than her talk: she is at the console at once.
    find_actor(zone, @drusera, @briefing, player)
    trigger(zone, "OpeningDoors", :on_timer, [{:hush, :contest, player}, nil])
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

  # The Dominion player takes the transfers as the recordings do, the Exile the other way round.
  defp clear_elemental_rooms(zone, player, quest) do
    assert status(zone, player, 1777) == :active
    assert status(zone, player, 1778) == :active

    if quest == @quest do
      clear_earth_fire(zone, player, quest, 1778)
      clear_water_air(zone, player, 1750)
    else
      clear_water_air(zone, player, 1777)
      clear_earth_fire(zone, player, quest, 1750)
    end

    clear_bosses(zone, player, quest)
  end

  # `next`: the other transfer, which was off the tracker meanwhile, or the life control after both.
  defp clear_earth_fire(zone, player, quest, next) do
    assert_room_call(zone, player, @earth_fire, 6614)
    if next == 1778, do: refute(action?(zone, {:talking_head, player, 6613}))
    activate(zone, player, 48_306, @earth_fire, 1748)
    assert_action(zone, {:timer, {:tracker, ^player}, 3_500})
    assert_spent_monitor(zone, player, 48_306, @earth_fire)
    assert status(zone, player, 1802) == :active
    if next == 1778, do: assert(status(zone, player, 1778) == :inactive)
    collect_cores(zone, player, quest)
    assert_objective(next, 1)
    assert_transferred(zone, player, next)
    assert_spent_monitor(zone, player, 48_306, @earth_fire, 5)
  end

  defp assert_transferred(zone, player, 1750) do
    assert_action(
      zone,
      {:talking_head, ^player, [{:text, 442_816, _}, {:text, 442_817, _}, {:text, 442_818, _}]}
    )
  end

  defp assert_transferred(zone, player, _other) do
    assert_action(zone, {:talking_head, ^player, [{:text, 442_789, _}]})

    refute action?(
             zone,
             {:talking_head, player, for(id <- 442_816..442_818, do: {:text, id, @drusera})}
           )
  end

  defp status(zone, player, objective),
    do: script_state(zone, "OpeningDoors")[player].objectives[objective].status

  # Drusera's call as the player comes into a transfer's room.
  defp assert_room_call(zone, player, console, call) do
    move(zone, player, offset(position(console), 4.0))
    trigger(zone, "OpeningDoors", :on_timer, [:check, nil])
    assert_action(zone, {:talking_head, ^player, ^call})
  end

  defp clear_water_air(zone, player, next) do
    assert_room_call(zone, player, @water_air, 6613)
    if next == 1777, do: refute(action?(zone, {:talking_head, player, 6614}))

    # Fire the long survival timer through the zone after the actual terminal cast.
    %{id: script_id} = script(zone, "OpeningDoors")
    hold_timers(zone, script_id)
    terminal = find_actor(zone, 48_307, @water_air)
    move(zone, player, offset(Instance.get_creature(zone, terminal).entity.position, -6.0))
    cast(zone, player, 48_307, terminal, 1749)
    assert_action(zone, {:timer, {:tracker, ^player}, 2_000})
    name_step(zone, player, 1749)
    assert_objective(1749, 1)
    if next == 1777, do: assert(status(zone, player, 1777) == :inactive)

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
      assert_says(zone, player, text)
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

    assert_says(zone, player, 444_181)

    release_timers(zone, script_id)
    assert_objective(next, 1)
    assert_transferred(zone, player, next)
    assert_spent_monitor(zone, player, 48_307, @water_air, 5)
    assert_pressure_removed(zone, player)
    release_timers(zone, script_id)
  end

  defp clear_bosses(zone, player, quest) do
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
    # The mainframe is itself again, green by the client's own rule.
    refute find_actor(zone, 48_305, @mainframe) in Instance.hidden_units(zone, player)
    assert private(zone, 65_355, position(@mainframe), 6.0, player) == []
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

  defp assert_spent_monitor(zone, player, id, marker, look \\ 4) do
    panel = Instance.get_creature(zone, find_actor(zone, id, marker))
    monitor = Instance.get_creature(zone, find_actor(zone, 65_355, marker, player))
    refute CreatureView.shown_to?(monitor, player_guid(@other_player))
    assert monitor.entity.position == panel.entity.position
    assert monitor.spawn_def.active_prop_id == panel.spawn_def.active_prop_id
    assert monitor.spawn_def.display_info == 23_102
    assert %{stat_id: 12, value: look} in monitor.spawn_def.stat_overrides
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
    sturdy(zone, guid)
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

  # What is said in the lab, for a run without the client's texts.
  @texts Enum.concat([
           441_243..441_259,
           441_267..441_271,
           442_794..442_796,
           442_871..442_874,
           443_055..443_057,
           444_178..444_181,
           [
             443_047,
             443_049,
             443_922,
             443_923,
             455_730,
             456_006,
             469_964,
             532_278,
             532_302,
             532_304
           ]
         ])

  defp fixtures do
    for id <- @texts,
        :ets.insert_new(:bezgelor_data_texts, {id, "Text #{id} $(self.visual=131)"}) do
      on_exit(fn -> :ets.delete(:bezgelor_data_texts, id) end)
    end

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
          {@avatar_back, {-13.9, -147.7, -18.7}, 2596, 1.0},
          {@drusera_back, {4.5, -147.7, -20.4}, 2596, 1.0},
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

    actors = [
      @drusera,
      @apparition,
      @avatar,
      48_370,
      51_159,
      48_973,
      48_974,
      48_979,
      48_980,
      48_983
    ]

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
