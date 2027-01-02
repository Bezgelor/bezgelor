defmodule BezgelorWorld.PrototypeWingZoneTest do
  @moduledoc """
  "An Eerie Eldan Glow" (quest 6881, Dominion, Southern Ellevar): "Find the Prototype
  Recombination Wing" (objective 12991) is EnterZone 1695, the wing, a zone inside Bio-Mech
  Complex AH47 Level Two (1701, parent chain 1701, 1702, 407, 1693, 75). Both lie under the
  terrain, where the map of world 22 gives zone 405, a zone of another branch (405, 2888, 328,
  75).

  Walking in, the markers put the player in Level Two (1701, WorldLocation2 25493 at the wing's
  door) and the client reports the wing (1695) at the door. The report was checked only against
  the map's 405, and the wing's nearest marker there (25639) is 12.7 m away and not the nearest,
  so it was ignored; the client reports a zone only when it changes, so the step never counted
  (production: 46 such reports in four days, none taken). A direct child of the interior the
  session is already in, with a marker of its own within 20 m, is a room of where the player is.

  Positions are the data's: the markers (WorldLocation2) and the door where the client's report
  came. The tests need the generated Western zone map (`BEZGELOR_TERRAIN_DIR`) and skip without
  it.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.ZoneMap
  alias BezgelorProtocol.WorldZone

  @world 22
  @map_zone 405
  @level_two 1701
  @wing 1695
  # Bio-Mech Complex AH47 Level One (1698): a sibling branch under 1693, not inside Level Two.
  @level_one 1698
  # A part of Blackheart Hollow, a cave under The Western Battlefront, over 1,900 m from the wing.
  @far_cave 1899

  # The wing's door, where the client reports 1695 (10.1 m from 1701's marker 25493, 12.7 m from
  # 1695's 25639).
  @door {-2910.3, -951.0, -2507.5}
  # Inside the wing, 6.7 m from its marker 26012.
  @in_wing {-2905.7, -952.1, -2570.0}
  # Level Two's marker 25494, 103 m from the nearest marker of the wing.
  @far_in_level_two {-2848.1, -960.5, -2436.7}
  # Level One's markers 38289 and 38303 (1698, a branch of 1693 beside Level Two's).
  @level_one_a {-2907.8, -853.8, -2422.8}
  @level_one_b {-2936.2, -854.4, -2365.6}
  # Above the complex, on 405's marker 25080 (207 m from the wing's nearest marker).
  @outside {-2911.3, -748.0, -2483.3}
  # Bio-Mech Complex AH47 Level Two's parent (1702): the wing is its grandchild.
  @level_two_parent 1702

  defp map?, do: ZoneMap.available?(@world)

  defp state(position, zone_id, extra) do
    %{
      session_data:
        Map.merge(
          %{
            world_id: @world,
            entity: %{position: position},
            zone_id: zone_id,
            character_name: "Tester"
          },
          extra
        )
    }
  end

  defp zone(state), do: state.session_data.zone_id

  # The zones the player is in along a walk, the start's first.
  defp zones_along(state, positions) do
    {_state, zones} =
      Enum.reduce(positions, {state, [zone(state)]}, fn position, {state, zones} ->
        state = WorldZone.moved(state, position)
        {state, zones ++ [zone(state)]}
      end)

    zones
  end

  defp changes(zones), do: zones |> Enum.dedup() |> length() |> Kernel.-(1)

  defp in_wing_at_door do
    state(@door, @level_two, %{zone_interior: true, zone_reported: false})
    |> WorldZone.reported(@level_two, @wing)
  end

  @tag :terrain
  test "the map gives zone 405 at the wing's door; the wing is a subzone of Level Two" do
    if map?() do
      assert {:ok, @map_zone} = ZoneMap.zone_at(@world, @door)
      assert @level_two in WorldZone.ancestors(@wing)
      refute @map_zone in WorldZone.ancestors(@wing)
    end
  end

  @tag :terrain
  test "in Level Two (from the markers), the client's report of the wing at its door is taken" do
    if map?() do
      in_level_two = state(@door, @level_two, %{zone_interior: true, zone_reported: false})
      wing = WorldZone.reported(in_level_two, @level_two, @wing)
      assert zone(wing) == @wing

      # Deeper in, the wing holds.
      assert zone(WorldZone.moved(wing, @in_wing)) == @wing
    end
  end

  @tag :terrain
  test "in Level Two (from the client's report), the report of the wing is taken" do
    if map?() do
      in_level_two = state(@door, @level_two, %{zone_interior: true, zone_reported: true})
      assert zone(WorldZone.reported(in_level_two, @level_two, @wing)) == @wing
    end
  end

  @tag :terrain
  test "a report of a zone that is nowhere near is still ignored in the interior the player is in" do
    if map?() do
      in_level_two = state(@door, @level_two, %{zone_interior: true, zone_reported: false})
      assert zone(WorldZone.reported(in_level_two, @level_two, @far_cave)) == @level_two

      # (Level One, the floor over it, has a marker whose circle holds the door: there the client's word counts.)
      assert WorldZone.inside_circle?(@world, @level_one, @door)
      assert zone(WorldZone.reported(in_level_two, @level_two, @level_one)) == @level_one
    end
  end

  # The door lies 190 m below the terrain, 12.7 m from the wing's marker: whatever zone the server has there (the
  # map's 405, or an interior farther up the wing's branch), the client that reports the wing is at it.
  @tag :terrain
  test "at its door the wing is taken from the map's zone and from the interior round Level Two" do
    if map?() do
      in_map_zone = state(@door, @map_zone, %{zone_interior: false})
      assert zone(WorldZone.reported(in_map_zone, @map_zone, @wing)) == @wing

      in_parent = state(@door, @level_two_parent, %{zone_interior: true, zone_reported: true})
      assert @level_two_parent in WorldZone.ancestors(@wing)
      assert zone(WorldZone.reported(in_parent, @level_two_parent, @wing)) == @wing
    end
  end

  @tag :terrain
  test "far from its markers the wing is not taken from either" do
    if map?() do
      in_map_zone = state(@far_in_level_two, @map_zone, %{zone_interior: false})
      assert zone(WorldZone.reported(in_map_zone, @map_zone, @wing)) == @map_zone

      parent = %{zone_interior: true, zone_reported: true}
      in_parent = state(@far_in_level_two, @level_two_parent, parent)
      assert zone(WorldZone.reported(in_parent, @level_two_parent, @wing)) == @level_two_parent
    end
  end

  @tag :terrain
  test "a direct child far from its markers is not taken" do
    if map?() do
      far = state(@far_in_level_two, @level_two, %{zone_interior: true, zone_reported: true})
      assert zone(WorldZone.reported(far, @level_two, @wing)) == @level_two
    end
  end

  @tag :terrain
  test "after the wing is taken at its door, the next lookup at the door holds it" do
    if map?() do
      wing = in_wing_at_door()
      assert zone(wing) == @wing
      assert zones_along(wing, [@door, @in_wing, @door, @in_wing]) |> Enum.uniq() == [@wing]
    end
  end

  @tag :terrain
  test "walking into another interior changes the zone once, without flipping back" do
    if map?() do
      {:ok, map_zone} = ZoneMap.zone_at(@world, @level_one_a)
      assert {:ok, @level_one} = WorldZone.interior_at(@world, @level_one_a, map_zone)

      zones =
        zones_along(in_wing_at_door(), [@level_one_a, @level_one_b, @level_one_a, @level_one_b])

      assert hd(zones) == @wing
      assert changes(zones) == 1
      assert List.last(zones) == @level_one
    end
  end

  @tag :terrain
  test "a teleport out of the wing puts the map's zone back" do
    if map?() do
      {:ok, map_zone} = ZoneMap.zone_at(@world, @outside)
      # (On foot the client reports the zone it comes into; until then its last word holds.)
      out = WorldZone.teleported(in_wing_at_door(), @outside)
      assert zone(WorldZone.moved(out, @outside)) == map_zone
    end
  end
end
