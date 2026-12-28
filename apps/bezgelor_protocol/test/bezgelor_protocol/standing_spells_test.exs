defmodule BezgelorProtocol.StandingSpellsTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  import Bitwise

  alias BezgelorCore.Entity
  alias BezgelorProtocol.{PacketReader, PacketWriter, StandingSpells}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, SpellInit}

  @jabbit 19_950
  @guid 0x4000_7777

  defp encode(packet) do
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()
  end

  test "the frozen jabbit wears Deep Freeze 28262 for its lifetime, bit for bit" do
    [entry] = StandingSpells.spell_inits(@jabbit, @guid)
    cast = StandingSpells.cast_id(@guid)
    assert cast == bor(0xF000_0000, band(@guid, 0x0FFF_FFFF))
    assert StandingSpells.cast_id(0x4000_0001) == 0xF000_0001

    packet = %ServerEntityCreate{
      guid: @guid,
      creature_id: @jabbit,
      spell_inits: [entry]
    }

    data = encode(packet)
    # The entry's bytes inside the create equal SpellInit.write of the expected map.
    expected = %{
      caster_id: @guid,
      target_id: @guid,
      server_unique_id: cast,
      spell4_id: 28_262,
      targets: [
        %{
          unit_id: @guid,
          target_flags: 1,
          instance_count: 1,
          effects: [
            %{spell4_effect_id: 48_594, effect_unique_id: cast, time_remaining: -1}
          ]
        }
      ]
    }

    assert entry == expected
    # Read the entry back with PacketReader: the cast id, then the spell id in its 18 bits.
    entry_bytes =
      expected |> SpellInit.write(PacketWriter.new()) |> PacketWriter.flush_bits() |> PacketWriter.to_binary()

    {:ok, caster_read, r} = PacketReader.read_uint32(PacketReader.new(entry_bytes))
    assert caster_read == @guid
    {:ok, target, r} = PacketReader.read_uint32(r)
    assert target == @guid
    {:ok, cast_read, r} = PacketReader.read_uint32(r)
    assert cast_read == cast
    {:ok, spell_read, _} = PacketReader.read_bits(r, 18)
    assert spell_read == 28_262
    assert data == encode(%ServerEntityCreate{guid: @guid, creature_id: @jabbit, spell_inits: [expected]})
  end

  test "none for any other creature" do
    assert StandingSpells.of(19_951) == nil
    assert StandingSpells.of(0) == nil
    assert StandingSpells.spell_inits(19_951, @guid) == []
  end

  test "a corpse gets none" do
    state = %{
      entity: %Entity{guid: @guid, type: :creature, creature_id: @jabbit, position: {0.0, 0.0, 0.0}},
      template: %{display_info: 1, max_health: 100, level: 1},
      ai: %{state: :dead}
    }

    assert ServerEntityCreate.from_creature(state).spell_inits == []
    state = put_in(state, [:ai, :state], :idle)
    assert ServerEntityCreate.from_creature(state).spell_inits == StandingSpells.spell_inits(@jabbit, @guid)
  end

  # The old writer wrote the same packet with the 9-bit count 0 and no entries. A packet whose list is
  # empty encodes to exactly those bytes: the old and the new writer agree on it.
  defp old_encode(packet), do: encode(%{packet | spell_inits: []})

  test "every other create is byte for byte as before" do
    cases = [
      %ServerEntityCreate{guid: 1, entity_type: 0, creature_id: 1234, stats: [{0, 0, 100}, {10, 0, 5}], properties: [{7, 100.0, 100.0}], faction1: 166, faction2: 166, position: {1.0, 2.0, 3.0}},
      %ServerEntityCreate{guid: 2, entity_type: 0, creature_id: 4321, mode: 2, create_flags: 1, faction1: 166, faction2: 166},
      %ServerEntityCreate{guid: 3, entity_type: 0, creature_id: 555, create_flags: 4, faction1: 167, faction2: 167, unit_name_id: 77, stats: [{0, 0, 50}]},
      %ServerEntityCreate{guid: 4, entity_type: 4, creature_id: 900, stats: [{0, 0, 101}, {12, 2, 3}], properties: [{7, 101.0, 101.0}]},
      %ServerEntityCreate{guid: 5, entity_type: 5, creature_id: 18563, stats: [{0, 0, 1540}, {10, 0, 10}], properties: [{7, 1540.0, 1540.0}]},
      %ServerEntityCreate{guid: 6, entity_type: 24, creature_id: 777, owner_id: 0x2000_0001, pet_name: "Bot"},
      %ServerEntityCreate{guid: 0x2000_0001, entity_type: 20, character_id: 42, name: "Hero", race: 1, class: 1, sex: 0, stats: [{0, 0, 500}], faction1: 167, faction2: 167}
    ]

    for packet <- cases do
      assert packet.spell_inits == []
      data = encode(packet)
      assert data == old_encode(packet)
    end

  end
end
