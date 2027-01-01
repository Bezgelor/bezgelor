defmodule BezgelorProtocol.NetworkItemRecordTest do
  @moduledoc """
  The five item record fields after Durability go where the client reads them
  (`BezgelorProtocol.Packets.World.NetworkItem` moduledoc): DyeData u32, Flags 8 bits,
  a u32 sent as 0, ExpirationTimeLeft u32, a u32 sent as 0. A bound item used to go out
  with its Soulbound bit in the third field and 1 in the fourth, which the client reads as
  an unbound item with 1 ms left. The bit stream is read back here without the client; the
  client oracle test in `client_oracle/inventory_packets_test.exs` checks the same on the
  client's own parser.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{NetworkItem, ServerItemAdd}

  # An item id with no Item2 row, so from_db adds no rune or circuit fields and the
  # test needs no client tables.
  @item_id 1

  defp stored(extra) do
    Map.merge(
      %{
        id: 4242,
        item_id: @item_id,
        container_type: :bag,
        slot: 3,
        quantity: 1,
        charges: 0,
        durability: 100,
        bound: false
      },
      extra
    )
  end

  # Read the record up to the field after ExpirationTimeLeft, in the client's order.
  defp fields(payload) do
    widths = [
      guid: 64,
      maker_character_id: 64,
      item_id: 18,
      location: 9,
      bag_index: 32,
      stack_count: 32,
      charges: 32,
      random_circuit_data: 64,
      random_glyph_data: 32,
      threshold_data: 64,
      durability: 32,
      dye_data: 32,
      flags: 8,
      unknown4c: 32,
      expiration_time_left: 32,
      unknown54: 32
    ]

    {fields, _} =
      Enum.reduce(widths, {%{}, PacketReader.new(payload)}, fn {name, bits}, {acc, reader} ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {Map.put(acc, name, value), reader}
      end)

    fields
  end

  defp encode(packet) do
    {:ok, writer} = ServerItemAdd.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "a bound item goes out Soulbound in the flags byte, with no remaining time" do
    f = stored(%{bound: true}) |> ServerItemAdd.from_db() |> encode() |> fields()

    assert f.guid == 4242
    assert f.item_id == @item_id
    assert <<f.durability::little-32>> == <<1.0::float-little-32>>
    assert f.flags == 0x01
    assert f.expiration_time_left == 0
    assert f.unknown4c == 0
    assert f.unknown54 == 0
  end

  test "an unbound item has no flags" do
    f = stored(%{bound: false}) |> ServerItemAdd.from_db() |> encode() |> fields()
    assert f.flags == 0
    assert f.expiration_time_left == 0
  end

  test "dye, flags and remaining time each go in their own field" do
    item = %{
      guid: 7,
      item_id: @item_id,
      location: :bag,
      bag_index: 0,
      stack_count: 1,
      durability: 1.0,
      dye_data: 0x0123_4567,
      flags: 0x41,
      expiration_time_left: 90_000
    }

    {:ok, writer} = ServerItemAdd.write(struct(ServerItemAdd, item), PacketWriter.new())
    f = writer |> PacketWriter.to_binary() |> fields()

    assert f.dye_data == 0x0123_4567
    assert f.flags == 0x41
    assert f.unknown4c == 0
    assert f.expiration_time_left == 90_000
    assert f.unknown54 == 0

    # The shared writer, as inspect and the guild bank call it, writes the same record.
    f2 =
      PacketWriter.new() |> NetworkItem.write_item(item) |> PacketWriter.to_binary() |> fields()

    assert Map.take(f2, [:dye_data, :flags, :expiration_time_left]) ==
             Map.take(f, [:dye_data, :flags, :expiration_time_left])
  end

  test "the crafter goes out on an item with a maker's mark, and on no other" do
    marked = %{"props" => [], "mults" => [], "maker" => "Somebody"}

    for {extra, maker} <- [
          {%{}, 0},
          {%{crafted_by: nil, circuit: marked}, 0},
          {%{crafted_by: 77, circuit: nil}, 0},
          {%{crafted_by: 77, circuit: %{marked | "maker" => nil}}, 0},
          {%{crafted_by: 77, circuit: marked}, 77}
        ] do
      f = stored(extra) |> ServerItemAdd.from_db() |> encode() |> fields()
      assert f.maker_character_id == maker
      assert f.item_id == @item_id
    end
  end

  test "ServerItemAdd carries the flags from_db sets (struct/2 would drop an unknown key)" do
    assert stored(%{bound: true}) |> ServerItemAdd.from_db() |> Map.get(:flags) == 0x01
  end
end
