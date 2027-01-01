defmodule BezgelorMod.DungeonScaling.CurveTest do
  use ExUnit.Case, async: true

  alias BezgelorMod.DungeonScaling.Curve

  test "a size takes the value listed for it" do
    c = Curve.parse("1:0.25,2:0.5,5:1.0")
    assert Curve.value(c, 1) == 0.25
    assert Curve.value(c, 2) == 0.5
    assert Curve.value(c, 5) == 1.0
  end

  test "a size that is not listed takes the next smaller listed size; below the smallest, the smallest" do
    c = Curve.parse("2:0.5,5:1.0")
    assert Curve.value(c, 1) == 0.5
    assert Curve.value(c, 3) == 0.5
    assert Curve.value(c, 4) == 0.5
    assert Curve.value(c, 20) == 1.0
  end

  test "spaces and the order of the list do not matter" do
    assert Curve.value(Curve.parse(" 5 : 1.0 , 1:0.25 "), 1) == 0.25
  end

  test "nothing usable is 1.0, and entries that are not numbers are left out" do
    assert Curve.value(Curve.parse(""), 3) == 1.0
    assert Curve.value(Curve.parse("nonsense"), 3) == 1.0
    assert Curve.value(Curve.parse("a:b,2:0.5,3:x"), 3) == 0.5
    assert Curve.value(Curve.parse("0:0.5,-1:0.1,2:0"), 2) == 1.0
  end
end
