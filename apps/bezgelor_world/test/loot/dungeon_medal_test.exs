defmodule BezgelorWorld.Loot.DungeonMedalTest do
  @moduledoc """
  A finished veteran dungeon gives its group gear of its own for the medal (one, two or three pieces), at item level 80,
  shared by the group's loot rules, in place of an open-world item for each member.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.{DungeonLoot, ExpeditionLoot}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{Roller, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}
  alias BezgelorWorld.Zone.PublicEvents, as: ZoneEvents

  @moduletag :database
  @moduletag :capture_log

  @warrior 1
  @esper 3
  @classes [1, 2, 3, 4, 5, 7]

  # {world, event}
  @lair {382, 145}
  @kel_voreth {1336, 161}
  @skullcano {1263, 148}
  @sanctuary {1271, 166}
  @academy {3173, 667}
  @ultimate {2980, 594}
  @dungeons [@lair, @kel_voreth, @skullcano, @sanctuary, @academy, @ultimate]
  # The Sanctuary's second event, which pays nothing.
  @sanctuary_second {1271, 202}
  # Crimelords of Whitevale
  @adventure {1323, 146}
  @stormtalon 33_406

  @position {4125.596, -686.9635, -5246.481}
  @never 1_000_000_000
  @need_before_greed %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 0}

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    Application.put_env(:bezgelor_world, :public_event_history, false)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :public_event_history)
      Settings.reset()
    end)
  end

  # -- a dungeon in a real zone instance ------------------------------------------------

  defp zone({world_id, event}, difficulty \\ 1) do
    instance = 900_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, instance, %{
        id: world_id,
        name: "DungeonMedal",
        instance: %{kind: :dungeon, difficulty: difficulty, owner: {:solo, 1}}
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance) end)
    %{key: {world_id, instance}, world_id: world_id, instance: instance, pid: pid, event: event}
  end

  defp connection do
    spawn_link(fn ->
      loop = fn loop ->
        receive do
          _ -> loop.(loop)
        end
      end

      loop.(loop)
    end)
  end

  defp join(zone, name, class, position \\ @position) do
    p = player(name, level: 50, class: class)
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
    # (its script may have placed them elsewhere)
    place(zone, entity.guid, position)
    %{guid: entity.guid, cid: c.id, conn: conn, name: c.name, class: class}
  end

  defp place(zone, guid, position) do
    :sys.replace_state(zone.pid, fn state ->
      put_in(state.entities[guid].position, position)
    end)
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
    Groups.request(:set_loot_rules, [leader.cid, group_id, @need_before_greed])
    Groups.sync()

    on_exit(fn ->
      for m <- members, do: Groups.request(:leave, [m.cid, group_id, true])
      Groups.sync()
      for m <- members, do: Groups.player_offline(m.cid)
    end)
  end

  # Ends the dungeon's event with this medal: whatever points the group has made, they reach it and not the next.
  defp finish(zone, medal, how \\ :success) do
    Instance.activity(zone.key, {:start, zone.event, :gm})
    await_members(zone, map_size(:sys.get_state(zone.pid).player_info))

    :sys.replace_state(zone.pid, fn state ->
      thresholds = for tier <- 1..3, do: if(tier <= medal, do: 0, else: @never)
      put_in(state.public_events.events[zone.event].thresholds, thresholds)
    end)

    assert :ok = Instance.activity(zone.key, {:stop, zone.event, how})
    drops(zone)
  end

  # Players who have just entered join the event on the zone's next look.
  defp await_members(zone, n, tries \\ 100) do
    %{running: running} = Instance.activity(zone.key, :public_events)
    %{members_list: members} = Enum.find(running, &(&1.id == zone.event))

    cond do
      length(members) == n ->
        :ok

      tries > 0 ->
        Process.sleep(50)
        await_members(zone, n, tries - 1)

      true ->
        flunk("#{length(members)} of #{n} players in event #{zone.event}")
    end
  end

  # The gear that dropped for the medal, and what else did.
  defp drops(zone), do: Enum.filter(all(zone), &is_map_key(&1.drop, :attrs))
  defp unlocks(zone), do: Enum.reject(all(zone), &is_map_key(&1.drop, :attrs))

  defp all(zone),
    do:
      zone.pid
      |> Instance.loot_list()
      |> Map.fetch!(:drops)
      |> Enum.filter(&(&1.drop.source == :medal))

  defp ids(items), do: Enum.map(items, & &1.id)
  defp item_ids(drops), do: Enum.map(drops, & &1.drop.item_id)

  defp boss_dies(zone, by, creature_id, position) do
    {:ok, guid} = Instance.spawn_creature(zone.key, 1, position)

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

    {:ok, :killed, _} = Instance.damage_creature(zone.key, guid, by.guid, 100)
    guid
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # -- how many --------------------------------------------------------------------------

  test "no medal gives nothing, bronze one piece, silver two, gold three, in every dungeon" do
    for {world, _} = dungeon <- @dungeons, medal <- 0..3 do
      zone = zone(dungeon)
      join(zone, "Aone#{world}x#{medal}", @warrior)
      gear = finish(zone, medal)
      assert length(gear) == medal, "world #{world}, medal #{medal}"

      for %{drop: drop} <- gear do
        assert drop.item_id in ids(DungeonLoot.items(world))
        assert %{count: 1, attrs: %{item_level: 80, prime_tier: 0}} = drop
      end
    end
  end

  test "a lost dungeon gives nothing" do
    zone = zone(@lair)
    join(zone, "Aone", @warrior)
    assert finish(zone, 3, :failure) == []
  end

  test "the Sanctuary's second event gives nothing" do
    zone = zone(@sanctuary_second)
    join(zone, "Aone", @warrior)
    assert finish(zone, 3) == []
  end

  test "Ultimate Protogames gives it whatever difficulty the server says; a normal dungeon does not" do
    zone = zone(@ultimate, 0)
    join(zone, "Aone", @warrior)
    assert length(finish(zone, 2)) == 2

    zone = zone(@lair, 0)
    join(zone, "Btwo", @warrior)
    assert finish(zone, 3) == []
  end

  # -- the group -------------------------------------------------------------------------

  test "the group gets the pieces once and rolls for each; the winner has it at item level 80" do
    zone = zone(@lair)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    gear = finish(zone, 3)
    assert length(gear) == 3

    for drop <- gear do
      assert drop.state == :rolling
      assert Enum.sort(drop.members) == Enum.sort([a.guid, b.guid])
      Instance.loot(zone.key, a.guid, {:roll, drop.id, :pass})
      Instance.loot(zone.key, b.guid, {:roll, drop.id, :greed})
    end

    assert drops(zone) == []
    won = ids(DungeonLoot.items(zone.world_id))

    in_bags = fn m ->
      m.cid |> DbInventory.get_items(:bag) |> Enum.filter(&(&1.item_id in won))
    end

    assert in_bags.(a) == []
    assert Enum.sort(Enum.map(in_bags.(b), & &1.item_id)) == Enum.sort(item_ids(gear))
    assert Enum.all?(in_bags.(b), &(&1.item_level == 80))
  end

  test "players in no group do not each get it" do
    zone = zone(@lair)
    for name <- ["Aone", "Btwo"], do: join(zone, name, @warrior)
    assert length(finish(zone, 3)) == 3
  end

  test "who is too far away to roll does not count for what drops" do
    zone = zone(@lair)
    {x, y, z} = @position
    # The far one would be the first of the group.
    far = join(zone, "Aone", @esper, {x + 5_000.0, y, z})
    [near, other] = [join(zone, "Btwo", @warrior), join(zone, "Cthree", @warrior)]
    group_up([far, near, other], zone)
    boss_dies(zone, near, @stormtalon, @position)
    usable = ids(DungeonLoot.whole_for(zone.world_id, {@warrior, 167}))

    for _ <- 1..10 do
      for drop <- finish(zone, 3) do
        assert drop.drop.item_id in usable
        refute far.guid in drop.members
      end
    end

    assert length(drops(zone)) == 30
  end

  # -- gold --------------------------------------------------------------------------------

  # The patch notes of 10 September 2014; the first two are in recordings too.
  test "gold gives the group one AMP power or ability tier point as well, in the four dungeons that have one" do
    for {{world, _} = dungeon, item} <- [
          {@lair, 49_974},
          {@kel_voreth, 49_975},
          {@skullcano, 49_976},
          {@sanctuary, 49_977},
          {@academy, nil},
          {@ultimate, nil}
        ],
        medal <- 0..3 do
      zone = zone(dungeon)
      [a, b] = for name <- ["Aone", "Btwo"], do: join(zone, "#{name}#{world}x#{medal}", @warrior)
      group_up([a, b], zone)
      finish(zone, medal)
      wanted = if medal == 3 and item, do: [item], else: []
      assert item_ids(unlocks(zone)) == wanted, "world #{world}, medal #{medal}"

      for unlock <- unlocks(zone) do
        assert %{state: :rolling, drop: %{count: 1, quality: 5}} = unlock
        assert Enum.sort(unlock.members) == Enum.sort([a.guid, b.guid])
      end
    end
  end

  # -- where -----------------------------------------------------------------------------

  test "it lies where the last boss died, or beside a player when that is far away" do
    {x, y, z} = @position
    body = {x + 40.0, y, z}

    for {away, at_body?} <- [{0.0, true}, {5_000.0, false}] do
      zone = zone(@lair)
      a = join(zone, "Aone#{trunc(away)}", @warrior)
      boss = boss_dies(zone, a, @stormtalon, body)
      here = {x - away, y, z}
      place(zone, a.guid, here)
      assert [drop] = finish(zone, 1)
      assert flat(drop.position, if(at_body?, do: body, else: here)) < 15.0
      assert drop.owner == if(at_body?, do: boss, else: a.guid)
    end
  end

  test "without any boss killed it lies beside a player" do
    zone = zone(@ultimate)
    a = join(zone, "Aone", @warrior)
    assert [drop] = finish(zone, 1)
    assert flat(drop.position, @position) < 15.0
    assert drop.owner == a.guid
  end

  # -- the draw --------------------------------------------------------------------------

  # A random source that gives `draws` in turn, over and over.
  defp turns(draws) do
    n = :counters.new(1, [])

    fn ->
      i = :counters.get(n, 1)
      :counters.add(n, 1, 1)
      Enum.at(draws, rem(i, length(draws)))
    end
  end

  test "each player who can roll is drawn as often, and each item their class can equip is as likely" do
    {world, _} = @lair
    looters = [@warrior, @esper]

    for {class, i} <- Enum.with_index(looters) do
      usable = ids(DungeonLoot.whole_for(world, class))
      n = length(usable)

      got =
        for k <- 0..(n - 1) do
          assert [%{item_id: id}] =
                   Roller.medal(world, 1, looters, turns([(i + 0.5) / 2, (k + 0.5) / n]))

          id
        end

      assert got == usable
    end
  end

  test "every class can equip what is drawn for it, in every dungeon" do
    for {world, _} <- @dungeons, class <- @classes, r <- [0.0, 0.5, 0.9999999999999999] do
      by_id = Map.new(DungeonLoot.items(world), &{&1.id, &1})
      assert [_, _] = gear = Roller.medal(world, 2, [class], fn -> r end)
      for %{item_id: id} <- gear, do: assert(ExpeditionLoot.equips?(by_id[id], class))
    end
  end

  test "a quarter of the pieces are purple, at the same item level, and none is orange" do
    {world, _} = @lair

    qualities =
      for step <- 0..99 do
        # The draws: the item (there is one player only), then its quality.
        assert [%{quality: quality, attrs: attrs}] =
                 Roller.medal(world, 1, [@warrior], turns([0.0, step / 100]))

        assert %{item_level: 80, prime_tier: 0, item_quality: ^quality} = attrs
        quality
      end

    assert Enum.frequencies(qualities) == %{4 => 75, 5 => 25}
  end

  # As in https://youtu.be/sce6ZV82HG8?t=1201 (Polygrip of the Overseer).
  test "the same item can come twice" do
    {world, _} = @lair
    assert [%{item_id: id}, %{item_id: id}] = Roller.medal(world, 2, [@warrior], fn -> 0.0 end)
  end

  test "nobody with a class to roll: nothing" do
    {world, _} = @lair
    assert Roller.medal(world, 3, [], fn -> 0.0 end) == []
    assert Roller.medal(world, 3, [nil], fn -> 0.0 end) == []
  end

  # The recordings: docs/dungeons/veteran-boss-loot.md, "The medal".
  test "what the group rolled for in the recordings is in the dungeon's list" do
    for {world, seen} <- [
          {382, [91_781, 91_517, 91_780, 91_428, 91_793]},
          {1336, [91_825, 91_920, 91_449, 91_792, 91_744]},
          {1263, [91_822, 91_800]},
          {3522, [91_944, 91_950, 91_941]}
        ] do
      assert seen -- ids(DungeonLoot.items(world)) == [], "world #{world}"
    end
  end

  # -- what each member is paid -----------------------------------------------------------

  # The gear among what the end of the event pays one member, by the zone's own functions.
  defp paid_gear({world_id, event}, kind, difficulty) do
    guid = 0x2000_0001
    me = self()

    effect = fn state, effect ->
      send(me, {:effect, effect})
      state
    end

    state = %{
      zone_id: world_id,
      instance_id: 1,
      zone_data: %{instance: %{kind: kind, difficulty: difficulty, prime_level: 0}},
      zone_creatures: %BezgelorWorld.Zone.Creatures{world_id: world_id},
      spatial_grid: nil,
      player_challenges: %{},
      player_info: %{
        guid => %{
          character_id: nil,
          connection: self(),
          character: %{id: guid, class: @warrior, faction_id: 166}
        }
      },
      entities: %{
        guid => %Entity{
          guid: guid,
          type: :player,
          name: "Finisher",
          level: 50,
          position: @position,
          health: 600
        }
      }
    }

    {state, :ok} = ZoneEvents.start(ZoneEvents.zone_loaded(state), event, :script, effect)
    state = put_in(state.public_events.events[event].thresholds, [0, 0, 0])
    ZoneEvents.stop(state, event, :success, effect)
    actions = paid(guid)
    assert Enum.any?(actions, &match?({:xp, _, _}, &1))
    assert Enum.any?(actions, &match?({:currency, _, _}, &1))
    for {:item, id, 1} <- actions, BezgelorData.Loot.gear_item(id), do: id
  end

  defp paid(guid) do
    receive do
      {:effect, {:reward, ^guid, actions}} -> actions
      {:effect, _} -> paid(guid)
    after
      0 -> flunk("no reward")
    end
  end

  test "on gold a member has no open-world item from a veteran dungeon, and still has one from a normal one" do
    for {world, _} = dungeon <- @dungeons,
        do: assert(paid_gear(dungeon, :dungeon, 1) == [], "world #{world}")

    assert paid_gear(@ultimate, :dungeon, 0) == []
    assert [_] = paid_gear(@lair, :dungeon, 0)
    # A veteran adventure is as before too.
    assert [_] = paid_gear(@adventure, :adventure, 1)
  end
end
