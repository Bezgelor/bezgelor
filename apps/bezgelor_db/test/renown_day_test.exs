defmodule BezgelorDb.RenownDayTest do
  use BezgelorDb.DataCase

  alias BezgelorCore.GroupRenown
  alias BezgelorDb.Inventory
  alias BezgelorDb.Schema.CharacterCurrency
  alias BezgelorDb.Repo

  @day ~D[2026-12-27]
  @next_day ~D[2026-12-28]

  defp currency_row(cid), do: Repo.get_by!(CharacterCurrency, character_id: cid)

  test "adds without a day" do
    {_account, character} = account_with_character()
    assert {:ok, 60, 60} = Inventory.add_renown(character.id, 60)
    assert Inventory.get_currency(character.id, :renown) == 60
    assert currency_row(character.id).renown_day == nil
    assert currency_row(character.id).renown_day_count == 0
  end

  test "two payments on one day add up in the count" do
    {_account, character} = account_with_character()
    assert {:ok, 40, 40} = Inventory.add_renown(character.id, 40, @day)
    assert {:ok, 60, 100} = Inventory.add_renown(character.id, 60, @day)
    row = currency_row(character.id)
    assert Inventory.get_currency(character.id, :renown) == 100
    assert row.renown_day == @day
    assert row.renown_day_count == 100
  end

  test "after the limit a payment is a quarter, also for the part that crosses it" do
    {_account, character} = account_with_character()
    left = GroupRenown.daily_limit() - 40
    assert {:ok, ^left, ^left} = Inventory.add_renown(character.id, left, @day)
    # 40 up to the limit, a quarter of the other 20.
    assert {:ok, 45, 5_005} = Inventory.add_renown(character.id, 60, @day)
    assert {:ok, 15, 5_020} = Inventory.add_renown(character.id, 60, @day)
    row = currency_row(character.id)
    assert row.renown == 5_020
    assert row.renown_day == @day
    assert row.renown_day_count == 5_020
  end

  test "the next day starts at 0" do
    {_account, character} = account_with_character()
    assert {:ok, 5_000, 5_000} = Inventory.add_renown(character.id, 5_000, @day)
    assert {:ok, 15, 5_015} = Inventory.add_renown(character.id, 60, @day)
    assert {:ok, 60, 5_075} = Inventory.add_renown(character.id, 60, @next_day)
    row = currency_row(character.id)
    assert row.renown_day == @next_day
    assert row.renown_day_count == 60
  end

  test "day nil does not touch the count" do
    {_account, character} = account_with_character()
    assert {:ok, 60, 60} = Inventory.add_renown(character.id, 60, @day)
    assert {:ok, 25, 85} = Inventory.add_renown(character.id, 25)
    row = currency_row(character.id)
    assert row.renown == 85
    assert row.renown_day == @day
    assert row.renown_day_count == 60
  end

  test "the count is read from the row, so a later read goes on from there" do
    {_account, character} = account_with_character()
    assert {:ok, 40, 40} = Inventory.add_renown(character.id, 40, @day)
    assert currency_row(character.id).renown_day_count == 40
    assert {:ok, 60, 100} = Inventory.add_renown(character.id, 60, @day)
    assert currency_row(character.id).renown_day_count == 100
  end

  test "another currency payment leaves the two columns alone" do
    {_account, character} = account_with_character()
    assert {:ok, 60, 60} = Inventory.add_renown(character.id, 60, @day)
    assert {:ok, _currency} = Inventory.modify_currency(character.id, :gold, 100)
    row = currency_row(character.id)
    assert row.renown_day == @day
    assert row.renown_day_count == 60
    assert row.gold == 100
  end

  test "a missing character is an error, not a raise" do
    assert {:error, :character_not_found} = Inventory.add_renown(2_000_000_000, 60, @day)
    assert {:error, :character_not_found} = Inventory.add_renown(2_000_000_000, 60)
  end
end
