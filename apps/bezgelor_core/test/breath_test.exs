defmodule BezgelorCore.BreathTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.Breath

  test "a submerged player loses the decay a second" do
    assert {99.2, +0.0} = Breath.step(100.0, true, 0.8, 1)
    {breath, damage} = Breath.step(100.0, true, 0.8, 10)
    assert_in_delta breath, 92.0, 1.0e-9
    assert damage == 0.0
  end

  test "the meter fills a step at a time and stops at the maximum" do
    assert Breath.refill(50.0) == 75.0
    assert Breath.refill(90.0) == 100.0
    assert Breath.refill_every_ms() == 2_000
  end

  test "at the surface the meter does not run down" do
    refute Breath.drains?(false, 0.8)
    assert Breath.drains?(true, 0.8)
    assert {50.0, 0.0} = Breath.step(50.0, false, 0.8, 5)
  end

  test "an empty meter under water costs a share of the maximum health a second" do
    assert {+0.0, damage} = Breath.step(0.0, true, 0.8, 1)
    assert_in_delta damage, Breath.damage_fraction(), 1.0e-9
    assert {+0.0, damage} = Breath.step(0.0, true, 0.8, 3)
    assert_in_delta damage, 3 * Breath.damage_fraction(), 1.0e-9
  end

  test "a meter that runs out part way through is charged only for the time it was empty" do
    # 0.4 left, 0.8 a second: empty after half a second of the one.
    {breath, damage} = Breath.step(0.4, true, 0.8, 1)
    assert breath == 0.0
    assert_in_delta damage, 0.5 * Breath.damage_fraction(), 1.0e-9
  end

  test "no damage while the meter is not empty, and none at the surface even from empty" do
    assert {_, +0.0} = Breath.step(0.8, true, 0.8, 1)
    assert {+0.0, +0.0} = Breath.step(0.0, false, 0.8, 1)
  end

  test "a decay of nothing (water breathing) neither drains nor hurts" do
    assert {100.0, 0.0} = Breath.step(100.0, true, 0.0, 30)
    assert {100.0, 0.0} = Breath.step(100.0, true, -1.0, 30)
    assert {50.0, 0.0} = Breath.step(50.0, true, 0.0, 0.4)
    refute Breath.drains?(true, 0.0)
  end
end
