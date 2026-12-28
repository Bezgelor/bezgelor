defmodule BezgelorWorld.Handler.HousingRandomCommunityListTest do
  @moduledoc """
  The housing visit window asks for random communities (ClientHousingRequestRandomCommunityList,
  0x052C, `HousingLib.RequestRandomCommunityList`). The message had no handler, so it was listed among
  the client messages without one and the window got no answer. We keep no public community listing
  (community housing is not built beyond entering one), so the answer is an empty
  ServerHousingRandomCommunityList (0x0526): a zero count.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketRegistry
  alias BezgelorWorld.Handler.HousingHandler

  defp state do
    %{
      session_data: %{
        character: %{id: 1, name: "Tester"},
        character_id: 1,
        entity_guid: 0x2000_0001
      }
    }
  end

  test "the message is routed to the housing handler" do
    assert PacketRegistry.lookup(:client_housing_request_random_community_list) ==
             HousingHandler.RandomCommunityList
  end

  test "the answer is an empty community list" do
    state = state()

    assert {:reply_multi_world_encrypted,
            [{:server_housing_random_community_list, <<0::little-32>>}], ^state} =
             HousingHandler.RandomCommunityList.handle(<<>>, state)
  end
end
