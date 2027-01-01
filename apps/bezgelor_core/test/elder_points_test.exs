defmodule BezgelorCore.ElderPointsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  @moduletag :no_client_data

  alias BezgelorCore.ElderPoints

  # Made-up rules, not the client's: 100 points a gem, 1,000 points (10 gems) a week.
  @rules %{per_gem: 100, weekly_limit: 1_000}

  defp earn(points, weekly, amount),
    do: ElderPoints.earn(%{points: points, weekly: weekly}, amount, @rules)

  test "points short of a gem are kept as progress" do
    assert earn(20, 320, 30) == %{
             gained: 30,
             gems: 0,
             points: 50,
             weekly: 350,
             limit_reached: false
           }
  end

  test "the exact price of a gem pays it and leaves no progress" do
    assert earn(60, 60, 40) == %{
             gained: 40,
             gems: 1,
             points: 0,
             weekly: 100,
             limit_reached: false
           }
  end

  test "one gain can pay several gems and keeps the rest" do
    assert earn(50, 50, 275) == %{
             gained: 275,
             gems: 3,
             points: 25,
             weekly: 325,
             limit_reached: false
           }
  end

  test "a gain that crosses the weekly limit is cut to what the week has left" do
    assert earn(70, 970, 500) == %{
             gained: 30,
             gems: 1,
             points: 0,
             weekly: 1_000,
             limit_reached: true
           }
  end

  test "a gain that lands on the weekly limit counts in full and reaches it" do
    assert earn(70, 970, 30) == %{
             gained: 30,
             gems: 1,
             points: 0,
             weekly: 1_000,
             limit_reached: true
           }
  end

  test "past the weekly limit nothing is gained, and the limit is not announced again" do
    assert earn(40, 1_000, 500) == %{
             gained: 0,
             gems: 0,
             points: 40,
             weekly: 1_000,
             limit_reached: false
           }
  end

  test "progress from last week counts towards the first gem of the new week" do
    assert earn(90, 0, 10) == %{gained: 10, gems: 1, points: 0, weekly: 10, limit_reached: false}
  end

  test "a week above the limit takes nothing away" do
    assert earn(40, 1_200, 500) == %{
             gained: 0,
             gems: 0,
             points: 40,
             weekly: 1_200,
             limit_reached: false
           }
  end

  test "zero or a negative amount changes nothing" do
    for amount <- [0, -50] do
      assert earn(40, 300, amount) == %{
               gained: 0,
               gems: 0,
               points: 40,
               weekly: 300,
               limit_reached: false
             }
    end
  end

  property "over any series of gains no point is lost or made, and the week never passes its limit" do
    check all(start <- integer(0..99), amounts <- list_of(integer(0..400), max_length: 30)) do
      {balance, gems} =
        Enum.reduce(amounts, {%{points: start, weekly: 0}, 0}, fn amount, {balance, gems} ->
          result = ElderPoints.earn(balance, amount, @rules)
          {Map.take(result, [:points, :weekly]), gems + result.gems}
        end)

      assert balance.weekly == min(Enum.sum(amounts), 1_000)
      assert balance.points in 0..99
      assert gems * 100 + balance.points == start + balance.weekly
    end
  end
end
