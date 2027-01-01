defmodule BezgelorWorld.Housing.SmallPlugsTest do
  @moduledoc """
  The Geyser Gully (HousingPlugItem 537), the Hedge Maze (98), the Zen Pond (290), the Retris Tower (562) and the seats of
  four plugs, pure (#1020): the units their plugs stand and the client data their scripts name. The same plugs in a residence are in `SmallPlugsFlowTest`; Lazarin's Laboratory (577), which
  has a room, is in `PlugRoomsTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Handler.ChairHandler
  alias BezgelorWorld.Housing.Plugs
  alias BezgelorWorld.Scripts.Housing.{GeyserGully, PlugCritters, RetrisTower}

  # Spell4EffectType ForcedMove and UnitPropertyModifier; the property FallingDamageMultiplier.
  @forced_move 3
  @property 11
  @fall_damage 134

  # A plug's units about {0, 0, 0}.
  defp places(plug, facing) do
    for %{creature_id: id, position: [x, y, z]} <-
          Plugs.prop_unit_spawns(7, 2, plug, facing, {0.0, 0.0, 0.0}),
        do: {id, {x, y, z}}
  end

  test "the two plugs stand their three units at every facing; the Large Hedge Maze has none" do
    for {name, plug, creature} <- [
          {"Geyser Gully", 537, GeyserGully.jet()},
          {"Hedge Maze", 98, PlugCritters.jabbit()}
        ],
        facing <- 0..3 do
      assert Data.name(Data.plug(plug)) == name
      assert [{^creature, _}, {^creature, _}, {^creature, _}] = places(plug, facing)
    end

    assert Data.name(Data.plug(99)) == "Large Hedge Maze"
    assert Enum.all?(0..3, &(places(99, &1) == []))
  end

  test "the leap names the plug, throws its caster up and takes the damage of the fall away" do
    assert {:ok, %{description: description}} = Store.get(:spells, GeyserGully.leap())
    assert description =~ "Geyser"

    effects = Store.get_spell4_effects(GeyserGully.leap())
    assert Enum.any?(effects, &(&1.effectType == @forced_move))

    assert Enum.any?(
             effects,
             &(&1.effectType == @property and &1[:dataBits00] == @fall_damage and
                 &1[:durationTime] == 5000)
           )
  end

  test "a player is in a geyser over its vent, not beside it, under it or high above it" do
    vent = {10.0, 2.0, 10.0}
    assert GeyserGully.in_jet?({11.2, 2.4, 10.0}, vent)
    assert GeyserGully.in_jet?({10.0, 1.4, 10.0}, vent)
    refute GeyserGully.in_jet?({12.0, 2.4, 10.0}, vent)
    refute GeyserGully.in_jet?({10.0, 0.0, 10.0}, vent)
    refute GeyserGully.in_jet?({10.0, 6.0, 10.0}, vent)
  end

  defp runs, do: PlugCritters.jabbit() |> PlugCritters.stops() |> elem(1)

  test "each jabbit stands at a stop of its own run, by a place the original game's were recorded at" do
    # A place of each of the three parts of the maze, recorded as whole metres.
    recorded = [{-10, -9}, {6, 0}, {-2, 9}]

    stops =
      for {{_, {x, _, z}}, run} <- Enum.zip(places(98, 2), runs()) do
        assert {x, z} in run
        {x, z}
      end

    for {{x, z}, {rx, rz}} <- Enum.zip(stops, recorded),
        do: assert(:math.sqrt((x - rx) ** 2 + (z - rz) ** 2) <= 1.0)
  end

  test "a jabbit goes to the stop before or after the one it is at; from between two to the nearest" do
    jabbit = PlugCritters.jabbit()

    for run <- runs(), {stop, i} <- Enum.with_index(run) do
      beside = for n <- [i - 1, i + 1], n in 0..(length(run) - 1), do: Enum.at(run, n)
      assert Enum.sort(PlugCritters.next_stops(jabbit, stop)) == Enum.sort(beside)
    end

    [[{ax, az}, {bx, bz} | _] | _] = runs()
    between = {ax + (bx - ax) * 0.4, az + (bz - az) * 0.4}
    assert PlugCritters.next_stops(jabbit, between) == [{ax, az}]
  end

  test "the Zen Pond has four fish under its water, at places of the pool, and each may go to any other of it" do
    fish = PlugCritters.fish()
    {:pool, pool} = PlugCritters.stops(fish)
    assert {:ok, %{description: "Housing - 1x1 Koi Pond" <> _}} = Store.get_creature_full(fish)
    assert Data.name(Data.plug(290)) == "Zen Pond"

    for facing <- 0..3 do
      stood = places(290, facing)
      assert length(stood) == 4

      # (the pond's water is at -0.6, its bottom there at -1.6 or lower)
      for {id, {x, y, z}} <- stood do
        assert id == fish
        assert {x, z} in pool
        assert y < -0.6 and y > -1.6
      end
    end

    for stop <- pool, do: assert(PlugCritters.next_stops(fish, stop) == List.delete(pool, stop))
    # The ponds of the Hot Springs and the Meditation Spot have none.
    for plug <- [394, 289], do: assert(places(plug, 2) == [])
  end

  test "the Retris Tower's spell is its plug's: four times the jump, a quarter of gravity, no damage from a fall" do
    assert [{17_700, {+0.0, +0.0, +0.0}}] = places(562, 2)
    assert Data.name(Data.plug(562)) == "Retris Tower"

    assert {:ok, %{description: "Housing 1x1 - Datablock Plug" <> _}} =
             Store.get(:spells, RetrisTower.gravity())

    given =
      for %{effectType: @property} = e <- Store.get_spell4_effects(RetrisTower.gravity()),
          into: %{} do
        <<value::float-32>> = <<e[:dataBits02] || 0::32>>
        {e[:dataBits00], value}
      end

    assert %{129 => 4.0, 130 => 0.25, @fall_damage => +0.0} = given
  end

  test "the Retris Tower reaches the players on its plot at any height, and no others" do
    middle = {100.0, -5.0, 100.0}
    assert RetrisTower.on_plot?({115.0, -5.0, 85.0}, middle)
    assert RetrisTower.on_plot?({100.0, 185.0, 100.0}, middle)
    refute RetrisTower.on_plot?({117.0, -5.0, 100.0}, middle)
    refute RetrisTower.on_plot?({100.0, -5.0, 83.0}, middle)

    # Down in a hollow of the plot, but not in a room far below it.
    assert RetrisTower.on_plot?({100.0, -29.0, 100.0}, middle)
    refute RetrisTower.on_plot?({100.0, -31.0, 100.0}, middle)
  end

  test "every seat of a plug is a chair the client lets a player sit on, one for each chair drawn" do
    for {name, plug, seats} <- [
          {"Tiki Hangout", 575, [{"Tiki Hangout Chair", 28}]},
          {"Tournament Ground", 570, [{"Tournament Ground Chair", 20}]},
          {"Underground Casino", 561, [{"Gambling Den Chair", 5}]},
          {"Boxing Gym", 521, [{"Stool", 1}, {"Bench", 1}]}
        ] do
      assert Data.name(Data.plug(plug)) == name

      units =
        for %{active_prop_id: prop, creature_id: id} = u <-
              Plugs.prop_unit_spawns(7, 2, plug, 2, {0.0, 0.0, 0.0}),
            ChairHandler.chair?(id),
            do: {creature_name(id), prop, u.position}

      for {chair, n} <- seats, do: assert(Enum.count(units, &(elem(&1, 0) == chair)) == n)
      assert length(units) == seats |> Enum.map(&elem(&1, 1)) |> Enum.sum()
      # Each has a prop of its own.
      assert units |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == length(units)

      assert Enum.all?(units, fn {_, prop, [x, _, z]} ->
               prop > 0 and abs(x) <= 16 and abs(z) <= 32
             end)
    end

    # The places that the original game's Stool and Bench were recorded at, in whole metres.
    gym =
      for %{creature_id: id, position: [x, _, z]} <-
            Plugs.prop_unit_spawns(7, 1, 521, 2, {0.0, 0.0, 0.0}),
          do: {id, floor(x), floor(z)}

    assert {57_205, 10, 11} in gym
    assert {56_822, 10, 22} in gym
  end

  defp creature_name(id) do
    {:ok, creature} = Store.get_creature_full(id)
    creature |> Data.name() |> String.split("{") |> hd()
  end
end
