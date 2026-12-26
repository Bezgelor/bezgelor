defmodule BezgelorWorld.E2E.RentalMountSessionTest do
  @moduledoc """
  A Provisionary mount licence keeps working after a relog, end to end with the headless
  client: buy an Equivar (Provisionary) License from Merchant Windsmith in Gallow, use it,
  summon the rental mount, log out, log back in and summon it again.

  Summoning needs the licence's two-hour buff (Prerequisite 36098 -> 36099 -> 36100, "has
  Spell4Group 576"); before the fix the buff was lost at logout and the second summon was
  refused (player reports: "Prerequisites not met when trying to mount up"). It also outlasts a death, woken where the
  player fell or at a Holo-Crypt (GitHub #2921).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Accounts, CharacterBuffs, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorCore.EntityId
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 600_000

  @licence 49_979
  @licence_spell 77_503
  @two_hours 7_200_000
  # ClientResurrectAccept's options (BezgelorWorld.Death).
  @wake_here 0x01
  @holocrypt 0x02
  # Merchant Windsmith (68590), rented mounts, in Gallow (Algoroc, world 51).
  @windsmith_id 68_590
  @windsmith {4121.511, -1057.099, -4059.049}

  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_rental_mount_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_rental_mount_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_rental_mount_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    # No countdown before a wake.
    saved = Application.fetch_env(:bezgelor_world, :death_overrides)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

    on_exit(fn ->
      case saved do
        {:ok, value} -> Application.put_env(:bezgelor_world, :death_overrides, value)
        :error -> Application.delete_env(:bezgelor_world, :death_overrides)
      end
    end)

    :ok
  end

  defp player do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @windsmith

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Rent#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, 500_000)
    %{account: account, email: email, session_key: session_key, character: character}
  end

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
    client = TestClient.send_packet(client, :client_entered_world, <<21::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 1_000)
    TestClient.clear(client)
  end

  defp interact(client, unit, type) do
    payload =
      PacketWriter.new() |> PacketWriter.write_uint32(unit) |> PacketWriter.write_bits(type, 7)

    TestClient.send_packet(client, :client_entity_interact, PacketWriter.to_binary(payload))
  end

  defp purchase(client, index, quantity),
    do:
      TestClient.send_packet(
        client,
        :client_vendor_purchase,
        <<index::little-32, quantity::little-32>>
      )

  # ClientItemUse: casting id, the item's location (Inventory 1, its slot), no target.
  defp use_item(client, cast_id, slot) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(cast_id)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_item_use, payload)
  end

  # ClientCastSpell from the mount's Ability slot (256), as the mount button does.
  defp summon(client, cast_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(cast_id)
      |> PacketWriter.write_uint16(256)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_cast_spell, payload)
  end

  defp windsmith do
    Instance.creatures_in_range({51, 1}, @windsmith, 25.0)
    |> Enum.find(&(&1.entity.creature_id == @windsmith_id))
    |> case do
      nil -> flunk("Merchant Windsmith not near #{inspect(@windsmith)}")
      creature -> creature.entity.guid
    end
  end

  defp licence_auras(character_id) do
    guid = BezgelorCore.EntityId.player(character_id)
    state = Instance.spell_state({51, 1}, guid)
    Enum.filter(state.auras, &(&1.spell4_id == @licence_spell))
  end

  defp mounted?(character_id) do
    guid = BezgelorCore.EntityId.player(character_id)
    state = :sys.get_state(Instance.via_tuple(51, 1))
    match?(%{mount: %{}}, state.player_info[guid])
  end

  # Buys the licence from Merchant Windsmith and uses it.
  defp use_licence(client, p) do
    # Buy the licence (ClientEntityInteract Vendor, ClientVendorPurchase).
    {:ok, %{items: stock}} = BezgelorData.Store.get_vendor_inventory_for_creature(@windsmith_id)
    index = Enum.find_index(stock, &(&1.item_id == @licence)) + 1
    client = interact(client, windsmith(), 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    client = purchase(client, index, 1)
    {client, _} = TestClient.expect(client, :server_item_add)
    %{slot: slot} = Enum.find(Db.get_items(p.character.id, :bag), &(&1.item_id == @licence))

    # Use it: the mount is unlocked and the two-hour buff lands.
    client = use_item(TestClient.clear(client), 1, slot)
    {client, _} = TestClient.expect(client, :server_unlock_mount, 10_000)
    {client, _} = TestClient.collect(client, 1_000)

    assert [%{spell4_id: @licence_spell, remaining_ms: left}] = licence_auras(p.character.id)
    assert left > @two_hours - 60_000
    client
  end

  # The player dies on foot; the choice of `option` (ClientResurrectAccept) follows.
  defp die(client, p, option) do
    guid = EntityId.player(p.character.id)
    client = TestClient.clear(client)
    assert {:ok, :killed} = Instance.death_admin({51, 1}, guid, :kill)
    {client, _} = TestClient.expect(client, :server_resurrection_show, 10_000)

    client
    |> TestClient.clear()
    |> TestClient.send_packet(:client_resurrect_accept, Wire.resurrect_accept(guid, option))
  end

  @tag timeout: 600_000
  test "buy a licence, mount, log out, log in and mount again", ctx do
    p = player()
    client = ctx.port |> enter(p) |> use_licence(p)

    # Summon it: it works.
    client = summon(TestClient.clear(client), 2)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 15_000)
    assert mounted?(p.character.id)
    zone = GenServer.whereis(Instance.via_tuple(51, 1))
    TestClient.close(client)

    # Log out, log back in. (A zone that crashes on the way out would come back empty, too.)
    Process.sleep(1_500)
    assert GenServer.whereis(Instance.via_tuple(51, 1)) == zone
    client = enter(ctx.port, p)

    # The buff is back for the time it had left (not a fresh two hours).
    assert [%{spell4_id: @licence_spell, remaining_ms: left}] = licence_auras(p.character.id)
    assert left < @two_hours and left > @two_hours - 120_000

    # Summon again: it still works.
    client = summon(TestClient.clear(client), 3)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 15_000)
    assert mounted?(p.character.id)
    TestClient.close(client)
  end

  # GitHub #2921: death took the licence's buff and left its time on the character.
  @tag timeout: 600_000
  test "a player who dies and wakes where they fell can mount again", ctx do
    p = player()

    # Waking where they fell costs copper and is refused without it. (The tests keep that money in memory: `:ability_store`
    # is `:memory` in test_helper.exs.)
    Wallet.set_memory(p.character.id, 1_000)
    client = ctx.port |> enter(p) |> use_licence(p) |> die(p, @wake_here)
    {client, _} = TestClient.expect(client, :server_entity_death_state, 30_000)
    can_mount(client, p)
  end

  @tag timeout: 600_000
  test "a player who dies and wakes at a Holo-Crypt can mount again", ctx do
    p = player()
    client = ctx.port |> enter(p) |> use_licence(p) |> die(p, @holocrypt)

    # The wake is a full world change: the buff goes along, once. (ServerPlayerCreate comes at login only.)
    {client, 51} = GroupRun.change_world(client)
    {client, _} = TestClient.expect(client, :server_player_changed, 60_000)
    client = GroupRun.loaded(client)
    {client, _} = TestClient.collect(client, 1_000)
    can_mount(client, p)
  end

  # The licence's buff is on, once, with the time it had left, and the mount comes.
  defp can_mount(client, p) do
    assert [%{spell4_id: @licence_spell, remaining_ms: left}] = licence_auras(p.character.id)
    assert left < @two_hours and left > @two_hours - 120_000
    client = summon(TestClient.clear(client), 2)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 15_000)
    assert mounted?(p.character.id)
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a licence buff whose time ran out does not come back", ctx do
    p = player()

    :ok =
      CharacterBuffs.put(p.character.id, [
        %{spell4_id: @licence_spell, stacks: 1, rows: %{202_577 => 0}}
      ])

    client = enter(ctx.port, p)
    {client, _} = TestClient.collect(client, 1_000)
    assert licence_auras(p.character.id) == []
    TestClient.close(client)
  end
end
