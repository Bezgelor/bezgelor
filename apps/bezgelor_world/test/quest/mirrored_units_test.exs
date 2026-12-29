defmodule BezgelorWorld.Quest.MirroredUnitsTest do
  @moduledoc """
  Quest units that share their name with another unit of the world, in the worlds placed from the Jabbithole archive's
  sightings. GitHub #2686 (report 3238): the Missing Explorers of the Dominion's "Rescue Party" (7103) were the Exiles'
  (34125), which the quest does not count; the Dominion's (34152) stood nowhere. The archive keys a creature by name, so
  one of two units had the sightings of both. `tools/spawn_importer/jabbithole_spawns.py` (step 5) shares them out.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{ObjectiveRules, Relations}

  @dominion 170
  @exile 171

  # {world, objective, unit, how many stand in the objective's marker at least, the event that counts it}
  # (ActivateEntity, type 5, counts the press; the types that count a use done, 9, 12, 14 and 23, the activation.)
  @steps [
    {1658, 13_032, 34_152, 4, :activate},
    {1658, 13_024, 34_251, 1, :activate},
    {1658, 13_066, 34_205, 1, :activate},
    {2997, 13_497, 36_216, 1, :activate},
    {2997, 13_499, 36_152, 8, :activate},
    {2997, 13_507, 36_152, 8, :activate},
    {2997, 13_569, 36_373, 1, :activate},
    {2997, 17_701, 56_608, 1, :activate},
    {2997, 17_702, 56_609, 1, :activate},
    {1421, 15_756, 45_644, 1, :interact},
    {1421, 15_757, 45_652, 1, :interact},
    {2979, 18_489, 64_949, 1, :activate},
    {2979, 18_490, 64_950, 1, :activate},
    {1658, 13_013, 34_102, 10, nil},
    {1658, 12_996, 34_062, 1, nil},
    {1658, 13_031, 34_149, 1, nil},
    {2997, 13_506, 36_314, 1, nil},
    {1421, 14_267, 38_710, 1, nil}
  ]

  # {world, giver, the giver of the same name on the other side, its faction}
  @givers [
    {1658, 34_050, 34_048, @exile},
    {2997, 36_023, 36_022, @exile},
    {2997, 60_213, 36_157, @dominion},
    {1421, 32_281, 32_280, @dominion}
  ]

  for {world, objective, unit, count, event} <- @steps do
    test "objective #{objective} in world #{world} has #{unit} in its marker" do
      {:ok, o} = Store.get_quest_objective(unquote(objective))

      areas =
        for k <- 0..3,
            {:ok, l} <- [Store.get_world_location(Map.get(o, :"worldLocationsIdIndicator0#{k}"))],
            l.worldId == unquote(world),
            do: {l.position0, l.position2, max(l.radius, 3.0)}

      assert areas != []

      inside =
        Enum.count(places(unquote(world), unquote(unit)), fn {x, _y, z} ->
          Enum.any?(areas, fn {ax, az, r} -> :math.sqrt((x - ax) ** 2 + (z - az) ** 2) <= r end)
        end)

      assert inside >= unquote(count)

      if unquote(event) do
        step = %{type: o.type, data: o.data, target_group: o.targetGroupIdRewardPane}

        assert ObjectiveRules.matches?(
                 step,
                 {unquote(event), unquote(unit)},
                 Relations.target_groups(unquote(unit))
               )
      end
    end
  end

  test "the Exiles' Missing Explorers keep the sightings of their own quest" do
    # "The Missing Explorers" step 13014 of 7088 counts three of 34125 round WorldLocation2 26486.
    {:ok, l} = Store.get_world_location(26_486)

    inside =
      Enum.count(places(1658, 34_125), fn {x, _y, z} ->
        :math.sqrt((x - l.position0) ** 2 + (z - l.position2) ** 2) <= l.radius
      end)

    assert inside >= 3
  end

  for {world, unit, other, faction} <- @givers do
    test "giver #{unit} stands in its faction's camp in world #{world}, #{other} in the other" do
      assert [at] = places(unquote(world), unquote(unit))
      refute at in places(unquote(world), unquote(other))
      assert places(unquote(world), unquote(other)) != []
      assert lead(unquote(world), at, unquote(faction)) > 0
    end
  end

  # Each is shown to one faction only (Prerequisite 18: Dominion, 19: Exile), so both stand on every spot.
  for {world, unit, other, n} <- [{1658, 34_178, 34_147, 19}, {2997, 37_038, 37_037, 3}] do
    test "#{unit} and #{other} of world #{world} share their spots" do
      assert {:ok, %{prerequisiteIdVisibility: a}} = Store.get_creature_full(unquote(unit))
      assert {:ok, %{prerequisiteIdVisibility: b}} = Store.get_creature_full(unquote(other))
      assert Enum.sort([a, b]) == [18, 19]
      here = places(unquote(world), unquote(unit))
      assert length(here) == unquote(n)
      assert Enum.sort(here) == Enum.sort(places(unquote(world), unquote(other)))
    end
  end

  defp places(world, unit) do
    {:ok, zone} = Store.get_creature_spawns(world)

    for s <- zone.creature_spawns ++ zone.object_spawns,
        s.creature_id == unit,
        do: List.to_tuple(s.position)
  end

  # How many more units of `faction` than of the other stand within 45 m.
  defp lead(world, {x, _y, z}, faction) do
    {:ok, zone} = Store.get_creature_spawns(world)

    for %{faction1: f, position: [sx, _sy, sz]} when f in [@dominion, @exile] <-
          zone.creature_spawns,
        (sx - x) ** 2 + (sz - z) ** 2 <= 45.0 ** 2,
        reduce: 0,
        do: (n -> if(f == faction, do: n + 1, else: n - 1))
  end
end
