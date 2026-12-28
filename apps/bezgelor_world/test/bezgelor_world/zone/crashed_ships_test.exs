defmodule BezgelorWorld.Zone.CrashedShipsTest do
  @moduledoc """
  What stands aboard the two crashed ships of Western Grimvault (`crashed_ships.json`, issues 2536 and 3267): the
  targets of their quests, on the right ship, and the enemies.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns

  @world 1061
  # Inside, the two ships lie under the ground: every floor is below this height.
  @under_ground -1300.0
  # The Fist of Azrion is west of this x, the Widowmaker 500 m east of it.
  @between 1680.0
  # Both lie north of this z. The caves of the path mission 3227 are as deep, 250 m south of the ships.
  @south_end -4650.0

  # {quest, creatures that count for its step, how many it needs, ship}
  @targets [
    {7681, [38_200], 1, :azrion},
    {7682, [38_149], 1, :azrion},
    {7682, [38_120], 1, :azrion},
    {7682, [37_853, 39_974, 39_975, 39_976, 39_977, 39_978], 6, :azrion},
    {7682, [39_985, 39_993, 39_996], 5, :azrion},
    {7683, [37_856, 50_579], 15, :azrion},
    {7687, [38_368], 1, :azrion},
    {7684, [46_450], 1, :azrion},
    {7685, [42_057], 1, :azrion},
    {7693, [39_218], 1, :azrion},
    {7693, [39_589], 1, :azrion},
    {8021, [40_897], 1, :azrion},
    {8025, [50_989], 6, :azrion},
    {8025, [51_030], 6, :azrion},
    {8095, [40_389], 1, :widowmaker},
    {8096, [46_859], 1, :widowmaker},
    {8096, [40_392], 1, :widowmaker},
    {8096, [50_601, 50_603, 50_604, 50_605, 50_606, 50_607], 6, :widowmaker},
    {8096, [50_608, 50_609, 50_610, 50_695, 50_697], 5, :widowmaker},
    {8097, [40_491, 58_526], 15, :widowmaker},
    {8098, [46_817], 1, :widowmaker},
    {8099, [46_952], 1, :widowmaker},
    {8831, [47_678], 1, :widowmaker},
    {8831, [47_682], 1, :widowmaker},
    {8844, [47_597], 1, :widowmaker},
    {8848, [51_176], 6, :widowmaker},
    {8848, [51_319], 6, :widowmaker}
  ]

  for {quest, creatures, needed, ship} <- @targets do
    test "quest #{quest}: #{needed} of #{inspect(creatures)} aboard, and none anywhere else" do
      spawns = spawns(unquote(creatures))
      assert length(spawns) >= unquote(needed)
      assert Enum.reject(spawns, &(aboard(&1) == unquote(ship))) == []
    end
  end

  test "the enemies of the two ships stand in the same places, 500 m apart" do
    # The dead of either crew: Mutated and Infested Troopers aboard the Widowmaker, Legionnaires aboard the other.
    twin = %{46_468 => 46_467, 46_465 => 46_463}

    places = fn ship, dx ->
      for s <- enemies(), aboard(s) == ship, s.quest_id == 0 do
        [x, y, z] = s.position

        {Map.get(twin, s.creature_id, s.creature_id), round((x + dx) * 10), round(y * 10),
         round(z * 10)}
      end
      |> Enum.sort()
    end

    azrion = places.(:azrion, 500.0)
    assert length(azrion) > 200
    assert azrion == places.(:widowmaker, 0.0)
  end

  test "each sample tube is its refrigerator's: the client shows it by the refrigerator's bit" do
    for {refrigerator, tube} <- [{51_176, 51_319}, {50_989, 51_030}] do
      by_place = fn creature ->
        Map.new(spawns([creature]), &{&1.position, &1.quest_checklist_idx})
      end

      assert map_size(by_place.(tube)) == 8
      assert by_place.(tube) == by_place.(refrigerator)
      assert by_place.(tube) |> Map.values() |> Enum.sort() == Enum.to_list(0..7)
    end
  end

  test "the pod of the escape stands on the platform of the exit door" do
    # {pod, the WorldLocation2 of the ship's exit}: another deck lies 5 m below the platform.
    for {pod, exit} <- [{42_057, 31_082}, {46_952, 32_448}] do
      [%{position: [x, y, z]}] = spawns([pod])
      {:ok, at} = BezgelorData.Store.get_world_location(exit)
      assert abs(y - at.position1) < 2.0
      assert :math.sqrt((x - at.position0) ** 2 + (z - at.position2) ** 2) < 15.0
    end
  end

  # A Scientist's survey counts the units of its episode, which it tells by their zone: Project: Mutt, aboard with the
  # zone of The Defile (2228), was left out, and "The Starblight Spreads" (3119) ended without its scan.
  test "every unit aboard is in a zone of its own ship" do
    # WorldZone rows of the two ships: 4231 Fist of Azrion, 4232 Widowmaker.
    ship = %{azrion: 4231, widowmaker: 4232}

    outside =
      for s <- DesignedSpawns.for_world(@world),
          on = aboard(s),
          ship[on] not in zones_above(s.area_id),
          do: {on, s.creature_id, s.area_id}

    assert outside == []
  end

  defp zones_above(zone_id) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zones_above(parent)]

      _ ->
        [zone_id]
    end
  end

  test "no two enemies stand on one point" do
    places = Enum.map(enemies(), & &1.position)
    assert places -- Enum.uniq(places) == []
  end

  test "Ashella Sunfell, who only calls (59879), stands nowhere" do
    assert spawns([59_879]) == []
  end

  test "the platforms and the Dominion's power pipes are Platforms, as their rows say" do
    platforms =
      for s <- DesignedSpawns.for_world(@world),
          aboard(s) != nil,
          s.entity_type == 11,
          do: s.creature_id

    assert Enum.count(platforms, &(&1 == 39_989)) == 8
    assert length(platforms) == 38

    for id <- platforms do
      assert {:ok, %{CreationTypeEnum: 11}} = BezgelorData.Store.get_creature_full(id)
    end
  end

  # The Strain, every enemy aboard.
  @strain 978
  defp enemies,
    do:
      Enum.filter(
        DesignedSpawns.for_world(@world),
        &(aboard(&1) != nil and &1.faction1 == @strain)
      )

  defp spawns(creatures),
    do: Enum.filter(DesignedSpawns.for_world(@world), &(&1.creature_id in creatures))

  defp aboard(%{position: [x, y, z]}) do
    cond do
      y > @under_ground or z < @south_end or x > 2_100.0 or x < 1_150.0 -> nil
      x < @between -> :azrion
      true -> :widowmaker
    end
  end
end
