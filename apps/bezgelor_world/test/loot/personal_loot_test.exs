defmodule BezgelorWorld.Loot.PersonalLootTest do
  @moduledoc """
  Personal loot through a real zone instance and the database: a kill gives each player of the looting party items of
  their own (`Loot.Config`, `personal`), which the whole party sees and only their owner can take. No creature has any
  by default. Also who of a group shares the loot of a kill in an instance (GitHub #4003, #4084).
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2, give: 4]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{Config, DropLog, Settings}
  alias BezgelorWorld.Trade.{GroupWindow, Rules}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  # Famished Boreal Snowstalker (soft kill) and Stormtalon (group Prime: hard tag).
  @snowstalker 11_441
  @stormtalon 17_163
  @position {4125.596, -686.9635, -5246.481}
  @dungeon %{kind: :dungeon, difficulty: 0, owner: {:solo, 1}}

  @free_for_all %{loot_rule: 0, loot_rule_threshold: 0, loot_threshold: 3, harvest_rule: 0}
  @round_robin %{loot_rule: 1, loot_rule_threshold: 1, loot_threshold: 3, harvest_rule: 0}
  @need_before_greed %{loot_rule: 2, loot_rule_threshold: 2, loot_threshold: 1, harvest_rule: 0}
  @master %{loot_rule: 3, loot_rule_threshold: 3, loot_threshold: 1, harvest_rule: 0}

  @checked ~w(server_loot_notify server_loot_grant server_loot_notification server_loot_remove)a

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    DropLog.clear()

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
    end)

    # A piece that binds on pickup, does not stack and no quest wants: what a group could trade after looting it.
    item =
      Enum.find(Store.list(:items), fn i ->
        Rules.bind_on_pickup?(i) and (Map.get(i, :max_stack_count) || 1) <= 1 and
          Map.get(i, :quality_id) == 4 and
          not Rules.quest_item?(i.id)
      end)

    {:ok, item: item.id}
  end

  # -- helpers ------------------------------------------------------------------

  # Shared loot is credits and one green piece; `personal` is what each player gets of their own.
  defp loot_config(personal, more \\ %{}) do
    tier = %{
      junk: 0.0,
      material: 0.0,
      sign: 0.0,
      gear: [{3, 1.0}],
      gear_rolls: 1,
      gear_guaranteed: 0
    }

    base = %{decor: 0.0, tiers: %{standard: tier, group_boss: tier}}
    base = if personal, do: Map.put(base, :personal, personal), else: base
    Application.put_env(:bezgelor_world, :loot, Map.merge(base, more))
  end

  defp zone(data \\ %{instance: @dungeon}) do
    world_id = 970_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(
        world_id,
        1,
        Map.merge(%{id: world_id, name: "PersonalLoot"}, data)
      )

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    %{key: {world_id, 1}, world_id: world_id, pid: pid}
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

  defp join(zone, tag, p \\ nil) do
    p = p || player("Loot#{tag}", level: 10)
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

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      sex: 0,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: zone.world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone.key, entity, character, conn)
    %{player: p, guid: entity.guid, cid: c.id, conn: conn, tag: tag, name: c.name}
  end

  defp group_up([leader | others] = members, rules) do
    for m <- members do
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

    for m <- others do
      Groups.request(:invite, [leader.cid, m.name, System.monotonic_time(:millisecond)])
      Groups.sync()
      Groups.request(:invite_response, [m.cid, Groups.group_id(leader.cid), true])
      Groups.sync()
    end

    group_id = Groups.group_id(leader.cid)
    assert Enum.sort(Groups.members(leader.cid)) == Enum.sort(Enum.map(members, & &1.cid))
    Groups.request(:set_loot_rules, [leader.cid, group_id, rules])
    Groups.sync()

    on_exit(fn ->
      for m <- members, do: Groups.request(:leave, [m.cid, group_id, true])
      Groups.sync()
      for m <- members, do: Groups.player_offline(m.cid)
    end)

    group_id
  end

  defp creature(zone, creature_id) do
    {:ok, guid} = CreatureManager.spawn_creature(1, @position, zone.world_id)

    :ok =
      Instance.update_creature(zone.key, guid, fn c ->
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

    guid
  end

  defp kill(zone, by, creature_id \\ @snowstalker) do
    {:ok, :killed, _} =
      CreatureManager.damage_creature(zone.world_id, creature(zone, creature_id), by.guid, 100)

    drops(zone)
  end

  defp drops(zone), do: Instance.loot_list(zone.pid).drops
  defp personal(drops), do: Enum.filter(drops, &(&1.drop.source == :personal))
  defp shared(drops), do: Enum.reject(drops, &(&1.drop.source == :personal))
  defp of(drops, m), do: Enum.filter(personal(drops), &(MapSet.to_list(&1.can_loot) == [m.guid]))
  defp there?(zone, drop), do: Enum.any?(drops(zone), &(&1.id == drop.id))
  defp has(m, item), do: m.cid |> DbInventory.get_items(:bag) |> Enum.count(&(&1.item_id == item))

  defp mailed?(m, item),
    do:
      Enum.any?(BezgelorDb.Mail.list_all(m.cid), fn mail ->
        Enum.any?(mail.attachments, &(&1.item_id == item))
      end)

  defp change(zone, m, fields),
    do:
      :sys.replace_state(zone.pid, fn s ->
        update_in(s.entities[m.guid], &Map.merge(&1, Map.new(fields)))
      end)

  defp away(metres) do
    {x, y, z} = @position
    {x + metres, y, z}
  end

  defp take(zone, m, drop) do
    Instance.loot(zone.key, m.guid, {:loot_item, drop.id})
    drops(zone)
  end

  defp packet(m, opcode, id \\ nil) do
    tag = m.tag

    data =
      if id do
        assert_receive {:sent, ^tag, ^opcode, <<^id::little-32, _::binary>> = data}, 5_000
        data
      else
        assert_receive {:sent, ^tag, ^opcode, data}, 5_000
        data
      end

    if ClientOracle.available?() and opcode in @checked,
      do: assert(:ok = ClientOracle.accepts?(opcode, data))

    data
  end

  defp refute_packet(m, opcode, id) do
    tag = m.tag
    refute_receive {:sent, ^tag, ^opcode, <<^id::little-32, _::binary>>}, 200
  end

  # -- nothing changes without a list ---------------------------------------------

  test "no creature has personal loot by default, and its loot is what it was" do
    assert Config.defaults().personal == %{}

    loot_config(nil)
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    ds = kill(zone, a)
    assert Enum.sort(Enum.map(ds, & &1.drop.source)) == [:credits, :gear]
    assert Enum.all?(ds, &(&1.members == Enum.sort([a.guid, b.guid])))
  end

  test "another creature's list gives nothing", %{item: item} do
    loot_config(%{@stormtalon => [item]})
    zone = zone()
    a = join(zone, :a)
    assert personal(kill(zone, a)) == []
  end

  test "an item that does not exist is not dropped", %{item: item} do
    loot_config(%{@snowstalker => [999_999_999, item]})
    zone = zone()
    a = join(zone, :a)
    assert [%{drop: %{item_id: ^item}}] = personal(kill(zone, a))
  end

  # -- who gets it, and whose it is -------------------------------------------------

  test "each member gets their own beside the shared loot; both see it, only the owner takes it",
       %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    ds = kill(zone, a)
    assert Enum.sort(Enum.map(shared(ds), & &1.drop.source)) == [:credits, :gear]
    assert [mine] = of(ds, a)
    assert [theirs] = of(ds, b)
    assert length(personal(ds)) == 2

    # Both are on the ground for both.
    for m <- [a, b], d <- [mine, theirs], do: packet(m, :server_entity_create, d.id)

    for request <- [
          {:loot_item, mine.id},
          :vacuum,
          {:roll, mine.id, :need},
          {:assign, mine.id, b.cid}
        ],
        do: Instance.loot(zone.key, b.guid, request)

    assert there?(zone, mine)
    # (the vacuum took their own)
    refute there?(zone, theirs)
    assert has(b, item) == 1
    assert has(a, item) == 0

    take(zone, a, mine)
    refute there?(zone, mine)
    assert has(a, item) == 1
    assert has(b, item) == 1

    # Each is told what the other took: the client's "X looted Y" window.
    packet(b, :server_loot_notification, mine.id)
    packet(a, :server_loot_notification, theirs.id)
  end

  for {name, rules} <- [
        {"round robin", Macro.escape(@round_robin)},
        {"need before greed", Macro.escape(@need_before_greed)},
        {"master loot", Macro.escape(@master)}
      ] do
    test "#{name} does not apply to it, and does not count it", %{item: item} do
      loot_config(%{@snowstalker => [item]})
      zone = zone()
      [a, b] = [join(zone, :a), join(zone, :b)]
      group_id = group_up([a, b], unquote(rules))
      ds = kill(zone, a)

      assert Enum.all?(
               personal(ds),
               &(&1.state == :open and &1.ffa_at == nil and &1.master == nil)
             )

      assert [mine] = of(ds, a)
      take(zone, a, mine)
      assert has(a, item) == 1

      # One turn for the one shared piece that takes turns, or none.
      turns = if unquote(name) == "round robin", do: 1, else: 0
      assert :sys.get_state(zone.pid).loot.round_robin[group_id] == turns
    end
  end

  test "a boss the group tagged gives every member theirs, and a player outside the group none",
       %{item: item} do
    loot_config(%{@stormtalon => [item]})
    zone = zone()
    [a, b, stranger] = [join(zone, :a), join(zone, :b), join(zone, :stranger)]
    group_up([a, b], @free_for_all)
    boss = creature(zone, @stormtalon)
    {:ok, :damaged, _} = CreatureManager.damage_creature(zone.world_id, boss, a.guid, 1)
    {:ok, :killed, _} = CreatureManager.damage_creature(zone.world_id, boss, stranger.guid, 100)
    ds = drops(zone)
    assert length(of(ds, a)) == 1
    assert length(of(ds, b)) == 1
    assert of(ds, stranger) == []
    refute Enum.any?(ds, &(stranger.guid in &1.members))
  end

  test "in an instance a dead member and one far off get theirs, straight in their bags", %{
    item: item
  } do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, dead, far] = [join(zone, :a), join(zone, :dead), join(zone, :far)]
    group_up([a, dead, far], @free_for_all)
    change(zone, dead, health: 0)
    change(zone, far, position: away(150))
    ds = kill(zone, a)
    assert [mine] = personal(ds)
    assert MapSet.to_list(mine.can_loot) == [a.guid]
    assert has(dead, item) == 1
    assert has(far, item) == 1
    assert has(a, item) == 0
    # The shared loot is for the dead member too, not for one who was nowhere near the fight.
    assert Enum.all?(shared(ds), &(&1.members == Enum.sort([a.guid, dead.guid])))
  end

  test "outside an instance a dead member and one far off get none", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone(%{})
    [a, dead, far] = [join(zone, :a), join(zone, :dead), join(zone, :far)]
    group_up([a, dead, far], @free_for_all)
    change(zone, dead, health: 0)
    change(zone, far, position: away(150))
    assert [mine] = personal(kill(zone, a))
    assert mine.members == [a.guid]
    assert has(dead, item) == 0
    assert has(far, item) == 0
  end

  # -- the shared loot of a fight a member fell in (GitHub #4003, #4084) ---------------

  test "a member who died in the fight rolls on its loot and wins it" do
    loot_config(nil)
    zone = zone()
    [a, dead] = [join(zone, :a), join(zone, :dead)]
    group_up([a, dead], @need_before_greed)
    foe = creature(zone, @snowstalker)
    {:ok, :damaged, _} = CreatureManager.damage_creature(zone.world_id, foe, a.guid, 1)
    change(zone, dead, health: 0)
    {:ok, :killed, _} = CreatureManager.damage_creature(zone.world_id, foe, a.guid, 100)

    assert [piece] = Enum.filter(drops(zone), &(&1.drop.source == :gear))
    assert piece.state == :rolling
    # The client shows the roll for a loot notify of a unit it has.
    packet(dead, :server_entity_create, piece.id)

    Instance.loot(zone.key, a.guid, {:roll, piece.id, :pass})
    Instance.loot(zone.key, dead.guid, {:roll, piece.id, :greed})
    refute there?(zone, piece)
    assert has(dead, piece.drop.item_id) == 1
    assert has(a, piece.drop.item_id) == 0
  end

  test "a member who fell, and stands again when it is over, picks up the loot" do
    loot_config(nil)
    zone = zone()
    [a, fallen] = [join(zone, :a), join(zone, :fallen)]
    group_up([a, fallen], @free_for_all)
    foe = creature(zone, @snowstalker)
    {:ok, :damaged, _} = CreatureManager.damage_creature(zone.world_id, foe, fallen.guid, 1)
    # (woken at the holocrypt, out of the range a group shares a kill from)
    change(zone, fallen, position: away(150))
    {:ok, :killed, _} = CreatureManager.damage_creature(zone.world_id, foe, a.guid, 100)

    assert [piece] = Enum.filter(drops(zone), &(&1.drop.source == :gear))
    assert piece.members == Enum.sort([a.guid, fallen.guid])
    change(zone, fallen, position: @position)
    take(zone, fallen, piece)
    assert has(fallen, piece.drop.item_id) == 1
  end

  test "the leader can give a dead member a piece under master loot" do
    loot_config(nil)
    zone = zone()
    [a, dead] = [join(zone, :a), join(zone, :dead)]
    group_up([a, dead], @master)
    change(zone, dead, health: 0)
    assert [piece] = Enum.filter(kill(zone, a), &(&1.drop.source == :gear))
    Instance.loot(zone.key, a.guid, {:assign, piece.id, dead.cid})
    refute there?(zone, piece)
    assert has(dead, piece.drop.item_id) == 1
  end

  test "outside an instance the shared loot stays with the living near the corpse" do
    loot_config(nil)
    zone = zone(%{})
    [a, dead] = [join(zone, :a), join(zone, :dead)]
    group_up([a, dead], @free_for_all)
    change(zone, dead, health: 0)
    ds = kill(zone, a)
    assert ds != []
    assert Enum.all?(ds, &(&1.members == [a.guid]))
  end

  # -- it stays its owner's ----------------------------------------------------------

  test "the owner's logout opens it to nobody; back in, they see it and take it", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    assert [mine] = of(kill(zone, a), a)

    Instance.remove_entity(zone.key, a.guid)
    take(zone, b, mine)
    Instance.loot(zone.key, b.guid, :vacuum)
    assert there?(zone, mine)
    assert has(b, item) == 1

    again = join(zone, :again, a.player)
    packet(again, :server_entity_create, mine.id)
    packet(again, :server_loot_notify)
    take(zone, again, mine)
    assert has(a, item) == 1
  end

  test "it stays its owner's when they leave the group", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_id = group_up([a, b], @free_for_all)
    assert [mine] = of(kill(zone, a), a)
    Groups.request(:leave, [a.cid, group_id, true])
    Groups.sync()
    assert Groups.group_id(a.cid) in [nil, 0]
    take(zone, b, mine)
    assert there?(zone, mine)
    take(zone, a, mine)
    assert has(a, item) == 1
  end

  test "its owner cannot trade it to the group, as they can a shared piece", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    assert [mine] = of(kill(zone, a), a)
    take(zone, a, mine)
    [%{id: guid}] = Enum.filter(DbInventory.get_items(a.cid, :bag), &(&1.item_id == item))
    refute GroupWindow.allows?(guid, a.cid, b.cid)
    refute_receive {:sent, :a, :server_item_modified, _}, 200
  end

  test "with full bags it goes to its owner's mail", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    for _ <- 1..16, do: give(b.player, 1, 1, 1)
    assert [theirs] = of(kill(zone, a), b)
    take(zone, b, theirs)
    assert mailed?(b, item)
    refute mailed?(a, item)
  end

  test "with pinatas off each member gets their own, in the bags", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    {:ok, false} = Settings.set_pinatas(false, nil)
    assert kill(zone, a) == []
    assert {has(a, item), has(b, item)} == {1, 1}
  end

  test "nobody takes it: it expires for everyone, and is not mailed", %{item: item} do
    loot_config(%{@snowstalker => [item]}, %{pinata_lifetime_ms: 300})
    zone = zone()
    [a, b] = [join(zone, :a), join(zone, :b)]
    group_up([a, b], @free_for_all)
    assert [mine] = of(kill(zone, a), a)
    for m <- [a, b], do: packet(m, :server_entity_destroy, mine.id)
    refute there?(zone, mine)
    refute mailed?(a, item)
    assert has(a, item) == 0
  end

  test "the drop log says who got it", %{item: item} do
    loot_config(%{@snowstalker => [item]})
    zone = zone()
    a = join(zone, :a)
    assert [mine] = personal(kill(zone, a))
    take(zone, a, mine)
    cid = a.cid

    assert Enum.any?(
             DropLog.recent(5),
             &match?(%{character_id: ^cid, item_id: ^item, how: :pickup}, &1)
           )

    refute_packet(a, :server_loot_notification, mine.id)
  end
end
