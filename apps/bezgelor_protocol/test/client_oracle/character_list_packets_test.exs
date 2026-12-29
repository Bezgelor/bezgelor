defmodule BezgelorProtocol.ClientOracle.CharacterListPacketsTest do
  @moduledoc """
  The character list against the client's parser, with and without a worn costume: a 4-bit count, then
  that many items and as many dyes.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.ServerCharacterList

  # Stored looks of 8 and 17 pairs: neither is part of the message.
  defp character(id, pairs) do
    %{
      id: id,
      name: "Lookcheck #{id}",
      sex: 0,
      race: 1,
      class: 1,
      active_path: 0,
      faction_id: 167,
      level: 3,
      world_id: 426,
      world_zone_id: 1,
      last_online: nil,
      appearance: %{
        labels: Enum.to_list(1..pairs),
        values: Enum.to_list(1..pairs),
        bones: List.duplicate(0.0, 48),
        visuals: []
      }
    }
  end

  defp payload(costumes) do
    packet =
      ServerCharacterList.from_characters([character(19, 17), character(2, 8)], 12, %{
        costumes: costumes
      })

    ClientOracle.encode(ServerCharacterList, packet)
  end

  test "characters without a costume are accepted" do
    assert :ok = ClientOracle.accepts?(:server_character_list, payload(%{}))
  end

  test "a character with a costume, before one without, is accepted" do
    costume = %{
      visibility_mask: 0x7F,
      items: %{0 => %{item2_id: 1, dye_data: 0xBFFF_FFFF}, 6 => %{item2_id: 39_208, dye_data: 0}}
    }

    with_costume = payload(%{19 => costume})

    assert :ok = ClientOracle.accepts?(:server_character_list, with_costume)
    # Seven items and seven dyes of 32 bits.
    assert byte_size(with_costume) == byte_size(payload(%{})) + 56
  end
end
