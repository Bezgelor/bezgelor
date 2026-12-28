defmodule BezgelorWorld.Quest.PrimalCrystalsTest do
  @moduledoc """
  The primal crystals of Tanglevine Village (Farside), "Power Denied" (7728; GitHub #3470, report 3847: the crystals
  could not be harvested) and its Dominion twin "Cut Off the Source" (7729), as a recording of the retail quest shows them
  (https://www.youtube.com/watch?v=4euUaA8luac&t=1689). `BezgelorWorld.Scripts.PrimalCrystals`,
  `BezgelorWorld.Zone.QuestCrystals`.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 1421 can take minutes to load on a loaded machine.
  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PrimalCrystals
  alias BezgelorWorld.Zone.Loot

  # {step, the unit that breaks, the crystal seen, its places, its buff}
  @crystals [
    {0, 38_425, 38_448, [{1194.6, -960.1, -1397.6}, {1202.0, -965.5, -1672.5}], 45_028},
    {1, 38_445, 38_449, [{1096.2, -957.3, -1505.5}, {1095.7, -959.0, -1585.3}], 45_029},
    {2, 38_446, 38_450, [{1013.9, -947.8, -1469.7}, {1025.6, -948.7, -1623.1}], 45_030}
  ]

  # {quest, who calls, the calls of the three steps}
  @quests [
    {7728, 37_897, {407_138, 407_156, 407_155}},
    {7729, 37_898, {407_899, 407_897, 407_898}}
  ]

  setup do
    zone =
      start_zone(
        world_id: 1421,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [38_448, 38_449, 38_450], PrimalCrystals, nil}],
        load_timeout: 240_000
      )

    {:ok, id: 86_000 + 10 * System.unique_integer([:positive]), zone: zone}
  end

  defp player(c, quest, objectives, position, n \\ 0) do
    id = c.id + n
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    enter(c.zone, connection(),
      id: id,
      position: position,
      character: [level: 29],
      health: 5_000_000
    )
  end

  defp objectives(c, quest, n), do: MemoryStore.dump(c.id + n).quests[quest].objectives

  defp off({x, y, z}, metres), do: {x + metres, y, z}

  defp zone_state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))

  defp fragments(c) do
    for {_, %{drop: %{kind: :virtual} = drop, members: [guid]}} <- zone_state(c.zone).loot.drops,
        do: {guid, drop.item_id, drop.count}
  end

  defp calls(c, guid) do
    for {_, {:talking_head, ^guid, {:text, text, caller}}} <- actions(c.zone), do: {text, caller}
  end

  defp buffed?(c, guid, buff),
    do: Enum.any?(Instance.spell_state(c.zone, guid).auras, &(&1.spell4_id == buff))

  test "at each place the unit that breaks stands in a crystal of the client's map, which has a unit of its own",
       c do
    props =
      for {_step, unit, seen, places, _buff} <- @crystals, place <- places do
        assert [_] = creatures_of(c.zone, unit, place, 3.0)
        assert [%{spawn_def: %{active_prop_id: prop}}] = creatures_of(c.zone, seen, place, 5.0)
        prop
      end

    assert Enum.sort(props) == [2_326_633, 2_326_634, 2_326_636, 2_326_637, 2_326_638, 2_326_639]
  end

  test "coming near brings the call and the crystal's buff, leaving takes the buff off", c do
    for {{quest, caller, texts}, q} <- Enum.with_index(@quests),
        {step, _unit, _seen, [place | _], buff} <- @crystals do
      guid = player(c, quest, [0, 0, 0], off(place, 60.0), 3 * q + step)
      Process.sleep(600)
      assert calls(c, guid) == []

      Instance.player_moved(c.zone, guid, off(place, 20.0), nil)
      assert eventually(fn -> calls(c, guid) == [{elem(texts, step), caller}] end, 5_000)
      assert eventually(fn -> buffed?(c, guid, buff) end, 5_000)

      Instance.player_moved(c.zone, guid, off(place, 60.0), nil)
      assert eventually(fn -> not buffed?(c, guid, buff) end, 5_000)
    end

    assert script_errors(c.zone) == []
  end

  test "a player whose step was begun when a crystal gave one fragment gets both", c do
    {_, _, _, [place | _], buff} = hd(@crystals)
    guid = player(c, 7728, [3, 2, 1], off(place, 60.0))
    Instance.player_moved(c.zone, guid, off(place, 20.0), nil)
    assert eventually(fn -> buffed?(c, guid, buff) end, 5_000)
    assert calls(c, guid) == [{407_138, 37_897}]
  end

  test "a player who has done the crystal's step gets neither", c do
    {_, _, _, [place | _], _} = hd(@crystals)
    guid = player(c, 7728, [10, 0, 0], off(place, 60.0))
    Instance.player_moved(c.zone, guid, off(place, 20.0), nil)
    Process.sleep(1_500)
    assert calls(c, guid) == [] and Enum.all?(45_028..45_030, &(not buffed?(c, guid, &1)))
  end

  test "fragments fall as it is mined and count for nothing; its break does the whole step", c do
    for {{quest, _, _}, q} <- Enum.with_index(@quests),
        {step, unit, _seen, places, _buff} <- @crystals do
      # (a place for each quest: a broken crystal is away for a while)
      place = Enum.at(places, q)
      n = 3 * q + step
      guid = player(c, quest, [0, 0, 0], off(place, 5.0), n)
      [%{entity: node}] = creatures_of(c.zone, unit, place, 3.0)
      item = 443 + step

      assert {:ok, :damaged, _} =
               Instance.damage_creature(c.zone, node.guid, guid, ceil(node.max_health * 0.35))

      assert Enum.count(fragments(c), &(&1 == {guid, item, 1})) == 3
      assert objectives(c, quest, n) == [0, 0, 0]

      # (each thrown its own way: the client goes by the unit's facing)
      yaws =
        for {_, %{members: [^guid]} = d} <- zone_state(c.zone).loot.drops,
            do: elem(Loot.pinata_create(d).rotation, 0)

      assert length(Enum.uniq(yaws)) == 3

      Instance.loot(c.zone, guid, :vacuum)
      assert eventually(fn -> {guid, item, 1} not in fragments(c) end, 5_000)
      assert objectives(c, quest, n) == [0, 0, 0]

      assert {:ok, :killed, _} =
               Instance.damage_creature(c.zone, node.guid, guid, node.max_health)

      # (what is left of them falls with the break, and goes about a second later)
      assert Enum.count(fragments(c), &(&1 == {guid, item, 1})) == 7

      done = List.replace_at([0, 0, 0], step, 10)
      assert eventually(fn -> objectives(c, quest, n) == done end, 5_000)
      assert eventually(fn -> {guid, item, 1} not in fragments(c) end, 5_000)
    end
  end

  test "a crystal broken by somebody without the step takes the miner's fragments with it", c do
    {_, unit, _, [place | _], _} = hd(@crystals)
    miner = player(c, 7728, [0, 0, 0], off(place, 5.0))
    other = player(c, 7728, [10, 0, 0], off(place, 5.0), 1)
    [%{entity: node}] = creatures_of(c.zone, unit, place, 3.0)
    Instance.damage_creature(c.zone, node.guid, miner, ceil(node.max_health * 0.35))
    assert length(fragments(c)) == 3

    assert {:ok, :killed, _} =
             Instance.damage_creature(c.zone, node.guid, other, node.max_health)

    assert eventually(fn -> fragments(c) == [] end, 5_000)
    assert objectives(c, 7728, 0) == [0, 0, 0]
  end

  test "a player without the step gets no fragments", c do
    {_, unit, _, [place | _], _} = hd(@crystals)
    guid = player(c, 7728, [10, 0, 0], off(place, 5.0))
    [%{entity: node}] = creatures_of(c.zone, unit, place, 3.0)
    Instance.damage_creature(c.zone, node.guid, guid, div(node.max_health, 2))
    assert fragments(c) == []
  end
end
