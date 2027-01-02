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

  test "a captive of the Globellum wears Psionic Bondage until it is taken off, and is no frozen animal" do
    for id <- 52_900..52_911 do
      assert [
               %{
                 spell4_id: 70_359,
                 caster_id: @guid,
                 targets: [%{effects: [%{spell4_effect_id: 178_395}]}]
               }
             ] = StandingSpells.spell_inits(id, @guid)

      refute StandingSpells.thaws?(id)
    end

    assert StandingSpells.thaws?(@jabbit)
    refute StandingSpells.thaws?(19_951)

    state = %{
      entity: %Entity{
        guid: @guid,
        type: :creature,
        creature_id: 52_906,
        position: {0.0, 0.0, 0.0}
      },
      template: %{display_info: 1, max_health: 100, level: 1},
      ai: %{state: :idle}
    }

    assert ServerEntityCreate.from_creature(state).spell_inits ==
             StandingSpells.spell_inits(52_906, @guid)

    assert ServerEntityCreate.from_creature(Map.put(state, :thawed, true)).spell_inits ==
             []
  end

  # SHA-256 of what the writer made of these packets before it knew the list (an empty count of 9 bits in its place).
  @before [
    "f6af218ed3d35ea4b2c183235126f17d77c2444d2c6b70f38e1ed9657f0df05d",
    "7995b7d6ca0d91542ce99e42a1a6958e544ad715f4d409b2d1dfc2f5549559c4",
    "9e516e0e21b8b99dbde757576baf7d0ca3b8a591bd1bd77d7e8913ae2fdcf7e3",
    "f53323d4fc74e8cf94017cd19602225c3cb245d32dd81987dc7867e15f3a2392",
    "02d088103638b58c95c57d6b3ae3f1245843f47377ac67a7f809336fc5e7070a",
    "4c6ed821396d2ddd8bd8c59dbdbdb70f8fab6e45c315e3eae25e6a5142d76285",
    "9a7cd7bc2ea6136bd50e4f56ce403517ba3add1febee5d5464f207a1ac275d55"
  ]

  test "every other create is byte for byte as before" do
    cases = [
      %ServerEntityCreate{
        guid: 1,
        entity_type: 0,
        creature_id: 1234,
        stats: [{0, 0, 100}, {10, 0, 5}],
        properties: [{7, 100.0, 100.0}],
        position: {1.0, 2.0, 3.0}
      },
      # One that hovers, a vendor, a door, a harvest node, a pet, a player
      %ServerEntityCreate{guid: 2, entity_type: 0, creature_id: 4321, mode: 2, create_flags: 1},
      %ServerEntityCreate{
        guid: 3,
        entity_type: 0,
        creature_id: 555,
        create_flags: 4,
        faction1: 167,
        faction2: 167,
        unit_name_id: 77,
        stats: [{0, 0, 50}]
      },
      %ServerEntityCreate{
        guid: 4,
        entity_type: 4,
        creature_id: 900,
        stats: [{0, 0, 101}, {12, 2, 3}],
        properties: [{7, 101.0, 101.0}]
      },
      %ServerEntityCreate{
        guid: 5,
        entity_type: 5,
        creature_id: 18_563,
        stats: [{0, 0, 1540}, {10, 0, 10}],
        properties: [{7, 1540.0, 1540.0}]
      },
      %ServerEntityCreate{guid: 6, entity_type: 24, creature_id: 777, owner_id: 0x2000_0001, pet_name: "Bot"},
      %ServerEntityCreate{
        guid: 0x2000_0001,
        entity_type: 20,
        character_id: 42,
        name: "Hero",
        race: 1,
        class: 1,
        sex: 0,
        stats: [{0, 0, 500}],
        faction1: 167,
        faction2: 167
      }
    ]

    for {packet, before} <- Enum.zip(cases, @before) do
      assert packet.spell_inits == []
      assert Base.encode16(:crypto.hash(:sha256, encode(packet)), case: :lower) == before, inspect(packet.guid)
    end
  end
end
