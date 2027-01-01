defmodule BezgelorWorld.Quest.MoodooVoodooTest do
  @moduledoc """
  "Moodoo Voodoo" (6667, Darkloam Hollow; GitHub #2964, report 3472): the Mudcrawler Bones. A pile (30959) counts one
  to three by itself and flies to the player as a gold orb; a Garr or a Bonecaller leaves one or two to pick up. The
  Fetish's window and its use are in `BezgelorWorld.Quest.QuestAbilityLinksTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, PlayerQuests}

  @quest 6667
  @world 51
  @pile 30_959
  # A pile with no hostile creature near: the nearest stands 44 m away.
  @quiet_pile {1683.3, -960.0, -2132.2}
  @bonecaller 30_242
  @ripjaw 31_846
  @bones 144

  setup do
    id = 96_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp bones_step do
    {:ok, info} = Info.get(@quest)
    Enum.find(info.objectives, &(&1.data == @bones))
  end

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp grants(packets) do
    for {:server_loot_grant, data} <- packets do
      {fields, _} =
        Enum.map_reduce(1..6, PacketReader.new(data), fn _, r ->
          {:ok, n, r} = PacketReader.read_bits(r, 32)
          {n, r}
        end)

      [owner, looter, loot_unit, type, item, amount] = fields

      %{
        owner: owner,
        looter: looter,
        loot_unit: loot_unit,
        type: type,
        item: item,
        amount: amount
      }
    end
  end

  test "a pile holds one to three bones, a kill leaves one or two" do
    draws = fn fun ->
      for r <- [0.0, 0.34, 0.5, 0.67, 0.999], uniq: true, do: fun.(fn -> r end)
    end

    assert Enum.sort(draws.(&KillDrops.collected_pieces(@pile, &1))) == [1, 2, 3]
    refute KillDrops.use_leaves?(bones_step(), @pile)

    for creature <- [@bonecaller, @ripjaw],
        do: assert(Enum.sort(draws.(&KillDrops.bags(bones_step(), creature, &1))) == [[1], [2]])

    assert KillDrops.collected_pieces(@bonecaller) == nil
  end

  # A player with one accepted quest, for `PlayerQuests.activated/5`. No character id: nothing is read from the bags.
  defp info(quest, objectives) do
    entry = %{id: quest, state: 1, flags: 2, objectives: objectives, checklist: %{}, reset: nil}

    %{
      guid: 9_001,
      character: %{id: nil, level: 50, race: 1, class: 1, faction_id: 167},
      quests: QuestLog.new([entry])
    }
  end

  # The counts of `quest` after one use of `creature`, and whether an orb flies.
  defp use_unit(quest, objectives, creature) do
    {info, out} = PlayerQuests.activated(info(quest, objectives), creature, nil, nil, 77)
    {info.quests.quests[quest].objectives, Enum.any?(out, &match?({:player, :server_loot_grant, _}, &1))}
  end

  test "each use of a pile counts what the row draws" do
    :rand.seed(:exsss, {6667, 10_482, 144})

    counts =
      for _ <- 1..60, uniq: true do
        assert {[pieces, 0, 0, 0], true} = use_unit(@quest, [0, 0, 0, 0], @pile)
        pieces
      end

    assert Enum.sort(counts) == [1, 2, 3]
  end

  test "no orb from a unit that is not a CollectableUnit, nor for a hidden step" do
    # Aquaplasm Sample (CreationTypeEnum 0), step 17881 of quest 9374.
    {:ok, vents} = Info.get(9374)
    index = Enum.find_index(vents.objectives, &(&1.id == 17_881))
    zeros = Enum.map(vents.objectives, fn _ -> 0 end)
    assert {counts, false} = use_unit(9374, zeros, 59_003)
    assert Enum.at(counts, index) > 0

    # Ravenok Egg (a CollectableUnit), the hidden step 7081 of quest 4975.
    {:ok, eggs} = Info.get(4975)
    index = Enum.find_index(eggs.objectives, &(&1.id == 7081))
    assert Info.hidden?(Enum.at(eggs.objectives, index))
    zeros = Enum.map(eggs.objectives, fn _ -> 0 end)
    assert {counts, false} = use_unit(4975, zeros, 19_277)
    assert Enum.at(counts, index) > 0
  end

  test "a pile counts as it is collected and flies to the player, once", %{id: id} do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 888_000 + System.unique_integer([:positive]),
        scripts: []
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0],
      checklist: %{},
      reset: nil
    })

    [pile] = creatures_of(zone, @pile, @quiet_pile, 4.0)
    unit = pile.entity.guid

    guid =
      enter(zone, connection(),
        id: id,
        position: pile.entity.position,
        character: [level: 8, faction_id: 167, race: 1]
      )

    collect_packets(300)

    Instance.activate_unit(zone, guid, unit)
    assert eventually(fn -> hd(objectives(id)) > 0 end, 8_000)
    packets = collect_packets(1_500)

    assert [pieces, 0, 0, 0] = objectives(id)
    assert pieces in 1..3

    # LootItemType 6, VirtualItem. No unit has the grant's own id: the client would destroy that unit.
    assert [
             %{
               owner: ^unit,
               looter: ^guid,
               type: 6,
               item: @bones,
               amount: ^pieces,
               loot_unit: loot_unit
             }
           ] = grants(packets)

    refute loot_unit in [0, unit, guid]

    # The tracker moves first, then the orb flies.
    ops = Enum.map(packets, &elem(&1, 0))

    assert Enum.find_index(ops, &(&1 == :server_quest_objective_update)) <
             Enum.find_index(ops, &(&1 == :server_loot_grant))

    Instance.activate_unit(zone, guid, unit)
    assert grants(collect_packets(4_500)) == []
    assert objectives(id) == [pieces, 0, 0, 0]
  end
end
