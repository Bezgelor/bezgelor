defmodule BezgelorWorld.Housing.DecorChestsTest do
  @moduledoc """
  Housing decor chests (Item2Type 451) opened from the bags with a right-click (ClientItemUseLootBag): a chest
  with a source gives its items to the bags, decor and FABkits alike, and an account item to the account
  inventory (`priv/data/decor_chests.json`, `BezgelorWorld.Crafting.LootBags`). The player sends decor from the
  bags to the crate (the client's `ItemSentToCrate`). A chest whose items do not fit in the bags stays in them.
  """
  use BezgelorDb.DataCase

  import Ecto.Query

  alias BezgelorData.Housing, as: HousingData
  alias BezgelorDb.{AccountItems, Repo}
  alias BezgelorDb.Schema.ResidenceDecor
  alias BezgelorWorld.{Housing, Inventory}
  alias BezgelorWorld.Crafting.Salvage

  @quaint 41_983
  # Its five pieces as the archived Jabbithole page lists them: Wooden Bed 21557, Pine Tree (Wide) 15331,
  # Round Rug (Red and Blue) 30760, Round Table (Wooden) 30593, Sofa Bench (Blue) 30615, by HousingDecorInfo id
  @quaint_decor [27, 37, 168, 271, 517]
  @exile_train 89_007
  @exile_train_decor [3151, 3152]
  @feretory 38_317
  @shardspire_unlock 86_684
  @shardspire_account_item 907
  @decor_bag 83_616
  @outdoor_set 41_985
  @spring_fencing 86_899
  # Flowering vines and arbors 86671-86676, white picket fence 86677-86681, by HousingDecorInfo id
  @spring_fencing_decor Enum.to_list(3065..3075)
  # The bags (InventoryLocation 1) and an item that takes one bag slot per copy, to fill them
  @bags 1
  @filler 1

  setup do
    {account, character} = account_with_character(level: 50)

    %{
      account_id: account.id,
      c: %{id: character.id, name: character.name, level: 50},
      cid: character.id
    }
  end

  defp give(cid, item_id) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1)
    {:ok, _} = Inventory.commit(model)
    item(cid, item_id)
  end

  defp item(cid, item_id),
    do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp open(c, %{location: location, index: index, id: guid}, opts \\ []) do
    case Keyword.get(opts, :rand) do
      nil -> Salvage.use_item(c, %{location: location, bag_index: index, item_guid: guid})
      rand -> Salvage.salvage(c, guid, rand: rand)
    end
  end

  # The decor in the bags, by HousingDecorInfo id, one per item held
  defp bag_decor(cid) do
    held =
      for %{item_id: id, quantity: n} <- cid |> Inventory.load() |> Inventory.items(),
          decor = HousingData.item_decor(id),
          _ <- 1..n,
          do: decor

    Enum.sort(held)
  end

  defp crated(cid) do
    case Housing.residence_of(cid) do
      nil ->
        []

      %{id: rid} ->
        Repo.all(
          from(d in ResidenceDecor,
            where: d.residence_id == ^rid and d.decor_type == 0,
            select: d.decor_info_id
          )
        )
        |> Enum.sort()
    end
  end

  test "a furniture set gives its five decor pieces to the bags, none to the crate", %{
    c: c,
    cid: cid
  } do
    assert {:ok, _packets, yield} = open(c, give(cid, @quaint))

    assert count(cid, @quaint) == 0
    assert bag_decor(cid) == @quaint_decor

    assert yield |> Enum.map(fn {id, 1} -> HousingData.item_decor(id) end) |> Enum.sort() ==
             @quaint_decor

    assert crated(cid) == []
  end

  test "a Train Set (Exile) gives its two Exile pieces", %{c: c, cid: cid} do
    assert {:ok, _packets, [_, _]} = open(c, give(cid, @exile_train))
    assert bag_decor(cid) == @exile_train_decor
  end

  test "the Feretory gives one piece by its weight, a FABkit or decor, to the bags", %{
    c: c,
    cid: cid
  } do
    %{open: :one, contents: contents} = BezgelorData.Store.decor_chest(@feretory)
    total = contents |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    # The first FABkit of the list, and the roll that lands on it
    {before, [{fabkit, weight} | _]} =
      Enum.split_while(contents, fn {id, _} -> HousingData.item_decor(id) != nil end)

    point = ((before |> Enum.map(&elem(&1, 1)) |> Enum.sum()) + weight / 2) / total

    assert {:ok, _packets, [{^fabkit, 1}]} = open(c, give(cid, @feretory), rand: fn -> point end)
    assert count(cid, fabkit) == 1
    assert bag_decor(cid) == []

    # The lowest roll lands on the first item, a decor piece
    {first, _} = hd(contents)
    assert HousingData.item_decor(first) != nil
    assert {:ok, _packets, [{^first, 1}]} = open(c, give(cid, @feretory), rand: fn -> 0.0 end)
    assert bag_decor(cid) == [HousingData.item_decor(first)]
    assert count(cid, @feretory) == 0
  end

  # The reward of "Snowbound Survivors" (quest 10484): one of the six decor items the client lists before it.
  test "Elby's Decor Bag gives one piece of the refugee camp's decor", %{c: c, cid: cid} do
    pieces = [85_935, 85_936, 85_937, 85_939, 85_940, 85_941]
    decor = Enum.map(pieces, &HousingData.item_decor/1)

    for {roll, piece} <- [{0.0, hd(pieces)}, {0.99, List.last(pieces)}] do
      assert {:ok, _packets, [{^piece, 1}]} = open(c, give(cid, 85_942), rand: fn -> roll end)
      assert count(cid, piece) == 1
    end

    assert count(cid, 85_942) == 0
    assert bag_decor(cid) == Enum.sort([hd(decor), List.last(decor)])
  end

  test "the Shardspire Canyon FABKit Unlock gives its FABkit in the account inventory", %{
    c: c,
    cid: cid,
    account_id: account_id
  } do
    assert {:ok, _packets, []} = open(c, give(cid, @shardspire_unlock))
    assert count(cid, @shardspire_unlock) == 0
    assert [%{account_item_id: @shardspire_account_item}] = AccountItems.list(account_id)
  end

  # Opening the chest frees its own slot, which holds one of the set's five pieces: with the bags otherwise
  # full the open is refused and the chest is kept, with nothing given.
  test "a chest opened with full bags is kept", %{c: c, cid: cid} do
    chest = give(cid, @quaint)
    free = cid |> Inventory.load() |> Inventory.free_slots(@bags)
    for _ <- 1..free//1, do: give(cid, @filler)
    assert cid |> Inventory.load() |> Inventory.free_slots(@bags) == 0

    assert {:error, :item_inventory_full} = open(c, chest)
    assert count(cid, @quaint) == 1
    assert bag_decor(cid) == []
    assert crated(cid) == []
  end

  test "the Housing Decor Bag gives three different items of the Feretory's list", %{
    c: c,
    cid: cid
  } do
    %{open: :one, picks: 3, contents: contents} = BezgelorData.Store.decor_chest(@decor_bag)

    # The lowest roll each time lands on the first item not yet given
    given = contents |> Enum.take(3) |> Enum.map(&elem(&1, 0))
    decor = for id <- given, d = HousingData.item_decor(id), do: d

    assert {:ok, _packets, yield} = open(c, give(cid, @decor_bag), rand: fn -> 0.0 end)
    assert count(cid, @decor_bag) == 0
    assert Enum.sort(yield) == given |> Enum.map(&{&1, 1}) |> Enum.sort()
    assert bag_decor(cid) == Enum.sort(decor)
  end

  test "the Outdoor Furniture Set gives five different landscape pieces", %{
    c: c,
    cid: cid
  } do
    %{open: :one, picks: 5, contents: contents} = BezgelorData.Store.decor_chest(@outdoor_set)

    first_five = contents |> Enum.take(5) |> Enum.map(&HousingData.item_decor(elem(&1, 0)))

    assert {:ok, _packets, yield} = open(c, give(cid, @outdoor_set), rand: fn -> 0.0 end)
    assert length(yield) == 5
    assert bag_decor(cid) == Enum.sort(first_five)
    assert bag_decor(cid) |> Enum.uniq() |> length() == 5
  end

  test "the Spring Fencing Decor Bag gives its fence, vines and arbors", %{c: c, cid: cid} do
    assert {:ok, _packets, _yield} = open(c, give(cid, @spring_fencing))
    assert bag_decor(cid) == @spring_fencing_decor
  end

  # The Expedition Supplies (Item2Type 449) were refused. Their archived Jabbithole pages (as Shiphand
  # Supplies) record decor and dyes, and runes and AMPs that are retired now: one live decor or dye item per
  # open, by its recorded count (the Basic bag: the Aurin Landing Pad 11 of its 258 records, Rowsbrown Dye 4).
  # The later rows 92630-92632 give their namesakes' lists. With every roll at 0 the bag gives its first item.
  test "the Expedition Supplies give one live decor or dye item, by its recorded weight",
       %{c: c, cid: cid} do
    basic = BezgelorData.Store.decor_chest(55_396).contents
    assert {71_858, 11} in basic and {29_787, 4} in basic

    for {bag, namesake} <- [
          {55_396, 55_396},
          {55_397, 55_397},
          {55_398, 55_398},
          {92_630, 55_396},
          {92_631, 55_397},
          {92_632, 55_398}
        ] do
      assert %{open: :one, picks: 1, contents: [{first, _} | _] = contents} =
               BezgelorData.Store.decor_chest(bag),
             "bag #{bag}"

      assert contents == BezgelorData.Store.decor_chest(namesake).contents

      for {id, weight} <- contents do
        assert {:ok, row} = BezgelorData.Store.get(:items, id)
        assert weight > 0
        refute BezgelorWorld.Marketplace.Rules.retired_item?(id), "bag #{bag}: #{id} retired"
        assert row.type_id == 332 or HousingData.item_decor(id), "bag #{bag}: item #{id}"
      end

      had = count(cid, first)
      item = give(cid, bag)
      assert {:ok, _packets, [{^first, 1}]} = open(c, item, rand: fn -> 0.0 end)
      assert count(cid, bag) == 0
      assert count(cid, first) == had + 1
    end
  end

  test "every decor chest opens" do
    chests = for %{id: id} <- BezgelorData.items_by_type(451), do: id

    assert chests != []
    assert Enum.reject(chests, &BezgelorData.Store.decor_chest/1) == []
  end
end
