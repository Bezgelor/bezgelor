defmodule BezgelorWorld.Path.SettlerPlacesTest do
  @moduledoc """
  The resources of Settler hubs and projects stand where a player can walk to them (`settler_resource_places.json`,
  `tools/settler_nodes`). GitHub 3971: a ring round a depot that stands on a platform hung in the air.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, SettlerPlaces, Terrain}
  alias BezgelorWorld.Path.Settler
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 300_000
  @worlds [22, 51, 870, 990, 1061, 1387, 1421]
  # Two depots on small platforms of a tower in world 22, high over the ground.
  @on_a_tower [29_938, 48_025]

  # `{depot creature, slot}` of every hub resource that has nodes and no place of the client's, and of every project's.
  defp wanted do
    hubs =
      for hub <- Paths.rows(:settler_hub),
          {item, slot} <- Enum.with_index(Settler.resource_items(hub)),
          item in Settler.node_items(hub),
          Settler.node_places(hub, %{}, fn _, _ -> nil end, slot) == [],
          group <- Paths.improvement_groups(hub.id),
          do: {group.creature2IdDepot, slot}

    projects =
      for row <- Paths.rows(:infrastructure),
          %{depot: depot, resources: resources} <- [Settler.project(%{objectId: row.id})],
          {slot, _creature, _spell, _max} <- resources,
          do: {depot, slot}

    Enum.uniq(hubs ++ projects)
  end

  defp depots(world_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
    ids = MapSet.new(wanted(), &elem(&1, 0))
    for d <- defs, d.creature_id in ids, do: {d.creature_id, List.to_tuple(d.position)}
  end

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "the file has every depot of the worlds, with its resources" do
    slots = Enum.group_by(wanted(), &elem(&1, 0), &elem(&1, 1))

    lacking =
      for world_id <- @worlds,
          {creature, at} <- depots(world_id),
          slot <- slots[creature],
          SettlerPlaces.places(creature, at, slot) == nil,
          do: {world_id, creature, slot, at}

    assert lacking == [], "run tools/settler_nodes/generate.py: #{inspect(lacking, limit: 10)}"
  end

  test "there are enough of each, round their depot, and none on another" do
    for {creature, list} <- SettlerPlaces.depots(), {at, slots} <- list do
      for {slot, places} <- slots do
        least = if creature in @on_a_tower, do: 1, else: 6

        assert length(places) in least..6,
               "#{creature} at #{inspect(at)}, slot #{slot}: #{length(places)}"

        assert Enum.all?(places, &(flat(&1, at) <= 42.5))
      end

      all = slots |> Map.values() |> Enum.concat()

      for {a, i} <- Enum.with_index(all),
          b <- Enum.drop(all, i + 1),
          do: assert(flat(a, b) >= 3.9)
    end
  end

  # Pump Station 1 stands on the Protostar Honeyworks' platform in Auroria, the depot of Gas 'n' Guzzle in Whitevale 13 m over
  # the ground beside it.
  @tag :terrain
  test "round a depot on a platform they stand on the ground" do
    for {world_id, creature, at} <- [
          {22, 26_578, {-1310.273, -860.2977, -2265.573}},
          {51, 21_073, {5364.303, -840.9221, -1320.486}}
        ] do
      slots = for {^creature, slot} <- wanted(), do: slot
      assert slots != []

      over =
        for slot <- slots, {x, y, z} <- SettlerPlaces.places(creature, at, slot) do
          y - Terrain.height_at(world_id, x, z)
        end

      # most on the terrain itself, a few on a rock or a step that one walks onto from it
      assert Enum.all?(over, &(&1 > -1.0 and &1 < 10.0)), inspect(over)
      assert Enum.count(over, &(abs(&1) < 1.0)) * 2 > length(over)
    end
  end

  # GitHub 4402: one part in the middle of each area of 100 m was all that Northern Wilds had.
  test "a wide area the client names has its resource all over it, an exact place has one" do
    named =
      for hub <- Paths.rows(:settler_hub),
          {item, slot} <- Enum.with_index(Settler.resource_items(hub)),
          item in Settler.node_items(hub),
          l <- 0..3,
          id = Map.get(hub, :"worldLocation2IdMapResource0#{slot}Loc0#{l}", 0),
          id > 0,
          {:ok, wl} <- [BezgelorData.Store.get(:world_locations, id)],
          do: {hub, slot, id, wl}

    {wide, exact} = Enum.split_with(named, fn {_, _, _, wl} -> wl.radius >= 10.0 end)
    assert wide != [] and exact != []

    for {hub, slot, id, wl} <- wide do
      places =
        SettlerPlaces.area(id, slot) ||
          flunk("run tools/settler_nodes/generate.py: no area #{id}")

      assert length(places) >= 9
      assert Enum.all?(places, &(flat(&1, {wl.position0, 0.0, wl.position2}) <= wl.radius + 0.1))
      assert places -- Settler.node_places(hub, %{}, fn _, _ -> nil end, slot) == []
    end

    for {hub, slot, id, wl} <- exact do
      assert SettlerPlaces.area(id, slot) == nil

      assert {wl.position0, wl.position1, wl.position2} in Settler.node_places(
               hub,
               %{},
               fn _, _ -> nil end,
               slot
             )
    end

    # no resource on another, whichever hub or slot it is for
    for {_id, slots} <- SettlerPlaces.areas() do
      all = slots |> Map.values() |> Enum.concat()

      for {a, i} <- Enum.with_index(all),
          b <- Enum.drop(all, i + 1),
          do: assert(flat(a, b) >= 11.9)
    end
  end

  test "a hub's nodes are the file's places; a depot it does not have gets a ring on the ground under it" do
    hub = Paths.row(:settler_hub, 133)
    at = {-1310.273, -860.2977, -2265.573}
    never = fn _, _ -> flunk("the file has this depot") end

    assert Settler.node_places(hub, %{26_578 => [at]}, never, 0) ==
             SettlerPlaces.places(26_578, at, 0)

    # 26 m under the depot: on the ground, not in the air
    above = {0.0, -860.0, 0.0}
    places = Settler.node_places(hub, %{26_578 => [above]}, fn _, _ -> -886.0 end, 0)
    assert length(places) == 6
    assert Enum.all?(places, fn {_, y, _} -> y == -886.0 end)

    # ground over the depot is a roof or a cliff
    places = Settler.node_places(hub, %{26_578 => [above]}, fn _, _ -> -830.0 end, 0)
    assert Enum.all?(places, fn {_, y, _} -> y == -860.0 end)
  end

  test "a project's resources stand on the ground as well" do
    [{creature, slot} | _] =
      for row <- Paths.rows(:infrastructure),
          %{depot: depot, resources: [{slot, _, _, _} | _]} <- [
            Settler.project(%{objectId: row.id})
          ],
          Map.has_key?(SettlerPlaces.depots(), depot),
          do: {depot, slot}

    [{at, slots} | _] = SettlerPlaces.depots()[creature]
    assert Settler.project_places(creature, at, slot, fn _, _ -> nil end) == slots[slot]

    away = {0.0, -860.0, 0.0}
    places = Settler.project_places(creature, away, slot, fn _, _ -> -865.0 end)
    assert length(places) == 6

    assert Enum.all?(places, fn {_, y, _} = p ->
             y == -865.0 and abs(flat(p, away) - 30.0) < 0.01
           end)
  end
end
