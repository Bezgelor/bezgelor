defmodule BezgelorWorld.Zone.DruseraInstanceExitsTest do
  @moduledoc """
  The Hidden Dark (world 2352, "Darkness Revealed", 9084 and 9085) could be left only with a chat command (#2527).
  It has the client's own Exit Rift (Creature2 51118), clicked and then confirmed, which runs
  `Instances.exit_instance/2`. Where it stands is designed (docs/design/designed-values.md, "The way out of The
  Hidden Dark"). The exits of the other two Drusera instances are in exo_lab_prime_exit_test.exs.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances, as: Data
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{ClientGate, Instances}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.PortalPads

  @rift 51_118
  # "Enter Portal - Drusera Instances": the rift's activate spell
  @enter_portal 70_176

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp arrival(world), do: Data.start(Data.for_world(world), nil).position

  defp micro(world) do
    start_zone(
      world_id: world,
      instance_id: 870_000 + System.unique_integer([:positive]),
      instance: %{kind: :micro, owner: nil, difficulty: 0, defeated: []}
    )
  end

  defp arrive(zone, id, position) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 39, faction_id: 166],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  # The player walks the straight line `from` -> `to`, about a metre a step.
  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to)), 1)

    for i <- 1..steps, f = i / steps do
      at = {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f}
      Instance.player_moved(zone, guid, at, nil)
      _ = Instance.info(zone)
    end
  end

  test "the instance data is valid" do
    assert Data.validate(Data.for_world(2352)) == []
  end

  test "The Hidden Dark's Exit Rift is clicked and leads out" do
    assert {:ok, %{direction: :exit}} = Instances.portal(@rift)
    assert PortalPads.clickable_portal?(@rift)
    refute PortalPads.walk_in?(@rift)
  end

  test "the rift stands where players arrive; clicked, then confirmed, it takes them out", %{
    id: id
  } do
    zone = micro(2352)
    start = arrival(2352)
    guid = arrive(zone, id, start)

    assert [%{entity: %{guid: unit, position: {x, y, z} = at}} = rift] =
             creatures_of(zone, @rift, start, 30.0)

    # A player who stands inside a portal cannot click it: nobody arrives there.
    assert distance(at, start) > 6.0

    walk(zone, guid, start, {x - 3.0, y, z})
    refute_received {:connection_message, {:use_portal, _}}

    collect_packets(100)
    ClientGate.assert_offered(zone, guid, rift)
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    # The activate spell asks first ("Enter the Portal?"); the yes of the client's window.
    assert_receive {:sent, :server_spell_start, packet, _}, 2_000
    assert {cast_id, @enter_portal} = cast_of(packet)
    refute_received {:connection_message, {:use_portal, _}}
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    assert_receive {:connection_message, {:use_portal, ^unit}}, 5_000
    assert script_errors(zone) == []
  end

  # ServerSpellStart: the cast id (32 bits) and the Spell4 id (18).
  defp cast_of(packet) do
    r = PacketReader.new(packet)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    {cast_id, spell4_id}
  end
end
