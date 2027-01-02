defmodule BezgelorProtocol.ClientOracle.SpellListPacketsTest do
  @moduledoc "ServerSpellList (0x0551) against the client's own unpack function (0x140096060)."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerSpellList

  @caster 0x2000_0001
  @mob 0x4000_0123

  defp spell(cast, effects) do
    %{
      caster_id: @caster,
      target_id: @mob,
      server_unique_id: cast,
      spell4_id: 45_211,
      targets: [%{unit_id: @mob, target_flags: 4, instance_count: 2, effects: effects}]
    }
  end

  defp payload(spells), do: ClientOracle.encode(ServerSpellList, %ServerSpellList{spells: spells})

  test "two casts with their effects, read whole by the client" do
    timed = %{spell4_effect_id: 101_234, effect_unique_id: 7, time_remaining: 4_000}
    lasting = %{spell4_effect_id: 101_235, effect_unique_id: 8, time_remaining: -1}
    data = payload([spell(11, [timed, lasting]), spell(12, [timed])])

    assert :ok = ClientOracle.accepts?(:server_spell_list, data)

    assert {:error, _} =
             ClientOracle.accepts?(:server_spell_list, binary_part(data, 0, byte_size(data) - 2))
  end

  test "none" do
    assert payload([]) == <<0::32>>
    assert :ok = ClientOracle.accepts?(:server_spell_list, payload([]))
  end
end
