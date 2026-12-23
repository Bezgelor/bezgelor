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
  alias BezgelorWorld.Housing.{Commands, Plugs, Wishes}
  alias BezgelorWorld.Scripts.Housing.WishingWell
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{HousingPlugs, Instance, InstanceSupervisor}

  @open 625
  @mining_plot_info 167
  @mining_plot 2
  @mining_plug 25

  setup do
    {:ok, account} = Accounts.create_account("plug#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "PlugRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    make = fn prefix ->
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

    owner = make.("Owner")
    visitor = make.("Visitor")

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

    assert nodes(key) == stations(key)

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

  test "inside the house the decor buffs go on and the rested pool grows; outside it doesn't", %{owner: owner, state: state} do
    Bezgelor.Events.TestHelpers.subscribe([:housing_interior_buffs])
    # (The pool is saved through the quest store: the database one, to read it back.)
    old_store = Application.get_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)
    on_exit(fn -> Application.put_env(:bezgelor_world, :quest_store, old_store) end)
    {state, key, _pid} = at_home(state, owner)
    rid = Housing.residence_of(owner.id).id

    # A free-place decor with an interior buff, placed.
    {info, spell} =
      Enum.find(
        for(d <- BezgelorData.Housing.decor_list(), d.housingDecorTypeId == 4, s = d.spell4IdInteriorBuff, s > 0 and s < 0xFFFF_FFFF, do: {d.id, s}),
        fn _ -> true end
      )

    {_, state} = Commands.run(["decor", "add", "#{info}", "1"], state)
    [%{id: decor_id}] = Db.load(rid).decor

    Housing.zone_request(state.session_data, {
      :decor_update,
      1,
      [
        %{
          residence: {1, rid},
          id: decor_id,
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
          parent_id: 0,
          colour_shift: 0,
          use_service_token: false
        }
      ]
    })

    assert {:ok, %{placed: 1}} = summary(key)

    # The owner stands on the plots at first (outside): no buffs, no rest.
    oguid = EntityId.player(owner.id)
    pool = fn -> Characters.get_character(owner.id).rest_bonus_xp || 0 end
    before = pool.()
    Process.sleep(150)
    assert {:ok, buffs} = call(key, :interior)
    assert Map.get(buffs, oguid) == nil
    assert pool.() == before

    # Into the house: the decor's spell goes on, the pool grows; the event says so.
    Instance.update_entity_position(key, oguid, {-30_465.0, -1221.0, -30_464.0})
    wait_until(fn -> match?({:ok, %{^oguid => %{spells: [^spell]}}}, call(key, :interior)) end, 3_000)
    assert_receive {:event, :housing_interior_buffs, %{residence_id: ^rid, spells: [^spell], entered: true, rested_bonus: bonus}}
    assert bonus > 0.19
    wait_until(fn -> pool.() > before end, 3_000)
    assert pool.() > before

    # Out again: the buffs come off.
    Instance.update_entity_position(key, oguid, {1573.0, -707.0, 1322.0})
    wait_until(fn -> match?({:ok, buffs} when not is_map_key(buffs, oguid), call(key, :interior)) end, 3_000)
    assert_receive {:event, :housing_interior_buffs, %{residence_id: ^rid, spells: [], entered: false}}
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
    assert %{entity: %{creature_id: ^creature, position: {x, _y, z}}} = Instance.get_creature(key, unit)
    assert_in_delta x, 1472.0 + 50.0, 0.01
    assert_in_delta z, 1440.0 - 100.0, 0.01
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

  # The Wishing Well (#1020): a finished plug stands the well unit in its fountain; a use shows the wish bar
  # (ActionBarSet 41219), a wish puts the bar away, is the character's one of the day and is told to the
  # residence's script, which brings what the wish's roll says (`Scripts.Housing.WishingWell`).
  @wishing_well 213

  defp wells(key), do: Enum.filter(nodes(key), &(&1.kind == :wishing_well))

  defp auras(pid, guid),
    do: for({_, aura} <- :sys.get_state(pid).player_info[guid][:auras] || %{}, do: aura.spell4_id)

  defp units_of(key, creature_id, at, range \\ 60.0),
    do:
      key
      |> Instance.creatures_in_range(at, range)
      |> Enum.filter(&(&1.entity.creature_id == creature_id))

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
    assert :cast == Instance.bar_button(key, guid, button)
    wait_until(fn -> WishingWell.bar() not in auras(pid, guid) end, 3_000)
    assert Wishes.wished?(owner.id)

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
