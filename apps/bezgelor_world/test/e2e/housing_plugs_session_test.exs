defmodule BezgelorWorld.E2E.HousingPlugsSessionTest do
  @moduledoc """
  Housing plugs end to end with a headless client (every packet the server
  sends is checked by the real client's parser): a level 14 Mining character
  with credits goes home, places a Mineral Deposit plug with the client's
  ClientHousingPlugUpdate (charged the plug's price), the plot is built, its
  four ore nodes stand on the plot, the character gathers one with
  ClientActivateUnit (loot pinatas, the supply satchel, Mining XP); placing a
  usable decor sends ServerHousingAttachUnitToDecorItem; standing in the house
  with buff decor puts the interior buffs on without a packet the client
  rejects. (Decay and Repair are in the zone-level plug flow test.)
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Housing, Instances, SupplySatchel, TestClient, Tradeskills}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @position {4150.8, -724.1, -5382.8}
  @house 1229
  @mining_plot 2
  @mining_plot_info 167
  @mining_plug 25
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_housing_plugs_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_housing_plugs_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_housing_plugs_listener)}
  end

  setup do
    env = [housing_build_ms: 40, housing_buff_tick_ms: 100, housing_rest_seconds_per_tick: 3600, gm_commands_for_all: true]
    old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
    Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

    on_exit(fn ->
      for {k, v} <- old, do: if(v == nil, do: Application.delete_env(:bezgelor_world, k), else: Application.put_env(:bezgelor_world, k, v))
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp new_character do
    email = "plug#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()
    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Planter" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 14,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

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

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, <<rid::little-64, _::binary>>} = TestClient.expect(client, :server_housing_basics, 30_000)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {loaded(client), rid}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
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

  defp u32s(values), do: values |> Enum.reduce(PacketWriter.new(), &PacketWriter.write_uint32(&2, &1)) |> PacketWriter.to_binary()
  defp f(w, v), do: PacketWriter.write_float32_bits(w, v)
  defp bits(w, v, n), do: PacketWriter.write_bits(w, v, n)

  # ClientHousingPlugUpdate (0x0510): identity, plot info, plug, facing, plot flags, operation (3 bits),
  # then five slots of five u32 tier counts.
  defp plug_update(rid, plug, operation, plot_info \\ @mining_plot_info) do
    w = PacketWriter.new() |> bits(1, 14) |> bits(rid, 64) |> bits(plot_info, 32) |> bits(plug, 32) |> bits(2, 32) |> bits(0, 32) |> bits(operation, 3)
    Enum.reduce(1..25, w, fn _, w -> bits(w, 0, 32) end) |> PacketWriter.to_binary()
  end

  # ClientHousingDecorUpdate Change (1) of one free-placed decor (the client's layout).
  defp decor_update(rid, decor_id, info, {x, y, z}) do
    PacketWriter.new()
    |> bits(1, 3)
    |> bits(1, 32)
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(decor_id, 64)
    |> bits(4, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(0x7FFF_FFFF, 32)
    |> f(1.0)
    |> f(x)
    |> f(y)
    |> f(z)
    |> f(0.0)
    |> f(0.0)
    |> f(0.0)
    |> f(1.0)
    |> bits(info, 32)
    |> bits(0, 32)
    |> bits(0, 64)
    |> bits(0, 14)
    |> bits(0, 1)
    |> PacketWriter.to_binary()
  end

  defp poll(fun, timeout \\ 5_000) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      Process.sleep(25)
      fun.()
    end)
    |> Enum.find(fn v -> v || System.monotonic_time(:millisecond) > deadline end)
  end

  defp nodes(rid), do: elem(Housing.call_zone(rid, {:plug_nodes, @mining_plot}), 1)

  test "place a mining plug, gather its node; usable decor; interior buffs" do
    port = TcpListener.get_port(:e2e_housing_plugs_listener)
    who = new_character()
    cid = who.character.id

    {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 50_000)
    {:ok, _} = Tradeskills.learn(%{id: cid, name: who.character.name}, 13, 0)

    # Mining needs a Laser Pickaxe in the tool slot (Novice's, EquippedItem 6)
    {:ok, model} = cid |> BezgelorWorld.Inventory.load() |> BezgelorWorld.Inventory.create(12_631, 1, :admin)
    {:ok, _} = BezgelorWorld.Inventory.commit(model)
    pickaxe = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == 12_631))
    {:ok, _} = BezgelorDb.Inventory.move_item(pickaxe, :equipped, 0, 6)

    {client, rid} = enter(port, who)
    client = chat(client, "!house")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @house
    {client, _} = TestClient.expect(client, :server_housing_plots)
    client = loaded(client)

    # The plug costs 10,000 credits (the plug's Money row); the plot is built.
    client = TestClient.send_packet(client, :client_housing_plug_update, plug_update(rid, @mining_plug, 1))
    {client, _} = TestClient.expect(client, :server_housing_plots)
    {client, _} = TestClient.expect(client, :server_housing_build_state)
    assert BezgelorDb.Inventory.money(cid)[1] == 40_000
    assert [_, _, _, _] = poll(fn -> match?([_, _, _, _], nodes(rid)) && nodes(rid) end)

    # Gather a node: pinatas, the satchel, Mining XP.
    [node | _] = nodes(rid)
    key = Enum.find_value(Instances.list(), fn i -> if Map.has_key?(i.occupants, cid), do: i.key end)
    player = BezgelorCore.EntityId.player(cid)
    :ok = Instance.player_moved(key, player, node.position, {0.0, 0.0, 0.0})
    client = TestClient.send_packet(client, :client_activate_unit, u32s([node.guid]))
    {client, _} = TestClient.expect(client, :server_loot_notify, 30_000)
    client = TestClient.send_packet(client, :client_loot_vacuum, <<>>)
    {client, _} = TestClient.expect(client, :server_supply_satchel_update, 30_000)
    assert SupplySatchel.count(SupplySatchel.load(cid), 81_821) >= 2
    assert %{xp: xp} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == 13))
    assert xp > 0

    # Usable decor: its prop stands, the client is told which unit is the decor's.
    {info, _creature} =
      Enum.find(
        for(d <- BezgelorData.Housing.decor_list(), d.housingDecorTypeId == 4, d.creature2IdActiveProp > 0, BezgelorWorld.Housing.Props.display_info(d.creature2IdActiveProp), do: {d.id, d.creature2IdActiveProp}),
        fn _ -> true end
      )

    client = chat(client, "!house decor add #{info} 1")
    {client, _} = TestClient.expect(client, :server_housing_residence_decor)
    [decor] = Enum.filter(Db.load(rid).decor, &(&1.decor_info_id == info))
    client = TestClient.send_packet(client, :client_housing_decor_update, decor_update(rid, decor.id, info, {40.0, -700.0, -110.0}))
    {client, _} = TestClient.expect(client, :server_housing_residence_decor)
    {client, _} = TestClient.expect(client, :server_housing_attach_unit_to_decor_item)

    # Buff decor and standing in the house: the interior buffs go on (the client parses whatever is sent).
    {buff_info, buff_spell} =
      Enum.find(for(d <- BezgelorData.Housing.decor_list(), d.housingDecorTypeId == 4, s = d.spell4IdInteriorBuff, s > 0 and s < 0xFFFF_FFFF, do: {d.id, s}), fn _ -> true end)

    client = chat(client, "!house decor add #{buff_info} 1")
    {client, _} = TestClient.expect(client, :server_housing_residence_decor)
    [bdecor] = Enum.filter(Db.load(rid).decor, &(&1.decor_info_id == buff_info and &1.decor_type == 0))
    client = TestClient.send_packet(client, :client_housing_decor_update, decor_update(rid, bdecor.id, buff_info, {60.0, -700.0, -110.0}))
    {client, _} = TestClient.expect(client, :server_housing_residence_decor)

    :ok = Instance.player_moved(key, player, {-30_465.0, -1221.0, -30_464.0}, {0.0, 0.0, 0.0})
    assert poll(fn -> match?({:ok, %{^player => %{spells: [^buff_spell]}}}, Housing.call_zone(rid, :interior)) end, 10_000)
    {client, _} = TestClient.collect(client, 500)

    TestClient.close(client)
  end

  test "place the main house on plot 0: Starting (3), then the client's finished state (4), never 1; coming back loads" do
    port = TcpListener.get_port(:e2e_housing_plugs_listener)
    who = new_character()
    cid = who.character.id

    {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 50_000_000)

    {client, rid} = enter(port, who)
    client = chat(client, "!house")
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    {client, plots} = TestClient.expect(client, :server_housing_plots)

    # The map entry: the Construction Yard at rest (4) on plot 0, the loading gate opens.
    plots = BezgelorWorld.HousingDecode.plots(plots)
    assert %{plug: 531, state: 4} = Enum.find(plots, &(&1.index == 0))
    assert BezgelorWorld.HousingDecode.loadable?(plots)
    client = loaded(client)

    # Cozy Granok House (plug 293) on plot 0 (HousingPlotInfo 165).
    client = TestClient.send_packet(client, :client_housing_plug_update, plug_update(rid, 293, 1, 165))
    {client, started} = TestClient.expect(client, :server_housing_plots)
    assert %{plug: 293, state: 3} = started |> BezgelorWorld.HousingDecode.plots() |> Enum.find(&(&1.index == 0))
    {client, build} = TestClient.expect(client, :server_housing_build_state)
    assert %{plot_index: 0, state: 3} = BezgelorWorld.HousingDecode.build_state(build)

    # The build finishes.
    {client, done} = TestClient.expect(client, :server_housing_plots)
    assert %{plug: 293, state: 4} = done |> BezgelorWorld.HousingDecode.plots() |> Enum.find(&(&1.index == 0))
    {client, build} = TestClient.expect(client, :server_housing_build_state)
    assert %{plot_index: 0, state: 4} = BezgelorWorld.HousingDecode.build_state(build)
    assert %{build_state: 4} = Enum.find(Db.load(rid).plots, &(&1.index == 0))

    TestClient.close(client)

    # Coming back: the house is at rest, the plots pass the client's loading gate.
    {client, rid2} = enter(port, who)
    assert rid2 == rid
    client = chat(client, "!house")
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    {client, plots} = TestClient.expect(client, :server_housing_plots)
    plots = BezgelorWorld.HousingDecode.plots(plots)
    assert %{plug: 293, state: 4} = Enum.find(plots, &(&1.index == 0))
    assert BezgelorWorld.HousingDecode.loadable?(plots)

    TestClient.close(client)
  end
end
