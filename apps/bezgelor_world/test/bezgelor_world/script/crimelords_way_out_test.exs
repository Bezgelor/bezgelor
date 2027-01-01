defmodule BezgelorWorld.Script.CrimelordsWayOutTest do
  @moduledoc """
  The walk of a freed person out of a hideout of the Crimelords of Whitevale (`CrimelordsOfWhitevale.WayOut`), as pure functions.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.WayOut

  @moduletag :no_client_data

  # 100 m along x, a corner, 40 m along z.
  @points for(x <- 0..100//10, do: {x / 1, 0.0, 0.0}) ++ for(z <- 10..40//10, do: {100.0, 0.0, z / 1})
  @wave %{"at" => [60.0, 0.0, 0.0], "count" => 3}

  defp seen(at, opts \\ []) do
    %{
      person: %{position: at, alive?: Keyword.get(opts, :alive?, true)},
      players: Keyword.get(opts, :players, [at]),
      foes: Keyword.get(opts, :foes, [])
    }
  end

  defp foe(guid, at, busy? \\ false), do: %{guid: guid, position: at, busy?: busy?}

  test "they walk the rest of the way beside a player, stand without one, and go on from there" do
    walk = WayOut.new(@points, [])
    assert {walk, [{:walk, [{10.0, _, _} | _] = rest}]} = WayOut.look(walk, seen({0.0, 0.0, 0.0}))
    assert List.last(rest) == {100.0, 0.0, 40.0}

    # (on their way: no new order)
    assert {walk, []} = WayOut.look(walk, seen({10.5, 0.0, 0.0}))
    assert {walk, [:stand]} = WayOut.look(walk, seen({14.0, 0.0, 0.0}, players: [{45.0, 0.0, 0.0}]))
    assert {walk, []} = WayOut.look(walk, seen({14.0, 0.0, 0.0}, players: []))
    assert {_, [{:walk, [{20.0, _, _} | _]}]} = WayOut.look(walk, seen({14.0, 0.0, 0.0}, players: [{30.0, 0.0, 0.0}]))
  end

  test "an ambush comes once, when its place is near along the way; they stand until its last attacker is gone" do
    {walk, _} = @points |> WayOut.new([@wave]) |> WayOut.look(seen({0.0, 0.0, 0.0}))

    walk =
      Enum.reduce([10.0, 20.0, 30.0], walk, fn x, walk ->
        {walk, []} = WayOut.look(walk, seen({x, 0.0, 0.0}))
        walk
      end)

    assert {walk, [{:ambush, @wave}, :stand]} = WayOut.look(walk, seen({39.0, 0.0, 0.0}))
    fight = [foe(1, {60.0, 0.0, 0.0}, true)]
    assert {walk, []} = WayOut.look(walk, seen({39.0, 0.0, 0.0}, foes: fight))
    assert {_, [{:walk, _}]} = WayOut.look(walk, seen({39.0, 0.0, 0.0}))
  end

  test "an ambush behind a corner is measured along the way, not through the wall" do
    wave = %{"at" => [100.0, 0.0, 40.0], "count" => 1}
    {walk, _} = @points |> WayOut.new([wave]) |> WayOut.look(seen({80.0, 0.0, 30.0}))
    refute Enum.any?(elem(WayOut.look(walk, seen({80.0, 0.0, 30.0})), 1), &match?({:ambush, _}, &1))
  end

  test "an attacker nobody fights goes for them, once, and costs health beside them; one in a fight does neither" do
    at = {50.0, 0.0, 0.0}
    {walk, _} = @points |> WayOut.new([]) |> WayOut.look(seen(at))
    far = [foe(1, {70.0, 0.0, 0.0}), foe(2, {70.0, 0.0, 2.0}, true)]
    assert {walk, [:stand, {:go_for, 1}]} = WayOut.look(walk, seen(at, foes: far))
    assert {walk, []} = WayOut.look(walk, seen(at, foes: far))

    beside = [foe(1, {53.0, 0.0, 0.0}), foe(2, {53.0, 0.0, 2.0}, true)]
    assert {walk, [{:hurt, 0.02}]} = WayOut.look(walk, seen(at, foes: beside))
    # (once a second, of two looks)
    assert {walk, []} = WayOut.look(walk, seen(at, foes: beside))

    # However many they are, no more than the cap; drawn by a player, none.
    crowd = for i <- 1..9, do: foe(i, {52.0, 0.0, i / 1})
    assert {walk, orders} = WayOut.look(walk, seen(at, foes: crowd))
    assert {:hurt, 0.1} in orders
    assert {_, []} = WayOut.look(walk, seen(at, foes: Enum.map(crowd, &%{&1 | busy?: true})))
  end

  test "they are out at the pad, and lost when they die or are gone" do
    walk = WayOut.new(@points, [@wave])
    assert {_, [:out]} = WayOut.look(walk, seen({100.0, 0.0, 37.0}))
    assert {_, [:lost]} = WayOut.look(walk, seen({50.0, 0.0, 0.0}, alive?: false))
    assert {_, [:lost]} = WayOut.look(walk, %{person: nil, players: [], foes: []})
  end

  test "the ends of a spline, which are there twice, are one point" do
    assert WayOut.points([{1.0, 0.0, 0.0}, {1.1, 0.0, 0.1}, {9.0, 0.0, 0.0}, {9.0, 0.0, 0.0}]) == [{1.0, 0.0, 0.0}, {9.0, 0.0, 0.0}]
  end
end
