defmodule BezgelorProtocol.ClientOracle.SpellPacketsTest do
  @moduledoc "Cast loop packets (M3), checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerCombatLog,
    ServerSpellAbilityCharges,
    ServerSpellCastResult,
    ServerSpellConfirmCast,
    ServerSpellCooldownStart,
    ServerSpellEffectResultAnnounce,
    ServerSpellFinish,
    ServerSpellGo,
    ServerSpellInterrupted1,
    ServerSpellStart,
    ServerSpellEffectExecute,
    ServerSpellThresholdClear,
    ServerSpellThresholdStart,
    ServerSpellThresholdUpdate
  }

  @caster 0x2000_0001
  @pos {4106.0, -683.9, -5235.0}
  @initial [%{unit_id: @caster, position: @pos, yaw: 1.25}]
  @telegraph [%{telegraph_id: 1234, attached_unit_id: @caster, position: @pos, yaw: 1.25}]

  defp accepts(opcode, module, packet),
    do: ClientOracle.accepts?(opcode, ClientOracle.encode(module, packet))

  test "ServerSpellCastResult" do
    assert :ok =
             accepts(:server_spell_cast_result, ServerSpellCastResult, %ServerSpellCastResult{
               client_spell_cast_unique_id: 7,
               spell4_id: 58524,
               cast_result: 0x16
             })
  end

  test "ServerSpellStart without and with a telegraph" do
    for telegraphs <- [[], @telegraph] do
      packet = %ServerSpellStart{
        server_unique_id: 42,
        spell4_id: 58524,
        caster_id: @caster,
        primary_target_id: @caster,
        field_position: @pos,
        yaw: 1.25,
        initial_positions: @initial,
        telegraph_positions: telegraphs
      }

      assert :ok = accepts(:server_spell_start, ServerSpellStart, packet)
    end
  end

  # A unit's activate spell (an Explosive Sim-Mine's Dismantle, 85452): the unit is the primary
  # target and "use creature overrides" is set. The client's struct (unpack 0x140095110): +0 the
  # cast id, +4 the spell, +0x10 the caster, +0x18 the primary target, +0x48 user initiated,
  # +0x4C use creature overrides. The handler (0x1405a51a0) passes +0x18 and +0x4C to the spell's
  # set-up (0x14053d1f0), which takes the unit's activate cast time and visual group with them.
  test "ServerSpellStart of a unit's activate spell: the unit as primary target, creature overrides on" do
    mine = 0x2000_0002

    packet = %ServerSpellStart{
      server_unique_id: 42,
      spell4_id: 85452,
      caster_id: @caster,
      primary_target_id: mine,
      field_position: @pos,
      yaw: 1.25,
      initial_positions: @initial,
      user_initiated_spell_cast: false,
      use_creature_overrides: true
    }

    bin = ClientOracle.encode(ServerSpellStart, packet)
    assert :ok = ClientOracle.accepts?(:server_spell_start, bin)
    {:ok, %{struct: struct}} = ClientOracle.unpack(:server_spell_start, bin)
    struct = Base.decode16!(struct, case: :mixed)

    <<42::little-32, 85452::little-32, _root::little-32, _parent::little-32, @caster::little-32, _unused::little-32,
      ^mine::little-32, _::binary>> = struct

    assert binary_part(struct, 0x48, 8) == <<0::little-32, 1::little-32>>
  end

  test "ServerSpellGo" do
    packet = %ServerSpellGo{
      server_unique_id: 42,
      primary_destination: @pos,
      initial_positions: @initial,
      telegraph_positions: @telegraph
    }

    assert :ok = accepts(:server_spell_go, ServerSpellGo, packet)
  end

  # GitHub #3901: the flight of a rocket the client draws only when the server tells it (257 bits each).
  test "ServerSpellGo with missile flights, and the same bytes as ever without one" do
    packet = %ServerSpellGo{server_unique_id: 42, primary_destination: @pos, initial_positions: @initial}
    flight = %{from: @pos, to: {4200.0, -680.0, -5300.0}, target_id: 0x2000_0002, travel_ms: 1_900}

    for flights <- [[flight], [flight, flight]] do
      bin = ClientOracle.encode(ServerSpellGo, %{packet | missile_infos: flights})
      assert :ok = ClientOracle.accepts?(:server_spell_go, bin)
      assert {:error, _} = ClientOracle.accepts?(:server_spell_go, binary_part(bin, 0, byte_size(bin) - 1))
    end

    # (as main wrote it before the field was there)
    without = ClientOracle.encode(ServerSpellGo, packet)
    assert without == ClientOracle.encode(ServerSpellGo, Map.put(packet, :missile_infos, []))
    assert Base.encode16(without) == "2A00000000A0008B34F355880130478B0102020000400600A0008B34F355880130478B0100407F000000000000FE01"
  end

  # #393: the answer to the player's own cast. The client's struct (unpack 0x140094e10):
  # +0 client cast id, +4 server cast id, +8 primary target, +0xC position, +0x18 yaw,
  # +0x1C initial positions count, +0x28 telegraph positions count.
  test "ServerSpellConfirmCast without and with a telegraph" do
    for telegraphs <- [[], @telegraph] do
      packet = %ServerSpellConfirmCast{
        client_spell_cast_unique_id: 7,
        server_unique_id: 0x1234_5678,
        primary_target_id: @caster,
        position: @pos,
        yaw: 1.25,
        initial_positions: @initial,
        telegraph_positions: telegraphs
      }

      bin = ClientOracle.encode(ServerSpellConfirmCast, packet)
      assert :ok = ClientOracle.accepts?(:server_spell_confirm_cast, bin)

      assert {:error, _} =
               ClientOracle.accepts?(:server_spell_confirm_cast, binary_part(bin, 0, byte_size(bin) - 1))

      {:ok, %{struct: struct}} = ClientOracle.unpack(:server_spell_confirm_cast, bin)
      struct = Base.decode16!(struct, case: :mixed)

      <<7::little-32, 0x1234_5678::little-32, @caster::little-32, x::little-float-32, _y::little-float-32,
        _z::little-float-32, yaw::little-float-32, initial::8, _::binary>> = struct

      assert_in_delta x, 4106.0, 0.01
      assert_in_delta yaw, 1.25, 0.0001
      assert initial == 1
      assert binary_part(struct, 0x28, 1) == <<length(telegraphs)>>
    end
  end

  # #394: target entries with the target bit (0x4) the client's Go visuals test, the primary
  # target's role bit and a critical CombatResult (1).
  test "ServerSpellGo target entries: flags 0x6 / 0x7, critical result" do
    targets = [
      %{unit_id: 0x2000_0002, target_flags: 6, combat_result: 1,
        effects: [%{spell4_effect_id: 184_751, effect_unique_id: 9,
                    damage: %{raw_damage: 40, adjusted_damage: 52, combat_result: 1, damage_type: 0}}]},
      %{unit_id: @caster, target_flags: 7, combat_result: 2,
        effects: [%{spell4_effect_id: 1293, effect_unique_id: 10, time_remaining: 3000}]}
    ]

    bin =
      ClientOracle.encode(ServerSpellGo, %ServerSpellGo{
        server_unique_id: 42,
        primary_destination: @pos,
        target_infos: targets,
        initial_positions: @initial
      })

    assert :ok = ClientOracle.accepts?(:server_spell_go, bin)
    assert {:error, _} = ClientOracle.accepts?(:server_spell_go, binary_part(bin, 0, byte_size(bin) - 1))
  end

  test "ServerSpellCooldownStart" do
    assert :ok =
             accepts(
               :server_spell_cooldown_start,
               ServerSpellCooldownStart,
               %ServerSpellCooldownStart{
                 spell4_id: 58524,
                 time_remaining_ms: 8000
               }
             )
  end

  test "ServerSpellCooldownStart for a shared group" do
    assert :ok =
             accepts(
               :server_spell_cooldown_start,
               ServerSpellCooldownStart,
               %ServerSpellCooldownStart{
                 spell4_id: 36_821,
                 shared_cooldown_id: 229,
                 time_remaining_ms: 8_000
               }
             )
  end

  test "ServerSpellFinish" do
    assert :ok =
             accepts(:server_spell_finish, ServerSpellFinish, %ServerSpellFinish{
               server_unique_id: 42
             })
  end

  test "ServerSpellInterrupted1" do
    assert :ok =
             accepts(
               :server_spell_interrupted1,
               ServerSpellInterrupted1,
               %ServerSpellInterrupted1{
                 server_unique_id: 42,
                 cast_result: 0x16,
                 cancel_cast: true
               }
             )
  end
  test "threshold packets (multi-tap spells)" do
    assert :ok =
             accepts(:server_spell_threshold_start, ServerSpellThresholdStart, %ServerSpellThresholdStart{
               spell4_id: 32078,
               root_spell4_id: 32078,
               server_unique_id: 42
             })

    assert :ok =
             accepts(
               :server_spell_threshold_update,
               ServerSpellThresholdUpdate,
               %ServerSpellThresholdUpdate{spell4_id: 32078, current_threshold: 1}
             )

    assert :ok =
             accepts(
               :server_spell_threshold_clear,
               ServerSpellThresholdClear,
               %ServerSpellThresholdClear{spell4_id: 32078, process_cooldown: true}
             )

    assert :ok =
             accepts(
               :server_spell_effect_execute,
               ServerSpellEffectExecute,
               %ServerSpellEffectExecute{server_unique_id: 42, unit_id: 7, effect_unique_id: 9}
             )

    # A truncated update (no CurrentThreshold byte) is rejected.
    assert {:error, _} =
             ClientOracle.accepts?(:server_spell_threshold_update, <<0x4E, 0x7D, 0x00>>)
  end

  # -- other classes: channels, multiphase, charges, heals (2026-10-10) --------

  test "ServerSpellGo for a multiphase phase (Phase byte) and a channel pulse" do
    for phase <- [0, 3, -1] do
      packet = %ServerSpellGo{
        server_unique_id: 42,
        primary_destination: @pos,
        initial_positions: @initial,
        phase: phase
      }

      bin = ClientOracle.encode(ServerSpellGo, packet)
      assert :ok = ClientOracle.accepts?(:server_spell_go, bin)
      # Cut short (no Phase byte) it's rejected.
      assert {:error, _} =
               ClientOracle.accepts?(:server_spell_go, binary_part(bin, 0, byte_size(bin) - 1))
    end
  end

  test "ServerSpellAbilityCharges" do
    bin =
      ClientOracle.encode(ServerSpellAbilityCharges, %ServerSpellAbilityCharges{
        spell_id: 28756,
        ability_charge_count: 1
      })

    assert :ok = ClientOracle.accepts?(:server_spell_ability_charges, bin)
    assert {:error, _} =
             ClientOracle.accepts?(:server_spell_ability_charges, binary_part(bin, 0, 4))
  end

  @cast_data %{caster_id: @caster, target_id: @caster, spell4_id: 32820, combat_result: 2}

  test "ServerCombatLog heal, Multi-Heal, and absorption entries" do
    for entry <- [
          {:heal, %{amount: 180, overheal: 20, effect_type: 10, cast_data: @cast_data}},
          {:multi_heal, %{amount: 35, overheal: 15, effect_type: 10, cast_data: @cast_data}},
          {:absorption, %{amount: 640, cast_data: @cast_data}}
        ] do
      bin = ClientOracle.encode(ServerCombatLog, %ServerCombatLog{entry: entry})
      assert :ok = ClientOracle.accepts?(:server_combat_log, bin)

      assert {:error, _} =
               ClientOracle.accepts?(:server_combat_log, binary_part(bin, 0, byte_size(bin) - 2))
    end
  end

  # A damage-over-time tick (Atomic Surge's 82888 on a creature): the cast, the 19-bit effect id,
  # the unit and one SpellEffectResult (unpack 0x140095810).
  test "ServerSpellEffectResultAnnounce" do
    bin =
      ClientOracle.encode(ServerSpellEffectResultAnnounce, %ServerSpellEffectResultAnnounce{
        server_unique_id: 42,
        spell4_effect_id: 82_888,
        target_id: 0x4000_0001,
        results: [%{raw_damage: 6, raw_scaled_damage: 6, adjusted_damage: 5, combat_result: 2, damage_type: 2}]
      })

    assert :ok = ClientOracle.accepts?(:server_spell_effect_result_announce, bin)

    assert {:error, _} =
             ClientOracle.accepts?(:server_spell_effect_result_announce, binary_part(bin, 0, byte_size(bin) - 4))
  end

  test "ServerSpellEffectResultAnnounce carries a settled Healing Torrent result" do
    bin =
      ClientOracle.encode(ServerSpellEffectResultAnnounce, %ServerSpellEffectResultAnnounce{
        server_unique_id: 42,
        spell4_effect_id: 85_067,
        target_id: 0x2000_0002,
        results: [
          %{
            raw_damage: 1_600,
            raw_scaled_damage: 1_600,
            adjusted_damage: 100,
            overkill_amount: 1_500,
            combat_result: 2,
            damage_type: 4
          }
        ]
      })

    assert :ok = ClientOracle.accepts?(:server_spell_effect_result_announce, bin)

    assert {:error, _} =
             ClientOracle.accepts?(:server_spell_effect_result_announce, binary_part(bin, 0, byte_size(bin) - 4))
  end

  test "ServerEntityCommand SetPosition for a player's own unit (ForcedMove, not server controlled)" do
    bin =
      BezgelorProtocol.CreatureMovement.encode_unit_command(@caster, [
        %{type: :set_position, position: @pos, blend: true}
      ])

    assert :ok = ClientOracle.accepts?(:server_entity_command, bin)
    assert {:error, _} = ClientOracle.accepts?(:server_entity_command, binary_part(bin, 0, 8))
  end
end
