defmodule BezgelorWorld.DesignedSpawnsGroundTest do
  @moduledoc """
  Designed units set off their map marker stand on the ground the marker stands on.

  `tools/designed_spawns/generate.py` spreads several units of one marker on a ring up to
  12 m round it. The ring kept the marker's height, so on a slope a unit floated or was
  buried: in A Healing Hand (6575) the Injured Radiant Guard 12 m east of marker 23637 stood
  5.3 m above the terrain, beyond the client's 5 m reach (`BezgelorWorld.Zone.ReachLog`), and
  a client test found him clickable but unusable (2026-12-02); the one 12 m west stood 1.8 m
  under it. The generator now puts a ring unit on the terrain (`grounded`).

  The rule judged here is the generator's: for every designed unit whose label names a
  WorldLocation2 of its own world (the nearest to the unit, if it names several) that stands on
  the terrain (within 1 m), that the unit
  stands 0.5 m or more away from, and where the terrain at the unit lies within that distance
  of the marker's height (no cliff, and a height map with a floor there), the unit stands
  within 1 m of the terrain. A marker off the terrain (a building, a bridge, a cave) is not
  judged: the terrain is not its floor. Nor is a unit the generator's `CORRECTED_PLACES` stood by
  hand (its label says "corrected by hand"): it no longer stands on the ring, and its spot is the
  one the correction gives, such as Exo-Lab 14's units in the lab 160 m under their door marker.

  A label may also name a marker where the unit does not stand: Drusera's Portal in the Lightspire names
  the quest hubs it leads to, 1,077 m away, and then where a player lands beside it. So the nearest one
  counts, and a unit with none of its markers within 200 m stands at the wrong place. Only a unit that
  stands on a prop of the client's map (its label says "the prop's in the client's map") has its place
  from there and not from a marker, such as the two of the Iceblood Barrow, whose marker is the way in.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Terrain}
  alias BezgelorWorld.DesignedSpawns

  @moduletag :terrain

  @on_ground 1.0
  @off_marker 0.5
  @at_marker 200.0

  setup_all do
    {:ok, judged: judged()}
  end

  test "a designed unit on a ring round a marker on the terrain stands on the terrain", %{
    judged: judged
  } do
    assert length(judged) > 100, "only #{length(judged)} ring units judged: is the terrain there?"

    off = for u <- judged, abs(u.above) > @on_ground, do: u

    assert off == [],
           "designed units off the ground their marker stands on:\n" <>
             Enum.map_join(off, "\n", fn u ->
               "  world #{u.world_id} creature #{u.creature_id} at #{inspect(u.position)}: " <>
                 "#{Float.round(u.above, 2)} m above the terrain, #{Float.round(u.off, 1)} m from " <>
                 "WorldLocation2 #{u.marker} (#{u.label})"
             end)
  end

  test "a designed unit stands within 200 m of a marker its label names" do
    named = for {world_id, s, _marker, off} <- marked(), do: {world_id, s, off}
    assert length(named) > 1500, "only #{length(named)} units name a marker of their world"

    {on_props, far} =
      named
      |> Enum.filter(fn {_world_id, _s, off} -> off > @at_marker end)
      |> Enum.split_with(fn {_world_id, s, _off} ->
        String.contains?(s.label, "the prop's in the client's map")
      end)

    # Two in the Iceblood Barrow, by creature: a third is looked at before it is added here.
    assert on_props |> Enum.map(fn {_world_id, s, _off} -> s.creature_id end) |> Enum.sort() ==
             [72_817, 72_825]

    far =
      for {world_id, s, off} <- far,
          do:
            "  world #{world_id} creature #{s.creature_id} at #{inspect(s.position)}: #{Float.round(off, 1)} m (#{s.label})"

    assert far == [], "designed units far from every marker they name:\n" <> Enum.join(far, "\n")
  end

  test "A Healing Hand's six Injured Radiant Guards stand on the terrain", %{judged: judged} do
    guards = for u <- judged, u.creature_id in [30_616, 30_617, 30_619, 30_621], do: u
    assert length(guards) == 6

    for g <- guards, do: assert(abs(g.above) <= @on_ground, inspect(g))
  end

  # Every designed unit whose label names a marker of its own world, with the nearest one and the
  # distance to it. A label writes them as "WorldLocation2 48936, 48937" and also as a plain
  # "(47112)", so every number in it counts that is a marker of this world.
  defp marked do
    for {world_id, spawns} <- DesignedSpawns.all(),
        s <- spawns,
        label = s.label || "",
        label =~ ~r/WorldLocation2 \d/,
        not String.contains?(label, "corrected by hand"),
        [x, _, z] = s.position,
        markers =
          for(
            [id] <- Regex.scan(~r/(?<![\w.])\d+(?!\w)/, label),
            {:ok, %{worldId: ^world_id} = m} <- [Store.get_world_location(String.to_integer(id))],
            do:
              {:math.sqrt((x - m.position0) ** 2 + (z - m.position2) ** 2), String.to_integer(id),
               m}
          ),
        markers != [] do
      {off, id, m} = Enum.min_by(markers, &elem(&1, 0))
      {world_id, s, {id, m}, off}
    end
  end

  defp judged do
    for {world_id, s, {id, m}, off} <- marked(),
        off >= @off_marker,
        [x, y, z] = s.position,
        {mx, my, mz} = {m.position0 / 1, m.position1 / 1, m.position2 / 1},
        at_marker = Terrain.height_at(world_id, mx, mz),
        at_marker != nil and abs(my - at_marker) <= @on_ground,
        ground = Terrain.height_at(world_id, x, z),
        ground != nil and abs(ground - my) <= off do
      %{
        world_id: world_id,
        creature_id: s.creature_id,
        position: s.position,
        marker: id,
        off: off,
        above: y - ground,
        label: s.label
      }
    end
  end
end
