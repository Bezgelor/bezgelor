defmodule BezgelorCore.GroupRenownTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.GroupRenown

  test "at level 50 without Signature the amount by difficulty and group size" do
    assert for(d <- 1..6, do: GroupRenown.amount(d, 50, 5)) == [15, 22, 37, 60, 93, 135]
    assert for(d <- 1..6, do: GroupRenown.amount(d, 50, 4)) == [6, 9, 15, 24, 37, 54]
    assert for(d <- 1..6, do: GroupRenown.amount(d, 50, 3)) == [4, 6, 11, 18, 28, 40]
    assert for(d <- 1..6, do: GroupRenown.amount(d, 50, 2)) == [3, 4, 7, 12, 18, 27]
    assert for(d <- 7..12, do: GroupRenown.amount(d, 50, 5)) == [15, 22, 37, 60, 93, 135]
    assert for(d <- 7..12, do: GroupRenown.amount(d, 50, 2)) == [3, 4, 7, 12, 18, 27]
  end

  test "alone pays nothing" do
    assert GroupRenown.amount(4, 50, 1) == 0
    assert GroupRenown.amount(4, 50, 0) == 0
  end

  test "difficulty 1 at level 1 with two players still pays 1" do
    assert GroupRenown.amount(1, 1, 2) == 1
  end

  test "Signature pays a quarter more" do
    assert GroupRenown.amount(6, 50, 5, true) == 168
  end

  test "level 10 and 20 with five players" do
    # 60 * 0.2 = 12, 60 * 0.35 = 21
    assert GroupRenown.amount(4, 10, 5) == 12
    assert GroupRenown.amount(4, 20, 5) == 21
  end

  test "level 25 and 35 with five players, and between two points" do
    # 60 * 0.4 = 24, 60 * 0.7 = 42, 60 * 0.55 = 33
    assert GroupRenown.amount(4, 25, 5) == 24
    assert GroupRenown.amount(4, 35, 5) == 42
    assert GroupRenown.amount(4, 30, 5) == 33
  end

  test "raid and world bosses weigh as much as the top rank" do
    assert for(d <- 13..24, uniq: true, do: GroupRenown.amount(d, 50, 5)) == [135]
    assert for(d <- 13..24, uniq: true, do: GroupRenown.amount(d, 50, 2)) == [27]
  end

  test "an unknown difficulty pays nothing" do
    assert GroupRenown.amount(nil, 50, 5) == 0
    assert GroupRenown.amount(0, 50, 5) == 0
    assert GroupRenown.amount(25, 50, 5) == 0
  end

  test "up to the day's limit a kill pays in full, after it a quarter" do
    assert GroupRenown.within_day(0, 60) == {60, 60}
    assert GroupRenown.within_day(4_940, 60) == {60, 5_000}
    # The kill that crosses the limit: 10 in full, a quarter of the other 50.
    assert GroupRenown.within_day(4_990, 60) == {22, 5_012}
    assert GroupRenown.within_day(5_000, 60) == {15, 5_015}
    assert GroupRenown.within_day(5_100, 60) == {15, 5_115}
  end

  test "after the limit a paid kill still pays at least 1, an unpaid one nothing" do
    assert GroupRenown.within_day(5_000, 3) == {1, 5_001}
    assert GroupRenown.within_day(5_000, 1) == {1, 5_001}
    assert GroupRenown.within_day(5_000, 0) == {0, 5_000}
  end
end
