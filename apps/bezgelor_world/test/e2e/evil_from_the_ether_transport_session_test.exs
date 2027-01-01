defmodule BezgelorWorld.E2E.EvilFromTheEtherTransportSessionTest do
  @moduledoc """
  "Expedition: Evil from the Ether!" from Whitevale to the Skyrunner over the wire, for both factions (GitHub #4904).
  Captain Weir (Creature2 75216) gives it beside a transport (70993, InstancePortal 228): the Exiles' 10112 at Thermock
  Hold, where the capture has both units, and the Dominion's 10113 at Palerock Post, where its step's marker
  (WorldLocation2 50668) and the map's own ladder (prop 7221993) are and where nothing stood.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @whitevale 51
  @expedition 3404
  @transport 70_993
  @weir 75_216
  # Captain Weir aboard the Skyrunner, who takes both quests in, and his place (WorldLocation2 50279).
  @weir_aboard 70_999
  @aboard {-422.14, -844.95, 122.08}

  # The faction, its quest, its zone of Whitevale, the transport, Captain Weir beside it, the step's marker and the prop
  # of the client's map the transport is bound to.
  @exile %{
    faction: 167,
    quest: 10_112,
    zone: 240,
    transport: {4616.816, -952.04, -578.714},
    weir: {4614.089, -951.181, -586.638},
    marker: 50_666,
    prop: 7_221_995
  }
  @dominion %{
    faction: 166,
    quest: 10_113,
    zone: 1151,
    transport: {2029.357, -969.716, -911.402},
    weir: {2035.246, -969.625, -905.439},
    marker: 50_668,
    prop: 7_221_993
  }

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_ether_transport_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_ether_transport_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_ether_transport_listener)}
  end

  setup do
    on_exit(fn ->
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      InstanceSupervisor.stop_instance(@whitevale, 1)
    end)

    # The continent loads its spawns before it serves the first entry (longer than the entry's wait, cold).
    pid =
      case InstanceSupervisor.start_instance(@whitevale, 1, %{id: @whitevale, name: "Whitevale"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 120_000)
    :ok
  end

  for {side, name, route} <- [
        {"Exile", "Etherexile", :exile},
        {"Dominion", "Etherdominion", :dominion}
      ] do
    test "#{side}: a transport and Captain Weir stand at the marker of the quest's step" do
      route = route(unquote(route))
      {:ok, l} = BezgelorData.Store.get_world_location(route.marker)
      marker = {l.position0, l.position1, l.position2}
      units = Instance.creatures_in_range({@whitevale, 1}, marker, 20.0, false)

      assert [transport] = Enum.filter(units, &(&1.entity.creature_id == @transport))
      assert distance(transport.entity.position, route.transport) < 0.1
      assert transport.spawn_def.active_prop_id == route.prop

      assert [weir] = Enum.filter(units, &(&1.entity.creature_id == @weir))
      assert distance(weir.entity.position, route.weir) < 0.1
      assert distance(weir.entity.position, marker) < l.radius
    end

    test "#{side}: the quest from Captain Weir in Whitevale to Captain Weir aboard the Skyrunner",
         ctx do
      %{quest: quest, weir: {x, y, z}, transport: {tx, ty, tz}} = route = route(unquote(route))
      at = {@whitevale, route.zone, {x + 2.0, y, z}}
      p = GroupRun.player(unquote(name), 1, 1, 23, route.faction, at: at)
      MemoryStore.reset(p.character.id)
      on_exit(fn -> MemoryStore.reset(p.character.id) end)
      client = GroupRun.enter(ctx.port, p)

      client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(quest))
      {client, state} = TestClient.expect(client, :server_quest_state_change)
      assert Wire.quest_state(state) == {quest, 1}

      client = walk(client, {x + 2.0, y, z}, {tx + 2.0, ty, tz})
      client = click(client, route.transport)
      {client, @expedition} = GroupRun.change_world(client)

      {client, state} =
        TestClient.expect(GroupRun.loaded_keeping(client), :server_quest_state_change)

      assert Wire.quest_state(state) == {quest, 2}

      [%{key: instance}] = Enum.filter(Instances.list(), &(&1.world_id == @expedition))
      {:ok, me} = Instance.get_entity(instance, EntityId.player(p.character.id))
      client = walk(client, me.position, @aboard)
      near = Instance.creatures_in_range(instance, @aboard, 5.0, false)
      assert Enum.any?(near, &(&1.entity.creature_id == @weir_aboard))
      client = TestClient.send_packet(client, :client_quest_complete, Wire.quest_complete(quest))
      {client, state} = TestClient.expect(client, :server_quest_state_change)
      assert Wire.quest_state(state) == {quest, 3}
      TestClient.close(client)
    end

    test "#{side}: with no stored place the way out leads to the faction's own transport" do
      route = route(unquote(route))
      way_out = Instances.default_return(@expedition, %{faction_id: route.faction})
      assert way_out.world_id == @whitevale
      assert distance(way_out.position, route.transport) < 0.1
    end
  end

  # Press the transport at `position`, as the client does for an instance portal.
  defp click(client, position) do
    [unit] =
      {@whitevale, 1}
      |> Instance.creatures_in_range(position, 5.0, false)
      |> Enum.filter(&(&1.entity.creature_id == @transport))

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit.entity.guid)
      |> PacketWriter.write_bits(Instances.interaction_type(), 7)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  # From one place to another in steps a running player makes.
  defp walk(client, {ax, ay, az}, {bx, by, bz}) do
    steps = max(1, ceil(distance({ax, ay, az}, {bx, by, bz}) / 3.0))

    Enum.reduce(1..steps, client, fn i, c ->
      f = i / steps
      GroupRun.move(c, {ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f})
    end)
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp route(:exile), do: @exile
  defp route(:dominion), do: @dominion
end
