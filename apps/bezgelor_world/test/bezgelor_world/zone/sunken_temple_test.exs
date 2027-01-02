defmodule BezgelorWorld.Zone.SunkenTempleTest do
  @moduledoc """
  "The Sunken Temple" (6794, Ellevar), issue 1029: the underwater door stays shut and there is no Eldan Terminal to use.

  Every step of 6794 is done in the Water Temple (WorldZone 402), which stands under the hill beside Lake Larallen, at the
  height of the lake bed. Its directions (QuestDirection 2212 to 2216) send a player anywhere else to WorldLocation2 24552,
  at the Eldan Door (Creature2 31358) on the lake bed. The client's map puts a portal (prop 1608899,
  instance_portal_flat_GRY.m3) in that door's frame, where the capture's "MicroEntrance - watertemple entrance FX"
  (31863) stands, and no tunnel behind it: the temple is a building 100 m under the hill. The temple's exit marker
  (WorldZone 402 worldLocation2IdExit) is WorldLocation2 24295, beside the "Drain Exit from micro" pad (31719).

  The door was never spawned, so the client drew its shut prop (1307635), and nothing carried a player from the portal
  into the temple. Designed (docs/design/designed-values.md, "The Water Temple's way in"): the portal carries a player
  to 24295, and the drain carries a player back out in front of the door.

  "Boon of Hydris" (6785), GitHub #3715: its only step (11479) never counted. In two recordings of the live game the
  door is shut, opens by itself for a player with the quest who swims up to it, and the step is done on arriving in the
  temple (`BezgelorWorld.Scripts.WaterTempleDoor`, `designed_quest_areas.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Quest.{DesignedAreas, Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{SunkenTemple, WaterTempleDoor}
  alias BezgelorWorld.{Teleporters, Why}
  alias BezgelorWorld.Zone.{Instance, TeleporterHooks}

  @ellevar 22
  @quest 6794
  @boon 6785
  @door 31_358
  @door_at {-2649.13, -863.3354, -3146.78}
  @door_prop 1_307_635
  @terminal 31_372
  @terminal_at {-2512.9, -860.2, -2900.5}
  # In the lake far from the door, at arm's length before it, then in the portal in its frame (prop 1608899).
  @in_the_lake {-2655.4, -858.1, -3176.0}
  @at_the_door {-2649.6, -858.1, -3149.0}
  @in_the_portal {-2648.986, -858.142, -3146.133}
  # In the opening, inside the edge of the trigger.
  @in_the_opening {-2649.0, -858.1, -3147.3}
  # The Drain Exit pad inside (31719).
  @drain {-2526.502, -861.0123, -2947.482}

  setup do
    id = 71_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    {:ok, id: id}
  end

  defp close?({x, y, z}, {a, b, c}, tol),
    do: abs(x - a) < tol and abs(y - b) < tol and abs(z - c) < tol

  # The door's unit and whether it stands open.
  defp door(zone) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, @door, @door_at, 2.0)
    Instance.get_creature(zone, guid)
  end

  defp open?(zone), do: Map.get(door(zone), :door_open) == true

  defp lake,
    do:
      start_zone(
        world_id: @ellevar,
        instance_id: 852_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, SunkenTemple, nil}, {:creature, [@door], WaterTempleDoor, nil}]
      )

  defp swimmer(zone, position, quests) do
    id = 71_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.reset(id)

    for {quest, state, objectives} <- quests,
        do:
          MemoryStore.save_quest(id, %{
            id: quest,
            state: state,
            flags: 0,
            objectives: objectives,
            reset: nil
          })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 10, faction_id: 166],
        health: 10_000
      )

    {id, guid}
  end

  defp boon_state(id), do: id |> MemoryStore.dump() |> get_in([:quests, @boon])

  # Until the door stands open, or shut.
  defp await_door(zone, open?), do: assert(eventually(fn -> open?(zone) == open? end, 5_000))

  # Moves the player and waits longer than the creature tick and the door's own look take: for a door that does not move.
  defp swim(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    Process.sleep(WaterTempleDoor.look_ms() + 700)
    _ = Instance.info(zone)
  end

  describe "Boon of Hydris (6785)" do
    test "the door is shut, opens for a player with the quest, and shuts behind them" do
      zone = lake()
      create = ServerEntityCreate.from_creature(door(zone))
      assert create.entity_type == ServerEntityCreate.door_type()
      assert create.active_prop_id == @door_prop

      {_id, guid} = swimmer(zone, @in_the_lake, [{@boon, 1, [0]}])
      swim(zone, guid, @in_the_lake)
      refute open?(zone)

      swim(zone, guid, @at_the_door)
      await_door(zone, true)
      Process.sleep(WaterTempleDoor.look_ms() + 200)
      assert open?(zone)

      swim(zone, guid, @in_the_lake)
      await_door(zone, false)
      assert script_errors(zone) == []
    end

    test "the portal carries the player in, and the step is done on arriving" do
      zone = lake()
      {id, guid} = swimmer(zone, @in_the_lake, [{@boon, 1, [0]}])
      swim(zone, guid, @at_the_door)
      await_door(zone, true)
      Instance.player_moved(zone, guid, @in_the_portal, nil)
      assert_receive {:teleport_to, location}, 3_000
      assert {:ok, inside} = Teleport.world_location(24_295)
      assert close?(location.position, inside.position, 0.01)
      assert %{state: 1, objectives: [0]} = boon_state(id)

      # At once, behind the loading screen: the client shows it with the zone's name.
      Instance.player_relocated(zone, guid, location.position, nil)
      assert eventually(fn -> match?(%{state: 2, objectives: [1]}, boon_state(id)) end, 3_000)
      assert script_errors(zone) == []
    end

    test "the door carries the player without the effects of the Eldan pads, the drain with them" do
      assert casts("water-temple:in", @in_the_portal) == []

      assert casts("water-temple:out", @drain) == [
               Teleporters.depart_spell(),
               Teleporters.arrive_spell()
             ]
    end

    # What a step onto the pad and the landing cast on the player, the door open.
    defp casts(id, position) do
      cast = fn state, spell -> update_in(state.casts, &[spell | &1]) end
      door = %{door_open: true, ai: %{state: :idle}}

      state = %{
        zone_id: @ellevar,
        casts: [],
        zone_creatures: %{by_creature: %{@door => %{1 => true}}, creatures: %{1 => door}},
        player_info: %{
          7 => %{connection: self(), character: %{name: "Swimmer"}, teleporters: MapSet.new()}
        }
      }

      state = TeleporterHooks.moved(state, 7, position, cast)
      assert_receive {:teleport_to, _}, 2_000
      assert MapSet.member?(state.player_info[7].teleporters, id)
      TeleporterHooks.landed(state, 7, cast).casts |> Enum.reverse()
    end

    test "a player who logs in in the shut door goes through with a move once it is open" do
      zone = lake()
      {_id, guid} = swimmer(zone, @in_the_opening, [{@boon, 1, [0]}])
      # (a player who stands still has made no move)
      Instance.player_moved(zone, guid, {-2649.1, -858.1, -3147.2}, nil)
      await_door(zone, true)
      Instance.player_moved(zone, guid, @in_the_portal, nil)
      assert_receive {:teleport_to, _}, 3_000
    end

    test "so does one whose first move comes when the door is open already: with the second" do
      zone = lake()
      {_id, guid} = swimmer(zone, @in_the_opening, [{@boon, 1, [0]}])
      await_door(zone, true)
      Instance.player_moved(zone, guid, {-2649.1, -858.1, -3147.2}, nil)
      refute_receive {:teleport_to, _}, 800
      Instance.player_moved(zone, guid, @in_the_portal, nil)
      assert_receive {:teleport_to, _}, 3_000
    end

    test "a player already in the temple with the step open gets it beside Artemis Zin" do
      zone = lake()
      {id, guid} = swimmer(zone, @terminal_at, [{@boon, 1, [0]}])
      Instance.player_moved(zone, guid, {-2514.0, -860.2, -2904.0}, nil)
      assert eventually(fn -> match?(%{state: 2, objectives: [1]}, boon_state(id)) end, 3_000)
    end

    test "the lake does not count it" do
      zone = lake()
      {id, guid} = swimmer(zone, @at_the_door, [{@boon, 1, [0]}])
      Instance.zone_entered(zone, guid, 77)
      Instance.player_moved(zone, guid, @in_the_opening, nil)
      _ = Instance.info(zone)
      refute eventually(fn -> not match?(%{state: 1, objectives: [0]}, boon_state(id)) end, 700)
    end

    test "for a player with nothing to do inside the door stays shut and the portal is out of reach" do
      zone = lake()
      {_id, guid} = swimmer(zone, @in_the_lake, [])
      swim(zone, guid, @at_the_door)
      refute open?(zone)
      Instance.player_moved(zone, guid, @in_the_portal, nil)
      refute_receive {:teleport_to, _}, 1_000

      # Another player's quest opens it, and who waits there goes through as well.
      {_other, friend} = swimmer(zone, @in_the_lake, [{@boon, 1, [0]}])
      swim(zone, friend, @at_the_door)
      await_door(zone, true)
      Instance.player_moved(zone, guid, @in_the_opening, nil)
      assert_receive {:teleport_to, _}, 3_000
      assert script_errors(zone) == []
    end

    test "two players with the quest are both carried in and both get the step" do
      zone = lake()

      players =
        for _ <- 1..2 do
          {_id, guid} = player = swimmer(zone, @in_the_lake, [{@boon, 1, [0]}])
          swim(zone, guid, @at_the_door)
          player
        end

      await_door(zone, true)

      for {_id, guid} <- players do
        Instance.player_moved(zone, guid, @in_the_portal, nil)
        assert_receive {:teleport_to, location}, 3_000
        Instance.player_relocated(zone, guid, location.position, nil)
      end

      for {id, _guid} <- players,
          do: assert(eventually(fn -> match?(%{state: 2}, boon_state(id)) end, 3_000))
    end

    test "the travel hint points at the door in the lake, not at the place under the hill where the step counts" do
      log = QuestLog.new([%{id: @boon, state: 1, flags: 0, objectives: [0], reset: nil}])
      snap = %{world_id: @ellevar, position: @in_the_lake, log: log}
      assert {:ok, %{position: {x, _, z}, world_id: @ellevar}} = Why.Objective.where(@boon, 0, snap)
      assert {:ok, %{position: {mx, _, mz}}} = Teleport.world_location(24_566)
      assert_in_delta x, mx, 0.1
      assert_in_delta z, mz, 0.1
    end

    test "who has something to do in the temple" do
      # {6785, 6794}: on the way, to be handed in inside, 6794 still to be had from Artemis Zin, and with 6794 done the
      # challenge of the temple (532).
      for states <- [
            {1, nil},
            {2, nil},
            {3, nil},
            {3, 1},
            {3, 2},
            {nil, 1},
            {nil, 2},
            {3, 5},
            {nil, 3},
            {3, 3},
            # out of time: Artemis Zin, inside, gives it again
            {nil, 4},
            {5, 4}
          ],
          {boon, temple} = states,
          do: assert(WaterTempleDoor.business?(boon, temple), inspect(states))

      for states <- [{nil, nil}, {5, nil}, {nil, 5}, {4, nil}],
          {boon, temple} = states,
          do: refute(WaterTempleDoor.business?(boon, temple), inspect(states))
    end
  end

  test "entering the doorway carries the player into the temple, where the Eldan Terminal can be used",
       %{id: id} do
    zone = lake()

    guid =
      enter(zone, connection(),
        id: id,
        position: @in_the_lake,
        character: [level: 10, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)

    # The door opens for The Sunken Temple too; its portal carries the player to the temple's exit marker.
    swim(zone, guid, {-2650.6, -858.1, -3153.5})
    await_door(zone, true)
    # At arm's length before the open door: the trigger lies in the opening.
    Instance.player_moved(zone, guid, @at_the_door, nil)
    refute_receive {:teleport_to, _}, 800

    Instance.player_moved(zone, guid, @in_the_portal, nil)
    assert_receive {:teleport_to, location}, 3_000
    assert {:ok, inside} = Teleport.world_location(24_295)
    assert location.world_id == @ellevar
    assert close?(location.position, inside.position, 0.01)

    # The terminal stands in the temple with the landing, and using it counts the quest's first step.
    assert [%{entity: %{guid: terminal}}] = creatures_of(zone, @terminal, @terminal_at, 2.0)
    {x, y, z} = location.position
    {tx, ty, tz} = @terminal_at
    assert :math.sqrt((x - tx) * (x - tx) + (y - ty) * (y - ty) + (z - tz) * (z - tz)) < 60.0

    Instance.player_moved(zone, guid, @terminal_at, nil)
    Instance.activate_unit(zone, guid, terminal, :cast, 1)
    Process.sleep(2_400)
    _ = Instance.info(zone)

    assert eventually(
             fn ->
               match?(
                 %{objectives: [1 | _]},
                 id |> MemoryStore.dump() |> get_in([:quests, @quest])
               )
             end,
             3_000
           )
  end

  test "the drain carries the player back out in front of the door, off its bright middle only" do
    pads = Teleporters.for_world(@ellevar)
    assert [%{id: "water-temple:out"} = out] = Teleporters.inside(pads, @drain)
    {x, y, z} = @drain
    assert Teleporters.inside(pads, {x + 3.0, y, z}) == []

    # In the lake, on the door's outer side, clear of the portal's trigger, and too far off to open the door.
    {lx, _, lz} = out.to.position
    {dx, _, dz} = @door_at

    assert lz < dz and
             :math.sqrt((lx - dx) * (lx - dx) + (lz - dz) * (lz - dz)) > WaterTempleDoor.reach()

    assert Teleporters.inside(pads, out.to.position) == []

    # The way in lands beside the drain, which does not carry the player straight out again.
    assert [%{id: "water-temple:in"} = into] = Teleporters.inside(pads, @in_the_portal)
    assert Teleporters.inside(pads, into.to.position) == []

    assert Enum.all?(
             [into, out],
             &(&1.quests == [@boon, @quest] and not Teleporters.held_off?(&1))
           )
  end

  test "Enter the Transporter (11518) is done on the transporter in the temple, not at the lake" do
    assert %{replace: true} = DesignedAreas.get(11_518)
    assert {:ok, info} = Info.get(@quest)
    step = Enum.find(info.objectives, &(&1.id == 11_518))
    pad = Teleporters.get("cr31897-wl24444-wl24445:out")
    {x, _, z} = pad.position
    assert ObjectiveRules.at_location?(step, @ellevar, {x, -858.5, z})
    refute ObjectiveRules.at_location?(step, @ellevar, {x + 6.0, -858.5, z})
    assert {:ok, door} = Teleport.world_location(24_552)
    refute ObjectiveRules.at_location?(step, @ellevar, door.position)
  end

  # GitHub #2697: the circuit controllers stand in a room shut off from the terminal's. The terminal takes the player
  # there as the probe and the player comes back (`BezgelorWorld.Scripts.SunkenTemple`).
  describe "the maintenance probe" do
    # A Circuit Controller (31416) in the circuit room.
    @controller_at {-2481.218, -862.0289, -2857.821}
    @probe_generator 24_289
    @console 24_391
    # The circuit room's WorldZone, and the temple's.
    @circuit_room 2562
    @main_room 402
    @clock_ms 120_000
    @return_ms 2_000
    @retry_ms 5_000
    # "Temple Consolation Prize", and one of its consoles, on a step at the back wall of the circuit room.
    @challenge 532
    @challenge_console {-2454.165, -859.5878, -2896.792}

    defp temple,
      do:
        start_zone(
          world_id: @ellevar,
          instance_id: 852_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, SunkenTemple, nil}]
        )

    defp seed(id, objectives),
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    defp visit(zone, id, position),
      do:
        enter(zone, connection(),
          id: id,
          position: position,
          character: [level: 10, faction_id: 166],
          health: 10_000
        )

    defp use_terminal(zone, guid) do
      [%{entity: %{guid: terminal}}] = creatures_of(zone, @terminal, @terminal_at, 2.0)
      Instance.activate_unit(zone, guid, terminal, :cast, 1)
      terminal
    end

    defp assert_teleport(marker) do
      assert {:ok, place} = Teleport.world_location(marker)
      assert_receive {:teleport_to, location}, 10_000
      assert location.world_id == @ellevar
      assert close?(location.position, place.position, 0.01)
      place.position
    end

    # The player stands at `position` and its connection reports the WorldZone there.
    defp arrive(zone, guid, position, world_zone) do
      Instance.player_moved(zone, guid, position, nil)
      Instance.zone_entered(zone, guid, world_zone)
    end

    test "a player who came back without powering the generator uses the terminal again", %{
      id: id
    } do
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      terminal = use_terminal(zone, guid)
      assert_teleport(@probe_generator)
      refute_receive {:connection_message, {:hide_creature, ^terminal}}, 1_000

      use_terminal(zone, guid)
      assert_teleport(@probe_generator)
      refute_receive {:connection_message, {:hide_creature, ^terminal}}, 1_000
      assert script_errors(zone) == []
    end

    # The connection reports no zone here: the server keeps the temple's zone after the terminal's teleport until the
    # client reports the room's.
    test "the way back needs no zone report, and is tried until the player is out", %{id: id} do
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      use_terminal(zone, guid)
      Instance.player_relocated(zone, guid, assert_teleport(@probe_generator), nil)

      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      assert_teleport(@console)
      Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
      refute_receive {:teleport_to, _}, @retry_ms + 1_000
      assert script_errors(zone) == []
    end

    test "the timed way back waits while the player runs the challenge", %{id: id} do
      seed(id, [1, 1, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok

      use_terminal(zone, guid)
      arrive(zone, guid, assert_teleport(@probe_generator), @circuit_room)
      refute_receive {:teleport_to, _}, @return_ms + 1_000

      assert activity(zone, {:challenge, guid, :advance, @challenge, 1}) == :ok
      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      assert_action(zone, {:timer, {:return, ^guid}, @retry_ms})
      refute_receive {:teleport_to, _}, 1_000

      assert activity(zone, {:challenge, guid, :abandon, @challenge, 1}) == :ok
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    test "the circuit room holds its units and markers, and nothing of the rooms beside it" do
      # The last two: at the room's two shut doors, where a player waiting for the way back may stand.
      inside = [
        @controller_at,
        @challenge_console,
        marker_position(@probe_generator),
        {-2508.0, -858.0, -2879.0},
        {-2442.0, -858.0, -2868.0}
      ]

      assert Enum.all?(inside, &SunkenTemple.in_circuit_room?/1)

      # The terminal, the console, the main room beside the wall, the hall, and the lake bed's hill above.
      outside = [
        @terminal_at,
        marker_position(@console),
        {-2490.0, -860.2, -2892.0},
        {-2422.0, -860.7, -2866.0},
        # behind each of the two doors
        {-2509.0, -860.2, -2888.0},
        {-2434.0, -858.0, -2872.0},
        {-2470.0, -760.0, -2843.0}
      ]

      refute Enum.any?(outside, &SunkenTemple.in_circuit_room?/1)
    end

    defp marker_position(marker) do
      assert {:ok, %{position: position}} = Teleport.world_location(marker)
      position
    end

    # 404 is what the terrain map says over a part of the room, before the client reports.
    test "a player who enters any zone in the circuit room with the generator powered is brought back",
         %{id: id} do
      seed(id, [1, 1, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, 404)
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    test "a login in the circuit room with the step open starts its time, and the player, no probe, is back at the console",
         %{id: id} do
      seed(id, [1, 0, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, @circuit_room)
      assert_action(zone, {:timer, {:clock, ^guid}, @clock_ms})
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    test "a player who abandons the quest in the circuit room and logs out is brought back at the next login",
         %{id: id} do
      seed(id, [1, 0, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, @circuit_room)
      assert_action(zone, {:timer, {:clock, ^guid}, @clock_ms})
      Instance.quest_abandon(zone, guid, @quest)

      assert eventually(
               fn -> not match?(%{state: 1}, MemoryStore.dump(id).quests[@quest]) end,
               5_000
             )

      assert {:ok, _} = Instance.leave(zone, guid)

      # A zone of its own: the timer of the first visit is gone, as after a restart.
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, @circuit_room)
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    # Both places are less than the marker's 57.3 m from it, and outside the circuit room: the main room beside the
    # wall, and the hall behind the second door, where the quest goes on.
    test "a player elsewhere in the temple is not moved, however near the circuit room", %{id: id} do
      seed(id, [1, 1, 0, 0, 0, 0])
      zone = temple()

      for {place, n} <- Enum.with_index([{-2490.0, -860.2, -2892.0}, {-2422.0, -860.7, -2866.0}]) do
        guid = visit(zone, id, place)
        Instance.zone_entered(zone, guid, @main_room)
        refute_receive {:teleport_to, _}, @return_ms + 1_000, "place #{n}"
        # Nor when the zone is taken for the room's.
        Instance.zone_entered(zone, guid, @circuit_room)
        refute_receive {:teleport_to, _}, @return_ms + 1_000, "place #{n}, room's zone"
        assert {:ok, _} = Instance.leave(zone, guid)
      end

      assert script_errors(zone) == []
    end

    test "the terminal moves nobody without the quest", %{id: id} do
      MemoryStore.reset(id)
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      use_terminal(zone, guid)
      refute_receive {:teleport_to, _}, 3_000
      assert script_errors(zone) == []
    end

    test "out of time, the player goes back to the console; one who is back already stays" do
      in_room = context(7, @controller_at)

      assert {[{:stop_casting, 7}, {:fade, 7}, {:timer, {:land, 7}, _, {@console, false}}, {:timer, {:return, 7}, @retry_ms}], _} =
               SunkenTemple.on_timer({:return, 7}, nil, in_room)

      {:ok, console} = Teleport.world_location(@console)

      assert {[{:stop_casting, 7}, {:remove_aura, 7, _}, {:teleport, 7, %{loading_screen: false} = to}, {:fade_end, 7}, {:timer, {:arrived, 7}, _}], _} =
               SunkenTemple.on_timer({:land, 7}, {@console, false}, in_room)

      assert to.position == console.position

      # Not while they lie dead: the way back stays due.
      assert {[{:timer, {:return, 7}, @retry_ms}], _} =
               SunkenTemple.on_timer({:return, 7}, nil, context(7, @controller_at, 0))

      at_console = context(7, @terminal_at)
      assert :ok = SunkenTemple.on_timer({:return, 7}, nil, at_console)
      assert SunkenTemple.clock_ms() == @clock_ms
      assert SunkenTemple.return_ms() == @return_ms
      assert SunkenTemple.retry_ms() == @retry_ms
    end

    # The zone has the player at the terminal until their connection has moved them.
    test "whose clock runs out as they land loses the look, and their way back is due" do
      ctx = context(7, @terminal_at)
      look = %{{SunkenTemple.probe_spell(), 7} => %{spell4_id: SunkenTemple.probe_spell()}}
      ctx = put_in(ctx.z.player_info[7][:auras], look)
      assert Context.has_aura?(ctx, 7, SunkenTemple.probe_spell())
      stay = SunkenTemple.stay_ms()

      assert {[{:cancel_timer, {:clock, 7}}, {:remove_aura, 7, _}, {:timer, {:return, 7}, ^stay}], _} =
               SunkenTemple.on_quest_state_change(%{guid: 7}, @quest, 4, 1, ctx)
    end

    defp context(guid, position, health \\ 100) do
      entity = %BezgelorCore.Entity{
        guid: guid,
        type: :player,
        name: "Scripted",
        level: 10,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        health: health,
        max_health: 100
      }

      %BezgelorWorld.Script.Context{
        state: %{clocks: MapSet.new(), travelling: MapSet.new(), arriving: MapSet.new()},
        z: %{player_info: %{guid => %{character: %{id: 1}}}, entities: %{guid => entity}}
      }
    end
  end
end
