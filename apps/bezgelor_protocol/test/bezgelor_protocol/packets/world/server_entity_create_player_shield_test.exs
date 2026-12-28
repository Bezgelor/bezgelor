defmodule BezgelorProtocol.Packets.World.ServerEntityCreatePlayerShieldTest do
  @moduledoc "The shield on a player's ServerEntityCreate, which other players' nameplates are drawn from (#2579)."
  use BezgelorDb.DataCase

  alias BezgelorProtocol.Packets.World.ServerEntityCreate

  describe "a player's shield" do
    @character %{id: 7, name: "Shielded", level: 50, race: 1, class: 1, sex: 0, faction_id: 167}
    @spawn %{
      world_id: 1,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      max_health: 5_600,
      health: 5_600
    }

    test "is on the create: Stat 20 with its maximum in property 41" do
      packet =
        ServerEntityCreate.from_character(
          @character,
          Map.merge(@spawn, %{shield: 900, max_shield: 2_250})
        )

      assert {20, 0, 900} in packet.stats
      assert packet.properties == [{7, 5_600.0, 5_600.0}, {41, 2_250.0, 2_250.0}]
    end

    test "an empty shield keeps its maximum, no shield is left out" do
      empty =
        ServerEntityCreate.from_character(
          @character,
          Map.merge(@spawn, %{shield: 0, max_shield: 2_250})
        )

      assert {20, 0, 0} in empty.stats
      assert {41, 2_250.0, 2_250.0} in empty.properties

      for spawn <- [@spawn, Map.merge(@spawn, %{shield: 0, max_shield: 0})] do
        packet = ServerEntityCreate.from_character(@character, spawn)
        refute List.keymember?(packet.stats, 20, 0)
        assert packet.properties == [{7, 5_600.0, 5_600.0}]
      end
    end
  end
end
