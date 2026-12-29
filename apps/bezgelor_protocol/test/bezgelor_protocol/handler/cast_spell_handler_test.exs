defmodule BezgelorProtocol.Handler.CastSpellHandlerTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Handler.CastSpellHandler
  alias BezgelorProtocol.PacketWriter

  test "reads ClientCastSpell (uint32 cast id, uint16 bag index, uint32 target, pressed bit)" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(77)
      |> PacketWriter.write_uint16(2)
      |> PacketWriter.write_uint32(0x4000_0005)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.to_binary()

    assert {:ok,
            %{client_cast_id: 77, bag_index: 2, target_id: 0x4000_0005, button_pressed: true}} =
             CastSpellHandler.read(:client_cast_spell, payload)
  end

  test "reads ClientCastSpellContinuous (uint16 bag index, uint32 target, pressed bit)" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint16(1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    assert {:ok, %{client_cast_id: 0, bag_index: 1, target_id: 0, button_pressed: false}} =
             CastSpellHandler.read(:client_cast_spell_continuous, payload)
  end

  # The mount key's press as the client sent it (2026-12-02): Ability slot 256, a new
  # cast id, ButtonPressed clear. It was dropped as a key release.
  test "a ClientCastSpell with ButtonPressed clear is still a cast; a Continuous one is a release" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1508)
      |> PacketWriter.write_uint16(256)
      |> PacketWriter.write_uint32(0x2000_0001)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    assert {:ok, cast} = CastSpellHandler.read(:client_cast_spell, payload)
    assert CastSpellHandler.kind(cast) == :press_or_release
    assert CastSpellHandler.kind(%{cast | button_pressed: true}) == :press
    assert CastSpellHandler.kind(%{cast | client_cast_id: 0}) == :release
  end

  # The client's pack (0x140093950): a ground-targeted ability's press with the point placed.
  test "reads ClientMoveToCast (uint32 cast id, uint16 bag index, three float32: the ground point)" do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(12)
      |> PacketWriter.write_uint16(4)
      |> PacketWriter.write_float32(10.5)
      |> PacketWriter.write_float32(-3.0)
      |> PacketWriter.write_float32(2048.25)
      |> PacketWriter.to_binary()

    assert byte_size(payload) == 18

    assert {:ok,
            %{
              client_cast_id: 12,
              bag_index: 4,
              target_id: 0,
              button_pressed: true,
              ground_position: {10.5, -3.0, 2048.25}
            }} =
             CastSpellHandler.read(:client_move_to_cast, payload)
  end

  # ClientOptions type 0 / ClientCombatOptions: the client writes flag 0x2 to the cvar
  # spell.holdToContinueCasting and 0x8 to spell.useButtonDownForAbilities (0x1403f7480,
  # 0x1403f7580).
  test "a held key is repeated only with the hold option on (on until the client says)" do
    assert CastSpellHandler.hold_to_continue_casting?(%{})
    assert CastSpellHandler.hold_to_continue_casting?(%{options: %{0 => 0x2}})
    assert CastSpellHandler.hold_to_continue_casting?(%{options: %{0 => 0xF}})
    refute CastSpellHandler.hold_to_continue_casting?(%{options: %{0 => 0}})
    refute CastSpellHandler.hold_to_continue_casting?(%{options: %{0 => 0x8}})

    # Held keys are kept only with both on: without 0x8 the client drops them unreleased.
    assert CastSpellHandler.keeps_held_keys?(%{})
    assert CastSpellHandler.keeps_held_keys?(%{options: %{0 => 0xA}})
    refute CastSpellHandler.keeps_held_keys?(%{options: %{0 => 0x2}})
    refute CastSpellHandler.keeps_held_keys?(%{options: %{0 => 0x8}})
  end

  # "Press and hold a key rather than double-tapping" (0x8), on until the client says.
  test "a charge's ClientCastSpells are a press and a release with flag 0x8, a tap each without" do
    assert CastSpellHandler.charge_key(%{}) == :hold
    assert CastSpellHandler.charge_key(%{options: %{0 => 0x8}}) == :hold
    assert CastSpellHandler.charge_key(%{options: %{0 => 0}}) == :toggle
    assert CastSpellHandler.charge_key(%{options: %{0 => 0x2}}) == :toggle
  end
end
