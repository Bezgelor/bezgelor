defmodule BezgelorWorld.Perf.PathLookupsTest do
  # async: false: call counting is global to the node.
  use ExUnit.Case, async: false

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Path.Scientist

  defp episode_ids, do: Store.list(:path_missions) |> Enum.map(& &1.pathEpisodeId) |> Enum.uniq()

  test "an episode zone's subzones are the ones a pass over the zones gives" do
    zones = Store.list(:zones)

    found =
      for episode_id <- [999_999_999 | episode_ids()] do
        expected =
          case PathData.episode(episode_id) do
            %{worldZoneId: zone} ->
              zones
              |> Enum.filter(&(Map.get(&1, :parent_zone_id) == zone))
              |> Enum.map(& &1.id)
              |> Enum.sort()
              |> Enum.take(32)

            _ ->
              []
          end

        found =
          case PathData.episode(episode_id) do
            %{worldZoneId: zone} ->
              zone |> Store.get_subzone_ids() |> Enum.sort() |> Enum.take(32)

            _ ->
              []
          end

        assert found == expected
        expected
      end

    assert Enum.any?(found, &(&1 != []))
  end

  test "a discovery's datacubes are the ones a pass over the datacubes gives" do
    datacubes = Store.list(:datacubes)
    held = MapSet.new(PathData.datacube_creatures(), &elem(&1, 1))

    found =
      for id <- [999_999_999 | Enum.map(PathData.rows(:datacube_discovery), & &1.id)] do
        expected =
          case PathData.row(:datacube_discovery, id) do
            %{worldZoneId: zone} ->
              for(
                d <- datacubes,
                d.worldZoneId == zone,
                Map.get(d, :datacubeTypeEnum, 0) == 0,
                MapSet.member?(held, d.id),
                d.id not in Scientist.datacubes_without_place(),
                do: d.id
              )
              |> Enum.sort()

            _ ->
              []
          end

        assert Scientist.zone_datacubes(id) == expected
        expected
      end

    assert Enum.any?(found, &(&1 != []))
  end

  test "neither lists a table" do
    zone = PathData.episode(hd(episode_ids())).worldZoneId
    discovery = hd(PathData.rows(:datacube_discovery)).id
    Store.get_subzone_ids(zone)
    Scientist.zone_datacubes(discovery)

    mfa = {Store, :list, 1}
    :erlang.trace_pattern(mfa, true, [:call_count])
    Store.get_subzone_ids(zone)
    Scientist.zone_datacubes(discovery)
    {:call_count, calls} = :erlang.trace_info(mfa, :call_count)
    :erlang.trace_pattern(mfa, false, [:call_count])

    assert calls == 0
  end
end
