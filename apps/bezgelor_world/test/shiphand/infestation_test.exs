defmodule BezgelorWorld.Shiphand.InfestationTest do
  @moduledoc """
  Infestation in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: the
  vents, the way to the medical bay with the hull breaches on it, the medical supplies, the attack on the medbay, the
  lumbering parasites and the Cyclopean Parasite; the event ends when every main objective has succeeded (no objective
  carries the completes-the-event flag).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{Infestation, InfestationShip}

  @event 95
  # Objective 1005 "Proceed onto the cargo ship" completes within 10 m of this point, a few metres ahead of the start (measured in the client).
  @proceed {0.03, -499.88, 26.0}
  # Entering the Cargo Bay here, Captain Tolben warns of the hull breaches (measured in the client).
  @cargo_bay {-97.61, -502.73, 138.69}
  # 1438 "Find the Medical Bay" completes at its door (measured in the client).
  @medbay_door {-34.41, -522.47, 87.21}

  defp zone, do: shiphand_zone(Infestation, Infestation.Event, @event)

  # (with the ship's own script: the breaches come with the walk into the Cargo Bay)
  defp ship_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, Infestation, nil},
          {:map, :all, InfestationShip, nil},
          {:public_event, [@event], Infestation.Event, nil}
        ]
      )

  test "from the Blue Sparrow's vents to the Cyclopean Parasite: gold when every optional objective is done" do
    zone = ship_zone()
    player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
    flush()

    assert eventually(fn -> event(zone, @event) end, 3_000)
    # (the rescue, 1006, is on the tracker from the start, as on retail; it goes when a shiphand is lost)
    for id <- [1005, 4703, 1006], do: assert(%{status: :active} = objective(zone, @event, id))
    # (the cargo, 4699, and the attack on the medbay, 4698, are the veteran mission's)
    for id <- [228, 1007, 231, 4699, 4698], do: assert(%{status: :inactive} = objective(zone, @event, id))
    assert count_of(zone, 22_493) == 0, "the vents come with their step"

    # A few steps onto the ship (retail: the first step), then the vents of the Blue Sparrow (phase 7), each on its hinged
    # vent prop of the map.
    move(zone, player, @proceed)
    await_status(zone, @event, 1005, :succeeded)
    await_status(zone, @event, 228, :active)
    assert eventually(fn -> count_of(zone, 22_493) == 3 end, 10_000)

    props =
      for c <- creatures_of(zone, 22_493, {0.0, -500.0, 50.0}, 100.0),
          do: ServerEntityCreate.from_creature(c).active_prop_id

    assert Enum.sort(props) == [1_070_941, 1_070_942, 1_070_943]

    for c <- creatures_of(zone, 22_493, {0.0, -500.0, 50.0}, 100.0),
        do: assert(Enum.any?(ServerEntityCreate.from_creature(c).stats, &match?({12, _, 4}, &1)), "created open")
    advance(zone, @event, 228, 3)
    await_status(zone, @event, 228, :succeeded)

    # Find the Medical Bay; entering the Cargo Bay, the hull breaches come in (Scripts.InfestationShip).
    await_status(zone, @event, 1438, :active)
    move(zone, player, @cargo_bay)
    await_status(zone, @event, 1007, :active)
    await_status(zone, @event, 1006, :active)
    assert eventually(fn -> count_of(zone, 36_844) == 1 and count_of(zone, 36_852) == 1 end, 5_000)
    advance(zone, @event, 1007, 6)
    await_status(zone, @event, 1007, :succeeded)
    advance(zone, @event, 1006)

    # The Medical Bay is found at its door; the supplies.
    move(zone, player, @medbay_door)
    await_status(zone, @event, 1438, :succeeded)
    await_status(zone, @event, 230, :active)
    advance(zone, @event, 230)

    # On the way back: healing the contaminated shiphands (phase 3), the cargo bay's Lumbering Parasites (phase 2) and
    # the Cyclopean Parasite (phase 6), which ends the mission. No attack on the medbay on normal.
    await_status(zone, @event, 231, :active)
    assert eventually(fn -> count_of(zone, 23_837) == 5 end, 10_000)
    advance(zone, @event, 231, 4)
    assert %{status: :inactive} = objective(zone, @event, 4698)
    await_status(zone, @event, 229, :active)
    await_status(zone, @event, 1500, :active)
    assert eventually(fn -> count_of(zone, 22_669) == 6 and count_of(zone, 26_833) == 1 end, 10_000)
    kill_all(zone, [22_669])
    await_status(zone, @event, 229, :succeeded)
    kill_all(zone, [26_833])
    assert eventually(fn -> match?(%{status: :success}, event(zone, @event)) end, 10_000)
    assert event(zone, @event).medals == %{7_701 => 3}
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end

  test "a failed mission is reported as a failure" do
    zone = zone()
    enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert :ok = activity(zone, {:stop, @event, :failure})
    assert_action(zone, {:match, :finish, :failure})
  end

  defp map_hook(zone, hook, args), do: trigger(zone, "Infestation", hook, args)


  describe "Level 2: what else the mission does" do
    # (veteran: Scripts.InfestationShip activates 4698 there after the supplies)
    test "the medical bay is attacked by one set after the other: the dead crew, the spawns, the fiend" do
      scripts = [{:map, :all, Infestation, nil}, {:public_event, [@event], Infestation.Event, nil}]
      zone = start_zone(scripts: scripts, instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []})
      player = enter_sturdy(zone, connection(), position: wl(49_654), id: 7_701)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)
      move(zone, player, wl(16_400))
      :ok = activity(zone, {:activate, @event, 4698})
      await_status(zone, @event, 4698, :active)

      # {Deceased Guard, Deceased Shiphand, Lashing Spawn, Lashing Fiend} alive
      standing = fn -> for id <- [69_873, 69_803, 69_870, 69_871], do: alive_of(zone, id) end
      look = fn -> trigger(zone, "Infestation", :on_timer, [{:holdout, "medbay"}, nil]) end

      comes = fn set ->
        look.()
        standing.() == set
      end

      assert eventually(fn -> comes.([2, 1, 0, 0]) end, 5_000), "the first set: #{inspect(standing.())}"

      # one of the crew still stands: nobody else comes
      kill_all(zone, [69_873])
      assert eventually(fn -> standing.() == [0, 1, 0, 0] end, 3_000)
      Process.sleep(3_500)
      for _ <- 1..3, do: look.()
      assert standing.() == [0, 1, 0, 0]

      kill_all(zone, [69_803])
      assert eventually(fn -> comes.([0, 0, 3, 0]) end, 10_000), "the second set: #{inspect(standing.())}"
      assert %{status: :active} = objective(zone, @event, 4698)

      kill_all(zone, [69_870])
      assert eventually(fn -> comes.([0, 0, 0, 1]) end, 10_000), "the third set: #{inspect(standing.())}"
      assert %{status: :active} = objective(zone, @event, 4698)

      kill_all(zone, [69_871])
      await_status(zone, @event, 4698, :succeeded)
      assert script_errors(zone) == []
      assert_packets_accepted()
    end
  end

  test "the Medical Log lies flat on its desk: rolled a quarter turn, created in the Free mode at its own height" do
    doc = BezgelorData.Instances.for_world(1232)
    defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(doc, :normal)
    log = Enum.find(defs, &(&1.creature_id == 41_190))

    [_yaw, pitch, roll] = log.rotation
    assert_in_delta pitch, 0.0, 1.0e-6
    assert_in_delta roll, -:math.pi() / 2, 1.0e-6
    assert log.mode == 3 and log.keep_height
    assert Enum.all?(defs -- [log], &(&1[:mode] == nil)), "nothing else is tipped"
  end
end
