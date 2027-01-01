defmodule BezgelorWorld.Script.MalgravePartsTest do
  @moduledoc "The parts carried on the Malgrave Trail (`Scripts.MalgraveTrail.Parts`): pure functions."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Scripts.MalgraveTrail.Parts

  @moduletag :no_client_data

  # Rusty's Scrapyard: a pipe, a bucket and a wheel for each Broken Well.
  @wells %{
    "pile" => 19_702,
    "parts" => [1, 2, 3],
    "to" => 19_717,
    "objective" => 40,
    "per" => "unit"
  }

  defp find!(parts, targets, player) do
    {part, parts} = Parts.find(@wells, parts, targets, player)
    {part, parts}
  end

  test "empty hands search a pile, full hands fit a part" do
    parts = Parts.new()
    refute Parts.refuses?(@wells, parts, :ann, 19_702)
    assert Parts.refuses?(@wells, parts, :ann, 19_717)

    {1, parts} = find!(parts, [:a], :ann)
    assert Parts.refuses?(@wells, parts, :ann, 19_702)
    refute Parts.refuses?(@wells, parts, :ann, 19_717)
    # Somebody else's hands are their own, and other units are not this script's.
    refute Parts.refuses?(@wells, parts, :bob, 19_702)
    refute Parts.refuses?(@wells, parts, :ann, 33_173)
    refute Parts.refuses?(nil, parts, :ann, 19_702)
  end

  test "a well takes each part once, and is whole with all three" do
    {1, parts} = find!(Parts.new(), [:a, :b], :ann)
    assert {:fitted, 1, false, [], parts} = Parts.fit(@wells, parts, [:a, :b], :ann, :a)
    assert parts.loads == %{}

    # The well begun is finished first.
    {2, parts} = find!(parts, [:a, :b], :ann)
    {3, parts} = find!(parts, [:a, :b], :bob)
    {1, parts} = find!(parts, [:a, :b], :cat)

    # It has its pipe: the second one is for the other well, and stays in hand.
    assert Parts.fit(@wells, parts, [:a, :b], :cat, :a) == :no
    assert {:fitted, 2, false, [], parts} = Parts.fit(@wells, parts, [:a, :b], :ann, :a)
    assert {:fitted, 3, true, [], parts} = Parts.fit(@wells, parts, [:a, :b], :bob, :a)
    assert {:fitted, 1, false, [], _} = Parts.fit(@wells, parts, [:a, :b], :cat, :b)
  end

  test "nobody with empty hands fits anything" do
    assert Parts.fit(@wells, Parts.new(), [:a], :ann, :a) == :no
  end

  test "a carrier who stands about holds up nobody: the part is found again, and the one left over goes" do
    parts =
      Enum.reduce([:ann, :bob, :cat], Parts.new(), fn player, parts ->
        {_, parts} = find!(parts, [:a], player)
        parts
      end)

    {1, parts} = find!(parts, [:a], :dan)
    assert {:fitted, 1, false, [:ann], parts} = Parts.fit(@wells, parts, [:a], :dan, :a)
    assert parts.loads |> Map.keys() |> Enum.sort() == [:bob, :cat]
  end

  test "a pile gives nothing once nothing is missing" do
    parts = %{Parts.new() | fitted: %{a: [3, 2, 1]}}
    assert Parts.find(@wells, parts, [:a], :ann) == nil
    assert Parts.find(@wells, parts, [], :ann) == nil
  end

  test "who drops the part, dies or leaves carries none; the spell may come a moment late" do
    carried = %{alive?: true, holds?: true}
    empty = %{alive?: true, holds?: false}
    {1, parts} = find!(Parts.new(), [:a], :ann)

    assert {parts, []} = Parts.look(parts, %{ann: empty})
    assert {held, []} = Parts.look(parts, %{ann: carried})
    assert {%{loads: none}, [:ann]} = Parts.look(held, %{ann: empty})
    assert none == %{}
    assert {_, [:ann]} = Parts.look(held, %{ann: %{carried | alive?: false}})
    assert {_, [:ann]} = Parts.look(held, %{})
  end

  test "a spell that never comes leaves empty hands after a while" do
    {1, parts} = find!(Parts.new(), [:a], :ann)
    empty = %{ann: %{alive?: true, holds?: false}}

    parts =
      Enum.reduce(1..12, parts, fn _, parts ->
        {parts, []} = Parts.look(parts, empty)
        parts
      end)

    assert {_, [:ann]} = Parts.look(parts, empty)
  end
end
