defmodule BezgelorWorld.Quest.ImbuementTest do
  @moduledoc """
  Item imbuements: Xenobite Tooth weapons (12654, ItemImbuement 3) ask for "The Old
  Ultrabot Violence" (9258): destroy creature 12526 while the item is worn. The
  done imbuement is kept on the item and adds RatingCritSeverityIncrease (47).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.{ItemProperties, Imbuements}
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @item 12654
  @quest 9258
  @ultrabot 12526
  @crit_severity 47

  setup do
    {:ok, account} =
      Accounts.create_account("imbue#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Imbuer#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    character = %{character | level: 8}
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, character: character, info: %{character: character, quests: QuestLog.new()}}
  end

  defp wear(character, slot \\ 16) do
    item =
      Repo.insert!(%InventoryItem{
        character_id: character.id,
        item_id: @item,
        container_type: :equipped,
        slot: slot
      })

    # A raw row: the game's own writes tell the cache themselves.
    BezgelorDb.WornCache.invalidate(character.id)
    item
  end

  defp progress(item), do: Repo.get!(InventoryItem, item.id).imbuement_progress
  defp quest_state(info), do: QuestLog.quest_state(PlayerQuests.quest_log(info), @quest)

  test "the client tables name the quest and its reward" do
    assert [{@quest, reward}] = Imbuements.steps(@item)
    assert reward > 0
    assert Imbuements.supported?(@quest)
    assert Imbuements.budgets(@item, 1) |> Map.fetch!(@crit_severity) > 0
  end

  test "an imbuement quest is one that an item asks for, not every quest of the category" do
    for quest <- [@quest, 9281, 9296], do: assert(Imbuements.quest?(quest), "quest #{quest}")

    # "A Sister Signal" of either side and "The Gauntlet Project", the story around them (GitHub #2448).
    for quest <- [9270, 9277, 9204] do
      {:ok, info} = Info.get(quest)
      assert Info.field(info, :questCategoryId) == 62
      refute Imbuements.quest?(quest), "quest #{quest}"
    end
  end

  test "wearing the item gives its imbuement quest; without it nothing is given", ctx do
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    assert quest_state(info) == nil

    wear(ctx.character)
    {info, out} = PlayerQuests.imbuements_changed(info)
    assert quest_state(info) == QuestLog.state(:accepted)
    assert out != []
  end

  test "the kill with the item worn completes the imbuement and adds its bonus", ctx do
    item = wear(ctx.character)
    before = ItemProperties.sum([Inventory.get_items(ctx.character.id, :equipped) |> hd()])
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)

    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)

    assert progress(item) == 1
    assert quest_state(info) == QuestLog.state(:completed)
    assert info.imbued

    after_ = ItemProperties.sum(Inventory.get_items(ctx.character.id, :equipped))
    assert Map.get(after_, @crit_severity, 0.0) > Map.get(before, @crit_severity, 0.0)
  end

  # {quest, an item that carries it, how it is done: `{:kill, creature}`, `{:use, object}` or `{:walk, objective}`
  # (`BezgelorWorld.Escorts` takes the step), `{:nests, {object, how many}}` or `{:marks, {object, how many}}` (each with
  # its own bit of the checklist) for each step}
  @collecting [
    {9265, 40_213, [use: 53_600]},
    {9276, 40_288, [use: 53_556]},
    {9276, 40_288, [use: 53_558]},
    {9276, 40_288, [use: 53_568]},
    {9276, 40_288, [use: 53_569]},
    {9281, 40_299, [kill: 34_838]},
    {9284, 40_268, [kill: 38_153]},
    {9285, 40_258, [kill: 26_020]},
    {9297, 40_368, [kill: 27_857]},
    {9298, 40_232, [use: 54_786]},
    {9298, 40_232, [kill: 17_911]},
    {9300, 40_247, [kill: 17_091]},
    {9301, 40_352, [use: 53_463]},
    {9302, 40_335, [use: 53_520]},
    {9302, 40_335, [kill: 32_521]},
    {9303, 40_342, [kill: 30_142]},
    # (four nests of one egg and six of two: the ten places of the archive, and its hidden count of ten nests)
    {9304, 40_216, [nests: {53_548, 4}, nests: {53_549, 6}]},
    {9306, 40_358, [use: 54_885, walk: 17_791]},
    {9312, 40_376, [marks: {55_024, 4}, marks: {55_025, 1}]},
    {9351, 41_149, [kill: 25_967, kill: 25_968, kill: 25_970]},
    {9543, 48_611, [kill: 54_856]},
    {9544, 48_446, [use: 62_391, use: 62_392, use: 62_393]}
  ]

  test "every collecting imbuement offered is done from the item worn to its bonus", ctx do
    assert Enum.sort(Imbuements.collecting()) == @collecting |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort()

    for {quest, item_id, steps} <- @collecting do
      assert [{^quest, reward} | _] = Imbuements.steps(item_id)
      assert reward > 0
      item = wear_item(ctx.character, item_id)
      {info, _} = PlayerQuests.imbuements_changed(of_its_faction(ctx.info, quest))
      assert state_of(info, quest) == QuestLog.state(:accepted), "#{quest} is not given"

      info = Enum.reduce(steps, info, &do_step/2)

      assert state_of(info, quest) == QuestLog.state(:completed), "#{quest} is not done by #{inspect(steps)}: #{inspect(PlayerQuests.quest_log(info).quests[quest])}"
      assert progress(item) == 1
      assert info.imbued

      assert Imbuements.budgets(item_id, 1) != %{} or Imbuements.spells(item_id, 1) != [],
             "#{quest} gives the wearer nothing"

      Repo.delete!(item)
    end
  end

  test "the creatures and objects of the collecting imbuements stand in the world" do
    placed = Map.merge(placed_units(), Enum.frequencies(designed_units()), fn _unit, a, b -> a + b end)

    # (the bosses of 9351 are units of the adventure's kit)
    # Four objects serve 9276 together.
    west_glen = Enum.map([53_556, 53_558, 53_568, 53_569], &Map.get(placed, &1, 0))
    assert Enum.sum(west_glen) >= 18
    assert 0 not in west_glen

    for {quest, _item, steps} <- @collecting, quest not in [9276, 9351], {how, unit} <- steps, how != :walk do
      # As many objects as the step asks for, each used once.
      {:ok, info} = BezgelorWorld.Quest.Info.get(quest)

      {unit, least} =
        case {how, unit} do
          {:nests, {nest, places}} -> {nest, places}
          {:marks, {object, places}} -> {object, places}
          {:use, object} -> {object, hd(info.objectives).count}
          {:kill, creature} -> {creature, 1}
        end
      assert Map.get(placed, unit, 0) >= least, "#{quest}: #{Map.get(placed, unit, 0)} of #{unit}"
    end
  end

  test "the ten nests of Eager Egg Hunt hold its sixteen eggs, and it takes them all", ctx do
    wear_item(ctx.character, 40_216)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    nests = List.duplicate(53_548, 4) ++ List.duplicate(53_549, 6)

    info =
      nests
      |> Enum.with_index()
      |> Enum.reduce(info, fn {nest, n}, info ->
        assert state_of(info, 9304) == QuestLog.state(:accepted), "done after #{n} nests"
        {info, _} = PlayerQuests.activated(info, nest, {{nest, [n]}, 60_000}, n)

        # The hidden step counts nests, the visible one eggs.
        assert PlayerQuests.quest_log(info).quests[9304].objectives ==
                 [nests |> Enum.take(n + 1) |> Enum.map(&BezgelorWorld.Quest.ObjectiveRules.pieces/1) |> Enum.sum(), n + 1]

        info
      end)

    assert state_of(info, 9304) == QuestLog.state(:completed)
  end

  test "The Secret of Kel takes each of its four altars once, and its chest only after them",
       ctx do
    item = wear_item(ctx.character, 40_376)
    {info, _} = PlayerQuests.imbuements_changed(of_its_faction(ctx.info, 9312))

    use_one = fn info, unit, n ->
      info |> PlayerQuests.activated(unit, {{unit, [n]}, 60_000}, n) |> elem(0)
    end

    # The chest first, three altars, and one of them again: the step is not done, and the chest does not count.
    info =
      Enum.reduce(
        [{55_025, 0}, {55_024, 0}, {55_024, 1}, {55_024, 2}, {55_024, 2}, {55_025, 0}],
        info,
        fn {unit, n}, info -> use_one.(info, unit, n) end
      )

    assert state_of(info, 9312) == QuestLog.state(:accepted)
    assert [3, 0] = PlayerQuests.quest_log(info).quests[9312].objectives
    assert progress(item) == 0

    info = info |> use_one.(55_024, 3) |> use_one.(55_025, 0)
    assert state_of(info, 9312) == QuestLog.state(:completed)
    assert progress(item) == 1
  end

  test "the four altars of The Secret of Kel have a bit each, and its challenge counts them" do
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(22)
    altars = Enum.filter(captured, &(&1.creature_id == 55_024))
    assert length(altars) == 4

    bits =
      altars |> BezgelorWorld.Quest.ChecklistIndex.assign() |> Enum.map(& &1.quest_checklist_idx)

    assert Enum.sort(bits) == [0, 1, 2, 3]

    {:ok, challenge} = BezgelorData.Store.get(:challenges, 1061)
    assert challenge.challengeTypeEnum == 7
    {:ok, group} = BezgelorData.Store.get(:target_groups, challenge.target)
    assert group.data0 == 55_024
  end

  test "an imbuement whose reward is an item special gives the wearer its spell", ctx do
    item = wear_item(ctx.character, 40_299)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    do_step({:kill, 34_838}, info)

    assert [spell] = Imbuements.spells(40_299, progress(item))
    assert Imbuements.spells(40_299, 0) == []

    # The zone puts it on as it does a rune set's (`EquipmentRefresh.sync_set_spells/4`).
    BezgelorDb.WornCache.invalidate(ctx.character.id)
    state = BezgelorWorld.EquipmentRefresh.sync_set_spells(%{player_info: %{7 => %{character: ctx.character}}}, 7)
    assert state.player_info[7].set_spells == [spell]
    assert_received {:spec_auras, 7, [], [^spell]}
  end

  test "an item with a second imbuement on offer asks for it once the first is done", ctx do
    # Two imbuements of kills, for level 17.
    [{first, _}, {second, _} | _] = Imbuements.steps(15_052)
    assert Imbuements.supported?(first) and Imbuements.supported?(second)

    item = wear_item(ctx.character, 15_052)
    {:ok, _} = Inventory.set_imbuement_progress(item.id, 1)
    info = %{ctx.info | character: %{ctx.info.character | level: 50}}

    {info, _} = PlayerQuests.imbuements_changed(info)
    assert state_of(info, first) == nil
    assert state_of(info, second) == QuestLog.state(:accepted)
  end

  describe "The Bronze Age (9558), the Genesis Key's first imbuement" do
    @bronze_age 9558
    @medals 18_251

    test "either side's key gives it, and the four dungeons, one each, finish it", ctx do
      for key <- [83_765, 83_766] do
        item = wear_item(ctx.character, key)
        info = %{ctx.info | character: %{ctx.info.character | level: 50}}
        {info, _} = PlayerQuests.imbuements_changed(info)
        assert state_of(info, @bronze_age) == QuestLog.state(:accepted), "key #{key}"

        info = Enum.reduce(0..2, info, &mark(&2, &1))
        assert state_of(info, @bronze_age) == QuestLog.state(:accepted)
        assert progress(item) in [nil, 0]

        info = mark(info, 3)
        assert state_of(info, @bronze_age) == QuestLog.state(:completed)
        assert progress(item) == 1

        # The next of the key's four is not on offer.
        {info, _} = PlayerQuests.imbuements_changed(info)
        assert Enum.all?(PlayerQuests.quest_log(info).quests, fn {_id, q} -> q.state != QuestLog.state(:accepted) end)

        Repo.delete!(item)
        BezgelorDb.WornCache.invalidate(ctx.character.id)
      end
    end

    test "the same dungeon again counts for nothing", ctx do
      wear_item(ctx.character, 83_766)
      info = %{ctx.info | character: %{ctx.info.character | level: 50}}
      {info, _} = PlayerQuests.imbuements_changed(info)

      info = Enum.reduce([1, 1, 1, 1, 1], info, &mark(&2, &1))
      quest = PlayerQuests.quest_log(info).quests[@bronze_age]
      assert quest.objectives == [1]
      {:ok, %{objectives: [step]}} = Info.get(@bronze_age)
      assert QuestLog.wire_progress(quest, step, 0) == 0b10
    end

    test "a dungeon done without the key worn does not count", ctx do
      item = wear_item(ctx.character, 83_766)
      info = %{ctx.info | character: %{ctx.info.character | level: 50}}
      {info, _} = PlayerQuests.imbuements_changed(info)

      Repo.delete!(item)
      BezgelorDb.WornCache.invalidate(ctx.character.id)

      assert PlayerQuests.quest_log(mark(info, 0)).quests[@bronze_age].objectives == [0]
    end

    defp mark(info, dungeon), do: info |> PlayerQuests.objective_marked(@medals, dungeon) |> elem(0)
  end

  test "the server sets off the proc of every item special an imbuement on offer gives" do
    items = for row <- BezgelorData.Store.list(:item_imbuement_links), Imbuements.offered?(row.id), do: row.id
    spells = items |> Enum.flat_map(&Imbuements.spells(&1, 15)) |> Enum.uniq()
    assert length(spells) >= 5

    for spell <- spells do
      procs = for e <- BezgelorData.Store.get_spell4_effects(spell), e.effectType == 14, do: e
      assert procs != []

      for row <- procs do
        aura = %{spell4_id: spell, effect_id: Map.get(row, :id) || row[:ID], proc: %{trigger: Map.get(row, :dataBits00) || 0, spell4_id: row.dataBits01}}
        assert BezgelorWorld.Spell.Procs.listens?(aura), "#{spell}: trigger #{aura.proc.trigger}"
      end
    end
  end

  test "the walk of An Earnest Request does not count without the item worn", ctx do
    item = wear_item(ctx.character, 40_358)
    {info, _} = PlayerQuests.imbuements_changed(of_its_faction(ctx.info, 9306))
    assert state_of(info, 9306) == QuestLog.state(:accepted)
    info = do_step({:use, 54_885}, info)
    item |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()
    BezgelorDb.WornCache.invalidate(ctx.character.id)

    info = do_step({:walk, 17_791}, info)
    assert state_of(info, 9306) == QuestLog.state(:accepted)
    assert progress(item) == 0
  end

  test "a pickup without the item worn does not count", ctx do
    item = wear_item(ctx.character, 40_299)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    item |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()
    BezgelorDb.WornCache.invalidate(ctx.character.id)

    assert PlayerQuests.kill_drops(info, 34_838, nil) == []
    {info, _} = PlayerQuests.virtual_looted(info, 999, 36, :kill)
    assert state_of(info, 9281) == QuestLog.state(:accepted)
    assert progress(item) == 0
  end

  # A hundred kills, their bags picked up, or a hundred objects used one after another: more than any step takes.
  defp do_step({:use, unit}, info),
    do: Enum.reduce(1..100, info, fn n, info -> info |> PlayerQuests.activated(unit, {{unit, [n]}, 60_000}) |> elem(0) end)

  defp do_step({:nests, {nest, places}}, info),
    do: Enum.reduce(1..places, info, fn n, info -> info |> PlayerQuests.activated(nest, {{nest, [n]}, 60_000}) |> elem(0) end)

  defp do_step({:marks, {object, places}}, info),
    do:
      Enum.reduce(1..places, info, fn n, info ->
        info |> PlayerQuests.activated(object, {{object, [n]}, 60_000}, n - 1) |> elem(0)
      end)

  defp do_step({:walk, objective}, info), do: info |> PlayerQuests.objective_advanced(objective, 1) |> elem(0)

  # (nothing more is killed once the last piece is picked up: the next kill would finish the imbuement too)
  defp do_step({:kill, unit}, info) do
    Enum.reduce(1..100, info, fn _, info ->
      if Enum.all?(PlayerQuests.quest_log(info).quests, fn {_id, quest} -> quest.state != QuestLog.state(:accepted) end) do
        info
      else
        bags = PlayerQuests.kill_drops(info, unit, nil)
        {info, _} = PlayerQuests.creature_killed(info, unit)
        Enum.reduce(bags, info, fn {id, n}, info -> info |> PlayerQuests.virtual_looted(id, n, :kill) |> elem(0) end)
      end
    end)
  end

  defp placed_units do
    for world <- BezgelorData.Store.get_all_spawn_zones(),
        spawn <- world.creature_spawns ++ Map.get(world, :object_spawns, []),
        reduce: %{},
        do: (acc -> Map.update(acc, spawn.creature_id, 1, &(&1 + 1)))
  end

  defp designed_units do
    for {_world, spawns} <- BezgelorWorld.DesignedSpawns.all(), spawn <- spawns, do: spawn.creature_id
  end

  # Some of the quests are for one faction (Quest2 `questPlayerFactionEnum`: 0 Exile, 1 Dominion, 2 both).
  defp of_its_faction(info, quest) do
    {:ok, row} = BezgelorWorld.Quest.Info.get(quest)
    faction = if BezgelorWorld.Quest.Info.field(row, :questPlayerFactionEnum) == 1, do: 166, else: 167
    put_in(info.character, Map.put(info.character, :faction_id, faction))
  end

  defp state_of(info, quest), do: QuestLog.quest_state(PlayerQuests.quest_log(info), quest)

  defp wear_item(character, item_id) do
    item =
      Repo.insert!(%InventoryItem{character_id: character.id, item_id: item_id, container_type: :equipped, slot: 16})

    BezgelorDb.WornCache.invalidate(character.id)
    item
  end

  test "a kill without the item worn does not count", ctx do
    item = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    item |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()

    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)

    assert quest_state(info) == QuestLog.state(:accepted)
    assert progress(item) == 0
  end

  test "another item with the same imbuement gets the quest again", ctx do
    first = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)
    first |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()

    second = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(info)
    assert quest_state(info) == QuestLog.state(:accepted)

    {_info, _} = PlayerQuests.creature_killed(info, @ultrabot)
    assert progress(first) == 1
    assert progress(second) == 1
  end

  test "a done item asks for nothing more", ctx do
    item = wear(ctx.character)
    item |> Ecto.Changeset.change(imbuement_progress: 1) |> Repo.update!()

    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    assert quest_state(info) == nil
  end
end
