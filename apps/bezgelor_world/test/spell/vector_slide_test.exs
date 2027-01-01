defmodule BezgelorWorld.Spell.VectorSlideTest do
  @moduledoc "VectorSlide (effect 142) as the client moves its own player by it (0x1403a56c5; `Spell.VectorSlide`)."
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.VectorSlide

  @holes [88_034 | Enum.to_list(88_143..88_150)]

  test "every tier of the hole draws to its primary target at 4 m/s" do
    for id <- @holes do
      {:ok, spell4} = Store.get(:spells, id)
      assert VectorSlide.pull_speed(spell4) == 4.0
    end
  end

  test "no other spell's slide runs, and no other row of the hole is one" do
    # Starmap's Black Hole (85457) has the same kind of row.
    {:ok, starmap} = Store.get(:spells, 85_457)
    assert VectorSlide.pull_speed(starmap) == nil
    refute Enum.any?(Store.get_spell4_effects(85_457), &VectorSlide.runs?/1)

    assert for(row <- Store.get_spell4_effects(88_034), VectorSlide.runs?(row), do: row.id) == [
             230_482
           ]
  end

  test "it goes straight to the unit at its speed" do
    assert {x, y, z} = VectorSlide.drift({3.0, 2.0, 4.0}, {0.0, 0.0, 0.0}, 4.0, 250)
    assert_in_delta x, 2.4, 1.0e-6
    assert_in_delta z, 3.2, 1.0e-6
    # The height goes along the line to the unit.
    assert_in_delta y, 1.6, 1.0e-6
  end

  test "nearer than 1 m it slows with the square of the distance, as the client's own steps do" do
    for from <- [6.0, 1.5, 0.9, 0.4] do
      # The client's rule in steps of 1 ms.
      stepped =
        Enum.reduce(1..250, from, fn _, d ->
          d - if(d >= 1.0, do: 4.0, else: if(d > 0.1, do: 4.0 * d * d, else: 0.0)) * 0.001
        end)

      assert {x, _, _} = VectorSlide.drift({from, 0.0, 0.0}, {0.0, 0.0, 0.0}, 4.0, 250)
      assert_in_delta x, stepped, 0.01
    end
  end

  test "a unit at the place stays" do
    assert VectorSlide.drift({0.1, 0.0, 0.0}, {0.0, 0.0, 0.0}, 4.0, 250) == nil
    assert VectorSlide.drift({0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}, 4.0, 250) == nil
  end
end
