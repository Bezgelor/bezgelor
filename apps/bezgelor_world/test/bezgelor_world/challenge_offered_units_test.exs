defmodule BezgelorWorld.ChallengeOfferedUnitsTest do
  @moduledoc """
  "Every Hellrose Has Its Thorn" (challenge 585, Malgrave; GitHub #1268, reports 2060 and 3049): each Malgrave
  Hellrose (Creature2 36571) pruned counts. The challenge's row names no units.

  The client offers a Hellrose until challenge 585 is on cooldown (Prerequisite 14213, type 125 NotEqual), which ties
  it to the challenge, and the world has twelve for the twelve of the last tier (`Challenge.offered_creatures/1`).
  The same rule decides Seek and Destroy (620, Grimbone Tomb).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  # Malgrave loads thousands of spawns.
  @moduletag timeout: 240_000

  @hellroses 585
  @hellrose 36_571
  # The Fiera Plains' field, the challenge's area, in Malgrave.
  @field [1942, 377]
  # Report 2060's place, beside a Hellrose, inside the indicator's circle.
  @at {2961.2, -815.0, 3096.7}

  @seek 620
  @supplies 37_391
  @tomb [1987, 13]

  defp unlocked(id), do: elem(Challenge.unlock(%Challenge{}, id, 0), 0)

  defp use_unit(s, creature, now, zones),
    do:
      Challenge.event(s, {:activate, creature, Challenge.creature_groups(creature)}, now, %{
        zones: zones
      })

  defp indicator(id) do
    {:ok, wl} = BezgelorData.get_world_location(Challenge.info(id).indicator)
    {{wl.position0, wl.position1, wl.position2}, wl.worldId}
  end

  test "the first Hellrose starts the challenge and counts; the twelfth completes it with gold" do
    assert %{tiers: [4, 8, 12], labelled: [@hellrose]} = Challenge.info(@hellroses)

    {s, _} = use_unit(unlocked(@hellroses), @hellrose, 1_000, @field)
    assert %{count: 1} = s.active[@hellroses]

    {s, _} =
      Enum.reduce(2..11, {s, []}, fn n, {s, _} -> use_unit(s, @hellrose, n * 1_000, @field) end)

    assert %{count: 11, tier: 2} = s.active[@hellroses]

    {s, out} = use_unit(s, @hellrose, 12_000, @field)
    assert s.active == %{}
    assert Enum.any?(out, &match?({:reward, @hellroses, 3, _gold}, &1))
  end

  test "Seek and Destroy starts at its place at 0 and counts the supplies" do
    {{x, y, z} = at, world_id} = indicator(@seek)
    ctx = %{zones: @tomb, world_id: world_id, position: at}
    away = %{ctx | position: {x + 200.0, y, z}}

    {s, _} = Challenge.arrived(unlocked(@seek), 1_000, away)
    {s, _} = Challenge.arrived(s, 2_000, ctx)
    {s, _} = Challenge.tick(s, 3_000, ctx)
    assert %{count: 0} = s.active[@seek]

    {s, out} =
      Enum.reduce(1..8, {s, []}, fn n, {s, _} -> use_unit(s, @supplies, 3_000 + n, @tomb) end)

    assert s.active == %{}
    assert Enum.any?(out, &match?({:reward, @seek, 2, _gold}, &1))
  end

  test "only the units count" do
    for {id, zones} <- [{@hellroses, @field}, {@seek, @tomb}] do
      {at, world_id} = indicator(id)
      {s, _} = Challenge.activate(unlocked(id), id, 1_000, %{force: true})
      {s, _} = Challenge.tick(s, 2_000, %{zones: zones, world_id: world_id, position: at})
      assert %{count: 0} = s.active[id], "challenge #{id} ended without its units"
    end
  end

  test "the rule decides these two and agrees with the labels of eight others" do
    offered =
      for c <- Store.list(:challenges),
          units = Challenge.offered_creatures(c.id),
          units != [],
          into: %{},
          do: {c.id, units}

    # Waterlogged and Hot Feet: the client offers one of the units their labels name. The labels come first, so all
    # of those count.
    more_labelled = [603, 952]

    same = [424, 437, 490, 504, 505, 710]

    assert Enum.sort(Map.keys(offered)) == Enum.sort([@hellroses, @seek] ++ same ++ more_labelled)

    for id <- more_labelled do
      labelled = Challenge.labelled_creatures(id)
      assert offered[id] -- labelled == [], "challenge #{id}"
      assert length(labelled) > length(offered[id]), "challenge #{id}"
      assert Challenge.info(id).labelled == labelled, "challenge #{id}"
    end

    for id <- same, units = offered[id] do
      assert Challenge.labelled_creatures(id) == units, "challenge #{id}"
      assert Challenge.info(id).labelled == units, "challenge #{id}"
    end

    # The one of them that starts at its place, at its indicator (flag 0x04, no start location of its own).
    at_its_place =
      for c <- Store.list(:challenges),
          info = Challenge.info(c.id),
          info != nil and info.type == 2 and info.target == 0 and info.start_location == 0,
          Bitwise.band(info.flags, 0x04) != 0 and info.labelled != [],
          do: c.id

    assert at_its_place == [@seek]

    assert offered[@seek] == [@supplies]
    assert Challenge.info(@seek).labelled == [@supplies]
  end

  test "the world keeps as many of each unit as the last tier asks for: one fewer and the rule does not find them" do
    placed = fn creature ->
      Enum.sum(
        for %{creature_spawns: spawns} <- Store.get_all_spawn_zones(),
            do: Enum.count(spawns, &(&1.creature_id == creature))
      )
    end

    # 585 has none to spare; 620 asks for eight.
    assert placed.(@hellrose) == 12
    assert List.last(Challenge.info(@hellroses).tiers) == 12
    assert placed.(@supplies) == 12
    assert List.last(Challenge.info(@seek).tiers) == 8
  end

  test "a unit that starts a challenge, or that the world has too few of, is not what it counts" do
    # Lightning Rod's crystal, Dancing with Data's datapad, Dan's Dancer Evolution!'s arcade machine; the beacons
    # of Mortar Dodger and Cannon Blast Evade; a housing plug's patients (Medic!, its script counts).
    for id <- [344, 536, 1005, 183, 433, 1073],
        do: assert(Challenge.info(id).labelled == [], "challenge #{id}")
  end

  test "a challenge without such units keeps its goal at the indicator" do
    # Whimsical Whimfibers and Spatial Anomalies: jumped through, nothing in the tables says what counts.
    for id <- [172, 406] do
      {at, world_id} = indicator(id)
      zones = [Challenge.info(id).restriction_zone]
      {s, _} = Challenge.activate(unlocked(id), id, 1_000, %{force: true})
      {s, _} = Challenge.tick(s, 2_000, %{zones: zones, world_id: world_id, position: at})
      refute match?(%{count: 0}, s.active[id]), "challenge #{id}"
    end
  end

  test "in Malgrave: pruning two Hellroses counts two" do
    zone = start_zone(world_id: 1061, instance_id: 585_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        position: @at,
        character: [level: 44, faction_id: 166, world_zone_id: hd(@field)],
        health: 1_000_000
      )

    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, guid).records[@hellroses]) end,
             3_000
           )

    [first, second | _] =
      hellroses = Enum.sort_by(creatures_of(zone, @hellrose, @at, 300.0), & &1.entity.guid)

    assert length(hellroses) == 12

    prune(zone, guid, first)
    assert eventually(fn -> count(zone, guid) == 1 end, 8_000), inspect(challenges(zone, guid))

    prune(zone, guid, second)
    assert eventually(fn -> count(zone, guid) == 2 end, 8_000), inspect(challenges(zone, guid))
  end

  defp prune(zone, guid, %{entity: %{guid: unit, position: {x, y, z}}}) do
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    Instance.activate_unit(zone, guid, unit, :cast)
  end

  defp count(zone, guid) do
    case challenges(zone, guid).active[@hellroses] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
end
