defmodule BezgelorWorld.VendorOpenSweepTest do
  @moduledoc """
  Every vendor in the tables opens, and the shop it opens writes to the wire. The write runs in the
  player's connection, so a stock row the packet cannot write (an id that is not a number, a cost
  type that does not fit its three bits) would end that connection when the player used the vendor
  (report: two players were disconnected at a starting-zone vendor).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorWorld.Vendor

  # Every creature a vendor table names: the NexusForever lists and the generated stock.
  defp vendor_creature_ids do
    Store.get_all_vendors()
    |> Enum.map(& &1.creature_id)
    |> Enum.uniq()
    |> Enum.sort()
  end

  test "there are vendors to sweep" do
    assert length(vendor_creature_ids()) > 100
  end

  test "every vendor opens a shop that writes to the wire" do
    failures =
      for creature_id <- vendor_creature_ids(),
          reason = open_and_write(creature_id),
          reason != :ok,
          do: {creature_id, reason}

    assert failures == [], "vendors whose shop does not open or write: #{inspect(Enum.take(failures, 20))}"
  end

  defp open_and_write(creature_id) do
    Vendor.restore_session(%{vendor: nil, buyback: [], next_id: 1})

    case Vendor.open(creature_id, 1) do
      {:ok, %ServerVendorItemsUpdated{} = packet} ->
        with :ok <- check_items(packet) do
          {:ok, writer} = ServerVendorItemsUpdated.write(packet, PacketWriter.new())
          true = byte_size(PacketWriter.to_binary(writer)) > 0
          :ok
        end

      other ->
        {:no_shop, other}
    end
  rescue
    error -> {:raised, Exception.message(error)}
  end

  defp check_items(%{items: items}) do
    bad =
      Enum.find(items, fn item ->
        not (is_integer(item.index) and is_integer(item.item_id) and is_integer(item.category_index))
      end)

    if bad, do: {:bad_item, bad}, else: :ok
  end
end
