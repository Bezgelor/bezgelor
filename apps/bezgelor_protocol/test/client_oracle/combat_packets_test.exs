defmodule BezgelorProtocol.ClientOracle.CombatPacketsTest do
  @moduledoc "Damage packets (M4), checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerEntityDeathState,
    ServerEntityHealthUpdate,
    ServerEntityStatUpdateFloat,
    ServerSpellGo
  }

  @caster 0x2000_0001
  @mob 0x4000_0123
  @pos {29.1, -853.8, -560.1}
  @cast_data %{caster_id: @caster, target_id: @mob, spell4_id: 58591, combat_result: 2}

  @damage %{
    damage_type: 1,
    combat_result: 2,
    raw_damage: 12,
    raw_scaled_damage: 12,
    adjusted_damage: 11,
    shield_absorb_amount: 1,
    absorbed_amount: 0,
    glance_amount: 0,
    overkill_amount: 0,
    killed_target: false
  }

  defp accepts(opcode, module, packet),
    do: ClientOracle.accepts?(opcode, ClientOracle.encode(module, packet))

  test "ServerEntityHealthUpdate" do
    assert :ok =
             accepts(:server_entity_health_update, ServerEntityHealthUpdate, %ServerEntityHealthUpdate{
               unit_id: @mob,
               health: 239
             })
  end

  test "ServerEntityStatUpdateFloat: the client reads Kinetic Energy (Resource1) as sent" do
    packet = %ServerEntityStatUpdateFloat{unit_id: @caster, stat: 3, value: 180.0}
    payload = ClientOracle.encode(ServerEntityStatUpdateFloat, packet)
    assert :ok = ClientOracle.accepts?(:server_entity_stat_update_float, payload)

    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_entity_stat_update_float, payload)
    # 180.0 as a little-endian float32
    assert String.contains?(String.upcase(struct), "00003443")

    # Without its value the packet is rejected.
    assert {:error, _} =
             ClientOracle.accepts?(:server_entity_stat_update_float, binary_part(payload, 0, 5))
  end

  test "ServerEntityDeathState, dead and alive" do
    for {dead, rez} <- [{true, 0}, {false, 250}] do
      packet = %ServerEntityDeathState{unit_id: @mob, dead: dead, rez_health: rez}
      assert :ok = accepts(:server_entity_death_state, ServerEntityDeathState, packet)
    end
  end

  test "ServerCombatLog damage and deflect entries" do
    damage =
      {:damage,
       %{
         mitigated_damage: 11,
         raw_damage: 12,
         shield: 1,
         overkill: 0,
         killed: true,
         damage_type: 1,
         effect_type: 8,
         cast_data: @cast_data
       }}

    deflect = {:deflect, %{cast_data: %{@cast_data | combat_result: 0}}}

    for entry <- [damage, deflect] do
      assert :ok = accepts(:server_combat_log, ServerCombatLog, %ServerCombatLog{entry: entry})
    end
  end

  test "ServerCombatLog immune entry (an evading creature): accepted whole, rejected when cut short" do
    payload =
      ClientOracle.encode(ServerCombatLog, %ServerCombatLog{
        entry: {:immune, %{cast_data: %{@cast_data | combat_result: 0}}}
      })

    # Type (6 bits) + cast data (86 bits) = 92 bits.
    assert byte_size(payload) == 12
    assert :ok = ClientOracle.accepts?(:server_combat_log, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_combat_log, binary_part(payload, 0, 8))
  end

  test "ServerCombatLog life steal entry: accepted whole, rejected without its third value" do
    payload =
      ClientOracle.encode(ServerCombatLog, %ServerCombatLog{
        entry: {:life_steal, %{unit_id: @caster, amount: 0x0102_0304}}
      })

    # Type (6 bits) + unit, health stolen and absorption (uint32 each) = 102 bits.
    assert byte_size(payload) == 13
    assert :ok = ClientOracle.accepts?(:server_combat_log, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_combat_log, binary_part(payload, 0, 12))
  end

  test "ServerCombatLog damage on a vulnerable target (Moment of Opportunity)" do
    entry =
      {:damage,
       %{mitigated_damage: 15, raw_damage: 10, target_vulnerable: true, damage_type: 1, effect_type: 8, cast_data: @cast_data}}

    assert :ok = accepts(:server_combat_log, ServerCombatLog, %ServerCombatLog{entry: entry})
  end

  test "ServerSpellGo with hit targets and effect results" do
    targets = [
      %{
        unit_id: @mob,
        target_flags: 1,
        instance_count: 1,
        combat_result: 2,
        effects: [
          # CCStateSet (no result) and Damage (with a result)
          %{spell4_effect_id: 140_382, effect_unique_id: 7},
          %{spell4_effect_id: 140_383, effect_unique_id: 8, damage: @damage}
        ]
      },
      %{
        unit_id: @mob + 1,
        effects: [
          %{
            spell4_effect_id: 140_383,
            effect_unique_id: 8,
            damage: %{@damage | killed_target: true, overkill_amount: 4}
          }
        ]
      }
    ]

    packet = %ServerSpellGo{
      server_unique_id: 42,
      primary_destination: @pos,
      target_infos: targets,
      initial_positions: [%{unit_id: @caster, position: @pos, yaw: 1.25}],
      telegraph_positions: [
        %{telegraph_id: 168, attached_unit_id: @caster, position: @pos, yaw: 1.25}
      ]
    }

    assert :ok = accepts(:server_spell_go, ServerSpellGo, packet)
  end

  # The client reads a Multi-Hit entry (type 6) with the reader of the damage entry; the unpacked
  # struct holds the type at 0 and the entry from byte 8, one uint32 per field.
  test "ServerCombatLog Multi-Hit entry: the client reads every field as sent" do
    entry =
      {:multi_hit,
       %{
         mitigated_damage: 101,
         raw_damage: 102,
         shield: 103,
         absorption: 104,
         overkill: 105,
         glance: 106,
         target_vulnerable: true,
         killed: false,
         periodic: false,
         damage_type: 2,
         effect_type: 8,
         cast_data: @cast_data
       }}

    payload = ClientOracle.encode(ServerCombatLog, %ServerCombatLog{entry: entry})
    assert :ok = ClientOracle.accepts?(:server_combat_log, payload)

    assert {:error, _} =
             ClientOracle.accepts?(:server_combat_log, binary_part(payload, 0, byte_size(payload) - 2))

    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_combat_log, payload)
    <<type::little-32, _::32, fields::binary>> = Base.decode16!(struct, case: :mixed)
    words = for <<w::little-32 <- binary_part(fields, 0, 60)>>, do: w

    assert type == 6
    assert words == [101, 102, 103, 104, 105, 106, 1, 0, 0, 2, 8, @caster, @mob, 58591, 2]
  end

  # The unpacked struct (0x14009f6b0): the damage, its type, then what the event 0x14060e330 names nShield, nAbsorption,
  # nOverkill and nGlanceAmount, the vulnerable bit, the heals (a count and a pointer), the cast data.
  test "ServerCombatLog Transference entry: the client reads every field as sent" do
    entry =
      {:transference,
       %{
         mitigated_damage: 101,
         damage_type: 2,
         shield: 102,
         absorption: 103,
         overkill: 104,
         glance: 105,
         target_vulnerable: true,
         heals: [%{unit_id: @caster, amount: 106, overheal: 107}],
         cast_data: @cast_data
       }}

    payload = ClientOracle.encode(ServerCombatLog, %ServerCombatLog{entry: entry})
    assert :ok = ClientOracle.accepts?(:server_combat_log, payload)

    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_combat_log, payload)
    <<type::little-32, _::32, fields::binary>> = Base.decode16!(struct, case: :mixed)
    <<amounts::binary-size(32), _heals::binary-size(8), cast_data::binary-size(16), _::binary>> = fields

    assert type == 15
    assert for(<<w::little-32 <- amounts>>, do: w) == [101, 2, 102, 103, 104, 105, 1, 1]
    assert for(<<w::little-32 <- cast_data>>, do: w) == [@caster, @mob, 58591, 2]
  end

  test "ServerSpellGo with a Multi-Hit as the hit's additional result" do
    multi = %{raw_damage: 4, raw_scaled_damage: 4, adjusted_damage: 3, absorbed_amount: 1}
    effect = %{spell4_effect_id: 100, effect_unique_id: 1, damage: Map.put(@damage, :multi_hit, multi)}

    packet = %ServerSpellGo{
      server_unique_id: 7,
      primary_destination: @pos,
      target_infos: [%{unit_id: @mob, effects: [effect]}]
    }

    assert :ok = accepts(:server_spell_go, ServerSpellGo, packet)
  end
end
