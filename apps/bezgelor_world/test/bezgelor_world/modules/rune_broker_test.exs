defmodule BezgelorWorld.Modules.RuneBrokerTest do
  @moduledoc """
  The rune broker (apps/bezgelor_mod_rune_broker) enabled through the registry, at its call site in
  `BezgelorWorld.Vendor.open/2`: a listed vendor's shop gains runes after its own items, a vendor that is not
  listed and a module that is off change nothing, and whatever a filter returns is made safe before the client
  sees it. The test process is the player's connection (the vendor session lives in its process dictionary).
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  alias Bezgelor.Modules
  alias BezgelorData.Runes
  alias BezgelorWorld.Vendor

  # Supply Officer Mazzu: 24 items in 4 categories (vendor_test.exs); Armorer Thaako has an empty shop.
  @mazzu 24_491
  @thaako 21_264

  defmodule Junk do
    @moduledoc false
    # Returns the first item twice, an id the client has no row for, a string id, and one real item.
    def filter(:vendor_stock, stock, _ctx) do
      first = hd(stock.items)

      %{
        stock
        | items:
            stock.items ++ [first, %{item_id: 999_999_999}, %{item_id: "7"}, %{item_id: 13_179}]
      }
    end
  end

  defmodule Drops do
    @moduledoc false
    def filter(:vendor_stock, stock, _ctx), do: %{stock | items: Enum.drop(stock.items, 2)}
  end

  setup do
    on_exit(fn -> Bezgelor.Hooks.put_table(%{}) end)
    :ok = Modules.reload()
  end

  defp open(creature) do
    {:ok, packet} = Vendor.open(creature, 77)
    packet
  end

  test "a listed vendor offers its own items first and then runes, numbered in order" do
    plain = open(@mazzu)
    assert length(plain.items) == 24

    :ok = Modules.enable(:rune_broker)
    :ok = Modules.put_setting(:rune_broker, :vendors, "#{@mazzu}")
    :ok = Modules.put_setting(:rune_broker, :max_items, 10)
    packet = open(@mazzu)

    assert Enum.take(packet.items, 24) == plain.items
    runes = Enum.drop(packet.items, 24)
    assert length(runes) == 10
    assert Enum.all?(runes, &(Runes.rune_elements(&1.item_id) != nil))
    assert Enum.map(packet.items, & &1.index) == Enum.to_list(1..34)
    assert packet.categories == plain.categories
  end

  test "an empty shop becomes a rune shop, and a vendor that is not listed is as it was" do
    :ok = Modules.enable(:rune_broker)
    :ok = Modules.put_setting(:rune_broker, :vendors, "#{@thaako}")
    assert [_ | _] = open(@thaako).items
    assert length(open(@mazzu).items) == 24
  end

  test "with the module off nothing changes" do
    :ok = Modules.enable(:rune_broker)
    :ok = Modules.put_setting(:rune_broker, :vendors, "#{@thaako}")
    :ok = Modules.disable(:rune_broker)
    assert open(@thaako).items == []
  end

  test "core drops repeats, ids the client has no row for and malformed entries, and renumbers" do
    Bezgelor.Hooks.put_table(%{vendor_stock: [{Junk, :junk, 50}]})
    packet = open(@mazzu)
    ids = Enum.map(packet.items, & &1.item_id)

    assert ids == Enum.uniq(ids)
    refute 999_999_999 in ids
    assert Enum.map(packet.items, & &1.index) == Enum.to_list(1..length(ids))
    assert length(ids) == 24
  end

  test "a filter that removes entries leaves the shop numbered from 1 without gaps" do
    Bezgelor.Hooks.put_table(%{vendor_stock: [{Drops, :drops, 50}]})
    packet = open(@mazzu)
    assert length(packet.items) == 22
    assert Enum.map(packet.items, & &1.index) == Enum.to_list(1..22)
  end
end
