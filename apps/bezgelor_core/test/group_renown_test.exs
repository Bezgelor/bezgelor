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

  test "the daily limit cuts the amount, and above it pays nothing" do
    assert GroupRenown.within_day(0, 60) == {60, 60}
    assert GroupRenown.within_day(4_990, 60) == {10, 5_000}
    assert GroupRenown.within_day(5_000, 60) == {0, 5_000}
    assert GroupRenown.within_day(5_100, 60) == {0, 5_100}
  end
end
