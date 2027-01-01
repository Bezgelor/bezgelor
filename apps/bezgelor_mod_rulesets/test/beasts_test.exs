defmodule BezgelorMod.Rulesets.BeastsTest do
  @moduledoc "The beasts of a Boaring Adventure, against the creatures the server places."
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorMod.Rulesets.Beasts

  # WorldZone ids: each side's own zones, and the ones both go to. Auroria, Ellevar, Deradune; Algoroc, Galeras, Celestion;
  # Malgrave, Whitevale, Wilderrun, Grimvault.
  @own %{"dominion" => [36, 37, 483], "exile" => [13, 29, 248]}
  @shared [137, 377, 1402, 2033]
  @worlds [22, 51, 1061]

  # A kill pays down to three levels below the hunter, and so far above it is still a fair fight.
  @reach 3

  setup_all do
    placed =
      for world <- @worlds,
          {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world),
          %{entity_type: 0} = spawn <- spawns,
          {:ok, creature} <- [Store.get_creature_full(spawn.creature_id)],
          creature.maxLevel - creature.minLevel <= 8,
          uniq: true,
          do: {root(spawn.area_id), spawn.creature_id, creature.minLevel..creature.maxLevel}

    {:ok, placed: placed}
  end

  defp root(zone_id) do
    case BezgelorData.get_zone(zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 -> root(parent)
      _ -> zone_id
    end
  end

  defp near?(levels, level), do: not Range.disjoint?(levels, (level - @reach)..(level + @reach))

  test "each side has something to hunt at every level of the hunt", %{placed: placed} do
    for {side, own} <- @own do
      hunted =
        for {zone, creature, levels} <- placed,
            zone in own or zone in @shared,
            Beasts.hunted?(creature, side),
            do: levels

      empty = Enum.reject(6..49, fn level -> Enum.any?(hunted, &near?(&1, level)) end)
      assert empty == [], "#{side} has nothing to hunt at #{inspect(empty)}"
    end
  end

  test "every kind of beast is placed where its side goes", %{placed: placed} do
    for {side, own} <- @own, kind <- Beasts.kinds(side) do
      assert Enum.any?(placed, fn {zone, creature, _levels} ->
               (zone in own or zone in @shared) and
                 match?({:ok, %{unitRaceId: ^kind}}, Store.get_creature_full(creature))
             end),
             "no creature of kind #{kind} for #{side}"
    end
  end

  # A Razorback Cuboar, a Grimtooth Nibbler (a chompacabra) and a Frost-Striped Pumera, which both sides hunt.
  test "the sides hunt different beasts" do
    for {creature, exile?, dominion?} <- [
          {36_622, false, true},
          {47_297, true, false},
          {22_600, true, true}
        ] do
      assert Beasts.hunted?(creature, "exile") == exile?
      assert Beasts.hunted?(creature, "dominion") == dominion?
      refute Beasts.hunted?(creature, nil)
    end

    refute Beasts.hunted?(nil, "exile")
    refute Beasts.hunted?(999_999_999, "exile")
    assert Enum.map([167, 166, 0, nil], &Beasts.side/1) == ["exile", "dominion", nil, nil]
  end
end
