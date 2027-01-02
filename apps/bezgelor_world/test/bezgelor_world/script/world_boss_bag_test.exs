defmodule BezgelorWorld.Script.WorldBossBagTest do
  @moduledoc """
  The loot bags of the world bosses (`BezgelorWorld.Loot.BossBags`): what is in one, who gets one, and that the boss
  drops nothing of its own.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1, create_character!: 2]

  alias BezgelorData.{DecorSources, Loot, Store}
  alias BezgelorWorld.Crafting.{LootBags, Salvage}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Loot.{BossBags, Place}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.WorldBoss

  @moduletag :database

  @classes [1, 2, 3, 4, 5, 7]
  @gargantua 852
  @sulak 641
  @honeygrave 372
  @scorchwing 855
  # (the event looks for its boss, and at who stands in its area, once a second)
  @next_tick 1_500

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
    :ok
  end

  defp item(id), do: Store.get(:items, id) |> elem(1)

  # A random source that replays a list (repeating)
  defp seq(values) do
    {:ok, pid} = Agent.start_link(fn -> values end)
    fn -> Agent.get_and_update(pid, fn [h | t] -> {h, t ++ [h]} end) end
  end

  defp seeded do
    :rand.seed(:exsss, {1, 2, 3})
    &:rand.uniform_real/0
  end

  defp recorded?(@scorchwing, id), do: id in Place.recorded(53_918)
  defp recorded?(_event, _id), do: false

  defp gear_of(contents), do: Enum.filter(contents, fn {id, _} -> Loot.gear_item(id) end)

  describe "the contents" do
    test "each of the thirteen bosses has them, and each of the client's twelve bags is one boss's" do
      events = for {_slug, boss} <- Registry.world_bosses(), do: boss.public_event_id
      assert Enum.sort(BossBags.events()) == Enum.sort(events)

      bags = events |> Enum.map(&BossBags.bag/1) |> Enum.reject(&is_nil/1) |> Enum.sort()
      assert bags == Enum.to_list(85_082..85_093)
      assert BossBags.bag(@sulak) == nil

      for bag <- bags do
        event = BossBags.event_of(bag)
        assert BossBags.bag(event) == bag
        assert %{type_id: 449} = item(bag)
        assert %{boss: ^event} = LootBags.contents(bag)
        assert {:ok, %{minPlayerLevel: level}} = Store.get(:public_events, event)
        assert level in [47, 50] and BossBags.min_level(event) == level
      end
    end

    test "a bag's name is that of its boss" do
      for {event, name} <- [
            {169, "Kraggar"},
            {150, "Metal Maw's"},
            {177, "Metal Maw Prime"},
            {372, "Honeygrave"},
            {491, "Zoetic"},
            {590, "Dreamspore"},
            {593, "Guardian"},
            {847, "King Plush"},
            {586, "Mechathorn"},
            {870, "Renhakul"},
            {855, "Scorchwing"},
            {852, "Gargantua"}
          ],
          do: assert(BezgelorData.Names.text(item(BossBags.bag(event)).name_text_id) =~ name)
    end

    test "every class has a piece of each quality at every level a bag is given at, of the opener's level" do
      for event <- BossBags.events(),
          level <- BossBags.min_level(event)..50,
          class <- @classes,
          {quality, at} <- [{3, 0.0}, {4, 0.7}, {5, 0.9999}] do
        rand = seq([at, 0.3, 0.99])
        opener = %{class: class, faction_id: 167, level: level}

        assert [{id, 1}] = event |> BossBags.roll(opener, rand) |> gear_of(),
               "event #{event}, class #{class}, #{level}"

        assert %{q: ^quality} = gear = Loot.gear_item(id)
        assert gear.rl == level
        assert Loot.usable_by?(gear, {class, 167})

        if quality > 3 and event == @gargantua,
          do: assert(id in Enum.map(Loot.boss_items(56_829), & &1.id)),
          else: assert(gear.pl == level + 2 * (quality - 3) or recorded?(event, id))
      end
    end

    test "of Scorchwing's Superb pieces the recorded share are among the twelve recorded with her, nobody else's are" do
      recorded = MapSet.new(Place.recorded(53_918))
      assert MapSet.size(recorded) == 12
      rand = seeded()

      for class <- @classes do
        opener = %{class: class, faction_id: 167, level: 50}

        superb = fn event ->
          for _ <- 1..6_000,
              {id, 1} <- event |> BossBags.roll(opener, rand) |> gear_of(),
              gear = Loot.gear_item(id),
              gear.q == 5,
              do: gear
        end

        hers = superb.(@scorchwing)
        better = Enum.filter(hers, &(&1.id in recorded))
        assert_in_delta length(better) / length(hers), 0.83, 0.06
        assert Enum.all?(better, &(&1.pl in [68, 78] and Loot.usable_by?(&1, {class, 167})))
        refute Enum.any?(superb.(169), &(&1.id in recorded))
      end
    end

    test "the shares over many bags are the table's" do
      for event <- [@scorchwing, @gargantua] do
        assert_in_delta event |> BossBags.shares() |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
                        1.0,
                        1.0e-9

        rand = seeded()
        opener = %{class: 1, faction_id: 167, level: 50}
        rolls = for _ <- 1..4_000, do: BossBags.roll(event, opener, rand)

        qualities =
          Enum.frequencies(for roll <- rolls, {id, 1} <- gear_of(roll), do: Loot.gear_item(id).q)

        assert qualities |> Map.values() |> Enum.sum() == 4_000

        for {quality, share} <- BossBags.shares(event),
            do: assert_in_delta(qualities[quality] / 4_000, share, 0.04)

        decor = MapSet.new(DecorSources.world().items, &elem(&1, 0))

        with_decor =
          Enum.count(rolls, fn roll -> Enum.any?(roll, fn {id, _} -> id in decor end) end)

        assert_in_delta with_decor / 4_000, 0.1, 0.03

        for roll <- rolls do
          runes = for {id, n} <- roll, id in 78_089..78_101, do: n
          assert Enum.sum(runes) in 3..5
        end
      end
    end

    test "King Honeygrave's bag may hold one of two recipes, Scorchwing's her hatchling, no other bag either" do
      rand = seeded()
      opener = %{class: 5, faction_id: 166, level: 50}
      extras = [18_776, 18_787, 53_810]

      found =
        for event <- BossBags.events(), into: %{} do
          ids =
            for _ <- 1..1_000, {id, _} <- BossBags.roll(event, opener, rand), id in extras, do: id

          {event, Enum.frequencies(ids)}
        end

      assert %{18_776 => a, 18_787 => b} = found[@honeygrave]
      assert (a + b) in 60..140
      assert %{53_810 => c} = found[@scorchwing]
      assert c in 5..40
      assert found |> Map.drop([@honeygrave, @scorchwing]) |> Map.values() |> Enum.uniq() == [%{}]
    end

    test "below the event's level there is no bag; Sulak's contents come without one" do
      rand = seeded()
      assert BossBags.reward(@scorchwing, %{class: 1, faction_id: 167, level: 49}, rand) == nil
      assert BossBags.reward(169, %{class: 1, faction_id: 167, level: 46}, rand) == nil

      assert BossBags.reward(169, %{class: 1, faction_id: 167, level: 47}, rand) == [
               {:item, 85_082, 1}
             ]

      assert BossBags.reward(1, %{class: 1, faction_id: 167, level: 50}, rand) == nil

      straight = BossBags.reward(@sulak, %{class: 1, faction_id: 167, level: 50}, rand)
      assert length(straight) >= 3
      assert Enum.all?(straight, &match?({:item, _, _}, &1))
      assert BossBags.reward(@sulak, %{class: 1, faction_id: 167, level: 49}, rand) == nil
    end
  end

  test "opening a bag gives its contents once, for the class that opens it" do
    for class <- @classes do
      {_, character} = account_with_character(%{class: class, level: 50})
      give(character.id, 85_092)
      %{id: guid} = held(character.id, 85_092)
      opener = %{id: character.id, name: character.name}

      assert {:ok, _, [{gear, 1} | runes]} =
               Salvage.salvage(opener, guid, rand: seq([0.99, 0.5, 0.5, 0.5, 0.5]))

      assert %{q: 5, rl: 50} = piece = Loot.gear_item(gear)
      assert gear in Place.recorded(53_918)
      assert Loot.usable_by?(piece, {class, 167})
      assert held(character.id, gear)
      assert [_ | _] = runes
      refute held(character.id, 85_092)
      assert {:error, :no_item} = Salvage.salvage(opener, guid)
    end
  end

  test "the client's request to open one (ClientItemUseLootBag) gives the contents, and a second press nothing" do
    {_, character} = account_with_character(%{class: 4, level: 50})
    give(character.id, 85_082)
    bag = held(character.id, 85_082)
    opener = %{id: character.id, name: character.name}
    request = %{location: bag.location, bag_index: bag.index, item_guid: bag.id}

    assert {:ok, packets, [_ | _] = contents} = Salvage.use_item(opener, request)
    assert packets != []
    assert [{gear, 1}] = gear_of(contents)

    for {id, n} <- Enum.reject(contents, &(elem(&1, 0) == gear)),
        do: assert(n >= 1 and is_integer(id))

    assert held(character.id, gear)
    refute held(character.id, 85_082)
    # (the piece of gear may stand where the bag stood)
    assert {:error, :no_item} = Salvage.use_item(opener, request)
    assert held(character.id, gear)
  end

  test "a bag stays shut while the bags are full" do
    {_, character} = account_with_character(%{class: 1, level: 50})
    give(character.id, 85_092)
    fill_bags(character.id)
    # (the piece of gear takes the bag's own slot, and the decor finds none)
    rand = seq([0.5, 0.0, 0.5, 0.0, 0.5, 0.0, 0.0, 0.0, 0.99])

    assert {:error, :item_inventory_full} =
             Salvage.salvage(
               %{id: character.id, name: character.name},
               held(character.id, 85_092).id,
               rand: rand
             )

    assert held(character.id, 85_092)
  end

  test "twenty players: a bag for each of the level who took part, by mail when the bags are full; the boss drops nothing" do
    {zone, boss, guid} = landed()

    # %{who => character}: seventeen of level 50, and one below, one with full bags and one who only stands there.
    low = player(20)
    full = player(50)
    idle = player(50)
    fighters = for _ <- 1..17, do: player(50)
    fill_bags(full.id)
    all = [low, full, idle | fighters]
    units = Map.new(all, &{&1.id, comes(zone, boss, &1)})
    ids = Enum.map(all, & &1.id)

    assert eventually(
             fn ->
               ids -- Map.keys(public_events(zone)[boss.public_event_id].contributions) == []
             end,
             8_000
           )

    for c <- [low, full | fighters], do: {:ok, :damaged, _} = damage(zone, guid, units[c.id], 10)
    {:ok, :killed, _} = damage(zone, guid, units[hd(fighters).id], 2_000_000_000)

    for c <- fighters,
        do: assert(eventually(fn -> count(c.id, 85_092) == 1 end, 10_000), "no bag for a fighter")

    assert eventually(fn -> mailed(full.id) == [85_092] end, 10_000)
    assert count(full.id, 85_092) == 0

    # Below the level: gold's own item, of the player's level, and no bag.
    assert [%{rl: level}] = eventually(fn -> with [] <- gear_held(low.id), do: nil end, 10_000)
    assert level < 47
    assert count(low.id, 85_092) == 0 and mailed(low.id) == []

    assert count(idle.id, 85_092) == 0 and gear_held(idle.id) == [] and mailed(idle.id) == []
    # Nobody got a piece of gear besides the bag, and nothing lies where the boss fell.
    for c <- fighters, do: assert(gear_held(c.id) == [])
    assert loot_on_the_ground(zone) == 0
    assert script_errors(zone) == []
  end

  test "who left the map during the fight has the bag in the mail, once; who is back by then has it in the bags" do
    {zone, boss, guid} = landed()

    [fighter, gone, back, idle, low] =
      all = [player(50), player(50), player(50), player(50), player(20)]

    units = Map.new(all, &{&1.id, comes(zone, boss, &1)})
    ids = Enum.map(all, & &1.id)

    assert eventually(
             fn ->
               ids -- Map.keys(public_events(zone)[boss.public_event_id].contributions) == []
             end,
             8_000
           )

    for c <- [fighter, gone, back, low],
        do: {:ok, :damaged, _} = damage(zone, guid, units[c.id], 10)

    for c <- [gone, back, idle, low], do: {:ok, _} = Instance.leave(zone, units[c.id])
    # (a change of world gives a player their other id)
    assert BezgelorCore.EntityId.next_player(back.id) != units[back.id]
    on_exit(fn -> BezgelorCore.EntityId.next_player(back.id) end)
    comes(zone, boss, back)

    # (the tests' log starts at warnings, the live server's at info)
    Logger.put_module_level(BezgelorWorld.Loot.BossBagDelivery, :info)
    on_exit(fn -> Logger.delete_module_level(BezgelorWorld.Loot.BossBagDelivery) end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, :killed, _} = damage(zone, guid, units[fighter.id], 2_000_000_000)
        assert eventually(fn -> mailed(gone.id) == [85_092] end, 10_000)

        assert eventually(
                 fn -> count(fighter.id, 85_092) == 1 and count(back.id, 85_092) == 1 end,
                 10_000
               )
      end)

    # Below the bag's level: the medal's own item, of the player's level.
    assert [piece] = eventually(fn -> with [] <- mailed(low.id), do: nil end, 10_000)
    assert Loot.gear_item(piece).rl < 47

    for c <- [fighter, gone, back],
        do:
          assert(
            log =~ ~r/\[BossBag\] character #{c.id}, .*\(event #{boss.public_event_id}, begun /
          )

    comes(zone, boss, gone)
    Process.sleep(@next_tick)
    assert mailed(gone.id) == [85_092] and count(gone.id, 85_092) == 0
    assert mailed(fighter.id) == [] and mailed(back.id) == []
    assert mailed(idle.id) == [] and count(idle.id, 85_092) == 0
    assert script_errors(zone) == []
  end

  test "an account has one reward for a kill, for the character who was there last" do
    {zone, boss, guid} = landed()
    fighter = player(50)

    # Both of an account take part, one after the other. The first one leaves; the second is there at the end (also when
    # it is the older character), has left as well, is below the bag's level, or took no part.
    {left, there} = two(50, 50)
    {older_there, left_too} = two(50, 50)
    {gone_first, gone_last} = two(50, 50)
    {older_last, newer_first} = two(50, 50)
    {high, low} = two(50, 20)
    {took_part, idle} = two(50, 50)

    leave = [left, left_too, gone_first, newer_first, high, took_part]
    stay = [there, older_there, low]
    leave_later = [gone_last, older_last]

    # (all are there before the first blow: the fight is over before the boss gives up on players out of her reach)
    all = [fighter, idle | leave ++ stay ++ leave_later]
    units = Map.new(all, &{&1.id, comes(zone, boss, &1)})
    ids = Enum.map(all, & &1.id)

    assert eventually(
             fn -> ids -- Map.keys(public_events(zone)[boss.public_event_id].contributions) == [] end,
             8_000
           )

    for c <- all -- [idle], do: {:ok, :damaged, _} = damage(zone, guid, units[c.id], 10)
    for c <- leave ++ leave_later, do: {:ok, _} = Instance.leave(zone, units[c.id])
    killer = units[fighter.id]

    {:ok, :killed, _} = damage(zone, guid, killer, 2_000_000_000)

    for c <- [fighter, there, older_there],
        do:
          assert(
            eventually(fn -> count(c.id, 85_092) == 1 end, 10_000),
            "no bag for who was there"
          )

    for c <- [gone_last, older_last, took_part],
        do:
          assert(
            eventually(fn -> mailed(c.id) == [85_092] end, 10_000),
            "no bag in the mail of the last to leave"
          )

    assert [%{rl: level}] = eventually(fn -> with [] <- gear_held(low.id), do: nil end, 10_000)
    assert level < 47

    Process.sleep(@next_tick)

    for c <- [left, left_too, gone_first, newer_first, high, idle] do
      assert mailed(c.id) == [] and count(c.id, 85_092) == 0 and gear_held(c.id) == []
    end

    for c <- [there, older_there, low], do: assert(mailed(c.id) == [])

    # The medal is each fighter's own.
    medals = public_events(zone)[boss.public_event_id].medals
    for c <- all -- [idle], do: assert({c.id, medals[c.id]} == {c.id, 3})
    assert Map.get(medals, idle.id, 0) == 0
    assert script_errors(zone) == []
  end

  # Two characters of one account, the older one first.
  defp two(level, other_level) do
    {account, first} = account_with_character(%{class: 1, level: level})
    {first, create_character!(account.id, %{class: 1, level: other_level})}
  end

  defp landed do
    boss = %{Map.fetch!(Registry.world_bosses(), "scorchwing") | arrival_ms: 200}
    definition = Definitions.get(boss.public_event_id)
    zone = start_zone(public_events: [definition], scripts: [{:map, :all, WorldBoss, boss}])
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, %{boss: boss.slug}])

    guid =
      eventually(
        fn ->
          case creatures_of(zone, boss.creature_id, boss.position) do
            [landed] -> landed.entity.guid
            _ -> nil
          end
        end,
        5_000
      ) || flunk("the boss did not land")

    Process.sleep(@next_tick)
    {zone, boss, guid}
  end

  defp player(level) do
    {_, character} = account_with_character(%{class: 1, level: level})
    character
  end

  # Inside the event's area, out of the boss's own reach.
  defp comes(zone, boss, character) do
    {x, y, z} = boss.position

    enter(zone, connection(),
      id: character.id,
      position: {x + 60.0, y, z},
      login: false,
      health: 50_000_000,
      character: [
        level: character.level,
        class: character.class,
        account_id: character.account_id
      ]
    )
  end

  # The loot the zone holds for anybody: a pinata of the boss would be in it.
  defp loot_on_the_ground({world, instance}) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    map_size(Map.get(:sys.get_state(pid), :loot, BezgelorWorld.Zone.Loot.new()).drops)
  end

  defp give(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp fill_bags(cid) do
    case cid |> Inventory.load() |> Inventory.create(1, 1, :admin) do
      {:ok, model} ->
        {:ok, _} = Inventory.commit(model)
        fill_bags(cid)

      {:error, :item_inventory_full} ->
        :ok
    end
  end

  defp held(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  # Pieces of the world gear pool in the bags (item 1, which fills them, is none).
  defp gear_held(cid),
    do:
      for(
        i <- cid |> Inventory.load() |> Inventory.items(),
        gear = Loot.gear_item(i.item_id),
        do: gear
      )

  defp mailed(cid),
    do: for(mail <- BezgelorDb.Mail.list_all(cid), a <- mail.attachments, do: a.item_id)
end
