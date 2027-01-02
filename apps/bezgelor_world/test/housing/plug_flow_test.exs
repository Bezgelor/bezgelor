defmodule BezgelorWorld.Housing.PlugFlowTest do
  @moduledoc """
  Plugs through the real residence zone instance and the database: a harvest
  plug is paid for (credits from its HousingContributionInfo), built, and its
  nodes stand on the plot; the owner and neighbours harvest them with the
  ordinary harvest flow (a visitor may not), a neighbour's yield is split with
  the owner by mail and told with ServerHousingHarvestItemsSentToOwner; upkeep
  runs out (the nodes go), the client's Repair pays and starts again; decor
  buffs and the rested bonus work inside the house; usable decor spawns its
  prop and tells the client with ServerHousingAttachUnitToDecorItem.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Crafting, Housing, Instances, Tradeskills}
  alias BezgelorWorld.Housing.{Commands, Plugs, Rules, Wishes}
  alias BezgelorWorld.Scripts.Housing.{Blessings, ContainmentUnit, CorruptedLaboratory, FireworkLauncher, HoboTrain, TikiLounge, TrainingGrounds, WishingWell}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{HousingDoors, HousingPlugs, Instance, InstanceSupervisor}

  @open 625
  @mining_plot_info 167
  @mining_plot 2
  @mining_plug 25
  @datascape 1333

  setup do
    {:ok, account} = Accounts.create_account("plug#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "PlugRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    # (a visitor of another account: the owner's other characters are roommates)
    {:ok, other} = Accounts.create_account("plugv#{System.unique_integer([:positive])}@test.com", "password123")

    make = fn prefix, account ->
      {:ok, c} =
        Characters.create_character(account.id, %{
          realm_id: realm.id,
          name: "#{prefix}#{System.unique_integer([:positive])}",
          sex: 0,
          race: 1,
          class: 1,
          faction_id: 166,
          level: 14,
          world_id: @open,
          world_zone_id: 0,
          location_x: 10.0,
          location_y: 20.0,
          location_z: 30.0
        })

      c
    end

    owner = make.("Owner", account)
    visitor = make.("Visitor", other)

    # Fast builds and a short upkeep for the test, a quick interior tick, a rest tick worth an hour.
    env = [housing_build_ms: 40, housing_buff_tick_ms: 40, housing_rest_seconds_per_tick: 3600]
    old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
    Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

    on_exit(fn ->
      for {k, v} <- old, do: if(v == nil, do: Application.delete_env(:bezgelor_world, k), else: Application.put_env(:bezgelor_world, k, v))
      Application.delete_env(:bezgelor_world, :housing_upkeep_seconds)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{connection_type: :world, state: :authenticated, buffer: <<>>, session_data: %{account_id: account.id}}
    {:ok, owner: owner, visitor: visitor, state: state}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} = CharacterSelectHandler.handle(<<character.id::little-64>>, state)
    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  # The owner at home: logged in, in the residence, with some credits.
  defp at_home(state, owner, credits \\ 0) do
    state = log_in(state, owner)
    {_packets, state} = Commands.run(["home"], state)
    state = enter_world(state)
    if credits > 0, do: {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, credits)
    key = state.session_data.zone_key
    {state, key, GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1)))}
  end

  # A second player in the zone: forwards the packets it is sent, checked by the oracle.
  defp forwarder(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
          {:run, _from, _ref, _fun} -> :ok
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(key, character, conn, position) do
    character = Characters.get_character(character.id)

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, conn)
    entity.guid
  end

  defp call(key, request), do: GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, request})
  defp nodes(key, index \\ @mining_plot), do: elem(call(key, {:plug_nodes, index}), 1)
  defp summary(key), do: call(key, :summary)

  defp plug_request(state, rid, plug, operation, contributions \\ nil) do
    Housing.zone_request(state.session_data, {
      :plug,
      %{
        residence: {1, rid},
        plot_info_id: @mining_plot_info,
        plug_item_id: plug,
        plug_facing: 2,
        operation: operation,
        contributions: contributions || List.duplicate([0, 0, 0, 0, 0], 5)
      }
    })
  end

  defp plot(rid), do: BezgelorDb.Repo.get_by(BezgelorDb.Schema.ResidencePlot, residence_id: rid, index: @mining_plot)
  defp credits(character), do: BezgelorDb.Inventory.money(character.id)[1] || 0

  defp oracle(opcode, data) do
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data), "#{opcode} rejected")
    data
  end

  test "a mining plug: charged its price, built, its nodes stand; decay takes them, Repair brings them back; removing clears them",
       %{owner: owner, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_plug_paid, :housing_plug_repaired, :housing_plug_decayed, :housing_plug_removed, :housing_refused])
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    owner_id = owner.id

    # Short of the 10,000 credits (Plug_CannotAfford 34): nothing is built.
    plug_request(state, rid, @mining_plug, 1)
    _ = summary(key)
    assert_receive {:event, :housing_refused, %{residence_id: ^rid, result: 34}}
    assert plot(rid).plug_item_id != @mining_plug
    assert nodes(key) == []

    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 30_000)
    Application.put_env(:bezgelor_world, :housing_upkeep_seconds, 2)
    plug_request(state, rid, @mining_plug, 1)
    _ = summary(key)

    assert_receive {:event, :housing_plug_paid, %{character_id: ^owner_id, plug_item_id: @mining_plug, what: :place, credits: 10_000, items: []}}
    assert credits(owner) == 20_000
    assert %{plug_item_id: @mining_plug, build_state: state_} = plot(rid)
    assert state_ in [3, 4]

    # The build finishes; the four nodes stand on the plot and the upkeep clock starts.
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    assert %{build_state: 4, upkeep_expires_at: %DateTime{}} = plot(rid)
    assert Enum.all?(nodes(key), &(&1.kind == :mining and &1.plug_item_id == @mining_plug))

    # Upkeep runs out: the nodes go, the client is told the plot has no time left.
    assert_receive {:event, :housing_plug_decayed, %{residence_id: ^rid, plug_item_id: @mining_plug, plot: @mining_plot}}, 5_000
    assert nodes(key) == []

    # Repair while it still runs is refused (35); once decayed it costs the upkeep cost (10,000 credits).
    Application.put_env(:bezgelor_world, :housing_upkeep_seconds, 600)
    plug_request(state, rid, @mining_plug, 4)
    _ = summary(key)
    assert_receive {:event, :housing_plug_repaired, %{residence_id: ^rid, plot: @mining_plot}}
    assert_receive {:event, :housing_plug_paid, %{what: :repair, credits: 10_000}}
    assert credits(owner) == 10_000
    wait_until(fn -> length(nodes(key)) == 4 end, 2_000)

    plug_request(state, rid, @mining_plug, 4)
    _ = summary(key)
    assert_receive {:event, :housing_refused, %{residence_id: ^rid, result: 35}}
    assert credits(owner) == 10_000

    # Removing the plug removes the nodes.
    plug_request(state, rid, 0, 2)
    _ = summary(key)
    assert_receive {:event, :housing_plug_removed, %{residence_id: ^rid, plug_item_id: @mining_plug}}
    assert nodes(key) == []
    assert plot(rid).upkeep_expires_at == nil
  end

  test "an item price: the Water Well takes the item the client contributes, from the bags", %{owner: owner, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_plug_paid, :housing_refused, :item_removed])
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    owner_id = owner.id
    well = 4
    item = 20_747
    one = [[1, 0, 0, 0, 0], [0, 0, 0, 0, 0], [0, 0, 0, 0, 0], [0, 0, 0, 0, 0], [0, 0, 0, 0, 0]]

    # Without the item: refused, nothing built.
    plug_request(state, rid, well, 1, one)
    _ = summary(key)
    assert_receive {:event, :housing_refused, %{residence_id: ^rid, result: 34}}
    assert plot(rid).plug_item_id != well

    {:ok, _} = BezgelorDb.Inventory.add_item(owner.id, item, 3)
    plug_request(state, rid, well, 1, one)
    _ = summary(key)

    assert_receive {:event, :housing_plug_paid, %{character_id: ^owner_id, plug_item_id: ^well, items: [[^item, 1]], credits: 0}}
    assert_receive {:event, :item_removed, %{character_id: ^owner_id, item_id: ^item, sink: :housing}}
    assert BezgelorDb.Inventory.count_item(owner.id, item) == 2
    assert %{plug_item_id: ^well} = plot(rid)

    # The item taken (three stacks of one) goes as a housing contribution (ItemUpdateReason 0x1F),
    # as a FABkit spent on its plug does; PlayerRequested made the client say "You destroy" it.
    assert_receive {:"$gen_cast", {:send_packet, :server_item_delete, data}}, 2_000
    {:ok, _guid, reader} = BezgelorProtocol.PacketReader.read_uint64(BezgelorProtocol.PacketReader.new(data))
    assert {:ok, 0x1F, _} = BezgelorProtocol.PacketReader.read_bits(reader, 6)
  end

  # The Hoverboard Workshop: "Level 15+" in the client's list, 14,470 credits.
  test "a plug above the owner's level is refused and not paid for; by the chat command it is placed, and at the level paid",
       %{owner: owner, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_refused, :housing_plug_paid])
    {state, key, pid} = at_home(state, owner, 20_000)
    rid = Housing.residence_of(owner.id).id

    plug_request(state, rid, 395, 1)
    _ = summary(key)
    assert_receive {:event, :housing_refused, %{residence_id: ^rid, result: 32}}
    assert plot(rid).plug_item_id != 395
    assert credits(owner) == 20_000

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "395"], state)
    _ = summary(key)
    assert plot(rid).plug_item_id == 395
    {_, state} = Commands.run(["unplug", "#{@mining_plot}"], state)

    guid = state.session_data.entity_guid
    :sys.replace_state(pid, &put_in(&1.player_info[guid].character.level, 15))
    plug_request(state, rid, 395, 1)
    _ = summary(key)
    refute_received {:event, :housing_refused, _}
    assert_received {:event, :housing_plug_paid, %{plug_item_id: 395}}
  end

  test "the owner gathers a node; a visitor may not; a neighbour does and the owner is mailed its share", %{owner: owner, visitor: visitor, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_harvest_shared, :harvest_gathered, :harvest_refused])
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id

    # The GM path places the plug free.
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    [first, second | _] = nodes(key)

    # The harvest split: 50% to the owner. (Owner flags update through the zone.)
    Housing.zone_request(state.session_data, {:flags, %{residence: {1, rid}, flags: 0, harvest_split: 2, garden_split: 0}})
    _ = summary(key)

    {:ok, _} = Tradeskills.learn(%{id: owner.id, name: owner.name}, 13, 0)
    {:ok, _} = Tradeskills.learn(%{id: visitor.id, name: visitor.name}, 13, 0)

    # Mining needs a Laser Pickaxe in the tool slot (Novice's, EquippedItem 6)
    for c <- [owner, visitor] do
      {:ok, [item | _]} = BezgelorDb.Inventory.add_item(c.id, 12_631, 1)
      {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
    end

    # A plain visitor: refused, the node stays.
    vconn = forwarder(:visitor)
    vguid = join(key, visitor, vconn, first.position)
    Instance.activate_unit(key, vguid, first.guid, :plain)
    Instance.loot_list(pid)
    assert Enum.any?(nodes(key), &(&1.guid == first.guid))
    assert_receive {:event, :harvest_refused, %{reason: :not_neighbour}}

    # A neighbour: gathers it, the owner's half is mailed, the harvester is told.
    {_, visitor_residence} = Housing.ensure_residence(visitor)
    :ok = Db.link(rid, owner.id, visitor_residence.id, visitor.id)
    call(key, :neighbours_changed)
    mail_before = BezgelorDb.Mail.count(owner.id)

    Instance.activate_unit(key, vguid, first.guid, :plain)
    Instance.loot_list(pid)
    refute Enum.any?(nodes(key), &(&1.guid == first.guid))

    assert_receive {:event, :housing_harvest_shared, %{residence_id: ^rid, percent: 50, items: [[item, count] | _]}}
    assert item > 0 and count > 0
    assert BezgelorDb.Mail.count(owner.id) == mail_before + 1
    assert_receive {:visitor, :server_housing_harvest_items_sent_to_owner, data}, 2_000
    oracle(:server_housing_harvest_items_sent_to_owner, data)

    # The harvester keeps the other half as pinatas.
    assert %{drops: drops} = Instance.loot_list(pid)
    assert Enum.any?(drops, &(&1.members == [vguid]))

    # The owner's own harvest is not split (no mail, no message).
    oguid = EntityId.player(owner.id)
    Instance.update_entity_position(key, oguid, second.position)
    mail_before = BezgelorDb.Mail.count(owner.id)
    Instance.activate_unit(key, oguid, second.guid, :plain)
    Instance.loot_list(pid)
    refute Enum.any?(nodes(key), &(&1.guid == second.guid))
    assert BezgelorDb.Mail.count(owner.id) == mail_before
  end

  # The client builds a node's "F" prompt from an activate spell the node's creature lacks: each node needs the
  # invisible companion unit (Creature2 6153) that carries it, or the client offers nothing to press (#1020).
  @companion 6_153

  defp companions(key, position),
    do: for(c <- Instance.creatures_in_range(key, position, 1.0), c.entity.creature_id == @companion, do: c)

  # What the client is told of a node: its Health (stat 0) and Level (stat 10), as a captured node is sent.
  # Without them it is a plain entity with no health, drawn dead and lying on the ground (#1020).
  defp sent_alive?(key, guid) do
    %{stats: stats} = ServerEntityCreate.from_creature(Instance.get_creature(key, guid))
    Enum.any?(stats, &match?({0, _, h} when h >= 1, &1)) and Enum.any?(stats, &match?({10, _, l} when l >= 1, &1))
  end

  # ... and its Creature2 faction ("Mining Node" 876, "Farming Node" 994, ...), as a captured node is sent.
  defp sent_faction(key, guid), do: ServerEntityCreate.from_creature(Instance.get_creature(key, guid)).faction1

  defp creature2_faction(creature_id),
    do: elem(BezgelorData.Store.get_creature_full(creature_id), 1).factionId

  test "each plug node has the companion the client's F prompt comes from; pressing it gathers the node (#1020)",
       %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    placed = nodes(key)

    for node <- placed, do: assert([_] = companions(key, node.position), "node #{node.guid} has no companion")
    for node <- placed, do: assert(sent_alive?(key, node.guid), "node #{node.guid} is sent without health")
    for node <- placed, do: assert(sent_faction(key, node.guid) == creature2_faction(node.creature_id))
    assert creature2_faction(hd(placed).creature_id) == 876

    {:ok, _} = Tradeskills.learn(%{id: owner.id, name: owner.name}, 13, 0)
    {:ok, [tool | _]} = BezgelorDb.Inventory.add_item(owner.id, 12_631, 1)
    {:ok, _} = BezgelorDb.Inventory.move_item(tool, :equipped, 0, 6)

    # The owner presses the companion, as the client does: the node and its companion go.
    [first | _] = placed
    [companion] = companions(key, first.position)
    oguid = EntityId.player(owner.id)
    Instance.update_entity_position(key, oguid, first.position)
    Instance.activate_unit(key, oguid, companion.entity.guid, :plain)
    Instance.loot_list(pid)
    refute Enum.any?(nodes(key), &(&1.guid == first.guid))
    assert companions(key, first.position) == []

    # The node comes back with its companion.
    send(pid, {:harvest_respawn, first.spawn_def})
    wait_until(fn -> length(nodes(key)) == 4 end, 2_000)
    assert [_] = companions(key, first.position)

    # Removing the plug takes the companions with the nodes.
    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 2_000)
    for node <- placed, do: assert(companions(key, node.position) == [])
  end

  test "a grown garden plant has the companion too; the growing stages and the ground have none (#1020)",
       %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "8"], state)
    wait_until(fn -> length(nodes(key)) == 6 end, 3_000)
    [ground | _] = grounds = nodes(key)
    for g <- grounds, do: assert(companions(key, g.position) == [])

    oguid = state.session_data.entity_guid
    # Honeywheat (plant 3), sown a day ago: grown.
    :sys.replace_state(pid, fn st ->
      st = HousingPlugs.plant(st, oguid, ground.guid, 3)
      garden = Map.new(st.housing.residence.garden, fn {k, [plant, sown]} -> {k, [plant, sown - 86_400]} end)
      st = put_in(st.housing.residence.garden, garden)
      Enum.reduce(Map.keys(garden), st, &HousingPlugs.grown(&2, &1))
    end)

    assert [plant] = Enum.filter(nodes(key), &(&1.kind == :plant))
    assert [_] = companions(key, plant.position)
    assert sent_alive?(key, plant.guid), "the grown plant is sent without health"
    assert sent_faction(key, plant.guid) == 994
  end

  # Report 1862 (#1020): the Crafting Kiosk's table and the BBQ Pit's grill are crafting stations. A finished plug
  # stands its station unit on the prop, and the server's craft check (the unit the client names, within reach,
  # serving the schematic's tradeskill) accepts it.
  defp stations(key), do: Enum.filter(nodes(key), &(&1.kind == :station))

  defp craft_ctx(owner, {world, instance}, position),
    do: %{
      character: %{id: owner.id, name: owner.name, level: 14},
      session: %{world_id: world, instance_id: instance, entity: %{position: position}}
    }

  test "a Crafting Kiosk stands a crafting station on its table, a BBQ Pit a Cooking Grill; unplugging removes it (#1020)",
       %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {:ok, _} = Tradeskills.learn(%{id: owner.id, name: owner.name, level: 14}, 16, 0)
    Tradeskills.enter_world(owner.id, 50)
    {:ok, _} = Tradeskills.teach_schematic(owner.id, 1098, :admin)

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "92"], state)
    wait_until(fn -> length(stations(key)) == 1 end, 3_000)

    assert [%{creature_id: 23_172, plug_item_id: 92, guid: kiosk, position: {x, _y, z} = at}] =
             stations(key)

    # Beside it, the vendbot of the kiosk's vending machine.
    assert [%{creature_id: 67_549}] = nodes(key) -- stations(key)

    # On the cell's table: the plot's centre plus the table's offset.
    property = Housing.residence_of(owner.id).property_info_id
    {ax, _ay, az} = BezgelorWorld.Housing.Plugs.anchor(property, @mining_plot)
    assert_in_delta x, ax + 2.09, 0.01
    assert_in_delta z, az + 2.71, 0.01

    assert %{entity_type: 10, display_info: 21_780, faction1: 219} =
             ServerEntityCreate.from_creature(Instance.get_creature(key, kiosk))

    # Within reach the kiosk serves a Technologist schematic: the craft gets past the station to the materials.
    technologist = %{schematic_id: 2958, station_unit_id: kiosk, count: 1}
    near = craft_ctx(owner, key, at)
    assert {:error, :missing_materials} = Crafting.auto_craft(near, technologist)
    # Out of reach it does not.
    away = craft_ctx(owner, key, {x + 30.0, elem(at, 1), z})
    assert {:error, :no_station} = Crafting.auto_craft(away, technologist)

    # Unplugged, the station goes; a BBQ Pit stands a Cooking Grill, which serves Cooking and nothing else.
    {_, state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> stations(key) == [] end, 3_000)
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "93"], state)
    wait_until(fn -> length(stations(key)) == 1 end, 3_000)
    assert [%{creature_id: 6_999, plug_item_id: 93, guid: grill, position: at}] = stations(key)

    ctx = craft_ctx(owner, key, at)
    cooking = %{schematic_id: 1098, station_unit_id: grill, catalyst_item_id: 0}
    assert {:error, :missing_materials} = Crafting.start(ctx, cooking)

    assert {:error, :no_station} =
             Crafting.auto_craft(ctx, %{technologist | station_unit_id: grill})

    # The kiosk's unit is gone from the zone.
    assert {:error, :no_station} = Crafting.start(ctx, %{cooking | station_unit_id: kiosk})
  end

  test "a Crafting Kiosk's vending machine sells crafting supplies; unplugging removes it", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "92"], state)
    vendors = fn -> Enum.filter(nodes(key), &(&1.kind == :vendor)) end
    wait_until(fn -> length(vendors.()) == 1 end, 3_000)
    assert [%{creature_id: 67_549, plug_item_id: 92, guid: vendbot}] = vendors.()

    assert %{entity_type: 0, display_info: 21_780, faction1: 219} =
             ServerEntityCreate.from_creature(Instance.get_creature(key, vendbot))

    assert BezgelorWorld.Handler.NpcHandler.vendor_unit(vendbot, key) != nil
    assert {:ok, %{items: items}} = BezgelorWorld.Vendor.open(67_549, vendbot)
    # The Artisan's Relic Blaster of its archived list and a reagent every vendbot is given. The list's first item,
    # the Fur-Lined Pelt, is retired and not offered.
    offered = Enum.map(items, & &1.item_id)
    assert 22_156 in offered
    assert 81_866 in offered
    refute 14_247 in offered

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
  end

  test "a visitor can open the kiosk's own shop until the owner removes it",
       %{owner: owner, visitor: visitor, state: state} do
    alias BezgelorProtocol.Packets.World.{ClientEntityInteract, ServerVendorItemsUpdated}

    {state, {world, instance} = key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "92"], state)
    vendors = fn -> Enum.filter(nodes(key), &(&1.kind == :vendor)) end
    wait_until(fn -> length(vendors.()) == 1 end, 3_000)
    assert [%{creature_id: 67_549, guid: vendbot, position: position}] = vendors.()
    parent = self()

    # Run the interaction in the visitor's process, separate from the owner's vendor session.
    guest =
      spawn_link(fn ->
        receive do
          {:open, guid} ->
            session = %{world_id: world, instance_id: instance, entity_guid: guid}
            packet = %ClientEntityInteract{unit_id: vendbot, type: ClientEntityInteract.vendor()}
            :ok = BezgelorWorld.Handler.NpcHandler.handle_interact(self(), packet, session)
        end

        receive do
          {:send_packet, %ServerVendorItemsUpdated{} = shop} -> send(parent, {:visitor_shop, shop})
        end

        receive do
          :done -> :ok
        end
      end)

    guid = join(key, visitor, guest, position)
    send(guest, {:open, guid})
    assert_receive {:visitor_shop, %{guid: ^vendbot, items: items}}, 2_000
    assert Enum.any?(items, &(&1.item_id == 22_156))
    refute Enum.any?(items, &(&1.item_id == 14_247))

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    refute Instance.get_unit(key, vendbot)
    send(guest, :done)
  end

  test "a Vending Machine sells, a Storage Unit opens the bank and has its turret; unplugging removes them",
       %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "206"], state)
    wait_until(fn -> length(nodes(key)) == 1 end, 3_000)
    assert [%{creature_id: 39_021, plug_item_id: 206, kind: :vendor, guid: machine}] = nodes(key)
    assert BezgelorWorld.Handler.NpcHandler.vendor_unit(machine, key) != nil
    assert {:ok, %{items: [_ | _]}} = BezgelorWorld.Vendor.open(39_021, machine)

    {_, state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "351"], state)
    wait_until(fn -> length(nodes(key)) == 2 end, 3_000)
    assert [%{creature_id: 42_351, kind: :turret} = turret, %{creature_id: 42_328, kind: :bank} = bank] =
             Enum.sort_by(nodes(key), & &1.kind, :desc)

    {world, instance} = key
    {x, y, z} = bank.position
    # At the vault's wall and beyond the reach of a banker.
    session = fn at -> %{world_id: world, instance_id: instance, entity: %{position: at}} end
    assert {:ok, %{bank_unit: unit}} = BezgelorWorld.Bank.Access.open(session.({x + 7.0, y, z}), bank.guid)
    assert unit == bank.guid
    assert {:error, :too_far} = BezgelorWorld.Bank.Access.open(session.({x + 40.0, y, z}), bank.guid)
    assert {:error, :not_a_banker} = BezgelorWorld.Bank.Access.open(session.(turret.position), turret.guid)

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
  end

  test "the Arcterra Far-Trader sells from her counter, with her Kurg by the cave; unplugging removes both",
       %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "550"], state)
    wait_until(fn -> length(nodes(key)) == 2 end, 3_000)

    assert [%{creature_id: 72_976, kind: :far_trader_kurg} = kurg, %{creature_id: 72_975, kind: :vendor} = nanami] =
             Enum.sort_by(nodes(key), & &1.kind)

    assert BezgelorWorld.Handler.NpcHandler.vendor_unit(nanami.guid, key) != nil
    assert {:ok, %{items: [_ | _]}} = BezgelorWorld.Vendor.open(72_975, nanami.guid)

    # She stands on the counter, over the snow the Kurg is on, and is sent at that height.
    assert_in_delta elem(nanami.position, 1) - elem(kurg.position, 1), 1.39, 0.01
    assert Instance.get_creature(key, nanami.guid).spawn_def.keep_height

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
  end

  defp datascape_portal(state, key) do
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "118"], state)
    wait_until(fn -> length(nodes(key)) == 1 end, 3_000)
    [%{creature_id: 51_185, kind: :portal, guid: portal, position: position}] = nodes(key)
    assert %{entity_type: 14, display_info: 24_312} = Instance.get_creature(key, portal).spawn_def
    {state, portal, position}
  end

  test "the Datascape Raid Portal takes who steps onto its disc, and goes with its plug", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {state, portal, {x, y, z}} = datascape_portal(state, key)
    walk = fn at -> Instance.player_moved(key, state.session_data.entity_guid, at, nil) end

    # Past the platform on the ground, and on its rim: nothing. On the disc in its middle: through.
    walk.({x + 14.0, y - 4.1, z})
    walk.({x + 8.0, y - 1.1, z})
    refute_receive {:use_portal, _}, 300
    walk.({x + 2.0, y, z})
    assert_receive {:use_portal, ^portal}, 2_000

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    walk.({x + 14.0, y - 4.1, z})
    walk.({x, y, z})
    refute_receive {:use_portal, _}, 300
  end

  test "the Datascape Raid Portal leads into the raid from level 50, and the raid back to the open world", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {state, portal, at} = datascape_portal(state, key)
    raids = fn -> for %{key: {@datascape, _} = raid} <- Instances.list(), do: raid end

    # The owner is level 14, the portal's row (InstancePortal 83) asks for 50.
    state = put_in(state.session_data.entity.position, at)
    {[{:server_generic_error, _}], state} = Instances.portal_interact(state, portal)
    assert raids.() == []

    # Straight in, as from Western Grimvault: no game mode dialog.
    {packets, inside} = Instances.portal_interact(put_in(state.session_data.character.level, 50), portal)
    assert <<@datascape::little-16, _::binary>> = packets[:server_world_enter]
    refute Keyword.has_key?(packets, :server_show_instance_game_mode_dialog)
    assert [_] = raids.()

    # The way out is the place in the open world the owner went home from.
    assert %{world_id: @open} = Instances.exit_location(inside.session_data)
  end

  # The Training Grounds (#1020): the dummy takes hits, holds its attacker in combat until ten seconds pass without
  # one, is whole again, and gives nothing when it is destroyed.
  test "a Training Grounds dummy of the owner's level is hit, lets go and gives nothing", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    oguid = state.session_data.entity_guid
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "91"], state)
    wait_until(fn -> length(nodes(key)) == 1 end, 3_000)
    assert [%{creature_id: 50_715, kind: :training_dummy, guid: dummy, position: at}] = nodes(key)
    unit = fn -> Instance.get_creature(key, dummy) end
    fighting? = fn -> MapSet.member?(:sys.get_state(pid).players_in_combat, oguid) end

    assert %{entity: %{level: 14, health: full, max_health: full}} = unit.()
    Instance.update_entity_position(key, oguid, at)
    assert {:ok, :damaged, _} = Instance.damage_creature(key, dummy, oguid, 5_000)
    wait_until(fn -> fighting?.() end, 3_000)
    assert unit.().ai.state == :combat
    assert unit.().entity.health < full

    timeout = BezgelorWorld.Zone.CreatureCombat.threat_timeout_ms()
    wait_until(fn -> not fighting?.() end, timeout + 5_000)
    wait_until(fn -> unit.().entity.health == full end, 3_000)
    assert unit.().entity.position == at

    assert Instance.loot_list(pid).drops == []
    xp = Characters.get_character(owner.id).total_xp
    assert {:ok, :killed, _} = Instance.damage_creature(key, dummy, oguid, full * 2)
    _ = summary(key)
    assert Instance.loot_list(pid).drops == []
    assert Characters.get_character(owner.id).total_xp == xp
    # It stands again on its own.
    assert unit.().respawn_timer != nil
  end

  # The Firework Launcher (#1020): the lever's use starts one show.
  test "a Firework Launcher's lever sets off its launchers once; a use during the show does nothing", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    oguid = state.session_data.entity_guid
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "159"], state)
    wait_until(fn -> length(nodes(key)) == 6 end, 3_000)
    unit = fn creature_id -> Enum.find(nodes(key), &(&1.creature_id == creature_id)) end
    %{guid: lever, position: at} = unit.(FireworkLauncher.lever())
    Instance.player_moved(key, oguid, at, nil)

    Instance.activate_unit(key, oguid, lever)
    [{0, first, firework} | _] = FireworkLauncher.show()
    launcher = unit.(first).guid
    middle = unit.(List.last(FireworkLauncher.launchers())).guid
    sky = {:visual_effect, middle, FireworkLauncher.sky_show()}
    wait_until(fn -> Enum.any?(script_log(key), &match?({:cast, ^launcher, ^firework, ^launcher, _}, &1)) end, 3_000)
    assert Enum.count(script_log(key), &(&1 == sky)) == 1

    Instance.activate_unit(key, oguid, lever, :plain)
    _ = summary(key)
    assert Enum.count(script_log(key), &(&1 == sky)) == 1

    # The second launcher's turn comes two seconds later.
    [_, {2_000, second, blue} | _] = FireworkLauncher.show()
    next = unit.(second).guid
    wait_until(fn -> Enum.any?(script_log(key), &match?({:cast, ^next, ^blue, ^next, _}, &1)) end, 4_000)
  end

  defp press(key, guid, index, set \\ 7),
    do: Instance.bar_button(key, guid, %{set: set, index: index, target: 0, position: nil, client_cast_id: 40 + index})

  # The house's own bar (Landscape, Remodel, Crate...), in the FloatingSpellBar slot, where a plug's bar goes too.
  @house_bar 1553
  @floating 7

  # The ServerShowActionBar for the floating slot sent since the last look, `{set, unit}` each (set 0 hides it). A
  # call to the zone comes back first: what it sent before it is here.
  defp floating_bars(key) do
    _ = summary(key)
    drain_bars([])
  end

  defp drain_bars(acc) do
    receive do
      {:"$gen_cast", {:send_packet, :server_show_action_bar, bin}} ->
        case show_bar(bin) do
          {@floating, set, unit} -> drain_bars([{set, unit} | acc])
          _ -> drain_bars(acc)
        end
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp show_bar(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, slot, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
    {slot, set, unit}
  end

  # The Large Training Grounds (#1020), on a 1x2 plot.
  @large_plot 1
  defp training_grounds(state, owner) do
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@large_plot}", "272", "2"], state)
    wait_until(fn -> length(nodes(key, @large_plot)) == 3 end, 3_000)
    unit = fn creature_id -> Enum.find(nodes(key, @large_plot), &(&1.creature_id == creature_id)) end
    {state, key, pid, state.session_data.entity_guid, unit}
  end

  test "the Super Duper Computer brings three holograms of a difficulty; another replaces them; Deactivate and unplugging remove them",
       %{owner: owner, state: state} do
    {state, key, pid, oguid, unit} = training_grounds(state, owner)
    %{guid: computer, position: at} = unit.(TrainingGrounds.computer())
    Instance.player_moved(key, oguid, at, nil)
    [bar, _] = TrainingGrounds.bars()
    here = fn difficulty -> Enum.flat_map(TrainingGrounds.foes(difficulty), &units_of(key, &1, at)) end

    Instance.activate_unit(key, oguid, computer)
    wait_until(fn -> bar in auras(pid, oguid) end, 3_000)

    assert :cast == press(key, oguid, 0)
    wait_until(fn -> length(here.(:easy)) == 3 end, 3_000)

    # On the platform (5.1 m up), away from the player at the computer, at the player's level.
    {_, ay, _} = at

    for %{entity: %{level: level, position: {_, y, _} = p}} <- here.(:easy) do
      assert level == 14
      assert_in_delta y, ay - 0.3, 0.01
      assert distance(p, at) > 15.0
    end

    # One falls: it gives nothing.
    xp = Characters.get_character(owner.id).total_xp
    [%{entity: %{guid: foe, max_health: full}} | _] = here.(:easy)
    assert {:ok, :killed, _} = Instance.damage_creature(key, foe, oguid, full * 2)
    _ = summary(key)
    assert Instance.loot_list(pid).drops == []
    assert Characters.get_character(owner.id).total_xp == xp

    assert :cast == press(key, oguid, 3)
    wait_until(fn -> length(here.(:elite)) == 3 end, 3_000)
    assert here.(:easy) |> Enum.reject(&(&1.ai.state == :dead)) == []

    assert {373, oguid} in floating_bars(key)
    assert :cast == press(key, oguid, 4)
    wait_until(fn -> here.(:elite) == [] and bar not in auras(pid, oguid) end, 3_000)
    # The house's own bar is back (#3387).
    assert floating_bars(key) == [{@house_bar, oguid}]

    # The plug goes, and its holograms with it.
    Instance.activate_unit(key, oguid, computer)
    wait_until(fn -> bar in auras(pid, oguid) end, 3_000)
    assert :cast == press(key, oguid, 1)
    wait_until(fn -> length(here.(:normal)) == 3 end, 3_000)
    {_, _state} = Commands.run(["unplug", "#{@large_plot}"], state)
    wait_until(fn -> here.(:normal) == [] end, 5_000)
  end

  test "the Workbench sets up a dummy in each pit, one at a time, puts the debuffs on them and the buffs on the player",
       %{owner: owner, state: state} do
    {_state, key, pid, oguid, unit} = training_grounds(state, owner)
    %{guid: bench, position: at} = unit.(TrainingGrounds.workbench())
    Instance.player_moved(key, oguid, at, nil)
    [_, bar] = TrainingGrounds.bars()
    dummies = fn button -> units_of(key, elem(TrainingGrounds.dummy(button), 0), at) end

    Instance.activate_unit(key, oguid, bench)
    wait_until(fn -> bar in auras(pid, oguid) end, 4_000)

    assert :cast == press(key, oguid, 0)
    wait_until(fn -> length(dummies.(45_110)) == 1 end, 3_000)
    assert :cast == press(key, oguid, 2)
    wait_until(fn -> length(dummies.(45_112)) == 1 end, 3_000)
    # A raid's dummy in place of a raid's, and the dungeon one stays.
    assert :cast == press(key, oguid, 5)
    wait_until(fn -> length(dummies.(87_328)) == 1 and dummies.(45_112) == [] end, 3_000)
    assert [%{entity: %{guid: dummy, position: place, faction: 1277}} = c] = dummies.(45_110)
    assert BezgelorWorld.Zone.CreatureCombat.training_dummy?(c)

    # The other bar's buttons: the raid's buffs, and its debuffs on both dummies.
    assert :cast == press(key, oguid, 0, 0)
    wait_until(fn -> 83_723 in auras(pid, oguid) end, 3_000)
    assert :cast == press(key, oguid, 1, 0)
    debuffs = fn guid -> for {_, a} <- Instance.get_creature(key, guid)[:auras] || %{}, do: a.spell4_id end
    [%{entity: %{guid: raid}}] = dummies.(87_328)

    wait_until(
      fn -> Enum.all?([dummy, raid], &(TrainingGrounds.debuffs() -- debuffs.(&1) == [])) end,
      3_000
    )

    # Hit, a dummy stays where it stands and does nothing back.
    Instance.update_entity_position(key, oguid, place)
    assert {:ok, :damaged, _} = Instance.damage_creature(key, dummy, oguid, 5_000)
    _ = summary(key)
    assert Instance.get_creature(key, dummy).entity.position == place

    # Cancel puts both bars away; the buffs stay until the player leaves home. The house's own bar is back (#3387).
    assert {419, oguid} in floating_bars(key)
    assert :cast == press(key, oguid, 2, 0)
    wait_until(fn -> bar not in auras(pid, oguid) end, 3_000)
    assert 83_723 in auras(pid, oguid)
    assert floating_bars(key) == [{@house_bar, oguid}]
  end

  test "!house decay runs a plug out at once; !house here lists the position and the anchors", %{owner: owner, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_plug_decayed])
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)

    {packets, state} = Commands.run(["decay", "#{@mining_plot}", "0"], state)
    assert [_ | _] = packets
    assert_receive {:event, :housing_plug_decayed, %{residence_id: ^rid, plot: @mining_plot}}, 3_000
    assert nodes(key) == []
    assert plot(rid).upkeep_expires_at != nil

    {packets, _state} = Commands.run(["here"], state)
    assert length(packets) == 1 + 7
  end

  test "a plug out of upkeep says so once: as it runs out, and in a residence that loads with it", %{owner: owner, visitor: visitor, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_plug_decayed])
    {:ok, %{id: rid}} = Housing.ensure_residence(owner)
    yesterday = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.truncate(:second)
    # Plot 3's ran out while nobody was at home; plot 2's runs out with a visitor there.
    :ok = Db.put_plot(rid, 3, %{plug_item_id: @mining_plug, build_state: 4, upkeep_expires_at: yesterday})
    {state, key, _pid} = at_home(state, owner)
    assert_receive {:event, :housing_plug_decayed, %{residence_id: ^rid, plot: 3}}, 3_000
    refute_receive {:event, :housing_plug_decayed, _}, 300

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    _ = join(key, visitor, forwarder(:visitor), {1500.0, -711.0, 1400.0})
    _ = summary(key)
    _ = plots_sent(300)

    {_, _state} = Commands.run(["decay", "#{@mining_plot}", "0"], state)
    assert_receive {:event, :housing_plug_decayed, %{residence_id: ^rid, plot: @mining_plot}}, 3_000
    refute_receive {:event, :housing_plug_decayed, _}, 300
    # (The command's own change of the plot, and the plug running out.)
    assert plots_sent(300) == 2
    assert nodes(key) == []
  end

  # How many ServerHousingPlots `forwarder(:visitor)` passed on, until `quiet` ms go by without a packet.
  defp plots_sent(quiet, n \\ 0) do
    receive do
      {:visitor, :server_housing_plots, _} -> plots_sent(quiet, n + 1)
      {:visitor, _, _} -> plots_sent(quiet, n)
    after
      quiet -> n
    end
  end

  test "a respawn timer of a removed plug does not add a node to its replacement", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    [%{spawn_def: old} | _] = nodes(key)

    {_, state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)

    # The old plug's pending respawn finds a newer generation and does nothing.
    send(pid, {:harvest_respawn, old})
    Instance.loot_list(pid)
    assert length(nodes(key)) == 4
  end

  # A garden's nodes by kind, what the residence row keeps of it, and sowing `plant` on `ground`.
  defp kinds(key), do: key |> nodes() |> Enum.frequencies_by(& &1.kind)
  defp stored_garden(rid), do: Db.load(rid).garden || %{}
  defp sow(pid, guid, ground, plant), do: :sys.replace_state(pid, &HousingPlugs.plant(&1, guid, ground.guid, plant))

  defp put_plug(state, key, plug, count) do
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{plug}"], state)
    wait_until(fn -> length(nodes(key)) == count end, 3_000)
    state
  end

  # Another tier of the garden takes the place of the one on the plot.
  defp another_garden(state, key) do
    plot = %{plot_info_id: @mining_plot_info}
    tier = Enum.find([17, 41, 42, 519], &(Rules.plug_fits?(plot, BezgelorData.Housing.plug(&1)) == :ok))
    {_, _state} = Commands.run(["plug", "#{@mining_plot}", "#{tier}"], state)
    wait_until(fn -> Enum.any?(nodes(key), &(&1.spawn_def.housing.plug_id == tier)) end, 3_000)
  end

  test "what is sown goes with its garden: placed again, the ground is free and takes a seed", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    oguid = state.session_data.entity_guid
    state = put_plug(state, key, 8, 6)
    [ground | _] = nodes(key)
    sow(pid, oguid, ground, 3)
    assert kinds(key) == %{garden: 5, growing: 1}
    assert map_size(stored_garden(rid)) == 1

    {_, state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    assert stored_garden(rid) == %{}

    put_plug(state, key, 8, 6)
    assert kinds(key) == %{garden: 6}
    slot = ground.spawn_def.housing.slot
    sow(pid, oguid, Enum.find(nodes(key), &(&1.spawn_def.housing.slot == slot)), 2)
    assert kinds(key) == %{garden: 5, growing: 1}
    assert [{_, [2, _]}] = Map.to_list(stored_garden(rid))
  end

  test "what a plug's script keeps of the plot stays when a garden goes, and what is sown there does not", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    state = put_plug(state, key, 8, 6)
    sow(pid, state.session_data.entity_guid, hd(nodes(key)), 3)
    :sys.replace_state(pid, &HousingPlugs.keep(&1, "#{@mining_plot}:pumera", [3, 0]))
    assert map_size(stored_garden(rid)) == 2

    Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    assert stored_garden(rid) == %{"#{@mining_plot}:pumera" => [3, 0]}
  end

  # Uses only what 1.2.10.2 has too, so that it can run on that version: after a rollback it reads the same rows.
  test "a den's meals in the garden column load, and outlast a sowing, a harvest and the garden (#1020)",
       %{owner: owner, state: state} do
    {_, %{id: rid}} = Housing.ensure_residence(owner)
    kept = %{"#{@mining_plot}:pumera" => [3, 0], "1:pumera" => [5, 1]}
    Db.update(rid, %{garden: kept})

    {state, key, pid} = at_home(state, owner)
    oguid = state.session_data.entity_guid
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "8"], state)
    wait_until(fn -> length(nodes(key)) == 6 end, 3_000)
    assert :sys.get_state(pid).housing.residence.garden == kept
    assert Db.load(rid).garden == kept

    ground = hd(nodes(key))
    sown = "#{@mining_plot}:#{ground.spawn_def.housing.slot}"
    :sys.replace_state(pid, &HousingPlugs.plant(&1, oguid, ground.guid, 3))
    assert %{^sown => [3, _]} = saved = Db.load(rid).garden
    assert Map.delete(saved, sown) == kept

    # Sown a day ago: grown.
    :sys.replace_state(pid, fn st ->
      st = update_in(st.housing.residence.garden[sown], fn [plant, at] -> [plant, at - 86_400] end)
      HousingPlugs.grown(st, sown)
    end)

    assert [plant] = Enum.filter(nodes(key), &(&1.kind == :plant))
    Instance.update_entity_position(key, oguid, plant.position)
    Instance.activate_unit(key, oguid, plant.guid, :plain)
    Instance.loot_list(pid)
    refute Enum.any?(nodes(key), &(&1.guid == plant.guid))
    send(pid, {:harvest_respawn, plant.spawn_def})
    assert Enum.count(nodes(key), &(&1.kind == :garden)) == 6
    assert Db.load(rid).garden == kept
    assert :sys.get_state(pid).housing.residence.garden == kept

    Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    assert Db.load(rid).garden == kept
  end

  test "a garden that cannot be stored is logged, and the zone goes on with it", %{owner: owner, state: state} do
    {_state, _key, pid} = at_home(state, owner)
    zone = :sys.get_state(pid)
    kept = "#{@mining_plot}:pumera"

    # No row of this number.
    lost = put_in(zone.housing.residence.id, -1)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert %{^kept => [1, 0]} = HousingPlugs.keep(lost, kept, [1, 0]).housing.residence.garden
      end)

    assert log =~ "the garden of residence -1 was not saved"

    # The database refuses the question itself: an id that is no number.
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        broken = put_in(zone.housing.residence.id, "none")
        assert %{^kept => [1, 0]} = HousingPlugs.keep(broken, kept, [1, 0]).housing.residence.garden
      end)

    assert log =~ "the garden of residence none was not saved"
  end

  test "a garden of another tier keeps what is sown, with one growth timer a plant", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    state = put_plug(state, key, 8, 6)
    [%{spawn_def: %{housing: %{slot: slot}}} = ground | _] = nodes(key)
    sow(pid, state.session_data.entity_guid, ground, 3)
    sown = stored_garden(rid)
    %{growing: %{} = timers} = :sys.get_state(pid).housing
    assert [first] = Map.values(timers)

    another_garden(state, key)

    assert %{growing: 1} = kinds(key)
    assert %{spawn_def: %{housing: %{slot: ^slot}}} = Enum.find(nodes(key), &(&1.kind == :growing))
    assert stored_garden(rid) == sown
    assert [second] = Map.values(:sys.get_state(pid).housing.growing)
    assert second != first
    refute Process.read_timer(first), "the first garden's growth timer still runs"
  end

  test "a gathered plant is no longer sown: another garden built before its ground is back has it free",
       %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    oguid = state.session_data.entity_guid
    state = put_plug(state, key, 8, 6)
    sow(pid, oguid, hd(nodes(key)), 3)

    # Sown a day ago: grown.
    :sys.replace_state(pid, fn st ->
      garden = Map.new(st.housing.residence.garden, fn {k, [plant, sown]} -> {k, [plant, sown - 86_400]} end)
      st = put_in(st.housing.residence.garden, garden)
      Enum.reduce(Map.keys(garden), st, &HousingPlugs.grown(&2, &1))
    end)

    assert [plant] = Enum.filter(nodes(key), &(&1.kind == :plant))
    Instance.update_entity_position(key, oguid, plant.position)
    Instance.activate_unit(key, oguid, plant.guid, :plain)
    Instance.loot_list(pid)
    assert kinds(key) == %{garden: 5}
    assert stored_garden(rid) == %{}

    another_garden(state, key)
    assert kinds(key) == %{garden: 6}
  end

  test "the plug that stands on the plot is not charged again", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner, 30_000)
    rid = Housing.residence_of(owner.id).id
    plug_request(state, rid, @mining_plug, 1)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    assert credits(owner) == 20_000
    guids = key |> nodes() |> Enum.map(& &1.guid) |> Enum.sort()

    plug_request(state, rid, @mining_plug, 1)
    _ = summary(key)
    assert credits(owner) == 20_000
    assert key |> nodes() |> Enum.map(& &1.guid) |> Enum.sort() == guids, "the plug was built again"
  end

  test "a reset takes the old plugs' units and what was sown", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    state = put_plug(state, key, 8, 6)
    sow(pid, state.session_data.entity_guid, hd(nodes(key)), 3)

    assert :ok = call(key, {:reset, []})
    assert plot(rid).plug_item_id == 0
    assert nodes(key) == []
    assert stored_garden(rid) == %{}
    put_plug(state, key, 8, 6)
    assert kinds(key) == %{garden: 6}
  end

  test "a decor linked to one an admin takes away is stored and sent on its own", %{owner: owner, visitor: visitor, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {_, _state} = Commands.run(["decor", "add", "4", "2"], state)
    [parent, child] = Db.load(rid).decor |> Enum.map(& &1.id) |> Enum.sort()

    for {id, link} <- [{parent, 0}, {child, parent}] do
      Housing.zone_request(state.session_data, {:decor_update, 1, [decor_change(rid, id, 4, link)]})
    end

    _ = summary(key)
    assert %{decor_parent_id: ^parent} = Enum.find(Db.load(rid).decor, &(&1.id == child))
    join(key, visitor, forwarder(:visitor), {1573.0, -707.0, 1322.0})
    _ = summary(key)

    assert :ok = call(key, {:remove_decor, parent})
    assert [%{id: ^child, decor_parent_id: 0}] = Db.load(rid).decor
    Housing.zone_request(state.session_data, {:decor_update, 1, [%{decor_change(rid, child, 4, 0) | position: {51.0, -700.0, -100.0}}]})
    _ = summary(key)
    assert [%{id: ^child, x: 51.0}] = Db.load(rid).decor
  end

  defp decor_change(rid, id, info, parent) do
    %{
      residence: {1, rid},
      id: id,
      decor_type: 4,
      mannequin: 0,
      flags: 0,
      hook_index: 0,
      plot_index: 0x7FFF_FFFF,
      scale: 1.0,
      position: {50.0, -700.0, -100.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      decor_info_id: info,
      active_prop_unit_id: 0,
      parent_id: parent,
      colour_shift: 0,
      use_service_token: false
    }
  end

  test "a deleted character is no neighbour of anyone: it does not count toward the limit", %{owner: owner, visitor: visitor} do
    {:ok, own} = Housing.ensure_residence(owner)
    {:ok, theirs} = Housing.ensure_residence(visitor)
    :ok = Db.link(own.id, owner.id, theirs.id, visitor.id)
    assert Db.neighbour_count(own.id) == 1
    {:ok, _} = Characters.delete_character(visitor.account_id, visitor.id)
    assert Db.neighbours(own.id) == []
    assert Db.neighbour_count(own.id) == 0
  end

  test "a garden set to owner only shuts neighbours out", %{owner: owner, visitor: visitor, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:harvest_refused])
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {_, visitor_residence} = Housing.ensure_residence(visitor)
    :ok = Db.link(rid, owner.id, visitor_residence.id, visitor.id)

    {_, state} = Commands.run(["plug", "#{@mining_plot}", "8"], state)
    wait_until(fn -> length(nodes(key)) == 6 end, 3_000)
    call(key, :neighbours_changed)
    Housing.zone_request(state.session_data, {:flags, %{residence: {1, rid}, flags: 0, harvest_split: 0, garden_split: 5}})
    _ = summary(key)

    # The plug lays plantable ground: the owner sows Honeywheat (plant 3) on one, and it has grown.
    grounds = nodes(key)
    assert Enum.all?(grounds, &(&1.kind == :garden))
    assert grounds |> Enum.map(& &1.spawn_def.housing.slot) |> Enum.sort() == Enum.to_list(0..5)
    [ground | _] = grounds
    oguid = state.session_data.entity_guid

    :sys.replace_state(pid, fn st ->
      st = HousingPlugs.plant(st, oguid, ground.guid, 3)
      garden =
        Map.new(st.housing.residence.garden, fn {k, [plant, sown]} -> {k, [plant, sown - 86_400]} end)

      st = put_in(st.housing.residence.garden, garden)
      Enum.reduce(Map.keys(garden), st, &HousingPlugs.grown(&2, &1))
    end)

    assert [node] = Enum.filter(nodes(key), &(&1.kind == :plant))
    assert node.creature_id == 5_096
    vguid = join(key, visitor, forwarder(:visitor), node.position)
    Instance.activate_unit(key, vguid, node.guid, :plain)
    Instance.loot_list(pid)
    assert Enum.any?(nodes(key), &(&1.guid == node.guid))
    assert_receive {:event, :harvest_refused, %{reason: :owner_only}}
  end

  for {who, permission} <- [neighbour: 0, roommate: 1] do
    test "the Eldan Statue has no blessing for a visitor, and one for a #{who} (#1020)",
         %{owner: owner, visitor: visitor, state: state} do
      {state, key, pid} = at_home(state, owner)
      rid = Housing.residence_of(owner.id).id
      {_, _state} = Commands.run(["plug", "#{@mining_plot}", "90"], state)
      wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
      statue = hd(nodes(key))
      vguid = join(key, visitor, forwarder(:visitor), statue.position)
      blessings = fn -> pid |> auras(vguid) |> Enum.filter(&(&1 in Blessings.group())) |> Enum.uniq() end

      # (A press during the last one's global cooldown does nothing, so each is made again.)
      press = fn ->
        Instance.activate_unit(key, vguid, statue.guid)
        Process.sleep(1_500)
      end

      for _ <- 1..2, do: press.()
      assert blessings.() == []

      Db.put_neighbour(rid, visitor.id, unquote(permission))
      call(key, :neighbours_changed)
      Enum.find(1..4, fn _ -> press.() && blessings.() != [] end)
      assert [_one] = blessings.()
    end
  end

  test "the decor buffs are on in the whole residence, at once: when decor is placed or crated, and on arrival",
       %{owner: owner, visitor: visitor, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_interior_buffs])
    # (No tick in this test: nothing here may wait for one.)
    Application.put_env(:bezgelor_world, :housing_buff_tick_ms, 600_000)
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    oguid = EntityId.player(owner.id)
    [small, big, light] = [38_096, 38_098, 38_099]
    [small_id, big_id, light_id] = Enum.map([small, big, light], &buff_decor(state, rid, &1))

    # The owner stands outside, on the plots.
    refute HousingDoors.inside(:sys.get_state(pid), :sys.get_state(pid).housing.residence) == [oguid]
    assert decor_buffs(pid, oguid) == []

    move_decor(state, rid, small_id, 4)
    assert_buffs(pid, oguid, [small])
    assert_receive {:event, :housing_interior_buffs, %{residence_id: ^rid, spells: [^small], rested_bonus: bonus, entered: false}}
    assert_in_delta bonus, 0.2, 0.001

    # The client is told, so it shows it.
    [%{id: effect}] = BezgelorData.Store.get_spell4_effects(small)
    assert shown_effect?(oguid, effect), "no ServerSpellGo lists the decor's effect #{effect} on the player"

    # Another category is a second buff; a bigger decor of the same kind takes the small one's place.
    move_decor(state, rid, light_id, 4)
    assert_buffs(pid, oguid, [small, light])
    move_decor(state, rid, big_id, 4)
    assert_buffs(pid, oguid, [big, light])

    # Inside the house they stay.
    Instance.update_entity_position(key, oguid, {1482.4, -811.4, 1444.5})
    assert HousingDoors.inside(:sys.get_state(pid), :sys.get_state(pid).housing.residence) == [oguid]
    assert decor_buffs(pid, oguid) == [big, light]

    # A visitor has them on arrival.
    vguid = join(key, visitor, forwarder(:visitor), {1573.0, -707.0, 1322.0})
    _ = summary(key)
    assert_buffs(pid, vguid, [big, light])
    visitor_id = visitor.id
    assert_receive {:event, :housing_interior_buffs, %{character_id: ^visitor_id, spells: [^big, ^light], entered: true}}

    # Back in the crate, the small one's buff returns; with nothing placed, none is left.
    move_decor(state, rid, big_id, 0)
    assert_buffs(pid, oguid, [small, light])
    move_decor(state, rid, light_id, 0)
    move_decor(state, rid, small_id, 0)
    assert_buffs(pid, oguid, [])
    assert_buffs(pid, vguid, [])
  end

  test "the rested pool grows in the residence, outside the house and inside it, faster with decor", %{owner: owner, state: state} do
    # (The pool is saved through the quest store: the database one, to read it back.)
    old_store = Application.get_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
    on_exit(fn -> Application.put_env(:bezgelor_world, :quest_store, old_store) end)
    # (The test sends the ticks, each worth an hour.)
    Application.put_env(:bezgelor_world, :housing_buff_tick_ms, 600_000)
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    oguid = EntityId.player(owner.id)

    # (The zone queues the write.)
    pool = fn ->
      :ok = BezgelorDb.WriteBehind.flush(owner.id)
      Characters.get_character(owner.id).rest_bonus_xp || 0
    end

    hour = fn ->
      before = pool.()
      send(pid, {:housing, :interior_tick})
      _ = summary(key)
      pool.() - before
    end

    plain = hour.()
    assert plain > 0

    # A small buff: 20% more.
    move_decor(state, rid, buff_decor(state, rid, 38_096), 4)
    assert_in_delta hour.(), plain * 1.2, 1.0
    Instance.update_entity_position(key, oguid, {1482.4, -811.4, 1444.5})
    assert_in_delta hour.(), plain * 1.2, 1.0
  end

  # A decor with this buff, in the crate: its id.
  defp buff_decor(state, rid, spell) do
    info = Enum.find(BezgelorData.Housing.decor_list(), &(&1.spell4IdInteriorBuff == spell)).id
    had = MapSet.new(Db.load(rid).decor, & &1.id)
    {_, _state} = Commands.run(["decor", "add", "#{info}", "1"], state)
    [id] = for %{id: id} <- Db.load(rid).decor, id not in had, do: id
    id
  end

  # The decor is placed outside (type 4, a free place), or put back in the crate (0).
  defp move_decor(state, rid, id, type) do
    %{decor_info_id: info} = Enum.find(Db.load(rid).decor, &(&1.id == id))

    Housing.zone_request(state.session_data, {
      :decor_update,
      1,
      [
        %{
          residence: {1, rid},
          id: id,
          decor_type: type,
          mannequin: 0,
          flags: 0,
          hook_index: 0,
          plot_index: 0x7FFF_FFFF,
          scale: 1.0,
          position: {50.0, 5.0, -100.0},
          rotation: {0.0, 0.0, 0.0, 1.0},
          decor_info_id: info,
          active_prop_unit_id: 0,
          parent_id: 0,
          colour_shift: 0,
          use_service_token: false
        }
      ]
    })

    # (The request is a cast: the next call comes after it.)
    {:ok, _} = summary(state.session_data.zone_key)
  end

  # The decor's spells that are on the player.
  defp decor_buffs(pid, guid) do
    auras = :sys.get_state(pid).player_info[guid][:auras] || %{}
    Enum.sort(for {_, %{spell4_id: spell}} <- auras, spell in 38_096..38_111, uniq: true, do: spell)
  end

  # The zone casts a buff with a message to itself, so it is on a moment after the request (no tick runs meanwhile).
  defp assert_buffs(pid, guid, spells) do
    soon?(fn -> decor_buffs(pid, guid) == spells end)
    assert decor_buffs(pid, guid) == spells
  end

  # Was the owner's client (this process) sent a ServerSpellGo with the effect on `guid`?
  defp shown_effect?(guid, effect) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_go, data}} ->
        oracle(:server_spell_go, data)

        Enum.any?(SpellPacketDecode.go(data).targets, fn t ->
          t.unit_id == guid and Enum.any?(t.effects, &(&1.spell4_effect_id == effect))
        end) or shown_effect?(guid, effect)
    after
      1_000 -> false
    end
  end

  test "a stationary owner and visitor see a placed lamp's unit replaced on a move",
       %{owner: owner, visitor: visitor, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    conn = forwarder(:visitor)
    join(key, visitor, conn, {1573.0, -707.0, 1322.0})
    owner_conn = self()
    on_exit(fn -> Enum.each([owner_conn, conn], &BezgelorWorld.CreatureViewers.remove_all/1) end)

    {_, state} = Commands.run(["decor", "add", "67", "1"], state)
    [%{id: id}] = Db.load(rid).decor

    entry = %{
      residence: {1, rid},
      id: id,
      decor_type: 4,
      decor_info_id: 67,
      hook_index: 0,
      plot_index: 0x7FFF_FFFF,
      parent_id: 0,
      colour_shift: 0,
      scale: 1.0,
      position: {110.0, 8.0, 100.0},
      rotation: {0.0, 0.0, 0.0, 1.0}
    }

    Housing.zone_request(state.session_data, {:decor_update, 1, [entry]})
    assert {:ok, %{^id => old}} = call(key, :props)
    assert Instance.get_creature(key, old).entity.creature_id == 59_493
    assert_lamp_attachment(rid, id, old)

    # Start the move with both players looking at the original lamp.
    for pid <- [self(), conn], do: BezgelorWorld.CreatureViewers.add(old, pid)
    moved = %{entry | position: {112.0, 8.0, 100.0}}
    Housing.zone_request(state.session_data, {:decor_update, 1, [moved]})
    assert {:ok, %{^id => new}} = call(key, :props)
    refute new == old
    assert_lamp_attachment(rid, id, new)
    assert_received {:visitor, :server_entity_destroy, <<^old::little-32, _::bits>>}
    assert_received {:"$gen_cast", {:send_packet, :server_entity_destroy, <<^old::little-32, _::bits>>}}

    # Each connection received its attachment, so the create should already be in its mailbox.
    assert_received {:visitor, :server_entity_create, <<^new::little-32, _::bits>>}
    assert_received {:"$gen_cast", {:send_packet, :server_entity_create, <<^new::little-32, _::bits>>}}
  end

  defp assert_lamp_attachment(residence, decor, unit) do
    alias BezgelorProtocol.PacketReader

    assert_receive {:visitor, :server_housing_attach_unit_to_decor_item, data}, 2_000
    assert_received {:"$gen_cast", {:send_packet, :server_housing_attach_unit_to_decor_item, ^data}}
    {:ok, _realm, reader} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, ^residence, reader} = PacketReader.read_bits(reader, 64)
    {:ok, ^decor, reader} = PacketReader.read_bits(reader, 64)
    assert {:ok, ^unit, _} = PacketReader.read_bits(reader, 32)
  end

  test "usable decor spawns its prop, tells the client, and crating it removes the prop", %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    conn = forwarder(:visitor)
    {:ok, other} = Characters.create_character(owner.account_id, %{realm_id: owner.realm_id, name: "Looker#{System.unique_integer([:positive])}", sex: 0, race: 1, class: 1, faction_id: 166, level: 14, world_id: @open, world_zone_id: 0, location_x: 1.0, location_y: 1.0, location_z: 1.0})
    join(key, other, conn, {1573.0, -707.0, 1322.0})

    {info, creature} =
      Enum.find(
        for(d <- BezgelorData.Housing.decor_list(), d.housingDecorTypeId == 4, d.creature2IdActiveProp > 0, BezgelorWorld.Housing.Props.display_info(d.creature2IdActiveProp), do: {d.id, d.creature2IdActiveProp}),
        fn _ -> true end
      )

    {_, state} = Commands.run(["decor", "add", "#{info}", "1"], state)
    [%{id: decor_id}] = Db.load(rid).decor

    entry = fn type ->
      %{
        residence: {1, rid},
        id: decor_id,
        decor_type: type,
        mannequin: 0,
        flags: 0,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: {50.0, -700.0, -100.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        decor_info_id: info,
        active_prop_unit_id: 0,
        parent_id: 0,
        colour_shift: 0,
        use_service_token: false
      }
    end

    Housing.zone_request(state.session_data, {:decor_update, 1, [entry.(4)]})
    _ = summary(key)
    assert {:ok, %{^decor_id => unit}} = call(key, :props)

    # The prop stands at the decor's world position and the players are told.
    assert %{entity: %{creature_id: ^creature, position: {x, y, z}}} = Instance.get_creature(key, unit)
    assert_in_delta x, 1472.0 - 100.0, 0.01
    assert_in_delta y, -715.0 - 700.0, 0.01
    assert_in_delta z, 1440.0 - 50.0, 0.01
    assert_receive {:visitor, :server_housing_attach_unit_to_decor_item, data}, 2_000
    oracle(:server_housing_attach_unit_to_decor_item, data)
    Instance.loot_list(pid)

    # Back in the crate: the prop goes.
    Housing.zone_request(state.session_data, {:decor_update, 1, [entry.(0)]})
    _ = summary(key)
    assert {:ok, props} = call(key, :props)
    assert props == %{}
    assert Instance.get_creature(key, unit) == nil
  end

  # Decor on the house's plot is where the house's building is (`Rules.decor_axes/2`), and another house can be put
  # up without a change to the decor.
  test "another house on the plot moves the units of the decor on it", %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    {_, state} = Commands.run(["plug", "0", "293"], state)
    {_, state} = Commands.run(["decor", "add", "1782", "1"], state)
    [%{id: decor_id}] = Db.load(rid).decor

    entry = %{
      residence: {1, rid},
      id: decor_id,
      decor_type: 4,
      mannequin: 0,
      flags: 0,
      hook_index: 0,
      plot_index: 0,
      scale: 1.0,
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      decor_info_id: 1782,
      active_prop_unit_id: 0,
      parent_id: 0,
      colour_shift: 0,
      use_service_token: false
    }

    at = fn ->
      {:ok, %{^decor_id => unit}} = call(key, :props)
      Instance.get_creature(key, unit).entity.position
    end

    Housing.zone_request(state.session_data, {:decor_update, 1, [entry]})
    _ = summary(key)
    {x, y, z} = at.()
    assert_in_delta x, 1472.0 - 0.676 + 3.0, 0.001
    assert_in_delta y, -715.0 + 0.796 + 2.0, 0.001
    assert_in_delta z, 1440.0 + 0.941 - 1.0, 0.001

    {_, _state} = Commands.run(["plug", "0", "295"], state)
    _ = summary(key)
    {x, y, z} = at.()
    assert_in_delta x, 1472.0 - 3.498 + 3.0, 0.001
    assert_in_delta y, -715.0 - 0.44 + 2.0, 0.001
    assert_in_delta z, 1440.0 + 4.227 - 1.0, 0.001
  end

  # In a client the T-2 Holo-Target was the hologram inside a bigger cloth dummy, the decor's own model. The client's
  # edit mode stays on after the decorating window is closed, so the owner in it sees no more than a visitor.
  test "the owner and a visitor see a placed Holo-Target's hologram alone, in the edit mode too (#2557)",
       %{owner: owner, visitor: visitor, state: state} do
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id
    join(key, visitor, forwarder(:visitor), {1573.0, -707.0, 1322.0})
    # The owner's own connection from here on.
    join(key, owner, forwarder(:owner), {1573.0, -707.0, 1322.0})

    {_, state} = Commands.run(["decor", "add", "1782", "1"], state)
    [%{id: decor_id}] = Db.load(rid).decor

    message = fn entry_scale ->
      r = BezgelorWorld.Housing.Residence.from_db(Db.load(rid))
      entry = %{BezgelorWorld.Housing.Residence.packet_decor(r, r.decor[decor_id]) | scale: entry_scale}
      [%module{} = packet] = BezgelorProtocol.Packets.World.Housing.decor_messages([entry])
      {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
      BezgelorProtocol.PacketWriter.to_binary(writer)
    end

    Housing.zone_request(state.session_data, {:edit_mode, true})

    entry = %{
      residence: {1, rid},
      id: decor_id,
      decor_type: 4,
      mannequin: 0,
      flags: 0,
      hook_index: 0,
      plot_index: 0x7FFF_FFFF,
      scale: 2.0,
      # 5 m from the two of them.
      position: {123.0, 8.0, 101.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      decor_info_id: 1782,
      active_prop_unit_id: 0,
      parent_id: 0,
      colour_shift: 0,
      use_service_token: false
    }

    Housing.zone_request(state.session_data, {:decor_update, 1, [entry]})
    _ = summary(key)
    hidden = message.(0.01)
    for who <- [:visitor, :owner], do: assert_receive({^who, :server_housing_residence_decor, ^hidden}, 2_000)
    oracle(:server_housing_residence_decor, hidden)
    assert {:ok, %{^decor_id => unit}} = call(key, :props)
    assert Instance.get_creature(key, unit).entity.position == {1573.0, -707.0, 1317.0}

    # Moved: the client sends the size it was given. What is saved is the size the owner chose.
    Housing.zone_request(state.session_data, {:decor_update, 1, [%{entry | scale: 0.01, position: {124.0, 8.0, 101.0}}]})
    assert {:ok, %{^decor_id => moved}} = call(key, :props)
    assert Instance.get_creature(key, moved).entity.position == {1573.0, -707.0, 1316.0}
    for who <- [:visitor, :owner], do: assert_receive({^who, :server_housing_residence_decor, _hidden_again}, 2_000)
    assert [%{scale: 2.0, x: 124.0}] = Db.load(rid).decor

    # Refused (outside the home's bounds): the owner's client gets it back as it was.
    Housing.zone_request(state.session_data, {:decor_update, 1, [%{entry | position: {1.0e6, 8.0, 101.0}}]})
    _ = summary(key)
    {shown, hidden} = {message.(2.0), message.(0.01)}
    assert_receive {:owner, :server_housing_residence_decor, ^hidden}, 2_000
    for who <- [:visitor, :owner], do: refute_received({^who, :server_housing_residence_decor, ^shown})
  end

  # The Wishing Well (#1020): a finished plug stands the well unit in its fountain; a use shows the wish bar
  # (ActionBarSet 41219), a wish puts the bar away, is the character's one of the day and is told to the
  # residence's script, which brings what the wish's roll says (`Scripts.Housing.WishingWell`).
  test "a visitor is sent the house's bar on entry and has it back after the Workbench's; two bars of the plug give way one at a time (#3387)",
       %{owner: owner, visitor: visitor, state: state} do
    {_state, key, pid, oguid, unit} = training_grounds(state, owner)
    %{guid: bench, position: at} = unit.(TrainingGrounds.workbench())
    %{guid: computer, position: computer_at} = unit.(TrainingGrounds.computer())
    [computer_bar, bench_bar] = TrainingGrounds.bars()

    # The map entry of a visitor is the owner's: the same bar, in their own unit's name.
    {world, instance} = key
    vguid = EntityId.player(visitor.id)
    %{residence: entry} = BezgelorWorld.Housing.Login.packets(visitor, %{world_id: world, instance_id: instance})
    assert for({:server_show_action_bar, bin} <- entry, do: show_bar(bin)) == [{@floating, @house_bar, vguid}]

    assert ^vguid = join(key, visitor, forwarder(:visitor), at)
    Instance.activate_unit(key, vguid, bench)
    wait_until(fn -> bench_bar in auras(pid, vguid) end, 4_000)
    assert_receive {:visitor, :server_show_action_bar, bin}, 2_000
    assert {_slot, set, ^vguid} = show_bar(bin)
    assert set in [419, 1658]
    assert :cast == press(key, vguid, 2, 0)
    wait_until(fn -> bench_bar not in auras(pid, vguid) end, 3_000)
    _ = summary(key)
    assert List.last(for {@floating, set, unit} <- visitor_bars([]), do: {set, unit}) == {@house_bar, vguid}

    # The owner at home was sent none of it.
    assert floating_bars(key) == []

    # The computer's bar over the workbench's: the workbench's is back first, then the house's.
    Instance.player_moved(key, oguid, at, nil)
    Instance.activate_unit(key, oguid, bench)
    wait_until(fn -> bench_bar in auras(pid, oguid) end, 4_000)
    Instance.player_moved(key, oguid, computer_at, nil)
    Instance.activate_unit(key, oguid, computer)
    wait_until(fn -> computer_bar in auras(pid, oguid) end, 4_000)
    assert floating_bars(key) == [{419, oguid}, {373, oguid}]
    assert :cast == press(key, oguid, 4)
    wait_until(fn -> computer_bar not in auras(pid, oguid) end, 3_000)
    assert floating_bars(key) == [{419, oguid}]
    assert :cast == press(key, oguid, 2, 0)
    wait_until(fn -> bench_bar not in auras(pid, oguid) end, 3_000)
    assert floating_bars(key) == [{@house_bar, oguid}]
  end

  defp visitor_bars(acc) do
    receive do
      {:visitor, :server_show_action_bar, bin} -> visitor_bars([show_bar(bin) | acc])
    after
      200 -> Enum.reverse(acc)
    end
  end

  test "a player who leaves home with a plug's bar up is not sent the house's bar (#3387)", %{owner: owner, state: state} do
    {state, key, pid, oguid, unit} = training_grounds(state, owner)
    %{guid: bench, position: at} = unit.(TrainingGrounds.workbench())
    [_, bar] = TrainingGrounds.bars()
    Instance.player_moved(key, oguid, at, nil)
    Instance.activate_unit(key, oguid, bench)
    wait_until(fn -> bar in auras(pid, oguid) end, 4_000)
    assert {419, oguid} in floating_bars(key)

    location = %{world_id: @open, zone_id: 0, position: {10.0, 20.0, 30.0}}
    {:ok, packets, state} = BezgelorProtocol.Teleport.teleport_to(state, location)
    # The slot is empty, and no bar comes with the open world.
    assert floating_bars(key) == [{0, 0}]
    refute List.keymember?(packets, :server_show_action_bar, 0)
    state = enter_world(state)
    assert {@open, _} = state.session_data.zone_key
    assert floating_bars(key) == []

    # And the zone there has none for the slot to go back to.
    away = state.session_data.zone_key
    guid = state.session_data.entity_guid
    away_pid = GenServer.whereis(Instance.via_tuple(elem(away, 0), elem(away, 1)))
    refute :sys.get_state(away_pid).player_info[guid][:house_bar]
  end

  # Longer than the script takes to look whether a bar's unit still stands (`PlugUnits.watch_bar/3`, two seconds).
  @looked_ms 3_000

  # `bars` are on each of `guids` while the plug on `plot` stands, looked at once at least, and off them once it is gone.
  defp goes_with_its_plug(state, key, pid, plot, guids, bars) do
    up? = fn guid -> Enum.all?(bars, &(&1 in auras(pid, guid))) end
    wait_until(fn -> Enum.all?(guids, up?) end, 4_000)
    Process.sleep(@looked_ms)
    assert Enum.all?(guids, up?), "a bar went with its plug still there"
    _ = floating_bars(key)

    {_, _state} = Commands.run(["unplug", "#{plot}"], state)
    wait_until(fn -> nodes(key, plot) == [] end, 3_000)

    Process.sleep(@looked_ms)
    left = for guid <- guids, bar <- bars, bar in auras(pid, guid), do: {guid, bar}
    assert left == [], "the plug is gone, and these bars are still up: #{inspect(left)}"
  end

  test "the Training Grounds' bars go with the plug, the owner's and a visitor's, and the house's is back",
       %{owner: owner, visitor: visitor, state: state} do
    {state, key, pid, oguid, unit} = training_grounds(state, owner)
    %{guid: bench, position: at} = unit.(TrainingGrounds.workbench())
    %{guid: computer, position: computer_at} = unit.(TrainingGrounds.computer())
    [computer_bar, bench_bar] = TrainingGrounds.bars()
    vguid = join(key, visitor, forwarder(:visitor), at)

    # No button is pressed: nothing the plug brought is there, only the bars.
    for guid <- [oguid, vguid] do
      Instance.player_moved(key, guid, at, nil)
      Instance.activate_unit(key, guid, bench)
      wait_until(fn -> bench_bar in auras(pid, guid) end, 4_000)
      Instance.player_moved(key, guid, computer_at, nil)
      Instance.activate_unit(key, guid, computer)
    end

    # One of them walks out of the plot with the bars up.
    {x, y, z} = computer_at
    wait_until(fn -> computer_bar in auras(pid, vguid) end, 4_000)
    Instance.player_moved(key, vguid, {x + 150.0, y, z}, nil)

    goes_with_its_plug(state, key, pid, @large_plot, [oguid, vguid], [computer_bar, bench_bar])
    assert List.last(floating_bars(key)) == {@house_bar, oguid}
    assert List.last(for {@floating, set, unit} <- visitor_bars([]), do: {set, unit}) == {@house_bar, vguid}
  end

  test "a bar stays when another plug goes", %{owner: owner, state: state} do
    {state, key, pid, oguid, unit} = training_grounds(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@mining_plug}"], state)
    wait_until(fn -> length(nodes(key)) == 4 end, 3_000)
    %{guid: computer, position: at} = unit.(TrainingGrounds.computer())
    [bar, _] = TrainingGrounds.bars()
    Instance.player_moved(key, oguid, at, nil)
    Instance.activate_unit(key, oguid, computer)
    wait_until(fn -> bar in auras(pid, oguid) end, 4_000)

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> nodes(key) == [] end, 3_000)
    Process.sleep(@looked_ms)
    assert bar in auras(pid, oguid)
  end

  test "the Tiki Lounge's bars go with the plug, and the house's is back", %{owner: owner, state: state} do
    {bell_id, board_id} = TikiLounge.fixtures()
    {state, key, pid, oguid, bell} = plug_at_home(state, owner, 377, bell_id, 8)
    [bell_bar, board_bar] = TikiLounge.bars()
    Instance.activate_unit(key, oguid, bell.guid)
    wait_until(fn -> bell_bar in auras(pid, oguid) end, 4_000)
    Instance.activate_unit(key, oguid, Enum.find(nodes(key), &(&1.creature_id == board_id)).guid)
    goes_with_its_plug(state, key, pid, @mining_plot, [oguid], [bell_bar, board_bar])
    assert List.last(floating_bars(key)) == {@house_bar, oguid}
  end

  @tag :wishing_well
  test "the Wishing Well's bar goes with the plug, and the house's is back", %{owner: owner, state: state} do
    {state, key, pid, guid, well} = at_the_well(state, owner)
    Instance.activate_unit(key, guid, well, :plain)
    goes_with_its_plug(state, key, pid, @mining_plot, [guid], [WishingWell.bar()])
    assert floating_bars(key) == [{@house_bar, guid}]
  end

  @wishing_well 213

  defp wells(key), do: Enum.filter(nodes(key), &(&1.kind == :wishing_well))

  defp auras(pid, guid),
    do: for({_, aura} <- :sys.get_state(pid).player_info[guid][:auras] || %{}, do: aura.spell4_id)

  defp units_of(key, creature_id, at, range \\ 60.0),
    do:
      key
      |> Instance.creatures_in_range(at, range)
      |> Enum.filter(&(&1.entity.creature_id == creature_id))

  # A plug on a 1x2 or 1x1 plot of the owner's home, the owner at its unit `creature_id`.
  defp plug_at_home(state, owner, plug, creature_id, count) do
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{plug}", "2"], state)
    wait_until(fn -> length(nodes(key)) == count end, 3_000)
    unit = Enum.find(nodes(key), &(&1.creature_id == creature_id))
    guid = state.session_data.entity_guid
    Instance.player_moved(key, guid, unit.position, nil)
    {state, key, pid, guid, unit}
  end

  test "a Hologram Projector shows another hologram at the same place, and unplugging leaves none", %{owner: owner, state: state} do
    {state, key, _pid, oguid, projector} = plug_at_home(state, owner, 314, 40_227, 2)
    shown = fn -> units_of(key, 40_229, projector.position) end
    [%{entity: %{guid: first, position: place, rotation: rotation}}] = shown.()

    for _ <- 1..2 do
      [%{entity: %{guid: before}}] = shown.()
      Instance.activate_unit(key, oguid, projector.guid)
      wait_until(fn -> match?([%{entity: %{guid: g}}] when g != before, shown.()) end, 5_000)
    end

    assert [%{entity: %{guid: last, position: ^place, rotation: turned}}] = shown.()
    assert last != first
    assert_in_delta elem(turned, 0), elem(rotation, 0), 0.001

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> shown.() == [] end, 5_000)
  end

  test "the Tiki Lounge opens with a bartender and a Trivia Night; its bell and its board change them; a drink works; all go with the plug",
       %{owner: owner, state: state} do
    {bell_id, board_id} = TikiLounge.fixtures()
    {state, key, pid, oguid, bell} = plug_at_home(state, owner, 377, bell_id, 8)
    at = bell.position
    board = Enum.find(nodes(key), &(&1.creature_id == board_id))
    [bell_bar, board_bar] = TikiLounge.bars()
    here = fn ids -> ids |> Enum.filter(&(units_of(key, &1, at) != [])) |> Enum.sort() end
    bartenders = TikiLounge.greetings() |> Map.keys() |> Enum.sort()
    dating = TikiLounge.guests(:dating) |> Map.keys() |> Enum.sort()
    trivia = TikiLounge.guests(:trivia) |> Map.keys() |> Enum.sort()
    said = fn -> for {:say, {:spawned, {:bartender, _}}, {:text_id, text}} <- script_log(key), do: text end

    # Somebody is there from the start: Mojo, who greets the owner at the bar once, and the guests of a Trivia Night.
    {first_bartender, :trivia} = TikiLounge.opening()
    wait_until(fn -> here.(bartenders) == [first_bartender] and here.(trivia) == trivia end, 5_000)
    wait_until(fn -> said.() != [] end, 5_000)
    look = fn ->
      %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == "TikiLounge"))
      Instance.scripts(key, {:trigger, id, :on_timer, [:look, nil]})
    end
    look.()
    assert length(said.()) == 1
    assert here.(dating) == []

    # The bell: one bartender at a time, and Cancel puts the bar away.
    Instance.activate_unit(key, oguid, bell.guid)
    wait_until(fn -> bell_bar in auras(pid, oguid) end, 4_000)
    assert :cast == press(key, oguid, 1)
    wait_until(fn -> here.(bartenders) == [45_888] end, 3_000)
    assert :cast == press(key, oguid, 2)
    wait_until(fn -> here.(bartenders) == [45_891] end, 3_000)
    assert {417, oguid} in floating_bars(key)
    assert :cast == press(key, oguid, 3)
    wait_until(fn -> bell_bar not in auras(pid, oguid) end, 3_000)
    assert length(said.()) == 3
    # The house's own bar is back (#3387).
    assert floating_bars(key) == [{@house_bar, oguid}]

    # The board: one evening at a time.
    Instance.activate_unit(key, oguid, board.guid)
    wait_until(fn -> board_bar in auras(pid, oguid) end, 4_000)
    assert :cast == press(key, oguid, 0)
    wait_until(fn -> here.(dating) == dating and here.(trivia) == [] end, 3_000)
    assert :cast == press(key, oguid, 1)
    wait_until(fn -> here.(trivia) == trivia and here.(dating) == [] end, 3_000)

    # Thunkit's first question.
    question = {:text_id, elem(hd(TikiLounge.scene(:trivia)), 1)}
    wait_until(fn -> Enum.any?(script_log(key), &match?({:say, _, ^question}, &1)) end, 5_000)

    # The end of the event leaves the bartender, and no other event begins by itself.
    assert :cast == press(key, oguid, 2)
    wait_until(fn -> here.(trivia) == [] end, 3_000)
    look.()
    look.()
    assert here.(dating ++ trivia) == []
    assert here.(bartenders) == [45_891]

    # The board's Cancel, and the house's own bar again (#3387).
    assert {418, oguid} in floating_bars(key)
    assert :cast == press(key, oguid, 3)
    wait_until(fn -> board_bar not in auras(pid, oguid) end, 3_000)
    assert floating_bars(key) == [{@house_bar, oguid}]

    # A drink.
    drink = Enum.find(nodes(key), &(&1.creature_id == 46_168))
    Instance.player_moved(key, oguid, drink.position, nil)
    Instance.activate_unit(key, oguid, drink.guid)
    wait_until(fn -> TikiLounge.drinks()[46_168] in auras(pid, oguid) end, 5_000)

    {_, _state} = Commands.run(["unplug", "#{@mining_plot}"], state)
    wait_until(fn -> here.(bartenders) == [] end, 5_000)
  end

  test "the Hobo Train's hobos are friendly and four of them walk; the liquor blinds and the belongings disguise",
       %{owner: owner, state: state} do
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@large_plot}", "304", "2"], state)
    wait_until(fn -> length(nodes(key, @large_plot)) == 12 end, 3_000)
    oguid = state.session_data.entity_guid
    unit = fn creature_id -> Enum.find(nodes(key, @large_plot), &(&1.creature_id == creature_id)) end
    %{liquor: liquor, disguise: disguise} = HoboTrain.spells()

    for %{creature_id: id, guid: guid} <- nodes(key, @large_plot), id in Map.keys(HoboTrain.lines()) do
      faction = Instance.get_creature(key, guid).entity.faction
      assert BezgelorWorld.Faction.disposition(faction, owner.faction_id) != :hostile
    end

    walkers = for id <- Map.keys(HoboTrain.walks()), do: unit.(id).guid
    wait_until(fn -> walkers -- for({:patrol, guid, _, _} <- script_log(key), do: guid) == [] end, 8_000)

    container = unit.(48_777)
    Instance.player_moved(key, oguid, container.position, nil)
    Instance.activate_unit(key, oguid, container.guid)
    wait_until(fn -> liquor in auras(pid, oguid) end, 6_000)
    wait_until(fn -> liquor not in auras(pid, oguid) end, 8_000)

    # The belongings put the disguise on, and off again.
    belongings = unit.(48_854)
    Instance.player_moved(key, oguid, belongings.position, nil)
    Instance.activate_unit(key, oguid, belongings.guid)
    wait_until(fn -> disguise in auras(pid, oguid) end, 6_000)
    Instance.activate_unit(key, oguid, belongings.guid)
    wait_until(fn -> disguise not in auras(pid, oguid) end, 6_000)
  end

  test "the Containment Unit: a Shade Trap takes the spirit out of haunted decor; carried to the unit in time it is captured",
       %{owner: owner, state: state} do
    {state, key, pid, oguid, unit} = plug_at_home(state, owner, 525, 66_057, 6)
    rid = Housing.residence_of(owner.id).id
    %{haunted: haunted, full: full, distraction: distraction, spirit_form: spirit_form} = ContainmentUnit.spells()
    [first, second | _] = ContainmentUnit.spirits()
    on = fn guid -> for {_, aura} <- (Instance.get_creature(key, guid) || %{})[:auras] || %{}, do: aura.spell4_id end
    achievements = fn -> BezgelorWorld.Progress.PlayerCache.get(owner.id).achievements end
    hidden = fn -> :sys.get_state(pid).player_info[oguid][:script_hidden] || MapSet.new() end
    captured = for %{captured: id} <- ContainmentUnit.spirits(), into: %{}, do: {id, Enum.find(nodes(key), &(&1.creature_id == id)).guid}

    look = fn ->
      %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == "ContainmentUnit"))
      Instance.scripts(key, {:trigger, id, :on_timer, [:look, nil]})
    end

    # Nobody has captured one yet: none of the four shows.
    look.()
    wait_until(fn -> Enum.all?(Map.values(captured), &(&1 in hidden.())) end, 3_000)

    place = fn info, position ->
      {_, _} = Commands.run(["decor", "add", "#{info}", "1"], state)
      %{id: id} = Enum.find(Db.load(rid).decor, &(&1.decor_info_id == info))

      entry = %{
        residence: {1, rid},
        id: id,
        decor_type: 4,
        mannequin: 0,
        flags: 0,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: position,
        rotation: {0.0, 0.0, 0.0, 1.0},
        decor_info_id: info,
        active_prop_unit_id: 0,
        parent_id: 0,
        colour_shift: 0,
        use_service_token: false
      }

      Housing.zone_request(state.session_data, {:decor_update, 1, [entry]})
      _ = summary(key)
      {:ok, %{^id => guid}} = call(key, :props)
      guid
    end

    # An effigy by itself is haunted, and stays so.
    effigy = place.(1750, {123.0, 8.0, 101.0})
    look.()
    wait_until(fn -> haunted in on.(effigy) end, 3_000)

    # An empty trap gives nothing to who collects it.
    trap = place.(1807, {123.0, 8.0, 130.0})
    trap_at = Instance.get_creature(key, trap).entity.position
    look.()
    assert full not in on.(trap)
    Instance.player_moved(key, oguid, trap_at, nil)
    Instance.activate_unit(key, oguid, trap)
    Process.sleep(2_600)
    assert distraction not in auras(pid, oguid)

    # Within its 10 m it draws the spirit in, which is seen on its way.
    trap = place.(1807, {123.0, 8.0, 107.0})
    trap_at = Instance.get_creature(key, trap).entity.position
    look.()
    wait_until(fn -> full in on.(trap) and haunted not in on.(effigy) end, 3_000)
    assert [_] = units_of(key, first.loose, trap_at)
    wait_until(fn -> units_of(key, first.loose, trap_at) == [] end, 4_000)

    # Collected: the spirit is on the player, who is disoriented, and the trap is empty.
    Instance.player_moved(key, oguid, trap_at, nil)
    Instance.activate_unit(key, oguid, trap)
    wait_until(fn -> distraction in auras(pid, oguid) and first.carry in auras(pid, oguid) end, 5_000)
    wait_until(fn -> full not in on.(trap) end, 3_000)
    assert first.achievement not in achievements.()

    # Stored: it is captured, for this player to see, and the player gets the Spirit Form.
    Instance.player_moved(key, oguid, unit.position, nil)
    Instance.activate_unit(key, oguid, unit.guid)
    wait_until(fn -> spirit_form in auras(pid, oguid) end, 5_000)
    wait_until(fn -> distraction not in auras(pid, oguid) and first.carry not in auras(pid, oguid) end, 3_000)
    wait_until(fn -> first.achievement in achievements.() end, 3_000)
    look.()
    assert captured[first.captured] not in hidden.()
    assert captured[second.captured] in hidden.()

    # Nothing carried: the unit does nothing more.
    Instance.activate_unit(key, oguid, unit.guid)
    Process.sleep(1_500)
    assert for(%{achievement: id} <- ContainmentUnit.spirits(), id in achievements.(), do: id) == [first.achievement]
  end

  test "the Containment Unit: Cleansing a haunted decor lets its spirit out, and a spirit not brought in in time escapes",
       %{owner: owner, state: state} do
    {state, key, pid, oguid, unit} = plug_at_home(state, owner, 525, 66_057, 6)
    [first | _] = ContainmentUnit.spirits()
    %{distraction: distraction, spirit_form: spirit_form} = ContainmentUnit.spells()
    {_, state} = Commands.run(["decor", "add", "1805", "1"], state)
    {_, _} = Commands.run(["decor", "add", "1807", "1"], state)
    rid = Housing.residence_of(owner.id).id

    place = fn info, position ->
      %{id: id} = Enum.find(Db.load(rid).decor, &(&1.decor_info_id == info))

      Housing.zone_request(
        state.session_data,
        {:decor_update, 1,
         [
           %{
             residence: {1, rid},
             id: id,
             decor_type: 4,
             mannequin: 0,
             flags: 0,
             hook_index: 0,
             plot_index: 0x7FFF_FFFF,
             scale: 1.0,
             position: position,
             rotation: {0.0, 0.0, 0.0, 1.0},
             decor_info_id: info,
             active_prop_unit_id: 0,
             parent_id: 0,
             colour_shift: 0,
             use_service_token: false
           }
         ]}
      )

      _ = summary(key)
      {:ok, %{^id => guid}} = call(key, :props)
      {guid, Instance.get_creature(key, guid).entity.position}
    end

    script = fn callback, args ->
      %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == "ContainmentUnit"))
      Instance.scripts(key, {:trigger, id, callback, args})
    end

    {mask, mask_at} = place.(1805, {123.0, 8.0, 101.0})
    script.(:on_timer, [:look, nil])
    Instance.player_moved(key, oguid, mask_at, nil)
    Instance.activate_unit(key, oguid, mask)
    wait_until(fn -> length(units_of(key, first.loose, mask_at)) == 1 end, 5_000)

    # A trap put down now takes the loose one.
    {trap, trap_at} = place.(1807, {123.0, 8.0, 107.0})
    script.(:on_timer, [:look, nil])
    wait_until(fn -> units_of(key, first.loose, mask_at) == [] end, 5_000)
    Instance.player_moved(key, oguid, trap_at, nil)
    Instance.activate_unit(key, oguid, trap)
    wait_until(fn -> distraction in auras(pid, oguid) and first.carry in auras(pid, oguid) end, 5_000)

    # The 18 s are over (the timer's own call): the spirit is gone and the unit has nothing to take.
    script.(:on_timer, [{:escaped, oguid}, nil])
    wait_until(fn -> first.carry not in auras(pid, oguid) end, 3_000)
    Instance.player_moved(key, oguid, unit.position, nil)
    Instance.activate_unit(key, oguid, unit.guid)
    Process.sleep(1_500)
    refute first.achievement in BezgelorWorld.Progress.PlayerCache.get(owner.id).achievements
    refute spirit_form in auras(pid, oguid)
  end

  # The three steps before are done away from home (`/c quest step`).
  test "the Corrupted Laboratory: Batteries Not Included from its Control Panel to the last control and back, then its Grav Lift",
       %{owner: owner, state: state} do
    owner = BezgelorDb.Repo.update!(Ecto.Changeset.change(owner, level: 50))
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@large_plot}", "516", "2"], state)
    wait_until(fn -> length(nodes(key, @large_plot)) == 30 end, 3_000)
    oguid = state.session_data.entity_guid
    all = fn creature_id -> Enum.filter(nodes(key, @large_plot), &(&1.creature_id == creature_id)) end
    quest = fn -> :sys.get_state(pid).player_info[oguid].quests.quests[9585] end
    sees = fn unit ->
      info = :sys.get_state(pid).player_info[oguid]
      unit.guid not in (info[:script_hidden] || []) and unit.guid not in (info[:gated_units] || [])
    end

    # The creatures of the plug whose units only some steps of the quest show, and which of them the player sees.
    stepped = [63_077, 63_079, 63_081, 63_384, 63_385, 63_387, 63_784 | CorruptedLaboratory.controls()]
    shown = fn -> for id <- stepped, Enum.any?(all.(id), sees), do: id end
    last_step = Enum.sort([63_387 | CorruptedLaboratory.controls()])
    wait_until(fn -> shown.() == [63_077] end, 3_000)

    use = fn unit ->
      Instance.player_moved(key, oguid, unit.position, nil)
      Instance.activate_unit(key, oguid, unit.guid)
    end

    # The panel gives the quest.
    [panel] = all.(63_077)
    Instance.player_moved(key, oguid, panel.position, nil)
    Instance.quest_accept(key, oguid, 9585)
    wait_until(fn -> match?(%{state: 1}, quest.()) end, 3_000)
    wait_until(fn -> shown.() == [] end, 3_000)
    assert {:ok, _} = Instance.quest_command(key, oguid, {:step, 9585, 3})
    wait_until(fn -> shown.() == [63_385] end, 3_000)
    gels = CorruptedLaboratory.gels()
    wait_until(fn -> Enum.all?(Map.keys(gels), fn id -> not sees.(hd(all.(id))) end) end, 4_000)

    # Each tube is filled once and shows its own gel.
    earned = fn -> gels |> Map.values() |> Enum.filter(&(&1 in BezgelorWorld.Progress.PlayerCache.get(owner.id).achievements)) |> Enum.sort() end
    # The zone lists its units in no order: the first tube here is the one the first gel (63696, 5452) stands in.
    [%{position: {gel_x, gel_y, gel_z}}] = all.(63_696)

    [tube | _] =
      tubes = Enum.sort_by(all.(63_385), fn %{position: {x, y, z}} -> (x - gel_x) ** 2 + (y - gel_y) ** 2 + (z - gel_z) ** 2 end)

    use.(tube)
    wait_until(fn -> earned.() == [5452] end, 5_000)
    wait_until(fn -> Enum.at(quest.().objectives, 3) != 0 end, 3_000)
    # Each has a bit of its own: only the one that is filled is done with.
    wait_until(fn -> Enum.map(tubes, sees) == [false, true, true] end, 3_000)
    for tube <- tl(tubes), do: (use.(tube); Process.sleep(2_600))
    wait_until(fn -> earned.() == [5452, 5453, 5454] end, 5_000)
    wait_until(fn -> Enum.sort(shown.()) == [63_081, 63_384] end, 3_000)
    for tube <- all.(63_384), do: (use.(tube); Process.sleep(2_600))
    wait_until(fn -> earned.() == Enum.sort(Map.values(gels)) end, 5_000)
    assert %{state: 1} = quest.()
    wait_until(fn -> Enum.sort(shown.()) == Enum.sort([63_079, 63_081 | last_step]) end, 3_000)

    # Being on the plot does not do the last step, nor does a wrong order.
    controls = for id <- CorruptedLaboratory.controls(), do: hd(all.(id))
    [first, second, third, fourth] = controls
    # Its answer's text (read at once: the zone's log is of 100 actions, so the first answers are out of it before the last).
    answers = fn -> for %{action: {:whisper, _, ^oguid, {:text_id, _}}} = entry <- Instance.scripts(key, :log), do: entry end
    press = fn control ->
      before = answers.()
      use.(control)
      wait_until(fn -> answers.() -- before != [] end, 6_000)
      [%{action: {:whisper, _, _, {:text_id, text}}}] = answers.() -- before
      text
    end

    assert [press.(first), press.(third)] == [590_777, 590_776]
    assert %{state: 1} = quest.()

    for control <- [first, second, third], do: press.(control)
    assert %{state: 1} = quest.()
    press.(fourth)
    wait_until(fn -> match?(%{state: 2}, quest.()) end, 3_000)
    wait_until(fn -> 63_077 in shown.() and not Enum.any?(last_step, &(&1 in shown.())) end, 3_000)

    # The lift takes nobody up before the quest is handed in.
    [lift] = all.(63_783)
    Instance.player_moved(key, oguid, lift.position, nil)
    Process.sleep(1_200)
    assert CorruptedLaboratory.phageform() not in auras(pid, oguid)
    Instance.player_moved(key, oguid, panel.position, nil)
    Instance.quest_complete(key, oguid, 9585, 0, false)
    wait_until(fn -> match?(%{state: 3}, quest.()) end, 5_000)
    wait_until(fn -> 63_784 in shown.() end, 3_000)

    Instance.player_moved(key, oguid, lift.position, nil)
    wait_until(fn -> CorruptedLaboratory.phageform() in auras(pid, oguid) end, 8_000)
    {_, y, _} = :sys.get_state(pid).entities[oguid].position
    {_, lift_y, _} = lift.position
    assert y - lift_y > 30
  end

  test "the Corrupted Laboratory's sky goes with the plug, and with who leaves", %{
    owner: owner,
    state: state
  } do
    owner = BezgelorDb.Repo.update!(Ecto.Changeset.change(owner, level: 50))
    {state, key, pid} = at_home(state, owner)
    guid = state.session_data.entity_guid
    sky = CorruptedLaboratory.skybox()

    up = fn ->
      {_, _} = Commands.run(["plug", "#{@large_plot}", "516", "2"], state)
      wait_until(fn -> length(nodes(key, @large_plot)) == 30 end, 3_000)
    end

    up.()
    panel = Enum.find(nodes(key, @large_plot), &(&1.creature_id == 63_077))
    Instance.player_moved(key, guid, panel.position, nil)
    Instance.quest_accept(key, guid, 9585)

    wait_until(
      fn -> match?(%{state: 1}, :sys.get_state(pid).player_info[guid].quests.quests[9585]) end,
      3_000
    )

    assert {:ok, _} = Instance.quest_command(key, guid, {:step, 9585, 5})
    assert soon?(fn -> sky in auras(pid, guid) end, 4_000), "no sky while the controls wait"

    {_, _} = Commands.run(["unplug", "#{@large_plot}"], state)
    wait_until(fn -> nodes(key, @large_plot) == [] end, 3_000)

    assert soon?(fn -> sky not in auras(pid, guid) end, 4_000),
           "the sky stays without its laboratory"

    up.()
    wait_until(fn -> sky in auras(pid, guid) end, 4_000)
    taken_off = fn -> Enum.count(script_log(key), &(&1 == {:remove_aura, guid, sky})) end
    before = taken_off.()
    {:ok, _entity, _airborne} = GenServer.call(pid, {:leave_for_move, guid})
    assert taken_off.() == before + 1, "the sky goes along with who leaves"
  end

  test "the Rocket Platform's elevator takes a player who stands on it to the deck, comes when called, and goes with its plug",
       %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@large_plot}", "548", "2"], state)
    wait_until(fn -> length(nodes(key, @large_plot)) == 1 end, 3_000)
    [%{guid: elevator, position: {x, y, z}}] = nodes(key, @large_plot)
    oguid = state.session_data.entity_guid

    height = fn ->
      {:ok, {now_x, now_y, now_z}} = Instance.platform_to_world(key, elevator, {0.0, 0.0, 0.0})
      assert abs(now_x - x) + abs(now_z - z) < 0.01
      now_y
    end

    assert_in_delta height.(), y, 0.01

    Instance.player_moved(key, oguid, {x, y + 0.1, z}, nil)
    wait_until(fn -> height.() > y + 5 and height.() < y + 15 end, 8_000)
    wait_until(fn -> height.() > y + 20 end, 10_000)

    # From the ground beside the shaft: it is called, sooner than it comes back by itself (15 s empty), and comes down.
    Instance.player_moved(key, oguid, {x, y - 1.1, z - 3.8}, nil)
    wait_until(fn -> height.() < y + 19 end, 8_000)
    wait_until(fn -> abs(height.() - y) < 0.01 end, 30_000)

    {_, _state} = Commands.run(["unplug", "#{@large_plot}"], state)
    wait_until(fn -> Instance.platform_to_world(key, elevator, {0.0, 0.0, 0.0}) == :error end, 5_000)
  end

  test "the Ferris Wheel turns, its cars go round for who sees them, a rider is where the car is, and all goes with the plug",
       %{owner: owner, state: state} do
    {state, key, _pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@large_plot}", "312", "2"], state)
    wait_until(fn -> length(nodes(key, @large_plot)) == 13 end, 3_000)
    cars = for %{creature_id: 41_286, guid: guid} <- nodes(key, @large_plot), do: guid
    [wheel] = for %{creature_id: 62_394, guid: guid} <- nodes(key, @large_plot), do: guid

    # The wheel is the one the cell draws: the client knows it by the prop's id and the plot's world socket.
    socket = Plugs.plot_socket_id(Housing.residence_of(owner.id).property_info_id, @large_plot)
    assert socket > 0
    assert %{active_prop_id: 2_368_695, socket_id: ^socket} = Instance.get_creature(key, wheel).spawn_def

    places = fn -> for(car <- cars, do: elem(Instance.platform_to_world(key, car, {0.0, 0.0, 0.0}), 1)) end
    before = places.()
    heights = for {_, y, _} <- before, do: y
    assert Enum.max(heights) - Enum.min(heights) > 44
    wait_until(fn -> Enum.zip(before, places.()) |> Enum.all?(fn {a, b} -> distance(a, b) > 3 end) end, 5_000)
    wait_until(fn -> {:stand_state, wheel, 4} in script_log(key) end, 6_000)

    {_, _state} = Commands.run(["unplug", "#{@large_plot}"], state)
    wait_until(fn -> Instance.platform_to_world(key, hd(cars), {0.0, 0.0, 0.0}) == :error end, 5_000)
  end

  defp script_log(key), do: Enum.map(Instance.scripts(key, :log), & &1.action)

  defp wish(key, player, wish, roll, well) do
    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == "WishingWell"))
    data = %{player: player, wish: wish, roll: roll, well: well}
    Instance.scripts(key, {:trigger, id, :on_signal, [:wish, data]})
  end

  defp mails(character), do: BezgelorDb.Mail.list_all(character.id)

  # Credits paid as a reward (the tests' quest store keeps them in memory).
  defp paid(character), do: get_in(MemoryStore.dump(character.id), [:currency, 1]) || 0

  # The fountain's centre on the plot: the plot's centre and ground plus the prop's place in the cell.
  defp fountain(owner) do
    property = Housing.residence_of(owner.id).property_info_id
    {ax, ay, az} = Plugs.anchor(property, @mining_plot)
    {ax - 0.26, ay, az + 0.05}
  end

  # The owner at home with a finished Wishing Well, standing outside its rim (9 m from the centre);
  # `well` is the place of the well nearest to them.
  defp at_the_well(state, owner) do
    Wishes.forget(owner.id)
    MemoryStore.reset(owner.id)
    {state, key, pid} = at_home(state, owner)
    {_, state} = Commands.run(["plug", "#{@mining_plot}", "#{@wishing_well}"], state)
    wait_until(fn -> length(wells(key)) == 8 end, 3_000)
    {cx, cy, cz} = fountain(owner)
    at = {cx + 9.0, cy, cz}
    guid = state.session_data.entity_guid
    Instance.player_moved(key, guid, at, nil)
    %{guid: well} = Enum.min_by(wells(key), &distance(&1.position, at))
    {state, key, pid, guid, well}
  end

  @tag :wishing_well
  test "a Wishing Well stands its well inside the fountain's rim; a use shows the wish bar, a wish puts it away and is the day's (#1020)",
       %{owner: owner, state: state} do
    {state, key, pid, guid, well} = at_the_well(state, owner)

    # Eight places around the fountain's centre, 5.5 m out and 1 m up; the player at the rim has one
    # within the use's reach.
    {cx, cy, cz} = fountain(owner)
    wells = wells(key)

    for %{creature_id: id, plug_item_id: plug, position: {x, y, z}} <- wells do
      assert {id, plug} == {39_042, @wishing_well}
      assert_in_delta :math.sqrt((x - cx) ** 2 + (z - cz) ** 2), 5.5, 0.01
      assert_in_delta y, cy + 1.0, 0.01
    end

    assert distance(Enum.find(wells, &(&1.guid == well)).position, {cx + 9.0, cy, cz}) < 4.5

    # A NonPlayer unit, as its Creature2 is created, drawn as the invisible man.
    assert %{entity_type: 0, display_info: 21_780, faction1: 219} =
             ServerEntityCreate.from_creature(Instance.get_creature(key, well))

    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> WishingWell.bar() in auras(pid, guid) end, 3_000)

    # Wish for Riches, the second button of the floating bar, at the well.
    button = %{set: 7, index: 1, target: well, position: nil, client_cast_id: 31}
    assert {369, guid} in floating_bars(key)
    assert :cast == Instance.bar_button(key, guid, button)
    wait_until(fn -> WishingWell.bar() not in auras(pid, guid) end, 3_000)
    assert Wishes.wished?(owner.id)
    # The house's own bar is back (#3387).
    assert floating_bars(key) == [{@house_bar, guid}]

    assert Enum.any?(
             script_log(key),
             &match?({:signal, :map, :wish, %{wish: :riches, well: ^well}}, &1)
           ),
           inspect(script_log(key))

    # Riches brought the Credit Bureau's letter with 75 copper, or a pile or the chest and its money.
    letter = Enum.find(mails(owner), &(&1.creature_id == 39_106))
    paid = paid(owner)

    assert (letter != nil and letter.currency_amount == 75) or paid in [100, 250, 500],
           "letter #{inspect(letter)}, credits #{paid}"

    # The day's wish is made: another use shows no bar, and the well says so.
    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> {:whisper, well, guid, WishingWell.refusal()} in script_log(key) end, 3_000)
    refute WishingWell.bar() in auras(pid, guid)

    # `/c house wish` gives the day's wish back: the next use shows the bar again.
    {_, _state} = Commands.run(["wish"], state)
    refute Wishes.wished?(owner.id)
    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> WishingWell.bar() in auras(pid, guid) end, 3_000)
  end

  @tag :wishing_well
  test "the well says what its bar is for, once; the bar stays up when the well is used again before a wish is made", %{
    owner: owner,
    state: state
  } do
    {_state, key, pid, guid, well} = at_the_well(state, owner)
    _ = floating_bars(key)

    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> WishingWell.bar() in auras(pid, guid) end, 3_000)
    assert floating_bars(key) == [{369, guid}]

    told = fn ->
      Enum.count(script_log(key), &match?({:whisper, _, ^guid, _}, &1))
    end

    assert {:whisper, well, guid, WishingWell.invitation()} in script_log(key)
    assert told.() == 1

    # Again, at the well itself and at another of its places.
    other = Enum.find(wells(key), &(&1.guid != well)).guid

    for unit <- [well, other] do
      Instance.activate_unit(key, guid, unit, :plain)
      Process.sleep(1_000)
      assert WishingWell.bar() in auras(pid, guid)
      assert {369, guid} == List.last([{369, guid} | floating_bars(key)])
      assert told.() == 1
    end
  end

  @tag :wishing_well
  test "a wish made elsewhere that day is refused at the bar; Cancel puts the bar away", %{
    owner: owner,
    state: state
  } do
    {_state, key, pid, guid, well} = at_the_well(state, owner)

    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> WishingWell.bar() in auras(pid, guid) end, 3_000)
    assert :ok = Wishes.claim(owner.id)

    assert :cast ==
             Instance.bar_button(key, guid, %{
               set: 7,
               index: 0,
               target: well,
               position: nil,
               client_cast_id: 32
             })

    wait_until(fn -> {:whisper, well, guid, WishingWell.refusal()} in script_log(key) end, 3_000)
    wait_until(fn -> WishingWell.bar() not in auras(pid, guid) end, 3_000)
    refute Enum.any?(script_log(key), &match?({:signal, :map, :wish, _}, &1))

    # Cancel (the fourth button).
    Wishes.forget(owner.id)
    Instance.activate_unit(key, guid, well, :plain)
    wait_until(fn -> WishingWell.bar() in auras(pid, guid) end, 3_000)
    assert {369, guid} in floating_bars(key)

    assert :cast ==
             Instance.bar_button(key, guid, %{
               set: 7,
               index: 3,
               target: 0,
               position: nil,
               client_cast_id: 33
             })

    wait_until(fn -> WishingWell.bar() not in auras(pid, guid) end, 3_000)
    refute Wishes.wished?(owner.id)
    assert floating_bars(key) == [{@house_bar, guid}]
  end

  @tag :wishing_well
  test "Love: the Skug follows the owner while at home; a Secret Admirer or an Old Flame writes",
       %{owner: owner, state: state} do
    {_state, key, pid, guid, well} = at_the_well(state, owner)
    {x, y, z} = :sys.get_state(pid).entities[guid].position

    wish(key, guid, :love, 0.1, well)
    assert [skug] = units_of(key, 39_043, {x, y, z})
    assert skug.entity.faction == 219

    # It follows the owner across the plot.
    to = {x + 20.0, y, z + 6.0}
    Instance.player_moved(key, guid, to, nil)

    wait_until(
      fn ->
        %{entity: %{position: at}} = Instance.get_creature(key, skug.entity.guid)
        distance(at, to) < 6.0
      end,
      12_000
    )

    # A second Skug wish keeps the one.
    wish(key, guid, :love, 0.2, well)
    assert [_] = units_of(key, 39_043, to)

    wish(key, guid, :love, 0.5, well)
    wish(key, guid, :love, 0.9, well)

    assert [%{text_entry_subject: 414_915, text_entry_message: 414_916, currency_amount: 0}] =
             Enum.filter(mails(owner), &(&1.creature_id == 39_104))

    assert [%{text_entry_subject: 414_918, text_entry_message: 414_919}] =
             Enum.filter(mails(owner), &(&1.creature_id == 39_105))

    # Leaving the residence, the Skug goes.
    {:ok, _entity, _airborne} = GenServer.call(pid, {:leave_for_move, guid})
    wait_until(fn -> Instance.get_creature(key, skug.entity.guid) == nil end, 3_000)
  end

  # The door reloads the same residence: its owner is nowhere for longer than the Skug looks after them.
  @tag :wishing_well
  test "the Skug comes along through the house's door", %{owner: owner, state: state} do
    {state, key, pid, guid, well} = at_the_well(state, owner)
    {x, y, z} = :sys.get_state(pid).entities[guid].position
    wish(key, guid, :love, 0.1, well)
    assert [_] = units_of(key, 39_043, {x, y, z})

    follow = fn ->
      for {_, %{timers: timers}} <- :sys.get_state(pid).scripts.instances,
          {{:follow, _player}, {ref, _}} <- timers,
          do: ref
    end

    at_the_door = follow.()
    inside = {x + 30.0, y - 300.0, z}
    to = %{world_id: elem(key, 0), position: inside, rotation: {0.0, 0.0, 0.0}, zone_id: nil}
    {:ok, _packets, state} = BezgelorProtocol.Teleport.teleport_to(state, to)
    wait_until(fn -> follow.() != at_the_door end, 3_000)
    state = enter_world(state)

    at = :sys.get_state(pid).entities[state.session_data.entity_guid].position
    assert distance(at, inside) < 1.0

    assert soon?(fn -> length(units_of(key, 39_043, at, 6.0)) == 1 end, 4_000),
           "the Skug stayed behind the door"

    assert units_of(key, 39_043, {x, y, z}, 60.0) == []
  end

  # (a reload that never ends, a lost connection: nothing says that its owner is gone)
  @tag :wishing_well
  test "the Skug waits a minute for an owner who does not come out of the door, and goes", %{owner: owner, state: state} do
    {state, key, pid, guid, well} = at_the_well(state, owner)
    {x, y, z} = at = :sys.get_state(pid).entities[guid].position
    wish(key, guid, :love, 0.1, well)
    assert [_] = units_of(key, 39_043, at)

    to = %{world_id: elem(key, 0), position: {x + 30.0, y - 300.0, z}, rotation: {0.0, 0.0, 0.0}, zone_id: nil}
    {:ok, _packets, _state} = BezgelorProtocol.Teleport.teleport_to(state, to)
    wait_until(fn -> :sys.get_state(pid).entities[guid] == nil end, 3_000)

    %{id: id} = Enum.find(Instance.scripts(key, :list), &(&1.name == "WishingWell"))
    look = fn waited -> Instance.scripts(key, {:trigger, id, :on_timer, [{:follow, guid}, waited]}) end
    look.(59_000)
    assert [_] = units_of(key, 39_043, at, 60.0)
    look.(60_000)
    wait_until(fn -> units_of(key, 39_043, at, 60.0) == [] end, 3_000)
  end

  @tag :wishing_well
  test "Riches: the Credit Bureau's letter brings 75 copper, a gold pile or the chest pays at once",
       %{owner: owner, state: state} do
    {_state, key, pid, guid, well} = at_the_well(state, owner)
    at = :sys.get_state(pid).entities[guid].position

    wish(key, guid, :riches, 0.1, well)

    assert [%{text_entry_subject: 414_928, text_entry_message: 414_929, currency_amount: 75}] =
             Enum.filter(mails(owner), &(&1.creature_id == 39_106))

    assert paid(owner) == 0

    for {roll, creature_id, total} <- [{0.5, 48_464, 100}, {0.7, 48_465, 350}, {0.9, 48_470, 850}] do
      wish(key, guid, :riches, roll, well)
      wait_until(fn -> paid(owner) == total end, 3_000)

      # By the owner, toward the well; a new one takes the last one's place.
      assert [pile] = units_of(key, creature_id, at, 10.0)
      assert distance(pile.entity.position, at) < 3.0
      assert ServerEntityCreate.from_creature(pile).entity_type == 32
    end

    assert units_of(key, 48_464, at, 10.0) == []
    assert units_of(key, 48_465, at, 10.0) == []
  end

  @tag :wishing_well
  test "Fame: a Fan writes, a Groupie follows and talks, the Psychotic Stalker comes at the owner's level",
       %{owner: owner, state: state} do
    {_state, key, pid, guid, well} = at_the_well(state, owner)
    at = :sys.get_state(pid).entities[guid].position

    wish(key, guid, :fame, 0.1, well)

    assert [%{text_entry_subject: 414_931, text_entry_message: 414_932}] =
             Enum.filter(mails(owner), &(&1.creature_id == 39_107))

    wish(key, guid, :fame, 0.5, well)
    assert [groupie] = units_of(key, 39_117, at) ++ units_of(key, 39_118, at)

    assert Enum.any?(
             script_log(key),
             &match?({:say, {:spawned, {:groupie, ^guid}}, {:line, _}}, &1)
           )

    wish(key, guid, :fame, 0.9, well)
    assert [stalker] = units_of(key, 39_120, at)
    assert stalker.entity.level == 14
    assert {:say, {:spawned, {:stalker, guid}}, {:line, 359_736}} in script_log(key)

    wait_until(
      fn ->
        match?(%{ai: %{target_guid: ^guid}}, Instance.get_creature(key, stalker.entity.guid))
      end,
      3_000
    )

    # Leaving, the Groupie and the Stalker go.
    {:ok, _entity, _airborne} = GenServer.call(pid, {:leave_for_move, guid})
    wait_until(fn -> Instance.get_creature(key, groupie.entity.guid) == nil end, 3_000)
    wait_until(fn -> Instance.get_creature(key, stalker.entity.guid) == nil end, 3_000)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
