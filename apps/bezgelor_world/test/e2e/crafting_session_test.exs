defmodule BezgelorWorld.E2E.CraftingSessionTest do
  @moduledoc """
  End to end through the real world listener with `BezgelorWorld.TestClient`
  (every packet the server sends is checked by the real client's parser):
  in Gallow (Algoroc), learn Relic Hunter and Technologist at the trainer
  message, gather a Standard Relic Node and Yellowbell plants, vacuum the
  materials into the supply satchel, and auto-craft Yellowbell Serum
  (Technologist schematic 2958: 2 Standard Omni-Plasm + 5 Yellowbell) at the
  Gallow Crafting Station.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{Inventory, SupplySatchel, TestClient, Tradeskills}
  alias BezgelorWorld.Crafting.QuestMaterials
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  # The Gallow Crafting Station (Creature2 21793, a Simple object)
  @station {4205.015, -1041.89, -3980.783}
  @relic_node 26_369
  @yellowbells [23_274, 27_924]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_crafting_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_crafting_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_crafting_listener)}
  end

  defp new_character(overrides \\ %{}) do
    email = "craft#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {x, y, z} = @station

    {:ok, character} =
      Characters.create_character(
        account.id,
        Map.merge(
          %{
            realm_id: realm.id,
            name: "Crafter#{System.unique_integer([:positive])}",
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
          },
          Map.new(overrides)
        )
      )

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp u32s(values), do: values |> Enum.reduce(PacketWriter.new(), &PacketWriter.write_uint32(&2, &1)) |> PacketWriter.to_binary()

  defp chat_lines(packets) do
    for {:server_chat, payload} <- packets do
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

  defp give(cid, item_id, count) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, count, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp maybe_save_quest(cid, quest, state) do
    if state,
      do: MemoryStore.save_quest(cid, %{id: quest, state: state, flags: 2, objectives: [0], reset: nil})
  end

  defp log_in(port, who, cid) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(who.account.id, who.session_key, who.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(cid) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {client, _} = TestClient.expect(client, :server_professions_load, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<21::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 300_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp finish_pass?(payload) do
    {:ok, pass, _} = PacketReader.read_bits(PacketReader.new(payload), 1)
    pass == 1
  end

  defp gather(client, player, node) do
    :ok = Instance.player_moved({51, 1}, player, node.entity.position, {0.0, 0.0, 0.0})
    client = TestClient.send_packet(client, :client_activate_unit, u32s([node.entity.guid]))
    # The node goes, its yield drops as pinatas (farming has no XP in the client
    # tables; relic hunting's comes as ServerProfessionUpdate), then the
    # materials are vacuumed into the satchel
    {client, _} = TestClient.expect(client, :server_loot_notify, 30_000)
    client = TestClient.send_packet(client, :client_loot_vacuum, <<>>)
    {client, _} = TestClient.expect(client, :server_supply_satchel_update, 30_000)
    {client, _} = TestClient.collect(client, 300)
    TestClient.clear(client)
  end

  test "learn, gather, satchel, craft", %{port: port} do
    who = new_character()
    cid = who.character.id
    player = BezgelorCore.EntityId.player(cid)

    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(who.account.id, who.session_key, who.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(cid) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {client, _} = TestClient.expect(client, :server_professions_load, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<21::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 300_000)
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)

    # -- the trainer: Relic Hunter and Technologist (ClientTradeskillLearn learn, drop) --
    client = TestClient.send_packet(client, :client_tradeskill_learn, u32s([18, 0]))
    {client, _} = TestClient.expect(client, :server_profession_update)
    client = TestClient.send_packet(client, :client_tradeskill_learn, u32s([16, 0]))
    {client, _} = TestClient.expect(client, :server_profession_update)
    assert %{18 => 1, 16 => 1} = Map.take(Tradeskills.tiers(cid), [16, 18])

    # Relic hunting needs a Relic Blaster in the tool slot (Novice's, EquippedItem 6); farming needs no tool
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(17_978, 1, :admin)
    {:ok, _} = Inventory.commit(model)
    blaster = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == 17_978))
    {:ok, _} = BezgelorDb.Inventory.move_item(blaster, :equipped, 0, 6)

    nodes = Instance.creatures_in_range({51, 1}, @station, 400.0)
    by_distance = fn list -> Enum.sort_by(list, &BezgelorWorld.Interaction.distance(&1.entity.position, @station)) end

    # -- gather: a relic node, then Yellowbell until there are 5 --
    relic = nodes |> Enum.filter(&(&1.entity.creature_id == @relic_node)) |> by_distance.() |> hd()
    client = gather(client, player, relic)
    assert SupplySatchel.count(SupplySatchel.load(cid), 14_781) >= 2
    assert %{xp: 50} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == 18))

    yellowbells = nodes |> Enum.filter(&(&1.entity.creature_id in @yellowbells)) |> by_distance.()
    assert yellowbells != []

    client =
      Enum.reduce_while(yellowbells, client, fn node, client ->
        if SupplySatchel.count(SupplySatchel.load(cid), 14_426) >= 5,
          do: {:halt, client},
          else: {:cont, gather(client, player, node)}
      end)

    assert SupplySatchel.count(SupplySatchel.load(cid), 14_426) >= 5

    # -- craft at the station: ClientCraftingCraftItemAutoCraft (cast, station, schematic, count) --
    :ok = Instance.player_moved({51, 1}, player, @station, {0.0, 0.0, 0.0})
    station = Instance.creatures_in_range({51, 1}, @station, 10.0) |> Enum.find(&(&1.entity.creature_id == 21_793))
    assert station, "the Gallow Crafting Station is not spawned"

    client = TestClient.send_packet(client, :client_crafting_craft_item_auto_craft, u32s([1, station.entity.guid, 2958, 1]))
    {client, _} = TestClient.expect(client, :server_crafting_finish, 30_000)

    assert cid |> Inventory.load() |> Inventory.item_count(14_978) == 5
    assert %{xp: 10} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == 16))
    TestClient.close(client)
  end

  test "Basic Rune Crafting warns before the step is accepted, once a session, on both sides", %{port: port} do
    for {faction, prequel, quest} <- [{167, 9_096, 9_097}, {166, 9_100, 9_101}] do
      who = new_character(%{level: 15, faction_id: faction})
      cid = who.character.id
      on_exit(fn -> MemoryStore.reset(cid) end)
      MemoryStore.save_quest(cid, %{id: prequel, state: 3, flags: 2, objectives: [0], reset: nil})
      give(cid, 78_093, 2)
      give(cid, 78_096, 1)

      player = BezgelorCore.EntityId.player(cid)
      client = log_in(port, who, cid)
      :ok = Instance.player_moved({51, 1}, player, @station, {0.0, 0.0, 0.0})
      station = Instance.creatures_in_range({51, 1}, @station, 10.0) |> Enum.find(&(&1.entity.creature_id == 21_793))
      assert station

      client =
        TestClient.send_packet(client, :client_crafting_craft_item_auto_craft, u32s([1, station.entity.guid, 3527, 1]))

      {client, packets} = TestClient.collect(client, 1_000)
      assert Enum.any?(packets, fn {op, payload} -> op == :server_crafting_finish and not finish_pass?(payload) end)
      assert chat_lines(packets) == [QuestMaterials.warning()]
      assert cid |> Inventory.load() |> Inventory.item_count(78_093) == 2
      assert cid |> Inventory.load() |> Inventory.item_count(78_096) == 1
      assert cid |> Inventory.load() |> Inventory.item_count(78_251) == 0
      client = TestClient.clear(client)

      client =
        TestClient.send_packet(client, :client_crafting_craft_item_auto_craft, u32s([1, station.entity.guid, 3527, 1]))

      {client, packets} = TestClient.collect(client, 1_000)
      assert Enum.any?(packets, fn {op, payload} -> op == :server_crafting_finish and finish_pass?(payload) end)
      assert chat_lines(packets) == []
      assert cid |> Inventory.load() |> Inventory.item_count(78_251) == 1
      client = TestClient.clear(client)
      TestClient.close(client)

      # accepted after a warning is refused as before, with the old line
      who2 = new_character(%{level: 15, faction_id: faction})
      cid2 = who2.character.id
      on_exit(fn -> MemoryStore.reset(cid2) end)
      MemoryStore.save_quest(cid2, %{id: prequel, state: 3, flags: 2, objectives: [0], reset: nil})
      MemoryStore.save_quest(cid2, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})
      give(cid2, 78_093, 2)
      give(cid2, 78_096, 1)
      player2 = BezgelorCore.EntityId.player(cid2)
      client2 = log_in(port, who2, cid2)
      :ok = Instance.player_moved({51, 1}, player2, @station, {0.0, 0.0, 0.0})

      client2 =
        TestClient.send_packet(client2, :client_crafting_craft_item_auto_craft, u32s([1, station.entity.guid, 3527, 1]))

      {client2, packets2} = TestClient.collect(client2, 1_000)
      assert Enum.any?(packets2, fn {op, payload} -> op == :server_crafting_finish and not finish_pass?(payload) end)
      assert chat_lines(packets2) == [QuestMaterials.message()]
      assert cid2 |> Inventory.load() |> Inventory.item_count(78_093) == 2
      TestClient.close(client2)
    end
  end

end
