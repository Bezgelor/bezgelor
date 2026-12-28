defmodule BezgelorProtocol.Packets.World.ServerCombatLogTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerCombatLog

  test "heal and Multi-Heal have distinct types and the same packed fields" do
    heal = %{
      amount: 180,
      overheal: 20,
      absorption: 3,
      effect_type: 10,
      cast_data: %{
        caster_id: 0x4000_0101,
        target_id: 0x4000_0202,
        spell4_id: 94_123,
        combat_result: 2
      }
    }

    for {entry, type} <- [heal: 12, multi_heal: 13] do
      assert {:ok, writer} =
               ServerCombatLog.write(%ServerCombatLog{entry: {entry, heal}}, PacketWriter.new())

      data = PacketWriter.to_binary(writer)
      assert byte_size(data) == 25

      assert {:ok, ^type, reader} = PacketReader.read_bits(PacketReader.new(data), 6)
      assert {:ok, 180, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 20, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 3, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 10, reader} = PacketReader.read_bits(reader, 8)
      assert {:ok, 0x4000_0101, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 0x4000_0202, reader} = PacketReader.read_uint32(reader)
      assert {:ok, 94_123, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, 2, reader} = PacketReader.read_bits(reader, 4)
      assert {:ok, 0, _reader} = PacketReader.read_bits(reader, 4)
    end
  end

  # The client's unpack 0x14009f6b0 and event 0x14060e330: the damage and its type, then nShield, nAbsorption,
  # nOverkill and nGlanceAmount. There is no raw damage; one given is not sent.
  test "a Transference entry has shield, absorption, overkill and glance after the damage type" do
    entry =
      {:transference,
       %{
         mitigated_damage: 101,
         raw_damage: 999,
         damage_type: 2,
         shield: 102,
         absorption: 103,
         overkill: 104,
         glance: 105,
         target_vulnerable: true,
         heals: [%{unit_id: 7, amount: 106, vital: 3, overheal: 107, absorption: 108}],
         cast_data: %{caster_id: 7, target_id: 8, spell4_id: 39_361, combat_result: 2}
       }}

    assert {:ok, writer} =
             ServerCombatLog.write(%ServerCombatLog{entry: entry}, PacketWriter.new())

    widths = [6, 32, 3, 32, 32, 32, 32, 1, 32, 32, 32, 5, 32, 32, 32, 32, 18, 4]

    {fields, _reader} =
      Enum.map_reduce(widths, PacketReader.new(PacketWriter.to_binary(writer)), fn bits, reader ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {value, reader}
      end)

    assert fields == [15, 101, 2, 102, 103, 104, 105, 1, 1, 7, 106, 3, 107, 108, 7, 8, 39_361, 2]
  end

  test "a Transference heal with no vital named is one of health" do
    entry =
      {:transference,
       %{
         heals: [%{unit_id: 7, amount: 106}],
         cast_data: %{caster_id: 7, target_id: 8, spell4_id: 39_361, combat_result: 2}
       }}

    assert {:ok, writer} =
             ServerCombatLog.write(%ServerCombatLog{entry: entry}, PacketWriter.new())

    {:ok, _skipped, reader} =
      skip(PacketReader.new(PacketWriter.to_binary(writer)), [6, 32, 3, 32, 32, 32, 32, 1, 32])

    assert {:ok, 7, reader} = PacketReader.read_uint32(reader)
    assert {:ok, 106, reader} = PacketReader.read_uint32(reader)
    # Health in the client's Vital table; 0 is Invalid.
    assert {:ok, 1, _reader} = PacketReader.read_bits(reader, 5)
  end

  defp skip(reader, widths) do
    Enum.reduce(widths, {:ok, nil, reader}, fn bits, {:ok, _value, reader} ->
      PacketReader.read_bits(reader, bits)
    end)
  end
end
