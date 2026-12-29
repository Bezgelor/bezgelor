defmodule BezgelorData.VendorInventoriesTest do
  use ExUnit.Case, async: true

  # vendor_stock.json (tools/vendor_inventory_generator.py): a vendor with an archived
  # retail page has exactly that list (provenance reference); a vendor without one keeps a filtered
  # list chosen by vendor type (provenance guess) that the server offers. The one captured vendor
  # is `derived`. The tests that compare with the harvested page facts need
  # `priv/data/ground_truth` and are skipped without it.

  alias BezgelorData.Store

  @data Path.join(:code.priv_dir(:bezgelor_data), "data") |> to_string()

  defp load(path), do: @data |> Path.join(path) |> File.read!() |> Jason.decode!()

  defp facts, do: load("ground_truth/jabbithole_vendors.json")["creatures"]

  # A list from an archived page (a list from Jabbithole's database is reference too, but has no page).
  defp page?(inv),
    do:
      inv["provenance"] == "reference" and
        not String.starts_with?(inv["basis"], "Jabbithole's database")

  # A client table: BEZGELOR_DATA_DIR first, then priv/data (BezgelorData.DataDir).
  defp load_extracted(name),
    do: name |> BezgelorData.DataDir.resolve() |> File.read!() |> Jason.decode!()

  setup_all do
    inventories = load("vendor_stock.json")["vendor_stock"]
    items = load_extracted("items.json")["items"]
    texts = load_extracted("texts.json")["texts"]
    {:ok, inventories: inventories, items: items, texts: texts}
  end

  @tag :ground_truth
  test "a vendor with an archived page sells exactly the page's list, in its order",
       %{inventories: inventories} do
    facts = facts()
    reference = Enum.filter(inventories, &page?/1)
    assert length(reference) >= 60

    for inv <- reference do
      fact = Map.fetch!(facts, to_string(inv["creature_id"]))
      retail = fact["stock"]["value"] |> Enum.map(&hd/1) |> Enum.uniq()
      ours = Enum.map(inv["items"], & &1["item_id"])

      assert ours == retail,
             "#{inv["name"]} (#{inv["creature_id"]}) differs from its archived page"

      assert inv["basis"] =~ fact["stock"]["source"], "#{inv["name"]}: basis cites the page"

      for item_id <- ours, do: assert({:ok, _} = Store.get(:items, item_id))
    end
  end

  @tag :ground_truth
  test "a vendor with a page has no guess record, and a vendor without one has no page",
       %{inventories: inventories} do
    facts = facts()

    for inv <- inventories, inv["provenance"] != "derived" do
      key = to_string(inv["creature_id"])
      has_page = Map.has_key?(facts, key) and facts[key]["stock"]["value"] != []
      assert has_page == page?(inv), "vendor #{inv["vendor_id"]}"
    end
  end

  test "a guessed list holds no retail-only or unbuyable item, and its basis says what was filtered",
       %{inventories: inventories, items: items, texts: texts} do
    by_id = Map.new(items, &{&1["id"], &1})
    guessed = Enum.filter(inventories, &(&1["provenance"] == "guess"))
    assert length(guessed) >= 300

    for inv <- guessed do
      # (The list of the one vendor of the same name is a recorded one: nothing was filtered from it.)
      assert inv["basis"] =~ "filtered" or inv["basis"] =~ "one vendor of the same name",
             "vendor #{inv["vendor_id"]}: basis does not mention the filter"

      for entry <- inv["items"] do
        item = Map.fetch!(by_id, entry["item_id"])
        name = Map.get(texts, to_string(item["name_text_id"])) || ""
        name = String.trim(name)

        refute String.starts_with?(name, ["Deprecated", "DEPRECATED", "zz", "TEST", "[PH]"]),
               "vendor #{inv["vendor_id"]} offers #{entry["item_id"]} \"#{name}\""

        # The filtered list still names real client items.
        assert {:ok, _item} = Store.get(:items, entry["item_id"])
      end
    end
  end

  test "Amylee Silverstand (the case that opened issue 213) sells her archived 16 items, not 100",
       %{inventories: inventories} do
    amylee = Enum.find(inventories, &(&1["creature_id"] == 312))
    assert amylee["provenance"] == "reference"
    assert length(amylee["items"]) == 16
    assert Enum.all?(amylee["items"], &(&1["retail_price_copper"] > 0))
  end

  test "archived prices are kept as the pages showed them", %{inventories: inventories} do
    items =
      for inv <- inventories, inv["provenance"] == "reference", item <- inv["items"], do: item

    # An archived entry shows a price in credits, or none where the item is bought with another
    # currency. The server prices every item from the client's tables, not from these.
    priced = Enum.filter(items, &Map.has_key?(&1, "retail_price_copper"))
    assert priced != []
    assert Enum.all?(priced, &(&1["retail_price_copper"] > 0))
  end

  test "the store reaches a creature's inventory", %{inventories: inventories} do
    inv = Enum.find(inventories, &(&1["creature_id"] == 312))
    assert {:ok, record} = Store.get_vendor_inventory_for_creature(312)
    assert record.provenance == "reference"
    assert length(record.items) == length(inv["items"])
    assert Store.get_vendor_inventory_for_creature(1) == :error
  end

  test "a vendor with no archived page sells its list from Jabbithole's database, in its order (Merchant Jonas)",
       %{inventories: inventories} do
    jonas = Enum.find(inventories, &(&1["creature_id"] == 38_259))
    assert jonas["provenance"] == "reference"
    assert jonas["basis"] =~ ~s(vendor "Merchant Jonas") and jonas["basis"] =~ "matched by world"

    assert [%{"item_id" => 14_963, "retail_price_copper" => 7950}, %{"item_id" => 14_968} | _] =
             jonas["items"]

    database =
      Enum.filter(inventories, &String.starts_with?(&1["basis"] || "", "Jabbithole's database"))

    assert length(database) >= 150

    for inv <- database, item <- inv["items"] do
      # Its own list is `reference`; the list of its name, when Jabbithole did not see it, `derived`,
      # or `guess` where the name has one vendor only.
      expected =
        cond do
          inv["basis"] =~ "matched by stock" -> "derived"
          inv["basis"] =~ "one vendor of the same name" -> "guess"
          true -> "reference"
        end

      assert inv["provenance"] == expected, "#{inv["name"]} (#{inv["creature_id"]})"

      assert {:ok, _} = Store.get(:items, item["item_id"]),
             "#{inv["name"]}: item #{item["item_id"]}"
    end
  end

  test "a vendor Jabbithole did not see sells the list every vendor of its name sold (Settler vendors)",
       %{inventories: inventories} do
    # The Settler improvements' vendors stand beside a depot only once the improvement is built, so no
    # capture spawns them and several creatures share a name; where all of Jabbithole's vendors of the
    # name sold the same items, ours sell those (derived). A name whose vendors differ stays a guess.
    by_stock = Enum.filter(inventories, &((&1["basis"] || "") =~ "matched by stock"))
    assert length(by_stock) >= 10

    for inv <- by_stock do
      assert inv["provenance"] == "derived"
      assert inv["items"] != [], "#{inv["name"]} (#{inv["creature_id"]})"

      # Two or more vendors of the name agree.
      assert [_, vendors] = Regex.run(~r/sold \((\d+) vendors/, inv["basis"])
      assert String.to_integer(vendors) >= 2, "#{inv["name"]} (#{inv["creature_id"]})"
    end

    totems =
      inventories
      |> Enum.filter(&(&1["name"] == "Settler Tech-Totem Vendor"))
      |> Enum.map(fn inv ->
        {inv["creature_id"], inv["items"] |> Enum.map(& &1["item_id"]) |> Enum.sort()}
      end)

    assert length(totems) >= 6

    assert Enum.all?(totems, fn {_, items} -> items == [14_724, 14_726, 14_727] end),
           inspect(totems)
  end

  test "a list that rests on one vendor of the same name is a guess, and its basis holds no name",
       %{inventories: inventories} do
    one = Enum.filter(inventories, &((&1["basis"] || "") =~ "one vendor of the same name"))
    assert length(one) >= 40

    for inv <- one do
      assert inv["provenance"] == "guess", "#{inv["name"]} (#{inv["creature_id"]})"
      assert inv["items"] != [], "#{inv["name"]} (#{inv["creature_id"]})"
      refute inv["basis"] =~ inv["name"], "#{inv["creature_id"]}: the basis spells the name"
    end
  end

  # The goods of the recorded lists that join the list of the type (`ADDED_GOODS` of the generator).
  @added_goods [12_048, 28_551, 36_572] ++
                 [14_840, 14_841, 14_881, 14_882, 14_963, 14_976] ++
                 [49_146, 49_147, 49_152, 49_153, 49_154, 49_155] ++
                 [14_428, 14_461, 18_563, 18_566, 18_605, 18_606]

  test "a reputation vendor keeps its type's list and the added goods; its recorded list stays in the file",
       %{inventories: inventories} do
    listed = Enum.filter(inventories, &Map.has_key?(&1, "recorded"))
    assert length(listed) >= 38
    # The first nine of the type's list (20759 and 20760 are retired and never offered).
    first = [12_044, 12_045, 12_046, 12_047, 12_049, 20_759, 20_760, 31_813, 12_050]

    for inv <- listed do
      sold = Enum.map(inv["items"], & &1["item_id"])
      recorded = Enum.map(inv["recorded"]["items"], & &1["item_id"])

      # Of its recorded list it has the added goods and those of its type's list.
      assert recorded -- sold == recorded -- (@added_goods ++ first), "#{inv["creature_id"]}"
      assert Enum.drop(sold, 9) -- @added_goods == [], "#{inv["creature_id"]}"
      assert inv["provenance"] == "guess", "#{inv["creature_id"]}"
      assert Enum.take(sold, 9) == first, "#{inv["creature_id"]}"

      assert String.starts_with?(inv["recorded"]["basis"], "Jabbithole's database"),
             "#{inv["creature_id"]}"
    end

    # As served: {creature, in the recorded list only, added}.
    for {creature, kept, added} <- [
          # (48214 and 21418 are decor nothing else gives: BezgelorData.DecorSources)
          {56_787, [48_115], [48_214]},
          {45_676, [18_593], [21_418]},
          {59_880, [47_563], [14_963, 18_605]}
        ] do
      inv = Enum.find(listed, &(&1["creature_id"] == creature))
      recorded = Enum.map(inv["recorded"]["items"], & &1["item_id"])
      served = creature |> Store.get_vendor_items_for_creature() |> Enum.map(& &1.item_id)

      assert (kept ++ added) -- recorded == [], "#{creature}: not recorded"
      assert kept -- served == kept, "#{creature}: more than the added goods"
      assert added -- served == [], "#{creature}: an added good is missing"
    end
  end

  test "a reputation vendor with a recorded list still serves its type's list", %{
    inventories: inventories
  } do
    for %{"recorded" => _, "creature_id" => creature} <- inventories do
      served = creature |> Store.get_vendor_items_for_creature() |> Enum.map(& &1.item_id)

      assert [12_044, 12_045, 12_046, 12_047, 12_049, 31_813, 12_050] -- served == [],
             "#{creature}"
    end
  end
end
