defmodule BezgelorWorld.BossWireTest do
  @moduledoc """
  `BezgelorWorld.BossWire.hits/2` reads a boss's hits from every packet that shows one to the client. A hit settled at
  its impact is not in the ServerSpellGo: it comes later, in a ServerSpellEffectResultAnnounce. Read without it, a
  fight in which every hit landed that way looked like one in which nobody was hurt.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerSpellEffectResultAnnounce, ServerSpellStart}
  alias BezgelorWorld.BossWire

  @boss 0x4000_0001
  @player 0x2000_0001
  @sweep 87_229

  defp packet(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end

  defp start(cast_id), do: packet(%ServerSpellStart{server_unique_id: cast_id, spell4_id: @sweep, caster_id: @boss})

  defp announce(cast_id, result),
    do:
      packet(%ServerSpellEffectResultAnnounce{
        server_unique_id: cast_id,
        spell4_effect_id: 1,
        target_id: @player,
        results: [result]
      })

  test "a hit settled at its impact counts for the caster and the spell of its cast" do
    packets = [start(7), announce(7, %{adjusted_damage: 90, absorbed_amount: 6, shield_absorb_amount: 4, damage_type: 1})]

    assert BossWire.hits(packets, @boss) == [{@boss, @player, @sweep, 100}]
    assert BossWire.hits(packets, @boss + 1) == []
    assert BossWire.assert_hurt([packets], @boss, [@player], "the sweep") == [@sweep]
  end

  test "a heal is no hit, and neither is a result of a cast the client was not shown" do
    packets = [
      start(7),
      announce(7, %{adjusted_damage: 90, damage_type: 4}),
      announce(8, %{adjusted_damage: 90, damage_type: 1})
    ]

    assert BossWire.hits(packets, @boss) == []
  end
end
