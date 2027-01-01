defmodule BezgelorProtocol.ClientOracle.StandingAurasPacketsTest do
  @moduledoc """
  The SpellInit list of ServerEntityCreate (the auras a unit already carries), read by the client's own parser: the
  list's unpack 0x140096fa0 with an element's 0x140094bf0, and in the message struct the count at +0xC0.
  """
  use ExUnit.Case, async: true
  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, StandingSpells}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  @unit 0x4000_0001
  # The value of the structure behind the list (18 bits, at +0x140): it reads right only if the list did.
  @behind 30_923

  defp encode(creature_id) do
    create = %ServerEntityCreate{
      guid: @unit,
      creature_id: creature_id,
      unit_name_id: @behind,
      spell_inits: StandingSpells.spell_inits(creature_id, @unit)
    }

    ClientOracle.encode(ServerEntityCreate, create)
  end

  test "none and one entry are read whole, and what follows them too" do
    for {creature_id, count} <- [{12_345, 0}, {19_950, 1}] do
      payload = encode(creature_id)
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload)
      assert {:ok, %{struct: hex}} = ClientOracle.unpack(:server_entity_create, payload)
      struct = Base.decode16!(hex, case: :mixed)

      <<_::binary-size(0xC0), read::little-16, _::binary>> = struct
      assert read == count, "creature #{creature_id}"
      <<_::binary-size(0x108), 1::little-32, 0::little-32, behind::little-32, _::binary>> = struct
      assert behind == @behind
    end
  end

  test "an entry cut short is not read" do
    payload = encode(19_950)

    assert {:error, _} =
             ClientOracle.accepts?(
               :server_entity_create,
               binary_part(payload, 0, byte_size(payload) - 1)
             )
  end
end
