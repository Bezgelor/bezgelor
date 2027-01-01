defmodule BezgelorWorld.Zone.MorekLairOutTest do
  @moduledoc """
  Report 1809 (1.1.4, target 17855): "The portal to leave Morek Throg's Lair does not work."

  Morek Throg's Lair Out (17855, InstancePortal row 6, a walk-in portal on WorldLocation2 28425) took a trigger
  1.5 m round its centre (designed, 1866911d1, in 1.1.4). The production log since 1.1.4 (12-07 10:00 to 12-08)
  has six players at the way out: three used it (steps 1.0 m and 0.3 m from the centre), three walked through
  2.6, 3.4 and 3.6 m from the centre (`[Portal] ... passes portal 17855 ...`) and never used it; report 1809 was
  filed two minutes after the reporter's two passes at 3.6 m. The size the portal is drawn at (display 23695,
  Instance_Vortex_BLU.m3) is not in the client data.

  These tests replay those steps as the log gives them. The way in (14032) kept its 1.5 m until report 2690
  (1.2.3, "portal to Morek Throg's Lair", The Final Showdown 3930): that player stood 2.8 m from its centre, on
  the portal as it is drawn, and it did nothing. It is the same model as the way out, and takes the same 4.0 m.

  GitHub #953: the lair has a second portal that looks the same, the Throg Flavor Portal (47880), 25 m before the way
  out. Players walked into that one and nothing happened. It leads out now, too.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @lair_in 14_032
  @lair_out 17_855
  @lair_out_at {3777.5, -1130.8, -4176.0}
  @lair_in_at {3766.905, -1080.987, -3971.733}

  # Production [Portal] passes of 17855 that were not used (12-07, build 65fc42def): {from, to}, flat distance.
  # 3.6 m (twice): report 1809's reporter, two minutes before the report.
  @passes [
    {{3776.3, -1130.6, -4172.6}, {3777.7, -1130.1, -4172.2}},
    {{3778.1, -1130.0, -4172.3}, {3776.7, -1130.5, -4172.4}},
    # 3.4 m
    {{3776.0, -1130.8, -4172.9}, {3777.2, -1130.3, -4172.5}},
    # 2.6 m
    {{3778.1, -1130.7, -4178.6}, {3776.5, -1130.6, -4178.5}}
  ]

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp lair(id, at) do
    zone = start_zone(world_id: 51, instance_id: 870_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 15], health: 1_000_000)

    collect_packets(200)
    {zone, guid}
  end

  defp unit(zone, creature_id, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, at, 3.0)
    guid
  end

  # The player stands a few metres short of the step (the first move after an entry only arms the pads), then
  # takes the logged step.
  defp replay(zone, guid, {{fx, fy, fz} = from, to}) do
    Instance.player_moved(zone, guid, {fx - 3.0 * sign(elem(to, 0) - fx), fy, fz}, nil)
    Instance.player_moved(zone, guid, from, nil)
    Instance.player_moved(zone, guid, to, nil)
    _ = Instance.info(zone)
  end

  defp sign(d) when d < 0, do: -1.0
  defp sign(_), do: 1.0

  for {{from, to}, n} <- Enum.with_index(@passes) do
    @pass {from, to}
    test "report 1809: the logged pass #{n + 1} through the way out uses it", %{id: id} do
      {{fx, fy, fz}, _} = @pass
      {zone, guid} = lair(id, {fx - 8.0, fy, fz})
      portal = unit(zone, @lair_out, @lair_out_at)

      replay(zone, guid, @pass)
      assert_receive {:connection_message, {:use_portal, ^portal}}, 3_000
    end
  end

  test "control: walking by the way out 6 m from its centre does not use it", %{id: id} do
    {x, y, z} = @lair_out_at
    {zone, guid} = lair(id, {x - 8.0, y, z + 6.0})
    _portal = unit(zone, @lair_out, @lair_out_at)

    replay(zone, guid, {{x - 1.0, y, z + 6.0}, {x + 1.0, y, z + 6.0}})
    refute_receive {:connection_message, {:use_portal, _}}, 500
  end

  # The arrival in the lair (WorldLocation2 28399), and where one of the reports was made: on the floor under the nearer portal.
  @arrival {3729.3, -1130.2, -4177.6}
  @reported {3751.8, -1130.6, -4174.9}
  @nearer_portal 47_880

  test "#953: the nearer of the lair's two portals leads out as well", %{id: id} do
    {zone, guid} = lair(id, @arrival)
    way_out = unit(zone, @lair_out, @lair_out_at)
    {x, y, z} = @reported
    assert [_] = creatures_of(zone, @nearer_portal, {x, y + 8.0, z}, 3.0)

    # Halfway there nothing happens, and the player is not taken back out on arriving.
    Instance.player_moved(zone, guid, {3729.5, -1130.2, -4177.5}, nil)
    Instance.player_moved(zone, guid, {3741.0, -1130.4, -4176.0}, nil)
    refute_receive {:connection_message, {:use_portal, _}}, 300

    Instance.player_moved(zone, guid, @reported, nil)
    assert_receive {:connection_message, {:use_portal, ^way_out}}, 3_000
  end

  # The portal shows only for a player of The Final Showdown (its visibility prerequisite 7976).
  defp final_showdown(id),
    do:
      MemoryStore.save_quest(id, %{
        id: 3930,
        state: 1,
        flags: 2,
        objectives: [1, 1, 0, 0],
        reset: nil
      })

  test "report 2690: a player who stands 2.8 m from the centre of the way in uses it", %{id: id} do
    final_showdown(id)
    {x, y, z} = @lair_in_at
    {zone, guid} = lair(id, {x - 10.0, y, z})
    portal = unit(zone, @lair_in, @lair_in_at)

    for dx <- [10.0, 8.0, 6.5, 2.8],
        do: Instance.player_moved(zone, guid, {x - dx, y, z}, nil)

    assert_receive {:connection_message, {:use_portal, ^portal}}, 3_000
  end

  test "control: walking by the way in 6 m from its centre does not use it", %{id: id} do
    final_showdown(id)
    {x, y, z} = @lair_in_at
    {zone, guid} = lair(id, {x - 8.0, y, z + 6.0})
    _portal = unit(zone, @lair_in, @lair_in_at)

    replay(zone, guid, {{x - 1.0, y, z + 6.0}, {x + 1.0, y, z + 6.0}})
    refute_receive {:connection_message, {:use_portal, _}}, 500
  end

  test "the way out lands clear of the way in's trigger, so it does not send the player back" do
    {:ok, l} = BezgelorData.Store.get_world_location(13_038)
    {x, _, z} = @lair_in_at

    assert :math.sqrt((l.position0 - x) ** 2 + (l.position2 - z) ** 2) >
             PortalPads.radius_of(@lair_in) + 6.0
  end
end
