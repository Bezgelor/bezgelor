defmodule BezgelorWorld.Loot.AdventureLootTest do
  @moduledoc """
  A won stage of a veteran adventure gives the group gear of the adventure's own, once and shared by the group's loot rules;
  its bosses give none. The medal gives one to three more. Bay of Betrayal's fights, all but the last, give it too.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.{AdventureLoot, Instances, Loot}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Loot.{Config, Place, Profile, Roller, Settings}
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database
  @moduletag :capture_log

  @warrior 1
  @esper 3
  @classes [1, 2, 3, 4, 5, 7]

  @war_of_the_wilds 1393
  @siege 1233
  @crimelords 1323
  @malgrave 1181
  @bay_of_betrayal 3176
  @worlds [@war_of_the_wilds, @siege, @crimelords, @malgrave, @bay_of_betrayal]
  @hycrest 1149

  # {world, a stage's event}
  @stages [
    {@war_of_the_wilds, 158},
    {@siege, 57},
    {@crimelords, 111},
    {@malgrave, 103},
    {@bay_of_betrayal, 673}
  ]
  # {world, the adventure's own event}
  @mains [
    {@war_of_the_wilds, 158},
    {@siege, 173},
    {@siege, 174},
    {@crimelords, 146},
    {@malgrave, 53},
    {@bay_of_betrayal, 673}
  ]
  @calidor 67_701

  @position {4125.596, -686.9635, -5246.481}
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

  # -- an adventure in a real zone instance ---------------------------------------------

  defp zone(world_id, difficulty \\ 1) do
    instance = 900_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, instance, %{
        id: world_id,
        name: "AdventureLoot",
        instance: %{kind: :adventure, difficulty: difficulty, owner: {:solo, 1}}
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance) end)
    %{key: {world_id, instance}, world_id: world_id, instance: instance, pid: pid}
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

  # Plays the public event to its end with everybody in the zone; with a `medal`, whatever has been done reaches it and not
  # the next.
  defp play(zone, event, how \\ :success, medal \\ nil) do
    Instance.activity(zone.key, {:start, event, :gm})
    await_members(zone, event, map_size(:sys.get_state(zone.pid).player_info))

    if medal do
      :sys.replace_state(zone.pid, fn state ->
        thresholds = for tier <- 1..3, do: if(tier <= medal, do: 0, else: 1_000_000_000)
        put_in(state.public_events.events[event].thresholds, thresholds)
      end)
    end

    assert :ok = Instance.activity(zone.key, {:stop, event, how})
    stage_drops(zone)
  end

  # Players who have just entered join the event on the zone's next look.
  defp await_members(zone, event, n, tries \\ 100) do
    %{running: running} = Instance.activity(zone.key, :public_events)
    members = (Enum.find(running, &(&1.id == event)) || %{members_list: []}).members_list

    cond do
      length(members) == n ->
        :ok

      tries > 0 ->
        Process.sleep(50)
        await_members(zone, event, n, tries - 1)

      true ->
        flunk("#{length(members)} of #{n} players in event #{event}")
    end
  end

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

  defp drops(zone), do: zone.pid |> Instance.loot_list() |> Map.fetch!(:drops)
  defp stage_drops(zone), do: Enum.filter(drops(zone), &(&1.drop.source == :stage))
  defp medal_drops(zone), do: Enum.filter(drops(zone), &(&1.drop.source == :medal))
  defp gear_drops(zone), do: Enum.filter(drops(zone), &(&1.drop.source == :gear))

  defp ids(items), do: Enum.map(items, & &1.id)
  defp item_ids(drops), do: Enum.map(drops, & &1.drop.item_id)
  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # The creatures an instance names as fights, at both difficulties.
  defp fights(world) do
    doc = Instances.for_world(world)

    for {id, _} <- Instances.encounter_creatures(doc), do: id
  end

  # A random source that gives `draws` in turn, over and over.
  defp turns(draws) do
    n = :counters.new(1, [])

    fn ->
      i = :counters.get(n, 1)
      :counters.add(n, 1, 1)
      Enum.at(draws, rem(i, length(draws)))
    end
  end

  # -- stages -----------------------------------------------------------------------------

  # {how many a won stage of the adventure may give}
  defp pieces(@war_of_the_wilds), do: [6]
  defp pieces(_world), do: [2, 3]

  test "a won stage gives two or three items of that adventure, and War of the Wilds' victory six" do
    for {world, event} <- @stages do
      zone = zone(world)
      join(zone, "Aone#{world}", @warrior)
      gear = play(zone, event)
      assert length(gear) in pieces(world), "world #{world}: #{length(gear)}"
      usable = ids(AdventureLoot.items_for(world, @warrior))
      for %{drop: drop} <- gear, do: assert(%{count: 1, quality: 4} = drop)
      assert Enum.all?(item_ids(gear), &(&1 in usable))
    end
  end

  test "a lost stage gives nothing; Crimelords' finale played again and won pays once" do
    zone = zone(@crimelords)
    join(zone, "Aone", @warrior)
    assert play(zone, 367, :failure) == []
    assert length(play(zone, 367)) in [2, 3]
  end

  test "what is no stage gives nothing" do
    # (an introduction, a mission between rounds, a regroup, a road event, a trial)
    for {world, event} <- [
          {@crimelords, 109},
          {@crimelords, 308},
          {@siege, 78},
          {@malgrave, 28},
          {@bay_of_betrayal, 674}
        ] do
      zone = zone(world)
      join(zone, "Aone#{event}", @warrior)
      assert play(zone, event) == [], "event #{event}"
    end
  end

  test "on normal difficulty a stage gives nothing, except in Bay of Betrayal, which has no normal version" do
    for {world, event} <- @stages do
      zone = zone(world, 0)
      join(zone, "Aone#{world}", @warrior)
      gear = play(zone, event)
      assert gear != [] == (world == @bay_of_betrayal), "world #{world}"
    end
  end

  test "each member no longer gets an open-world item for a stage or the medal; everything else pays as before" do
    for {world, event} <- @mains ++ [{@siege, 57}, {@crimelords, 111}, {@malgrave, 103}] do
      assert Rewards.adventure_gear?(event, world, %{difficulty: 1})
      # (Bay of Betrayal has no normal version)
      assert Rewards.adventure_gear?(event, world, %{difficulty: 0}) ==
               (world == @bay_of_betrayal)

      assert Rewards.adventure_gear?(event, world, nil) == (world == @bay_of_betrayal)
    end

    for {world, event} <- [
          {@crimelords, 308},
          {@malgrave, 28},
          {@hycrest, 57},
          {382, 145},
          {0, 57}
        ],
        do: refute(Rewards.adventure_gear?(event, world, %{difficulty: 1}))
  end

  test "paid at the best tier, a member's bags get an open-world item for a mission between rounds, none for a stage" do
    for {event, items} <- [{308, 1}, {111, 0}] do
      zone = zone(@crimelords)
      a = join(zone, "Aone#{event}", @warrior)
      play(zone, event, :success, 3)
      got = a.cid |> DbInventory.get_items(:bag) |> Enum.filter(&Loot.gear_item(&1.item_id))
      assert length(got) == items, "event #{event}"
    end
  end

  # -- the medal -------------------------------------------------------------------------

  test "no medal gives nothing more, bronze one item, silver two, gold three, in every adventure" do
    for {world, main} <- @mains, medal <- 0..3 do
      zone = zone(world)
      a = join(zone, "Aone#{main}x#{medal}", @warrior)
      play(zone, main, :success, medal)
      usable = ids(AdventureLoot.items_for(world, @warrior))
      gear = medal_drops(zone)
      assert length(gear) == medal, "event #{main}, medal #{medal}"
      for %{drop: drop} <- gear, do: assert(%{count: 1, quality: 4} = drop)
      assert Enum.all?(item_ids(gear), &(&1 in usable))
      # the last stage's come beside them, where the adventure is its own stage
      assert stage_drops(zone) != [] == {world, main} in @stages
      # and no open-world item, which gold always gave
      assert a.cid |> DbInventory.get_items(:bag) |> Enum.filter(&Loot.gear_item(&1.item_id)) ==
               []
    end
  end

  test "a lost adventure gives nothing, and a normal one each member's open-world item as before" do
    zone = zone(@siege)
    join(zone, "Aone", @warrior)
    play(zone, 173, :failure, 3)
    assert drops(zone) == []

    zone = zone(@siege, 0)
    b = join(zone, "Btwo", @warrior)
    play(zone, 173, :success, 3)
    assert medal_drops(zone) == []
    assert [_] = b.cid |> DbInventory.get_items(:bag) |> Enum.filter(&Loot.gear_item(&1.item_id))
  end

  test "the group gets the medal's items once and rolls for them" do
    zone = zone(@malgrave)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    play(zone, 53, :success, 3)
    assert [_, _, _] = gear = medal_drops(zone)

    for drop <- gear,
        do:
          assert(
            drop.state == :rolling and Enum.sort(drop.members) == Enum.sort([a.guid, b.guid])
          )
  end

  # -- the group -------------------------------------------------------------------------

  test "the group gets the items once and rolls for each; the winner has it in the bags" do
    zone = zone(@siege)
    [a, b] = [join(zone, "Aone", @warrior), join(zone, "Btwo", @esper)]
    group_up([a, b], zone)
    gear = play(zone, 57)
    assert length(gear) in [2, 3]

    for drop <- gear do
      assert drop.state == :rolling
      assert Enum.sort(drop.members) == Enum.sort([a.guid, b.guid])
      Instance.loot(zone.key, a.guid, {:roll, drop.id, :pass})
      Instance.loot(zone.key, b.guid, {:roll, drop.id, :greed})
    end

    assert stage_drops(zone) == []
    won = ids(AdventureLoot.items(@siege))

    in_bags = fn m ->
      m.cid |> DbInventory.get_items(:bag) |> Enum.map(& &1.item_id) |> Enum.filter(&(&1 in won))
    end

    assert in_bags.(a) == []
    assert Enum.sort(in_bags.(b)) == Enum.sort(item_ids(gear))
  end

  test "it lies beside the group, not beside one who is far away, who neither rolls nor counts for what drops" do
    zone = zone(@siege)
    {x, y, z} = @position
    # The far one would be the first of the group.
    far = join(zone, "Aone", @esper, {x + 5_000.0, y, z})
    [near, other] = [join(zone, "Btwo", @warrior), join(zone, "Cthree", @warrior)]
    group_up([far, near, other], zone)
    usable = ids(AdventureLoot.items_for(@siege, @warrior))

    for event <- 57..64 do
      play(zone, event)
    end

    gear = stage_drops(zone)
    assert length(gear) >= 16

    for drop <- gear do
      assert drop.drop.item_id in usable
      assert Enum.sort(drop.members) == Enum.sort([near.guid, other.guid])
      assert flat(drop.position, @position) < 15.0
    end
  end

  # -- the draw --------------------------------------------------------------------------

  test "two pieces, and a third as often as not; the realm's gear multiplier changes only the third" do
    config = Config.defaults()
    count = fn config, r -> length(Roller.stage(@siege, [@warrior], config, turns([r, 0.5]))) end
    assert count.(config, 0.49) == 3
    assert count.(config, 0.51) == 2
    assert count.(put_in(config, [:multipliers], %{gear: 0.0}), 0.0) == 2
    # War of the Wilds' six never change.
    for r <- [0.0, 0.49, 0.51],
        do: assert(length(Roller.stage(@war_of_the_wilds, [@warrior], config, fn -> r end)) == 6)
  end

  test "each player who can roll is drawn as often, and each item they can equip is as likely" do
    looters = [@warrior, @esper]

    for {class, i} <- Enum.with_index(looters) do
      usable = ids(AdventureLoot.items_for(@siege, class))
      n = length(usable)

      got =
        for k <- 0..(n - 1) do
          # (no third piece; the two weights; then the player and the item)
          rand =
            turns([0.9, 0.5, 0.5, (i + 0.5) / 2, (k + 0.5) / n, (i + 0.5) / 2, (k + 0.5) / n])

          assert [%{item_id: id}, %{item_id: id}] =
                   Roller.stage(@siege, looters, Config.defaults(), rand)

          id
        end

      assert got == usable
    end
  end

  test "every class can equip what is drawn for it; a player without a class draws nothing" do
    for world <- @worlds, class <- @classes, r <- [0.0, 0.5, 0.9999999999999999] do
      usable = ids(AdventureLoot.items_for(world, class))
      assert [_, _ | _] = gear = Roller.stage(world, [class], Config.defaults(), fn -> r end)
      assert Enum.all?(gear, &(&1.item_id in usable))
    end

    assert Roller.stage(@siege, [nil], Config.defaults(), fn -> 0.1 end) == []
    assert Roller.stage(@hycrest, [@warrior], Config.defaults(), fn -> 0.1 end) == []
  end

  # -- the fights ------------------------------------------------------------------------

  defp kill(world, creature_id, difficulty) do
    config = Config.defaults()
    instance = %{difficulty: difficulty}
    profile = Profile.for_creature(creature_id, 50, config)

    profile = %{
      profile
      | place: Place.of_kill(world, instance, profile),
        adventure: Place.adventure_fight(world, instance, profile)
    }

    # (so many that the rarest gear, one kill in nine, cannot be missed)
    for _ <- 1..250, drop <- Roller.roll(profile, config: config, classes: [@warrior]), do: drop
  end

  test "a boss of a veteran adventure gives no gear, but its money, signs, cloth and junk; on normal it gives world gear" do
    lootable? = &Profile.lootable?(Profile.for_creature(&1, 50, Config.defaults()))

    # (totems and tanks drop nothing at all)
    for world <- @worlds -- [@bay_of_betrayal], id <- fights(world), lootable?.(id) do
      veteran = kill(world, id, 1)
      assert Enum.filter(veteran, &(&1.source == :gear)) == [], "#{world}: #{id}"

      assert MapSet.subset?(MapSet.new([:credits, :junk]), MapSet.new(veteran, & &1.source)),
             "#{world}: #{id}"

      normal = Enum.filter(kill(world, id, 0), &(&1.source == :gear))
      assert normal != [], "#{world}: #{id}"
      for drop <- normal, do: assert(Loot.gear_item(drop.item_id) != nil)
    end
  end

  test "Bay of Betrayal's rivals and minibosses give its items however it was entered, Calidor none" do
    doc = Instances.for_world(@bay_of_betrayal)
    rivals = for %{"role" => "rival", "creature_id" => c} <- doc["units"], do: c["normal"]
    minibosses = for %{"role" => "miniboss", "creature_id" => c} <- doc["trash"], do: c["normal"]
    own = ids(AdventureLoot.items_for(@bay_of_betrayal, @warrior))
    # (a creature for one player is an ordinary one, whatever the document calls it)
    fight? = &(Profile.for_creature(&1, 50, Config.defaults()).group != :solo)
    assert length(rivals) == 20 and Enum.all?(rivals, fight?)

    for difficulty <- [0, 1] do
      assert Enum.filter(kill(@bay_of_betrayal, @calidor, difficulty), &(&1.source == :gear)) ==
               []

      gear =
        for id <- rivals ++ Enum.filter(minibosses, fight?),
            %{source: :gear} = drop <- kill(@bay_of_betrayal, id, difficulty),
            do: drop

      assert gear != []
      for drop <- gear, do: assert(drop.item_id in own)
    end
  end

  test "an ordinary creature, a dungeon's boss and an instance without items of its own are no fights of an adventure" do
    ordinary = %Profile{creature_id: 1, tier: :standard, group: :group}

    for world <- @worlds,
        do: assert(Place.adventure_fight(world, %{difficulty: 1}, ordinary) == nil)

    for world <- [@hycrest, 382],
        id <- fights(world),
        profile = Profile.for_creature(id, 50, %{}),
        profile != nil,
        do: assert(Place.adventure_fight(world, %{difficulty: 1}, profile) == nil)
  end

  test "killed in the zone, a veteran Siege boss leaves no gear and a normal one does" do
    boss =
      Enum.find(
        fights(@siege),
        &(Profile.for_creature(&1, 50, Config.defaults()).tier == :group_boss)
      )

    for {difficulty, gear?} <- [{1, false}, {0, true}] do
      zone = zone(@siege, difficulty)
      a = join(zone, "Aone#{difficulty}", @warrior)
      boss_dies(zone, a, boss, @position)
      assert drops(zone) != []
      assert gear_drops(zone) != [] == gear?, "difficulty #{difficulty}"
    end
  end
end
