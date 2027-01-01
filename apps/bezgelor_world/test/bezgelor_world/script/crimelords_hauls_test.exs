defmodule BezgelorWorld.Script.CrimelordsHaulsTest do
  @moduledoc "The goods carried in the Crimelords of Whitevale (`Scripts.CrimelordsOfWhitevale.Hauls`): pure functions."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.Hauls

  @moduletag :no_client_data

  @crates %{"good" => 24_302, "carrying" => 39_360, "to" => 24_306, "objectives" => [277]}
  @bikes %{"good" => 24_365, "vehicle" => 24_295, "marker" => 24_380, "reach" => 10, "objectives" => [278]}
  @rollo {0.0, 0.0, 0.0}

  defp at(position, holds?, alive? \\ true), do: %{position: position, holds?: holds?, alive?: alive?}

  # One carrier, seen so many times in a row.
  defp after_looks(haul, loads, seen, place, n), do: Enum.reduce(1..n, {loads, [], []}, fn _, {l, _, _} -> Hauls.look(haul, l, %{1 => seen}, place) end)

  test "a carrier picks up no second crate; Rollo takes nothing from somebody with empty hands" do
    refute Hauls.refuses?(@crates, %{}, 1, 24_302)
    assert Hauls.refuses?(@crates, %{}, 1, 24_306)
    loads = Hauls.take(%{}, 1, @rollo)
    assert Hauls.refuses?(@crates, loads, 1, 24_302)
    refute Hauls.refuses?(@crates, loads, 1, 24_306)
    # Somebody else's load is not theirs, and an event with no goods refuses nothing.
    refute Hauls.refuses?(@crates, loads, 2, 24_302)
    refute Hauls.refuses?(nil, %{}, 1, 24_306)
    refute Hauls.refuses?(@bikes, %{}, 1, 24_306)
  end

  test "a crate that is dropped lies where its carrier stood" do
    loads = Hauls.take(%{}, 1, {20.0, 0.0, 0.0})
    {loads, [], []} = Hauls.look(@crates, loads, %{1 => at({18.0, 0.0, 0.0}, false)}, nil)
    {loads, [], []} = Hauls.look(@crates, loads, %{1 => at({15.0, 0.0, 0.0}, true)}, nil)
    assert Hauls.look(@crates, loads, %{1 => at({12.0, 0.0, 0.0}, false)}, nil) == {%{}, [], [{1, {12.0, 0.0, 0.0}}]}
  end

  test "a carrier who dies or leaves drops it too: at their body, or where they were last seen" do
    {loads, [], []} = Hauls.look(@crates, Hauls.take(%{}, 1, {20.0, 0.0, 0.0}), %{1 => at({15.0, 0.0, 0.0}, true)}, nil)
    assert Hauls.look(@crates, loads, %{1 => at({14.0, 0.0, 0.0}, true, false)}, nil) == {%{}, [], [{1, {14.0, 0.0, 0.0}}]}
    assert Hauls.look(@crates, loads, %{1 => nil}, nil) == {%{}, [], [{1, {15.0, 0.0, 0.0}}]}
  end

  test "being near the container delivers a bike that is driven, and no bike that is not" do
    loads = Hauls.take(%{}, 1, {400.0, 0.0, 0.0})
    {loads, [], []} = Hauls.look(@bikes, loads, %{1 => at({11.0, 5.0, 0.0}, true)}, @rollo)
    assert Hauls.look(@bikes, loads, %{1 => at({8.0, 5.0, 5.0}, true)}, @rollo) == {%{}, [1], []}
    assert {_, [], [{1, _}]} = Hauls.look(@bikes, loads, %{1 => at({8.0, 5.0, 5.0}, false)}, @rollo)
  end

  test "a player who never got on the bike gives it back; the carrier of a crate keeps it" do
    stands = at({400.0, 0.0, 0.0}, false)
    loads = Hauls.take(%{}, 1, {400.0, 0.0, 0.0})
    assert {%{1 => _}, [], []} = after_looks(@bikes, loads, stands, @rollo, 12)
    assert after_looks(@bikes, loads, stands, @rollo, 13) == {%{}, [], [{1, {400.0, 0.0, 0.0}}]}
    assert {%{1 => _}, [], []} = after_looks(@crates, loads, stands, nil, 50)
  end
end
