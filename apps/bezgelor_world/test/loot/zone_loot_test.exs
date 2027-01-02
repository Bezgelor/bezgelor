defmodule BezgelorWorld.Loot.ZoneLootTest do
  @moduledoc """
  Loot through a real zone instance and the database: kill -> pinatas ->
  pickup and vacuum, credits split, group need/greed, round robin, master
  loot, hard tags, bag-full overflow to mail, logout mid-roll and pinata
  expiry. Every loot packet a player is sent is checked against the client's
  parser.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2, give: 4]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.RandomStats
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorProtocol.Packets.World.NetworkItem
  alias BezgelorWorld.{CreatureManager, RandomStatTable}
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{DropLog, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  # Famished Boreal Snowstalker (a Challenger yeti: standard tier, soft kill).
  @snowstalker 11_441
  # Stormtalon (group Prime: hard tag).
  @stormtalon 17_163
  @position {4125.596, -686.9635, -5246.481}

  @loot_opcodes ~w(server_loot_notify server_loot_grant server_loot_roll server_loot_winner
                   server_loot_can_loot server_loot_remove server_loot_notification
                   server_unit_tag_owner server_entity_create server_entity_destroy)a

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    DropLog.clear()

    # Deterministic rates: a standard kill drops credits, one junk item and
    # one green, and no housing decor; a group boss one blue.
    Application.put_env(:bezgelor_world, :loot, %{
      decor: 0.0,
      tiers: %{
        standard: %{
          junk: 1.0,
          junk_max: 1,
          material: 0.0,
          sign: 0.0,
          gear: [{3, 1.0}],
          gear_rolls: 1
        },
        group_boss: %{
          junk: 0.0,
          material: 0.0,
          sign: 0.0,
          gear: [],
          gear_rolls: 0,
          gear_guaranteed: 1,
          gear_weights: [{4, 1}]
        }
      },
      roll_time_ms: 1_500,
      round_robin_ffa_after_ms: 60_000
    })

    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "LootTest"})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
      InstanceSupervisor.stop_instance(world_id, 1)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  # -- helpers ------------------------------------------------------------------

  defp spawn_creature(world_id, creature_id, level \\ 10) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: creature_id,
              health: 30,
              max_health: 30,
              level: level,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    guid
  end

  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, tag, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(zone, p, tag, position \\ @position, faction \\ 167) do
    c = p.character
    conn = connection(tag)

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 10,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: faction,
      active_path: 0,
      world_id: elem(zone, 0),
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone, entity, character, conn)
    %{guid: entity.guid, cid: c.id, conn: conn, tag: tag, name: c.name}
  end

  defp group_up(a, b, rules) do
    for m <- [a, b] do
      Groups.player_online(m.cid, %{
        name: m.name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: 10,
        path: 0,
        guid: m.guid,
        connection: m.conn,
        world_id: 0,
        world_zone_id: 0,
        instance_id: 1,
        position: @position,
        health: 600,
        health_max: 600
      })
    end

    Groups.request(:invite, [a.cid, b.name, System.monotonic_time(:millisecond)])
    Groups.sync()
    Groups.request(:invite_response, [b.cid, Groups.group_id(a.cid), true])
    Groups.sync()
    group_id = Groups.group_id(a.cid)
    assert group_id != nil

    if rules do
      Groups.request(:set_loot_rules, [a.cid, group_id, rules])
      Groups.sync()
    end

    on_exit(fn ->
      Groups.request(:leave, [a.cid, group_id, true])
      Groups.sync()
      for m <- [a, b], do: Groups.player_offline(m.cid)
    end)

    group_id
  end

  defp drops(pid), do: Instance.loot_list(pid).drops

  defp kill(world_id, creature, by),
    do: {:ok, :killed, _} = CreatureManager.damage_creature(world_id, creature, by.guid, 100)

  defp flush(tag) do
    receive do
      {:sent, ^tag, _, _} -> flush(tag)
    after
      50 -> :ok
    end
  end

  # The next `opcode` packet sent to `tag` (checked by the client's parser).
  # Generous: it returns as soon as the packet arrives, but under heavy load
  # (other suites on the machine) delivery took over a second (issue #79).
  defp packet(tag, opcode, timeout \\ 5_000) do
    assert_receive {:sent, ^tag, ^opcode, data}, timeout

    if ClientOracle.available?() and opcode in @loot_opcodes,
      do: assert(:ok = ClientOracle.accepts?(opcode, data))

    data
  end

  defp refute_packet(tag, opcode, timeout \\ 200),
    do: refute_receive({:sent, ^tag, ^opcode, _}, timeout)

  # `tag` is sent `opcode` (a create or a destroy: the unit's id comes first) for every unit of `ids`; those
  # for other units, a player among them, are passed over.
  defp await_units(_tag, _opcode, []), do: :ok

  defp await_units(tag, opcode, ids) do
    <<unit::little-32, _::binary>> = packet(tag, opcode, 3_000)
    await_units(tag, opcode, List.delete(ids, unit))
  end

  # None of the `opcode` packets sent to `tag` so far is about a unit of `ids`.
  defp refute_units(tag, opcode, ids) do
    receive do
      {:sent, ^tag, ^opcode, <<unit::little-32, _::binary>>} ->
        refute unit in ids, "#{opcode} of unit #{unit} sent to #{tag}"
        refute_units(tag, opcode, ids)
    after
      0 -> :ok
    end
  end

  defp bag(cid), do: DbInventory.get_items(cid, :bag)

  # ServerLootWinner: LootUnitId 32, the winner's LootRoll (RealmId 14, Id 64, Value 32), ItemId 18,
  # OtherRollsCount 32, then that many LootRolls. Returns {winner, rolls} as {character_id, value}.
  defp decode_winner(data) do
    roll = fn r ->
      {:ok, _realm, r} = PacketReader.read_bits(r, 14)
      {:ok, id, r} = PacketReader.read_bits(r, 64)
      {:ok, value, r} = PacketReader.read_bits(r, 32)
      {{id, value}, r}
    end

    {:ok, _loot_unit_id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {winner, r} = roll.(r)
    {:ok, _item_id, r} = PacketReader.read_bits(r, 18)
    {:ok, count, r} = PacketReader.read_bits(r, 32)
    {rolls, _r} = Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> roll.(r) end)
    {winner, rolls}
  end

  # The RandomCircuitData of an entry of ServerLootNotify, by its LootUnitId, or nil.
  defp decode_notify(data, unit) do
    with {_unit, stats} <- List.keyfind(notified(data), unit, 0), do: stats
  end

  # The entries of ServerLootNotify as {LootUnitId, RandomCircuitData}.
  defp notified(data) do
    {:ok, _owner, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _parent, r} = PacketReader.read_bits(r, 32)
    {:ok, _explosion, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {entries, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {id, stats, r} = decode_loot_item(r)
        {{id, stats}, r}
      end)

    entries
  end

  # The packets sent to `tag`, in order, up to the first `last`.
  defp packets_until(tag, last, before \\ []) do
    assert_receive {:sent, ^tag, opcode, data}, 5_000
    packets = [{opcode, data} | before]
    if opcode == last, do: Enum.reverse(packets), else: packets_until(tag, last, packets)
  end

  # The roll and assignment messages among `packets` about a drop the client has no entry of at that moment: each is a
  # Lua error of its loot windows (the item is built from the entry alone, WildStar64.exe 0x1404111e0, and
  # GetChatLinkString 0x14041d060 refuses one without). ServerLootNotify adds entries, ServerLootGrant removes its own.
  defp about_unknown_drops(packets) do
    {_entries, unknown} =
      Enum.reduce(packets, {MapSet.new(), []}, fn
        {:server_loot_notify, data}, {entries, unknown} ->
          {for({id, _stats} <- notified(data), into: entries, do: id), unknown}

        {:server_loot_grant, <<_owner::32, _looter::32, id::little-32, _::binary>>}, {entries, unknown} ->
          {MapSet.delete(entries, id), unknown}

        {opcode, <<id::little-32, _::binary>>}, {entries, unknown} when opcode in [:server_loot_roll, :server_loot_winner] ->
          {entries, if(id in entries, do: unknown, else: [{opcode, id} | unknown])}

        _other, known ->
          known
      end)

    unknown
  end

  # LootItem: LootUnitId, Type, ItemId, Amount 32 each, four flags, RollTime 32, RandomCircuitData 64,
  # RandomGlyphData, ItemQuality2Id, MasterListCount 32 each, then the Identities (14 and 64).
  defp decode_loot_item(r) do
    {:ok, id, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 4)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, stats, r} = PacketReader.read_bits(r, 64)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 32)
    {:ok, masters, r} = PacketReader.read_bits(r, 32)

    r =
      Enum.reduce(List.duplicate(nil, masters), r, fn _, r ->
        {:ok, _, r} = PacketReader.read_bits(r, 14)
        {:ok, _, r} = PacketReader.read_bits(r, 64)
        r
      end)

    {id, stats, r}
  end

  # What a loot window that has `unit` in it shows of its stats.
  defp shown_stats(tag, unit),
    do: decode_notify(packet(tag, :server_loot_notify), unit) || shown_stats(tag, unit)

  # Kill until a green with random stats has dropped (most of its level have them).
  defp kill_for_random_gear(ctx, by) do
    Enum.find_value(1..40, fn _ ->
      kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), by)

      Enum.find(drops(ctx.pid), fn d ->
        d.drop.source == :gear and RandomStats.slots(d.drop.item_id) != []
      end)
    end) || flunk("no gear with random stats in 40 kills")
  end

  # -- tests --------------------------------------------------------------------

  test "solo: a kill drops pinatas; clicking takes an item, walking over cash takes credits",
       ctx do
    p = player("Looter", level: 10)
    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    kill(ctx.world_id, creature, a)

    # credits + junk + green, each a PinataLoot unit with one notify
    for _ <- 1..3, do: packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)

    ds = drops(ctx.pid)
    assert length(ds) == 3
    assert Enum.all?(ds, &(&1.members == [a.guid] and &1.rule == :ffa and &1.owner == creature))
    [cash] = Enum.filter(ds, &(&1.drop.kind == :cash))
    items = Enum.filter(ds, &(&1.drop.kind == :item))
    assert Enum.sort(Enum.map(items, & &1.drop.source)) == [:gear, :junk]

    credits_before = DbInventory.get_currency(p.character.id, :gold)
    Instance.loot(ctx.zone, a.guid, {:loot_item, cash.id})
    packet(:a, :server_channel_update_loot)
    packet(:a, :server_combat_reward)
    packet(:a, :server_loot_grant)
    assert DbInventory.get_currency(p.character.id, :gold) == credits_before + cash.drop.count

    [gear] = Enum.filter(items, &(&1.drop.source == :gear))
    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    packet(:a, :server_item_add)
    packet(:a, :server_loot_grant)
    assert Enum.any?(bag(p.character.id), &(&1.item_id == gear.drop.item_id))

    # The same pinata can't be taken twice.
    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    refute_packet(:a, :server_loot_grant)
    assert length(drops(ctx.pid)) == 1

    log = DropLog.recent(10)
    assert Enum.any?(log, &(&1.item_id == gear.drop.item_id and &1.how == :pickup))
    assert Enum.any?(log, &(&1.credits == cash.drop.count))
  end

  # "[RARE] Pusbelly" (54868): nearly half of what its list has for a Warrior is an Exile's.
  test "a rare boss's own list gives a Dominion Warrior nothing only an Exile can wear", ctx do
    a = join(ctx.zone, player("Domo", level: 10), :a, @position, 166)
    list = MapSet.new(BezgelorData.Loot.boss_items(54_868), & &1.id)

    for _ <- 1..25, do: kill(ctx.world_id, spawn_creature(ctx.world_id, 54_868, 50), a)

    ids = for %{drop: %{item_id: id}} <- drops(ctx.pid), id in list, do: id
    assert length(ids) >= 25
    for id <- ids, do: assert(elem(BezgelorData.get_item(id), 1).faction_required in [0, 166], "#{id}")
  end

  test "a creature a script marked no_loot drops nothing", ctx do
    p = player("NoLooter", level: 10)
    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)

    :ok =
      Instance.update_creature(ctx.zone, creature, &Map.put(&1, :script_flags, %{no_loot: true}))

    flush(:a)
    kill(ctx.world_id, creature, a)

    refute_packet(:a, :server_loot_notify, 500)
    assert drops(ctx.pid) == []
  end

  test "vacuum takes everything in range; out of range and strangers get nothing", ctx do
    p = player("Vacuum", level: 10)
    q = player("Stranger", level: 10)
    a = join(ctx.zone, p, :a)
    far = join(ctx.zone, q, :far, {4125.596 + 200, -686.9635, -5246.481})
    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    kill(ctx.world_id, creature, a)
    ids = Enum.map(drops(ctx.pid), & &1.id)

    # The stranger (not on the threat list) sees no pinatas and can't loot.
    refute_packet(:far, :server_loot_notify)
    for id <- ids, do: Instance.loot(ctx.zone, far.guid, {:loot_item, id})
    Instance.loot(ctx.zone, far.guid, :vacuum)
    Process.sleep(100)
    assert length(drops(ctx.pid)) == 3

    Instance.loot(ctx.zone, a.guid, :vacuum)
    for _ <- 1..3, do: packet(:a, :server_loot_grant)
    assert drops(ctx.pid) == []
  end

  test "vacuum takes the player's cash at any distance and items only within 30 m", ctx do
    # Report 34: the client offers the Vacuum key for a lootable cash pinata wherever it is
    # (0x1403a64f0), so a player who walked off left "V - loot" up that the key never cleared.
    p = player("Wanderer", level: 10)
    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    kill(ctx.world_id, creature, a)
    [cash] = Enum.filter(drops(ctx.pid), &(&1.drop.kind == :cash))
    flush(:a)

    {x, y, z} = @position
    :ok = Instance.update_entity_position(ctx.zone, a.guid, {x + 80.0, y, z})
    credits_before = DbInventory.get_currency(p.character.id, :gold)
    Instance.loot(ctx.zone, a.guid, :vacuum)

    grant = packet(:a, :server_loot_grant)
    assert <<_owner::little-32, _looter::little-32, loot_unit_id::little-32, _::binary>> = grant
    assert loot_unit_id == cash.id
    refute_packet(:a, :server_loot_grant)
    assert DbInventory.get_currency(p.character.id, :gold) == credits_before + cash.drop.count
    assert length(drops(ctx.pid)) == 2 and Enum.all?(drops(ctx.pid), &(&1.drop.kind == :item))

    # A click on a far pinata is still out of reach.
    [item | _] = drops(ctx.pid)
    Instance.loot(ctx.zone, a.guid, {:loot_item, item.id})
    refute_packet(:a, :server_loot_grant)
  end

  test "loot left behind leaves the client's view out of range and comes back on returning",
       ctx do
    # bez-6a1: the client offers the Vacuum key for every lootable pinata unit it has (cash at
    # any distance, 0x1403a64f0), so a pinata must leave its view like any unit, or "V - loot"
    # stays on screen after the player walks off.
    p = player("Leaver", level: 10)
    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    kill(ctx.world_id, creature, a)
    ids = drops(ctx.pid) |> Enum.map(& &1.id) |> Enum.sort()
    assert length(ids) == 3
    flush(:a)

    # Still within view range (200): nothing changes.
    {x, y, z} = @position
    :ok = Instance.update_entity_position(ctx.zone, a.guid, {x + 150.0, y, z})
    refute_packet(:a, :server_entity_destroy, 1_500)

    # Beyond the forget range (220): each pinata is destroyed for the player, once.
    :ok = Instance.update_entity_position(ctx.zone, a.guid, {x + 300.0, y, z})

    destroyed =
      for _ <- 1..3 do
        <<guid::little-32, _::binary>> = packet(:a, :server_entity_destroy, 3_000)
        guid
      end

    assert Enum.sort(destroyed) == ids
    refute_packet(:a, :server_entity_destroy, 1_500)
    refute_packet(:a, :server_entity_create, 0)
    # The drops are still there (not expired, no LootRemove).
    assert drops(ctx.pid) |> Enum.map(& &1.id) |> Enum.sort() == ids

    # Back within view range: the pinatas and their loot notice come again.
    :ok = Instance.update_entity_position(ctx.zone, a.guid, {x + 10.0, y, z})
    for _ <- 1..3, do: packet(:a, :server_entity_create, 3_000)
    for _ <- 1..3, do: packet(:a, :server_loot_notify, 3_000)
    refute_packet(:a, :server_entity_create, 1_500)

    Instance.loot(ctx.zone, a.guid, :vacuum)
    for _ <- 1..3, do: packet(:a, :server_loot_grant)
    assert drops(ctx.pid) == []
  end

  test "each party member's view of the pinatas follows its own distance", ctx do
    p1 = player("Near", level: 10)
    p2 = player("Afar", level: 10)
    {x, y, z} = @position
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b, {x + 90.0, y, z})
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    assert [_ | _] = ds = drops(ctx.pid)
    assert Enum.all?(ds, &(b.guid in &1.members))
    ids = for d <- ds, do: d.id
    await_units(:b, :server_entity_create, ids)
    flush(:a)
    flush(:b)

    :ok = Instance.update_entity_position(ctx.zone, b.guid, {x + 400.0, y, z})
    await_units(:b, :server_entity_destroy, ids)
    # (The near member is told that the other player went out of view, and nothing about the pinatas.)
    refute_units(:a, :server_entity_destroy, ids)

    # Seen again from the edge of the view range; the near member never lost them.
    :ok = Instance.update_entity_position(ctx.zone, b.guid, {x + 195.0, y, z})
    await_units(:b, :server_entity_create, ids)
    refute_units(:a, :server_entity_create, ids)
  end

  test "group need before greed: both roll, the need wins, everyone hears the rolls", ctx do
    p1 = player("Needy", level: 10)
    p2 = player("Greedy", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    # under green: free for all; green and up: need before greed
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    flush(:b)
    kill(ctx.world_id, creature, a)

    packet(:a, :server_loot_notify)
    packet(:b, :server_loot_notify)
    ds = drops(ctx.pid)
    # one party (the group), one roll of the table
    assert length(ds) == 3
    [green] = Enum.filter(ds, &(&1.drop.source == :gear))
    assert green.state == :rolling

    assert Enum.all?(
             ds -- [green],
             &(&1.state == :open and &1.can_loot == MapSet.new([a.guid, b.guid]))
           )

    # A green can't be picked up while it's being rolled for.
    Instance.loot(ctx.zone, a.guid, {:loot_item, green.id})

    Instance.loot(ctx.zone, b.guid, {:roll, green.id, :greed})
    packet(:a, :server_loot_roll)
    packet(:b, :server_loot_roll)
    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :need})
    packet(:a, :server_loot_roll)
    packet(:a, :server_loot_winner)
    packet(:b, :server_loot_winner)
    packet(:a, :server_item_add)
    packet(:b, :server_loot_grant)
    assert Enum.any?(bag(p1.character.id), &(&1.item_id == green.drop.item_id))
    refute Enum.any?(bag(p2.character.id), &(&1.item_id == green.drop.item_id))
  end

  test "a Need for a piece only the other faction can wear counts as Greed", ctx do
    config = Application.get_env(:bezgelor_world, :loot)
    Application.put_env(:bezgelor_world, :loot, Map.put(config, :roll_time_ms, 60_000))
    a = join(ctx.zone, player("Exo", level: 10), :a)
    b = join(ctx.zone, player("Domi", level: 10), :b, @position, 166)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    exile_only = &(elem(BezgelorData.get_item(&1.drop.item_id), 1).faction_required == 167)

    # About one kill in four of Pusbelly gives such a piece.
    piece =
      Enum.find_value(1..100, fn _ ->
        kill(ctx.world_id, spawn_creature(ctx.world_id, 54_868, 50), a)
        Enum.find(drops(ctx.pid), &(&1.state == :rolling and &1.drop.kind == :item and exile_only.(&1)))
      end)

    assert piece, "no Exile piece in 100 kills"
    Instance.loot(ctx.zone, b.guid, {:roll, piece.id, :need})
    kept = Enum.find(drops(ctx.pid), &(&1.id == piece.id))
    assert {:greed, _value} = kept.rolls[b.guid]

    # The Exile's Need stays one, and wins whatever the numbers are.
    flush(:a)
    Instance.loot(ctx.zone, a.guid, {:roll, piece.id, :need})
    {{winner, _}, _rolls} = decode_winner(packet(:a, :server_loot_winner))
    assert winner == a.cid
  end

  # The client prints a roll ("X rolled N for <item>", the LootRoll event) only for the entries of
  # ServerLootWinner's roll list (FUN_1403db610 loops over OtherRolls and calls FUN_140428ac0, which
  # fires LootRoll with the value); the winner's own LootRoll only fires LootRollWon, which carries no
  # value (FUN_140428e40; NeedVsGreed.lua OnLootRollWon prints no number). So the winner's roll must
  # be in the list too, or the winner never sees their own number. A pass is not a roll: listed, it
  # would print "rolled 0 (Greed)".
  test "need/greed: every member hears every roll, the winner's own included; a pass is not listed", ctx do
    p1 = player("Greedier", level: 10)
    p2 = player("Greedish", level: 10)
    # (One of them has changed worlds: the unit id is the character's other one.)
    BezgelorCore.EntityId.next_player(p2.character.id)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    both = Enum.sort([p1.character.id, p2.character.id])

    # Both greed: both rolls are listed for both members.
    flush(:a)
    flush(:b)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    packet(:a, :server_loot_notify)
    [green] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear and &1.state == :rolling))
    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :greed})
    Instance.loot(ctx.zone, b.guid, {:roll, green.id, :greed})

    for tag <- [:a, :b] do
      {{winner, _}, rolls} = decode_winner(packet(tag, :server_loot_winner))
      assert winner in both
      assert rolls |> Enum.map(&elem(&1, 0)) |> Enum.sort() == both
      assert Enum.all?(rolls, fn {_id, value} -> value in 1..100 end)
    end

    # One passes: only the greed is listed, and it is the winner's.
    flush(:a)
    flush(:b)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    packet(:a, :server_loot_notify)
    [green] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear and &1.state == :rolling))
    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :pass})
    Instance.loot(ctx.zone, b.guid, {:roll, green.id, :greed})

    for tag <- [:a, :b] do
      {{winner, value}, rolls} = decode_winner(packet(tag, :server_loot_winner))
      assert winner == p2.character.id
      assert rolls == [{p2.character.id, value}]
    end
  end

  test "a new group's defaults: the grey item goes in turn, the green is rolled; a rule change applies to the next kill (bez-uooz, #1167)",
       ctx do
    p1 = player("Fresh", level: 10)
    p2 = player("Party", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_id = group_up(a, b, nil)

    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    ds = drops(ctx.pid)
    [junk] = Enum.filter(ds, &(&1.drop.source == :junk))
    [green] = Enum.filter(ds, &(&1.drop.source == :gear))
    assert junk.state == :open and junk.rule == :round_robin

    assert MapSet.size(junk.can_loot) == 1 and
             MapSet.subset?(junk.can_loot, MapSet.new([a.guid, b.guid]))

    assert green.state == :rolling

    # The leader now rolls everything: the next kill's grey item is rolled too.
    Groups.request(:set_loot_rules, [
      a.cid,
      group_id,
      %{loot_rule: 2, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1}
    ])

    Groups.sync()
    before = MapSet.new(drops(ctx.pid), & &1.id)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    fresh = Enum.reject(drops(ctx.pid), &MapSet.member?(before, &1.id))
    [junk2] = Enum.filter(fresh, &(&1.drop.source == :junk))
    assert junk2.state == :rolling
  end

  test "group credits are split between the members near the pinata", ctx do
    p1 = player("Split", level: 10)
    p2 = player("Share", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0})
    creature = spawn_creature(ctx.world_id, @snowstalker)
    kill(ctx.world_id, creature, a)
    [cash] = Enum.filter(drops(ctx.pid), &(&1.drop.kind == :cash))
    before1 = DbInventory.get_currency(p1.character.id, :gold)
    before2 = DbInventory.get_currency(p2.character.id, :gold)
    flush(:b)

    Instance.loot(ctx.zone, b.guid, {:loot_item, cash.id})
    packet(:a, :server_channel_update_loot)
    packet(:b, :server_channel_update_loot)
    half = div(cash.drop.count, 2)
    assert DbInventory.get_currency(p1.character.id, :gold) == before1 + half
    assert DbInventory.get_currency(p2.character.id, :gold) == before2 + cash.drop.count - half
  end

  test "round robin: drops go to the members in turn", ctx do
    p1 = player("Robin", level: 10)
    p2 = player("Hood", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_up(a, b, %{loot_rule: 1, loot_rule_threshold: 1, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)

    items = drops(ctx.pid) |> Enum.filter(&(&1.drop.kind == :item)) |> Enum.sort_by(& &1.id)
    owners = Enum.map(items, &MapSet.to_list(&1.can_loot))
    assert owners == [[a.guid], [b.guid]] or owners == [[b.guid], [a.guid]]

    # The non-owner can't take it.
    [first | _] = items
    [owner] = MapSet.to_list(first.can_loot)
    other = if owner == a.guid, do: b, else: a
    Instance.loot(ctx.zone, other.guid, {:loot_item, first.id})
    Process.sleep(100)
    assert Enum.any?(drops(ctx.pid), &(&1.id == first.id))
  end

  test "master loot: only the leader assigns, to a member", ctx do
    p1 = player("Master", level: 10)
    p2 = player("Member", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 3, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [green] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))
    assert green.state == :master and green.master == a.guid
    flush(:a)
    flush(:b)

    # A member can't assign.
    Instance.loot(ctx.zone, b.guid, {:assign, green.id, p2.character.id})
    refute_packet(:b, :server_loot_winner)

    Instance.loot(ctx.zone, a.guid, {:assign, green.id, p2.character.id})
    packet(:b, :server_item_add)
    packet(:a, :server_loot_grant)
    packet(:a, :server_loot_winner)
    assert Enum.any?(bag(p2.character.id), &(&1.item_id == green.drop.item_id))
  end

  test "master loot: each member is told of the assignment while its client still has the drop (#5024)", ctx do
    a = join(ctx.zone, player("Assigner", level: 10), :a)
    b = join(ctx.zone, player("Assignee", level: 10), :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 3, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [green] = Enum.filter(drops(ctx.pid), &(&1.state == :master))
    Instance.loot(ctx.zone, a.guid, {:assign, green.id, b.cid})

    for tag <- [:a, :b] do
      packets = packets_until(tag, :server_loot_grant)
      told = packets[:server_loot_winner]
      assert told, "#{tag} is not told before the drop is gone"
      assert {{winner, 0xFFFFFFFF}, []} = decode_winner(told)
      assert winner == b.cid
      assert about_unknown_drops(packets) == []
    end
  end

  test "a hard-tagged creature's loot goes only to the tagger", ctx do
    p1 = player("Tagger", level: 20)
    p2 = player("Latecomer", level: 20)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    boss = spawn_creature(ctx.world_id, @stormtalon, 20)
    # b's client has the boss in view (normally CreatureView's sync registers it).
    BezgelorWorld.CreatureViewers.add(boss, b.conn)
    flush(:a)
    flush(:b)

    {:ok, :damaged, _} = CreatureManager.damage_creature(ctx.world_id, boss, a.guid, 1)
    packet(:b, :server_unit_tag_owner)
    assert %{^boss => {_, 0}} = Instance.loot_list(ctx.pid).tags
    {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, boss, b.guid, 100)

    [blue] = drops(ctx.pid) |> Enum.filter(&(&1.drop.kind == :item))
    assert blue.members == [a.guid]
    assert blue.drop.quality == 4
  end

  test "soft-kill creatures give every contributor their own loot", ctx do
    p1 = player("First", level: 10)
    p2 = player("Second", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    {:ok, :damaged, _} = CreatureManager.damage_creature(ctx.world_id, creature, a.guid, 1)
    {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, creature, b.guid, 100)

    ds = drops(ctx.pid)
    assert Enum.count(ds, &(&1.members == [a.guid])) == 3
    assert Enum.count(ds, &(&1.members == [b.guid])) == 3
  end

  test "group quest bags count once per owner even with full bags, and clear the prompt separately", ctx do
    alias BezgelorWorld.Quest.MemoryStore

    p = player("Collector", level: 10)
    q = player("Partner", level: 10)
    for _ <- 1..16, do: give(q, 1, 1, 1)

    for cid <- [p.character.id, q.character.id] do
      MemoryStore.save_quest(cid, %{id: 7205, state: 1, flags: 0, objectives: [0, 0], reset: nil})
      on_exit(fn -> MemoryStore.reset(cid) end)
    end

    a = join(ctx.zone, p, :a)
    b = join(ctx.zone, q, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, 34_804), a)

    [theirs] = Enum.filter(drops(ctx.pid), &(&1.drop.kind == :virtual and &1.members == [b.guid]))
    Instance.loot(ctx.zone, a.guid, {:loot_item, theirs.id})
    Instance.loot(ctx.zone, a.guid, :vacuum)
    packet(:a, :server_loot_remove)
    assert [remaining] = drops(ctx.pid)
    assert remaining.id == theirs.id
    assert MemoryStore.dump(b.cid).quests[7205].objectives == [0, 0]

    Instance.loot(ctx.zone, b.guid, {:loot_item, theirs.id})
    Instance.loot(ctx.zone, b.guid, {:loot_item, theirs.id})
    packet(:b, :server_loot_remove)
    packet(:b, :server_quest_objective_update)
    assert drops(ctx.pid) == []
    assert MemoryStore.dump(b.cid).quests[7205].objectives == [theirs.drop.count, 0]
    assert length(bag(b.cid)) == 16
  end

  test "full bags: the item comes by mail", ctx do
    p = player("Packrat", level: 10)
    for _ <- 1..16, do: give(p, 1, 1, 1)
    a = join(ctx.zone, p, :a)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [gear] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))
    flush(:a)

    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    packet(:a, :server_loot_grant)
    refute_packet(:a, :server_item_add)

    mails = BezgelorDb.Mail.list_all(p.character.id)

    assert Enum.any?(mails, fn m ->
             Enum.any?(m.attachments, &(&1.item_id == gear.drop.item_id))
           end)

    assert Enum.any?(DropLog.recent(5), &match?(%{how: {:mail, :pickup}}, &1))
  end

  # A drop of Iron Chunks (81821, 250 to a stack) beside the creature, for a player whose bags have no free slot
  # and whose satchel has room for two more.
  defp iron_drop(ctx, count, in_bags) do
    alias BezgelorWorld.SupplySatchel

    p = player("Smelter", level: 10)
    for _ <- 1..15, do: give(p, 1, 1, 1)
    if in_bags > 0, do: give(p, 81_821, in_bags, 250), else: give(p, 1, 1, 1)
    material = SupplySatchel.material_id(81_821)
    BezgelorDb.Tradeskills.put_satchel(p.character.id, %{material => SupplySatchel.limit() - 2})
    a = join(ctx.zone, p, :a)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [%{id: id}] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))

    :sys.replace_state(ctx.pid, fn state ->
      # (a material has no number for random stats, as the gear it takes the place of may have)
      iron = &(&1 |> Map.delete(:random_seed) |> Map.merge(%{item_id: 81_821, count: count}))
      drops = Map.update!(state.loot.drops, id, &%{&1 | drop: iron.(&1.drop)})
      %{state | loot: %{state.loot | drops: drops}}
    end)

    Instance.loot(ctx.zone, a.guid, {:loot_item, id})
    packet(:a, :server_loot_grant)
    refute id in Enum.map(drops(ctx.pid), & &1.id)
    :ok = BezgelorDb.WriteBehind.flush(a.cid)

    %{
      satchel: SupplySatchel.count(SupplySatchel.load(a.cid), 81_821) - (SupplySatchel.limit() - 2),
      bags: for(i <- bag(a.cid), i.item_id == 81_821, do: i.quantity),
      mail: for(m <- BezgelorDb.Mail.list_all(a.cid), i <- m.attachments, i.item_id == 81_821, do: i.quantity)
    }
  end

  test "full bags and little room in the satchel: the mail holds what the satchel left", ctx do
    assert iron_drop(ctx, 5, 0) == %{satchel: 2, bags: [], mail: [3]}
  end

  test "what the satchel leaves tops up a stack in full bags", ctx do
    assert iron_drop(ctx, 5, 240) == %{satchel: 2, bags: [243], mail: []}
  end

  test "a drop of several stacks that the bags hold only a part of goes by mail, nothing of it to the bags", ctx do
    assert iron_drop(ctx, 505, 240) == %{satchel: 2, bags: [240], mail: [250, 250, 3]}
  end

  test "a pickup while the database is away leaves the drop, and the zone runs on", ctx do
    alias BezgelorWorld.AwayDatabase

    p = player("Patient", level: 10)
    a = join(ctx.zone, p, :a)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [gear] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))
    away = AwayDatabase.options()
    start_supervised!({BezgelorDb.Repo, away})

    AwayDatabase.set(ctx.pid, away[:name])
    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    assert gear.id in Enum.map(drops(ctx.pid), & &1.id)
    refute_packet(:a, :server_loot_grant)

    # (Asked again at once: the zone waits some seconds after a read that failed, `Zone.Stored`.)
    Application.put_env(:bezgelor_world, :database_retry_ms, 0)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :database_retry_ms) end)
    AwayDatabase.set(ctx.pid, BezgelorDb.Repo)
    Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
    packet(:a, :server_loot_grant)
    refute gear.id in Enum.map(drops(ctx.pid), & &1.id)
    assert Enum.count(bag(a.cid), &(&1.item_id == gear.drop.item_id)) == 1
  end

  test "pinatas off while the database is away: a drop waits on the ground for the member whose turn it was", ctx do
    alias BezgelorWorld.AwayDatabase

    a = join(ctx.zone, player("Turnone", level: 10), :a)
    b = join(ctx.zone, player("Turntwo", level: 10), :b)
    group_up(a, b, nil)
    {:ok, false} = Settings.set_pinatas(false)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    away = AwayDatabase.options()
    start_supervised!({BezgelorDb.Repo, away})
    AwayDatabase.set(ctx.pid, away[:name])
    kill(ctx.world_id, creature, a)

    Application.put_env(:bezgelor_world, :database_retry_ms, 0)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :database_retry_ms) end)
    AwayDatabase.set(ctx.pid, BezgelorDb.Repo)
    assert [_ | _] = waiting = Enum.filter(drops(ctx.pid), &(&1.drop.kind == :item))

    for %{id: id, drop: %{item_id: item_id}, can_loot: can_loot} <- waiting do
      assert [guid] = MapSet.to_list(can_loot)
      {theirs, other} = if guid == a.guid, do: {a, b}, else: {b, a}
      Instance.loot(ctx.zone, other.guid, {:loot_item, id})
      assert id in Enum.map(drops(ctx.pid), & &1.id)
      Instance.loot(ctx.zone, theirs.guid, {:loot_item, id})
      refute id in Enum.map(drops(ctx.pid), & &1.id)
      :ok = BezgelorDb.WriteBehind.flush(theirs.cid)
      assert Enum.any?(bag(theirs.cid), &(&1.item_id == item_id))
    end
  end

  test "a vacuum with full bags mails the item and counts the quest's pieces from all bags at once", ctx do
    alias BezgelorWorld.Quest.MemoryStore

    p = player("Hoarder", level: 10)
    for _ <- 1..16, do: give(p, 1, 1, 1)
    cid = p.character.id
    MemoryStore.save_quest(cid, %{id: 7205, state: 1, flags: 0, objectives: [0, 0], reset: nil})
    on_exit(fn -> MemoryStore.reset(cid) end)

    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    unit = Instance.get_creature(ctx.zone, creature).entity
    kill(ctx.world_id, creature, a)

    # Two bags of legs (virtual item 330) beside the creature's own loot.
    :sys.replace_state(ctx.pid, fn state ->
      Enum.reduce([5, 6], state, &BezgelorWorld.Zone.Loot.virtual_killed(&2, a.guid, unit, [{330, &1}]))
    end)

    [gear] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))
    flush(:a)

    Instance.loot(ctx.zone, a.guid, :vacuum)
    packet(:a, :server_quest_objective_update)
    refute_packet(:a, :server_quest_objective_update, 1_000)
    assert MemoryStore.dump(cid).quests[7205].objectives == [11, 0]
    assert drops(ctx.pid) == []
    assert length(bag(cid)) == 16

    assert Enum.any?(BezgelorDb.Mail.list_all(cid), fn m ->
             Enum.any?(m.attachments, &(&1.item_id == gear.drop.item_id))
           end)
  end

  describe "gear with random stats" do
    setup do
      RandomStatTable.put()
    end

    test "the loot window shows the stats it has in the bags", ctx do
      p = player("Lucky", level: 10)
      a = join(ctx.zone, p, :a)
      flush(:a)
      gear = kill_for_random_gear(ctx, a)
      shown = shown_stats(:a, gear.id)
      assert shown != 0

      Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
      packet(:a, :server_loot_grant)
      :ok = BezgelorDb.WriteBehind.flush(p.character.id)
      assert [row] = Enum.filter(bag(p.character.id), &(&1.item_id == gear.drop.item_id))
      assert row.random_seed == gear.drop.random_seed

      # (the bags' message has the item's rune slots marked in the top byte too)
      seven = &Bitwise.band(&1, 0x00FF_FFFF_FFFF_FFFF)
      assert seven.(NetworkItem.from_db(row).random_circuit_data) == seven.(shown)
    end

    test "with full bags the mail has the same item", ctx do
      p = player("Packrat", level: 10)
      for _ <- 1..16, do: give(p, 1, 1, 1)
      a = join(ctx.zone, p, :a)
      gear = kill_for_random_gear(ctx, a)
      Instance.loot(ctx.zone, a.guid, {:loot_item, gear.id})
      packet(:a, :server_loot_grant)

      assert [attachment] =
               p.character.id
               |> BezgelorDb.Mail.list_all()
               |> Enum.flat_map(& &1.attachments)
               |> Enum.filter(&(&1.item_id == gear.drop.item_id))

      assert attachment.random_seed == gear.drop.random_seed
    end

    # The roll of one who leaves stands and brings the item by mail.
    test "what a roll gives is what was rolled for, also when a player who rolled has left",
         ctx do
      p1 = player("Rollgone", level: 10)
      p2 = player("Rollstays", level: 10)
      a = join(ctx.zone, p1, :a)
      b = join(ctx.zone, p2, :b)
      group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
      gear = kill_for_random_gear(ctx, a)

      Instance.loot(ctx.zone, a.guid, {:roll, gear.id, :need})
      {:ok, _} = Instance.leave(ctx.zone, a.guid)
      Instance.loot(ctx.zone, b.guid, {:roll, gear.id, :greed})
      packet(:b, :server_loot_winner)
      packet(:b, :server_loot_grant)

      given =
        for p <- [p1, p2], cid = p.character.id, :ok = BezgelorDb.WriteBehind.flush(cid) do
          mailed = cid |> BezgelorDb.Mail.list_all() |> Enum.flat_map(& &1.attachments)
          Enum.filter(bag(cid) ++ mailed, &(&1.item_id == gear.drop.item_id))
        end

      assert [item] = List.flatten(given)
      assert item.random_seed == gear.drop.random_seed
    end

    test "the winner has left and the database is away: the drop stays, and the zone runs on", ctx do
      alias BezgelorWorld.AwayDatabase

      p1 = player("Rollaway", level: 10)
      p2 = player("Rollhere", level: 10)
      a = join(ctx.zone, p1, :a)
      b = join(ctx.zone, p2, :b)
      group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
      gear = kill_for_random_gear(ctx, a)
      Instance.loot(ctx.zone, a.guid, {:roll, gear.id, :greed})
      {:ok, _} = Instance.leave(ctx.zone, a.guid)
      away = AwayDatabase.options()
      start_supervised!({BezgelorDb.Repo, away})

      AwayDatabase.set(ctx.pid, away[:name])
      Instance.loot(ctx.zone, b.guid, {:roll, gear.id, :pass})
      assert gear.id in Enum.map(drops(ctx.pid), & &1.id)
      assert Process.alive?(ctx.pid)
      AwayDatabase.set(ctx.pid, BezgelorDb.Repo)
    end

    test "both members who may roll for it see the same stats", ctx do
      p1 = player("Rollone", level: 10)
      p2 = player("Rolltwo", level: 10)
      a = join(ctx.zone, p1, :a)
      b = join(ctx.zone, p2, :b)
      group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
      gear = kill_for_random_gear(ctx, a)
      shown = shown_stats(:a, gear.id)
      assert shown != 0
      assert shown_stats(:b, gear.id) == shown
    end
  end

  test "logging out mid-roll counts as a pass; time up decides the roll", ctx do
    p1 = player("Stays", level: 10)
    p2 = player("Leaves", level: 10)
    a = join(ctx.zone, p1, :a)
    b = join(ctx.zone, p2, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [green] = Enum.filter(drops(ctx.pid), &(&1.drop.source == :gear))

    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :greed})
    flush(:a)
    Instance.remove_entity(ctx.zone, b.guid)
    packet(:a, :server_loot_winner, 2_000)
    assert Enum.any?(bag(p1.character.id), &(&1.item_id == green.drop.item_id))
  end

  # A change of world clears the client's loot entries, and what the zone sends at the leave reaches it after that.
  test "a player who leaves mid-roll is not told how the roll ends (#5024)", ctx do
    roll_slowly()
    a = join(ctx.zone, player("Staying", level: 10), :a)
    b = join(ctx.zone, player("Leaving", level: 10), :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [green] = Enum.filter(drops(ctx.pid), &(&1.state == :rolling))
    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :greed})
    packet(:b, :server_loot_roll)

    # The leave is a pass, and decides the roll.
    {:ok, _} = Instance.leave(ctx.zone, b.guid)
    {{winner, _}, _rolls} = decode_winner(packet(:a, :server_loot_winner))
    assert winner == a.cid
    packet(:a, :server_loot_grant)
    refute_packet(:b, :server_loot_winner)
    refute_packet(:b, :server_loot_grant, 0)
  end

  test "a player who comes back far from the loot is told of the drop before how its roll ends (#5024)", ctx do
    roll_slowly()
    p = player("Woken", level: 10)
    {x, y, z} = @position
    a = join(ctx.zone, player("Roller", level: 10), :a)
    b = join(ctx.zone, p, :b)
    group_up(a, b, %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0})
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    [green] = Enum.filter(drops(ctx.pid), &(&1.state == :rolling))

    {:ok, _} = Instance.leave(ctx.zone, b.guid)
    join(ctx.zone, p, :back, {x + 400.0, y, z})
    Instance.loot(ctx.zone, a.guid, {:roll, green.id, :greed})

    packets = packets_until(:back, :server_loot_grant)
    assert told = packets[:server_loot_winner]
    assert {{winner, _}, _rolls} = decode_winner(told)
    assert winner == a.cid
    assert about_unknown_drops(packets) == []

    # The pinata itself is out of its view.
    refute Enum.any?(packets, &match?({:server_entity_create, <<id::little-32, _::binary>>} when id == green.id, &1))
  end

  # A minute for a roll: no time-out decides it while a test is under way.
  defp roll_slowly do
    config = Application.get_env(:bezgelor_world, :loot)
    Application.put_env(:bezgelor_world, :loot, Map.put(config, :roll_time_ms, 60_000))
  end

  test "pinatas nobody takes expire: EntityDestroy, then LootRemove for the corpse", ctx do
    Application.put_env(
      :bezgelor_world,
      :loot,
      Map.put(Application.get_env(:bezgelor_world, :loot), :pinata_lifetime_ms, 300)
    )

    p = player("Slow", level: 10)
    a = join(ctx.zone, p, :a)
    creature = spawn_creature(ctx.world_id, @snowstalker)
    kill(ctx.world_id, creature, a)
    assert length(drops(ctx.pid)) == 3

    for _ <- 1..3, do: packet(:a, :server_entity_destroy, 3_000)
    packet(:a, :server_loot_remove, 1_000)
    assert drops(ctx.pid) == []
  end

  test "a player entering sees its party's pinatas", ctx do
    p = player("Return", level: 10)
    a = join(ctx.zone, p, :a)
    kill(ctx.world_id, spawn_creature(ctx.world_id, @snowstalker), a)
    flush(:a)
    _again = join(ctx.zone, p, :again)
    for _ <- 1..3, do: packet(:again, :server_entity_create)
    packet(:again, :server_loot_notify)
  end

  # -- pinata test aids and the pinata switch (2026-10-12 client crash) ----------

  test "!loot pinatas off: a kill hands the drops straight over, with no pinata unit or loot notify",
       ctx do
    p = player("Direct", level: 10)
    a = join(ctx.zone, p, :a)
    assert BezgelorWorld.Loot.Commands.run(["pinatas", "off"], ctx.zone, a.guid, nil) =~ "off"
    refute Settings.pinatas?()

    creature = spawn_creature(ctx.world_id, @snowstalker)
    flush(:a)
    credits_before = DbInventory.get_currency(p.character.id, :gold)
    kill(ctx.world_id, creature, a)

    # credits, junk and a green arrive at once
    packet(:a, :server_channel_update_loot)
    packet(:a, :server_item_add)
    refute_packet(:a, :server_entity_create)
    refute_packet(:a, :server_loot_notify)
    assert drops(ctx.pid) == []
    assert DbInventory.get_currency(p.character.id, :gold) > credits_before
    assert length(bag(p.character.id)) >= 2
    assert Enum.any?(DropLog.recent(10), &(&1.how == :direct))

    # Kept in the database: a fresh cache reads it back.
    Settings.reset()
    refute Settings.pinatas?()
    assert BezgelorWorld.Loot.Commands.run(["pinatas"], ctx.zone, a.guid, nil) =~ "off"
    assert BezgelorWorld.Loot.Commands.run(["pinatas", "on"], ctx.zone, a.guid, nil) =~ "on"
    assert Settings.pinatas?()
  end

  test "credits whose currency row cannot be made do not stop the zone, and are written once", ctx do
    p = player("Rowless", level: 10)
    a = join(ctx.zone, p, :a)
    flush(:a)
    BezgelorWorld.Loot.Commands.run(["pinata", "25"], ctx.zone, a.guid, nil)
    packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)
    assert [d] = drops(ctx.pid)

    previous = Application.get_env(:bezgelor_db, :write_behind, [])

    Application.put_env(
      :bezgelor_db,
      :write_behind,
      Keyword.merge(previous, base_backoff_ms: 20, max_backoff_ms: 20, max_attempts: 500)
    )

    on_exit(fn -> Application.put_env(:bezgelor_db, :write_behind, previous) end)

    # No row yet, and none can be made. Both changes are rolled back with the test.
    BezgelorDb.Repo.query!("DELETE FROM character_currencies WHERE character_id = $1", [p.character.id])
    BezgelorDb.Repo.query!("ALTER TABLE character_currencies ADD CONSTRAINT test_refuse CHECK (false) NOT VALID")

    Instance.loot(ctx.zone, a.guid, {:loot_item, d.id})
    packet(:a, :server_channel_update_loot)
    packet(:a, :server_loot_grant)
    # No total is known, so none is told.
    refute_packet(:a, :server_combat_reward)
    assert Process.alive?(ctx.pid)
    assert drops(ctx.pid) == []

    BezgelorDb.Repo.query!("ALTER TABLE character_currencies DROP CONSTRAINT test_refuse")
    :ok = BezgelorDb.WriteBehind.flush(p.character.id)
    assert DbInventory.get_currency(p.character.id, :gold) == 25
  end

  test "!loot pinata drops a cash pinata at the player's feet, owned by the player, as a kill does",
       ctx do
    p = player("Pinata", level: 10)
    a = join(ctx.zone, p, :a)
    flush(:a)

    assert BezgelorWorld.Loot.Commands.run(["pinata", "25"], ctx.zone, a.guid, nil) =~ "25 copper"
    packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)

    assert [d] = drops(ctx.pid)

    assert d.owner == a.guid and d.members == [a.guid] and
             d.drop == %{kind: :cash, item_id: 1, count: 25, quality: 0, source: :gm}

    credits_before = DbInventory.get_currency(p.character.id, :gold)
    Instance.loot(ctx.zone, a.guid, {:loot_item, d.id})
    packet(:a, :server_loot_grant)
    assert DbInventory.get_currency(p.character.id, :gold) == credits_before + 25

    # Still a pinata while the switch is off: it is the thing under test.
    {:ok, false} = Settings.set_pinatas(false)
    BezgelorWorld.Loot.Commands.run(["pinata"], ctx.zone, a.guid, nil)
    packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)
    assert [%{drop: %{count: 10}}] = drops(ctx.pid)

    # The crash-hunt variants: only the unit, only the notify, the player's faction.
    assert BezgelorWorld.Loot.Commands.run(["pinata", "unit", "5"], ctx.zone, a.guid, nil) =~
             "(unit)"

    packet(:a, :server_entity_create)
    refute_packet(:a, :server_loot_notify)

    assert BezgelorWorld.Loot.Commands.run(["pinata", "notify"], ctx.zone, a.guid, nil) =~
             "(notify)"

    packet(:a, :server_loot_notify)
    refute_packet(:a, :server_entity_create)

    assert BezgelorWorld.Loot.Commands.run(["pinata", "faction"], ctx.zone, a.guid, nil) =~
             "(faction)"

    packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)
    assert Enum.any?(drops(ctx.pid), &(&1.pinata_faction != 0))
    # A pinata carries its creature's model: the copper pinata (Creature2 19830,
    # display group 28680) is Creature2DisplayInfo 26461; `nodisplay` sends 0.
    assert Enum.all?(drops(ctx.pid), &(&1.pinata_display == 26_461))

    assert BezgelorWorld.Loot.Commands.run(["pinata", "nodisplay"], ctx.zone, a.guid, nil) =~
             "(nodisplay)"

    packet(:a, :server_entity_create)
    packet(:a, :server_loot_notify)
    assert Enum.count(drops(ctx.pid), &(&1.pinata_display == 0)) == 1

    assert BezgelorWorld.Loot.Commands.run(["pinata", "x"], ctx.zone, a.guid, nil) =~ "Usage"

    assert BezgelorWorld.Loot.Commands.run(["pinata", "kill"], ctx.zone, a.guid, nil) =~
             "Target a creature"
  end
end
