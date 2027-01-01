defmodule BezgelorWorld.Zone.AugmentationChamberTest do
  @moduledoc """
  "Making Contact" (6969, Exile, level 10, Camp Viridian in Celestion): after the Display Module and the
  Augmentation Avatar, "Enter the Augmentation Chamber" (12714, EnterZone 376) sends the player onto the
  green pad at WorldLocation2 25326. Standing on it did nothing (player reports after 1.1.0 and 1.1.1): no
  mover served the step, and the Exile story stopped there.

  The pad is a teleporter now (`eldan_teleporters.json`, rule `pad_controller` of
  `tools/teleporters/generate.py`): from the marker on the quest's "Teleport Pad Controller" (Creature2 33001)
  to the chamber's WorldZone exit marker 26540, 340 m below, and back. The chamber's Augmentation Avatar
  (33183, "Meet with" 12715) stands where the objective's direction points, inside the chamber, not by the
  quest giver. The map-dependent tests need the generated zone map (`BEZGELOR_TERRAIN_DIR`) and skip
  without it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.ZoneMap
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.{DesignedSpawns, Teleporters}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 51
  @chamber 376
  @camp 1710
  # The pad's marker (WorldLocation2 25326) where reports 470, 497 and 527 stood, and a spot off the pad.
  @camp_pad {2666.927, -947.276, -1740.782}
  @off_camp_pad {2658.0, -947.3, -1740.8}
  # The chamber's exit marker (WorldLocation2 26540), where the pad lands and the way back starts.
  @chamber_pad {2810.014, -1302.979, -1433.131}
  # The chamber floor by "Meet with" (WorldLocation2 25498), 45 m into the chamber.
  @chamber_floor {2810.37, -1303.281, -1478.673}

  describe "the pair" do
    test "the camp pad leads into the chamber and the chamber pad back" do
      pads = Teleporters.for_world(@world)
      inbound = Enum.find(pads, &(&1.id == "wl25326-wl26540:in"))
      outbound = Enum.find(pads, &(&1.id == "wl25326-wl26540:out"))

      assert inbound.rule == "pad_controller"
      assert inbound.provenance == "derived"
      assert 6969 in inbound.quests
      assert inbound.to.position == @chamber_pad
      assert inbound.to.world_zone == @chamber
      assert outbound.to.position == @camp_pad
      assert outbound.to.world_zone == @camp
      assert outbound.reverse == inbound.id
    end

    test "the pads of the two quests after it lead into their interiors too" do
      pads = Teleporters.for_world(@world)

      for {id, zone} <- [{"wl25383-wl26552:in", 378}, {"wl25453-wl26555:in", 1780}] do
        pad = Enum.find(pads, &(&1.id == id))
        assert pad, "no pad #{id}"
        assert pad.to.world_zone == zone
      end
    end
  end

  describe "in the zone" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      # At the chamber step: the Display Module and the Avatar done (12711, 12712).
      MemoryStore.save_quest(id, %{
        id: 6969,
        state: 1,
        flags: 2,
        objectives: [1, 1, 0, 0, 0, 0],
        reset: nil
      })

      zone =
        start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone}
    end

    test "stepping onto the camp pad carries the player into the chamber", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @off_camp_pad,
          character: [level: 10],
          health: 10_000
        )

      collect_packets(200)

      # (The first update after entering only disarms the pads the player stands in.)
      Instance.player_moved(zone, guid, {2657.0, -947.3, -1740.8}, nil)
      _ = Instance.info(zone)
      Instance.player_moved(zone, guid, @camp_pad, nil)

      assert_receive {:teleport_to, location}, 3_000
      assert location.source == :teleporter
      assert location.world_id == @world
      assert location.position == @chamber_pad
      assert location.world_zone == @chamber
    end

    test "walking back onto the chamber pad carries the player to the camp", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @chamber_floor,
          character: [level: 10],
          health: 10_000
        )

      collect_packets(200)

      Instance.player_moved(zone, guid, {2810.0, -1303.0, -1460.0}, nil)
      _ = Instance.info(zone)
      Instance.player_moved(zone, guid, @chamber_pad, nil)

      assert_receive {:teleport_to, location}, 3_000
      assert location.source == :teleporter
      assert location.position == @camp_pad
      assert location.world_zone == @camp
    end

    # GitHub #4262. Tomas Borgoli (32995) and Ashella Sunfell (32996) have copies of their own for this quest.
    test "Tomas and Ashella are in the chamber with the player, between the pad and the Avatar",
         %{
           id: id,
           zone: zone
         } do
      enter(zone, connection(), id: id, position: @chamber_pad, character: [level: 10])
      assert [avatar] = creatures_of(zone, 33_183, @chamber_pad, 60.0)
      {_, _, avatar_z} = avatar.entity.position

      for creature_id <- [32_995, 32_996] do
        assert [unit] = creatures_of(zone, creature_id, @chamber_pad, 60.0), "no #{creature_id}"
        {x, _, z} = unit.entity.position
        assert abs(x - 2810.0) < 5.0
        assert z > avatar_z and z < -1433.0
      end
    end
  end

  test "the chamber's Augmentation Avatar stands in the chamber" do
    spawns = for {@world, list} <- DesignedSpawns.all(), s <- list, s.creature_id == 33_183, do: s
    assert [_ | _] = spawns

    for s <- spawns do
      [x, y, z] = s.position
      assert :math.sqrt(:math.pow(x - 2810.37, 2) + :math.pow(z + 1478.673, 2)) < 15.0
      assert abs(y + 1303.281) < 5.0
    end
  end

  defp state(position, zone_id) do
    %{
      session_data: %{
        world_id: @world,
        zone_id: zone_id,
        entity_guid: nil,
        entity: %{position: position},
        character_name: "Tester"
      }
    }
  end

  # The server puts a player who lands on the chamber pad in the chamber from the chamber's own markers
  # (the map gives the chamber's cells to 4848, the zone above), so "Enter the Augmentation Chamber" is
  # credited whether or not the client's zone report is taken; walking to the Avatar keeps it there.
  @tag :terrain
  test "landing on the chamber pad puts the player in the chamber, and walking to the Avatar keeps it" do
    if ZoneMap.available?(@world) do
      # (A fixture map elsewhere may have left its markers' map zones behind.)
      :persistent_term.erase({WorldZone, :zoned_markers, @world})
      landed = WorldZone.moved(state(@chamber_pad, @camp), @chamber_pad)
      assert landed.session_data.zone_id == @chamber

      walked = WorldZone.moved(landed, @chamber_floor)
      assert walked.session_data.zone_id == @chamber

      reported = WorldZone.reported(state(@chamber_pad, 4848), 4848, @chamber)
      assert reported.session_data.zone_id == @chamber
    end
  end
end
