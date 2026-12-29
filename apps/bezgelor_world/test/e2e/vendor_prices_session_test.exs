defmodule BezgelorWorld.E2E.VendorPricesSessionTest do
  @moduledoc """
  Yellowbell Serum (Technologist schematic 2958: 2 Standard Omni-Plasm and 5 Yellowbell make 5) through
  the real world listener, with materials from vendors: buy the materials of 100 crafts from Farmer Daria
  and the vendbot, auto-craft them at the station beside it, and offer the serum to the vendor. The price in the
  vendor packet is the price taken, and the vendor's value for the serum is checked against it.
  """
  # Not async: starts a zone instance and a listener.
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorProtocol.{ClientMessages, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{Inventory, TestClient, Tradeskills}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 600_000

  @world 22
  # Farmer Daria (Auroria), and the U-Craft Lite Vendbot with a crafting station 5 m from it
  @daria {25_159, {-2031.42, -901.775, -1505.85}}
  @vendbot {35_997, {-5036.4, -946.4664, -1503.268}}
  @station 59_548
  @omni_plasm 14_781
  @yellowbell 14_426
  @serum 14_978
  @crafts 100

  setup_all do
    if is_nil(GenServer.whereis(Instance.via_tuple(@world, 1))) do
      {:ok, zone} = InstanceSupervisor.start_instance(@world, 1)
      on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
      :sys.get_state(zone, 120_000)
    end

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_schematic_cost_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_schematic_cost_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_schematic_cost_listener)}
  end

  defp new_character do
    email = "serum#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm = ensure_realm()

    {_, {x, y, z}} = @daria

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Serum#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 10,
        faction_id: 166,
        world_id: @world,
        world_zone_id: 2196,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, 1_000_000)
    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, who) do
    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(who.character.id)
      |> PacketWriter.to_binary()

    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(who.account.id, who.session_key, who.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.send_packet(:client_character_select, select)

    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<2196::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 300_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp u32s(values), do: for(v <- values, into: <<>>, do: <<v::little-32>>)

  defp unit({creature_id, position}) do
    found =
      {@world, 1}
      |> Instance.creatures_in_range(position, 15.0)
      |> Enum.find(&(&1.entity.creature_id == creature_id))

    assert found, "creature #{creature_id} is not near #{inspect(position)}"
    found.entity.guid
  end

  # Log out, and in again beside the vendbot (the trip between the zones is not what is tested).
  defp travel(client, port, who, {_, {x, y, z}}) do
    TestClient.close(client)

    BezgelorWorld.TestHelpers.wait_until(
      fn -> BezgelorWorld.WorldManager.get_session(who.account.id) == nil end,
      30_000
    )

    {:ok, _} =
      Characters.update_position(Characters.get_character(who.character.id), %{
        world_id: @world,
        world_zone_id: 2196,
        location_x: x,
        location_y: y,
        location_z: z
      })

    enter(port, who)
  end

  # Open the shop: the price the packet carries per item, `:own` where the client is left to its own.
  defp open_shop(client, vendor) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit(vendor))
      |> PacketWriter.write_bits(0x31, 7)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_entity_interact, payload)
    {client, shop} = TestClient.expect(client, :server_vendor_items_updated, 30_000)
    {client, shop_items(shop)}
  end

  # ServerVendorItemsUpdated with no categories: `%{item_id => {index, price}}`.
  defp shop_items(<<_guid::little-32, 0::little-32, count::little-32, rest::binary>>) do
    {items, _} =
      Enum.map_reduce(1..count, PacketReader.new(rest), fn _, reader ->
        {[index, _, item_id, _, _, _, _, _, _, _, _, type, amount, currency, _, _, _], reader} =
          Enum.map_reduce(
            [32, 4, 32, 32, 32, 17, 32, 32, 32, 64, 32, 3, 32, 32, 3, 32, 32],
            reader,
            fn bits, r ->
              {:ok, value, r} = PacketReader.read_bits(r, bits)
              {value, r}
            end
          )

        {{item_id, {index, if(type == 2 and currency == 1, do: amount, else: :own)}}, reader}
      end)

    Map.new(items)
  end

  defp gold(cid), do: Db.money(cid)[1]

  defp buy(client, cid, shop, item_id, quantity) do
    {index, shown} = Map.fetch!(shop, item_id)
    before = gold(cid)

    client =
      TestClient.send_packet(
        TestClient.clear(client),
        :client_vendor_purchase,
        u32s([index, quantity])
      )

    {client, _} = TestClient.expect(client, :server_combat_reward, 30_000)
    assert cid |> Inventory.load() |> Inventory.item_count(item_id) == quantity
    {client, %{shown: shown, paid: (before - gold(cid)) / quantity}}
  end

  test "100 crafts of vendor materials cost what the vendor shows and the serum has its vendor value", %{
    port: port
  } do
    who = new_character()
    cid = who.character.id
    client = enter(port, who)

    client = TestClient.send_packet(client, :client_tradeskill_learn, u32s([16, 0]))
    {client, _} = TestClient.expect(client, :server_profession_update)
    start = gold(cid)

    {client, shop} = open_shop(client, @daria)
    {client, yellowbell} = buy(client, cid, shop, @yellowbell, 5 * @crafts)
    client = travel(client, port, who, @vendbot)
    {client, shop} = open_shop(client, @vendbot)
    {client, omni_plasm} = buy(client, cid, shop, @omni_plasm, 2 * @crafts)
    materials = start - gold(cid)

    {_, position} = @vendbot
    station = unit({@station, position})

    client =
      TestClient.send_packet(
        TestClient.clear(client),
        :client_crafting_craft_item_auto_craft,
        u32s([1, station, 2958, @crafts])
      )

    {client, _} = TestClient.expect(client, :server_crafting_finish, 30_000)
    model = Inventory.load(cid)
    assert Inventory.item_count(model, @serum) == 5 * @crafts
    assert Inventory.item_count(model, @yellowbell) == 0
    assert Inventory.item_count(model, @omni_plasm) == 0
    crafted = gold(cid)

    stacks = model |> Inventory.items() |> Enum.filter(&(&1.item_id == @serum))

    client =
      Enum.reduce(stacks, client, fn stack, client ->
        payload = ClientMessages.vendor_sell({stack.location, stack.index})

        client =
          TestClient.send_packet(TestClient.clear(client), :client_sell_item_to_vendor, payload)

        client |> TestClient.expect(:server_combat_reward, 30_000) |> elem(0)
      end)

    assert cid |> Inventory.load() |> Inventory.item_count(@serum) == 0

    assert %{
             yellowbell: yellowbell,
             omni_plasm: omni_plasm,
             materials: materials,
             serum_value: gold(cid) - crafted
           } == %{
             yellowbell: %{shown: 214, paid: 214.0},
             omni_plasm: %{shown: 358, paid: 358.0},
             materials: 178_600,
             serum_value: 89_000
           }

    TestClient.close(client)
  end
end
