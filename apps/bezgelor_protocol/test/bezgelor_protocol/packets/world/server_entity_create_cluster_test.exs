defmodule BezgelorProtocol.Packets.World.ServerEntityCreateClusterTest do
  @moduledoc """
  The cluster id of a unit goes in the entity-create packet's third unknown structure: type 1 (2 bits), the cluster id
  (32 bits), the unit name id (18 bits). The client reads the three at packet offsets 0x108, 0x10c and 0x110, and joins
  the unit to the cluster (0x140457e93, 0x14045ad90).
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.{MapEntry, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  @character %{id: 7, race: 1, sex: 0, class: 2, name: "Frame", faction_id: 166, level: 20}
  @guid 0x2000_0007

  defp own(character) do
    spawn = %{
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0},
      cluster_id: MapEntry.cluster_id(character)
    }

    ServerEntityCreate.from_character(character, spawn)
  end

  # The structure as sent: what stands before the marker, the display info and the outfit info (46 bits) that end the
  # packet. The unit's display info, 0x1ABCD, tells where they are.
  defp structure(packet, size) do
    {:ok, writer} =
      ServerEntityCreate.write(%{packet | display_info: 0x1ABCD}, PacketWriter.new())

    bits =
      for <<byte <- PacketWriter.to_binary(writer)>>,
          i <- 0..7,
          do: Bitwise.band(Bitwise.bsr(byte, i), 1)

    tail = field(0, 14) ++ field(0x1ABCD, 17) ++ field(0, 15)
    padding = Enum.find(0..7, &(bits |> Enum.drop(-&1) |> Enum.take(-46) == tail))
    assert padding, "the packet does not end with its display info"
    bits |> Enum.drop(-(46 + padding)) |> Enum.take(-size)
  end

  defp field(value, size), do: for(i <- 0..(size - 1), do: Bitwise.band(Bitwise.bsr(value, i), 1))

  test "a cluster id is sent in the type 1 structure, before the unit name id" do
    packet = %{own(@character) | unit_name_id: 0x2ABCD}
    assert packet.cluster_id == @guid
    assert structure(packet, 52) == field(1, 2) ++ field(@guid, 32) ++ field(0x2ABCD, 18)

    assert structure(%{packet | unit_name_id: 0}, 52) ==
             field(1, 2) ++ field(@guid, 32) ++ field(0, 18)

    assert structure(%{packet | cluster_id: 0}, 52) ==
             field(1, 2) ++ field(0, 32) ++ field(0x2ABCD, 18)
  end

  test "without either the structure is type 0" do
    assert structure(%{own(@character) | cluster_id: 0}, 3) == [0, 0, 0]
  end

  test "an Engineer and an Esper are in a cluster of their own on their client, the other classes in none" do
    assert for(class <- [1, 2, 3, 4, 5, 7], do: own(%{@character | class: class}).cluster_id) == [
             0,
             @guid,
             @guid,
             0,
             0,
             0
           ]
  end

  test "others are shown a player in no cluster" do
    spawn = %{position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}
    assert ServerEntityCreate.from_character(@character, spawn).cluster_id == 0
  end
end
