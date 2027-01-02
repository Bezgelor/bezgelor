defmodule BezgelorCore.ItemClassTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.ItemClass

  @bits %{1 => 1, 2 => 2, 3 => 4, 4 => 8, 5 => 16, 7 => 64}

  test "each class reads its own bit" do
    for {class, bit} <- @bits do
      assert ItemClass.allows?(bit, class)
      refute ItemClass.allows?(32, class)
      for other <- Map.keys(@bits), other != class do
        refute ItemClass.allows?(bit, other)
      end
    end
  end

  test "a mask of several classes names each of them" do
    assert ItemClass.allows?(24, 4)
    assert ItemClass.allows?(24, 5)
    refute ItemClass.allows?(24, 3)
    assert ItemClass.classes(24) == [4, 5]

    assert ItemClass.allows?(68, 3)
    assert ItemClass.allows?(68, 7)
    refute ItemClass.allows?(68, 4)
    assert ItemClass.classes(68) == [3, 7]
  end

  test "0 and nil allow every class and name none" do
    for {class, _} <- @bits do
      assert ItemClass.allows?(0, class)
      assert ItemClass.allows?(nil, class)
    end
    assert ItemClass.classes(0) == []
    assert ItemClass.classes(nil) == []
  end

  test "class 0 and nil are allowed when the mask is 0 and refused otherwise" do
    assert ItemClass.allows?(0, 0)
    assert ItemClass.allows?(nil, 0)
    assert ItemClass.allows?(0, nil)
    assert ItemClass.allows?(nil, nil)
    refute ItemClass.allows?(1, 0)
    refute ItemClass.allows?(1, nil)
  end

  test "classes/1 lists the playable ids a mask names in order" do
    assert ItemClass.classes(@bits[1]) == [1]
    assert ItemClass.classes(3) == [1, 2]
    assert ItemClass.classes(0b101010) == [2, 4]
    assert ItemClass.classes(32) == []
  end
end
