defmodule BezgelorDb.SupplySatchelTest do
  use BezgelorDb.DataCase, async: true

  alias BezgelorDb.{Repo, Tradeskills}

  @moduletag :database

  setup do
    {_account, character} = account_with_character()
    {:ok, id: character.id}
  end

  test "changes add to and take from what a slot holds", %{id: id} do
    assert Tradeskills.change_satchel(id, %{165 => 10, 14 => 2}) == %{165 => 10, 14 => 2}
    assert Tradeskills.change_satchel(id, %{165 => 3, 14 => -2, 20 => 0}) == %{165 => 13, 14 => 0}
    assert Tradeskills.change_satchel(id, %{}) == %{}

    assert Tradeskills.satchel(id) == %{165 => 13}
    assert Tradeskills.stored_satchel(id) == %{165 => 13}
  end

  test "taking more than a slot holds rolls the caller's transaction back", %{id: id} do
    Tradeskills.change_satchel(id, %{165 => 10, 14 => 5})

    for changes <- [%{14 => -5, 165 => -11}, %{14 => 1, 20 => -1}] do
      assert {:error, :stale_satchel} =
               Repo.transaction(fn -> Tradeskills.change_satchel(id, changes) end)

      assert Tradeskills.satchel(id) == %{165 => 10, 14 => 5}
    end
  end

  test "a character's slots are its own", %{id: id} do
    {_account, other} = account_with_character()
    Tradeskills.change_satchel(other.id, %{165 => 7})
    Tradeskills.change_satchel(id, %{165 => 10})
    Tradeskills.change_satchel(id, %{165 => -4})
    assert Tradeskills.satchel(other.id) == %{165 => 7}
  end
end
