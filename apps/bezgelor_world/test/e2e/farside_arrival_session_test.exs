defmodule BezgelorWorld.E2E.FarsideArrivalSessionTest do
  @moduledoc """
  An arrival on Farside (world 1421, no zone map on the server) over the wire, for a character whose zone the server
  does not know (0: a teleport to coordinates, or a character saved before its zone was known) or has wrong (the zone
  a character died in, after a wake elsewhere). The client names its zone in ClientEnteredWorld and sends no
  ClientZoneChange, so the zone is entered from there: the auras of the place, the space helmet (Spell4 34329) and the
  low gravity (32477), come with the entry.

  Issue 3376: a player who arrived at Touchdown Site Bravo (WorldZone 1491) had neither until they walked into
  Bio-Dome 3 and out again.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{ClientMessages, PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Services, TestClient}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @farside 1421
  @touchdown_site_bravo 1491
  @sovereigns_landing 1490
  @place {4424.0, -707.5, -5577.0}
  # In a Bio-Dome: a WorldLocation2 of zone 2037 (30445), under a roof with air.
  @bio_dome 2037
  @dome_place {1114.1, -965.8, -1543.7}
  @helmet 34_329
  @gravity 32_477

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_farside_arrival_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_farside_arrival_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_farside_arrival_listener)}
  end

  setup do
    on_exit(fn -> InstanceSupervisor.stop_instance(@farside, 1) end)

    # Farside loads its spawns before it serves the first entry (longer than the entry's wait, cold).
    pid =
      case InstanceSupervisor.start_instance(@farside, 1, %{id: @farside, name: "Farside"}) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    :sys.get_state(pid, 120_000)
    :ok
  end

  for {name, zone, what} <- [
        {"Farnozone", 0, "no zone"},
        {"Farstale", @sovereigns_landing, "the zone of another place"}
      ] do
    test "a character with #{what} has the helmet and the low gravity on arrival", ctx do
      p = GroupRun.player(unquote(name), 1, 1, 29, 167, at: {@farside, unquote(zone), @place})
      client = arrive(ctx.port, p, @touchdown_site_bravo)

      assert eventually(fn -> auras(p) == [@gravity, @helmet] end), "auras: #{inspect(auras(p))}"
      assert zone_id(p) == @touchdown_site_bravo

      # What the client sends after a teleport within the world. Nothing comes twice.
      report =
        PacketWriter.new()
        |> PacketWriter.write_bits(@touchdown_site_bravo, 15)
        |> PacketWriter.write_bits(@touchdown_site_bravo, 15)
        |> PacketWriter.to_binary()

      client = TestClient.send_packet(client, :client_zone_change, report)
      {client, _} = TestClient.collect(client, 500)
      assert auras(p) == [@gravity, @helmet]
      TestClient.close(client)
    end
  end

  # Issue 3754: `/stuck` and a recall name the zone of the place, and the client's report of it is no change then.
  test "a teleport within Farside to a named place enters its zone, both ways", ctx do
    p = GroupRun.player("Farinside", 1, 1, 29, 167, at: {@farside, @bio_dome, @dome_place})
    client = arrive(ctx.port, p, @bio_dome)
    assert eventually(fn -> zone_id(p) == @bio_dome end)
    assert auras(p) == []

    client = teleport(client, p, @touchdown_site_bravo, @place)
    assert eventually(fn -> auras(p) == [@gravity, @helmet] end), "auras: #{inspect(auras(p))}"

    client = teleport(client, p, @bio_dome, @dome_place)
    assert eventually(fn -> auras(p) == [] end), "auras: #{inspect(auras(p))}"
    TestClient.close(client)
  end

  # The save that is due as the player is moved must not put the zone they left beside the new place.
  test "the periodic save due at the teleport stores the zone of the new place", ctx do
    p = GroupRun.player("Farsaved", 1, 1, 29, 167, at: {@farside, @bio_dome, @dome_place})
    client = arrive(ctx.port, p, @bio_dome)
    assert eventually(fn -> zone_id(p) == @bio_dome end)

    :ok =
      Services.run(p.character.id, fn state ->
        due =
          System.monotonic_time(:millisecond) - 2 * BezgelorProtocol.PositionSave.interval_ms()

        {:ok, [], put_in(state.session_data[:last_position_save], due)}
      end)

    # (level with the place left, so the arrival is not taken for a fall)
    {x, y, z} = @dome_place
    client = teleport(client, p, @touchdown_site_bravo, {x + 20.0, y, z})
    :ok = BezgelorDb.WriteBehind.flush(p.character.id)
    saved = BezgelorDb.Characters.get_character(p.character.id)
    assert {saved.location_x, saved.world_zone_id} == {x + 20.0, @touchdown_site_bravo}
    TestClient.close(client)
  end

  # A teleport within the world, and what the client answers: the control taken, and the zone it is in.
  defp teleport(client, p, zone, place) do
    location = %{world_id: @farside, zone_id: zone, position: place}

    :ok =
      Services.run(p.character.id, fn state ->
        {:ok, packets, state} = BezgelorProtocol.Teleport.teleport_to(state, location)
        {:ok, packets, state}
      end)

    report =
      PacketWriter.new()
      |> PacketWriter.write_bits(zone, 15)
      |> PacketWriter.write_bits(zone, 15)
      |> PacketWriter.to_binary()

    {client, _} = TestClient.collect(client, 300)
    client = TestClient.send_packet(client, :client_zone_change, report)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  # Log in and load, as the client does: its own zone goes out with ClientEnteredWorld.
  defp arrive(port, p, client_zone) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.oracle_sample(3, 25)
      |> TestClient.skip_oracle([:server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)

    {client, _} = TestClient.expect(client, :server_character_list)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    entered = ClientMessages.entered_world(client_zone)
    client = TestClient.send_packet(client, :client_entered_world, entered)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end

  # The two auras of the place the player has: one entry for each, however many rows the spell has, and one more
  # for a row that is on twice.
  defp auras(p) do
    rows =
      for %{spell4_id: spell} = aura <-
            Instance.spell_state({@farside, 1}, EntityId.player(p.character.id))[:auras] || [],
          spell in [@helmet, @gravity],
          do: {spell, aura[:effect_id]}

    twice = for {spell, _row} <- rows -- Enum.uniq(rows), do: spell
    Enum.sort(Enum.uniq(for {spell, _row} <- rows, do: spell) ++ twice)
  end

  defp zone_id(p) do
    Services.run(p.character.id, fn state -> {state.session_data[:zone_id], [], state} end)
  end

  defp eventually(fun) do
    Enum.find_value(1..100, false, fn _ -> fun.() || (Process.sleep(100) && nil) end)
  end
end
