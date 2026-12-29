defmodule BezgelorWorld.Loot.DungeonLootTest do
  @moduledoc """
  A boss of a veteran dungeon gives each player one item of the dungeon's own (`BezgelorData.DungeonLoot`), for their
  class and at item level 80, in place of world gear. Through a real zone instance and the database.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2, give: 4]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.{DungeonLoot, ScaledItems}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{Config, Inspect, Profile, Roller, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database
  @moduletag :capture_log

  @warrior 1
  @esper 3
  @stalker 5
  @classes [1, 2, 3, 4, 5, 7]

  @lair 382
  # Stormtalon, veteran and normal
  @stormtalon 33_406
  @normal_stormtalon 17_163
  @ultimate 2980
  @bev_o_rage 61_463
  @bubbles 62_010
  @coldblood 3522
  @sisters [75_472, 75_473, 75_474]
  # Famished Boreal Snowstalker
  @snowstalker 11_441

  @position {4125.596, -686.9635, -5246.481}
  @free_for_all %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0}

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()

    # Every kill that can gives world gear, materials and a sign.
    tier = %{
      junk: 1.0,
      junk_max: 1,
      material: 1.0,
      material_max: 1,
      sign: 1.0,
      gear: [{3, 1.0}],
      gear_rolls: 1,
      gear_guaranteed: 0
    }

    tiers = Map.new(Config.defaults().tiers, fn {name, _} -> {name, tier} end)
    Application.put_env(:bezgelor_world, :loot, %{decor: 0.0, tiers: tiers})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
    end)
  end

  # -- a zone of the dungeon's world, without its script and spawns ------------------

  defp zone(world_id, difficulty \\ 1) do
    instance = 900_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, instance, %{
        id: world_id,
        name: "DungeonLoot",
        instance: %{kind: :dungeon, difficulty: difficulty, owner: {:solo, 1}}
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance) end)
    %{key: {world_id, instance}, world_id: world_id, instance: instance, pid: pid}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(test, {:sent, self(), opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp join(zone, name, class) do
    p = player(name, level: 50, class: class)
    c = p.character
    conn = connection()

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 50,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: class,
      sex: 0,
      race: 1,
      level: 50,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: zone.world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone.key, entity, character, conn)
    %{player: p, guid: entity.guid, cid: c.id, conn: conn, name: c.name, class: class}
  end

  defp group_up([leader | others] = members, zone) do
    for m <- members do
      Groups.player_online(m.cid, %{
        name: m.name,
        faction: 167,
        race: 1,
        class: m.class,
        sex: 0,
        level: 50,
        path: 0,
        guid: m.guid,
        connection: m.conn,
        world_id: zone.world_id,
        world_zone_id: 0,
        instance_id: zone.instance,
        position: @position,
        health: 600,
        health_max: 600
      })
    end

    for m <- others do
      Groups.request(:invite, [leader.cid, m.name, System.monotonic_time(:millisecond)])
      Groups.sync()
      Groups.request(:invite_response, [m.cid, Groups.group_id(leader.cid), true])
      Groups.sync()
    end

    group_id = Groups.group_id(leader.cid)
    assert Enum.sort(Groups.members(leader.cid)) == Enum.sort(Enum.map(members, & &1.cid))
    Groups.request(:set_loot_rules, [leader.cid, group_id, @free_for_all])
    Groups.sync()

    on_exit(fn ->
      for m <- members, do: Groups.request(:leave, [m.cid, group_id, true])
      Groups.sync()
      for m <- members, do: Groups.player_offline(m.cid)
    end)
  end

  defp creature(zone, creature_id) do
    {:ok, guid} = Instance.spawn_creature(zone.key, 1, @position)

    :ok =
      Instance.update_creature(zone.key, guid, fn c ->
        entity =
          %{
            c.entity
            | creature_id: creature_id,
              health: 30,
              max_health: 30,
              level: 50,
              faction: 1208
          }
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1208, faction2: 1208, entity_type: 0})
      end)

    guid
  end

  defp slay(zone, by, guid) do
    {:ok, :killed, _} = Instance.damage_creature(zone.key, guid, by.guid, 100)
    drops(zone)
  end

  defp kill(zone, by, creature_id), do: slay(zone, by, creature(zone, creature_id))
  defp drops(zone), do: Instance.loot_list(zone.pid).drops
  defp own(drops), do: Enum.filter(drops, &(&1.drop.source == :personal))
  defp of(drops, m), do: Enum.filter(own(drops), &(MapSet.to_list(&1.can_loot) == [m.guid]))
  defp sources(drops), do: drops |> Enum.map(& &1.drop.source) |> Enum.uniq()

  defp list(zone, boss, m),
    do: zone.world_id |> DungeonLoot.items_for(boss, m.class) |> Enum.map(& &1.id)

  # The dungeon's items in the player's bags.
  defp bags(zone, m) do
    ids = Enum.map(DungeonLoot.items(zone.world_id), & &1.id)
    m.cid |> DbInventory.get_items(:bag) |> Enum.filter(&(&1.item_id in ids))
  end

  # -- the kill ----------------------------------------------------------------------

  test "each player gets one item for their own class, at item level 80, and no world gear drops" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    ds = kill(zone, a, @stormtalon)

    for m <- [a, b] do
      assert [%{drop: drop}] = of(ds, m)
      assert drop.item_id in list(zone, @stormtalon, m)
      assert %{count: 1, attrs: %{item_level: 80, prime_tier: 0}} = drop
    end

    assert length(own(ds)) == 2
    refute :gear in sources(ds)
    # What the group shares stays.
    assert :credits in sources(ds)
    assert :sign in sources(ds)
  end

  # Half of the warrior's items fit the esper too: one kill could not tell whose class was asked for.
  test "it is for the class of the player who gets it, kill after kill" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    for _ <- 1..12, do: kill(zone, a, @stormtalon)
    ds = drops(zone)

    for m <- [a, b] do
      given = Enum.map(of(ds, m), & &1.drop.item_id)
      assert length(given) == 12
      assert Enum.all?(given, &(&1 in list(zone, @stormtalon, m)))
    end
  end

  test "the bags keep the item's level, and the loot messages tell it" do
    zone = zone(@lair)
    a = join(zone, "Aone", @warrior)
    assert [mine] = own(kill(zone, a, @stormtalon))
    packed = ScaledItems.pack(mine.drop.attrs)

    Instance.loot(zone.key, a.guid, {:loot_item, mine.id})
    assert own(drops(zone)) == []
    assert [row] = bags(zone, a)
    assert row.item_id == mine.drop.item_id
    assert Map.take(row, ScaledItems.fields()) == mine.drop.attrs

    conn = a.conn
    assert_receive {:sent, ^conn, :server_loot_grant, data}, 5_000
    assert :binary.match(shifts(data), <<packed::little-32>>) != :nomatch
  end

  # The message is packed by bits: every alignment of it, one after the other.
  defp shifts(data) do
    n = :binary.decode_unsigned(data, :little)
    size = byte_size(data)
    for s <- 0..7, into: <<>>, do: <<Bitwise.bsr(n, s)::little-unit(8)-size(size)>>
  end

  test "with full bags the mail keeps its level" do
    zone = zone(@lair)
    a = join(zone, "Aone", @warrior)
    for _ <- 1..16, do: give(a.player, 1, 1, 1)
    assert [mine] = own(kill(zone, a, @stormtalon))
    Instance.loot(zone.key, a.guid, {:loot_item, mine.id})
    assert own(drops(zone)) == []
    assert bags(zone, a) == []

    assert [attached] =
             for(mail <- BezgelorDb.Mail.list_all(a.cid), att <- mail.attachments, do: att)

    assert attached.item_id == mine.drop.item_id
    assert Map.take(attached, ScaledItems.fields()) == mine.drop.attrs
  end

  test "with pinatas off it is in the bags at once, with its level" do
    zone = zone(@lair)
    a = join(zone, "Aone", @warrior)
    {:ok, false} = Settings.set_pinatas(false, nil)
    assert kill(zone, a, @stormtalon) == []
    assert [%{item_level: 80}] = bags(zone, a)
  end

  test "the normal dungeon's bosses and other creatures give world gear, as before" do
    zone = zone(@lair, 0)
    a = join(zone, "Aone", @warrior)

    for id <- [@normal_stormtalon, @snowstalker] do
      before = Enum.map(drops(zone), & &1.id)
      ds = Enum.reject(kill(zone, a, id), &(&1.id in before))
      assert own(ds) == [], "creature #{id}"
      assert :gear in sources(ds), "creature #{id}"
    end
  end

  test "a veteran boss killed in another world gives none of its own" do
    zone = zone(999_000 + System.unique_integer([:positive]))
    a = join(zone, "Aone", @warrior)
    ds = kill(zone, a, @stormtalon)
    assert own(ds) == []
    assert :gear in sources(ds)
  end

  # -- Ultimate Protogames -------------------------------------------------------------

  test "Ultimate Protogames gives them whatever difficulty the server says" do
    for difficulty <- [0, 1] do
      zone = zone(@ultimate, difficulty)
      a = join(zone, "Aone#{difficulty}", @stalker)
      ds = kill(zone, a, @bev_o_rage)
      assert [%{drop: %{item_id: id}}] = own(ds)
      assert id in list(zone, @bev_o_rage, a)
      refute :gear in sources(ds)
      # On the ground: its room gives the time to pick it up.
      assert bags(zone, a) == []
    end
  end

  test "in its event rooms the item is in the bags at once, or in the mail; the shared loot is not" do
    zone = zone(@ultimate, 0)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    for _ <- 1..16, do: give(b.player, 1, 1, 1)
    ds = kill(zone, a, @bubbles)
    assert own(ds) == []
    assert :credits in sources(ds)
    assert [%{item_level: 80, item_id: id}] = bags(zone, a)
    assert id in list(zone, @bubbles, a)
    assert [%{attachments: [%{item_level: 80}]}] = BezgelorDb.Mail.list_all(b.cid)
  end

  # -- Coldblood Citadel's sisters -------------------------------------------------------

  test "bosses fought together pay once, with the last of them" do
    zone = zone(@coldblood)
    a = join(zone, "Aone", @warrior)
    [first, second, last] = Enum.map(@sisters, &creature(zone, &1))

    for guid <- [first, second] do
      ds = slay(zone, a, guid)
      assert own(ds) == []
      refute :gear in sources(ds)
    end

    assert [%{drop: %{item_id: id}}] = own(slay(zone, a, last))
    assert id in list(zone, hd(@sisters), a)

    # And no more, should one come back.
    assert length(own(kill(zone, a, hd(@sisters)))) == 1
  end

  # -- the draw ------------------------------------------------------------------------

  defp profile(world, id) do
    %{Profile.for_creature(id, 50, Config.get()) | dungeon: world}
  end

  test "every boss of every dungeon can be looted and gives every class one item it can equip" do
    for world <- DungeonLoot.worlds(), boss <- DungeonLoot.bosses(world) do
      profile = profile(world, boss)
      assert Profile.lootable?(profile), "boss #{boss}"

      for class <- @classes, r <- [0.0, 0.5, 0.9999999999999999] do
        assert [%{item_id: id, count: 1, attrs: %{item_level: 80}}] =
                 Roller.own(profile, class, fn -> r end)

        assert id in Enum.map(DungeonLoot.items_for(world, boss, class), & &1.id)
      end
    end
  end

  test "a quarter of the copies are purple, at the same item level, and none is orange" do
    copies =
      for step <- 0..99 do
        # The first draw picks the item, the second its quality.
        draws = :counters.new(1, [])

        rand = fn ->
          :counters.add(draws, 1, 1)
          if :counters.get(draws, 1) == 1, do: 0.0, else: step / 100
        end

        [%{quality: quality, attrs: attrs}] =
          Roller.own(profile(@lair, @stormtalon), @warrior, rand)

        assert %{item_level: 80, prime_tier: 0, item_quality: ^quality} = attrs
        quality
      end

    assert Enum.frequencies(copies) == %{4 => 75, 5 => 25}
  end

  test "each item of the class's share is as likely" do
    ids = Enum.map(DungeonLoot.items_for(@lair, @stormtalon, @warrior), & &1.id)
    n = length(ids)

    got =
      for i <- 0..(n - 1) do
        [%{item_id: id}] =
          Roller.own(profile(@lair, @stormtalon), @warrior, fn -> (i + 0.5) / n end)

        id
      end

    assert got == ids
  end

  test "a player without a class gets none, nor does anyone from a creature that is no such boss" do
    assert Roller.own(profile(@lair, @stormtalon), nil, fn -> 0.0 end) == []
    assert Roller.own(profile(nil, @stormtalon), @warrior, fn -> 0.0 end) == []
    # The Grimvoid Brawler
    assert Roller.own(profile(@ultimate, 61_822), @warrior, fn -> 0.0 end) == []
  end

  test "the portal's drop simulator shows no world gear for such a boss, and does for the normal one" do
    assert {:ok, %{by_source: %{gear: +0.0}}} = Inspect.simulate(@stormtalon, 50, 50, seed: 1)

    assert {:ok, %{by_source: %{gear: gear}}} =
             Inspect.simulate(@normal_stormtalon, 50, 50, seed: 1)

    assert gear > 0
    assert {:ok, %{gear: gear}} = Inspect.creature_table(@stormtalon, 50)
    assert Enum.all?(gear, fn {_quality, %{count: n}} -> n == 0 end)
  end
end
