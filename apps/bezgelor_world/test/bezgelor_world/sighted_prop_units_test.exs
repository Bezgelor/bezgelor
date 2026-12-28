defmodule BezgelorWorld.SightedPropUnitsTest do
  @moduledoc """
  "Wield the Lightning" (6169, Farside), player report 3341 (#2779): the power drills can't be reached. Their spawns come
  from Jabbithole's sightings (whole metres, no ActivePropId), and each stood unbound inside the map's own generator, a
  prop of the model the drill is drawn with. `tools/research/npe/prop_bindings.py` (`sighted_bindings`) binds every such
  unit to its prop.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.PropBindings

  @farside 1421
  @power_drill 44_567
  @generators [1_229_492, 1_232_804, 1_232_811, 1_232_812, 2_572_313, 2_572_317]

  setup_all do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/creature_spawns_jabbithole.json")

    worlds =
      for zone <- path |> File.read!() |> Jason.decode!() |> Map.fetch!("zone_spawns"),
          into: %{} do
        {zone["world_id"],
         for s <- zone["creature_spawns"] ++ zone["object_spawns"] do
           %{
             creature_id: s["creature_id"],
             position: s["position"],
             rotation: s["rotation"],
             display_info: s["display_info"]
           }
         end}
      end

    %{worlds: worlds}
  end

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "each power drill of Farside is the map's generator it stands in", %{worlds: worlds} do
    drills =
      for d <- PropBindings.apply(worlds[@farside], @farside),
          d.creature_id == @power_drill,
          do: d

    assert Enum.sort(Enum.map(drills, & &1[:active_prop_id])) == @generators

    # On the pod, 5 m above the ground, where the map has the generator.
    assert [drill] = for(d <- drills, d.active_prop_id == 2_572_317, do: d)
    assert dist(drill.position, [2960.183, -657.13, -6130.126]) < 0.01
    assert drill.rotation != [0.0, 0.0, 0.0]
  end

  test "every binding of a sighted unit finds its spawn, moves it 1.5 m at most, and no prop has two units",
       %{worlds: worlds} do
    for {world, spawns} <- worlds do
      bound =
        for {from, to} <- Enum.zip(spawns, PropBindings.apply(spawns, world)),
            to[:active_prop_id],
            do: {from, to}

      assert length(bound) == length(Map.get(PropBindings.all(), world, [])), "world #{world}"

      assert Enum.filter(bound, fn {from, to} -> dist(from.position, to.position) > 1.501 end) ==
               []

      props = for {_, to} <- bound, do: to.active_prop_id
      assert props == Enum.uniq(props), "world #{world}"
    end
  end

  # {world, Creature2, how many of its units are a prop of the client's map}: the six conduits of the laboratory nodes
  # ("Bio-Analysis" 7920 and its sisters), three each; Pell Control Point, Tanglevine Cage Door, Fresh Crystal, Ikthian
  # Incubator Controls. The other control points and the other panel have no prop.
  @on_props [
    {1421, 38_539, 3},
    {1421, 38_540, 3},
    {1421, 38_541, 3},
    {1421, 39_897, 3},
    {1421, 39_898, 3},
    {1421, 39_899, 3},
    {1421, 38_667, 15},
    {1421, 38_508, 12},
    {1421, 38_816, 14},
    {2979, 64_950, 1}
  ]

  test "an object that is a prop of the map is bound to it", %{worlds: worlds} do
    for {world, creature, bound} <- @on_props do
      units = PropBindings.apply(worlds[world], world)

      assert Enum.count(units, &(&1.creature_id == creature and &1[:active_prop_id])) == bound,
             "#{creature}"
    end
  end

  # {world, Creature2, how many the archive saw}: objects that stand closer to one of their own than the import's
  # spacing (25 m, collectables 35 m).
  @close_objects [
    # Pell Control Point ("Viral Countermeasures" 7941), Tanglevine Cage Door ("Explorer Extraction" 7732)
    {1421, 38_667, 20},
    {1421, 38_508, 12},
    # Derelict Silo Egg ("Decontamination Protocol: Sterilize" 6157, which asks for 50)
    {1421, 27_378, 110},
    # Exile Mine and Dominion Mine ("Disarming the Enemy" 7079, 7080), Ammunition Crate (7093, 7094)
    {1658, 34_017, 32},
    {1658, 34_018, 27},
    {1658, 34_101, 48},
    # Strain Growth ("It Looked Back!" 1090), Ikthian Incubator Controls ("Ikthian Deviled Eggs" 9387), Ikthian Vent
    {2979, 59_683, 32},
    {2979, 64_950, 2},
    {2979, 59_001, 47},
    # Toxic Egg ("Slash And Burn" 7453), Dreg Grill ("BBQ Blast" 7446)
    {2997, 36_128, 29},
    {2997, 36_237, 20}
  ]

  test "an object a quest or challenge counts stands on every place it was seen at", %{
    worlds: worlds
  } do
    for {world, creature, seen} <- @close_objects do
      assert Enum.count(worlds[world], &(&1.creature_id == creature)) == seen, "#{creature}"
    end
  end
end
