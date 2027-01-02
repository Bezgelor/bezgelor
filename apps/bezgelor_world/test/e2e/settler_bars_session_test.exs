defmodule BezgelorWorld.E2E.SettlerBarsSessionTest do
  @moduledoc """
  The Economy, Security and Quality of Life bars of the Settler's Expansion window (issue #3080), end to
  end with the headless client: a Settler opens the depot at Nibben's Fields in Galeras, builds two
  improvements, sees two bars move, logs out and in and gets the same bars. A second Settler builds at the
  same depot and gets only their own. A build for a full bar moves nothing and says so.

  The paths are read from the database here, not from the memory store other tests use: the relog is real.
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Characters, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{Inventory, TestClient}
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 900_000

  # Tempest Refuge (hub 21, mission 334): the depot 18791 at Nibben's Fields, Galeras (world 51, zone 29).
  @galeras 29
  @depot_id 18_791
  @depot {5313.274, -893.69, -1942.271}
  # Group => what tier 0 adds: Healing Enhancer 22 security, Recycling Aurin 18 economy, Travel Speed
  # Booster 20 quality of life. Each costs parts of two kinds.
  @healing 163
  @recycling 164
  @speed 165
  @parts [14_404, 14_403]

  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_settler_bars_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_settler_bars_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_settler_bars_listener)}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: 900_000)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    realm = ensure_realm()

    saved =
      for {app, key} <- [bezgelor_world: :path_store, bezgelor_realm: :realm_id],
          do: {app, key, Application.fetch_env(app, key)}

    Application.put_env(:bezgelor_world, :path_store, BezgelorWorld.Path.DbStore)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    on_exit(fn ->
      for {app, key, was} <- saved do
        case was do
          {:ok, value} -> Application.put_env(app, key, value)
          :error -> Application.delete_env(app, key)
        end
      end
    end)

    {:ok, realm: realm}
  end

  defp settler(realm) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    {x, y, z} = @depot

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Bars#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 50,
        faction_id: 167,
        active_path: 1,
        world_id: 51,
        world_zone_id: @galeras,
        location_x: x + 2.0,
        location_y: y,
        location_z: z
      })

    for item <- @parts do
      {:ok, model} = Inventory.create(Inventory.load(character.id), item, 60, :path_reward)
      {:ok, _} = Inventory.commit(model)
    end

    %{account: account, email: email, session_key: session_key, character: character}
  end

  # The client in the world, with every packet of the entry still in its inbox.
  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<@galeras::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 2_000)
    client
  end

  defp open_depot(client) do
    depot =
      {51, 1}
      |> Instance.creatures_in_range(@depot, 10.0)
      |> Enum.find(&(&1.entity.creature_id == @depot_id))

    assert depot, "no depot #{@depot_id} at Nibben's Fields"

    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_activate_unit, <<depot.entity.guid::little-32>>)

    {client, _} = TestClient.expect(client, :server_path_settler_build_invoke)
    client
  end

  # ClientPathSettlerImprovementBuildTier for tier 0, and the bars that follow.
  defp build(client, group), do: client |> build_only(group) |> bars()

  defp build_only(client, group) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(group, 14)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    client =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_path_settler_improvement_build_tier, payload)

    {client, <<result::little-32, _::binary>>} =
      TestClient.expect(client, :server_path_settler_build_result)

    assert result == 0, "the build of group #{group} was refused"
    client
  end

  # The system lines in the inbox, as text (ServerChat's layout).
  defp chat_lines(client) do
    for {:server_chat, payload} <- client.inbox do
      {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, _flags, r} = PacketReader.read_bits(r, 3)
      {:ok, _realm, r} = PacketReader.read_bits(r, 14)
      {:ok, _from, r} = PacketReader.read_bits(r, 64)
      {:ok, _name, r} = PacketReader.read_wide_string(r)
      {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _r} = PacketReader.read_wide_string(r)
      text
    end
  end

  defp bars(client) do
    {client, data} = TestClient.expect(client, :server_path_settler_hub_update, 15_000)
    r = PacketReader.new(data)
    {:ok, hub, r} = PacketReader.read_bits(r, 14)
    {:ok, economy, r} = PacketReader.read_bits(r, 32)
    {:ok, security, r} = PacketReader.read_bits(r, 32)
    {:ok, quality_of_life, _} = PacketReader.read_bits(r, 32)
    {client, %{hub: hub, economy: economy, security: security, quality_of_life: quality_of_life}}
  end

  defp leave(client) do
    TestClient.close(client)
    Process.sleep(1_500)
  end

  test "a build for a full bar moves no bar and says so once; one for another bar says nothing",
       ctx do
    p = settler(ctx.realm)
    mission = BezgelorData.Paths.mission(334)
    # Economy full: 39 of 39.
    full = Missions.advance(Missions.new(mission), mission, {:contribute, 0, 39})
    :ok = BezgelorDb.Paths.save_mission(p.character.id, full)

    client = ctx.port |> enter(p) |> open_depot() |> build_only(@recycling)
    {client, packets} = TestClient.collect(client, 3_000)
    assert [line] = Enum.filter(chat_lines(client), &(&1 =~ "bar of this Expansion"))
    assert line =~ "Economy"
    refute List.keymember?(packets, :server_path_settler_hub_update, 0)

    {client, bars} = build(client, @healing)
    assert bars == %{hub: 21, economy: 39, security: 22, quality_of_life: 0}
    {client, _} = TestClient.collect(client, 1_000)
    refute Enum.any?(chat_lines(client), &(&1 =~ "bar of this Expansion"))
    TestClient.close(client)
  end

  test "the bars move with the player's own builds, survive a relog, and another player has their own",
       ctx do
    first = settler(ctx.realm)
    client = enter(ctx.port, first)
    refute List.keymember?(client.inbox, :server_path_settler_hub_update, 0)

    client = open_depot(client)
    {client, bars} = build(client, @healing)
    assert bars == %{hub: 21, economy: 0, security: 22, quality_of_life: 0}
    {client, bars} = build(client, @recycling)
    assert bars == %{hub: 21, economy: 18, security: 22, quality_of_life: 0}
    leave(client)

    # Another Settler at the same depot, while the first one's improvements stand.
    second = settler(ctx.realm)
    client = enter(ctx.port, second)
    refute List.keymember?(client.inbox, :server_path_settler_hub_update, 0)
    {client, bars} = client |> open_depot() |> build(@speed)
    assert bars == %{hub: 21, economy: 0, security: 0, quality_of_life: 20}
    leave(client)

    # Both come back to what they left.
    {client, bars} = ctx.port |> enter(first) |> bars()
    assert bars == %{hub: 21, economy: 18, security: 22, quality_of_life: 0}
    leave(client)

    {client, bars} = ctx.port |> enter(second) |> bars()
    assert bars == %{hub: 21, economy: 0, security: 0, quality_of_life: 20}
    TestClient.close(client)
  end
end
