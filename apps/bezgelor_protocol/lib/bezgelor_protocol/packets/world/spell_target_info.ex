defmodule BezgelorProtocol.Packets.World.SpellTargetInfo do
  @moduledoc """
  TargetInfo, EffectInfo and SpellEffectResult (NexusForever
  `Message/Model/Shared/TargetInfo`, `EffectInfo`, `Spell/SpellEffectResult`):
  the units a spell hit and what each effect did to them, carried in
  ServerSpellGo.

  ```
  TargetInfo:  unit_id uint32, ndx uint8, target_flags uint8, instance_count uint16,
               combat_result 4 bits, effects count(8) + EffectInfo
  EffectInfo:  spell4_effect_id 19 bits, effect_unique_id uint32, delay_time uint32,
               time_remaining int32, info_type 2 bits,
               then SpellEffectResult when info_type == 1, else one 0 bit
  SpellEffectResult: raw_damage, raw_scaled_damage, absorbed_amount,
               shield_absorb_amount, adjusted_damage, overkill_amount, glance (uint32),
               killed_target bit, combat_result 4 bits, damage_type 3 bits,
               additional results count(8) + AdditionalEffectResult (a Multi-Hit)
  AdditionalEffectResult: raw_damage, amount, overheal, absorption, shield,
               glance_or_absorb, overkill (uint32), combat_result 3 bits
  ```

  The additional result is not a second SpellEffectResult: its seven amounts come in the
  client's own order (docs/community/protocol/structs.md, AdditionalEffectResult, 227 bits).
  Written in the SpellEffectResult order, the extra hit's landed amount fell on the client's
  Shield field, and the combat log showed the Multi-Hit as "Shielded".

  Targets are maps: `%{unit_id, target_flags, instance_count, combat_result, effects}`;
  effects are maps with `:spell4_effect_id`, `:effect_unique_id` and, for damage,
  `:damage` (a DamageCalculator description plus `:overkill_amount`/`:killed_target`).
  """

  alias BezgelorProtocol.PacketWriter

  @doc "Write a count-prefixed TargetInfo list (`count_bits`, 8 unless a caller such as SpellInit asks for 32)."
  @spec write_target_infos(PacketWriter.t(), [map()], pos_integer()) :: PacketWriter.t()
  def write_target_infos(writer, targets, count_bits \\ 8) do
    Enum.reduce(targets, PacketWriter.write_bits(writer, length(targets), count_bits), &write_target/2)
  end

  defp write_target(t, writer) do
    effects = Map.get(t, :effects, [])

    writer
    |> PacketWriter.write_uint32(t.unit_id)
    |> PacketWriter.write_bits(Map.get(t, :ndx, 0), 8)
    |> PacketWriter.write_bits(Map.get(t, :target_flags, 1), 8)
    |> PacketWriter.write_bits(Map.get(t, :instance_count, 1), 16)
    |> PacketWriter.write_bits(Map.get(t, :combat_result, 2), 4)
    |> PacketWriter.write_bits(length(effects), 8)
    |> then(&Enum.reduce(effects, &1, fn e, w -> write_effect(e, w) end))
  end

  defp write_effect(e, writer) do
    damage = Map.get(e, :damage)

    writer =
      writer
      |> PacketWriter.write_bits(e.spell4_effect_id, 19)
      |> PacketWriter.write_uint32(e.effect_unique_id)
      |> PacketWriter.write_uint32(Map.get(e, :delay_time, 0))
      |> PacketWriter.write_int32(Map.get(e, :time_remaining, -1))

    if damage do
      writer
      |> PacketWriter.write_bits(1, 2)
      |> write_effect_result(damage)
    else
      writer
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_bits(0, 1)
    end
  end

  @doc "Write one SpellEffectResult (a DamageCalculator description)."
  def write_effect_result(writer, d) do
    writer
    |> write_amounts(d)
    |> PacketWriter.write_bits(if(Map.get(d, :killed_target, false), do: 1, else: 0), 1)
    |> PacketWriter.write_bits(Map.get(d, :combat_result, 2), 4)
    |> PacketWriter.write_bits(Map.get(d, :damage_type, 0), 3)
    |> write_additional(d)
  end

  defp write_amounts(writer, d) do
    writer
    |> PacketWriter.write_uint32(Map.get(d, :raw_damage, 0))
    |> PacketWriter.write_uint32(Map.get(d, :raw_scaled_damage, 0))
    |> PacketWriter.write_uint32(Map.get(d, :absorbed_amount, 0))
    |> PacketWriter.write_uint32(Map.get(d, :shield_absorb_amount, 0))
    |> PacketWriter.write_uint32(Map.get(d, :adjusted_damage, 0))
    |> PacketWriter.write_uint32(Map.get(d, :overkill_amount, 0))
    |> PacketWriter.write_uint32(Map.get(d, :glance_amount, 0))
  end

  # A Multi-Hit rides on the hit as its one additional result (AdditionalEffectResult): the
  # client's seven amounts and a 3-bit result. The result has values of its own: 2 a plain hit, 3 a critical one,
  # anything else a deflect (the client's 0x140563dc0, which turns them into the combat log's 2, 1 and a deflect). The
  # extra hit does not heal or glance, and uses the shield of a creature only (`DamageCalculator`): those stay 0 unless
  # the map has them.
  defp write_additional(writer, %{multi_hit: %{} = multi}) do
    writer
    |> PacketWriter.write_bits(1, 8)
    |> PacketWriter.write_uint32(Map.get(multi, :raw_scaled_damage, Map.get(multi, :raw_damage, 0)))
    |> PacketWriter.write_uint32(Map.get(multi, :adjusted_damage, 0))
    |> PacketWriter.write_uint32(Map.get(multi, :overheal_amount, 0))
    |> PacketWriter.write_uint32(Map.get(multi, :absorbed_amount, 0))
    |> PacketWriter.write_uint32(Map.get(multi, :shield_absorb_amount, 0))
    |> PacketWriter.write_uint32(Map.get(multi, :glance_amount, 0))
    |> PacketWriter.write_uint32(Map.get(multi, :overkill_amount, 0))
    |> PacketWriter.write_bits(if(Map.get(multi, :combat_result) == 1, do: 3, else: 2), 3)
  end

  defp write_additional(writer, _d), do: PacketWriter.write_bits(writer, 0, 8)
end
