defmodule BezgelorWorld.Rewards.BoomBoxTest do
  @moduledoc """
  The daily Boom-Box: given with the first world entry of a login day to an account that has a home, taken from the
  account inventory, and opened for one of its recorded contents, an Elite FABkit now and then.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.{AccountItems, DailyLogins}
  alias BezgelorProtocol.Packets.World.{ServerAccountItemAdd, ServerDailyLoginUpdate}
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.{Housing, Inventory}
  alias BezgelorWorld.Rewards.{BoomBox, Login}

  @box 44_359
  @elite_garden 44_808

  setup do
    {account, character} = account_with_character(level: 50)
    loot = Application.get_env(:bezgelor_world, :loot, [])
    on_exit(fn -> Application.put_env(:bezgelor_world, :loot, loot) end)
    {:ok, account: account, c: character}
  end

  defp home(character), do: {:ok, _} = Housing.ensure_residence(character)

  defp boxes(account),
    do: for(%{account_item_id: 29} = row <- AccountItems.list(account.id), do: row)

  defp login(character),
    do: Enum.filter(Login.packets(character), &match?(%ServerAccountItemAdd{}, &1))

  # The login day of today counted long ago: the next world entry is of a new day.
  defp next_day(account),
    do: DailyLogins.set(account.id, %{last_login_on: Date.add(Date.utc_today(), -1)})

  test "the first world entry of a day gives one to an account with a home, the second none", %{
    account: account,
    c: c
  } do
    home(c)
    packets = Login.packets(c)

    assert [%ServerAccountItemAdd{item: %{account_item_id: 29}}] =
             Enum.filter(packets, &match?(%ServerAccountItemAdd{}, &1))

    assert Enum.any?(packets, &match?(%ServerDailyLoginUpdate{login_days_total: 1}, &1))
    assert [_] = boxes(account)

    AccountItems.take(account.id, hd(boxes(account)).id)
    assert login(c) == []
    assert boxes(account) == []

    next_day(account)
    assert [_] = login(c)
  end

  test "none comes while one waits", %{account: account, c: c} do
    home(c)
    assert [_] = login(c)
    next_day(account)
    assert login(c) == []
    assert [_] = boxes(account)
  end

  test "an account without a home gets none", %{account: account, c: c} do
    assert login(c) == []
    assert boxes(account) == []

    # The home of another character of the account counts.
    other = create_character!(account.id, %{level: 50})
    home(other)
    next_day(account)
    assert [_] = login(c)
  end

  test "none is given where housing finds are off", %{account: account, c: c} do
    home(c)
    Application.put_env(:bezgelor_world, :loot, decor: 0)
    assert BoomBox.new_day(account.id) == []
  end

  test "taken and opened it gives one of its contents, an Elite FABkit at its recorded weight", %{
    account: account,
    c: c
  } do
    home(c)
    assert [_] = login(c)
    ctx = %{account_id: account.id, character_id: c.id, character: c}
    {packets, [:items_changed | _]} = Items.take(ctx, hd(boxes(account)).id)
    assert packets != []
    assert boxes(account) == []

    contents = Store.decor_chest(@box).contents

    {before, [{@elite_garden, weight} | _]} =
      Enum.split_while(contents, &(elem(&1, 0) != @elite_garden))

    total = contents |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    point = ((before |> Enum.map(&elem(&1, 1)) |> Enum.sum()) + weight / 2) / total

    box = c.id |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == @box))
    opener = %{id: c.id, name: c.name, level: 50}

    assert {:ok, _packets, [{@elite_garden, 1}]} =
             Salvage.salvage(opener, box.id, rand: fn -> point end)

    held = c.id |> Inventory.load()
    assert Inventory.item_count(held, @elite_garden) == 1
    assert Inventory.item_count(held, @box) == 0
  end
end
