defmodule BezgelorData.VendorStockTest do
  @moduledoc """
  `vendor_stock.json` (tools/vendor_inventory_generator.py): what each vendor sells, from the captured
  vendor row (`derived`), an archived retail page (`reference`) or our rules (`guess`). Only an
  archived record cites a page, no client price is copied into the file, and `Store` serves it.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{DataDir, Store}

  # Needs no client data: it reads the committed file only.
  @moduletag :no_client_data

  @data Path.join(:code.priv_dir(:bezgelor_data), "data") |> to_string()
  @stock Path.join(@data, "vendor_stock.json")

  @scratch Path.join(
             System.tmp_dir!(),
             "bezgelor_vendor_stock_test_#{System.unique_integer([:positive])}"
           )

  setup_all do
    {:ok, doc: File.read!(@stock) |> Jason.decode!()}
  end

  test "every record says where its stock comes from", %{doc: doc} do
    stock = doc["vendor_stock"]
    assert stock != []

    for record <- stock do
      assert record["provenance"] in ["derived", "reference", "guess"],
             "vendor #{record["vendor_id"]}: provenance"

      assert is_binary(record["basis"]) and record["basis"] != "",
             "vendor #{record["vendor_id"]}: basis"

      assert is_list(record["items"])
    end

    provenances = MapSet.new(stock, & &1["provenance"])
    assert "derived" in provenances
    assert "reference" in provenances
    assert "guess" in provenances
  end

  test "only an archived record cites a page, and every reference names Jabbithole", %{doc: doc} do
    assert Enum.sort(Map.keys(doc)) == ["metadata", "vendor_stock"]

    for record <- doc["vendor_stock"] do
      if record["provenance"] == "reference" do
        assert record["basis"] =~ "Jabbithole", "vendor #{record["vendor_id"]}: credit"

        # An archived page cites its snapshot; a list from Jabbithole's database names the
        # database's creature and how it was matched, and cites no URL.
        if String.starts_with?(record["basis"], "Jabbithole's database") do
          refute record["basis"] =~ "http", "vendor #{record["vendor_id"]}: no URL"
          assert record["basis"] =~ ~r/matched by (world|name)/, "vendor #{record["vendor_id"]}"
        else
          assert record["basis"] =~ "https://web.archive.org/",
                 "vendor #{record["vendor_id"]}: page"
        end
      else
        refute Jason.encode!(record) =~ "http", "vendor #{record["vendor_id"]} cites a URL"

        # A list from Jabbithole's database that is not the vendor's own: its name's, matched by stock
        # (derived), or that of the one vendor of the same name, which nothing confirms (guess).
        if String.starts_with?(record["basis"], "Jabbithole's database") do
          said =
            if record["provenance"] == "guess",
              do: "one vendor of the same name",
              else: "matched by stock"

          assert record["basis"] =~ said, "vendor #{record["vendor_id"]}"
        end
      end
    end
  end

  test "guessed weapon lists hold no Last Resort: Stalker, and say so", %{doc: doc} do
    holding =
      for r <- doc["vendor_stock"], i <- r["items"], i["item_id"] == 13_954, do: r["vendor_id"]

    assert holding == []

    said =
      Enum.filter(doc["vendor_stock"], &(&1["basis"] =~ "Last Resort: Stalker 13954 is left out"))

    assert length(said) == 32

    for record <- said do
      assert record["provenance"] == "guess", "vendor #{record["vendor_id"]}"
      assert record["vendor_type"] in ["weapons", "ranged_weapons", "arcane_weapons"]
    end
  end

  test "no price from the client's tables is copied into the file" do
    refute File.read!(@stock) =~ "client_price"
  end

  test "every record has the same shape", %{doc: doc} do
    for record <- doc["vendor_stock"] do
      for key <- ~w(vendor_id creature_id vendor_type provenance basis items) do
        assert Map.has_key?(record, key), "vendor #{record["vendor_id"]}: no #{key}"
      end

      for item <- record["items"] do
        assert item["item_id"] > 0
        assert item["quantity"] == -1
        assert item["price_multiplier"] == 1.0
      end
    end
  end

  test "the file is committed in the designed directory" do
    assert File.regular?(@stock)
    assert Path.dirname(@stock) == DataDir.designed()
  end

  test "the Store serves vendor_stock.json from the designed directory" do
    isolate_designed()

    File.cp!(@stock, Path.join(@scratch, "vendor_stock.json"))

    assert {:ok, path} = Store.vendor_inventory_source()
    assert Path.basename(path) == "vendor_stock.json"

    assert :ok = Store.reload_vendor_inventories()
    assert {:ok, record} = Store.get_vendor_inventory(1)
    assert record.provenance == "reference"
    assert record.items != []

    # Without the file there is nothing to read.
    File.rm!(Path.join(@scratch, "vendor_stock.json"))
    assert Store.vendor_inventory_source() == :none
  end

  # Points the designed directory at a scratch one. On exit the real directory is restored and the
  # table reloaded for the other tests.
  defp isolate_designed do
    File.mkdir_p!(@scratch)
    previous = Application.get_env(:bezgelor_data, :designed_dir)
    Application.put_env(:bezgelor_data, :designed_dir, @scratch)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :designed_dir, previous),
        else: Application.delete_env(:bezgelor_data, :designed_dir)

      File.rm_rf!(@scratch)
      Store.reload_vendor_inventories()
    end)
  end
end
