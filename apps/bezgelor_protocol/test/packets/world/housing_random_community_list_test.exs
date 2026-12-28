defmodule BezgelorProtocol.Packets.World.HousingRandomCommunityListTest do
  @moduledoc """
  The housing visit window asks for random communities with ClientHousingRequestRandomCommunityList
  (0x052C, no payload) and the client reads the answer, ServerHousingRandomCommunityList (0x0526), as a
  uint32 count followed by that many Struct_14009cf80 entries: realm id (14 bits), id (64), then two wide
  strings, name and community leader (`docs/community/protocol/structs.md`). The random residence list
  (0x0527), which the client oracle accepts, uses the same struct, so the two lists must write an entry
  bit for bit the same way.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ClientHousing
  alias BezgelorProtocol.Packets.World.Housing, as: P

  defp bytes(packet) do
    {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "the request has no payload" do
    assert {:ok, %{}} = ClientHousing.read(:client_housing_request_random_community_list, <<>>)
  end

  test "an empty list is a zero count and nothing else" do
    assert P.ServerHousingRandomCommunityList.opcode() == :server_housing_random_community_list
    assert bytes(%P.ServerHousingRandomCommunityList{communities: []}) == <<0::little-32>>
  end

  test "an entry has the residence list's shape: identity, name, leader" do
    community = %{id: {1, 99}, name: "Thayd Gardens", leader: "Tester"}
    residence = %{id: {1, 99}, owner_name: "Thayd Gardens", name: "Tester"}

    assert bytes(%P.ServerHousingRandomCommunityList{communities: [community, community]}) ==
             bytes(%P.ServerHousingRandomResidenceList{residences: [residence, residence]})
  end
end
