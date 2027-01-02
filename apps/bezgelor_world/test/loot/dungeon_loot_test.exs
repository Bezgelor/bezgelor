defmodule BezgelorWorld.Loot.DungeonLootTest do
  @moduledoc """
  A boss of a veteran dungeon gives each player who took part in its fight one item of the dungeon's own
  (`BezgelorData.DungeonLoot`), for their class and at item level 80, in place of world gear. Through a real zone
  instance and the database.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [alt: 3, player: 2, give: 4]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.{DungeonLoot, ScaledItems}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{Config, Inspect, Profile, Roller, Settings}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, HealThreat, Instance, InstanceSupervisor}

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
  # 300 m off, as at the dungeon's entrance
  @entrance {4425.596, -686.9635, -5246.481}
  # "Generic Taunt": on the target, no damage
  @taunt 36_257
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

  defp join(zone, name, class, position \\ @position),
    do: enter(zone, player(name, level: 50, class: class), class, position)

  defp enter(zone, p, class, position) do
    c = p.character
    conn = connection()

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 50,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      account_id: c.account_id,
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

  # `by` strikes the last blow; of a list the first member does, after a blow of each of the others.
  defp kill(zone, [by | others], creature_id) do
    guid = creature(zone, creature_id)
    for m <- others, do: strike(zone, m, guid)
    slay(zone, by, guid)
  end

  defp kill(zone, by, creature_id), do: kill(zone, [by], creature_id)

  defp strike(zone, m, guid), do: {:ok, :damaged, _} = Instance.damage_creature(zone.key, guid, m.guid, 1)

  # What a heal or a shield of `m` for `other` tells the zone.
  defp helps(zone, m, other), do: :sys.replace_state(zone.pid, &HealThreat.apply(&1, m.guid, other.guid, 50))

  # How many of the dungeon's items lie there for `m`, are in the bags or in the mail.
  defp got(zone, m) do
    length(of(drops(zone), m)) + length(bags(zone, m)) + length(mailed(m))
  end

  # (the character's writer has done what it had to)
  defp mailed(m) do
    :ok = BezgelorDb.WriteBehind.flush(m.cid)
    for mail <- BezgelorDb.Mail.list_all(m.cid), %{item_level: 80} = item <- mail.attachments, do: item
  end

  # A wake at a Holo-Crypt is a change of world into the same instance: the player leaves it, and comes back as another
  # unit (`BezgelorWorld.Zone.ReturningPlayer`).
  defp goes(zone, m), do: {:ok, _entity, _spells} = Instance.transfer_out(zone.key, m.guid, true)

  defp comes_back(zone, m) do
    guid = EntityId.next_player(m.cid)
    on_exit(fn -> EntityId.next_player(m.cid) end)
    assert guid != m.guid
    back = enter(zone, m.player, m.class, @position)
    assert back.guid == guid
    back
  end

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
    ds = kill(zone, [a, b], @stormtalon)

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
    for _ <- 1..12, do: kill(zone, [a, b], @stormtalon)
    ds = drops(zone)

    for m <- [a, b] do
      given = Enum.map(of(ds, m), & &1.drop.item_id)
      assert length(given) == 12
      assert Enum.all?(given, &(&1 in list(zone, @stormtalon, m)))
    end
  end

  # -- who took part -----------------------------------------------------------------

  test "who hit the boss or healed who did gets one; who stood by, near it or at the entrance, gets none" do
    zone = zone(@lair)
    [a, b, healer] = for {n, c} <- [{"Aone", @warrior}, {"Btwo", @stalker}, {"Cthr", @esper}], do: join(zone, n, c)
    near = join(zone, "Dfour", @warrior)
    far = join(zone, "Efive", @esper, @entrance)
    group_up([a, b, healer, near, far], zone)

    boss = creature(zone, @stormtalon)
    strike(zone, b, boss)
    helps(zone, healer, b)
    # (it looked at one who did nothing)
    :sys.replace_state(zone.pid, fn state ->
      now = System.monotonic_time(:millisecond)
      %{state | zone_creatures: Creatures.enter_combat(state.zone_creatures, boss, near.guid, now)}
    end)

    slay(zone, a, boss)
    assert Enum.map([a, b, healer, near, far], &got(zone, &1)) == [1, 1, 1, 0, 0]
  end

  test "who took part and died has theirs at once" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    boss = creature(zone, @stormtalon)
    for m <- [b, a], do: strike(zone, m, boss)
    assert {:ok, :killed} = Instance.death_admin(zone.key, b.guid, :kill)
    ds = slay(zone, a, boss)
    assert [_] = of(ds, a)
    assert of(ds, b) == []
    assert [%{item_level: 80}] = bags(zone, b)
  end

  test "who died and is on the way back when the boss falls has theirs in the mail, once; so has who is gone" do
    zone = zone(@lair)
    # (warriors all: the class of who is away is read from the database, where the fixture's characters are warriors)
    [a, b, gone, idle] = for n <- ~w(Aone Btwo Cthr Dfour), do: join(zone, n, @warrior)
    group_up([a, b, gone, idle], zone)
    boss = creature(zone, @stormtalon)
    # (`a` too: a boss with nobody left to fight gives up, and forgets who fought)
    for m <- [a, b, gone], do: strike(zone, m, boss)
    assert {:ok, :killed} = Instance.death_admin(zone.key, b.guid, :kill)
    for m <- [b, idle], do: goes(zone, m)
    {:ok, _} = Instance.leave(zone.key, gone.guid)
    slay(zone, a, boss)

    for m <- [b, gone] do
      assert [%{item_id: id, item_level: 80}] = mailed(m)
      assert id in list(zone, @stormtalon, m)
    end

    # Back in the dungeon there is no second one, on the ground or in the bags.
    [b, idle] = for m <- [b, idle], do: comes_back(zone, m)
    assert Enum.map([a, b, gone, idle], &got(zone, &1)) == [1, 1, 1, 0]
  end

  test "who died and is back before the boss falls has theirs there, and no mail" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    boss = creature(zone, @stormtalon)
    for m <- [a, b], do: strike(zone, m, boss)
    assert {:ok, :killed} = Instance.death_admin(zone.key, b.guid, :kill)
    goes(zone, b)
    b = comes_back(zone, b)
    slay(zone, a, boss)
    assert mailed(b) == []
    assert Enum.map([a, b], &got(zone, &1)) == [1, 1]
  end

  test "who is away and has left the group has no mail" do
    zone = zone(@lair)
    # (a third, so that the group goes on)
    [a, b, idle] = for n <- ~w(Aone Btwo Cthr), do: join(zone, n, @warrior)
    group_up([a, b, idle], zone)
    boss = creature(zone, @stormtalon)
    for m <- [a, b], do: strike(zone, m, boss)
    goes(zone, b)
    Groups.request(:leave, [b.cid, Groups.group_id(b.cid), false])
    Groups.sync()
    refute b.cid in Groups.members(a.cid)
    slay(zone, a, boss)
    assert Enum.map([a, b], &got(zone, &1)) == [1, 0]
  end

  test "two characters of one account have one between them: the one who was there last" do
    zone = zone(@lair)
    [a, first] = for n <- ~w(Aone Btwo), do: join(zone, n, @warrior)
    second = enter(zone, alt(first.player, "Cthr", level: 50), @warrior, @position)
    group_up([a, first, second], zone)
    boss = creature(zone, @stormtalon)
    for m <- [a, first, second], do: strike(zone, m, boss)
    goes(zone, first)
    slay(zone, a, boss)
    assert Enum.map([a, first, second], &got(zone, &1)) == [1, 0, 1]
  end

  test "a Taunt without damage is a part in the fight" do
    zone = zone(@lair)
    [a, tank] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @warrior)]
    group_up([a, tank], zone)
    boss = creature(zone, @stormtalon)
    strike(zone, a, boss)
    Instance.cast_spell(zone.key, tank.guid, %{spell4_id: @taunt, target_id: boss, client_cast_id: 1})
    assert taunted?(zone, boss, tank, 200), "the Taunt never landed"
    refute CreatureCombat.took_part_with_adds?(Instance.get_creature(zone.key, boss), tank.guid)
    slay(zone, a, boss)
    assert got(zone, tank) == 1
  end

  defp taunted?(_zone, _boss, _m, 0), do: false

  defp taunted?(zone, boss, m, tries) do
    if m.guid in Map.get(Instance.get_creature(zone.key, boss), :taunted_by, []) do
      true
    else
      Process.sleep(10)
      taunted?(zone, boss, m, tries - 1)
    end
  end

  test "who only fought what the boss called took part" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    boss = creature(zone, @stormtalon)
    strike(zone, a, boss)
    add = creature(zone, @snowstalker)
    :ok = Instance.update_creature(zone.key, add, &put_in(&1.spawn_def[:add_of], boss))
    strike(zone, b, add)
    slay(zone, a, boss)
    assert got(zone, b) == 1
  end

  test "so did who only fought a unit that a script counts to the boss's fight" do
    zone = zone(@lair)
    [a, b, c] = for {n, class} <- [{"Aone", @warrior}, {"Btwo", @esper}, {"Cthr", @stalker}], do: join(zone, n, class)
    group_up([a, b, c], zone)
    boss = creature(zone, @stormtalon)
    strike(zone, a, boss)
    [spawned, flagged] = for _ <- 1..2, do: creature(zone, @snowstalker)
    :ok = Instance.update_creature(zone.key, spawned, &put_in(&1.spawn_def[:fight_of], boss))
    :ok = Instance.update_creature(zone.key, flagged, &Map.put(&1, :script_flags, %{fight_of: boss}))
    strike(zone, b, spawned)
    strike(zone, c, flagged)
    slay(zone, a, boss)
    assert Enum.map([a, b, c], &got(zone, &1)) == [1, 1, 1]
  end

  test "a part in a fight the boss won counts no more" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    boss = creature(zone, @stormtalon)
    strike(zone, b, boss)

    :ok =
      Instance.update_creature(zone.key, boss, fn c ->
        c |> CreatureCombat.taunted(b.guid) |> CreatureCombat.stand_down(System.monotonic_time(:millisecond))
      end)

    slay(zone, a, boss)
    assert Enum.map([a, b], &got(zone, &1)) == [1, 0]
  end

  test "so it is in Ultimate Protogames, in the event rooms too" do
    zone = zone(@ultimate, 0)
    [a, healer] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    idle = join(zone, "Cthr", @stalker, @entrance)
    group_up([a, healer, idle], zone)

    for {id, n} <- Enum.with_index([@bev_o_rage, @bubbles], 1) do
      boss = creature(zone, id)
      strike(zone, a, boss)
      helps(zone, healer, a)
      slay(zone, a, boss)
      assert Enum.map([a, healer, idle], &got(zone, &1)) == [n, n, 0], "boss #{id}"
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
    ds = kill(zone, [a, b], @bubbles)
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
