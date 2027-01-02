defmodule BezgelorWorld.E2E.ZoneMapSessionTest do
  @moduledoc """
  The zone map (fog of war) end to end through the real world listener with
  `BezgelorWorld.TestClient`: log in, walk, see the revealed hexes in
  ServerZoneMap, close the game without logging out, log in again and get the
  same map back in the login packets (reported as "World map discovery is lost
  after closing the game").

  A closed game's connection is not always gone when the player is back: the
  server sees the drop only when the socket closes, or after the idle timeout.
  The new session must still get the map at login and keep revealing it, and
  the old connection's late logout must not end the new session's tracking.

  An Explorer's cartography mission is the zone map: each reveal also sends a
  ServerPathMissionUpdate, or the path tracker on the screen keeps its percent.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Characters, Lore, Realms, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 180_000

  # The Northern Wilds (world 426, WorldZone 35, MapZone 1), beside the Granok drop pod crash site.
  @world 426
  @zone 35
  @map_zone 1
  @spawn {4100.0, -660.86, -5145.48}
  @pod {4110.7099609375, -660.8599853515625, -5145.47998046875}
  # 120 units south of the pod, in hex group 46 (the pod is in group 45 only).
  @south {4110.7099609375, -660.8599853515625, -5265.48}
  # "CARTOGRAPHY: Northern Wilds Survey", the Explorer mission that is this map.
  @survey 1254

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_zone_map_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_zone_map_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_zone_map_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.DbStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :progress_store, BezgelorWorld.Progress.MemoryStore)
    end)

    email = "map#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @spawn

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Map#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<@zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp zone_maps(packets) do
    for {:server_zone_map,
         <<id::little-32, count::little-32, bits::binary-size(count), _::binary>>} <- packets,
        into: %{},
        do: {id, bits}
  end

  defp revealed?(bits), do: bits |> :binary.bin_to_list() |> Enum.any?(&(&1 != 0))

  test "the map revealed by walking comes back at the next login after the game is closed", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _login} = TestClient.collect(client, 1_500)
    client = TestClient.clear(client)

    # Walk to the crash site: the zone map reveals the hexes around it.
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(1_000, @pod))
    {client, walked} = TestClient.collect(client, 2_000)
    seen = zone_maps(walked)
    assert %{@map_zone => bits} = seen
    assert revealed?(bits)
    assert Lore.list_hex_groups(ctx.character.id)[@map_zone] not in [nil, []]

    # Close the game (the connection drops, no logout).
    TestClient.close(client)
    Process.sleep(500)

    # Log in again: the login packets carry the same map.
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, again} = TestClient.collect(client, 2_000)
    assert zone_maps(again)[@map_zone] == bits
    TestClient.close(client)
  end

  test "a new login while the closed game's connection is still open gets the map, and keeps revealing it",
       ctx do
    old = ctx |> log_in() |> enter_world(ctx.character)
    {old, _login} = TestClient.collect(old, 1_500)
    old = TestClient.clear(old)
    old = TestClient.send_packet(old, :client_entity_command, Wire.move(1_000, @pod))
    {old, walked} = TestClient.collect(old, 2_000)
    assert %{@map_zone => bits} = zone_maps(walked)

    # The game is closed and started again; the server has not seen the old socket close yet.
    new = ctx |> log_in() |> enter_world(ctx.character)
    {new, login} = TestClient.collect(new, 2_000)
    assert zone_maps(login)[@map_zone] == bits

    # Now the old connection drops: its logout leaves the new session alone.
    TestClient.close(old)
    Process.sleep(1_000)

    # Walking on reveals the next hex group, to the new client.
    new = TestClient.clear(new)
    new = walk(new, @pod, @south, 1_000)
    {new, further} = TestClient.collect(new, 2_000)
    assert %{@map_zone => more} = zone_maps(further)
    assert more != bits and revealed?(more)
    assert 46 in Lore.list_hex_groups(ctx.character.id)[@map_zone]
    TestClient.close(new)
  end

  test "an Explorer's cartography moves on with each reveal, after the map itself", ctx do
    {:ok, explorer} = ctx.character |> Ecto.Changeset.change(active_path: 3) |> Repo.update()
    client = ctx |> log_in() |> enter_world(explorer)
    {client, _login} = TestClient.collect(client, 1_500)

    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(1_000, @pod))
    {client, at_pod} = TestClient.collect(client, 2_000)
    first = survey_count(at_pod)
    assert first > 0

    client = client |> TestClient.clear() |> walk(@pod, @south, 1_000)
    {client, further} = TestClient.collect(client, 2_000)
    # The client drops an update with the numbers it has.
    assert survey_count(further) > first
    TestClient.close(client)
  end

  # The count of the survey's last update, which came after the last map.
  defp survey_count(packets) do
    newest_first = Enum.reverse(packets)
    after_map = Enum.take_while(newest_first, fn {op, _} -> op != :server_zone_map end)
    assert length(after_map) < length(packets), "no map was sent"

    counts =
      for {:server_path_mission_update, data} <- after_map,
          {:ok, @survey, r} <- [PacketReader.read_bits(PacketReader.new(data), 15)],
          {:ok, 0, r} <- [PacketReader.read_bits(r, 1)],
          {:ok, count, _} <- [PacketReader.read_bits(r, 32)],
          do: count

    assert counts != [], "no update of mission #{@survey} after the map"
    hd(counts)
  end

  # Ten-unit steps, one a second, from `from` to `to`.
  defp walk(client, {x1, y1, z1} = from, {x2, y2, z2} = to, time) do
    steps = max(1, ceil(distance(from, to) / 10))

    Enum.reduce(1..steps, client, fn i, client ->
      f = i / steps
      point = {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f}
      TestClient.send_packet(client, :client_entity_command, Wire.move(time + i * 1_000, point))
    end)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
