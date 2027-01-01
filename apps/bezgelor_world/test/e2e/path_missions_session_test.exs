defmodule BezgelorWorld.E2E.PathMissionsSessionTest do
  @moduledoc """
  One mission of each path over the wire with `BezgelorWorld.TestClient`, in
  Northern Wilds: a Soldier holdout won, an Explorer vista reported, a
  Scientist scan with the scanbot, a Settler resource gathered and an
  improvement built. Every packet the server sends is checked by the real
  client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{Inventory, SupplySatchel, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  # Tester's spot in Northern Wilds (world 426).
  @position {4150.8, -724.1, -5382.8}
  # Vista 35's node (WorldLocation2 8912); a settler resource place (17542).
  @vista_node {4469.2, -701.6, -5516.5}
  @resource_place {4041.0, -728.0, -5424.0}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_path_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_path_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_path_listener)}
  end

  setup do
    email = "e2epath#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, account: account, email: email, session_key: session_key, realm: realm}
  end

  defp character(ctx, path, {x, y, z}) do
    {:ok, character} =
      Characters.create_character(ctx.account.id, %{
        realm_id: ctx.realm.id,
        name: "Pathbot#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    character |> Ecto.Changeset.change(active_path: path) |> Repo.update!()
  end

  defp enter(ctx, character) do
    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()

    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, select)

    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  # The next ServerPathMissionUpdate for `mission`: {completed, flags}.
  defp mission_update(client, mission) do
    {client, data} = TestClient.expect(client, :server_path_mission_update, 120_000)
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    if id == mission, do: {client, {completed == 1, flags}}, else: mission_update(client, mission)
  end

  test "Soldier: a holdout started at its place, its waves killed, won", ctx do
    Application.put_env(:bezgelor_world, :holdout_time_scale, 0.05)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :holdout_time_scale)
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
    end)

    holdout = {4157.45, -744.21, -5536.05}
    character = character(ctx, 0, holdout)
    client = enter(ctx, character)
    player = BezgelorCore.EntityId.player(character.id)

    client = chat(client, "!path holdout 156")
    {client, _} = TestClient.expect(client, :server_path_soldier_holdout_status, 60_000)
    # (the client is told that the mission has begun)
    {client, {false, 0}} = mission_update(client, 156)
    {client, _} = TestClient.expect(client, :server_path_soldier_hold_out_next_wave, 60_000)

    # Kill each wave as it comes (no combat script: damage through the zone).
    killer =
      Task.async(fn ->
        Enum.reduce_while(1..200, :ok, fn _, _ ->
          for c <- Instance.creatures_in_range({426, 1}, holdout, 45.0),
              c.entity.creature_id in [13_959, 36_331, 36_335, 36_336, 36_337, 15_614],
              (c.entity.health || 0) > 0,
              do: Instance.damage_creature({426, 1}, c.entity.guid, player, 1_000_000)

          Process.sleep(250)
          if Instance.path_summary({426, 1}).holdouts == [], do: {:halt, :ok}, else: {:cont, :ok}
        end)
      end)

    {client, ending} = TestClient.expect(client, :server_path_soldier_holdout_end, 200_000)
    Task.await(killer, 200_000)
    r = PacketReader.new(ending)
    {:ok, 2, r} = PacketReader.read_bits(r, 14)
    assert {:ok, 9, _} = PacketReader.read_bits(r, 32)
    {client, {true, _}} = mission_update(client, 156)
    TestClient.close(client)
  end

  test "Explorer: standing on a vista's place, the client's report completes it", ctx do
    character = character(ctx, 3, @vista_node)
    client = enter(ctx, character)

    report =
      PacketWriter.new()
      |> PacketWriter.write_bits(35, 15)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_path_explorer_progress_report, report)
    {client, {true, 1}} = mission_update(client, 35)
    {client, _} = TestClient.expect(client, :server_path_update_xp, 30_000)
    TestClient.close(client)
  end

  test "Scientist: the scanbot scans a Vitalium Crystal the player targets", ctx do
    character = character(ctx, 2, @position)
    client = enter(ctx, character)

    request =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 32)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_path_scientist_request_scanbot, request)
    {client, _} = TestClient.expect(client, :server_path_scientist_scanbot_state, 60_000)

    crystal =
      Instance.creatures_in_range({426, 1}, @position, 30.0)
      |> Enum.find(&(&1.entity.creature_id == 15_888))

    assert crystal, "no Vitalium Crystal near the test position"

    client =
      TestClient.send_packet(client, :client_entity_select, <<crystal.entity.guid::little-32>>)

    # The Scan key (0x015F): targeting alone scans nothing.
    client =
      TestClient.send_packet(client, :client_path_scientist_dismiss_scanbot_path_action, <<>>)

    {client, {false, 20}} = mission_update(client, 160)
    TestClient.close(client)
  end

  test "Settler: a resource node gathered, an improvement built at the depot", ctx do
    character = character(ctx, 1, @resource_place)
    client = enter(ctx, character)

    node =
      Instance.creatures_in_range({426, 1}, @resource_place, 10.0)
      |> Enum.find(&(&1.entity.creature_id == 25_492))

    assert node, "no settler resource node at the hub's resource place"

    client =
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<1::little-32, node.entity.guid::little-32>>
      )

    # Salvaged Parts are a material (row 192 of the client's TradeskillMaterial table), so they go to the supply
    # satchel: one, now and then two (`Settler.resource_count/1`; a retail recording shows a node give two).
    {client, update} = TestClient.expect(client, :server_supply_satchel_update, 60_000)
    {:ok, 192, r} = update |> PacketReader.new() |> PacketReader.read_bits(14)
    {:ok, gathered, _} = PacketReader.read_bits(r, 16)
    assert gathered in [1, 2]
    assert SupplySatchel.count(SupplySatchel.load(character.id), 14_400) == gathered
    assert Inventory.item_count(Inventory.load(character.id), 14_400) == 0

    # Enough parts, then the Settler's Reach depot (static spawn) opens its build window.
    {:ok, model} = Inventory.create(Inventory.load(character.id), 14_400, 9, :path_reward)
    {:ok, _} = Inventory.commit(model)

    depot =
      Instance.creatures_in_range({426, 1}, {4252.7, -742.0, -5660.6}, 10.0)
      |> Enum.find(&(&1.entity.creature_id == 18_717))

    assert depot, "no Settler's Reach depot"

    :ok =
      Instance.player_moved(
        {426, 1},
        BezgelorCore.EntityId.player(character.id),
        {4250.0, -742.0, -5658.0},
        nil
      )

    client =
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<2::little-32, depot.entity.guid::little-32>>
      )

    {client, _} = TestClient.expect(client, :server_path_settler_build_invoke, 60_000)

    build =
      PacketWriter.new()
      |> PacketWriter.write_bits(11, 14)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_path_settler_improvement_build_tier, build)
    {client, result} = TestClient.expect(client, :server_path_settler_build_result, 60_000)
    assert <<0::little-32, _::binary>> = result
    {client, {false, 1}} = mission_update(client, 650)
    TestClient.close(client)
  end
end
