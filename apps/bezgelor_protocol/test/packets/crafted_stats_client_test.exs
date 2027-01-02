defmodule BezgelorProtocol.CraftedStatsClientTest do
  @moduledoc """
  The stats the client works out for a crafted item from the item message, for each of the ten stats
  a socket takes (GitHub #2158). `client_stats/1` follows the client's own steps (WildStar64.exe):

    * the seven data bytes and the count in the top byte (0x40bd50); with a count below 1 the
      client drops them all (0x40c660, 0x40bdf0);
    * a socket (ItemStat type 4) reads its byte as property plus one (0x40e7a8 to 0x40e7b6), and
      takes only a budgeted, craftable property with a crafting group (0x40f120);
    * a socket without such a property is an error for the whole item as soon as any data byte is
      set (0x40e7d8 to 0x40e7e5), and then the item has no stats at all (0x40cad8).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.Chat.Formats
  alias BezgelorProtocol.Packets.World.NetworkItem

  # Focus pool, multi-hit, strikethrough, deflect, critical hit, critical mitigation, critical
  # severity, intensity, vigor, glance.
  @stats [5, 29, 32, 33, 34, 37, 47, 56, 57, 58]

  # Items made with a circuit board: weapons with one, two and three sockets, and a module, which
  # has no rune slots.
  @one 81_281
  @two 81_411
  @three 81_458
  @module 84_036

  @socket 4
  # The property the client reads from an empty socket: a row without flags.
  @none 197

  defp crafted(item_id, props), do: sent(item_id, circuit(props))

  defp circuit(props) do
    %{
      "props" => props ++ List.duplicate(0, 5 - length(props)),
      "mults" => [1.0, 1.0, 1.0, 1.0, 1.0],
      "apsp" => 1,
      "apsp_max" => 2,
      "core" => 13_940
    }
  end

  defp sent(item_id, circuit), do: item_id |> stored(circuit) |> NetworkItem.from_db()

  # A chat link's item, which the client reads by the same steps (0x1404112e0).
  defp linked(item_id, props) do
    {:item_full, link} = item_id |> stored(circuit(props)) |> Formats.item_link()
    assert link.world_requirement_item2_id == 13_940
    assert link.charge_amounts == [1.0, 1.0, 1.0, 1.0, 1.0]
    %{item_id: link.item2_id, random_circuit_data: link.circuit_data}
  end

  defp stored(item_id, circuit) do
    %{
      id: 90_000 + item_id,
      item_id: item_id,
      container_type: :bag,
      slot: 1,
      quantity: 1,
      charges: 0,
      durability: 100,
      circuit: circuit
    }
  end

  defp client_stats(item) do
    word = Map.get(item, :random_circuit_data, 0)
    data = if word >>> 56 >= 1, do: word &&& 0x00FF_FFFF_FFFF_FFFF, else: 0
    {:ok, %{stat_id: stat_id}} = Store.get(:items, item.item_id)
    {:ok, stat} = Store.get(:item_stats, stat_id)

    read =
      for {@socket, i} <- Enum.with_index(stat.types) do
        property = socket_property(data >>> (8 * i) &&& 0xFF)
        if takes?(property), do: property, else: :empty
      end

    cond do
      :empty not in read -> read
      data != 0 -> :error
      true -> []
    end
  end

  defp socket_property(0), do: @none
  defp socket_property(byte), do: byte - 1

  defp takes?(property) do
    case Store.get(:unit_properties, property) do
      {:ok, p} ->
        (p.flags &&& 0x204) == 0x204 and
          (Map.get(p, :itemCraftingGroupFlagBitMask, 0) &&& 0x7F) != 0

      _ ->
        false
    end
  end

  test "a socket takes these ten stats" do
    assert Enum.filter(Enum.map(Store.list(:unit_properties), & &1.id), &takes?/1) |> Enum.sort() ==
             @stats
  end

  for stat <- @stats do
    test "stat #{stat} is shown as chosen, in every socket" do
      stat = unquote(stat)
      [a, b | _] = @stats -- [stat]

      assert client_stats(crafted(@one, [stat])) == [stat]
      assert client_stats(crafted(@two, [stat, a])) == [stat, a]
      assert client_stats(crafted(@two, [a, stat])) == [a, stat]
      assert client_stats(crafted(@three, [a, b, stat])) == [a, b, stat]
      assert client_stats(crafted(@module, [stat, b])) == [stat, b]
    end
  end

  test "a chat link shows the ten stats as the item does" do
    for stat <- @stats, other = hd(@stats -- [stat]) do
      assert client_stats(linked(@one, [stat])) == [stat]
      assert client_stats(linked(@three, [other, stat, other])) == [other, stat, other]
      assert client_stats(linked(@module, [stat, other])) == [stat, other]
    end
  end

  test "an item with sockets that nobody crafted has no stats, and is no error" do
    for item_id <- [@one, @two, @three, @module] do
      assert client_stats(sent(item_id, nil)) == []
    end
  end

  # Such an item cannot be made: the server refuses a craft with a socket left empty
  # (`BezgelorWorld.Crafting.Circuit.evaluate/1`).
  test "one empty socket would cost the item all its stats" do
    assert client_stats(crafted(@two, [34])) == :error
  end
end
