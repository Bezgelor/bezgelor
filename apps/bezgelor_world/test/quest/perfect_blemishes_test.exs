defmodule BezgelorWorld.Quest.PerfectBlemishesTest do
  @moduledoc """
  "Perfect Blemishes" (9002, Dominion) and "Components for Life" (8994, Exile), Blighthaven: a Terrain Tremor in a hole
  brings parasites and a Grimwort, whose samples are the quest's (`BezgelorWorld.Scripts.TerrainTremors`, GitHub #3428).
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Stage do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_load(_ctx), do: [{:spawn, 52_619, {0.0, 0.0, 0.0}, %{tag: :hole}}]
  end

  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Scripts.TerrainTremors
  alias BezgelorWorld.Why.Objective
  alias BezgelorWorld.Zone.Instance

  @hole 52_619
  @tremor 52_628
  @broken 52_695
  @base 52_631
  @grimwort 52_647
  @parasite 53_452
  @samples 931
  @origin {0.0, 0.0, 0.0}

  @scripts [
    {:map, :all, Stage, nil},
    {:map, :all, TerrainTremors, nil},
    {:creature, 52_619, TerrainTremors.Hole, nil},
    {:creature, 52_631, TerrainTremors.Base, nil}
  ]

  # The markers of the collect steps: {x, z, radius}.
  @markers %{
    8994 => [{1603.6, -4905.7, 64.4}, {1400.2, -4923.9, 58.7}],
    9002 => [{1491.7, -5277.8, 52.0}, {1341.2, -5164.7, 44.4}]
  }

  defp accept(id, quest),
    do:
      MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

  defp objectives(id, quest), do: MemoryStore.dump(id).quests[quest].objectives

  defp units(zone, creature), do: creatures_of(zone, creature, @origin)

  defp stage(quest, faction) do
    id = System.unique_integer([:positive]) + 3_428_000
    accept(id, quest)
    zone = start_zone(scripts: @scripts)

    guid =
      enter(zone, connection(),
        id: id,
        position: {2.0, 0.0, 0.0},
        health: 1_000_000,
        character: [level: 50, faction_id: faction]
      )

    collect_packets(200)
    %{id: id, zone: zone, guid: guid}
  end

  # The window of two taps, answered as the client does: started, then the result.
  defp tap(zone, guid, result) do
    [hole] = units(zone, @hole)
    Instance.activate_unit(zone, guid, hole.entity.guid, :cast, 1)
    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 3_000
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, result)
    hole.entity.guid
  end

  defp in_combat?({world, instance}, guid),
    do:
      MapSet.member?(:sys.get_state(Instance.via_tuple(world, instance)).players_in_combat, guid)

  # Does a bit-packed packet hold the 32-bit number, at whatever bit it begins?
  defp holds?(packet, number) do
    bits = :binary.decode_unsigned(packet, :little)

    Enum.any?(
      0..(bit_size(packet) - 32),
      &(rem(div(bits, Integer.pow(2, &1)), 0x1_0000_0000) == number)
    )
  end

  defp bags({world, instance}) do
    drops = Instance.loot_list(GenServer.whereis(Instance.via_tuple(world, instance))).drops
    Enum.filter(drops, &(&1.drop.kind == :virtual))
  end

  for {quest, faction} <- [{9002, 166}, {8994, 167}] do
    test "quest #{quest}: from the hole to the samples" do
      %{id: id, zone: zone, guid: guid} = stage(unquote(quest), unquote(faction))
      tap(zone, guid, 1)

      assert eventually(fn -> length(units(zone, @tremor)) == 1 end, 2_000)

      assert eventually(fn -> objectives(id, unquote(quest)) == [1, 0] end, 2_000),
             inspect(objectives(id, unquote(quest)))

      assert units(zone, @parasite) == []

      assert eventually(fn -> length(units(zone, @parasite)) == 2 end, 6_000)

      assert eventually(
               fn -> Enum.all?(units(zone, @parasite), &(&1.ai.target_guid == guid)) end,
               2_000
             )

      # Living Grounds, Stage 1, shows its icon at once, with the 6 s it has left.
      <<cast::little-32, _::binary>> = await_spell_start(55_075)
      assert_receive {:sent, :server_spell_go, <<^cast::little-32, _::binary>> = go, _}, 500
      assert holds?(go, 6_000)
      assert units(zone, @base) == []

      assert eventually(fn -> length(units(zone, @base)) == 1 end, 8_000)
      assert units(zone, @grimwort) == []
      assert eventually(fn -> length(units(zone, @grimwort)) == 1 end, 3_000)

      # The parasites are the fight: the Grimwort, not hit yet, and the invisible Base hold nobody in combat.
      for parasite <- units(zone, @parasite),
          do: damage(zone, parasite.entity.guid, guid, 10_000_000)

      assert eventually(fn -> not in_combat?(zone, guid) end, 10_000)
      assert [_] = units(zone, @base)
      left = Enum.filter(bags(zone), &(&1.creature_id == @parasite))
      assert Enum.all?(left, &(&1.drop.count == 1))

      [grimwort] = units(zone, @grimwort)
      assert_in_delta grimwort.entity.max_health, 3_711, 40
      damage(zone, grimwort.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(zone) -- left) == 1 end, 3_000)

      assert [%{creature_id: @grimwort, drop: %{item_id: @samples, count: 7}} = bag] =
               bags(zone) -- left

      Instance.loot(zone, guid, {:loot_item, bag.id})

      assert eventually(fn -> objectives(id, unquote(quest)) == [1, 7] end, 3_000),
             inspect(objectives(id, unquote(quest)))

      assert script_errors(zone) == []
    end
  end

  test "a missed tap breaks the Tremor, and the hole can be used again" do
    %{id: id, zone: zone, guid: guid} = stage(9002, 166)
    hole = tap(zone, guid, 0)

    assert eventually(fn -> length(units(zone, @broken)) == 1 end, 2_000)
    assert objectives(id, 9002) == [0, 0]
    # The broken Tremor holds the hole: a press starts no cast.
    collect_packets(100)
    Instance.activate_unit(zone, guid, hole, :cast, 1)
    refute_receive {:sent, :server_spell_start, _, _}, 1_000
    assert eventually(fn -> units(zone, @broken) == [] end, 13_000)
    assert [%{entity: %{guid: ^hole}}] = units(zone, @hole)

    assert units(zone, @tremor) == [] and units(zone, @parasite) == [] and
             units(zone, @base) == []

    tap(zone, guid, 1)
    assert eventually(fn -> objectives(id, 9002) == [1, 0] end, 2_000)
    assert script_errors(zone) == []
  end

  test "a used hole goes with its Tremor and comes back" do
    %{zone: zone, guid: guid} = stage(9002, 166)
    old = tap(zone, guid, 1)
    assert eventually(fn -> length(units(zone, @tremor)) == 1 end, 2_000)
    assert [_] = units(zone, @hole)
    assert eventually(fn -> units(zone, @hole) == [] and units(zone, @tremor) == [] end, 13_000)
    assert {:back, old} in script(zone, "TerrainTremors").timers
    trigger(zone, "TerrainTremors", :on_timer, [{:back, old}, @origin])
    assert eventually(fn -> length(units(zone, @hole)) == 1 end, 2_000)

    [placed | _] =
      Enum.filter(BezgelorWorld.DesignedSpawns.for_world(1061), &(&1.creature_id == @hole))

    [hole] = units(zone, @hole)
    assert hole.spawn_def.entity_type == placed.entity_type
    assert script_errors(zone) == []
  end

  test "/c why says what the collect step counts" do
    for quest <- [8994, 9002] do
      open = QuestLog.new([%{id: quest, state: 1, objectives: [1, 0]}])

      {:ok, why} =
        Objective.explain(quest, 1, BezgelorWorld.WhyFixtures.snap(%{level: 50, log: open}))

      assert Enum.any?(Objective.lines(why), &(&1 =~ "Use a hole")), inspect(Objective.lines(why))
    end
  end

  test "using a hole gives no sample; the Grimwort and its parasites do" do
    groups = MapSet.new(Relations.target_groups(@hole))

    for {quest, step, deploy} <- [{9002, 16_512, 16_511}, {8994, 16_322, 16_261}] do
      # The quest's own objectives: a bare table row names no TargetGroup, and nothing would match it.
      {:ok, info} = Info.get(quest)
      collect = Enum.find(info.objectives, &(&1.id == step))
      first = Enum.find(info.objectives, &(&1.id == deploy))
      assert collect.target_group in groups
      refute ObjectiveRules.matches?(collect, {:activate, @hole}, groups)
      assert ObjectiveRules.matches?(first, {:activate, @hole}, groups)
      assert KillDrops.bags(collect, @grimwort) == [7]
      assert KillDrops.bags(collect, @parasite, fn -> 0.0 end) == []
      assert KillDrops.bags(collect, @parasite, fn -> 0.99 end) == [1]
    end
  end

  test "holes stand on the markers of both quests, and nothing that comes out of them stands about" do
    spawns = BezgelorWorld.DesignedSpawns.for_world(1061)
    holes = Enum.filter(spawns, &(&1.creature_id == @hole))
    assert length(holes) == 53
    refute Enum.any?(spawns, &(&1.creature_id in [@tremor, @broken, @base, @grimwort, @parasite]))

    for {quest, markers} <- @markers do
      near = Enum.count(holes, fn hole -> Enum.any?(markers, &near?(hole, &1)) end)
      assert near >= 12, "quest #{quest} has #{near}"
    end
  end

  test "the other quests that share a creature have units at their own markers too" do
    # {quest, world, creatures, count, markers}: Friend or Foe? 9001 / What's That Blue Thing Doing Here? 9009 and the
    # two Backed Into A Corner.
    for {quest, world, creatures, count, markers} <- [
          {9001, 1061, [54_222, 54_328], 8, [{1873.6, -4885.0, 120.0}]},
          {9009, 1061, [54_222, 54_328], 8, [{1714.8, -5339.4, 110.0}]},
          {8241, 51, [42_664], 10, [{719.6, 2543.1, 100.0}, {599.8, 2447.3, 124.4}]}
        ] do
      units =
        Enum.filter(BezgelorWorld.DesignedSpawns.for_world(world), &(&1.creature_id in creatures))

      near = Enum.count(units, fn unit -> Enum.any?(markers, &near?(unit, &1)) end)
      assert near == count, "quest #{quest} has #{near}"
    end
  end

  defp near?(%{position: at}, {mx, mz, radius}) do
    [x, _, z] = if is_tuple(at), do: Tuple.to_list(at), else: at
    :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) <= radius + 15
  end
end
