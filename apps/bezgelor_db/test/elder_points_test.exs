defmodule BezgelorDb.ElderPointsTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.Inventory
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.CharacterCurrency

  # Made-up rules, not the client's: 100 points a gem, 1,000 points (10 gems) a week.
  @rules %{per_gem: 100, weekly_limit: 1_000}
  @week ~U[2026-12-30 10:00:00Z]
  @next_week ~U[2027-01-06 10:00:00Z]

  setup do
    {_account, character} = account_with_character()
    %{id: character.id}
  end

  defp row(id), do: Repo.get_by!(CharacterCurrency, character_id: id)
  defp add(id, amount, week \\ @week), do: Inventory.add_elder_points(id, amount, week, @rules)

  test "a character who earned nothing has no points, with or without a currency row", %{id: id} do
    assert Inventory.elder_points(id, @week) == %{points: 0, weekly: 0}
    Inventory.get_or_create_currency(id)
    assert Inventory.elder_points(id, @week) == %{points: 0, weekly: 0}
  end

  test "points add up and the gem they complete is paid on top of the gems held", %{id: id} do
    {:ok, _} = Inventory.modify_currency(id, :elder_gems, 7)

    assert {:ok, %{gained: 60, gems: 0, points: 60, weekly: 60, elder_gems: 7}} = add(id, 60)
    assert {:ok, %{gained: 190, gems: 2, points: 50, weekly: 250, elder_gems: 9}} = add(id, 190)

    assert Inventory.get_currency(id, :elder_gems) == 9
    assert Inventory.elder_points(id, @week) == %{points: 50, weekly: 250}
  end

  test "the weekly limit holds over several gains, and a gain past it writes nothing", %{id: id} do
    assert {:ok, %{gained: 950}} = add(id, 950)
    assert {:ok, %{gained: 50, gems: 1, limit_reached: true, elder_gems: 10}} = add(id, 500)
    before = row(id)

    assert {:ok, %{gained: 0, gems: 0, limit_reached: false, elder_gems: 10}} = add(id, 500)
    assert row(id) == before
  end

  test "a new week starts its count at 0 and keeps the progress towards the next gem", %{id: id} do
    assert {:ok, %{points: 0, weekly: 1_000}} = add(id, 1_000)
    assert Inventory.elder_points(id, @next_week) == %{points: 0, weekly: 0}

    assert {:ok, %{gained: 70, points: 70, weekly: 70}} = add(id, 70, @next_week)
    week_after = DateTime.add(@next_week, 7, :day)
    assert Inventory.elder_points(id, week_after) == %{points: 70, weekly: 0}
    assert {:ok, %{gems: 1, points: 0, weekly: 30, elder_gems: 11}} = add(id, 30, week_after)
  end

  test "a week start with microseconds is the same week", %{id: id} do
    assert {:ok, _} = add(id, 40, ~U[2026-12-30 10:00:00.123456Z])
    assert {:ok, %{weekly: 80}} = add(id, 40)

    assert Inventory.elder_points(id, ~U[2026-12-30 10:00:00.654321Z]) == %{
             points: 80,
             weekly: 80
           }
  end

  test "spending gems leaves the points alone, and points leave the other currencies alone", %{
    id: id
  } do
    {:ok, _} = Inventory.modify_currency(id, :gold, 500)
    assert {:ok, %{elder_gems: 2}} = add(id, 230)
    {:ok, _} = Inventory.modify_currency(id, :elder_gems, -2)

    assert Inventory.elder_points(id, @week) == %{points: 30, weekly: 230}
    assert %{elder_gems: 0, gold: 500, renown: 0} = row(id)
  end

  test "a missing character is an error, not a raise" do
    assert {:error, :character_not_found} = add(2_000_000_000, 60)
  end
end
