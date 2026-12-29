defmodule BezgelorWorld.E2E.CombatLoopSessionTest do
  @moduledoc """
  The whole combat loop over the wire with the headless client, for three
  classes (Warrior, Esper, Spellslinger), every server packet checked by the
  real client's parser:

    1. **pull** a yeti with a class ability (ClientCastSpell): it takes damage
       (combat log) and turns on us (ServerEntityAggroSwitch);
    2. **fight** it down and **kill** it (its death state, loot notify);
    3. **loot** the pinatas (vacuum, a grant each);
    4. **die** to a second yeti (death state, the resurrection dialog, the
       durability loss on equipped gear);
    5. **resurrect** with Wake Here (alive again, health back);
    6. **repair** at Gallow's armorer (a relog to Algoroc; the item back to full).
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{BossWire, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 900_000

  # Northern Wilds (world 426), near the yetis.
  @nw {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]
  # Gallow (Algoroc, world 51): Armorer Thaako (21264).
  @armorer {4201.2, -1042.0, -3977.0}
  @chest 81_359

  # Each class's level 1 builder (Spell4Base).
  @builders %{1 => 18309, 3 => 19102, 7 => 27638}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_combat_loop_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_combat_loop_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_combat_loop_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    # Pinatas fall around the corpse; let the vacuum reach them all.
    Application.put_env(:bezgelor_world, :loot, %{loot_range: 500.0})
    on_exit(fn -> Application.delete_env(:bezgelor_world, :loot) end)
    :ok
  end

  defp player(class) do
    email = "loop#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @nw

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Loop#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: class,
        level: 6,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = Db.modify_currency(character.id, :gold, 500_000)

    chest =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        character_id: character.id,
        item_id: @chest,
        container_type: :equipped,
        bag_index: 0,
        slot: 0,
        quantity: 1,
        max_stack: 1,
        durability: 100
      })
      |> Repo.insert!()

    %{account: account, email: email, session_key: session_key, character: character, chest: chest, zone: 647}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      # Moving creatures send many entity commands; they're oracle-tested on their own.
      |> TestClient.skip_oracle([:server_entity_command])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 120_000)
    client = TestClient.send_packet(client, :client_entered_world, <<p.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 180_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # ClientCastSpell: client cast id, bag index, target, button pressed.
  defp cast(client, n, bag_index, target) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(n)
      |> PacketWriter.write_uint16(bag_index)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_cast_spell, payload)
  end

  defp interact(client, unit, type) do
    payload = PacketWriter.new() |> PacketWriter.write_uint32(unit) |> PacketWriter.write_bits(type, 7) |> PacketWriter.to_binary()
    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  defp repair_all(client), do: TestClient.send_packet(client, :client_repair_items, <<0::little-64, 0::little-64, 0::little-64>>)

  defp loot_notify(data) do
    r = PacketReader.new(data)
    {:ok, owner, r} = PacketReader.read_bits(r, 32)
    {:ok, _parent, r} = PacketReader.read_bits(r, 32)
    {:ok, _explosion, r} = PacketReader.read_bits(r, 1)
    {:ok, count, _} = PacketReader.read_bits(r, 32)
    {owner, count}
  end

  # A live yeti near us, moved `distance` in front of the player and standing still.
  defp yeti_in_front(character, distance, health, exclude \\ []) do
    zone = {426, 1}
    player = BezgelorCore.EntityId.player(character.id)
    {:ok, entity} = Instance.get_entity(zone, player)
    {x, y, z} = entity.position
    yaw = case entity.rotation do
      {yaw, _, _} when is_number(yaw) -> yaw
      _ -> 0.0
    end

    front = {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @nw, 200.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0 and &1.entity.guid not in exclude))

    assert yeti, "no live yeti near the test position"

    :ok =
      Instance.update_creature(zone, yeti.entity.guid, fn c ->
        %{c | entity: %{c.entity | position: front, health: health, max_health: max(c.entity.max_health || health, health)},
          ai: BezgelorCore.AI.new(front, wander_enabled: false)}
      end)

    yeti.entity.guid
  end

  defp loop(ctx, class) do
    p = player(class)
    client = enter(ctx.port, p)
    zone = {426, 1}
    guid = BezgelorCore.EntityId.player(p.character.id)
    builder = Map.fetch!(@builders, class)
    bag_index = Enum.find_index(AbilityPackets.abilities(p.character), &(&1 == builder))
    assert bag_index, "builder #{builder} not in the class's ability list"

    # 1. Pull.
    yeti = yeti_in_front(p.character, 4.0, 400)
    client = TestClient.send_packet(client, :client_entity_select, <<yeti::little-32>>)
    # (It deflects one attack in twenty: then the builder is cast again. 2 to 12 are the casts below.)
    client =
      BossWire.attack_until_hit(client, guid, yeti, 60_000, fn client, n ->
        cast(client, if(n == 1, do: 1, else: 100 + n), bag_index, yeti)
      end)

    {client, _} = TestClient.expect(client, :server_entity_aggro_switch, 60_000)

    # 2. Fight it down (a builder every 1.6 s) and kill it.
    client =
      Enum.reduce_while(2..12, client, fn n, client ->
        case Instance.get_creature(zone, yeti) do
          %{ai: %{state: :dead}} ->
            {:halt, client}

          creature ->
            # Keep it in front of us (it can be knocked around).
            if n == 8, do: :ok = Instance.update_creature(zone, yeti, &%{&1 | entity: %{&1.entity | health: 1}})
            _ = creature
            client = cast(client, n, bag_index, yeti)
            {client, _} = TestClient.collect(client, 1_600)
            {:cont, client}
        end
      end)

    {client, death} = TestClient.expect(client, :server_entity_death_state, 60_000)
    assert <<^yeti::little-32, _::bits>> = death
    {client, notify} = TestClient.expect(client, :server_loot_notify, 60_000)
    {owner, items} = loot_notify(notify)
    assert owner == yeti and items > 0

    # 3. Loot.
    client = TestClient.send_packet(client, :client_loot_vacuum, <<>>)

    client =
      Enum.reduce(1..items, client, fn _, client ->
        {client, _} = TestClient.expect(client, :server_loot_grant, 60_000)
        client
      end)

    # 4. Die to a second yeti.
    killer = yeti_in_front(p.character, 3.0, 1_000_000, [yeti])
    Instance.creature_enter_combat(zone, killer, guid)
    {client, _} = TestClient.expect(client, :server_player_health_update, 60_000)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
    {client, dead} = TestClient.expect(client, :server_entity_death_state, 60_000)
    assert <<^guid::little-32, _::bits>> = dead
    {client, _} = TestClient.expect(client, :server_resurrection_show, 30_000)
    {client, update} = TestClient.expect(client, :server_item_durability_update, 30_000)
    assert <<_id::little-64, durability::little-float-32>> = update
    assert durability < 1.0

    # 5. Wake Here.
    client =
      TestClient.send_packet(client, :client_resurrect_accept, Wire.resurrect_accept(guid, 1))

    {client, alive} = TestClient.expect(client, :server_entity_death_state, 30_000)
    assert <<^guid::little-32, _::bits>> = alive
    {:ok, entity} = Instance.get_entity(zone, guid)
    assert entity.health > 0
    assert Repo.get(InventoryItem, p.chest.id).durability < 100
    TestClient.close(client)

    # The server stores where the player logged out when the connection ends, and drops the session
    # last (BezgelorProtocol.Connection.terminate/2): wait for that, or it overwrites the place below.
    BezgelorWorld.TestHelpers.wait_until(
      fn -> BezgelorWorld.WorldManager.get_session(p.account.id) == nil end,
      10_000
    )

    # 6. Repair at Gallow's armorer.
    {:ok, _} =
      Characters.update_position(Characters.get_character(p.character.id), %{
        world_id: 51,
        world_zone_id: 21,
        location_x: elem(@armorer, 0),
        location_y: elem(@armorer, 1),
        location_z: elem(@armorer, 2)
      })

    client = enter(ctx.port, %{p | zone: 21})

    armorer =
      Instance.creatures_in_range({51, 1}, @armorer, 25.0)
      |> Enum.find(&(&1.entity.creature_id == 21_264))
      |> Map.fetch!(:entity)
      |> Map.fetch!(:guid)

    client = interact(client, armorer, 0x31)
    {client, _} = TestClient.expect(client, :server_vendor_items_updated, 60_000)
    client = repair_all(client)
    {client, _} = TestClient.expect(client, :server_item_durability_update, 60_000)
    {client, _} = TestClient.expect(client, :server_repair_completed, 60_000)
    assert Repo.get(InventoryItem, p.chest.id).durability == 100
    TestClient.close(client)
  end

  test "Warrior: pull, fight, kill, loot, die, resurrect, repair", ctx, do: loop(ctx, 1)
  test "Esper: pull, fight, kill, loot, die, resurrect, repair", ctx, do: loop(ctx, 3)
  test "Spellslinger: pull, fight, kill, loot, die, resurrect, repair", ctx, do: loop(ctx, 7)
end
