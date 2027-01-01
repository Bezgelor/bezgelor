defmodule BezgelorWorld.Zone.ExoLabX1bbPadsTest do
  @moduledoc """
  Issue 4161: nobody could get into Exo-Lab X1BB (Malgrave). The teleport pad on the floor of the shaft in Dead Man's
  Gulch did nothing, and "Eldan Deconstruction" (7156) is fought inside the lab.

  QuestDirection 276 lists the lab's hall (WorldZone 1920) and then WorldLocation2 28045 for a player anywhere else: the
  pad outside. The hall's exit marker is 28059: the pad inside. The client's map draws a teleport pad at both.
  `tools/teleporters/generate.py`, rule `map_pads`.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @exile 167
  @dominion 166

  @isigrol 1061
  @gulch 416
  @lab 1920

  @door "wl28045-wl28059"
  @outside {2962.012, -836.476, 4568.576}
  @inside {2960.779, -992.947, 4522.62}

  test "the lab has a pad in and a pad out" do
    into = Teleporters.get(@door <> ":in")
    out = Teleporters.get(@door <> ":out")
    assert into, "no teleporter leads into Exo-Lab X1BB"
    assert out, "no teleporter leads out of Exo-Lab X1BB"

    for pad <- [into, out] do
      assert pad.rule == "map_pads" and pad.provenance == "derived"
      assert pad.world_id == @isigrol and pad.quests == [7156]
    end

    assert_near(into.position, @outside)
    assert_near(out.position, @inside)
  end

  describe "a player on the pads" do
    setup do
      zone =
        start_zone(
          world_id: @isigrol,
          instance_id: 800_000 + System.unique_integer([:positive]),
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    for {side, faction} <- [exile: @exile, dominion: @dominion] do
      @faction faction

      test "#{side}: the pad in the shaft carries a player into the lab", %{zone: zone} do
        guid = arrive(zone, beside(@outside), @faction)
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, @outside)
        assert_receive {:teleport_to, location}, 3_000
        assert location.world_id == @isigrol and location.world_zone == @lab
        assert_near(location.position, @inside)
      end

      test "#{side}: a player who lands in the lab stays, and the pad there carries them out", %{zone: zone} do
        guid = arrive(zone, @inside, @faction)
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, beside(@inside))
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, @inside)
        assert_receive {:teleport_to, location}, 3_000
        assert location.world_id == @isigrol and location.world_zone == @gulch
        assert_near(location.position, @outside)
      end
    end
  end

  # (A pad never fires at a player's first step in the zone: a player walks before they reach one.)
  defp arrive(zone, position, faction) do
    guid =
      enter(zone, connection(),
        id: 70_000 + System.unique_integer([:positive]),
        position: position,
        character: [level: 43, faction_id: faction],
        health: 100_000
      )

    move(zone, guid, shift(position, 1.0))
    guid
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp assert_near({x, y, z} = at, {ex, ey, ez} = expected) do
    assert abs(x - ex) < 0.1 and abs(y - ey) < 0.1 and abs(z - ez) < 0.1,
           "#{inspect(at)} is not #{inspect(expected)}"
  end

  defp beside({x, y, z}), do: {x, y, z + 9.0}
  defp shift({x, y, z}, d), do: {x + d, y, z}
end
