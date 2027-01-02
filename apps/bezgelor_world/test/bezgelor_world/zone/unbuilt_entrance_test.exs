defmodule BezgelorWorld.Zone.UnbuiltEntranceTest do
  @moduledoc """
  The entrance of an adventure the server does not have (issue 1619).

  "Simulation Entrance" (Creature2 53446) stands in Illium. Its InstancePortal, 99, is "Riot in the Void", a
  Dominion adventure from level 15 that no instance data describes. The client offers no press for a portal of its
  type (0), so an entrance like it is walked into (`BezgelorWorld.Zone.PortalPads`), and walking into this one did
  nothing at all. It now gives the client's "instance not found" and says in the System channel that the adventure
  is not available yet.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerGenericError
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @illium 22
  @riot 53_446
  @riot_at {-2746.4, -952.6, -1193.1}
  # "Transport to Star-Comm Basin": a ship with no destination, its portal row of type 1 and without a name.
  @star_comm 70_678
  @star_comm_at {-3560.9, -878.1, -833.6}
  # The Exile counterpart's entrance in Galeras, "The Hycrest Insurrection".
  @hycrest 53_117

  defp bytes(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end

  defp not_found, do: bytes(%ServerGenericError{error: Instances.error_code(:instance_not_found)})

  defp unit(zone, creature_id, at) do
    assert [unit | _] = creatures_of(zone, creature_id, at, 10.0)
    unit
  end

  defp walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  # What the player's connection does with `{:use_portal, unit}` or a press, standing at the unit.
  defp use_portal({world, instance} = zone, creature_id, at, level) do
    unit = unit(zone, creature_id, at)

    session = %{
      character_name: "Walker",
      character: %{level: level, faction_id: 166},
      entity: %{position: unit.entity.position},
      world_id: world,
      zone_id: world,
      instance_id: instance
    }

    Instances.portal_interact(%{session_data: session}, unit.entity.guid)
  end

  test "the entrance in Illium, walked into, says that Riot in the Void is not available yet" do
    refute PortalPads.clickable_portal?(@riot)

    zone =
      start_zone(world_id: @illium, instance_id: 820_000 + System.unique_integer([:positive]))

    {x, y, z} = @riot_at

    guid =
      enter(zone, connection(),
        position: {x, y, z + 12.0},
        character: [level: 15, faction_id: 166]
      )

    collect_packets(200)
    entrance = unit(zone, @riot, @riot_at).entity.guid

    walk(zone, guid, [{x, y, z + 12.0}, {x, y, z + 9.0}])
    refute_receive {:connection_message, {:use_portal, _}}, 300
    walk(zone, guid, [{x, y, z}])
    assert_receive {:connection_message, {:use_portal, ^entrance}}, 3_000

    # Standing in it says nothing more.
    walk(zone, guid, [{x, y, z + 0.1}, {x, y, z}])
    refute_receive {:connection_message, {:use_portal, _}}, 300

    line = bytes(ServerChat.system("Riot in the Void is not available on this server yet."))

    # Below the adventure's level too: "wrong level" would send the player off to come back for nothing.
    for level <- [14, 15, 50] do
      {packets, state} = use_portal(zone, @riot, @riot_at, level)
      assert packets == [not_found(), line]
      refute state.session_data[:instance_portal]
      refute state.session_data[:pending_teleport]
    end

    # Control: a ship without a destination, which the client offers a press for, keeps the plain refusal.
    assert {[refused], _} = use_portal(zone, @star_comm, @star_comm_at, 50)
    assert refused == not_found()
  end

  test "control: the entrance of an adventure the server has still leads there" do
    assert {:ok, %{direction: :enter, world_id: 1149}} = Instances.portal(@hycrest)
  end
end
