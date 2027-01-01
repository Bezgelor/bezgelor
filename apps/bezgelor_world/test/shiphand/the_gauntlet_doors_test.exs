defmodule BezgelorWorld.Shiphand.TheGauntletDoorsTest do
  @moduledoc """
  Issue 2720: in The Gauntlet (world 2183) nobody could leave the first room, the Suspicious Shuttle. Report 3266
  stood at (537.9, 0.2, -507.4), in the room, 9 m from the door to the airlock where objective 1818 gathers the
  group (WorldLocation2 38909, x 523).

  Map/ShiphandGauntlet places the shuttle's layout (prop 3020032) with a pair of PRP_Shiphand_Door_Airlock_000 at
  x 529, between the room and the airlock, and the arena ship's (prop 3020035) with nineteen
  PRP_Fence_ProtostarSpaceGeneric_011, five of them shut across the way from arena to arena. The client keeps a door
  prop shut until a door unit bound to it (ActivePropId, (prop << 32) | placement) says open, and the instance
  spawned none.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.TheGauntlet

  @airlock_door 22_494
  @gate 48_512
  @shuttle 3_020_032
  @arena 3_020_035

  @airlock [{433, {529.1, 0.02, -507.98}}, {489, {529.13, 0.01, -507.8}}]
  # The gates across the way: the Proving Ground, the Swarm Pit (in and out), Faction Friction, the Main Event.
  @way [
    {8862, {-1007.3, 2.67, 1118.49}},
    {7697, {-1007.32, 2.67, 1081.66}},
    {7694, {-1006.82, 0.0, 1046.1}},
    {7261, {-1030.78, 0.0, 967.38}},
    {6961, {-1007.35, 0.48, 925.03}}
  ]

  defp gauntlet do
    start_zone(
      world_id: 2183,
      instance_id: 896_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}},
      scripts: [{:map, :all, TheGauntlet, nil}, {:public_event, [446], TheGauntlet.Event, nil}]
    )
  end

  defp prop(uid, placement), do: uid * 4_294_967_296 + placement

  # The door unit as a client is told of it: a door (entity type 4), bound to the prop, StandState 4 (open).
  defp assert_open_door(zone, creature_id, prop, at) do
    creates =
      zone |> creatures_of(creature_id, at, 0.5) |> Enum.map(&ServerEntityCreate.from_creature/1)

    assert create = Enum.find(creates, &(&1.active_prop_id == prop)), "no door on prop #{prop}"
    assert create.entity_type == 4
    assert {12, 2, 4} in create.stats, "the door on #{prop} is not open: #{inspect(create.stats)}"
  end

  test "issue 2720: the shuttle's door to the airlock stands open when the group arrives" do
    zone = gauntlet()
    for {uid, at} <- @airlock, do: assert_open_door(zone, @airlock_door, prop(uid, @shuttle), at)

    # The airlock's outer door, 8 m further, leads nowhere: no unit opens it.
    assert creatures_of(zone, @airlock_door, {520.6, 0.0, -508.0}, 2.0) == []
    assert script_errors(zone) == []
  end

  test "issue 2720: the gates between the arenas stand open, every one bound to its own prop" do
    zone = gauntlet()
    for {uid, at} <- @way, do: assert_open_door(zone, @gate, prop(uid, @arena), at)

    gates =
      for g <- creatures_of(zone, @gate, {-1007.0, 0.0, 1000.0}, 500.0),
          do: ServerEntityCreate.from_creature(g)

    assert length(gates) == 19
    assert gates |> Enum.map(& &1.active_prop_id) |> Enum.uniq() |> length() == 19
    assert Enum.all?(gates, &({12, 2, 4} in &1.stats))
    assert script_errors(zone) == []
  end
end
