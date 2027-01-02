defmodule BezgelorWorld.Loot.GroupTurnsTest do
  @moduledoc """
  Grey and white items in a group (#1167) through a real zone instance: with the rules a new group starts with, each
  drop goes to one member in turn, from kill to kill, and the numbers come out even. Until the member's time is up the
  others are told the amount 0 of it, so that their client offers no "Loot" prompt, and no drop outlasts that time.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2, give: 4]
  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.GroupRun
  alias BezgelorWorld.Loot.{DropLog, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  # Famished Boreal Snowstalker (a Challenger yeti: standard tier, soft kill).
  @snowstalker 11_441
  # A Challenger whose archived page lists a Settler's hub resource (white) for 16 of 17 recorded drops.
  @resource_carrier 37_545
  @position {4125.596, -686.9635, -5246.481}
  # Beyond the 100 units a member may be from the corpse.
  @far {4325.596, -686.9635, -5246.481}
  # Beyond the 220 units at which a client loses the pinata.
  @out_of_view {4425.596, -686.9635, -5246.481}
  # How long a drop is the member's whose turn it is.
  @turn_ms 60_000

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    DropLog.clear()
    put_junk_max(1)

    world_id = 980_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "GroupTurnsTest"})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
      InstanceSupervisor.stop_instance(world_id, 1)
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid}
  end

  # -- helpers ------------------------------------------------------------------

  # A standard kill drops credits and 1 to `max` grey items, nothing else.
  defp put_junk_max(max, turn_ms \\ @turn_ms) do
    Application.put_env(:bezgelor_world, :loot, %{
      decor: 0.0,
      tiers: %{
        standard: %{junk: 1.0, junk_max: max, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0}
      },
      round_robin_ffa_after_ms: turn_ms
    })
  end

  # Players in the zone.
  defp members(ctx, names), do: for(name <- names, do: join(ctx.zone, name))

  defp join(zone, name) do
    p = player(name, level: 10)
    c = p.character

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

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: elem(zone, 0),
      world_zone_id: 0,
      title: 0
    }

    m = %{p: p, guid: entity.guid, cid: c.id, name: c.name, entity: entity, character: character}
    conn = enter(zone, m)

    Groups.player_online(c.id, %{
      name: c.name,
      faction: 167,
      race: 1,
      class: 1,
      sex: 0,
      level: 10,
      path: 0,
      guid: entity.guid,
      connection: conn,
      world_id: 0,
      world_zone_id: 0,
      instance_id: 1,
      position: @position,
      health: 600,
      health_max: 600
    })

    on_exit(fn ->
      if gid = Groups.group_id(c.id), do: Groups.request(:leave, [c.id, gid, false])
      Groups.sync()
      Groups.player_offline(c.id)
    end)

    m
  end

  # The player comes into the zone on a new connection, which hands the loot packets it is sent to the test.
  defp enter(zone, m) do
    test = self()
    conn = spawn_link(fn -> relay(test, m.guid) end)
    :ok = Instance.enter(zone, m.entity, m.character, conn)
    conn
  end

  @relayed ~w(server_loot_notify server_loot_can_loot server_loot_notification server_entity_destroy)a

  defp relay(test, guid) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} when opcode in @relayed ->
        send(test, {:sent, guid, opcode, data})

      _ ->
        :ok
    end

    relay(test, guid)
  end

  # The first player invites the others; the group keeps the rules it starts with.
  defp group_up([leader | others]) do
    Enum.each(others, &invite(leader, &1))
    Groups.group_id(leader.cid)
  end

  defp invite(leader, m) do
    Groups.request(:invite, [leader.cid, m.name, System.monotonic_time(:millisecond)])
    Groups.sync()
    Groups.request(:invite_response, [m.cid, Groups.group_id(leader.cid), true])
    Groups.sync()
    assert Groups.group_id(m.cid) == Groups.group_id(leader.cid)
  end

  defp loot_rule(leader, rule) do
    rules = %{loot_rule: rule, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1}
    Groups.request(:set_loot_rules, [leader.cid, Groups.group_id(leader.cid), rules])
    Groups.sync()
  end

  defp items(ctx),
    do:
      ctx.pid
      |> Instance.loot_list()
      |> Map.fetch!(:drops)
      |> Enum.filter(&(&1.drop.kind == :item))

  # Kills a new creature; the items it dropped, in the order they were given.
  defp kill(ctx, by, creature_id \\ @snowstalker) do
    before = MapSet.new(items(ctx), & &1.id)
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, ctx.world_id)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: creature_id,
              health: 30,
              max_health: 30,
              level: 10,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    {:ok, :killed, _} = CreatureManager.damage_creature(ctx.world_id, guid, by.guid, 100)
    ctx |> items() |> Enum.reject(&MapSet.member?(before, &1.id)) |> Enum.sort_by(& &1.id)
  end

  # The one item of a kill, and the player whose turn it was.
  defp kill_one(ctx, by) do
    assert [item] = kill(ctx, by)
    assert item.rule == :round_robin and item.drop.quality < 3
    {item, owner(item)}
  end

  defp owner(item) do
    assert [guid] = MapSet.to_list(item.can_loot)
    guid
  end

  # The owners of `n` kills with one item each.
  defp owners(ctx, by, n), do: for(_ <- 1..n, do: ctx |> kill_one(by) |> elem(1))

  defp take(ctx, m, item), do: Instance.loot(ctx.zone, m.guid, {:loot_item, item.id})
  defp there?(ctx, item), do: Enum.any?(items(ctx), &(&1.id == item.id))

  defp has?(m, item),
    do: Enum.any?(DbInventory.get_items(m.cid, :bag), &(&1.item_id == item.drop.item_id))

  # What the next ServerLootNotify about `item` tells `m`: the amount, and whether it can be taken.
  defp told(m, item) do
    guid = m.guid
    assert_receive {:sent, ^guid, :server_loot_notify, data}, 5_000
    {_corpse, items} = GroupRun.loot_notify(data)

    case Enum.find(items, &(&1.id == item.id)) do
      nil -> told(m, item)
      i -> {i.amount, i.can_loot}
    end
  end

  # `m` is sent `opcode` about `item` (its unit id comes first).
  defp assert_sent(m, opcode, item) do
    {guid, id} = {m.guid, item.id}
    assert_receive {:sent, ^guid, ^opcode, <<^id::little-32, _::binary>>}, 5_000
  end

  # The zone's look at its loot, `ahead` ms from now.
  defp tick(ctx, ahead \\ 0) do
    now = System.monotonic_time(:millisecond) + ahead
    :sys.replace_state(ctx.pid, &BezgelorWorld.Zone.Loot.tick(&1, now))
    :ok
  end

  # The time of the member whose turn it is is up: the others are told the amount, and that they can take it.
  defp time_up(ctx, item, others) do
    tick(ctx, @turn_ms)

    for m <- others do
      assert told(m, item) == {item.drop.count, true}
      assert_sent(m, :server_loot_can_loot, item)
    end
  end

  # `m` takes `item` by a click and has it in the bags.
  defp assert_takes(ctx, m, item) do
    take(ctx, m, item)
    refute there?(ctx, item)
    wait_until(fn -> has?(m, item) end)
  end

  # `m` clicks `item`, or presses the Vacuum key, for nothing.
  defp refute_takes(ctx, m, item) do
    take(ctx, m, item)
    Instance.loot(ctx.zone, m.guid, :vacuum)
    assert there?(ctx, item)
  end

  # Three members in a group and a drop whose turn is not the leader's: the leader, the member whose turn it
  # is, the third one and the drop.
  defp drop_of_a_member(ctx, names) do
    [leader | _] = all = members(ctx, names)
    group_up(all)
    {item, owner} = kill_until(ctx, leader, &(&1 != leader.guid))
    [b] = Enum.filter(all, &(&1.guid == owner))
    [c] = all -- [leader, b]
    {leader, b, c, item}
  end

  # Kills until a drop's member is as wanted (the second at the latest: nobody has two turns before all had one).
  defp kill_until(ctx, by, wanted?) do
    {item, owner} = kill_one(ctx, by)
    if wanted?.(owner), do: {item, owner}, else: kill_one(ctx, by)
  end

  # -- tests --------------------------------------------------------------------

  test "ten grey drops over ten kills are 4, 3 and 3 for three members", ctx do
    [a | _] = all = members(ctx, ["Onelle", "Twain", "Thrace"])
    group_up(all)

    got = owners(ctx, a, 10)
    first = Enum.take(got, 3)
    assert Enum.sort(first) == Enum.sort(Enum.map(all, & &1.guid))
    assert got == Enum.take(Stream.cycle(first), 10)
    assert got |> Enum.frequencies() |> Map.values() |> Enum.sort() == [3, 3, 4]
  end

  test "a member out of range has no turn, blocks nothing, and is next on returning", ctx do
    [a | _] = all = members(ctx, ["Onelle", "Twain", "Farrow"])
    group_up(all)

    # The one who had the last turn of the first round goes away.
    near = [x, y, z] = owners(ctx, a, 3)
    by = Enum.find(all, &(&1.guid == x))
    :ok = Instance.update_entity_position(ctx.zone, z, @far)
    away = owners(ctx, by, 3)
    :ok = Instance.update_entity_position(ctx.zone, z, @position)
    back = owners(ctx, by, 4)

    assert away == [x, y, x]
    assert back == [z, y, x, z]
    assert Enum.frequencies(near ++ away ++ back) == %{x => 4, y => 3, z => 3}
  end

  # #4428: the roll window came up for a player whose partner was elsewhere, with nobody to roll against.
  test "a member alone at the corpse takes a need-before-greed drop without a roll; with the partner near they roll",
       ctx do
    [a, b] = members(ctx, ["Onelle", "Farrow"])
    group_up([a, b])
    loot_rule(a, 2)

    :ok = Instance.update_entity_position(ctx.zone, b.guid, @far)
    assert [item] = kill(ctx, a)
    assert item.state == :open and item.can_loot == MapSet.new([a.guid])
    assert told(a, item) == {item.drop.count, true}
    assert_takes(ctx, a, item)

    :ok = Instance.update_entity_position(ctx.zone, b.guid, @position)
    assert [%{state: :rolling} = item] = kill(ctx, a)
    assert item.rollers == MapSet.new([a.guid, b.guid])
  end

  test "a dead member has no turn", ctx do
    [a, b, c] = all = members(ctx, ["Onelle", "Fallen", "Thrace"])
    group_up(all)
    :ok = Instance.update_entity(ctx.zone, b.guid, &%{&1 | health: 0})
    got = [x, y | _] = owners(ctx, a, 4)
    assert Enum.sort([x, y]) == Enum.sort([a.guid, c.guid])
    assert got == [x, y, x, y]
  end

  test "one leaves the group and one joins: the turns go on with those who are in it", ctx do
    [a, b, c, d] = members(ctx, ["Onelle", "Leaver", "Thrace", "Joiner"])
    group_id = group_up([a, b, c])
    round = owners(ctx, a, 3)
    assert Enum.sort(round) == Enum.sort([a.guid, b.guid, c.guid])

    Groups.request(:leave, [b.cid, group_id, false])
    Groups.sync()
    assert Groups.group_id(b.cid) == nil
    [x, y] = round -- [b.guid]
    assert owners(ctx, a, 3) == [x, y, x]

    invite(a, d)
    assert owners(ctx, a, 4) == [d.guid, y, x, d.guid]
  end

  test "the leader switches to Free For All and back: the turns go on where they were", ctx do
    [a | _] = all = members(ctx, ["Onelle", "Twain", "Thrace"])
    group_up(all)
    [x, y] = owners(ctx, a, 2)
    [z] = Enum.map(all, & &1.guid) -- [x, y]

    loot_rule(a, 0)
    assert [free] = kill(ctx, a)
    assert free.rule == :ffa and free.can_loot == MapSet.new(all, & &1.guid)

    loot_rule(a, 1)
    assert owners(ctx, a, 2) == [z, x]
  end

  test "two pinatas open at once: each member takes its own, by click or Vacuum, and nobody the other's",
       ctx do
    [leader | _] = all = members(ctx, ["Onelle", "Twain", "Thrace"])
    group_up(all)
    {first, owner1} = kill_one(ctx, leader)
    {second, owner2} = kill_one(ctx, leader)
    [a] = Enum.filter(all, &(&1.guid == owner1))
    [b] = Enum.filter(all, &(&1.guid == owner2))
    [c] = all -- [a, b]
    assert there?(ctx, first) and there?(ctx, second)

    # Neither a click nor the Vacuum key takes another member's.
    take(ctx, c, first)
    take(ctx, b, first)
    Instance.loot(ctx.zone, c.guid, :vacuum)
    assert there?(ctx, first) and there?(ctx, second)

    # The later one first: the two don't wait for each other.
    Instance.loot(ctx.zone, b.guid, :vacuum)
    refute there?(ctx, second)
    assert there?(ctx, first)
    wait_until(fn -> has?(b, second) end)

    take(ctx, a, first)
    refute there?(ctx, first)
    wait_until(fn -> has?(a, first) end)
    assert DbInventory.get_items(c.cid, :bag) == []
  end

  test "several drops of one kill go to different members, and the next kill goes on from there",
       ctx do
    put_junk_max(3)
    [a | _] = all = members(ctx, ["Onelle", "Twain", "Thrace"])
    group_up(all)

    # Kill until one kill has dropped three items (one in three does), then once more.
    kills =
      Enum.reduce_while(1..60, [], fn _, kills ->
        items = kill(ctx, a)
        if length(items) == 3, do: {:halt, [items | kills]}, else: {:cont, [items | kills]}
      end)

    assert [three | _] = kills
    everyone = all |> Enum.map(& &1.guid) |> Enum.sort()
    assert three |> Enum.map(&owner/1) |> Enum.sort() == everyone

    given = Enum.reverse([kill(ctx, a) | kills]) |> List.flatten() |> Enum.map(&owner/1)
    round = Enum.take(given, 3)
    assert Enum.sort(round) == everyone
    assert given == Enum.take(Stream.cycle(round), length(given))
  end

  test "the member whose turn it is is told the amount, the others 0 until the time is up", ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Thrace"])

    assert told(b, item) == {item.drop.count, true}
    for m <- [a, c], do: assert(told(m, item) == {0, false})
    for m <- [a, c], do: refute_takes(ctx, m, item)

    time_up(ctx, item, [a, b, c])
    assert_takes(ctx, c, item)
  end

  test "when the member takes it in time, the others read the true amount", ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Thrace"])
    assert_takes(ctx, b, item)

    for m <- [a, c] do
      {guid, id, item_id, count, looter} =
        {m.guid, item.id, item.drop.item_id, item.drop.count, b.guid}

      assert_receive {:sent, ^guid, :server_loot_notification,
                      <<^id::little-32, ^item_id::little-32, ^count::little-32,
                        ^looter::little-32, _::binary>>},
                     5_000
    end
  end

  test "a member who comes near or reconnects in that time is told 0, and the amount afterwards",
       ctx do
    {_a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Farrow"])
    assert told(c, item) == {0, false}

    # Out of view and back.
    :ok = Instance.update_entity_position(ctx.zone, c.guid, @out_of_view)
    tick(ctx)
    assert_sent(c, :server_entity_destroy, item)
    :ok = Instance.update_entity_position(ctx.zone, c.guid, @position)
    tick(ctx)
    assert told(c, item) == {0, false}

    # Out of the zone and back.
    Instance.remove_entity(ctx.zone, c.guid)
    enter(ctx.zone, c)
    assert told(c, item) == {0, false}
    refute_takes(ctx, c, item)

    # The member whose turn it is still has it, and is told the amount again on coming back into view.
    assert told(b, item) == {item.drop.count, true}
    :ok = Instance.update_entity_position(ctx.zone, b.guid, @out_of_view)
    tick(ctx)
    :ok = Instance.update_entity_position(ctx.zone, b.guid, @position)
    tick(ctx)
    assert told(b, item) == {item.drop.count, true}

    time_up(ctx, item, [c])
    assert_takes(ctx, c, item)
  end

  test "the member whose turn it is leaves the zone: the drop is free for the others at once",
       ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Goner", "Thrace"])
    for m <- [a, c], do: assert(told(m, item) == {0, false})
    assert told(b, item) == {item.drop.count, true}

    Instance.remove_entity(ctx.zone, b.guid)

    for m <- [a, c] do
      assert told(m, item) == {item.drop.count, true}
      assert_sent(m, :server_loot_can_loot, item)
    end

    # Who was away when it became free is told so on returning.
    enter(ctx.zone, b)
    assert told(b, item) == {item.drop.count, true}
    assert_takes(ctx, c, item)
  end

  test "the member whose turn it is leaves the group: the drop is free when the time is up",
       ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Leaver", "Thrace"])
    for m <- [a, c], do: assert(told(m, item) == {0, false})

    Groups.request(:leave, [b.cid, Groups.group_id(b.cid), false])
    Groups.sync()
    assert Groups.group_id(b.cid) == nil

    # One who joins now has no part in what dropped before.
    d = join(ctx.zone, "Joiner")
    invite(a, d)
    refute_takes(ctx, d, item)

    refute_takes(ctx, a, item)
    time_up(ctx, item, [a, c])
    assert_takes(ctx, a, item)
  end

  test "the member whose turn it is dies: the drop is free when the time is up", ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Fallen", "Thrace"])
    for m <- [a, c], do: assert(told(m, item) == {0, false})

    :ok = Instance.update_entity(ctx.zone, b.guid, &%{&1 | health: 0})
    refute_takes(ctx, b, item)
    refute_takes(ctx, c, item)

    time_up(ctx, item, [a, c])
    assert_takes(ctx, c, item)
  end

  test "the corpse goes before the time is up: the drop stays, and is free when it is", ctx do
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Thrace"])
    for m <- [a, c], do: assert(told(m, item) == {0, false})

    # What the zone sends itself 30 s after a death, or sooner (Zone.Creatures, corpse_ms).
    send(ctx.pid, {:despawn_corpse, item.owner})
    refute_takes(ctx, c, item)

    time_up(ctx, item, [a, b, c])
    assert_takes(ctx, c, item)
  end

  test "nobody takes it: the drop goes with its pinata", ctx do
    {_a, _b, _c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Thrace"])
    tick(ctx, @turn_ms)
    assert there?(ctx, item)
    tick(ctx, 180_000)
    refute there?(ctx, item)
  end

  test "a turn longer than the pinata's 180 s: the drop is free for 60 s after it, and then the pinata goes",
       ctx do
    put_junk_max(1, 200_000)
    {a, b, c, item} = drop_of_a_member(ctx, ["Onelle", "Twain", "Thrace"])
    for m <- [a, c], do: assert(told(m, item) == {0, false})
    {left_there, _} = kill_one(ctx, a)

    tick(ctx, 190_000)
    assert ctx |> items() |> Enum.find(&(&1.id == item.id)) |> owner() == b.guid

    tick(ctx, 200_000)
    for m <- [a, c], do: assert(told(m, item) == {item.drop.count, true})
    tick(ctx, 240_000)
    assert_takes(ctx, c, item)
    assert there?(ctx, left_there)
    tick(ctx, 261_000)
    refute there?(ctx, left_there)
  end

  # The same turns with green items in need before greed: nothing of them is told as 0.
  test "a green item that is rolled for is told with its amount", ctx do
    put_junk_max(1)
    env = Application.get_env(:bezgelor_world, :loot)
    green = %{env.tiers.standard | junk: 0.0, gear: [{3, 1.0}], gear_rolls: 1}
    Application.put_env(:bezgelor_world, :loot, %{env | tiers: %{standard: green}})

    [a | _] = all = members(ctx, ["Onelle", "Twain"])
    group_up(all)
    assert [item] = kill(ctx, a)
    assert item.state == :rolling
    for m <- all, do: assert(told(m, item) == {item.drop.count, false})
  end

  test "full bags: the item of the member's turn comes by mail", ctx do
    [a, b] = all = members(ctx, ["Packrat", "Twain"])
    for _ <- 1..16, do: give(a.p, 1, 1, 1)
    group_up(all)
    {item, owner} = kill_until(ctx, b, &(&1 == a.guid))
    assert owner == a.guid

    take(ctx, a, item)
    refute there?(ctx, item)
    refute has?(a, item)

    wait_until(fn ->
      a.cid
      |> BezgelorDb.Mail.list_all()
      |> Enum.any?(fn m -> Enum.any?(m.attachments, &(&1.item_id == item.drop.item_id)) end)
    end)
  end

  test "a Settler's hub resource waits for no turn", ctx do
    [a, _b] = all = members(ctx, ["Onelle", "Settler"])
    group_up(all)
    # (chosen here, so that the test says something about the resource and not about the default)
    loot_rule(a, 1)

    resource =
      Enum.find_value(1..20, fn _ ->
        ctx |> kill(a, @resource_carrier) |> Enum.find(&(&1.drop.source == :path_resource))
      end)

    assert resource, "no hub resource in 20 kills"
    assert resource.drop.quality < 3
    assert resource.rule == :ffa and resource.can_loot == MapSet.new(all, & &1.guid)
  end

  test "pinatas switched off: the item goes straight to the member whose turn it is", ctx do
    [a | _] = all = members(ctx, ["Onelle", "Twain", "Thrace"])
    group_up(all)
    {:ok, false} = Settings.set_pinatas(false)

    for _ <- 1..4, do: assert(kill(ctx, a) == [])
    wait_until(fn -> length(direct_items()) == 4 end)
    assert [x, y, z, x] = direct_items()
    assert Enum.sort([x, y, z]) == all |> Enum.map(& &1.cid) |> Enum.sort()
  end

  # Who was handed an item without a pinata, the first one first.
  defp direct_items do
    for e <- Enum.reverse(DropLog.recent(50)),
        e.how == :direct,
        Map.get(e, :item_id) not in [nil, 0],
        do: e.character_id
  end
end
