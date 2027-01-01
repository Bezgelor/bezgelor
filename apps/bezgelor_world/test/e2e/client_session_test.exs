defmodule BezgelorWorld.E2E.ClientSessionTest do
  @moduledoc """
  End to end through the real world listener with `BezgelorWorld.TestClient`:
  log in, select a character, enter Northern Wilds, and play. Every packet the
  server sends is checked by the real client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{BossWire, TestClient}

  @moduletag timeout: 120_000

  # Tester's spot in Northern Wilds (world 426), near the yetis.
  @position {4150.8, -724.1, -5382.8}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port: parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_world_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_world_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_world_listener)}
  end

  setup do

    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Robot#{System.unique_integer([:positive])}",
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

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  # The mount's ServerEntityCreate (a vehicle unit, BezgelorCore.EntityId): a creature coming into view, such as a
  # yeti respawning after an earlier test, may be created first; its packet stays out of the way.
  defp expect_vehicle_create(client, tries \\ 20) do
    {client, create} = TestClient.expect(client, :server_entity_create, 10_000)
    <<guid::little-32, _::binary>> = create

    cond do
      BezgelorCore.EntityId.type(guid) == :vehicle -> {client, guid}
      tries > 1 -> expect_vehicle_create(client, tries - 1)
      true -> flunk("no vehicle unit created")
    end
  end

  defp log_in(ctx) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
    # The client asks for its characters (NexusForever flow).
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp enter_world(client, character) do
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    # ClientEnteredWorld: the client finished loading.
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    # (Every packet on the way is oracle-checked: allow for a busy spot.)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  test "log in, enter the world and see the zone", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)

    {client, packets} = TestClient.collect(client, 2_000)
    ops = Enum.map(packets, &elem(&1, 0))

    # The zone's creatures around us, and the player's own stats from the zone.
    assert :server_entity_create in ops
    assert :server_entity_properties_update in ops
    assert :server_player_health_update in ops
    TestClient.close(client)
  end

  # Yetis near Tester's spot (neutral: they fight back when hit).
  @yetis [11945, 11948, 51126]

  test "fight a yeti, get hit, die, see the ghost and resurrect, all over the wire", ctx do
    # Wake Here costs copper (Death.wake_here_cost/1) and is refused without it.
    # (The test environment keeps money in memory: `:ability_store` is `:memory` in test_helper.exs.)
    BezgelorWorld.Ability.Wallet.set_memory(ctx.character.id, 1_000)
    # Wake Here is also refused during the death countdown (5 s by default): shorten it, then wait it out below.
    previous_overrides = Application.get_env(:bezgelor_world, :death_overrides)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 500})

    on_exit(fn ->
      if previous_overrides,
        do: Application.put_env(:bezgelor_world, :death_overrides, previous_overrides),
        else: Application.delete_env(:bezgelor_world, :death_overrides)
    end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    player = BezgelorCore.EntityId.player(ctx.character.id)
    zone = {426, 1}
    {x, y, z} = @position

    # A yeti, moved next to us (we have no movement script).
    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    assert yeti, "no yeti near the test position"
    guid = yeti.entity.guid

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(zone, guid, fn c ->
        %{c | entity: %{c.entity | position: {x + 2.0, y, z}}, ai: BezgelorCore.AI.new({x + 2.0, y, z}, wander_enabled: false)}
      end)

    # Select it (ClientEntitySelect) and punch it (ClientCastDefaultAttack).
    client = TestClient.send_packet(client, :client_entity_select, <<guid::little-32>>)
    # It deflects one punch in twenty: then we punch again.
    client =
      BossWire.attack_until_hit(client, player, guid, 30_000, fn client, _n ->
        TestClient.send_packet(client, :client_cast_default_attack, <<1>>)
      end)

    # The yeti fights back: it enters combat, targets us and hits us.
    {client, _} = TestClient.expect(client, :server_entity_aggro_switch, 30_000)
    {client, _} = TestClient.expect(client, :server_player_health_update, 30_000)

    # Down to 1 health: the next hit kills.
    :ok = BezgelorWorld.Zone.Instance.update_entity(zone, player, &%{&1 | health: 1})
    {client, death} = TestClient.expect(client, :server_entity_death_state, 30_000)
    assert <<^player::little-32, _::binary>> = death
    {client, _} = TestClient.expect(client, :server_resurrection_show)

    # The countdown (500 ms here): the client's dialog has no choice to press until it is over.
    Process.sleep(600)

    # Wake Here (ClientResurrectAccept, ResurrectionType 1).
    client =
      TestClient.send_packet(client, :client_resurrect_accept, Wire.resurrect_accept(player, 1))

    {client, alive} = TestClient.expect(client, :server_entity_death_state, 30_000)
    assert <<^player::little-32, _::binary>> = alive
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity(zone, player)
    assert entity.health > 0
    TestClient.close(client)
  end

  # ClientChat (channel 14 bits, chat id u64, wide string, 5-bit format count,
  # then a u16 message id when there are no formats).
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

  test "teleport with a chat command within the world: moved in place behind a loading screen", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Same world, a short hop: no ServerChangeWorld (so no ServerPlayerCreate, whose
    # CharacterCreated event opens the Welcome window), only the loading screen; every
    # packet passes the client's parser (TestClient).
    client = chat(client, "!tele coordinates 4160 -724 -5383")
    {client, _} = TestClient.expect(client, :server_movement_control_remove)
    {client, _} = TestClient.expect(client, :server_entity_command)
    {client, _} = TestClient.expect(client, :server_loading_screen)
    {client, _} = TestClient.expect(client, :server_movement_control)
    {client, packets} = TestClient.collect(client, 500)
    refute Enum.any?(packets, fn {op, _} -> op in [:server_change_world, :server_player_create] end)

    player = BezgelorCore.EntityId.player(ctx.character.id)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity({426, 1}, player)
    {x, _, _} = entity.position
    assert_in_delta x, 4160.0, 1.0
    TestClient.close(client)
  end

  test "teleport with a chat command to another world: the world changes and we enter it again", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Thayd (world 51): ServerChangeWorld and the map entry without ServerPlayerCreate
    # (the client keeps the character; its CharacterCreated event would open the Welcome
    # window), then the client loads: the loading screen drops on ServerInstanceSettings.
    client = chat(client, "!tele coordinates 4260 -809 -2207 51")
    {client, _} = TestClient.expect(client, :server_change_world)
    {client, _} = TestClient.expect(client, :server_instance_settings)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world)
    refute Enum.any?(client.inbox, fn {op, _} -> op == :server_player_create end)

    player = BezgelorCore.EntityId.player(ctx.character.id)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity({51, 1}, player)
    {x, _, _} = entity.position
    assert_in_delta x, 4260.0, 1.0
    TestClient.close(client)
  end

  test "a world change: the communicator action sent while loading is applied and sent as a state change", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    client = chat(client, "!tele coordinates 4260 -809 -2207 51")
    {client, _} = TestClient.expect(client, :server_change_world)
    {client, _} = TestClient.expect(client, :server_instance_settings)

    # The client has no quest list to wait for (ServerQuestInit is login only): it
    # reports the call it rang while loading, then enters.
    action = PacketWriter.new() |> PacketWriter.write_bits(3480, 15) |> PacketWriter.write_bits(1, 1) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_communicator_action, action)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world)
    {client, mentioned} = TestClient.expect(client, :server_quest_state_change)
    assert {3480, 5} = quest_state(mentioned)
    refute Enum.any?(client.inbox, fn {op, _} -> op == :server_quest_init end)
    TestClient.close(client)
  end

  test "accept Reporting for Duty, kill a yeti for it (credit, experience, loot), over the wire", ctx do
    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # ClientQuestAccept: ItemLocation (location 9 bits = 300, none; bag index
    # u32), QuestId 15 bits. Commander Durek is within sight of this spot.
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(3480, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, change} = TestClient.expect(client, :server_quest_state_change)
    # QuestId 3480 (15 bits), State Accepted (1).
    assert <<_::bits>> = change

    player = BezgelorCore.EntityId.player(ctx.character.id)

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    {:ok, :killed, _} = BezgelorWorld.CreatureManager.damage_creature(426, yeti.entity.guid, player, 1_000_000)
    {client, _} = TestClient.expect(client, :server_quest_objective_update)
    {client, _} = TestClient.expect(client, :server_experience_gained)

    # And its loot: pinatas (BezgelorWorld.Zone.Loot), taken below.
    {client, _} = TestClient.expect(client, :server_loot_notify)
    TestClient.close(client)
  end

  # ServerLootNotify: OwnerUnitId 32, ParentUnitId 32, Explosion 1, count 32,
  # then LootItems (LootUnitId 32, Type 32, ItemId 32, Amount 32, 4 flags,
  # RollTime 32, RandomCircuitData 64, RandomGlyphData 32, ItemQuality2Id 32,
  # MasterList count 32 + 78 bits each).
  defp loot_notify(data) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(data)
    {:ok, owner, r} = PacketReader.read_bits(r, 32)
    {:ok, _parent, r} = PacketReader.read_bits(r, 32)
    {:ok, _explosion, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {items, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 32)
        {:ok, type, r} = PacketReader.read_bits(r, 32)
        {:ok, item_id, r} = PacketReader.read_bits(r, 32)
        {:ok, amount, r} = PacketReader.read_bits(r, 32)
        {:ok, can_loot, r} = PacketReader.read_bits(r, 1)
        {:ok, requires_roll, r} = PacketReader.read_bits(r, 1)
        {:ok, _flags, r} = PacketReader.read_bits(r, 2)
        {:ok, _rest, r} = PacketReader.read_bits(r, 32 + 64 + 32 + 32)
        {:ok, masters, r} = PacketReader.read_bits(r, 32)
        r = if masters > 0, do: elem(PacketReader.read_bits(r, 78 * masters), 2), else: r

        {%{id: id, type: type, item_id: item_id, amount: amount, can_loot: can_loot == 1,
           requires_roll: requires_roll == 1}, r}
      end)

    {owner, items}
  end

  test "kill a yeti, see its loot pinatas and vacuum them up, over the wire", ctx do
    # The yeti is hit from afar here; let the vacuum reach it.
    Application.put_env(:bezgelor_world, :loot, %{loot_range: 500.0})
    on_exit(fn -> Application.delete_env(:bezgelor_world, :loot) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    player = BezgelorCore.EntityId.player(ctx.character.id)
    credits = BezgelorDb.Inventory.get_currency(ctx.character.id, :gold)

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0))

    {:ok, :killed, _} = BezgelorWorld.CreatureManager.damage_creature(426, yeti.entity.guid, player, 1_000_000)

    # A PinataLoot unit per drop (oracle-checked), then the notify naming them.
    {client, notify} = TestClient.expect(client, :server_loot_notify)
    {owner, items} = loot_notify(notify)
    assert owner == yeti.entity.guid
    assert [_ | _] = items
    assert Enum.all?(items, & &1.can_loot)

    # Guid 32, Type 6 = 18 (PinataLoot), the guid being the LootUnitId.
    pinatas =
      for {:server_entity_create, <<guid::little-32, type_bits, _::bits>>} <- client.inbox,
          Bitwise.band(type_bits, 0x3F) == 18,
          do: guid

    assert Enum.sort(pinatas) == Enum.sort(Enum.map(items, & &1.id))
    cash = Enum.find(items, &(&1.type == 2))
    assert cash && cash.item_id == 1

    # Vacuum (no payload): every pinata is granted.
    client = TestClient.send_packet(client, :client_loot_vacuum, <<>>)

    client =
      Enum.reduce(items, client, fn _item, client ->
        {client, _} = TestClient.expect(client, :server_loot_grant)
        client
      end)

    # Everything is picked up: the corpse's loot beacon ('v') must go too — the client
    # only clears its loot manager's owner entries on ServerLootRemove (bez-3wt).
    {client, remove} = TestClient.expect(client, :server_loot_remove)
    <<owner_removed::little-32>> = remove
    assert owner_removed == owner

    # Where an item goes follows its kind (#166): a crafting material goes to the supply satchel
    # (Zone.Loot, "gathering and looting fill the satchel"), the rest to the bags. The yeti's loot is
    # rolled, and about one kill in twelve drops a satchel material (pelt, meat, bone): the test used to
    # look for every item in the bags, so it failed on those kills, whatever ran before it.
    satchel = BezgelorWorld.SupplySatchel.load(ctx.character.id)
    bag = BezgelorDb.Inventory.get_items(ctx.character.id, :bag)

    for item <- items, item.type == 0 do
      case BezgelorWorld.SupplySatchel.material_id(item.item_id) do
        nil ->
          assert Enum.any?(bag, &(&1.item_id == item.item_id)), "item #{item.item_id} is not in the bags"

        material ->
          assert Map.get(satchel, material, 0) >= item.amount,
                 "material #{item.item_id} (satchel slot #{material}) is not in the supply satchel: #{inspect(satchel)}"

          refute Enum.any?(bag, &(&1.item_id == item.item_id)), "material #{item.item_id} should not be in the bags"
      end
    end

    TestClient.close(client)
  end

  test "unequip the sword into the bag, over the wire", ctx do
    {:ok, _} =
      %BezgelorDb.Schema.InventoryItem{}
      |> BezgelorDb.Schema.InventoryItem.changeset(%{
        character_id: ctx.character.id,
        item_id: 81346,
        container_type: :equipped,
        bag_index: 0,
        slot: 16,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # ClientItemMove: from Equipped (0) slot 16 to Inventory (1) slot 0.
    move =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(16)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_item_move, move)
    {client, _} = TestClient.expect(client, :server_item_move)
    {client, _} = TestClient.expect(client, :server_entity_visual_update)

    assert [%{container_type: :bag, slot: 0}] = BezgelorDb.Inventory.get_items(ctx.character.id)
    TestClient.close(client)
  end

  test "GM commands: level, item, credits", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # Level 3 -> 4: experience, the Level stat and the new ability.
    client = chat(client, "!character level 4")
    {client, _} = TestClient.expect(client, :server_experience_gained)
    {client, _} = TestClient.expect(client, :server_entity_stat_update_integer)
    {client, _} = TestClient.expect(client, :server_spell_update)

    # (The level up sent ability items too: start from a clean inbox.)
    {client, _} = TestClient.collect(client, 500)
    client = chat(TestClient.clear(client), "!item add 987 2")
    {client, _} = TestClient.expect(client, :server_item_add)
    assert [%{item_id: 987, quantity: 2}] = BezgelorDb.Inventory.get_items(ctx.character.id)

    client = chat(client, "!currency character add credits 500")
    {client, _} = TestClient.expect(client, :server_combat_reward)
    TestClient.close(client)
  end

  # Flight Master Markus in Gallow (Algoroc, world 51): Creature2 3107, TaxiNode 5.
  @gallow {4203.1, -1044.3, -4006.7}

  # Gallow is busy: every creature's ServerEntityCreate goes through the oracle.
  @tag timeout: 300_000
  test "ride a taxi from Gallow to Tremor Ridge, over the wire", ctx do
    # Fly fast so the flight lands within the test.
    Application.put_env(:bezgelor_world, :taxi_flight_speed, 3_000.0)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :taxi_flight_speed) end)

    {x, y, z} = @gallow

    {:ok, character} =
      Characters.update_position(ctx.character, %{
        world_id: 51,
        world_zone_id: 21,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = BezgelorDb.Inventory.modify_currency(character.id, :gold, 1_000)

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = ctx |> log_in() |> TestClient.send_packet(:client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<21::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 200_000)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    markus =
      BezgelorWorld.Zone.Instance.creatures_in_range({51, 1}, @gallow, 20.0)
      |> Enum.find(&(&1.entity.creature_id == 3107))

    # ClientEntityInteract: unit u32, InteractionType 7 bits (0x30 FlightPath).
    interact =
      PacketWriter.new()
      |> PacketWriter.write_uint32(markus.entity.guid)
      |> PacketWriter.write_bits(0x30, 7)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_interact, interact)
    {client, _} = TestClient.expect(client, :server_flight_path_update)

    # ClientPurchaseFlightPath: count u32, TaxiRoute ids (114: Gallow -> Tremor Ridge).
    purchase = PacketWriter.new() |> PacketWriter.write_uint32(1) |> PacketWriter.write_uint32(114) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_purchase_flight_path, purchase)

    {client, _} = TestClient.expect(client, :server_combat_reward)
    {client, _} = TestClient.expect(client, :server_interaction_change)
    {client, _} = TestClient.expect(client, :server_movement_control_remove)

    # The taxi (EntityType 9) appears and the player sits in its passenger seat
    # (Server089B: player, taxi, seat type 1); the taxi then follows the spline.
    player = BezgelorCore.EntityId.player(character.id)
    {client, seat} = TestClient.expect(client, :server089b)
    assert <<^player::little-32, taxi::little-32, _::binary>> = seat
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add)
    {client, _} = TestClient.expect(client, :server_entity_command)
    # It takes off on Gallow's pad: StandState State1 (4).
    {client, takeoff} = expect_stand_state(client, taxi)
    assert takeoff == <<taxi::little-32, 4::little-24>>

    # Its legs, as the server planned them: straight up from the pad, the
    # route's spline, then down onto Tremor Ridge's pad.
    {:ok, flight} =
      BezgelorWorld.Taxi.flight(%{
        hops: [%{route_id: 114, spline_id: 10458}],
        destination: 80,
        origin: 5,
        world_id: 51
      })

    assert [_pad, climb, hop, descent] =
             BezgelorProtocol.TaxiFlight.legs(Map.put(flight, :pad, flight.origin.position), 0)

    {client, up} = expect_command(client, taxi)
    assert same_commands?(up, taxi, BezgelorProtocol.TaxiFlight.path_commands(climb))
    {client, along} = expect_command(client, taxi)
    assert same_commands?(along, taxi, BezgelorProtocol.TaxiFlight.hop_commands(hop.spline))
    {client, down} = expect_command(client, taxi)
    assert same_commands?(down, taxi, BezgelorProtocol.TaxiFlight.path_commands(descent))

    # Coming down: the driver's goodbye and the landing (State0, 3), off the
    # taxi, control back, then the taxi's exit and the taxi gone.
    {client, _} = TestClient.expect(client, :server_taxi_landing, 15_000)
    {client, landing} = expect_stand_state(client, taxi)
    assert landing == <<taxi::little-32, 3::little-24>>
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_remove)
    {client, _} = TestClient.expect(client, :server_entity_death_state)
    {client, _} = TestClient.expect(client, :server_movement_control, 15_000)
    # (Creatures leaving view are destroyed too: the taxi's own.)
    {client, _} = expect_destroy(client, taxi)

    assert BezgelorDb.Inventory.money(character.id)[1] == 1_000 - 531
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity({51, 1}, player)
    {px, _, pz} = entity.position
    assert_in_delta px, 3801.7, 1.0
    assert_in_delta pz, -4550.2, 1.0
    TestClient.close(client)
  end

  # Many creature packets to oracle-check on the way: give it time.
  @tag timeout: 300_000
  test "path log and Northern Wilds episode at entry, path requests and GM path commands", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)
    BezgelorWorld.Path.MemoryStore.reset(ctx.character.id)

    # Everything but the creature stream (checked by the other tests) goes
    # through the client's parser.
    client = log_in(ctx)

    client =
      if client.oracle?,
        do: %{client | oracle?: &(&1 not in [:server_entity_create, :server_entity_command])},
        else: client

    client = enter_world(client, ctx.character)

    # Soldier, nothing earned yet; then Northern Wilds' Soldier episode (8, three
    # holdouts) from the zone, made current.
    {client, init} = TestClient.expect(client, :server_path_initialise)
    assert {:ok, 0, _} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(init), 3)
    {client, episode} = TestClient.expect(client, :server_path_episode_progress)
    assert {:ok, 8, _} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(episode), 14)
    {client, _} = TestClient.expect(client, :server_path_set_current_episode)

    # Activating a locked path: PathChangeNotUnlocked.
    client = TestClient.send_packet(client, :client_path_change_request, <<3>>)
    {client, <<0xA5>>} = TestClient.expect(client, :server_path_change_result)

    # Path XP to level 4: the new total, and the level's ability (Back into the Fray).
    {client, _} = TestClient.collect(client, 300)
    client = chat(TestClient.clear(client), "!path xp 300")
    {client, <<300::little-32>>} = TestClient.expect(client, :server_path_update_xp)
    {client, _} = TestClient.expect(client, :server_spell_update)

    # A holdout completed by GM command: its update, and the mission's path XP.
    client = chat(client, "!path mission complete 33")
    {client, _} = TestClient.expect(client, :server_path_mission_update)
    {client, _} = TestClient.expect(client, :server_path_update_xp)

    stored = BezgelorWorld.Path.MemoryStore.dump(ctx.character.id)
    assert stored.missions[33].completed
    assert stored.entries[0].total_xp > 300
    TestClient.close(client)
  end

  # Commander Durek's camp at the edge of Northern Wilds' supply drop.
  @supply_camp {4400.0, -742.0, -5560.0}

  @tag timeout: 300_000
  test "Scattered Supplies over the wire: communicator call, crates, turn in at Durek", ctx do
    {x, y, z} = @supply_camp

    # Stored in the zone it stands in (597, the map's zone at the camp), so entering the
    # world is no zone change.
    character =
      ctx.character
      |> Ecto.Changeset.change(location_x: x, location_y: y, location_z: z, world_zone_id: 597)
      |> Repo.update!()

    client = ctx |> log_in() |> enter_world(character)
    {client, _} = TestClient.collect(client, 1_000)
    client = TestClient.clear(client)

    # ClientZoneChange (previous 15 bits, new 15 bits) into another Northern
    # Wilds zone: the server-started call 7057 (Northern Wilds, 35) offers Reporting
    # for Duty. 590 is the camp's parent zone: one the player really is in, so the
    # server takes the report where it works zones out from the map
    # (BezgelorProtocol.WorldZone).
    zone_change =
      PacketWriter.new()
      |> PacketWriter.write_bits(597, 15)
      |> PacketWriter.write_bits(590, 15)
      |> PacketWriter.to_binary()

    back =
      PacketWriter.new()
      |> PacketWriter.write_bits(590, 15)
      |> PacketWriter.write_bits(597, 15)
      |> PacketWriter.to_binary()

    decode = fn packets ->
      for {:server_communicator_message, data} <- packets do
        {:ok, id, r} =
          BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

        {:ok, check, _} = BezgelorProtocol.PacketReader.read_bit(r)
        {id, check}
      end
    end

    # One call at a time (calls sent together hide each other in the Datachron): call 5020,
    # Scientist Pristan's, may ring first, 7057 at a following change (here with no gap between
    # calls).
    saved = Application.get_env(:bezgelor_world, :communicator_call_gap_ms)
    Application.put_env(:bezgelor_world, :communicator_call_gap_ms, 0)

    on_exit(fn ->
      if saved == nil,
        do: Application.delete_env(:bezgelor_world, :communicator_call_gap_ms),
        else: Application.put_env(:bezgelor_world, :communicator_call_gap_ms, saved)
    end)

    changes = [zone_change, back, zone_change, back]

    {client, calls} =
      Enum.reduce(changes, {client, []}, fn packet, {client, calls} ->
        client = TestClient.send_packet(client, :client_zone_change, packet)
        {client, packets} = TestClient.collect(client, 1_000)
        {client, calls ++ decode.(packets)}
      end)

    assert {7057, 1} in calls
    client = TestClient.clear(client)

    # The client shows the call and marks the quest Mentioned (ClientCommunicatorAction).
    action = PacketWriter.new() |> PacketWriter.write_bits(3480, 15) |> PacketWriter.write_bits(1, 1) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_communicator_action, action)
    {client, mentioned} = TestClient.expect(client, :server_quest_state_change)
    assert {3480, 5} = quest_state(mentioned)

    # Scattered Supplies (3741) from Commander Durek (11066), nearby.
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(3741, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, accepted} = TestClient.expect(client, :server_quest_state_change)
    assert {3741, 1} = quest_state(accepted)

    # Six Exile Supply Crates (CollectableUnit objects spawned with the world):
    # ClientActivateUnitCast (cast id u32, unit id u32) on each.
    crates =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @supply_camp, 190.0)
      |> Enum.filter(&(&1.entity.creature_id == 12919))
      |> Enum.take(6)

    assert length(crates) == 6

    client =
      crates
      |> Enum.with_index(1)
      |> Enum.reduce(client, fn {crate, n}, client ->
        cast = <<n::little-32, crate.entity.guid::little-32>>
        client = TestClient.send_packet(client, :client_activate_unit_cast, cast)
        {client, update} = TestClient.expect(client, :server_quest_objective_update)
        assert {3741, 0, ^n} = objective_update(update)
        client
      end)

    {client, achieved} = TestClient.expect(client, :server_quest_state_change)
    assert {3741, 2} = quest_state(achieved)

    # ClientQuestComplete: QuestId 15, RewardSelection 15, IsCommunicatorMsg 1.
    complete =
      PacketWriter.new()
      |> PacketWriter.write_bits(3741, 15)
      |> PacketWriter.write_bits(0, 15)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_complete, complete)
    {client, _} = TestClient.expect(client, :server_experience_gained)
    {client, done} = TestClient.expect(client, :server_quest_state_change)
    assert {3741, 3} = quest_state(done)
    TestClient.close(client)
  end

  # The 2026-10-14 finding: the client sends ClientCommunicatorAction while it
  # loads, before ClientEnteredWorld; those used to be dropped, so the call it
  # rang could not be answered. Here the action goes first, then the world entry:
  # the quest list (ServerQuestInit) already shows the Mentioned quest, and the
  # missed call is answered with ClientQuestAccept, no quest giver nearby.
  test "a communicator action sent before ClientEnteredWorld is kept; the missed call is answered", ctx do
    # Far from every quest giver.
    character =
      ctx.character
      |> Ecto.Changeset.change(location_x: 1000.0, location_y: 0.0, location_z: 1000.0)
      |> Repo.update!()

    # The number the login hands the client for the day's rotating quests (QuestLog.init_packet/2).
    daily_seed = BezgelorWorld.Quest.QuestLog.daily_seed()

    client = log_in(ctx)
    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)

    # The quest list comes with the map entry, before the client sends ClientEnteredWorld
    # (it rings calls from the quest states it has; from an empty log it rang calls for
    # quests the player had completed, and could not answer them).
    {client, list} = TestClient.expect(client, :server_quest_init, 5_000)

    # The call for "Reporting for Duty" (3480) engaged, twice (a repeat changes
    # nothing), and one for a quest no call delivers is refused without harm.
    action = fn quest, engaged ->
      PacketWriter.new() |> PacketWriter.write_bits(quest, 15) |> PacketWriter.write_bits(engaged, 1) |> PacketWriter.to_binary()
    end

    client = TestClient.send_packet(client, :client_communicator_action, action.(3480, 1))
    client = TestClient.send_packet(client, :client_communicator_action, action.(3480, 1))
    client = TestClient.send_packet(client, :client_communicator_action, action.(32_000, 1))
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)

    # The early action follows as a state change and is stored.
    {:ok, writer} =
      BezgelorProtocol.Packets.World.ServerQuestList.write(
        %BezgelorProtocol.Packets.World.ServerQuestList{
          completed: [],
          inactive: [],
          active: [],
          daily_random_seed: daily_seed
        },
        PacketWriter.new()
      )

    assert list == PacketWriter.to_binary(writer)
    {client, mentioned} = TestClient.expect(client, :server_quest_state_change)
    assert {3480, 5} = quest_state(mentioned)
    assert %{3480 => %{state: 5}} = BezgelorWorld.Quest.Store.impl().load(character.id) |> Map.new(&{&1.id, &1})

    # The client's missed-call list answers it: ClientQuestAccept, item location 300.
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(3480, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, accepted} = TestClient.expect(client, :server_quest_state_change)
    assert {3480, 1} = quest_state(accepted)
    TestClient.close(client)
  end

  test "a server-started communicator call rings once per stay, not at every zone change", ctx do
    zone_change = fn from, to ->
      PacketWriter.new() |> PacketWriter.write_bits(from, 15) |> PacketWriter.write_bits(to, 15) |> PacketWriter.to_binary()
    end

    calls = fn packets -> for {:server_communicator_message, data} <- packets, do: data end

    # The world entry enters the player's zone (647, BezgelorProtocol.WorldZone.entry_complete/1), and
    # its calls ring then. One call at a time: calls sent together hide each other in the Datachron.
    # The call waits until the client reports the zone it is in (BezgelorProtocol.HeldCalls).
    client = ctx |> log_in() |> enter_world(ctx.character)
    client = TestClient.send_packet(client, :client_zone_change, zone_change.(647, 647))

    # (the zone instance rings it when it gets to the entry, which can take seconds just after it started)
    {client, _call} = TestClient.expect(client, :server_communicator_message)
    {client, packets} = TestClient.collect(client, 1_500)
    assert calls.(packets) == []

    # The client did not engage on the call (no ClientCommunicatorAction): the next zone changes in
    # Northern Wilds don't ring it again, nor another call while it plays. 596 is 647's parent zone
    # (one the player really is in, so the server takes the report where it works zones out from the
    # map, BezgelorProtocol.WorldZone).
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_zone_change, zone_change.(647, 596))
    client = TestClient.send_packet(client, :client_zone_change, zone_change.(596, 647))
    client = TestClient.send_packet(client, :client_zone_change, zone_change.(647, 596))
    {client, _} = TestClient.collect(client, 1_500)
    # The zone instance has handled the three changes when it answers this.
    {:ok, _} =
      BezgelorWorld.Zone.Instance.get_entity(
        {426, 1},
        BezgelorCore.EntityId.player(ctx.character.id)
      )

    {client, packets} = TestClient.collect(client, 500)
    assert calls.(packets) == []
    TestClient.close(client)
  end

  # ServerQuestStateChange: QuestId 15 bits, State u32.
  defp quest_state(data) do
    {:ok, quest, r} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)
    {:ok, state, _} = BezgelorProtocol.PacketReader.read_uint32(r)
    {quest, state}
  end

  # ServerQuestObjectiveUpdate: QuestId 15 bits, ObjectiveIndex u32, Completed u32.
  defp objective_update(data) do
    {:ok, quest, r} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)
    {:ok, index, r} = BezgelorProtocol.PacketReader.read_uint32(r)
    {:ok, completed, _} = BezgelorProtocol.PacketReader.read_uint32(r)
    {quest, index, completed}
  end

  test "unlock the Equivar, summon it from its ability slot, ride it and get off, over the wire", ctx do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    zone = {426, 1}
    player = BezgelorCore.EntityId.player(ctx.character.id)

    # Unlock: the mount spell's ability item, ServerSpellUpdate, ServerUnlockMount.
    client = chat(client, "!mount unlock 2823")
    {client, item} = TestClient.expect(client, :server_item_add)
    {client, _} = TestClient.expect(client, :server_spell_update)
    {client, unlock} = TestClient.expect(client, :server_unlock_mount)
    assert unlock == <<2823::little-24>>
    assert byte_size(item) > 0
    assert BezgelorDb.Collections.get_character_mounts(ctx.character.id) == [2823]

    # The mount button casts it from its Ability slot (256): ClientCastSpell.
    cast =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint16(256)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(TestClient.clear(client), :client_cast_spell, cast)
    # The player's own cast: ServerSpellConfirmCast for client cast 1 (#393).
    {client, confirm} = TestClient.expect(client, :server_spell_confirm_cast)
    assert <<1::little-32, _::binary>> = confirm
    {client, mount} = expect_vehicle_create(client)
    {client, _} = TestClient.expect(client, :server089b)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_add)
    {client, control} = TestClient.expect(client, :server_movement_control)
    assert <<1::little-32, _::bits>> = control
    {client, _} = TestClient.expect(client, :server_entity_faction)

    # Ride: the client moves the mount (ClientEntityCommand SetPosition).
    {x, y, z} = @position
    destination = {x + 20.0, y, z + 5.0}

    move =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3(destination)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, move)
    Process.sleep(300)
    state = GenServer.call(BezgelorWorld.Zone.Instance.via_tuple(426, 1), :get_state)
    # (positions travel as float32)
    assert %{guid: ^mount, position: ridden} = state.player_info[player].mount
    assert near?(ridden, destination)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity(zone, player)
    assert near?(entity.position, destination)

    # Get off (ClientVehicleDisembark).
    {client, _} = TestClient.collect(client, 300)
    client = TestClient.send_packet(TestClient.clear(client), :client_vehicle_disembark, <<>>)
    {client, _} = TestClient.expect(client, :server_vehicle_passenger_remove)

    # Its own client is told it is off the mount (SetPlatform 0, where the mount
    # was) before the passenger and the mount go, else it stays unseen.
    assert Enum.any?(
             client.inbox,
             &match?({:server_entity_command, <<^player::little-32, _::bits>>}, &1)
           )

    # (A wandering creature leaving view can be destroyed first: wait for the mount's.)
    {client, _destroy} = expect_destroy(client, mount)
    TestClient.close(client)
  end

  # The game event stream (F12): a login, a kill, a quest and a logout over the
  # wire produce the expected rows (the test sink keeps them in memory).
  test "the event stream records the session, the kill, the quest and the logout", ctx do
    alias Bezgelor.Events.Sink.Memory
    cid = ctx.character.id

    client = ctx |> log_in() |> enter_world(ctx.character)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(3480, 15)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_quest_accept, accept)
    {client, _} = TestClient.expect(client, :server_quest_state_change)

    player = BezgelorCore.EntityId.player(cid)

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    {:ok, :killed, _} = BezgelorWorld.CreatureManager.damage_creature(426, yeti.entity.guid, player, 1_000_000)
    {client, _} = TestClient.expect(client, :server_quest_objective_update)

    {client, _} = TestClient.expect(client, :server_experience_gained)
    TestClient.close(client)

    # The connection notices the close, leaves the world and logs out.
    wait = fn wait, n ->
      Bezgelor.Events.flush()

      if Memory.events(account_id: ctx.account.id, type: "session.disconnected") == [] and n > 0 do
        Process.sleep(100)
        wait.(wait, n - 1)
      end
    end

    wait.(wait, 100)
    types = Memory.events(character_id: cid) |> Enum.map(& &1.type)

    # (Turning a quest in is covered by BezgelorWorld.Events.ZoneEventsTest.)
    for type <- ~w(session.world_entered quest.accepted combat.kill achievement.completed session.logout),
        do: assert(type in types, "#{type} missing from #{inspect(types)}")

    [kill] = Memory.events(character_id: cid, type: "combat.kill")
    assert kill.world_id == 426 and kill.subject_type == "creature"

    [logout] = Memory.events(character_id: cid, type: "session.logout")
    assert logout.account_id == ctx.account.id
    assert logout.data["reason"] in ["closed", "disconnect"]
    assert is_integer(logout.data["played_s"])

    assert [_] = Memory.events(account_id: ctx.account.id, type: "session.disconnected")
    assert Enum.any?(Memory.rollups(type: "combat.damage_dealt", scope: "character", scope_key: Integer.to_string(cid)))
  end

  defp expect_destroy(client, guid) do
    {client, destroy} = TestClient.expect(client, :server_entity_destroy)

    case destroy do
      <<^guid::little-32, _::bits>> -> {client, destroy}
      _other -> expect_destroy(client, guid)
    end
  end

  # The next ServerEntityStandState for `guid` (others are skipped: a creature in view sends its own, as
  # when an ambient emote ends).
  defp expect_stand_state(client, guid) do
    {client, state} = TestClient.expect(client, :server_entity_stand_state, 15_000)

    case state do
      <<^guid::little-32, _::bits>> -> {client, state}
      _other -> expect_stand_state(client, guid)
    end
  end

  # The next ServerEntityCommand for `guid` (others are skipped).
  defp expect_command(client, guid) do
    {client, command} = TestClient.expect(client, :server_entity_command, 15_000)

    case command do
      <<^guid::little-32, _::bits>> -> {client, command}
      _other -> expect_command(client, guid)
    end
  end

  # A ServerEntityCommand payload is `commands` for `guid` (all but its time).
  defp same_commands?(payload, guid, commands) do
    expected = BezgelorProtocol.CreatureMovement.encode(guid, commands)
    binary_part(payload, 8, byte_size(payload) - 8) == binary_part(expected, 8, byte_size(expected) - 8)
  end

  defp near?({a, b, c}, {x, y, z}), do: abs(a - x) + abs(b - y) + abs(c - z) < 0.01
end
