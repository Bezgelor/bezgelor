defmodule BezgelorWorld.Path.SettlerNodesTest do
  @moduledoc """
  The rules of Settler resource nodes (`BezgelorWorld.Path.SettlerNodes`) on the client's tables and the captured world: what
  a node gives, who may take it, how much it gives, and which zones have enough captured ones.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Path.SettlerNodes

  @settler 1

  # Farside (world 1421): its three resources, a depot of the Surface (hub 163) and one of the Bio-Domes (hub 228).
  @rock 14_406
  @fuel_cell 14_418
  @plating 14_419
  @surface {4384.0, -714.0, -5631.0}
  @bio_domes {4434.0, -940.0, -1337.0}

  # Galeras (world 51): where the player of the report stood (hub 24), and a depot of hub 21, whose resources are the other
  # way round.
  @clay 14_403
  @steel 14_404
  @crosswind {5930.3, -899.6, -2310.0}

  defp player(path, level), do: %{path: %{active: path}, character: %{level: level}}

  # The captured nodes of a world, `{creature, item, position}`.
  defp captured(world_id) do
    nodes = PathData.settler_nodes()
    {:ok, zone} = Store.get_creature_spawns(world_id)

    for spawn <- zone.creature_spawns ++ zone.object_spawns,
        %{item: item} <- [nodes[spawn.creature_id]] do
      [x, y, z] = spawn.position
      {spawn.creature_id, item, {x, y, z}}
    end
  end

  describe "what" do
    test "every node of the captured world gives the item it is named after" do
      plain = fn text_id ->
        text_id
        |> BezgelorData.Names.text()
        |> String.split("{")
        |> hd()
        |> String.downcase()
        |> String.replace(~r/[^a-z]/, "")
      end

      for {creature_id, %{item: item}} <- PathData.settler_nodes() do
        {:ok, creature} = Store.get_creature_full(creature_id)
        {:ok, row} = Store.get(:items, item)
        name = plain.(creature.localizedTextIdName)
        item_name = plain.(row.name_text_id)

        assert String.trim_trailing(name, "s") == String.trim_trailing(item_name, "s"),
               "#{creature_id} gives #{item}"
      end

      # 851 on Farside, 369 in the east, 168 in the west, 114 in the far south.
      assert for(world <- [1_421, 51, 22, 1_061], do: length(captured(world))) == [
               851,
               369,
               168,
               114
             ]
    end

    test "the nodes the server places are among them, as common ones" do
      for item <- [@rock, @fuel_cell, @plating, @clay, @steel, 14_400],
          do:
            assert(PathData.settler_node(PathData.resource_node(item)) == %{item: item, grade: 1})

      # Biomimetic Mud lies in the captured world, and the server places none.
      assert PathData.settler_node(25_515) == %{item: 14_410, grade: 1}
      assert PathData.resource_node(14_410) == nil
      assert PathData.settler_node(25_105) == nil
    end
  end

  describe "who" do
    test "a node asks for the Settler path" do
      # (the skulls of Shade's Eve, 65372, have their condition on the spell, which the cast reads)
      for creature_id <- Map.keys(PathData.settler_nodes()) -- [65_372] do
        assert SettlerNodes.may_gather?(creature_id, player(@settler, 50)),
               "#{creature_id} refused to a Settler"

        for path <- [0, 2, 3],
            do:
              refute(
                SettlerNodes.may_gather?(creature_id, player(path, 50)),
                "#{creature_id}, path #{path}"
              )
      end
    end

    test "and for its zone's level" do
      for {creature_id, level} <- [
            {25_493, 4},
            {25_497, 12},
            {25_501, 12},
            {25_515, 20},
            {25_507, 26},
            {25_521, 32},
            {25_536, 38},
            {25_509, 42},
            {70_614, 50}
          ] do
        assert SettlerNodes.may_gather?(creature_id, player(@settler, level)),
               "#{creature_id} at #{level}"

        refute SettlerNodes.may_gather?(creature_id, player(@settler, level - 1)),
               "#{creature_id} below #{level}"
      end

      assert SettlerNodes.may_gather?(25_492, player(@settler, 1))
    end
  end

  describe "how much" do
    defp yield_at(world_id, position, item, grade \\ 1) do
      {hub_id, slot} = SettlerNodes.hub_slot(world_id, position, item, grade)
      SettlerNodes.yield(hub_id, slot)
    end

    test "a hub's first resource gives the most, its third the least" do
      # Every captured node of Farside is of the common creature: the nearest hub tells.
      assert Enum.map([@rock, @plating, @fuel_cell], &yield_at(1_421, @bio_domes, &1)) == [
               3..7,
               2..4,
               1..3
             ]

      assert Enum.map([@plating, @fuel_cell, @rock], &yield_at(1_421, @surface, &1)) == [
               3..7,
               2..4,
               1..3
             ]

      assert Enum.map([@clay, @steel], &yield_at(51, @crosswind, &1)) == [2..5, 1..3]
    end

    test "the creature of an uncommon or rare node is its own word" do
      assert Enum.map(1..3, &yield_at(1_421, @bio_domes, @rock, &1)) == [3..7, 2..4, 1..3]
    end

    test "the starting zones' nodes give one or two" do
      # Northern Wilds 46, Crimson Isle 102, Levian Bay 116, Everstar Grove 153.
      for hub_id <- [46, 102, 116, 153], do: assert(SettlerNodes.yield(hub_id, 0) == 1..2)
    end

    test "where no recording shows it, it is as before" do
      # Deradune 9, Algoroc 13, Whitevale 62, Auroria 108, Wilderrun 234, Malgrave 201, Thayd 287.
      for hub_id <- [9, 13, 62, 108, 234, 201, 287],
          slot <- 0..2,
          do: assert(SettlerNodes.yield(hub_id, slot) == nil)

      assert SettlerNodes.hub_slot(1_421, @bio_domes, @clay, 1) == nil

      for place <- [nil, {9, 0}], do: assert(draws(place) == [1, 2])
    end

    test "each number of a range comes" do
      assert draws({228, 0}) == [3, 4, 5, 6, 7]
      assert draws({24, 1}) == [1, 2, 3]
    end

    defp draws(hub_slot),
      do: for(_ <- 1..500, uniq: true, do: SettlerNodes.count(hub_slot)) |> Enum.sort()
  end

  describe "where enough stand" do
    defp full(nodes, world_id), do: world_id |> SettlerNodes.full_sets(nodes) |> Enum.sort()
    defp placed(world_id), do: for({_creature, item, at} <- captured(world_id), do: {item, at})

    test "the Surface and the Bio-Domes of Farside, and Eastern Galeras, have a full set of each resource; no other zone" do
      # The zones of the hubs 163 and 164, 228 and 231, and 24.
      assert for(
               hub_id <- [163, 164, 228, 231, 24],
               do: PathData.row(:settler_hub, hub_id).worldZoneId
             ) ==
               [1_412, 1_412, 1_413, 1_413, 121]

      assert full(placed(1_421), 1_421) ==
               for(
                 zone <- [1_412, 1_413],
                 item <- [@rock, @fuel_cell, @plating],
                 do: {zone, item}
               )

      assert full(placed(51), 51) == [{121, @clay}, {121, @steel}]
      assert full(placed(22), 22) == []
      assert full(placed(1_061), 1_061) == []
    end

    test "five to a depot make one" do
      # The Bio-Domes' 16 depots, and 82 fuel cells.
      cells =
        for {@fuel_cell, at} = node <- placed(1_421),
            match?(
              {hub, _} when hub in [228, 231],
              SettlerNodes.hub_slot(1_421, at, @fuel_cell, 1)
            ),
            do: node

      assert length(cells) == 82
      assert full(Enum.take(cells, 80), 1_421) == [{1_413, @fuel_cell}]
      assert full(Enum.take(cells, 79), 1_421) == []
    end
  end
end
