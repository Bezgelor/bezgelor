defmodule BezgelorWorld.Zone.SoldierMissionPlacesTest do
  @moduledoc """
  GitHub #4363: two Soldier missions of Ellevar (world 22) whose last target no player could reach.

    * "ASSASSINATION: MAU 9000" (1790): the target stands on the upper floor of facility AH47. The Facility Platform
      Panel (Creature2 33261) brought nothing: the mission's own Platform unit (33250) was in no capture. It is a lift of
      `Zone.Lifts` on the client's Spline2 9835 that the panel sends.
    * "DEMOLITION: Clearing the Air" (1697): of its five Poisoned Supplies (30529) one stood inside a stone shrine and
      one inside a brazier, at the middle of the areas the client's map marks.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Instance, Lifts}

  @world 22
  @panel 33_261
  @platform 33_250
  @spline 9835
  @target 32_807
  @panel_at {-2957.9, -858.6, -2531.9}
  @supplies 30_529

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp vec([x, y, z]), do: {x, y, z}
  defp vec({_, _, _} = p), do: p

  defp node_position(n), do: {n.position0, n.position1, n.position2}

  defp defs_of(creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
    for d <- defs, d.creature_id == creature_id, do: d
  end

  describe "ASSASSINATION: MAU 9000 (1790)" do
    test "the platform and the panel are the mission's own, and no capture has the platform" do
      for id <- [@panel, @platform, @target] do
        {:ok, creature} = BezgelorData.get_creature(id)
        assert creature.description =~ "M1790"
      end

      {:ok, platform} = BezgelorData.get_creature(@platform)
      assert platform.creation_type == 11

      {:ok, zone} = Store.get_creature_spawns(@world)

      assert [] =
               for(
                 k <- [:creature_spawns, :object_spawns],
                 s <- Map.get(zone, k, []),
                 s.creature_id == @platform,
                 do: s
               )
    end

    test "spline 9835 runs from the panel's floor to the floor the target stands on" do
      {:ok, spline} = Store.get_spline(@spline)
      assert spline.world_id == @world
      {_, bottom, _} = first = spline.nodes |> hd() |> node_position()
      {_, top, _} = spline.nodes |> List.last() |> node_position()

      assert dist(first, @panel_at) < 25.0
      assert abs(bottom - elem(@panel_at, 1)) < 0.5

      assert [_ | _] = targets = defs_of(@target)
      for d <- targets, do: assert(abs(elem(vec(d.position), 1) - top) < 1.5)
    end

    test "the zone has one platform there, and using the panel sends it up" do
      assert [lift_def] = defs_of(@platform)
      assert lift_def.entity_type == 11
      assert lift_def.lift["spline"] == @spline
      assert lift_def.lift["controls"] == [@panel]

      zone =
        start_zone(world_id: @world, instance_id: 860_000 + System.unique_integer([:positive]))

      # At the panel, 21 m from the platform: only the panel can send it.
      guid =
        enter(zone, connection(),
          position: {-2956.0, -858.6, -2531.0},
          character: [level: 10, faction_id: 166],
          health: 100_000
        )

      collect_packets(200)
      assert [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 3.0)

      lift = fn ->
        zone
        |> state()
        |> Lifts.lifts()
        |> Map.values()
        |> Enum.find(&(&1.creature_id == @platform))
      end

      assert %{at: :bottom, moving: nil} = lift.()
      Instance.activate_unit(zone, guid, panel)
      assert eventually(fn -> match?(%{moving: %{to: :top}}, lift.()) end, 8_000)
    end
  end

  describe "DEMOLITION: Clearing the Air (1697)" do
    # The middle of WorldLocation2 23402 is inside the shrine (its walls end 7 m from it), that of 23377 inside a brazier.
    @shrine {-3520.8, -3471.2}
    @brazier {-3415.2, -3702.7}

    test "its supplies stand apart, none of them inside the shrine or the brazier" do
      places = for d <- defs_of(@supplies), do: vec(d.position)
      assert length(places) == 11

      for {a, i} <- Enum.with_index(places), {b, j} <- Enum.with_index(places), i < j do
        assert dist(a, b) > 5.0
      end

      flat = fn {x, _, z}, {cx, cz} -> :math.sqrt((x - cx) ** 2 + (z - cz) ** 2) end
      assert Enum.all?(places, &(flat.(&1, @shrine) > 7.0))
      assert Enum.all?(places, &(flat.(&1, @brazier) > 1.4))
    end

    # GitHub #5056: with one in each wide area and two beside the beacon, a Soldier had to find every single one.
    test "each of its three wide areas has three, so the five it counts need not be all of them" do
      for id <- [23_402, 23_377, 23_378] do
        {:ok, w} = Store.get_world_location(id)
        assert w.radius > 100.0

        inside =
          for d <- defs_of(@supplies),
              at = vec(d.position),
              dist(at, {w.position0, w.position1, w.position2}) <= w.radius,
              do: at

        assert length(inside) >= 3, inspect({id, inside})
      end
    end

    test "each still stands in an area the client's map marks for the mission" do
      areas =
        for id <- [23_402, 23_377, 23_378, 24_226] do
          {:ok, w} = Store.get_world_location(id)
          w
        end

      for d <- defs_of(@supplies) do
        at = vec(d.position)

        assert Enum.any?(areas, fn w ->
                 dist(at, {w.position0, w.position1, w.position2}) <= max(w.radius, 11.0)
               end),
               inspect(at)
      end
    end
  end

  defp state({world_id, instance_id}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
end
