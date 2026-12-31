defmodule BezgelorWorld.Perf.HoloCryptCacheTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.HoloCrypt

  # The crypts as they were read before: the world's spawns, filtered to the Holo-Crypt units.
  defp from_the_spawns(zone) do
    ids = MapSet.new(HoloCrypt.creature_ids())

    for s <- zone.creature_spawns, MapSet.member?(ids, s.creature_id) do
      [x, y, z] = Enum.to_list(s.position)

      yaw =
        case s do
          %{rotation: [yaw | _]} when is_number(yaw) -> yaw / 1
          %{rotation: {yaw, _, _}} when is_number(yaw) -> yaw / 1
          _ -> 0.0
        end

      side = %{47_882 => :dominion, 47_640 => :dominion, 47_883 => :exile}[s.creature_id]
      %{position: {x / 1, y / 1, z / 1}, yaw: yaw, zone_id: s.area_id, side: side}
    end
  end

  test "every world's nearest Holo-Crypt is the one its map and its spawns give" do
    zones = Store.get_all_spawn_zones()
    assert Enum.any?(zones, &(from_the_spawns(&1) != []))
    sides = for {_, crypts} <- HoloCrypt.map_crypts(), %{side: side} <- crypts, uniq: true, do: side
    assert Enum.sort(sides) == [:dominion, :exile, nil]

    for zone <- zones do
      crypts = Map.get(HoloCrypt.map_crypts(), zone.world_id, []) ++ from_the_spawns(zone)

      places = [
        {0.0, 0.0, 0.0},
        {5000.0, -900.0, -2500.0},
        {-3000.0, 0.0, 4000.0} | Enum.map(crypts, & &1.position)
      ]

      for position <- places, faction <- [nil, 166, 167] do
        ctx = %{world_id: zone.world_id, position: position, terminals: [], faction_id: faction}
        assert HoloCrypt.open_world(ctx) == HoloCrypt.open_world(Map.put(ctx, :crypts, crypts))
      end
    end

    assert HoloCrypt.open_world(%{world_id: 999_999, position: {0.0, 0.0, 0.0}, terminals: []}) ==
             nil
  end

  test "finding a Holo-Crypt copies no world's spawns once they have been read" do
    ctx = %{world_id: 22, position: {0.0, 0.0, 0.0}, terminals: []}
    HoloCrypt.open_world(ctx)

    mfas = [{Store, :get_creature_spawns, 1}, {Store, :get_all_spawn_zones, 0}]
    Enum.each(mfas, &:erlang.trace_pattern(&1, true, [:call_count]))
    for _ <- 1..3, do: HoloCrypt.open_world(ctx)

    calls =
      Enum.map(mfas, fn mfa ->
        {:call_count, n} = :erlang.trace_info(mfa, :call_count)
        :erlang.trace_pattern(mfa, false, [:call_count])
        n
      end)

    assert calls == [0, 0]
  end
end
