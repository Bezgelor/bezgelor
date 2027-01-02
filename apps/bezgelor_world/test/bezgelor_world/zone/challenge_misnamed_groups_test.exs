defmodule BezgelorWorld.Zone.ChallengeMisnamedGroupsTest do
  @moduledoc """
  Two Combat challenges whose target groups (TargetGroup type 9) name none of the creatures their text asks
  for, so that no kill started or counted them.

  Skeech Slayer (103), "Kill the Skeech" in Coldburrow Cavern (Northern Wilds):
  group 8851 holds 2309 and 8852, whose ids are a Weapon Rack, a cave door, two shiphand Shockwings and other
  units of other places. The client's group 1850 names 2309 beside the Skeech lists 1848 and 1849. The cavern's deep part,
  where its Shamans stand, is another WorldZone (609), outside the challenge's area.

  Chompacabra Challenger (221), "Kill Chompacabra in Palerock Wilds" (Whitevale): group 2392 is a Snow Lopp, an
  id with no creature row and an Exile Soldier; the client's list of the two chompacabras is 2388.

  The kills are made in the real zones, on the captured placements.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  @skeech_slayer 103
  @coldburrow_cavern 604
  @deep_part 609
  @scratcher 11_910
  @diviner 11_907
  @shaman 11_912
  # The Skeech of the Soldier holdout "Conquer the Coldburrow Skeech", in the same cave (path_mission_targets.json).
  @holdout [14_054, 14_055, 17_545, 36_429, 36_443]

  @chompacabra_challenger 221
  @palerock_wilds 1152
  @frostjaw 22_598
  @boulderpack 22_642

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp count(zone, guid, id) do
    case challenges(zone, guid).active do
      %{^id => %{count: n}} -> n
      _ -> :none
    end
  end

  # Walks the player into WorldZone `area`, which unlocks the area's challenges and starts none.
  defp walk_into(zone, area, position, level) do
    guid =
      enter(zone, connection(), position: position, character: [level: level], health: 90_000)

    Instance.zone_entered(zone, guid, area)
    _ = Instance.info(zone)
    assert challenges(zone, guid).active == %{}
    guid
  end

  defp slay(zone, guid, creature_id, position) do
    [creature | _] = creatures_of(zone, creature_id, position, 400.0)
    damage(zone, creature.entity.guid, guid, creature.entity.health * 100)
    _ = Instance.info(zone)
    PlayerChallenges.kill_weight(creature_id, creature.entity.level)
  end

  describe "Skeech Slayer in Coldburrow Cavern" do
    # Its marker, WorldLocation2 13579.
    @cavern {4680.7, -732.6, -5692.3}

    setup do
      zone = start_zone(world_id: 426, instance_id: 510_000 + System.unique_integer([:positive]))
      {:ok, zone: zone, guid: walk_into(zone, @coldburrow_cavern, @cavern, 4)}
    end

    for {name, creature_id} <- [
          {"Scratcher", @scratcher},
          {"Diviner", @diviner}
        ] do
      test "a Skeech #{name} killed starts it and counts", %{zone: zone, guid: guid} do
        weight = slay(zone, guid, unquote(creature_id), @cavern)
        assert weight > 0

        assert_in_delta count(zone, guid, @skeech_slayer),
                        weight / Challenge.weight_per_count(@skeech_slayer),
                        1.0e-5
      end
    end

    test "a Shaman of the deep part, outside the challenge's area, does not start it", %{
      zone: zone,
      guid: guid
    } do
      [%{entity: %{position: there}} | _] = creatures_of(zone, @shaman, @cavern, 400.0)
      Instance.update_entity(zone, guid, &%{&1 | position: there})
      Instance.zone_entered(zone, guid, @deep_part)
      slay(zone, guid, @shaman, there)
      assert count(zone, guid, @skeech_slayer) == :none
    end

    test "every Skeech of the holdout in the cave counts" do
      for id <- @holdout, do: assert(8851 in Challenge.creature_groups(id), "Skeech #{id}")
      # (the Xenobreeder of the deep part is in neither list)
      refute 8851 in Challenge.creature_groups(36_884)
    end

    test "kills complete it", %{zone: zone, guid: guid} do
      for %{entity: %{guid: skeech, health: health}} <-
            zone |> creatures_of(@scratcher, @cavern, 400.0) |> Enum.take(5),
          do: damage(zone, skeech, guid, health * 100)

      _ = Instance.info(zone)
      assert %{records: %{@skeech_slayer => %{completion_count: 1}}} = challenges(zone, guid)
    end
  end

  test "Chompacabra Challenger starts on a chompacabra of Palerock Wilds and counts both kinds" do
    # Its marker, WorldLocation2 33021.
    wilds = {2417.7, -997.0, -321.0}
    zone = start_zone(world_id: 51, instance_id: 510_000 + System.unique_integer([:positive]))
    guid = walk_into(zone, @palerock_wilds, wilds, 24)
    scale = Challenge.weight_per_count(@chompacabra_challenger)

    first = slay(zone, guid, @boulderpack, wilds)
    assert_in_delta count(zone, guid, @chompacabra_challenger), first / scale, 1.0e-5

    second = slay(zone, guid, @frostjaw, wilds)
    assert_in_delta count(zone, guid, @chompacabra_challenger), (first + second) / scale, 1.0e-5
  end

  test "the units added to the groups are those of the client's own lists of the same creatures" do
    members = fn group ->
      {:ok, row} = BezgelorData.Store.get(:target_groups, group)
      for i <- 0..6, id = Map.get(row, :"data#{i}", 0), id > 0, uniq: true, do: id
    end

    assert Enum.sort(members.(1850)) == [1848, 1849, 2309]

    for id <- members.(1848) ++ members.(1849),
        do: assert(8851 in Challenge.creature_groups(id), "Skeech #{id}")

    for id <- members.(2388),
        do: assert(2392 in Challenge.creature_groups(id), "chompacabra #{id}")
  end
end
