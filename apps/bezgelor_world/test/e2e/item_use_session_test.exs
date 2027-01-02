defmodule BezgelorWorld.E2E.ItemUseSessionTest do
  @moduledoc """
  Items used over a real connection and in a real zone: what the use did and what is in the bags afterwards agree.
  """
  # Not async: starts a zone instance and a listener.
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Repo}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.Tradeskills, as: Known
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 900_000

  @world 22
  # Farmer Daria (Auroria)
  @daria {25_159, {-2031.42, -901.775, -1505.85}}
  # Blueprint: Green Marauder Lantern (Spell4 83838, 2.5 s) teaches schematic 1316
  @blueprint {85_734, 1316}
  # PTR Medallion (Spell4Effects type 37, +100 reputation), in stacks of 20
  @medallion {49_703, 20}
  # Recipes read at once, and their schematics
  @recipes [
    {13_025, 982},
    {13_026, 32},
    {18_702, 148},
    {18_703, 149},
    {18_704, 151},
    {18_705, 152},
    {18_706, 199},
    {18_708, 200}
  ]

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
        name: :e2e_item_use_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_item_use_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_item_use_listener)}
  end

  defp new_character do
    email = "reader#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm = ensure_realm()

    {_, {x, y, z}} = @daria

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Reader#{System.unique_integer([:positive])}",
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

  defp open_shop(client, vendor) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit(vendor))
      |> PacketWriter.write_bits(0x31, 7)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_entity_interact, payload)
    {client, _shop} = TestClient.expect(client, :server_vendor_items_updated, 30_000)
    client
  end

  defp location(writer, slot),
    do: writer |> PacketWriter.write_bits(1, 9) |> PacketWriter.write_uint32(slot)

  # ClientItemUse: casting id, the item's place, no target.
  defp use_item(client, casting_id, slot) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(casting_id)
      |> location(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_item_use, payload)
  end

  # ClientSellItemToVendor: the item's place and how many.
  defp sell(client, slot) do
    payload =
      PacketWriter.new()
      |> location(slot)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_sell_item_to_vendor, payload)
  end

  defp put(who, item_id, slot, quantity \\ 1, max_stack \\ 1) do
    Repo.insert!(%InventoryItem{
      character_id: who.character.id,
      item_id: item_id,
      container_type: :bag,
      bag_index: 0,
      slot: slot,
      quantity: quantity,
      max_stack: max_stack
    })
  end

  defp in_bags?(who, item_id),
    do: Enum.any?(Db.get_items(who.character.id, :bag), &(&1.item_id == item_id))

  defp known?(who, schematic),
    do: Enum.any?(Known.list_schematics(who.character.id), &(&1.schematic_id == schematic))

  # A sale is answered with the item's place in the vendor's buyback list.
  defp sales(client), do: Enum.count(client.inbox, &match?({:server_buyback_item_updated, _}, &1))

  defp received?(client, opcode), do: Enum.any?(client.inbox, &match?({^opcode, _}, &1))

  test "one of a stack that gives reputation: one is gone", %{port: port} do
    who = new_character()
    {item, stack} = @medallion
    put(who, item, 3, 3, stack)
    client = port |> enter(who) |> use_item(1, 3)
    {client, _} = TestClient.collect(client, 3_000)

    assert [%{quantity: 2}] =
             Enum.filter(Db.get_items(who.character.id, :bag), &(&1.item_id == item))

    assert received?(client, :server_item_stack_count_update)
    assert received?(client, :server_spell_go)
    refute received?(client, :server_spell_cast_result)
    refute received?(client, :server_spell_interrupted1)
    TestClient.close(client)
  end

  test "a recipe is learned and used up", %{port: port} do
    who = new_character()
    {item, schematic} = @blueprint
    put(who, item, 3)
    client = port |> enter(who) |> use_item(1, 3)
    {client, _} = TestClient.collect(client, 5_000)

    assert known?(who, schematic)
    refute in_bags?(who, item)
    TestClient.close(client)
  end

  # Item 28280 (Item2 maxCharges 0, no stack) teaches schematic 1462.
  test "a recipe without a charge of its own is learned and used up", %{port: port} do
    who = new_character()
    put(who, 28_280, 3)
    client = port |> enter(who) |> use_item(1, 3)
    {client, _} = TestClient.collect(client, 3_000)

    assert {known?(who, 1_462), in_bags?(who, 28_280)} == {true, false}
    assert received?(client, :server_item_delete)
    TestClient.close(client)
  end

  # Recipe: Dreadmoor Meat Pie names schematic 1123, which the client's TradeskillSchematic2 has no row for.
  test "a recipe that can teach nothing stays in the bag", %{port: port} do
    who = new_character()
    put(who, 18_824, 3)
    client = port |> enter(who) |> use_item(1, 3)
    {client, _} = TestClient.collect(client, 3_000)

    assert {known?(who, 1_123), in_bags?(who, 18_824)} == {false, true}
    assert received?(client, :server_spell_cast_result)
    refute received?(client, :server_item_delete)
    TestClient.close(client)
  end

  test "the cast of an item ends when the item is no longer in the bags", %{port: port} do
    who = new_character()
    {item, schematic} = @blueprint
    put(who, item, 3)
    client = port |> enter(who) |> open_shop(@daria) |> TestClient.clear() |> use_item(1, 3)
    Process.sleep(500)
    client = sell(client, 3)
    {client, _} = TestClient.collect(client, 5_000)

    assert {sales(client), in_bags?(who, item), known?(who, schematic)} == {1, false, false}

    # The client is told that the cast is over, and why; it did not execute.
    assert received?(client, :server_spell_interrupted1)
    refute received?(client, :server_spell_go)

    TestClient.close(client)
  end

  test "a use and another request for the same item: one of them counts", %{port: port} do
    who = new_character()
    recipes = Enum.with_index(@recipes)
    for {{item, _}, slot} <- recipes, do: put(who, item, slot)
    client = port |> enter(who) |> open_shop(@daria)

    {client, results} =
      Enum.reduce(recipes, {client, []}, fn {{item, schematic}, slot}, {client, results} ->
        client = client |> TestClient.clear() |> use_item(slot + 1, slot) |> sell(slot)
        {client, _} = TestClient.collect(client, 2_000)
        {client, [{item, sales(client), known?(who, schematic)} | results]}
      end)

    # Each recipe has one outcome: {item, sales, read}.
    assert Enum.all?(results, fn {_, sold, read?} -> {sold, read?} in [{1, false}, {0, true}] end),
           inspect(results)

    TestClient.close(client)
  end
end
