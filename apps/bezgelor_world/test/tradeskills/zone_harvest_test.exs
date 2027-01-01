defmodule BezgelorWorld.Tradeskills.ZoneHarvestTest do
  @moduledoc """
  Gathering through a real zone instance and the database: the tradeskill
  prerequisite, the node going away for its viewers, the yield as loot
  pinatas, the pickup into the supply satchel, the XP, the respawn, and the
  Fallen Tree of "A Fiery Escape" (#91) that needs no tradeskill.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.{AbilityPackets, ClientOracle}
  alias BezgelorWorld.{CreatureManager, Inventory, SupplySatchel, Tradeskills}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @position {3606.116, -844.536, -2145.469}
  @iron_node 18_563
  @fallen_tree 30_796

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "HarvestTest"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  defp node(world_id, creature_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)
    {x, y, z} = @position
    spawn_def = %{entity_type: 5, creature_id: creature_id, position: [x, y, z], display_info: 27_356}

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        %{c | entity: %{c.entity | creature_id: creature_id, name: "Node"}} |> Map.put(:spawn_def, spawn_def)
      end)

    {guid, spawn_def}
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, tag, opcode, data})

          {:ability_slots_changed, ref, slots, packets} ->
            send(test, {:ability_slots_changed, tag, ref, slots, packets})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(zone, p, tag, map_entry_ref \\ nil) do
    c = p.character
    conn = connection(tag)

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    # The real character is an Ecto struct (no Access): a zone that indexes into it crashes (found by the day-one run).
    character = %{
      c
      | race: 1, level: 10, total_xp: 0, faction_id: 167, active_path: 0, world_id: elem(zone, 0), world_zone_id: 0, title: 0
    }

    :ok = Instance.enter(zone, entity, character, conn, %{}, map_entry_ref)
    %{guid: entity.guid, cid: c.id, conn: conn, tag: tag, name: c.name, character: character}
  end

  defp packet(tag, opcode, timeout \\ 5_000) do
    assert_receive {:sent, ^tag, ^opcode, data}, timeout
    if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data))
    data
  end

  defp sync(pid), do: Instance.loot_list(pid)

  # A gathering tool in the Tool slot (EquippedItem 6): 12631 Novice's Laser Pickaxe, 19026 Expert's.
  defp equip_tool(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
    item = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == item_id))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  # Equip the Novice tool that learning the tradeskill granted (as a player would from the bags).
  defp equip_granted(cid, item_id) do
    item = cid |> BezgelorDb.Inventory.get_items(:bag) |> Enum.find(&(&1.item_id == item_id))
    assert item, "learning the tradeskill should have granted item #{item_id}"
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  test "refreshed harvest abilities reclaim their own cast slots", ctx do
    ref = make_ref()
    a = join(ctx.zone, player("Miner", level: 10), :miner, ref)
    known = :sys.get_state(ctx.pid).player_info[a.guid].spells.abilities

    # Use an isolated row to vary eligibility independently of profession rules.
    assert %{id: spell_id, base_spell_id: base} =
             Enum.find(Store.list(:spells), fn
               %{base_spell_id: id} -> id in [13_852, 19_770, 21_373] and id not in known
               _ -> false
             end)

    table = :bezgelor_data_spell_levels
    id = 4_000_000_000 + System.unique_integer([:positive])

    row = %{
      id: id,
      classId: a.character.class,
      characterLevel: 10,
      spell4Id: spell_id,
      prerequisiteId: 0
    }

    on_exit(fn -> :ets.delete(table, id) end)

    granted = known ++ [base]
    :ets.insert(table, {id, row})
    :ok = Instance.tradeskills_changed(ctx.zone, a.guid)

    assert_receive {:ability_slots_changed, :miner, ^ref, ^granted,
                    [{:server_item_add, item} | _]},
                   2_000

    vacant = known ++ [{:vacant, base}]

    [{:server_ability_remove, removal} | _] =
      AbilityPackets.removal_packets(a.character, [{length(known), base}])

    :ets.delete(table, id)
    :ok = Instance.tradeskills_changed(ctx.zone, a.guid)

    assert_receive {:ability_slots_changed, :miner, ^ref, ^vacant,
                    [{:server_ability_remove, ^removal} | packets]},
                   2_000

    assert Keyword.has_key?(packets, :server_ability_book)
    assert Keyword.has_key?(packets, :server_action_set)

    :ets.insert(table, {id, row})
    :ok = Instance.tradeskills_changed(ctx.zone, a.guid)

    assert_receive {:ability_slots_changed, :miner, ^ref, ^granted,
                    [{:server_item_add, ^item} | _]},
                   2_000

    assert :sys.get_state(ctx.pid).player_info[a.guid].spells.abilities == granted
  end

  test "without Mining the iron node stays; with it, it is gathered into pinatas, the satchel and XP", ctx do
    p = player("Miner", level: 10)
    a = join(ctx.zone, p, :a)
    {guid, spawn_def} = node(ctx.world_id, @iron_node)

    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)
    assert Instance.get_creature(ctx.zone, guid) != nil
    assert Instance.loot_list(ctx.pid).drops == []

    {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)

    # Mining is not enough: the node needs a Laser Pickaxe in the tool slot (the player is told)
    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)
    assert Instance.get_creature(ctx.zone, guid) != nil
    assert_receive {:sent, :a, :server_chat, _}, 2_000

    equip_granted(a.cid, 12_631)
    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, guid) == nil
    [primary | _] = drops = Instance.loot_list(ctx.pid).drops
    assert Enum.all?(drops, &(&1.members == [a.guid] and &1.drop.source == :harvest))
    assert Enum.any?(drops, &(&1.drop.item_id == 81_821))
    packet(:a, :server_profession_update)
    assert %{xp: 60} = Enum.find(Tradeskills.list(a.cid), &(&1.tradeskill_id == 13))

    # Picking up the iron puts it in the satchel
    iron = Enum.find(drops, &(&1.drop.item_id == 81_821)) || primary
    Instance.loot(ctx.zone, a.guid, {:loot_item, iron.id})
    sync(ctx.pid)
    packet(:a, :server_supply_satchel_update)
    assert SupplySatchel.count(SupplySatchel.load(a.cid), 81_821) == iron.drop.count

    # The respawn timer brings it back
    send(ctx.pid, {:harvest_respawn, spawn_def})
    sync(ctx.pid)
    assert Instance.creatures_in_range(ctx.zone, @position, 5.0) |> Enum.any?(&(&1.entity.creature_id == @iron_node))
  end

  test "an ore node's chunks follow its health: an Iron Node of two health steps gives 2", ctx do
    p = player("SmallNode", level: 10)
    a = join(ctx.zone, p, :a)
    {guid, _spawn_def} = node(ctx.world_id, @iron_node)

    # 1,540 health: two steps of 770 (BezgelorData.NodeHealthSteps), as retail spawned a third of them.
    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        %{c | entity: %{c.entity | health: 1_540, max_health: 1_540}}
      end)

    {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
    equip_granted(a.cid, 12_631)
    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)

    assert Instance.get_creature(ctx.zone, guid) == nil
    iron = Enum.find(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == 81_821))
    assert iron.drop.count == 2
  end

  test "a node mined by damage drops a chunk at each health step lost, the rest when it breaks", ctx do
    p = player("StepMiner", level: 10)
    a = join(ctx.zone, p, :a)
    {guid, _spawn_def} = node(ctx.world_id, @iron_node)

    # 3,080 health: four steps of 770, 4 or 5 chunks in all.
    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        %{c | entity: %{c.entity | health: 3_080, max_health: 3_080}}
      end)

    {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
    equip_granted(a.cid, 12_631)
    iron = fn -> for(d <- Instance.loot_list(ctx.pid).drops, d.drop.item_id == 81_821, do: d.drop.count) |> Enum.sum() end

    # Not yet a step: nothing.
    Instance.damage_creature(ctx.zone, guid, a.guid, 700)
    assert iron.() == 0

    # Past the first step (770), and past two more at once (2,310): one chunk, then two.
    Instance.damage_creature(ctx.zone, guid, a.guid, 100)
    assert iron.() == 1
    Instance.damage_creature(ctx.zone, guid, a.guid, 1_540)
    assert iron.() == 3

    # The break drops the rest: 4 or 5 in all, never more.
    Instance.damage_creature(ctx.zone, guid, a.guid, 3_080)
    assert Instance.get_creature(ctx.zone, guid) == nil
    assert iron.() in 4..5
  end

  test "a Fallen Tree needs no tradeskill and gives no loot", ctx do
    p = player("Lumber", level: 6)
    a = join(ctx.zone, p, :a)
    {guid, _} = node(ctx.world_id, @fallen_tree)
    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)
    assert Instance.get_creature(ctx.zone, guid) == nil
    assert Instance.loot_list(ctx.pid).drops == []
  end

  # The Osun Ore Deposits (30872) of Exanite Examination (6733, GitHub #2477): no tradeskill, but a
  # condition of their own, Prerequisite 10971, the quest's step 10434.
  describe "an Osun Ore Deposit" do
    @deposit 30_872
    @exanite 6733

    defp on_exanite(ctx, a) do
      log = BezgelorWorld.Quest.QuestLog.new([%{id: @exanite, state: 1, objectives: [0]}])
      :sys.replace_state(ctx.pid, &put_in(&1.player_info[a.guid].quests, log))
      a
    end

    defp samples(ctx, a),
      do: :sys.get_state(ctx.pid).player_info[a.guid].quests.quests[@exanite].objectives

    for how <- [:interact, :plain, :cast] do
      test "used on the quest (#{how}) counts one sample and goes", ctx do
        a = on_exanite(ctx, join(ctx.zone, player("Prospector", level: 10), :a))
        {guid, _} = node(ctx.world_id, @deposit)

        case unquote(how) do
          :interact -> Instance.entity_interact(ctx.zone, a.guid, guid)
          :cast -> Instance.activate_unit(ctx.zone, a.guid, guid, :cast, 7)
          :plain -> Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
        end

        sync(ctx.pid)
        assert samples(ctx, a) == [1]
        assert Instance.get_creature(ctx.zone, guid) == nil
      end
    end

    test "stays for a player who is not on the quest, and the zone goes on", ctx do
      a = join(ctx.zone, player("Passer", level: 10), :a)
      {guid, _} = node(ctx.world_id, @deposit)

      Instance.entity_interact(ctx.zone, a.guid, guid)
      Instance.activate_unit(ctx.zone, a.guid, guid, :cast, 7)
      sync(ctx.pid)
      assert Process.alive?(ctx.pid)
      assert Instance.get_creature(ctx.zone, guid) != nil
    end
  end

  # The client builds its "F" prompt from an activate spell that a node's creature lacks, so each node
  # has an invisible companion unit (Creature2 6153) that carries it; pressing the companion gathers
  # the node it stands on.
  describe "pressing F: the companion unit and the gathering cast" do
    @companion 6_153

    # The node as a zone makes it (and as it comes back): the node and its companion.
    defp spawned_node(ctx, creature_id) do
      {x, y, z} = @position
      spawn_def = %{entity_type: 5, creature_id: creature_id, position: [x, y, z], display_info: 27_356}
      send(ctx.pid, {:harvest_respawn, spawn_def})
      sync(ctx.pid)
      near = Instance.creatures_in_range(ctx.zone, @position, 5.0)
      guid_of = fn id -> Enum.find_value(near, &(&1.entity.creature_id == id && &1.entity.guid)) end
      {guid_of.(creature_id), guid_of.(@companion), spawn_def}
    end

    defp gatherer(ctx, name) do
      a = join(ctx.zone, player(name, level: 10), :a)
      {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
      a
    end

    test "a node that comes back brings its companion; a quest object of the same type has none", ctx do
      {node, companion, _} = spawned_node(ctx, @iron_node)
      assert node && companion

      # (The tree stands on the same spot: the one companion in range is the iron node's.)
      {tree, _same_companion, _} = spawned_node(ctx, @fallen_tree)
      assert tree
      companions = for c <- Instance.creatures_in_range(ctx.zone, @position, 5.0), c.entity.creature_id == @companion, do: c
      assert length(companions) == 1
    end

    test "pressing the companion gathers the node; both go, and both come back with the respawn", ctx do
      a = gatherer(ctx, "Companion")
      equip_granted(a.cid, 12_631)
      {node, companion, spawn_def} = spawned_node(ctx, @iron_node)

      Instance.activate_unit(ctx.zone, a.guid, companion, :plain)
      sync(ctx.pid)

      assert Instance.get_creature(ctx.zone, node) == nil
      assert Instance.get_creature(ctx.zone, companion) == nil
      assert Enum.any?(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == 81_821))

      send(ctx.pid, {:harvest_respawn, spawn_def})
      sync(ctx.pid)
      near = Instance.creatures_in_range(ctx.zone, @position, 5.0)
      assert Enum.any?(near, &(&1.entity.creature_id == @iron_node))
      assert Enum.any?(near, &(&1.entity.creature_id == @companion))
    end

    test "a node that digs itself out and runs leaves no prompt behind, and comes back with one", ctx do
      # Every dug-in node runs (test_helper.exs fixes the draw at none).
      BezgelorWorld.Zone.Creatures.put_scurry_roll(0.0)
      on_exit(fn -> BezgelorWorld.Zone.Creatures.put_scurry_roll(100.0) end)

      a = gatherer(ctx, "Chaser")
      equip_granted(a.cid, 12_631)
      {node, companion, spawn_def} = spawned_node(ctx, @iron_node)

      # The press makes it stand up; it runs 1.2 s later.
      Instance.activate_unit(ctx.zone, a.guid, companion, :cast, 9)
      wait_until_gone(ctx, companion)
      assert Instance.get_creature(ctx.zone, node) != nil

      # It is broken where it ran to (this world has no terrain to run on, so the test moves it).
      {x, y, z} = @position

      :ok =
        Instance.update_creature(ctx.zone, node, fn c ->
          %{c | entity: %{c.entity | position: {x + 15.0, y, z}}}
        end)

      Instance.damage_creature(ctx.zone, node, a.guid, 10_000)
      wait_until_gone(ctx, node)

      prompts = fn ->
        for c <- Instance.creatures_in_range(ctx.zone, @position, 30.0), c.entity.creature_id == @companion, do: c
      end

      assert prompts.() == []

      send(ctx.pid, {:harvest_respawn, spawn_def})
      sync(ctx.pid)
      assert length(prompts.()) == 1
    end

    test "a press without the tool starts no gathering cast and tells the player why", ctx do
      a = gatherer(ctx, "Toolless")
      {node, companion, _} = spawned_node(ctx, @iron_node)

      Instance.activate_unit(ctx.zone, a.guid, companion, :cast, 7)
      sync(ctx.pid)

      assert Instance.get_creature(ctx.zone, node) != nil
      assert_receive {:sent, :a, :server_chat, _}, 2_000
      refute_receive {:sent, :a, :server_spell_start, _}, 300
    end

    test "a press with the tool casts the gathering spell, and the node is gathered when it has gone off", ctx do
      a = gatherer(ctx, "Caster")
      equip_granted(a.cid, 12_631)
      {node, companion, _} = spawned_node(ctx, @iron_node)

      Instance.activate_unit(ctx.zone, a.guid, companion, :cast, 8)
      packet(:a, :server_spell_confirm_cast)
      packet(:a, :server_spell_go)
      # The yield comes with the spell's Go, not before: the pinata is created after it.
      packet(:a, :server_profession_update)

      wait_until_gone(ctx, node)
      assert Enum.any?(Instance.loot_list(ctx.pid).drops, &(&1.drop.item_id == 81_821))
    end

    test "farming has no gathering spell (so its press gathers at once); the other three have theirs" do
      assert BezgelorWorld.Zone.Harvest.harvest_spell(20) == nil
      assert BezgelorWorld.Zone.Harvest.harvest_spell(13) == 451
    end

    defp wait_until_gone(ctx, guid, left \\ 80) do
      cond do
        Instance.get_creature(ctx.zone, guid) == nil -> :ok
        left == 0 -> flunk("the node was not gathered after the cast")
        true -> Process.sleep(100) && wait_until_gone(ctx, guid, left - 1)
      end
    end
  end

  describe "group harvest rules" do
    alias BezgelorWorld.Group.Manager, as: Groups

    defp group_up(a, b, rules) do
      for m <- [a, b] do
        Groups.player_online(m.cid, %{
          name: m.name, faction: 167, race: 1, class: 1, sex: 0, level: 10, path: 0,
          guid: m.guid, connection: m.conn, world_id: 0, world_zone_id: 0, instance_id: 1,
          position: @position, health: 600, health_max: 600
        })
      end

      Groups.request(:invite, [a.cid, b.name, System.monotonic_time(:millisecond)])
      Groups.sync()
      Groups.request(:invite_response, [b.cid, Groups.group_id(a.cid), true])
      Groups.sync()
      group_id = Groups.group_id(a.cid)
      assert group_id != nil
      Groups.request(:set_loot_rules, [a.cid, group_id, rules])
      Groups.sync()

      on_exit(fn ->
        Groups.request(:leave, [a.cid, group_id, true])
        Groups.sync()
        for m <- [a, b], do: Groups.player_offline(m.cid)
      end)

      group_id
    end

    defp gather_three(ctx, a) do
      for _ <- 1..3 do
        {guid, _} = node(ctx.world_id, @iron_node)
        Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
        sync(ctx.pid)
      end

      Instance.loot_list(ctx.pid).drops
    end

    test "FirstTagger (the default): the harvester alone takes the yield", ctx do
      a = join(ctx.zone, player("Tagger", level: 10), :a)
      b = join(ctx.zone, player("Partner", level: 10), :b)
      {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
      equip_tool(a.cid, 12_631)
      group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 1})

      drops = gather_three(ctx, a)
      assert length(drops) >= 3
      assert Enum.all?(drops, &(&1.members == [a.guid] and &1.can_loot == MapSet.new([a.guid])))
    end

    test "RoundRobin: the group's members near the node take the drops in turn", ctx do
      a = join(ctx.zone, player("Rotator", level: 10), :a)
      b = join(ctx.zone, player("Partner", level: 10), :b)
      {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
      equip_tool(a.cid, 12_631)
      group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0})

      drops = gather_three(ctx, a)
      assert length(drops) >= 3
      assert Enum.all?(drops, &(Enum.sort(&1.members) == Enum.sort([a.guid, b.guid]) and MapSet.size(&1.can_loot) == 1))
      owners = drops |> Enum.sort_by(& &1.created_at) |> Enum.map(&(&1.can_loot |> MapSet.to_list() |> hd()))
      # the turns alternate between the two members
      assert owners |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [x, y] -> x != y end)
      assert MapSet.new(owners) == MapSet.new([a.guid, b.guid])
    end
  end

  test "creature spawns with harvesting data are exposed as HarvestUnit entities" do
    zones = BezgelorData.Store.get_all_spawn_zones()

    harvest_spawns =
      Enum.flat_map(zones, fn zone_data ->
        case BezgelorWorld.Zone.Creatures.world_spawn_defs(zone_data.world_id) do
          {:ok, defs, _designed} ->
            Enum.filter(defs, fn spawn ->
              not is_nil(BezgelorData.Tradeskills.harvest_node(spawn.creature_id))
            end)

          :error ->
            []
        end
      end)

    assert harvest_spawns != [], "expected game data to include harvestable creature spawns"
    assert Enum.all?(harvest_spawns, &(&1.entity_type == 5))
  end

  test "a node out of reach is refused", ctx do
    p = player("Faraway", level: 10)
    a = join(ctx.zone, p, :a)
    {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
    equip_tool(a.cid, 12_631)
    {guid, _} = node(ctx.world_id, @iron_node)
    :ok = Instance.update_creature(ctx.zone, guid, fn c -> put_in(c.entity.position, {0.0, 0.0, 0.0}) end)
    Instance.activate_unit(ctx.zone, a.guid, guid, :plain)
    sync(ctx.pid)
    assert Instance.get_creature(ctx.zone, guid) != nil
  end

  # Who may gather a node is read from the database in the zone's own process, and an error that nothing there
  # catches ends the zone and disconnects everyone in it.
  describe "while the zone cannot reach the database" do
    @describetag :capture_log

    alias BezgelorDb.Repo

    setup ctx do
      a = join(ctx.zone, player("Outage", level: 10), :a)
      {:ok, _} = Tradeskills.learn(%{id: a.cid, name: a.name}, 13, 0)
      equip_granted(a.cid, 12_631)
      {guid, _} = node(ctx.world_id, @iron_node)
      {:ok, a: a, node: guid, monitor: Process.monitor(ctx.pid)}
    end

    # A second Repo at a port nobody listens on, for the calling process and the zone alone: what they read fails as it
    # does when PostgreSQL is away (DBConnection.ConnectionError), here after some 100 ms of waiting for a connection.
    defp away_repo do
      {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(socket)
      :ok = :gen_tcp.close(socket)

      name = :"harvest_away_#{System.unique_integer([:positive])}"
      where = [name: name, hostname: "127.0.0.1", port: port, pool: DBConnection.ConnectionPool]
      start_supervised!({Repo, where ++ [pool_size: 1, queue_target: 10, queue_interval: 50]})
      name
    end

    defp zone_repo(pid, repo) do
      :sys.replace_state(pid, fn state ->
        Repo.put_dynamic_repo(repo)
        state
      end)
    end

    defp retry_after(ms) do
      Application.put_env(:bezgelor_world, :harvest_database_retry_ms, ms)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :harvest_database_retry_ms) end)
    end

    # The database reads the zone's process makes, answered or not.
    defp count_reads(pid) do
      counter = :counters.new(1, [])
      on_read(pid, fn -> :counters.add(counter, 1, 1) end)
      counter
    end

    # `fun` runs in process `pid` after each of its database reads.
    defp on_read(pid, fun) do
      id = "harvest-reads-#{System.unique_integer([:positive])}"
      handler = fn _event, _measurements, _meta, _config -> if self() == pid, do: fun.() end
      :ok = :telemetry.attach(id, [:bezgelor_db, :repo, :query], handler, nil)
      on_exit(fn -> :telemetry.detach(id) end)
    end

    defp assert_zone_goes_on(ctx) do
      monitor = ctx.monitor
      ended = "the zone ended, and with it the session of everyone in it"
      refute_receive {:DOWN, ^monitor, :process, _, _}, 500, ended
      assert Instance.get_creature(ctx.zone, ctx.node) != nil
    end

    test "a press (F) is refused and the zone goes on; once the database answers it gathers", ctx do
      zone_repo(ctx.pid, away_repo())
      Instance.activate_unit(ctx.zone, ctx.a.guid, ctx.node, :cast, 7)
      assert_zone_goes_on(ctx)
      assert_receive {:sent, :a, :server_chat, _}, 2_000

      zone_repo(ctx.pid, Repo)
      retry_after(0)
      Instance.activate_unit(ctx.zone, ctx.a.guid, ctx.node, :plain)
      sync(ctx.pid)
      assert Instance.get_creature(ctx.zone, ctx.node) == nil
    end

    test "damage to a node is refused and the zone goes on", ctx do
      zone_repo(ctx.pid, away_repo())
      test = self()
      # (From a process of its own: the call ends with the zone.)
      hit = fn -> Instance.damage_creature(ctx.zone, ctx.node, ctx.a.guid, 700) end
      spawn(fn -> send(test, {:hit, hit.()}) end)
      assert_zone_goes_on(ctx)
      assert_receive {:hit, {:error, {:cannot_gather, :unavailable}}}, 2_000
    end

    # Each read that fails holds up the whole zone while it waits for a connection (4 to 6 s with the server's pool).
    test "after a read that failed the next hits and presses are refused without another", ctx do
      zone_repo(ctx.pid, away_repo())
      reads = count_reads(ctx.pid)

      for _ <- 1..3, do: Instance.damage_creature(ctx.zone, ctx.node, ctx.a.guid, 700)
      Instance.activate_unit(ctx.zone, ctx.a.guid, ctx.node, :cast, 7)
      assert_zone_goes_on(ctx)
      assert :counters.get(reads, 1) == 1

      retry_after(0)
      Instance.damage_creature(ctx.zone, ctx.node, ctx.a.guid, 700)
      assert :counters.get(reads, 1) == 2
    end

    test "a press is refused when only the read of the tool slot fails", ctx do
      away = away_repo()
      # (The handler runs in the process that read: the zone's next read goes to the other Repo.)
      on_read(ctx.pid, fn -> Repo.put_dynamic_repo(away) end)
      Instance.activate_unit(ctx.zone, ctx.a.guid, ctx.node, :cast, 7)
      assert_zone_goes_on(ctx)
      assert_receive {:sent, :a, :server_chat, _}, 2_000
    end

    # (`Spell.Caster` asks both in the zone's process, one after the other: either read may be the one that fails.)
    test "a spell's hit on a node is refused, and no tool's pulse, not raised", ctx do
      victim = %{entity_type: 5, creature_id: @iron_node}
      miner = %{type: :player, character_id: ctx.a.cid, level: 10}
      pulse = BezgelorData.Store.get_item_special(12_631).spell4IdOnActivate
      assert BezgelorWorld.Zone.Harvest.refusal(victim, miner) == nil
      assert BezgelorWorld.Harvest.Tools.node_pulse?(victim, miner, pulse)

      Repo.put_dynamic_repo(away_repo())
      retry_after(0)
      assert BezgelorWorld.Zone.Harvest.refusal(victim, miner) == :unavailable
      refute BezgelorWorld.Harvest.Tools.node_pulse?(victim, miner, pulse)
    after
      Repo.put_dynamic_repo(Repo)
    end
  end
end
