defmodule BezgelorWorld.Matching.EvilFromTheEtherDoorsTest do
  @moduledoc """
  Issue 1575: in Evil from the Ether (world 3404) "the medical door does not open, trapping players in the first
  room". Report 2198 was filed at (-399.1, -842.0, 120.4), on WorldLocation2 50278, the airlock of objective 4908
  "Go to the airlock door to enter the Mordesh ship" on Captain Weir's Skyrunner; the next objective is 4937 "Open
  the Medbay Door", in the Medical Bay of the Zarkhov's Shade (WorldLocation2 50553, 520 m away).

  Map/ShiphandHungerFromtheVoid places the airlock door as prop 7024525 (PRP_Shiphand_Door_000) at (-393.54,
  -841.87, 119.22). The way on from it (the Skyrunner, the shuttle, the connector) reaches the Shade at its Crew
  Quarters, which the event opens only at phase 10: every door between the Crew Quarters and the Medical Bay comes
  with a later phase (10, 8, 6, 4), so no walk leads from the airlock to the Medical Bay, and nothing took the
  group there. Once the group has gathered at the airlock, it is taken into the Medical Bay (WorldLocation2 50688,
  inside the bay's north-west door, facing into the room).

  And every door unit of the capture (Creature2 71266, 71152-71154: entity type 4, the PRP_Shiphand_Door_000
  model) stands within a millimetre of a door prop of the map or of the Shade's layout, which the client draws
  shut over it unless the unit is bound to it (ActivePropId): each is now spawned bound, and opened as its
  phase begins. The Medbay Door alone waits: it stands shut until its control is repaired (objective 4957).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{EvilFromTheEther, Expedition}

  @world 3404
  @event 781

  # {phase, creature, capture position} => ActivePropId. A map prop's id is its own; a layout prop's is
  # (prop << 32) | placement: prop 11757 of STR_ShipHand_003 (.6.dgn), placed as 7024516.
  @doors %{
    {4, 71_266, {45.857, -849.874, -163.976}} => 7_059_789,
    {6, 71_266, {-29.387, -844.864, -127.012}} => 7_059_788,
    {8, 71_266, {-53.361, -844.795, -84.694}} => 7_059_787,
    {8, 71_266, {-53.379, -845.007, -84.786}} => 11_757 * 4_294_967_296 + 7_024_516,
    {8, 71_266, {-53.28, -844.796, -11.384}} => 7_024_518,
    {10, 71_266, {-53.398, -844.355, 76.677}} => 7_024_519,
    {11, 71_266, {0.153, -844.864, 119.025}} => 7_059_786,
    {15, 71_152, {-53.312, -844.795, 197.887}} => 7_024_521,
    {17, 71_153, {-53.349, -842.183, 233.267}} => 7_024_522,
    {17, 71_154, {-53.324, -842.182, 270.13}} => 7_024_523
  }

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp efte_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, EvilFromTheEther, nil},
          {:public_event, [@event], EvilFromTheEther.Event, nil}
        ]
      )

  defp objective(zone, id) do
    case public_events(zone)[@event] do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp await_status(zone, id, status),
    do:
      assert(
        eventually(fn -> match?(%{status: ^status}, objective(zone, id)) end, 30_000),
        "objective #{id}: #{inspect(objective(zone, id))}"
      )

  defp advance(zone, id, n \\ 1), do: assert(:ok = activity(zone, {:advance, @event, id, n}))

  defp move(zone, player, position),
    do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

  defp await_teleport(zone) do
    receive do
      {:teleport_to, %{world_id: _} = location} -> location
    after
      4_000 -> flunk("no teleport; script errors: #{inspect(script_errors(zone), limit: 5)}")
    end
  end

  # Gather at the airlock (the event's first two objectives).
  defp to_the_airlock(zone, player) do
    assert eventually(fn -> public_events(zone)[@event] end, 3_000)
    advance(zone, 4895)
    await_status(zone, 4908, :active)
    move(zone, player, wl(50_278))
    await_status(zone, 4908, :succeeded)
  end

  test "issue 1575: once the group has gathered at the airlock it is taken into the Shade's Medical Bay" do
    zone = efte_zone()
    player = enter(zone, connection(), position: wl(50_210), id: 7_701, health: 100_000_000)
    to_the_airlock(zone, player)

    into = await_teleport(zone)
    assert into.world_id == @world
    {x, y, z} = into.position
    {mx, my, mz} = wl(50_688)

    assert abs(x - mx) < 1.0 and abs(y - my) < 1.0 and abs(z - mz) < 1.0,
           "taken to #{inspect(into.position)}"

    # Where the Medbay Door objective is: 50553 lies within the bay.
    assert :math.sqrt((x - 53.8) ** 2 + (z + 160.9) ** 2) < 100.0
  end

  test "every door unit of the capture stands bound to the door prop it is drawn over" do
    spawned =
      for phase <- 0..30,
          {:spawn, id, {x, y, z}, opts} <- Expedition.phase_actions(@world, phase),
          opts[:entity_type] == 4,
          do: {phase, id, {x, y, z}, opts[:active_prop_id]}

    assert length(spawned) == map_size(@doors)

    for {{phase, id, {x, y, z}}, prop} <- @doors do
      assert Enum.any?(spawned, fn {p, i, {sx, sy, sz}, a} ->
               p == phase and i == id and abs(sx - x) < 0.01 and abs(sy - y) < 0.01 and
                 abs(sz - z) < 0.01 and a == prop
             end),
             "door #{id} of phase #{phase} at #{inspect({x, y, z})} is not bound to #{prop}: #{inspect(spawned)}"
    end
  end

  test "the Medbay Door (phase 4) is created bound to its map prop, shut until its control is repaired" do
    zone = efte_zone()
    player = enter(zone, connection(), position: wl(50_210), id: 7_702, health: 100_000_000)
    to_the_airlock(zone, player)
    advance(zone, 4937)

    assert eventually(
             fn -> creatures_of(zone, 71_322, {0.0, 0.0, 0.0}, 100_000.0) |> length() == 3 end,
             10_000
           )

    advance(zone, 4956, 3)
    await_status(zone, 4957, :active)

    medbay_door = fn -> creatures_of(zone, 71_266, {45.857, -849.874, -163.976}, 1.0) end

    # The repaired control comes with the door, in the same phase: both stand, and the door is shut.
    assert eventually(
             fn ->
               match?([_], medbay_door.()) and
                 creatures_of(zone, 71_323, {0.0, 0.0, 0.0}, 100_000.0) != []
             end,
             10_000
           )

    [shut] = medbay_door.()
    refute Map.get(shut, :door_open), "the Medbay Door is open before its control is repaired"

    create = ServerEntityCreate.from_creature(shut)
    assert create.active_prop_id == 7_059_789
    assert create.entity_type == 4
    refute {12, 2, 4} in create.stats, "the door is created open: #{inspect(create.stats)}"

    advance(zone, 4957)

    assert eventually(fn -> match?([%{door_open: true}], medbay_door.()) end, 10_000),
           "the Medbay Door: #{inspect(medbay_door.())}"

    [open] = medbay_door.()
    create = ServerEntityCreate.from_creature(open)
    assert {12, 2, 4} in create.stats, "the door is not open: #{inspect(create.stats)}"
  end
end
