defmodule BezgelorWorld.E2E.ExpeditionShuttleSessionTest do
  @moduledoc """
  "Expedition: Into Deep Space" over the wire, for both factions (GitHub #361): the Expedition Shuttle in Wilderrun
  (world 22; Creature2 48856 in the Exiles' Fool's Hope, 48857 in the Dominion's Fort Vigilance, InstancePortals 67 and
  68, type 1: no game mode dialog) takes a character into Deep Space Exploration (world 2188), and the arrival counts the
  quest's only step (8874 for the Exiles, 8875 for the Dominion: EnterZone 2624, the Galactic Observer). Both shuttles are
  in the captured spawns; the instance data named no entrance, so the server refused the press.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @olyssia 22
  @deep_space 2188
  @galactic_observer 2624

  # faction, the shuttle, the quest, its zone, the marker of the quest's step (WorldLocation2)
  @exile {167, 48_856, 8874, 1403, 39_093}
  @dominion {166, 48_857, 8875, 1404, 39_092}

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_expedition_shuttle_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_expedition_shuttle_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_expedition_shuttle_listener)}
  end

  # The continent loads its spawns before it serves the first entry (longer than the entry's wait, cold).
  defp start_olyssia do
    on_exit(fn ->
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      InstanceSupervisor.stop_instance(@olyssia, 1)
    end)

    pid =
      case InstanceSupervisor.start_instance(@olyssia, 1, %{id: @olyssia, name: "Olyssia"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 300_000)
    :ok
  end

  for {side, name, route} <- [
        {"Exile", "Deepexile", :exile},
        {"Dominion", "Deepdominion", :dominion}
      ] do
    test "#{side}: the shuttle on the step's marker leads to the Galactic Observer and the quest's step counts",
         ctx do
      start_olyssia()
      {_faction, shuttle, quest, _zone, marker} = route = route(unquote(route))
      p = beside(unquote(name), 31, route)
      client = GroupRun.enter(ctx.port, p)
      assert progress(p, quest) == 0

      {client, at} = click(client, shuttle, location(marker))
      assert distance(at, location(marker)) < 1.0
      {client, world} = GroupRun.change_world(client)
      assert world == @deep_space
      client = GroupRun.loaded(client)

      assert eventually(fn -> progress(p, quest) == 1 end),
             "quest #{quest}: #{inspect(progress(p, quest))}"

      TestClient.close(client)
    end

    test "#{side}: a level 30 character is refused", ctx do
      start_olyssia()
      {_faction, shuttle, _quest, _zone, marker} = route = route(unquote(route))
      client = GroupRun.enter(ctx.port, beside(unquote(name) <> "low", 30, route))
      {client, _} = click(client, shuttle, location(marker))
      {client, <<code, _::binary>>} = TestClient.expect(client, :server_generic_error, 15_000)
      assert code == Instances.error_code(:wrong_level)
      refute Enum.any?(Instances.list(), &(&1.world_id == @deep_space))
      TestClient.close(client)
    end

    test "#{side}: with no stored place the way out leads to the faction's own shuttle" do
      {faction, _shuttle, _quest, _zone, marker} = route(unquote(route))
      back = Instances.default_return(@deep_space, %{faction_id: faction})
      assert back.world_id == @olyssia
      assert distance(back.position, location(marker)) < 1.0
    end

    test "#{side}: the quest's only step is to enter the Galactic Observer, and its shuttle is a door into that world" do
      {_faction, shuttle, quest, _zone, marker} = route(unquote(route))
      {:ok, row} = Store.get_quest(quest)
      {:ok, step} = Store.get_quest_objective(row.objective0)
      assert row.objective01 in [0, nil]
      assert step.data == @galactic_observer
      assert step.worldLocationsIdIndicator00 == marker

      assert {:ok, %{direction: :enter, type: 1, world_id: @deep_space, levels: {31, _}}} =
               Instances.portal(shuttle)
    end
  end

  # A character two metres from its faction's shuttle, holding the quest.
  defp beside(name, level, {faction, _shuttle, quest, zone, marker}) do
    {x, y, z} = location(marker)
    p = GroupRun.player(name, 1, 1, level, faction, at: {@olyssia, zone, {x + 2.0, y, z}})
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)

    :ok =
      MemoryStore.save_quest(p.character.id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [0],
        reset: nil
      })

    p
  end

  defp progress(p, quest) do
    case Enum.find(MemoryStore.load(p.character.id), &(&1.id == quest)) do
      %{objectives: [n | _]} -> n
      _ -> nil
    end
  end

  # Press the unit of `creature_id` near `position`, as the client does for an instance portal.
  defp click(client, creature_id, position) do
    unit =
      eventually(fn ->
        {@olyssia, 1}
        |> Instance.creatures_in_range(position, 10.0, false)
        |> Enum.find(&(&1.entity.creature_id == creature_id))
      end)

    assert unit, "unit #{creature_id} is not standing at #{inspect(position)}"

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit.entity.guid)
      |> PacketWriter.write_bits(Instances.interaction_type(), 7)
      |> PacketWriter.to_binary()

    {TestClient.send_packet(client, :client_entity_interact, payload), unit.entity.position}
  end

  defp eventually(fun) do
    Enum.find_value(1..100, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(100) && nil
      end
    end)
  end

  defp location(id) do
    {:ok, wl} = Store.get(:world_locations, id)
    {wl.position0, wl.position1, wl.position2}
  end

  # On the ground plan: the markers stand about 1.8 m over the shuttles.
  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp route(:exile), do: @exile
  defp route(:dominion), do: @dominion
end
