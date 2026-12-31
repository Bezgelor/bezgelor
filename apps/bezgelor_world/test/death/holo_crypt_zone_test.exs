defmodule BezgelorWorld.HoloCryptZoneTest do
  @moduledoc """
  Issue #1770: a player who died in Galeras woke at Excavation Base Camp in Algoroc.
  Galeras and Algoroc are WorldZones of one world (Eastern, world 51), and the open-world
  Holo-Crypt search took the nearest terminal of the whole world. The search prefers the
  player's own region (the top zone over the one they are in), and only then takes the whole world.

  Zones are the client's (zones.json): Excavation Base Camp 28 (Algoroc 13), Excavation Site A83
  1017 (parent Northwestern Galeras 1011, parent Galeras 29), The Staging Point 1146 and Windspire
  Vigil 1015 (both in 1011), Crimson Base of Operations 1012 (parent 1011).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.ZoneMap
  alias BezgelorWorld.HoloCrypt

  @world 51
  @galeras 29
  @algoroc 13
  @excavation_base_camp 28
  @northwestern_galeras 1011
  @site_a83 1017
  @crimson_base 1012

  # The place of the report: a production death in Excavation Site A83.
  @death {5103.8, -835.2, -3990.2}

  defp terminal(bind_point, creature_id, name, zone_id, position) do
    %{
      id: bind_point,
      creature_id: creature_id,
      world_id: @world,
      zone_id: zone_id,
      position: position,
      yaw: 0.0,
      name: name,
      faction: 1,
      spot: nil
    }
  end

  # Bind points 7, 16 and 22 (Exile, faction 1); the spawns' WorldZones come from their creatures.
  defp eldan_excavation_site do
    terminal(7, 10_485, "Eldan Excavation Site", @excavation_base_camp, {4392.09, -1099.35, -3913.99})
  end

  defp dominion_camp do
    terminal(16, 10_499, "Dominion Camp", 1146, {5061.83, -878.59, -3182.66})
  end

  defp watch_tower do
    terminal(22, 21_532, "Watch Tower", 1015, {5156.07, -874.45, -2875.79})
  end

  defp ctx(position, player_zone) do
    %{
      world_id: @world,
      position: position,
      faction_id: 167,
      crypts: [],
      terminals: [eldan_excavation_site(), dominion_camp(), watch_tower()],
      player_zone: player_zone
    }
  end

  test "a player in Excavation Site A83 (Galeras) wakes in Galeras, not at the nearer Algoroc terminal" do
    assert {:ok, %{world_id: @world, zone_id: 1146}, "the Holo-Crypt at Dominion Camp"} =
             HoloCrypt.open_world(ctx(@death, @site_a83))
  end

  test "a player anywhere in Galeras (1012, 1011, 29) wakes in Galeras" do
    assert {:ok, %{zone_id: 1146}, "the Holo-Crypt at Dominion Camp"} =
             HoloCrypt.open_world(ctx(@death, @crimson_base))

    assert {:ok, %{zone_id: 1146}, _} = HoloCrypt.open_world(ctx(@death, @northwestern_galeras))
    assert {:ok, %{zone_id: 1146}, _} = HoloCrypt.open_world(ctx(@death, @galeras))
  end

  test "a player in Algoroc wakes at the nearest Algoroc terminal" do
    assert {:ok, %{zone_id: @excavation_base_camp}, "the Holo-Crypt at Eldan Excavation Site"} =
             HoloCrypt.open_world(ctx(@death, @algoroc))
  end

  test "a player whose WorldZone is unknown takes the nearest terminal of the world" do
    assert {:ok, %{zone_id: @excavation_base_camp}, _} = HoloCrypt.open_world(ctx(@death, nil))
  end

  @tag :terrain
  test "the terrain file places the death in Excavation Site A83, so the Galeras terminal is taken" do
    if ZoneMap.available?(@world) do
      assert {:ok, @site_a83} = ZoneMap.zone_at(@world, @death)

      assert {:ok, %{zone_id: 1146}, "the Holo-Crypt at Dominion Camp"} =
               HoloCrypt.open_world(Map.delete(ctx(@death, nil), :player_zone))
    end
  end

  test "a terminal with no WorldZone is still a candidate of the world-nearest fallback" do
    # World 999999 has no map, so its zone is unknown and the candidate has none.
    unzoned = %{
      id: 1,
      creature_id: 0,
      world_id: 999_999,
      zone_id: 0,
      position: {0.0, 0.0, 0.0},
      yaw: 0.0,
      name: "Unzoned Terminal",
      faction: 1,
      spot: nil
    }

    far = %{unzoned | id: 2, zone_id: @excavation_base_camp, position: {900.0, 0.0, 0.0}}

    ctx = %{
      world_id: 999_999,
      position: {10.0, 0.0, 0.0},
      faction_id: 167,
      crypts: [],
      terminals: [unzoned, far],
      player_zone: @galeras
    }

    assert {:ok, _, "the Holo-Crypt at Unzoned Terminal"} = HoloCrypt.open_world(ctx)
  end
end
