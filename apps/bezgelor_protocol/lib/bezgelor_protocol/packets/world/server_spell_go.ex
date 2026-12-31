defmodule BezgelorProtocol.Packets.World.ServerSpellGo do
  @moduledoc """
  ServerSpellGo (0x07F4): a cast executed (NexusForever `ServerSpellGo`).

  ```
  server_unique_id    : uint32
  ignore_cooldown     : bit
  primary_destination : Position
  target_infos        : count(8) + TargetInfo   (hit units and their effects)
  initial_positions   : count(8) + InitialPosition
  telegraph_positions : count(8) + TelegraphPosition
  missile_infos       : count(8) + MissileInfo
  phase               : int8

  MissileInfo: from Position, travel_ms uint32, target_id uint32, to Position, hit bit
  ```

  A `missile_infos` entry is `%{from: position, travel_ms: ms, target_id: guid, to: position}`. The client draws a missile
  whose Spell4ClientMissile row waits for the server's flight time only with one (seen in the client with Spell4 32565:
  without it no rocket, with a time of 0 the blast at once at `to`): `BezgelorWorld.Spell.Missile.served_speed/1`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{SpellPositions, SpellTargetInfo}

  defstruct server_unique_id: 0,
            ignore_cooldown: false,
            primary_destination: {0.0, 0.0, 0.0},
            target_infos: [],
            initial_positions: [],
            telegraph_positions: [],
            missile_infos: [],
            phase: -1

  @impl true
  def opcode, do: :server_spell_go

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.server_unique_id)
     |> PacketWriter.write_bits(if(p.ignore_cooldown, do: 1, else: 0), 1)
     |> SpellPositions.write_position(p.primary_destination)
     |> SpellTargetInfo.write_target_infos(p.target_infos)
     |> SpellPositions.write_initial_positions(p.initial_positions)
     |> SpellPositions.write_telegraph_positions(p.telegraph_positions)
     |> write_missile_infos(p.missile_infos)
     |> PacketWriter.write_bits(Bitwise.band(p.phase, 0xFF), 8)}
  end

  defp write_missile_infos(writer, infos) do
    Enum.reduce(infos, PacketWriter.write_bits(writer, length(infos), 8), fn info, writer ->
      writer
      |> SpellPositions.write_position(info.from)
      |> PacketWriter.write_uint32(info.travel_ms)
      |> PacketWriter.write_uint32(info.target_id)
      |> SpellPositions.write_position(info.to)
      |> PacketWriter.write_bits(1, 1)
    end)
  end
end
