defmodule BezgelorWorld.E2E.ServicesSessionTest do
  @moduledoc """
  The everyday services end to end with the headless client (every packet the
  server sends is checked by the real client's parser):

    * the bank: open it at a Personal Depositron in Gallow, deposit and
      withdraw, buy a bag slot, have a move refused once the bank is closed,
      equip a bank bag;
    * buying from a vendor whose stock is an archived retail list (Amylee Silverstand);
    * dying in Northern Wilds costs durability (item updates and the combat
      log line); repairing at Gallow's armorer, one item and all;
    * converting Pure Loftite Fragments for reputation at a Town Mineralogist (#1072);
    * binding to Gallow's Transmat Terminal and recalling to it (the 10 second
      cast), with the cooldown surviving a relog.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.{Accounts, CharacterServices, Characters, Guilds, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.Guild.{Manager, Permissions}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database
  @moduletag timeout: 600_000

  @chest 81_359
  @sword 81_346
  @stackable 987
  @bag4 4_753

  # Gallow (Algoroc, world 51): a Personal Depositron (Creature2 34606), Armorer
  # Thaako (21264) and Gallow's Transmat Terminal (10483, bind point 6).
  @depositron {4066.0, -1051.8, -3941.2}
  @armorer {4201.2, -1042.0, -3977.0}
  # Amylee Silverstand (312), an armor vendor with an archived retail stock list (16 items).
  @amylee {4174.411, -1044.904, -3997.365}
  @terminal {4136.58, -1058.25, -4086.81}
  @far {4198.0, -1042.0, -3983.0}
  # The Town Mineralogist (13546) of Tremor Ridge: ResourceConversion 18, a Pure Loftite Fragment (6998)
  # for 20 reputation with the Algoroc Accord (260).
  @mineralogist {3766.479, -1018.844, -4650.81}

  # Gallow is busy: its creatures are checked by other tests.
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  # The worlds these tests stand in: Gallow and its armorer (51), Northern Wilds (426) and
  # Bloodfire and Lightreach (22).
  @worlds [51, 426, 22]

  setup_all do
    # A cold world loads its spawns longer than world entry waits (an `enter` of 2.5 s and more
    # timed the connection out), and a test that looks a world's units up before any player
    # has entered it finds no zone. Start each one first, as a live server has them.
    for world <- @worlds, is_nil(GenServer.whereis(Instance.via_tuple(world, 1))) do
      {:ok, zone} = InstanceSupervisor.start_instance(world, 1)
      on_exit(fn -> InstanceSupervisor.stop_instance(world, 1) end)
      :sys.get_state(zone, 120_000)
    end

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_services_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_services_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_services_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    :ok
  end

  defp player(position, opts \\ []) do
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

    {x, y, z} = position
    {world, zone} = Keyword.get(opts, :area, {51, 21})

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Svc#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: Keyword.get(opts, :class, 1),
        level: 3,
        faction_id: Keyword.get(opts, :faction_id, 167),
        world_id: world,
        world_zone_id: zone,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, Keyword.get(opts, :credits, 500_000))

    %{
      account: account,
      email: email,
      session_key: session_key,
      character: character,
      zone: zone,
      world: world
    }
  end

  defp put_item(character, item_id, container, slot, opts \\ []) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: container,
      bag_index: 0,
      slot: slot,
      quantity: Keyword.get(opts, :quantity, 1),
      max_stack: Keyword.get(opts, :max_stack, 1),
      durability: Keyword.get(opts, :durability, 100)
    })
    |> Repo.insert!()
  end

  # Closes the client and waits until the server has logged the character out: the session leaves
  # the WorldManager last, after the logout has saved the position. A test that moves the character
  # for its next login must not race that save (it put the character back where it was, and the
  # vendor or terminal was then out of reach).
  defp close_and_wait(client, p) do
    TestClient.close(client)

    BezgelorWorld.TestHelpers.wait_until(
      fn -> BezgelorWorld.WorldManager.get_session(p.account.id) == nil end,
      30_000
    )
  end

  defp enter(port, p), do: port |> enter_keeping(p) |> TestClient.clear()

  # `enter/2` with the packets of the world entry still in the client's inbox.
  defp enter_keeping(port, p) do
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
    client = TestClient.send_packet(client, :client_entered_world, <<p.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 500)
    client
  end

  # -- packets ---------------------------------------------------------------------------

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

  defp interact(client, unit, type) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(type, 7)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  defp item_move(client, {from_loc, from_idx}, {to_loc, to_idx}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(from_loc, 9)
      |> PacketWriter.write_uint32(from_idx)
      |> PacketWriter.write_bits(to_loc, 9)
      |> PacketWriter.write_uint32(to_idx)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_item_move, payload)
  end

  # ClientRepairItems as the client sends it: item guid, guild id (0: the player pays), price.
  defp repair(client, item_guid) do
    payload = <<item_guid::little-64, 0::little-64, 0::little-64>>
    TestClient.send_packet(client, :client_repair_items, payload)
  end

  defp purchase(client, index, quantity) do
    TestClient.send_packet(client, :client_vendor_purchase, <<index::little-32, quantity::little-32>>)
  end

  defp unit(world, position, creature_id) do
    BezgelorWorld.Zone.Instance.creatures_in_range({world, 1}, position, 25.0)
    |> Enum.find(&(&1.entity.creature_id == creature_id))
    |> case do
      nil -> flunk("creature #{creature_id} not near #{inspect(position)}")
      creature -> creature.entity.guid
    end
  end

  # -- the bank -----------------------------------------------------------------------------

  @tag timeout: 600_000
  test "open the bank, deposit and withdraw, buy a bag slot, equip a bank bag", ctx do
    p = player(@depositron)
    put_item(p.character, @stackable, :bag, 0, quantity: 5, max_stack: 20)
    put_item(p.character, @bag4, :bag, 2, max_stack: 4)

    client = enter(ctx.port, p)
    banker = unit(51, @depositron, 34_606)

    # Right-click the Depositron (InteractionType Bank 0x42): the client opens the
    # window itself; the server only records the banker.
    client = interact(client, banker, 0x42)

    # Deposit the stack: Inventory slot 0 -> PlayerBank slot 3.
    client = item_move(client, {1, 0}, {2, 3})
    {client, _} = TestClient.expect(client, :server_item_move)
    assert [%{container_type: :bank, slot: 3, quantity: 5}] = Db.get_items(p.character.id, :bank)

    # ... and take it back to Inventory slot 1.
    client = item_move(client, {2, 3}, {1, 1})
    {client, _} = TestClient.expect(client, :server_item_move)

    assert [%{container_type: :bag, slot: 1}] =
             Db.get_items(p.character.id, :bag) |> Enum.filter(&(&1.item_id == @stackable))

    # A bank bag slot beyond the two free ones is locked.
    client = item_move(client, {1, 2}, {0, 23})
    {client, error} = TestClient.expect(client, :server_item_error)
    assert <<_guid::little-64, 0x1F::little-32>> = error

    # Buy the next slot (5 gold): credits, the entitlement and the BankSlots property.
    before = Db.money(p.character.id)[1]
    client = chat(client, "!bank buyslot")
    {client, _} = TestClient.expect(client, :server_combat_reward)
    {client, entitlement} = TestClient.expect(client, :server_entitlement)
    # Entitlement 27 (14 bits), count 1 (32 bits), least significant bit first
    value = :binary.decode_unsigned(entitlement, :little)
    assert Bitwise.band(value, 0x3FFF) == 27
    assert Bitwise.band(Bitwise.bsr(value, 14), 0xFFFFFFFF) == 1
    {client, _} = TestClient.expect(client, :server_premium_rewards)
    assert Db.money(p.character.id)[1] == before - 50_000
    assert CharacterServices.get(p.character.id).bank_slots_bought == 1

    # The bag now goes into BankBag2 (EquippedItem 23) and the bank grows by 4.
    client = item_move(client, {1, 2}, {0, 23})
    {client, _} = TestClient.expect(client, :server_item_move)

    assert Enum.any?(
             Db.get_items(p.character.id, :equipped),
             &(&1.item_id == @bag4 and &1.slot == 23)
           )

    # The client closes the bank (ClientEntityInteract, unit 0, type 0x65): moves
    # into the bank are refused and the item stays.
    client = interact(client, 0, 0x65)
    client = item_move(client, {1, 1}, {2, 0})
    {client, _} = TestClient.expect(client, :server_item_error)
    assert Db.get_items(p.character.id, :bank) == []
    TestClient.close(client)
  end

  # Buys the store's single bank slot (AccountItem 93) for protobucks and takes it.
  defp buy_store_bank_slot(p) do
    alias BezgelorWorld.Account.{Currencies, Items}
    alias BezgelorWorld.Storefront

    ctx = %{account_id: p.account.id, character_id: p.character.id, character: p.character}
    {:ok, _, _} = Currencies.grant(p.account.id, 11, 1_000, "test")
    offer = Enum.find(Storefront.Catalog.offers(), &(&1.account_item_id == 93))
    assert offer, "the store sells no single bank slot"

    {packets, _} =
      Storefront.purchase(ctx, %{
        offer_id: offer.id,
        currency_id: 11,
        price: offer.premium_price / 1,
        category_id: offer.category_id,
        quantity: 1,
        character_id: 0,
        friend_id: 0,
        gift_name: ""
      })

    assert Enum.any?(
             packets,
             &match?(
               %BezgelorProtocol.Packets.World.ServerStorePurchaseOfferResult{success: true},
               &1
             )
           )

    assert [row] = BezgelorDb.AccountItems.list(p.account.id)
    {taken, _} = Items.take(ctx, row.id)

    # The slot is the character's that took it (the account item's scope), and the client is told.
    assert BezgelorDb.Entitlements.list_character(p.character.id) == %{27 => 1}
    assert BezgelorDb.Entitlements.list_account(p.account.id) == %{}

    assert Enum.any?(
             taken,
             &match?(
               %BezgelorProtocol.Packets.World.ServerEntitlement{entitlement: 27, count: 1},
               &1
             )
           )

    assert BezgelorProtocol.Packets.World.ServerRewardPropertySet.with_bank_slots(3) in taken
  end

  # A second character of the player's account, at the same place.
  defp second_character(p, {x, y, z}) do
    {:ok, second} =
      Characters.create_character(p.account.id, %{
        realm_id: p.character.realm_id,
        name: "Svc#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 21,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{p | character: second}
  end

  # The last word on the bank's slots at world entry is `count`.
  defp assert_slots_at_entry(client, count) do
    {:ok, writer} =
      BezgelorProtocol.Packets.World.ServerRewardPropertySet.write(
        BezgelorProtocol.Packets.World.ServerRewardPropertySet.with_bank_slots(count),
        PacketWriter.new()
      )

    assert List.last(for {:server_premium_rewards, payload} <- client.inbox, do: payload) ==
             PacketWriter.to_binary(writer)
  end

  # Open the bank and drag the bag from bag slot 2 into the bank's third bag slot.
  defp bag_into_third_slot(client) do
    client = interact(TestClient.clear(client), unit(51, @depositron, 34_606), 0x42)
    item_move(client, {1, 2}, {0, 23})
  end

  defp bag_in_third_slot?(p) do
    Enum.any?(Db.get_items(p.character.id, :equipped), &(&1.item_id == @bag4 and &1.slot == 23))
  end

  # #3223: a bank slot of the store was open in the window until the next login, and never took a bag.
  @tag timeout: 600_000
  test "a bank slot of the store is open after a login and takes a bag, for the character that took it",
       ctx do
    first = player(@depositron)
    second = second_character(first, @depositron)

    BezgelorWorld.Storefront.Mode.put(:paid)
    buy_store_bank_slot(first)

    put_item(first.character, @bag4, :bag, 2, max_stack: 4)
    client = enter_keeping(ctx.port, first)
    # Two free ones and the store's.
    assert_slots_at_entry(client, 3)
    client = bag_into_third_slot(client)
    {client, _} = TestClient.expect(client, :server_item_move)
    assert bag_in_third_slot?(first)
    close_and_wait(client, first)

    # The slot and the bag in it are there after another login.
    client = enter_keeping(ctx.port, first)
    assert_slots_at_entry(client, 3)
    assert bag_in_third_slot?(first)
    close_and_wait(client, first)

    # The account's other character has the two free slots, and its bag stays where it is.
    put_item(second.character, @bag4, :bag, 2, max_stack: 4)
    client = enter_keeping(ctx.port, second)
    assert_slots_at_entry(client, 2)
    client = bag_into_third_slot(client)
    {client, _} = TestClient.expect(client, :server_item_error)
    refute bag_in_third_slot?(second)
    close_and_wait(client, second)
  end

  @tag timeout: 600_000
  test "a bank slot stored for the account is open for each of its characters", ctx do
    first = player(@depositron)
    second = second_character(first, @depositron)
    :ok = BezgelorDb.Entitlements.set_account(first.account.id, 27, 1)

    for p <- [first, second] do
      put_item(p.character, @bag4, :bag, 2, max_stack: 4)
      client = enter_keeping(ctx.port, p)
      assert_slots_at_entry(client, 3)
      client = bag_into_third_slot(client)
      {client, _} = TestClient.expect(client, :server_item_move)
      assert bag_in_third_slot?(p)
      close_and_wait(client, p)
    end
  end

  @tag timeout: 600_000
  test "the bank is closed to a player who isn't near a banker", ctx do
    p = player(@far)
    put_item(p.character, @stackable, :bag, 0, quantity: 5, max_stack: 20)
    client = enter(ctx.port, p)
    # The client says it opened a banker 140 units away.
    banker = unit(51, @depositron, 34_606)
    client = interact(client, banker, 0x42)
    client = item_move(client, {1, 0}, {2, 0})
    {client, _} = TestClient.expect(client, :server_item_error)
    assert Db.get_items(p.character.id, :bank) == []
    TestClient.close(client)
  end

  # -- resource conversion ------------------------------------------------------------------

  @tag timeout: 600_000
  test "a Town Mineralogist takes loftite fragments for reputation", ctx do
    p = player(@mineralogist)
    put_item(p.character, 6998, :bag, 0, quantity: 5, max_stack: 100)
    client = enter(ctx.port, p)
    mineralogist = unit(51, @mineralogist, 13_546)

    # Used, the creature opens the Convert window by itself (InteractionType ConvertRep 0x29).
    client = interact(client, mineralogist, 0x29)
    convert = BezgelorProtocol.ClientMessages.convert_resource(18, 2)
    client = TestClient.send_packet(client, :client_convert_resource, convert)
    {client, _} = TestClient.expect(client, :server_item_stack_count_update)
    {client, reputation} = TestClient.expect(client, :server_reputation_update)
    # Faction 14 bits, then a float: 40 (0x42200000)
    value = :binary.decode_unsigned(reputation, :little)
    assert Bitwise.band(value, 0x3FFF) == 260
    assert Bitwise.band(Bitwise.bsr(value, 14), 0xFFFFFFFF) == 0x42200000
    assert Db.count_item(p.character.id, 6998) == 3

    # The window closed (unit 0, type 0x65): nothing more is taken.
    client = interact(client, 0, 0x65)
    client = TestClient.send_packet(client, :client_convert_resource, convert)
    {client, error} = TestClient.expect(client, :server_generic_error)
    assert error == <<0x11>>
    assert Db.count_item(p.character.id, 6998) == 3
    TestClient.close(client)
  end

  # -- death and repair ---------------------------------------------------------------------

  @yetis [11_945, 11_948, 51_126]
  @nw_position {4150.8, -724.1, -5382.8}

  @tag timeout: 600_000
  test "dying costs durability and says so; the armorer repairs one item and then all", ctx do
    p = player(@nw_position, area: {426, 647})
    chest = put_item(p.character, @chest, :equipped, 0)
    sword = put_item(p.character, @sword, :equipped, 16)

    client = enter(ctx.port, p)
    player_guid = BezgelorCore.EntityId.player(p.character.id)
    zone = {426, 1}
    {x, y, z} = @nw_position

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @nw_position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    # With a sword equipped the default attack is Sword Strike, which proxies
    # Relentless Strikes: a melee cone (Spell4Telegraph) placed at the player's
    # position and facing, so the yeti has to be in front of the player. A
    # fresh player's yaw is 0, which faces -z (Telegraph.angle_to); two units
    # to the side would be outside the cone and never hit.
    in_front = {x, y, z - 2.0}

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(zone, yeti.entity.guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: in_front},
            ai: BezgelorCore.AI.new(in_front, wander_enabled: false)
        }
      end)

    client =
      TestClient.send_packet(client, :client_entity_select, <<yeti.entity.guid::little-32>>)

    client = TestClient.send_packet(client, :client_cast_default_attack, <<1>>)
    {client, _} = TestClient.expect(client, :server_player_health_update, 60_000)

    :ok = BezgelorWorld.Zone.Instance.update_entity(zone, player_guid, &%{&1 | health: 1})
    {client, _} = TestClient.expect(client, :server_entity_death_state, 60_000)

    # Both items lose 5%: ServerItemDurabilityUpdate each, then the combat log line.
    {client, update} = TestClient.expect(client, :server_item_durability_update, 30_000)
    assert <<id::little-64, durability::little-float-32>> = update
    assert_in_delta durability, 0.95, 1.0e-6
    assert id in [chest.id, sword.id]
    {client, _} = TestClient.expect(client, :server_item_durability_update, 30_000)

    {client, packets} = TestClient.collect(client, 1_000)
    types = for {:server_combat_log, log} <- packets, do: Bitwise.band(:binary.first(log), 0x3F)
    assert 29 in types

    assert [95, 95] = Db.get_items(p.character.id, :equipped) |> Enum.map(& &1.durability)
    close_and_wait(client, p)

    # Repair at Gallow's armorer: first the sword alone, then everything.
    {:ok, _} = Db.set_durabilities([{chest.id, 0}, {sword.id, 50}])

    {:ok, _} =
      Characters.update_position(Characters.get_character(p.character.id), %{
        world_id: 51,
        world_zone_id: 21,
        location_x: elem(@armorer, 0),
        location_y: elem(@armorer, 1),
        location_z: elem(@armorer, 2)
      })

    p = %{p | zone: 21}

    client = enter(ctx.port, p)
    armorer = unit(51, @armorer, 21_264)

    # ClientEntityInteract Vendor (0x31): the shop opens, empty (Thaako has no archived stock list).
    client = interact(client, armorer, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)

    before = Db.money(p.character.id)[1]
    client = repair(client, sword.id)
    {client, update} = TestClient.expect(client, :server_item_durability_update)
    assert <<id::little-64, 1.0::little-float-32>> = update
    assert id == sword.id
    {client, _} = TestClient.expect(client, :server_repair_completed)
    {client, _} = TestClient.expect(client, :server_combat_reward)
    assert before - Db.money(p.character.id)[1] == 11
    assert Repo.get(InventoryItem, sword.id).durability == 100
    assert Repo.get(InventoryItem, chest.id).durability == 0

    client = repair(TestClient.clear(client), 0)
    {client, _} = TestClient.expect(client, :server_item_durability_update)
    {client, _} = TestClient.expect(client, :server_repair_completed)
    {client, _} = TestClient.expect(client, :server_combat_reward)
    assert before - Db.money(p.character.id)[1] == 11 + 19
    assert Repo.get(InventoryItem, chest.id).durability == 100

    # Nothing left to repair: nothing is sent, nothing charged.
    client = repair(TestClient.clear(client), 0)
    {client, packets} = TestClient.collect(client, 800)

    refute Enum.any?(packets, fn {op, _} ->
             op in [:server_repair_completed, :server_combat_reward]
           end)

    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a vendor with an archived stock list opens it and sells from it", ctx do
    {:ok, %{items: stock}} = BezgelorData.Store.get_vendor_inventory_for_creature(312)
    first = hd(stock).item_id
    [{1, price}, _] = BezgelorWorld.Vendor.buy_price(first)

    p = player(@amylee)
    client = enter(ctx.port, p)
    amylee = unit(51, @amylee, 312)

    # ClientEntityInteract Vendor (0x31): ServerVendorItemsUpdated (checked by the client's parser)
    # lists the 16 archived items and no category tabs.
    client = interact(client, amylee, 0x31)
    {client, shop} = TestClient.expect(client, :server_vendor_items_updated)
    assert <<^amylee::little-32, 0::little-32, 16::little-32, _::binary>> = shop

    # ClientVendorPurchase (0x00BE): index 1, quantity 1 costs the client's price and adds the item.
    before = Db.money(p.character.id)[1]
    client = purchase(client, 1, 1)
    {client, _} = TestClient.expect(client, :server_item_add)
    {client, _} = TestClient.expect(client, :server_combat_reward)
    assert before - Db.money(p.character.id)[1] == price
    assert Enum.any?(Db.get_items(p.character.id, :bag), &(&1.item_id == first))

    # An index past the list is ignored: nothing is charged.
    client = purchase(TestClient.clear(client), 17, 1)
    {client, packets} = TestClient.collect(client, 800)
    refute Enum.any?(packets, fn {op, _} -> op in [:server_item_add, :server_combat_reward] end)
    assert before - Db.money(p.character.id)[1] == price
    TestClient.close(client)
  end

  # Void Slip hides the vendor from the client (`BezgelorWorld.Planes`): a shop that is open then goes on selling.
  @tag timeout: 600_000
  test "a shop open when the Void takes the vendor away sells for its price, and opens again after",
       ctx do
    {:ok, %{items: stock}} = BezgelorData.Store.get_vendor_inventory_for_creature(312)
    first = hd(stock).item_id
    [{1, price}, _] = BezgelorWorld.Vendor.buy_price(first)

    p = player(@amylee, class: 7)
    client = enter(ctx.port, p)
    amylee = unit(51, @amylee, 312)
    hers? = &match?({_, <<^amylee::little-32, _::binary>>}, &1)
    client = interact(client, amylee, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)

    guid = BezgelorCore.EntityId.player(p.character.id)
    slip = %{spell4_id: 58_428, target_id: guid, user_initiated: false}
    Instance.cast_spell({51, 1}, guid, slip)
    {client, _} = TestClient.expect(client, :server_plane_visibility_spell_slinger_void)
    {client, packets} = TestClient.collect(client, 500)
    assert Enum.any?(packets, &(elem(&1, 0) == :server_entity_destroy and hers?.(&1)))

    before = Db.money(p.character.id)[1]
    client = client |> TestClient.clear() |> purchase(1, 1)
    {client, _} = TestClient.expect(client, :server_item_add)
    assert before - Db.money(p.character.id)[1] == price

    assert [%{quantity: 1}] =
             for(i <- Db.get_items(p.character.id, :bag), i.item_id == first, do: i)

    # Out of the Void (3.5 s): she is there again, once, and opens her shop.
    {client, _} = TestClient.expect(client, :server_plane_visibility_spell_slinger_void)
    {client, packets} = TestClient.collect(client, 1_500)
    assert Enum.count(packets, &(elem(&1, 0) == :server_entity_create and hers?.(&1))) == 1
    client = client |> TestClient.clear() |> interact(amylee, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    assert before - Db.money(p.character.id)[1] == price
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a repair needs the vendor within reach", ctx do
    p = player(@depositron)
    chest = put_item(p.character, @chest, :equipped, 0, durability: 0)
    client = enter(ctx.port, p)

    # The armorer is 140 units away, but the client says it opened it.
    armorer = unit(51, @armorer, 21_264)
    client = interact(client, armorer, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    client = repair(client, 0)
    {client, error} = TestClient.expect(client, :server_generic_error)
    # VendorTooFar
    assert <<0x11>> = error
    assert Repo.get(InventoryItem, chest.id).durability == 0
    TestClient.close(client)
  end

  # ClientRepairItems as Guild:RepairAllItemsVendor sends it (captured): no item, the guild id, all ones.
  defp guild_repair(client, guild_id) do
    payload = <<0::little-64, guild_id::little-64, 0xFFFF_FFFF_FFFF_FFFF::little-64>>
    TestClient.send_packet(client, :client_repair_items, payload)
  end

  defp guild_of(leader, members) do
    {:ok, guild} =
      Guilds.create(%{
        type: 1,
        name: "Menders#{System.unique_integer([:positive])}",
        leader_id: leader.character.id,
        ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
        data: %{}
      })

    now = DateTime.utc_now()

    {:ok, _} =
      Guilds.apply_ops(
        for m <- members, do: {:member, guild.id, m.character.id, %{rank: 9, joined_at: now}}
      )

    {:ok, _} = Guilds.adjust_money(guild.id, 100_000)
    Manager.reload()
    guild.id
  end

  @tag timeout: 600_000
  test "a guild repair is paid from the guild's credits, within the rank's repair limit", ctx do
    on_exit(fn -> Manager.reload() end)
    leader = player(@armorer)
    member = player(@armorer)
    leader_chest = put_item(leader.character, @chest, :equipped, 0, durability: 0)
    member_chest = put_item(member.character, @chest, :equipped, 0, durability: 0)
    gid = guild_of(leader, [member])

    # The leader's rank repairs without limit: the guild pays, the player's credits stay.
    client = enter(ctx.port, leader)
    armorer = unit(51, @armorer, 21_264)
    client = interact(client, armorer, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    before = Db.money(leader.character.id)[1]

    client = guild_repair(client, gid)
    {client, update} = TestClient.expect(client, :server_item_durability_update)
    assert <<id::little-64, 1.0::little-float-32>> = update
    assert id == leader_chest.id
    {client, _} = TestClient.expect(client, :server_repair_completed)
    {client, _} = TestClient.expect(client, :server_guild_bank_withdraw)

    assert Repo.get(InventoryItem, leader_chest.id).durability == 100
    assert Db.money(leader.character.id)[1] == before
    assert Guilds.get(gid).data.money == 100_000 - 19
    assert Guilds.get_member(gid, leader.character.id).repair_money == 19
    assert [%{type: 2000, amount: 19}] = Guilds.events(gid, :repair)
    TestClient.close(client)

    # A member's default rank has no repair limit: refused with a guild result, nothing changes.
    client = enter(ctx.port, member)
    client = interact(client, armorer, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated)
    client = guild_repair(client, gid)
    {client, _} = TestClient.expect(client, :server_guild_result)
    assert Repo.get(InventoryItem, member_chest.id).durability == 0
    assert Guilds.get(gid).data.money == 100_000 - 19
    TestClient.close(client)
  end

  # -- bind point and recall -----------------------------------------------------------------

  @tag timeout: 600_000
  test "bind to Gallow's terminal, recall to it, and the cooldown survives a relog", ctx do
    p = player(@terminal)
    client = enter(ctx.port, p)
    terminal = unit(51, @terminal, 10_483)

    # No bind point yet: the Recall (ClientStuck RecallBind) is refused with a chat line.
    client = stuck(client, 1, 7)
    {client, _} = TestClient.expect(client, :server_chat)

    # Right-click the terminal: the client casts "Bind to Transmat Terminal" and,
    # on Yes, sends ClientCastBindPointSpell (cast id, unit).
    client =
      TestClient.send_packet(
        client,
        :client_cast_bind_point_spell,
        <<1::little-32, terminal::little-32>>
      )

    {client, bind} = TestClient.expect(client, :server_bind_point)
    assert <<6::little-16>> = bind
    assert CharacterServices.get(p.character.id).bind_point_id == 6
    close_and_wait(client, p)

    # Back at the vendors, 120 units away: Recall (10 second cast).
    {x, y, z} = @far

    {:ok, _} =
      Characters.update_position(Characters.get_character(p.character.id), %{
        location_x: x,
        location_y: y,
        location_z: z
      })

    client = enter(ctx.port, p)
    client = stuck(client, 1, 9)
    {client, _} = TestClient.expect(client, :server_spell_start)
    {client, _} = TestClient.expect(client, :server_spell_go, 15_000)
    # The terminal is in the same world: moved in place behind a loading screen.
    {client, _} = TestClient.expect(client, :server_loading_screen, 15_000)

    # (the place is saved by the writer)
    :ok = BezgelorDb.WriteBehind.flush(p.character.id)
    c = Characters.get_character(p.character.id)
    {tx, _, tz} = @terminal

    assert_in_delta :math.sqrt(:math.pow(c.location_x - tx, 2) + :math.pow(c.location_z - tz, 2)),
                    3.0,
                    4.0

    assert c.recall_ready_at != nil
    close_and_wait(client, p)

    # The cooldown is still there after a relog: the client's cooldown list
    # carries the recall spell, and a second recall is refused by the server.
    client = enter(ctx.port, %{p | zone: 21})
    client = stuck(client, 1, 11)
    {client, packets} = TestClient.collect(client, 1_500)
    refute Enum.any?(packets, fn {op, _} -> op == :server_spell_start end)
    TestClient.close(client)
  end

  # Bug report 4 and the Recall button: binding must be visible, and the Recall button
  # (a GameCommand button the client draws from the Ability item of Spell4Base 7575 and
  # casts with ClientCastSpell from that slot) must recall.
  @tag timeout: 600_000
  test "the Recall button: its spell arrives at entry, binding says so, and the button recalls",
       ctx do
    p = player(@terminal)
    {client, entry} = enter_with_packets(ctx.port, p)
    terminal = unit(51, @terminal, 10_483)

    # At entry, the recall spells' ability items: Recall - Transmat (Spell4Base 7575),
    # Recall to the house (22919) and Housing Escape (25520), at Ability slots 500-502.
    character = %{id: p.character.id}

    for {base, index} <- Enum.with_index([7575, 22919, 25520]) do
      item =
        BezgelorProtocol.AbilityPackets.encode(%BezgelorProtocol.Packets.World.ServerItemAdd{
          guid: 0x7000_0000_0000 + character.id * 1_000 + 500 + index,
          item_id: base,
          location: :ability,
          bag_index: 500 + index,
          stack_count: 1,
          durability: 0.0
        })

      assert item in entry
    end

    client =
      TestClient.send_packet(
        client,
        :client_cast_bind_point_spell,
        <<1::little-32, terminal::little-32>>
      )

    # The bind point, the spell update that redraws the Recall button, and the
    # "Recall point set" floater (a Medium realm broadcast), each checked by the client's parser.
    expected =
      BezgelorWorld.Durability.Service.encode(
        BezgelorWorld.Handler.BindHandler.success_packets(6)
      )

    assert Enum.map(expected, &elem(&1, 0)) == [
             :server_bind_point,
             :server_spell_update,
             :server_realm_broadcast
           ]

    client =
      Enum.reduce(expected, client, fn {opcode, payload}, client ->
        {client, got} = TestClient.expect(client, opcode)
        assert got == payload
        client
      end)

    close_and_wait(client, p)

    {x, y, z} = @far

    {:ok, _} =
      Characters.update_position(Characters.get_character(p.character.id), %{
        location_x: x,
        location_y: y,
        location_z: z
      })

    # The Recall button casts from Ability slot 500: the 10 second Recall - Transmat
    # (Spell4 8568), then the player is at the terminal.
    client = enter(ctx.port, p)
    client = TestClient.send_packet(client, :client_cast_spell, cast_packet(21, 500))
    {client, _} = TestClient.expect(client, :server_spell_confirm_cast)
    {client, _} = TestClient.expect(client, :server_spell_go, 15_000)
    # The terminal is in the same world: moved in place behind a loading screen.
    {client, _} = TestClient.expect(client, :server_loading_screen, 15_000)

    # (the place is saved by the writer)
    :ok = BezgelorDb.WriteBehind.flush(p.character.id)
    c = Characters.get_character(p.character.id)
    {tx, _, tz} = @terminal

    assert_in_delta :math.sqrt(:math.pow(c.location_x - tx, 2) + :math.pow(c.location_z - tz, 2)),
                    3.0,
                    4.0

    assert c.recall_ready_at != nil
    TestClient.close(client)
  end

  # Issue 916 (report 2389): the Illium teleport a Transmat Coordinates item taught (Spell4 70865,
  # Spell4Base 47769) sits at Ability slot 504. Clicking it is a ClientCastSpell from that slot:
  # the 10 second cast, then the player is at its WorldLocation2 43072 (world 22, zone 2193).
  @illium_teleport 70_865
  @illium_landing {-3408.817, -889.285, -746.542}

  @tag timeout: 600_000
  test "the taught Illium teleport: its slot 504 casts for 10 s and lands at world location 43072",
       ctx do
    p = player(@far)
    {:ok, _} =
      BezgelorDb.Collections.learn_character_spell(p.character.id, @illium_teleport, "spell")

    client = enter(ctx.port, p)
    started = System.monotonic_time(:millisecond)
    client = TestClient.send_packet(client, :client_cast_spell, cast_packet(22, 504))
    {client, _} = TestClient.expect(client, :server_spell_confirm_cast)
    {client, _} = TestClient.expect(client, :server_spell_go, 15_000)
    assert System.monotonic_time(:millisecond) - started >= 9_000

    :ok =
      BezgelorWorld.TestHelpers.wait_until(
        fn -> Characters.get_character(p.character.id).world_id == 22 end,
        20_000
      )

    c = Characters.get_character(p.character.id)
    {lx, _, lz} = @illium_landing
    assert :math.sqrt(:math.pow(c.location_x - lx, 2) + :math.pow(c.location_z - lz, 2)) < 10.0
    TestClient.close(client)
  end

  # -- quest credit for binding (player reports 156, 255) --------------------------------------

  # Bloodfire Village (Deradune, world 22): its Transmat Terminal (Creature2 10817, bind point 8,
  # Dominion). Quest 9875's last objective, 18910 (ActivateEntity, data 0, TargetGroup 8393 =
  # creature 10817, sequential), is binding there. The four objectives before it are done.
  @bloodfire_terminal {-5598.124, -983.4636, -782.9216}
  @bloodfire_far {-5568.0, -983.4, -782.9}
  @bind_quest 9875
  @bind_objective_index 4

  # Quest 9875 accepted, in the tests' quest store (BezgelorWorld.Quest.MemoryStore).
  defp with_bind_quest(p) do
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)

    :ok =
      MemoryStore.save_quest(p.character.id, %{
        id: @bind_quest,
        state: 1,
        flags: 2,
        objectives: [1, 1, 1, 1, 0],
        reset: nil
      })

    p
  end

  defp bind_progress(p) do
    guid = BezgelorCore.EntityId.player(p.character.id)
    {:ok, snap} = BezgelorWorld.Zone.Instance.command_snapshot({22, 1}, guid, nil)

    assert %{state: state} = snap.unit.quests.quests[@bind_quest],
           "quest #{@bind_quest} not in the log"

    # Accepted (1), or Achieved (2) once its last objective is done.
    assert state in [1, 2]

    BezgelorWorld.Quest.QuestLog.objective_progress(
      snap.unit.quests,
      @bind_quest,
      @bind_objective_index
    )
  end

  @tag timeout: 600_000
  test "binding to a terminal credits the quest objective that asks for it", ctx do
    p = player(@bloodfire_terminal, area: {22, 1215}, faction_id: 166) |> with_bind_quest()
    client = enter(ctx.port, p)
    terminal = unit(22, @bloodfire_terminal, 10_817)
    assert bind_progress(p) == 0

    client =
      TestClient.send_packet(
        client,
        :client_cast_bind_point_spell,
        <<5::little-32, terminal::little-32>>
      )

    {client, bind} = TestClient.expect(client, :server_bind_point)
    assert <<8::little-16>> = bind
    {client, _} = TestClient.expect(client, :server_quest_objective_update, 5_000)
    assert bind_progress(p) == 1
    # It was the last objective: the quest is ready to hand in.
    {client, _} = TestClient.expect(client, :server_quest_state_change, 5_000)
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "a refused bind (too far from the terminal) credits nothing", ctx do
    p = player(@bloodfire_far, area: {22, 1215}, faction_id: 166) |> with_bind_quest()
    client = enter(ctx.port, p)
    terminal = unit(22, @bloodfire_terminal, 10_817)

    client =
      TestClient.send_packet(
        client,
        :client_cast_bind_point_spell,
        <<6::little-32, terminal::little-32>>
      )

    {client, _} = TestClient.expect(client, :server_chat)
    {client, packets} = TestClient.collect(client, 1_500)

    refute Enum.any?(packets, fn {op, _} ->
             op in [:server_bind_point, :server_quest_objective_update]
           end)

    assert CharacterServices.get(p.character.id).bind_point_id in [nil, 0]
    assert bind_progress(p) == 0
    TestClient.close(client)
  end

  # -- The Amenities of Lightreach (quest 9165; player reports 219, 423, 616) ------------------

  # Lightreach Mission (Ellevar, world 22, zone 327). "Find the Lightreach Mailbox / Taxi Kiosk / the
  # Transmat Terminal" (objectives 16585-16587, indexes 0-2) name no unit of the mission in `data`; the
  # units their markers stand on count when used (ObjectiveRules @designed_credit_units).
  @lightreach_mailbox {-2541.504, -784.1683, -3523.244}
  @lightreach_kiosk {-2599.97, -790.04, -3596.05}
  @lightreach_terminal {-2527.476, -765.5346, -3418.925}
  @amenities 9165

  defp with_amenities(p) do
    MemoryStore.reset(p.character.id)
    on_exit(fn -> MemoryStore.reset(p.character.id) end)

    :ok =
      MemoryStore.save_quest(p.character.id, %{
        id: @amenities,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0, 0, 0],
        reset: nil
      })

    p
  end

  defp amenities_progress(p) do
    guid = BezgelorCore.EntityId.player(p.character.id)
    {:ok, snap} = BezgelorWorld.Zone.Instance.command_snapshot({22, 1}, guid, nil)
    log = snap.unit.quests
    for i <- 0..4, do: BezgelorWorld.Quest.QuestLog.objective_progress(log, @amenities, i)
  end

  defp near({x, y, z}), do: {x + 3.0, y, z + 3.0}

  @tag timeout: 600_000
  test "opening the Lightreach Mailbox counts for Find the Lightreach Mailbox", ctx do
    p = player(near(@lightreach_mailbox), area: {22, 327}, faction_id: 166) |> with_amenities()
    client = enter(ctx.port, p)
    mailbox = unit(22, @lightreach_mailbox, 47_108)
    assert amenities_progress(p) == [0, 0, 0, 0, 0]

    # InteractionType Mail (0x44): the client opens the mailbox window itself.
    client = interact(client, mailbox, 0x44)
    {client, _} = TestClient.expect(client, :server_quest_objective_update, 5_000)
    assert amenities_progress(p) == [1, 0, 0, 0, 0]
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "using the Lightreach Taxi Kiosk counts for Find the Lightreach Taxi Kiosk", ctx do
    p = player(near(@lightreach_kiosk), area: {22, 327}, faction_id: 166) |> with_amenities()
    client = enter(ctx.port, p)
    kiosk = unit(22, @lightreach_kiosk, 33_199)

    # InteractionType FlightPath (0x30): the client opens the taxi map itself.
    client = interact(client, kiosk, 0x30)
    {client, _} = TestClient.expect(client, :server_quest_objective_update, 5_000)
    assert amenities_progress(p) == [0, 1, 0, 0, 0]
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "binding at the Lightreach Transmat Terminal counts for Find the Transmat Terminal", ctx do
    p = player(near(@lightreach_terminal), area: {22, 327}, faction_id: 166) |> with_amenities()
    client = enter(ctx.port, p)
    terminal = unit(22, @lightreach_terminal, 34_955)

    client =
      TestClient.send_packet(
        client,
        :client_cast_bind_point_spell,
        <<7::little-32, terminal::little-32>>
      )

    {client, _} = TestClient.expect(client, :server_bind_point)
    {client, _} = TestClient.expect(client, :server_quest_objective_update, 5_000)
    assert amenities_progress(p) == [0, 0, 1, 0, 0]
    TestClient.close(client)
  end

  # -- the Stuck window's third choice (player reports 142, 233) --------------------------------

  @tag timeout: 600_000
  test "the Stuck window's RecallDeath starts the client's unstuck cast in the zone", ctx do
    p = player(@far)
    client = enter(ctx.port, p)

    # ClientStuck action 3: the "free suicide" unstuck the window offers (Spell4 52577).
    client = stuck(client, 3, 13)
    {client, packets} = TestClient.collect(client, 1_000)
    refute Enum.any?(packets, fn {op, _} -> op == :server_chat end)

    guid = BezgelorCore.EntityId.player(p.character.id)
    zone = GenServer.whereis(BezgelorWorld.Zone.Instance.via_tuple(51, 1))
    caster = :sys.get_state(zone).player_info[guid].caster
    assert [_] = BezgelorWorld.Zone.UnstuckHooks.pending(caster)
    assert BezgelorWorld.Zone.Instance.stuck_cancel({51, 1}, guid) == :none
    TestClient.close(client)
  end

  @tag timeout: 600_000
  test "admin actions on an online character run in its connection and reach its client", ctx do
    p = player(@armorer)
    chest = put_item(p.character, @chest, :equipped, 0, durability: 0)
    client = enter(ctx.port, p)

    assert BezgelorWorld.Services.online?(p.character.id)

    # Into the bank: the client gets the item (ServerItemAdd).
    assert {:ok, %{item_id: @stackable}} =
             BezgelorWorld.Services.bank_grant(p.character.id, @stackable, 3)

    {client, add} = TestClient.expect(client, :server_item_add)
    assert byte_size(add) > 0
    assert [%{container_type: :bank}] = Db.get_items(p.character.id, :bank)

    # A bind point: ServerBindPoint, so the Recall button shows.
    assert {:ok, _} = BezgelorWorld.Services.set_bind_point(p.character.id, 21)
    {client, bind} = TestClient.expect(client, :server_bind_point)
    assert <<21::little-16>> = bind

    # Bank bag slots: the entitlement and the BankSlots property.
    assert {:ok, %{bag_slots: 5}} = BezgelorWorld.Services.set_bank_slots(p.character.id, 3)
    {client, _} = TestClient.expect(client, :server_entitlement)
    {client, _} = TestClient.expect(client, :server_premium_rewards)

    # A free repair: the item's new durability and the completion.
    assert {:ok, %{repaired: 1}} = BezgelorWorld.Services.repair_all(p.character.id)
    {client, update} = TestClient.expect(client, :server_item_durability_update)
    assert <<id::little-64, 1.0::little-float-32>> = update
    assert id == chest.id
    {client, _} = TestClient.expect(client, :server_repair_completed)
    TestClient.close(client)
  end

  # enter/2, keeping what arrived during the world entry.
  defp enter_with_packets(port, p) do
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

    client = TestClient.send_packet(TestClient.clear(client), :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<p.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, packets} = TestClient.collect(client, 500)
    {TestClient.clear(client), packets}
  end

  # ClientCastSpell: cast id, Ability slot, no target, pressed.
  defp cast_packet(cast_id, bag_index) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(cast_id)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  defp stuck(client, action, cast_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(action, 3)
      |> PacketWriter.write_bits(cast_id, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_stuck, payload)
  end
end
