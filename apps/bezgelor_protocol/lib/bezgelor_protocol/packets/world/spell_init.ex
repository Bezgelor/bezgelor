defmodule BezgelorProtocol.Packets.World.SpellInit do
  @moduledoc """
  SpellInit (NexusForever `Message/Model/Spell/SpellInitData`): a spell that already runs on a unit, in the list of
  its ServerEntityCreate.

  ```
  caster_unit_id uint32, target_unit_id uint32, server_spell_cast_unique_id uint32, spell4_id 18 bits,
  ignore_cooldown 1 bit, target infos count(32) + TargetInfo (`SpellTargetInfo`),
  initial positions count(8) + InitialPosition, telegraph positions count(8) + TelegraphPosition
  ```

  The count of the target infos has 32 bits here and 8 in ServerSpellGo (the client's unpack 0x140094bf0). No positions
  are written: they place a telegraph, which a lasting effect has none of.

  Entries are maps: `%{caster_id, target_id, server_unique_id, spell4_id, targets}`, `targets` as in ServerSpellGo.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.SpellTargetInfo

  @doc "Write one entry."
  @spec write(map(), PacketWriter.t()) :: PacketWriter.t()
  def write(init, writer) do
    writer
    |> PacketWriter.write_uint32(init.caster_id)
    |> PacketWriter.write_uint32(init.target_id)
    |> PacketWriter.write_uint32(init.server_unique_id)
    |> PacketWriter.write_bits(init.spell4_id, 18)
    # BIgnoreCooldown. The client reads it as the spell's stage: 0 is one that has gone off (0x14053da80, state 3, as
    # after a ServerSpellGo), 1 one that is still being cast (state 2).
    |> PacketWriter.write_bits(0, 1)
    |> SpellTargetInfo.write_target_infos(init.targets, 32)
    |> PacketWriter.write_bits(0, 8)
    |> PacketWriter.write_bits(0, 8)
  end
end
