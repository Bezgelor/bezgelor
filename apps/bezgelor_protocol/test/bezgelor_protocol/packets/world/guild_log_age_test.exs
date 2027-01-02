defmodule BezgelorProtocol.Packets.World.GuildLogAgeTest do
  @moduledoc """
  The age of a guild log line on the wire. The client shows a bank log line's age as the sent
  number with its sign turned (WildStar64.exe 0x14057dddd, `fOccuredAgoDays`), and adds the number
  to its clock for the guild news (0x14057e331): an age is sent as days below zero.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: G

  defp entry(type, days_ago),
    do: %{
      id: 9,
      type: type,
      character_id: 1,
      item_id: 0,
      amount: 5,
      extra: 0,
      days_ago: days_ago
    }

  defp reader(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    writer |> PacketWriter.to_binary() |> PacketReader.new()
  end

  defp skip(reader, bits) do
    {:ok, _value, reader} = PacketReader.read_bits(reader, bits)
    reader
  end

  # A line: id 64, type 17, character, item, amount and extra 64 each, then the age.
  defp age(reader) do
    {:ok, days, reader} = reader |> skip(64 + 17 + 4 * 64) |> PacketReader.read_float32()
    {days, reader}
  end

  # Credits in and out, a repair, an item in and out of a tab, a news line.
  @types [1000, 1001, 2000, 100_000, 100_001, 3]

  test "every line of a log is as many days before now as it is old" do
    for type <- @types do
      packet = %G.EventLog{
        id: 7,
        bank_log: type >= 1000,
        entries: [entry(type, 0.125), entry(type, 2.5), entry(type, 0.0)]
      }

      # Guild 14 + 64, bank log 1, count 32.
      reader = packet |> reader() |> skip(14 + 64 + 1 + 32)
      {ages, _reader} = Enum.map_reduce(1..3, reader, fn _, reader -> age(reader) end)

      assert ages == [-0.125, -2.5, 0.0]
    end
  end

  test "so is a line added while the log is open" do
    packet = %G.EventLogChange{id: 7, entry: entry(3, 0.125)}
    {days, _reader} = packet |> reader() |> skip(14 + 64) |> age()
    assert days == -0.125
  end
end
