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
  into the temple. Designed (docs/design/designed-values.md, "The Water Temple's way in"): the door stands open, the
  portal carries a player to 24295, and the drain carries a player back to 24552.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.SunkenTemple
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @ellevar 22
  @quest 6794
  @door 31_358
  @door_at {-2649.13, -863.3354, -3146.78}
  @door_prop 1_307_635
  @terminal 31_372
  @terminal_at {-2512.9, -860.2, -2900.5}
  # In the lake in front of the door, then in the portal in the door's frame (prop 1608899).
  @in_the_lake {-2650.9, -858.1, -3161.0}
  @nearer {-2650.3, -858.1, -3156.0}
  @in_the_portal {-2648.986, -858.142, -3146.133}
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

  defp zone,
    do: start_zone(world_id: @ellevar, instance_id: 852_000 + System.unique_integer([:positive]))

  test "the Eldan Door stands open on its prop" do
    zone = zone()
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @door, @door_at, 2.0)
    assert Instance.get_creature(zone, guid)[:door_open] == true
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == @door_prop
  end

  test "entering the doorway carries the player into the temple, where the Eldan Terminal can be used",
       %{id: id} do
    zone = zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: @in_the_lake,
        character: [level: 10, faction_id: 166],
        health: 10_000
      )

    collect_packets(200)

    # Swimming up to the door does nothing; the portal carries the player to the temple's exit marker.
    Instance.player_moved(zone, guid, @nearer, nil)
    _ = Instance.info(zone)
    refute_received {:teleport_to, _}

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

  test "the drain carries the player back out to the door" do
    pads = Teleporters.for_world(@ellevar)
    assert [%{id: "water-temple:out"} = out] = Teleporters.inside(pads, @drain)
    assert {:ok, door} = Teleport.world_location(24_552)
    assert close?(out.to.position, door.position, 0.01)
    # Each landing stands in the other pad, which an arrival does not fire (`Teleporters.step/3`).
    assert [%{id: "water-temple:in"} = into] = Teleporters.inside(pads, out.to.position)
    assert [%{id: "water-temple:out"}] = Teleporters.inside(pads, into.to.position)

    assert Enum.all?(
             [into, out],
             &(&1.quests == [6785, @quest] and not Teleporters.held_off?(&1))
           )
  end

  # GitHub #2697: the circuit controllers stand in a room shut off from the terminal's. The terminal takes the player
  # there as the probe and the player comes back (`BezgelorWorld.Scripts.SunkenTemple`).
  describe "the maintenance probe" do
    # A Circuit Controller (31416) in the circuit room.
    @controller 31_416
    @controller_at {-2481.218, -862.0289, -2857.821}
    @probe_generator 24_289
    @console 24_391
    # The circuit room's WorldZone, and the temple's.
    @circuit_room 2562
    @main_room 402
    @probe_ms 120_000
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

    defp objectives(id),
      do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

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

    test "the terminal takes the player to the circuits, and powering the generator brings them back",
         %{id: id} do
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      use_terminal(zone, guid)
      arrive(zone, guid, assert_teleport(@probe_generator), @circuit_room)
      assert [1, 0 | _] = objectives(id)

      Instance.player_moved(zone, guid, @controller_at, nil)
      [%{entity: %{guid: controller}}] = creatures_of(zone, @controller, @controller_at, 1.0)
      Instance.activate_unit(zone, guid, controller, :cast, 2)

      assert eventually(fn -> match?([1, 1 | _], objectives(id)) end, 5_000),
             inspect(objectives(id))

      assert_teleport(@console)
      assert script_errors(zone) == []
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
    # client reports the room's. A dead player's teleport is refused, so the player stays where they are.
    test "the way back needs no zone report, and is tried until the player is out", %{id: id} do
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      use_terminal(zone, guid)
      Instance.player_relocated(zone, guid, assert_teleport(@probe_generator), nil)
      assert_action(zone, {:timer, {:return, ^guid}, @probe_ms})

      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      assert_teleport(@console)
      Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
      refute_receive {:teleport_to, _}, @retry_ms + 1_000
      assert script_errors(zone) == []
    end

    test "a player who debugs the temple consoles stays until the challenge ends", %{id: id} do
      seed(id, [1, 1, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
      assert activity(zone, {:challenge, guid, :activate, @challenge, 1}) == :ok

      # The generator is powered: the challenge alone opens the way.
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

    test "a login in the circuit room with the step open gives the step's time again, then the console",
         %{id: id} do
      seed(id, [1, 0, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, @circuit_room)
      assert_action(zone, {:timer, {:return, ^guid}, @probe_ms})
      refute_receive {:teleport_to, _}, @return_ms + 1_000

      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    test "a player who abandons the quest in the circuit room and logs out is brought back at the next login",
         %{id: id} do
      seed(id, [1, 0, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @controller_at)
      Instance.zone_entered(zone, guid, @circuit_room)
      assert_action(zone, {:timer, {:return, ^guid}, @probe_ms})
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

    test "the terminal moves nobody whose generator is powered", %{id: id} do
      seed(id, [1, 1, 0, 0, 0, 0])
      zone = temple()
      guid = visit(zone, id, @terminal_at)
      use_terminal(zone, guid)
      refute_receive {:teleport_to, _}, 3_000
      assert script_errors(zone) == []
    end

    test "out of time, the player goes back to the console; one who is back already stays" do
      in_room = context(7, @controller_at)

      assert [{:teleport, 7, {:world_location, @console}}, {:timer, {:return, 7}, @retry_ms}] =
               SunkenTemple.on_timer({:return, 7}, nil, in_room)

      at_console = context(7, @terminal_at)
      assert :ok = SunkenTemple.on_timer({:return, 7}, nil, at_console)
      assert SunkenTemple.probe_ms() == @probe_ms
      assert SunkenTemple.return_ms() == @return_ms
      assert SunkenTemple.retry_ms() == @retry_ms
    end

    defp context(guid, position) do
      entity = %BezgelorCore.Entity{
        guid: guid,
        type: :player,
        name: "Scripted",
        level: 10,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100
      }

      %BezgelorWorld.Script.Context{
        z: %{player_info: %{guid => %{character: %{id: 1}}}, entities: %{guid => entity}}
      }
    end
  end
end
