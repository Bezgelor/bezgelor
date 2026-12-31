defmodule BezgelorProtocol.Packets.World.ServerMailAvailableAttachmentTest do
  @moduledoc """
  The fields of an attached item, in the order the client reads them (WildStar64 `0x1400a9450`). Its mail window
  (`0x1406b33f0`) works the item's stats out of them, the 18 bits after ThresholdData being the power core.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerMailAvailable

  defp payload(attachments) do
    mail = %{mail_id: 1, attachments: attachments}

    {:ok, writer} =
      ServerMailAvailable.write(%ServerMailAvailable{mails: [mail]}, PacketWriter.new())

    PacketWriter.to_binary(writer)
  end

  # The mail's own fields up to its attachment count, for a mail without texts: two empty strings of 8 bits each.
  @mail_bits 1 + 32 + 64 + 32 + 14 + 8 + 8 + 21 + 21 + 18 + 4 + 64 + 64 + 32 + 32 + 14 + 64 + 32

  defp read(reader, widths) do
    Enum.map_reduce(widths, reader, fn width, reader ->
      {:ok, value, reader} = PacketReader.read_bits(reader, width)
      {value, reader}
    end)
  end

  test "an attached item: circuit, slot types, power core, multipliers, runes" do
    attachment = %{
      item_id: 81_698,
      stack_count: 2,
      charges: 3,
      random_circuit_data: 0x0100_0000_0000_2123,
      random_glyph_data: 0x0D14,
      threshold_data: 5,
      core_item_id: 82_657,
      microchips: [11, 12, 13, 14, 15],
      glyphs: [78_240, 0, 0, 9]
    }

    header = List.duplicate(1, @mail_bits)
    {_header, reader} = [attachment] |> payload() |> PacketReader.new() |> read(header)

    {values, _reader} =
      read(reader, [18, 32, 32, 32, 32, 32, 32, 32, 18] ++ List.duplicate(32, 13))

    assert values ==
             [81_698, 2, 3, 0x2123, 0x0100_0000, 0x0D14, 5, 0, 82_657] ++
               [11, 12, 13, 14, 15] ++ [78_240, 0, 0, 9, 0, 0, 0, 0]
  end
end
