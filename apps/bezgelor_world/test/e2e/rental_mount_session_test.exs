defmodule BezgelorWorld.E2E.RentalMountSessionTest do
  @moduledoc """
  A Provisionary mount licence keeps working after a relog, end to end with the headless
  client: buy an Equivar (Provisionary) License from Merchant Windsmith in Gallow, use it,
  summon the rental mount, log out, log back in and summon it again.

  Summoning needs the licence's two-hour buff (Prerequisite 36098 -> 36099 -> 36100, "has
  Spell4Group 576"); before the fix the buff was lost at logout and the second summon was
  refused (player reports: "Prerequisites not met when trying to mount up"). It also outlasts a death, woken where the
  player fell or at a Holo-Crypt (GitHub #2921). When it runs out the client is told that it no longer knows the mount,
  so that it lets the player use a new licence (GitHub #2921, #1484).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Accounts, CharacterBuffs, Characters, Collections, Realms, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketWriter, TcpListener}
  alias BezgelorCore.EntityId
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{GroupRun, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 600_000

  @licence 49_979
  @licence_spell 77_503
  # The licence's buff row, whose time left is stored, and the mount spell the licence unlocks.
  @licence_row 202_577
  @mount_spell 77_504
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

  defp enter(port, p), do: port |> entered(p) |> TestClient.clear()

  # In the world, with everything the entry sent still in the inbox.
  defp entered(port, p) do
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
    client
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

  # Buys the licence from Merchant Windsmith and uses it: the mount is unlocked and the two-hour buff lands.
  defp use_licence(client, p) do
    client = buy_and_use(client, p)
    {client, _} = TestClient.expect(client, :server_unlock_mount, 10_000)
    {client, _} = TestClient.collect(client, 1_000)

    assert [%{spell4_id: @licence_spell, remaining_ms: left}] = licence_auras(p.character.id)
    assert left > @two_hours - 60_000
    client
  end

  defp buy_and_use(client, p) do
    # Buy the licence (ClientEntityInteract Vendor, ClientVendorPurchase).
    {:ok, %{items: stock}} = BezgelorData.Store.get_vendor_inventory_for_creature(@windsmith_id)
    index = Enum.find_index(stock, &(&1.item_id == @licence)) + 1
    # The entry sends the bags' items too: only an item that arrives from here on is the licence.
    client = client |> TestClient.clear() |> interact(windsmith(), 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    client = purchase(client, index, 1)
    {client, _} = TestClient.expect(client, :server_item_add)
    %{slot: slot} = Enum.find(Db.get_items(p.character.id, :bag), &(&1.item_id == @licence))
    use_item(TestClient.clear(client), 1, slot)
  end

  # The mount of an earlier licence is in the collection; `left` ms of that licence are stored with the character.
  defp had_a_licence(p, left) do
    {:ok, _} = Collections.unlock_character_mount(p.character.id, @mount_spell, "spell")

    if left > 0 do
      :ok =
        CharacterBuffs.put(p.character.id, [
          %{spell4_id: @licence_spell, stacks: 1, rows: %{@licence_row => left}}
        ])
    end

    p
  end

  # What the ServerSpellUpdates in the inbox said of the rented mount, in order: known, or no longer.
  # (Base 18 bits, tier 4, set 3, activated 1.)
  defp mount_known(client) do
    base = AbilityPackets.rented_mount(@licence_spell)

    for {:server_spell_update, <<bits::little-32>>} <- client.inbox,
        Bitwise.band(bits, 0x3FFFF) == base do
      # Every action set at once.
      assert bits |> Bitwise.bsr(22) |> Bitwise.band(0x7) == 4
      Bitwise.band(bits, 0x2000000) != 0
    end
  end

  defp until_licence_ends(client, p, tries \\ 60)
  defp until_licence_ends(_client, _p, 0), do: flunk("the licence did not run out")

  defp until_licence_ends(client, p, tries) do
    if licence_auras(p.character.id) == [] do
      client
    else
      {client, _} = TestClient.collect(client, 1_000)
      until_licence_ends(client, p, tries - 1)
    end
  end

  # Reads on until the client has been told `known?` last.
  defp until_known(client, known?, tries \\ 60)

  defp until_known(_client, known?, 0),
    do: flunk("the client was not told #{known?} of the rented mount")

  defp until_known(client, known?, tries) do
    if List.last(mount_known(client)) == known? do
      client
    else
      {client, _} = TestClient.collect(client, 1_000)
      until_known(client, known?, tries - 1)
    end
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

  # The client refuses a licence whose mount it knows ("You've already unlocked this item"), without a word to the server.
  @tag timeout: 600_000
  test "a licence runs out: the client no longer knows the mount, and a new licence works", ctx do
    p = had_a_licence(player(), 15_000)
    client = entered(ctx.port, p)
    client = until_known(client, false)
    assert licence_auras(p.character.id) == []

    client = client |> buy_and_use(p) |> until_known(true)
    assert mount_known(client) == [true]
    assert [%{spell4_id: @licence_spell, remaining_ms: left}] = licence_auras(p.character.id)
    assert left > @two_hours - 60_000

    client = summon(TestClient.clear(client), 2)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 15_000)
    assert mounted?(p.character.id)
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a licence that runs out during a ride: the client keeps the mount until the player is on foot",
       ctx do
    p = had_a_licence(player(), 20_000)
    client = ctx.port |> enter(p) |> summon(1)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add, 15_000)
    client = until_licence_ends(TestClient.clear(client), p)
    {client, _} = TestClient.collect(client, 1_000)
    assert mount_known(client) == []
    assert mounted?(p.character.id)

    # The mount key gets the player off.
    client = client |> summon(2) |> until_known(false)
    refute mounted?(p.character.id)
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a login without a licence takes the rented mount out of the client's book, after the book",
       ctx do
    client = entered(ctx.port, had_a_licence(player(), 0))
    assert mount_known(client) == [false]
    opcodes = Enum.map(client.inbox, &elem(&1, 0))
    update = Enum.find_index(client.inbox, &match?({:server_spell_update, _}, &1))
    book = Enum.find_index(opcodes, &(&1 == :server_ability_book))
    assert book && book < update
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a login with a licence leaves the rented mount in the client's book", ctx do
    client = entered(ctx.port, had_a_licence(player(), 600_000))
    {client, _} = TestClient.collect(client, 1_000)
    refute false in mount_known(client)
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a licence whose time ran out on the way in does not come back, and its mount leaves the client's book", ctx do
    p = had_a_licence(player(), 0)

    :ok =
      CharacterBuffs.put(p.character.id, [
        %{spell4_id: @licence_spell, stacks: 1, rows: %{@licence_row => 0}}
      ])

    client = entered(ctx.port, p)
    {client, _} = TestClient.collect(client, 1_000)
    assert licence_auras(p.character.id) == []
    assert mount_known(client) == [false]
    TestClient.close(client)
  end
end
