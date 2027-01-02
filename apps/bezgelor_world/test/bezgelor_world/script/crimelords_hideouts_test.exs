defmodule BezgelorWorld.Script.CrimelordsHideoutsTest do
  @moduledoc """
  The ways into and out of the four hideouts of the Crimelords of Whitevale (world 1323): the teleporter pads, the doors, and the
  places their events play at (`tools/research/crimelords_hideouts.py`, `eldan_teleporters.json`). Issue #264.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Teleporters

  # The pad outside and inside (WorldLocation2, the map prop the pad's unit is bound to), and the client's spline that ends at the pad inside.
  @hideouts [
    {"meatlocker", {18_197, 2_461_582}, {18_198, 2_461_581}, 11_654},
    {"void", {18_202, 2_461_584}, {18_200, 2_461_583}, 11_655},
    {"basement", {18_201, 2_461_578}, {18_199, 2_461_577}, 11_656},
    {"cells", {32_003, 2_461_580}, {32_004, 2_461_579}, 11_952}
  ]
  @doors [51_445_120_577_630, 2_364_454, 2_364_494]

  defp doc, do: Instances.for_world(1323)
  defp events, do: doc()["adventure"]["events"]
  defp bound(prop), do: Enum.filter(doc()["spawns"], &(&1["active_prop_id"] == prop))

  defp marker(id) do
    {:ok, %{position: at}} = Teleport.world_location(id)
    at
  end

  defp apart([x, y, z], to), do: apart({x, y, z}, to)
  defp apart(from, [x, y, z]), do: apart(from, {x, y, z})
  defp apart({x1, y1, z1}, {x2, y2, z2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # A player comes walking from 30 m off.
  defp step_onto({x, y, z}) do
    pads = Teleporters.for_world(1323)
    {nil, seen} = Teleporters.step(pads, {x + 30.0, y, z}, nil)
    {pad, _} = Teleporters.step(pads, {x + 1.0, y, z}, seen)
    pad
  end

  for {name, outside, inside, spline} <- @hideouts do
    test "the pad of the #{name} carries a player in, and the pad inside carries them out" do
      {name, {out_wl, out_prop}, {in_wl, in_prop}, spline} = unquote(Macro.escape({name, outside, inside, spline}))
      pads = Teleporters.for_world(1323)

      for {from, to, way} <- [{out_wl, in_wl, "in"}, {in_wl, out_wl, "out"}] do
        pad = step_onto(marker(from))
        assert pad && pad.id == "crimelords-#{name}:#{way}"
        assert pad.to.world_id == 1323
        assert apart(pad.to.position, marker(to)) < 0.5
        # Whoever arrives stands on the other pad, and is not carried straight back.
        assert {nil, _} = Teleporters.step(pads, pad.to.position, nil)
      end

      # A unit of the pad's model stands on each pad, or nothing would be seen there.
      for {wl, prop} <- [{out_wl, out_prop}, {in_wl, in_prop}] do
        assert [%{"position" => at}] = bound(prop)
        assert apart(at, marker(wl)) < 1.0
      end

      last = spline |> Store.get_spline_nodes() |> List.last()
      assert apart({last.position0, last.position1, last.position2}, marker(in_wl)) < 4.0
    end
  end

  test "the three doors on the ways are bound to their props, and open" do
    for prop <- @doors, do: assert([%{"creature_id" => %{"normal" => 39_677}, "open" => true}] = bound(prop))
  end

  test "to get into a hideout is to be at the pad inside, not at the door" do
    inside = Map.new(@hideouts, fn {name, _, {wl, _}, _} -> {name, marker(wl)} end)

    expected =
      [{290, 1131, "meatlocker"}, {292, 1133, "cells"}, {293, 1431, "void"}] ++
        for {event, objectives} <- [{308, [1147, 1179, 1184]}, {320, [1189, 1194, 1199]}, {321, [1204, 1209, 1214]}],
            {objective, name} <- Enum.zip(objectives, ["meatlocker", "void", "basement"]),
            do: {event, objective, name}

    for {event, objective, name} <- expected do
      at = Definitions.get(event).centers[objective]
      assert at, "objective #{objective} has no place inside"
      assert apart(at, inside[name]) < 0.5, "objective #{objective} is not inside the #{name}"
    end
  end

  test "every escort ends at the pad of its hideout, and its waves come on the way" do
    ends = Map.new(@hideouts, fn {_, _, {wl, _}, spline} -> {spline, marker(wl)} end)
    escorts = for event <- ["292", "308", "320", "321"], v <- events()[event]["variants"], do: v["escort"]
    assert length(escorts) == 10

    for escort <- escorts do
      assert apart(escort["to"], ends[escort["spline"]]) < 0.5
      way = for n <- Store.get_spline_nodes(escort["spline"]), do: {n.position0, n.position1, n.position2}

      for wave <- escort["waves"] do
        assert way |> Enum.map(&apart(wave["at"], &1)) |> Enum.min() < 15.0, "a wave at #{inspect(wave["at"])} is off the way"
      end
    end
  end
end
