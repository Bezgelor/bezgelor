defmodule BezgelorWorld.Zone.DerelictSiloPadsTest do
  @moduledoc """
  Issue 3266, reports 4259 and 4352: six Farside quests send a player into Derelict Silo E23 (Exile 6152, 6156 and
  6157, Dominion 6456, 6460 and 6461), and the pad outside, in Ravenous Ravine, did nothing.

  QuestDirections 53 and 58 list the silo and then WorldLocation2 21036 for a player anywhere else: the pad outside.
  The silo's exit marker (WorldZone 1430 to 21001) is the pad inside. The client's map draws a teleport pad at both.
  A recording (youtube QSKr3BPWCbw, 0:23 and 26:16) shows a player walk onto the one, land in the silo, and leave
  by the other, mounted. `tools/teleporters/generate.py`, rule `map_pads`.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @exile 167
  @dominion 166

  @farside 1421
  @ravine 1424
  @silo 1430

  @door "wl21036-wl21001"
  @quests [6152, 6156, 6157, 6456, 6460, 6461]
  @outside {4455.539, -596.169, -7207.727}
  @inside {5579.933, -455.392, -12065.568}

  # Where the players of the two reports stood: on the pad's raised rim and in its middle.
  @report_4259 {4452.6, -595.8, -7211.9}
  @report_4352 {4455.6, -596.2, -7209.2}

  describe "the data" do
    test "the silo has a pad in and a pad out, for its six quests" do
      into = Teleporters.get(@door <> ":in")
      out = Teleporters.get(@door <> ":out")
      assert into, "no teleporter leads into Derelict Silo E23"
      assert out, "no teleporter leads out of Derelict Silo E23"

      for pad <- [into, out] do
        assert pad.rule == "map_pads" and pad.provenance == "derived"
        assert pad.world_id == @farside and pad.quests == @quests
      end

      assert_near(into.position, @outside)
      assert_near(into.to.position, @inside)
      assert into.to.world_id == @farside and into.to.world_zone == @silo

      assert_near(out.position, @inside)
      assert_near(out.to.position, @outside)
      assert out.to.world_id == @farside and out.to.world_zone == @ravine
    end

    # (the others: the Command Centers of the Corrupted Installation, `CorruptedInstallationPadsTest`)
    test "the rule finds this door in Farside and no other" do
      assert for(
               t <- Teleporters.list(),
               t.rule == "map_pads" and t.world_id == @farside,
               do: t.id
             )
             |> Enum.sort() == [@door <> ":in", @door <> ":out"]
    end
  end

  describe "a player on the pads" do
    setup do
      zone =
        start_zone(
          world_id: @farside,
          instance_id: 800_000 + System.unique_integer([:positive]),
          load_timeout: 240_000
        )

      {:ok, zone: zone}
    end

    for {side, faction} <- [exile: @exile, dominion: @dominion] do
      @faction faction

      test "#{side}: the pad outside carries a player from where report 4352 stood", %{zone: zone} do
        guid = arrive(zone, beside(@outside), @faction)
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, @report_4352)
        assert_receive {:teleport_to, location}, 3_000
        assert location.world_id == @farside and location.world_zone == @silo
        assert_near(location.position, @inside)
      end

      test "#{side}: a player who lands inside stays, and the pad carries them out", %{zone: zone} do
        guid = arrive(zone, @inside, @faction)
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, beside(@inside))
        refute_receive {:teleport_to, _}, 800

        move(zone, guid, @inside)
        assert_receive {:teleport_to, location}, 3_000
        assert location.world_id == @farside and location.world_zone == @ravine
        assert_near(location.position, @outside)
      end
    end

    # (5.1 units from the middle; the trigger is 4 units, the pad's flat middle in the client's map 4.5)
    test "a player on the pad's rim, where report 4259 stood, is carried a step further in", %{
      zone: zone
    } do
      guid = arrive(zone, beside(@outside), @dominion)

      move(zone, guid, @report_4259)
      refute_receive {:teleport_to, _}, 800

      move(zone, guid, shift(@outside, -3.0))
      assert_receive {:teleport_to, %{world_zone: @silo}}, 3_000
    end
  end

  # (A pad never fires at a player's first step in the zone: a player walks before they reach one.)
  defp arrive(zone, position, faction) do
    guid =
      enter(zone, connection(),
        id: 70_000 + System.unique_integer([:positive]),
        position: position,
        character: [level: 33, faction_id: faction],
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
