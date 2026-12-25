defmodule BezgelorWorld.LiveEvents.WinterfestSnowblowerUnitsTest do
  @moduledoc """
  Snowblower Stoppage (Quest2 10034 Dominion in Illium, 10035 Exile in Thayd): the second
  objective (QuestObjective 19132 / 21154, type 10, count 6) asks for six jumpstarts of "stalled
  Snowblowers" (Creature2 70903; TargetGroup 12985 is a type 1 group of that one creature).

  The client marks the places of those units with the objective's indicator locations
  (`worldLocationsIdIndicator00..`): four for 19132 (WorldLocation2 50224-50227, areas of radius
  100-110 m in Illium's WorldZone 2194) and two for 21154 (51193 and 51194, WorldZone 2554 in
  Thayd). The markers are areas, not units: 25 captured places (PR #408: 15 in Illium, 10 in
  Thayd) lie inside them, each at a Snowblower of the client's own plug scenery, 10 to 34 m above
  the street. A Snowblower of ours stands on the ground at each marker as well.

  Six different ones must be usable from the ground, because the suit's Jet Boost has not been
  seen in a client yet: with two places in Thayd the quest stopped at 2 of 6 (GitHub #3171). So what counts here
  is not how many are placed but how many a player on foot can reach
  (`BezgelorWorld.SnowblowerSpots`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.ZoneAbilities
  alias BezgelorWorld.SnowblowerSpots

  @spawns Path.expand("../../../bezgelor_data/priv/data/designed_live_event_spawns.json", __DIR__)
  @snowblower 70_903

  # quest => {world, city, the indicator locations of the counted objective}
  @quests %{
    10_034 => {22, "Illium", [50_224, 50_225, 50_226, 50_227]},
    10_035 => {51, "Thayd", [51_193, 51_194]}
  }

  # The objective's count, and Static Charge as each city's suit casts it.
  @needed 6
  @charges %{22 => 80_406, 51 => 83_522}
  # The reach a quest ability has unless its spell is given another one. Six must be in reach at
  # this distance too, so that the quest does not depend on a longer one.
  @default_reach 25.0

  # The areas the client marks: WorldLocation2 => {x, z, radius}.
  @areas %{
    22 => [
      {-2955.93, -876.538, 100.0},
      {-2885.31, -755.652, 100.0},
      {-2895.2, -639.652, 100.0},
      {-2922.08, -547.508, 110.0}
    ],
    51 => [{3891.64, -1634.15, 89.267}, {3900.52, -1807.96, 138.699}]
  }

  defp snowblowers(world) do
    for s <- winterfest_spawns(), s["creature_id"] == @snowblower, s["world_id"] == world, do: s
  end

  defp place(%{"position" => [x, y, z]}), do: {x, y, z}

  # The Snowblowers a player on foot can use: placed, and within `reach` of a spot on the ground
  # (`SnowblowerSpots`, without Illium's machine in another WorldZone).
  defp usable_on_foot(world, reach) do
    spots = for {_unit, spot} <- SnowblowerSpots.all(world), do: spot
    {other_zone, _spot} = SnowblowerSpots.other_zone()

    for s <- snowblowers(world),
        at = place(s),
        SnowblowerSpots.distance(at, other_zone) > 1.0,
        Enum.any?(spots, &(SnowblowerSpots.distance(&1, at) <= reach)),
        uniq: true,
        do: at
  end

  defp winterfest_spawns do
    @spawns |> File.read!() |> Jason.decode!() |> get_in(["events", "winterfest", "spawns"])
  end

  for {quest, {world, city, markers}} <- @quests, marker <- markers do
    test "Snowblower Stoppage #{quest}: a stalled Snowblower stands at the client's place #{marker} in #{city}" do
      stands_there? =
        Enum.any?(winterfest_spawns(), fn s ->
          s["creature_id"] == @snowblower and s["world_id"] == unquote(world) and
            String.contains?(s["basis"], "marker WorldLocation2 #{unquote(marker)} ")
        end)

      assert stands_there?,
             "quest #{unquote(quest)}: the client marks WorldLocation2 #{unquote(marker)} for the " <>
               "stalled Snowblowers (creature #{@snowblower}), but none is placed there in #{unquote(city)}"
    end
  end

  for {quest, {world, city, _markers}} <- @quests do
    describe "Snowblower Stoppage #{quest} in #{city}" do
      @describetag world: world, city: city

      test "six different Snowblowers can be used from a spot on foot, at the default reach", c do
        usable = usable_on_foot(c.world, @default_reach)

        assert length(usable) >= @needed,
               "#{c.city}: the quest asks for #{@needed} jumpstarts and a player on foot reaches " <>
                 "#{length(usable)} of the #{length(snowblowers(c.world))} Snowblowers placed: #{inspect(usable)}"
      end

      test "every Snowblower is placed, and in reach of Static Charge from its spot on foot", c do
        reach = ZoneAbilities.radius(@charges[c.world])

        lost =
          for {unit, spot} <- SnowblowerSpots.all(c.world),
              not Enum.any?(snowblowers(c.world), fn s ->
                SnowblowerSpots.distance(place(s), unit) < 0.05 and
                  SnowblowerSpots.distance(place(s), spot) <= reach
              end),
              do: {unit, Float.round(SnowblowerSpots.distance(unit, spot), 1)}

        assert lost == [],
               "#{c.city}: not placed, or out of the #{reach} m of Static Charge from the spot on foot " <>
                 "(place, distance): #{inspect(lost)}"
      end

      test "each stands in an area the client marks, in a place of its own", c do
        places = Enum.map(snowblowers(c.world), &place/1)

        for {x, _y, z} = at <- places do
          assert Enum.any?(@areas[c.world], fn {ax, az, r} ->
                   :math.sqrt((x - ax) ** 2 + (z - az) ** 2) <= r
                 end),
                 "#{c.city}: the Snowblower at #{inspect(at)} is outside the marked areas"
        end

        for a <- places, b <- places, a < b do
          assert SnowblowerSpots.distance(a, b) > 5.0,
                 "#{c.city}: two Snowblowers share a place: #{inspect(a)} and #{inspect(b)}"
        end
      end

      # Without `keep_height` the client puts a unit down on the terrain under it.
      test "the captured ones keep the height the client's scenery has them at", c do
        captured = Enum.filter(snowblowers(c.world), &(&1["provenance"] == "reference"))
        assert length(captured) == %{22 => 15, 51 => 10}[c.world]
        assert for(s <- captured, s["keep_height"] != true, do: place(s)) == []
      end

      # A used one shows as running by its bit in the objective's checklist. An event switched on in
      # a running zone puts its units up one by one, so nothing numbers them there: the data does.
      test "each has a checklist bit of its own", c do
        bits = Enum.map(snowblowers(c.world), & &1["quest_checklist_idx"])
        assert Enum.all?(bits, &(&1 in 0..31)), "#{c.city}: no bit of its own: #{inspect(bits)}"
        assert Enum.uniq(bits) == bits, "#{c.city}: a bit is shared: #{inspect(bits)}"
      end
    end
  end
end
