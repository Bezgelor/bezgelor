defmodule BezgelorData.StoreSplineOrderTest do
  @moduledoc """
  The order of a spline's nodes (`Store.get_spline_nodes/1`). The client sorts them by
  ordinal and keeps table row order among equal ordinals (loader 0x140633380, std::list
  sort 0x140634490, comparator 0x140633370). 23 Spline2 rows have tied ordinals; the
  taxi route 72 spline (7694) has every ordinal 0, so only the row order orders it.
  """
  use ExUnit.Case

  alias BezgelorData.Store

  # The longest hop between neighbouring nodes of any taxi or quest-vehicle spline in
  # the client tables is about 860 units (Spline2 17636, the flight home of 20367); a wrongly ordered
  # spline jumps back and forth by far more than the spacing of its own nodes.
  @max_gap 900.0

  defp gap([a, b]) do
    :math.sqrt(
      :math.pow(a.position0 - b.position0, 2) + :math.pow(a.position1 - b.position1, 2) +
        :math.pow(a.position2 - b.position2, 2)
    )
  end

  defp max_gap(nodes) do
    nodes |> Enum.chunk_every(2, 1, :discard) |> Enum.map(&gap/1) |> Enum.max(fn -> 0.0 end)
  end

  defp used_spline_ids do
    routes = Store.list(:taxi_routes) |> Enum.map(&Map.get(&1, :spline2Id))

    vehicles =
      BezgelorData.DataDir.resolve("vehicle_routes.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("vehicle_routes")
      |> Enum.flat_map(&Map.get(&1, "spline_ids", []))

    (routes ++ vehicles) |> Enum.reject(&(&1 in [nil, 0])) |> Enum.uniq()
  end

  test "nodes are ordered by ordinal, then by table row" do
    for spline <- Store.list(:splines) do
      keys = Store.get_spline_nodes(spline.id) |> Enum.map(&{&1.ordinal, &1.row})
      assert keys == Enum.sort(keys), "spline #{spline.id}"
    end
  end

  test "spline 7694 (taxi route 72), every ordinal 0, comes out in table row order" do
    nodes = Store.get_spline_nodes(7694)
    assert length(nodes) == 12
    assert Enum.all?(nodes, &(&1.ordinal == 0))

    assert Enum.map(nodes, & &1.id) ==
             [
               263_796,
               263_797,
               263_799,
               263_801,
               263_798,
               263_800,
               263_802,
               263_807,
               263_803,
               263_804,
               263_805,
               263_806
             ]

    assert max_gap(nodes) < 250.0
  end

  test "every taxi and vehicle spline is a continuous path (no neighbour gap over #{@max_gap})" do
    ids = used_spline_ids()
    assert length(ids) > 100

    for id <- ids, nodes = Store.get_spline_nodes(id), nodes != [] do
      assert max_gap(nodes) < @max_gap, "spline #{id}"
    end
  end
end
