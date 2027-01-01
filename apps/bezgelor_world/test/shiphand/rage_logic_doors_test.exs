defmodule BezgelorWorld.Shiphand.RageLogicDoorsTest do
  @moduledoc """
  Issue 1251: in Rage Logic (world 1627) "doors in the expedition do not open", on the bridge of the Positron.
  Report 1903 was filed at (1128.3, 22.0, -1791.0), 2.8 m from the bridge's door.

  Map/ShiphandRageLogic places seven PRP_Shiphand_Door_000 props: six on the Positron, between the bridge (the
  start, WorldLocation2 24958) and the speeder bay of objective 781 (WorldLocation2 24890), the bridge's own door
  1351900 among them, and one on the asteroid, 2617564, 10.8 m from the anchor 36417 of objective 786, the way into
  the Ragebot factory. The client keeps a door prop shut until a door unit bound to it (ActivePropId) says open, and
  the instance spawned none. The mission has no door Creature2 of its own; Creature2 22494 (Infestation's "Shiphand
  Door", CreationTypeEnum 4, display 24764, the prop's model, with no animation prerequisite) stands in.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{RageLogic, RageLogicSpeeders}
  alias BezgelorWorld.Zone.Instance

  @door 22_494
  @doors [
    {1_351_900, {1129.9, 22.54, -1788.82}},
    {1_350_561, {1151.69, 6.24, -1788.78}},
    {1_351_896, {1168.19, 22.54, -1788.74}},
    {1_351_895, {1247.78, 12.11, -1836.85}},
    {1_350_551, {1247.78, 12.11, -1740.14}},
    {1_350_565, {1321.56, 22.25, -1889.97}},
    {2_617_564, {207.06, -756.1, -114.55}},
    # The Positron's layout (STR_ShipHands_006, placed as 1350125) has door props of its own: (prop << 32) | placement.
    {13 * 4_294_967_296 + 1_350_125, {1247.7, 11.77, -1704.03}},
    {14 * 4_294_967_296 + 1_350_125, {1151.53, 6.84, -1788.71}},
    {15 * 4_294_967_296 + 1_350_125, {1321.56, 21.91, -1889.96}}
  ]

  # In the ship's hull (the speeders' hatch and two more): open, a player walks out into space through them. The others on the
  # ship open as a player comes near.
  @hull [1_350_561, 1_350_565] ++ for(prop <- 13..15, do: prop * 4_294_967_296 + 1_350_125)

  defp rage_logic(more \\ []) do
    start_zone(
      world_id: 1627,
      instance_id: 895_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, RageLogic, nil}, {:public_event, [214], RageLogic.Event, nil}] ++ more
    )
  end

  test "issue 1251: each door of the map stands bound to its prop, a door, shut" do
    zone = rage_logic()

    for {prop, at} <- @doors do
      # (two of the layout's doors stand within 0.7 m of the map's: the one nearest the prop is its unit)
      assert [door | _] =
               creatures_of(zone, @door, at, 1.0) |> Enum.sort_by(&dist(&1.entity.position, at)),
             "no door on prop #{prop}"

      create = ServerEntityCreate.from_creature(door)
      assert create.active_prop_id == prop
      assert create.entity_type == 4

      refute {12, 2, 4} in create.stats,
             "the door on #{prop}: #{inspect(create.stats)}"
    end
  end

  defp dist({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)

  test "a door inside the ship opens 15 m before a player gets to it, and only that one; the hull's stay shut" do
    zone = rage_logic([{:map, :all, RageLogicSpeeders, nil}])
    player = enter_sturdy(zone, connection(), position: {1102.6, 19.0, -1806.1}, id: 7_702)
    Process.sleep(700)
    assert open_doors(zone) == []

    Instance.player_moved(zone, player, {1113.0, 22.0, -1790.0}, {0.0, 0.0, 0.0})
    Process.sleep(700)
    assert open_doors(zone) == []

    for {prop, n} <- Enum.with_index([1_351_900, 1_351_896, 1_351_895, 1_350_551], 1) do
      {_, {x, y, z}} = List.keyfind(@doors, prop, 0)
      Instance.player_moved(zone, player, {x - 14.0, y, z + 1.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> prop in open_doors(zone) end, 2_000), "the door on #{prop}"
      assert length(open_doors(zone)) == n
    end

    # Gone on, the doors behind stay open; before the hatch and the ways out nothing opens.
    for {prop, {x, y, z}} <- @doors, prop in @hull do
      Instance.player_moved(zone, player, {x + 3.0, y, z}, {0.0, 0.0, 0.0})
      Process.sleep(400)
    end

    assert Enum.filter(open_doors(zone), &(&1 in @hull)) == []
  end

  defp open_doors(zone) do
    for door <- creatures_of(zone, @door, {1200.0, 10.0, -1790.0}, 100_000.0),
        create = ServerEntityCreate.from_creature(door),
        {12, 2, 4} in create.stats,
        do: create.active_prop_id
  end

  test "the factory's door opens when the group may go in, not before" do
    zone = rage_logic([{:map, :all, RageLogicSpeeders, nil}])
    player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_703)
    assert eventually(fn -> event(zone, 213) end, 3_000)
    advance(zone, 213, 781)
    await_status(zone, 214, 783, :active)
    advance(zone, 214, 783, 50)
    advance(zone, 214, 784, 3)
    await_status(zone, 214, 786, :active)
    # (at the edge of the ring, not in it)
    move(zone, player, {240.0, -759.0, -106.0})
    Process.sleep(600)
    assert open_doors(zone) == []
    move(zone, player, wl(36_417))
    await_status(zone, 214, 786, :succeeded)
    assert eventually(fn -> open_doors(zone) == [2_617_564] end, 1_000)
    assert script_errors(zone) == []
  end

  test "the speeders stand in a row across the bay, two of each kind" do
    zone = rage_logic()

    for {id, places} <- [{32_249, [-1796, -1788]}, {43_809, [-1804, -1780]}, {43_810, [-1813, -1770]}] do
      found = for c <- creatures_of(zone, id, {1251.0, 9.0, -1791.0}, 40.0), do: round(elem(c.entity.position, 2))
      assert Enum.sort(found) == places
      # Forward is (-sin yaw, -cos yaw): towards the hatch, down the x axis.
      for c <- creatures_of(zone, id, {1251.0, 9.0, -1791.0}, 40.0), do: assert(:math.sin(elem(c.entity.rotation, 0)) > 0.9)
    end
  end
end
