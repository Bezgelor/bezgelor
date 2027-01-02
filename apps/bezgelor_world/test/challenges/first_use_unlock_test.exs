defmodule BezgelorWorld.Challenges.FirstUseUnlockTest do
  @moduledoc """
  GitHub #982: the Beer Cans (Creature2 30048) of Radiant Contraband (challenge 443, Fort Vigilance in Wilderrun)
  could not be used. The client offers one only while 443 is locked or active (prerequisite 30266), and entering
  the area unlocked it. Now the first can used unlocks the challenge, starts it and counts, as do the units of
  the other Collect challenges with the same condition (`Challenge.unlocked_by_use?/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge

  @contraband 443
  @can 30_048
  @fort_vigilance 1404
  @zones [1404, 1402]
  # A captured Beer Can's place.
  @at {1250.1, -713.6, -1960.5}

  @first_use [
    65,
    68,
    80,
    117,
    315,
    328,
    429,
    438,
    443,
    446,
    453,
    465,
    531,
    554,
    576,
    601,
    659,
    661,
    673,
    676,
    687,
    694,
    970,
    1_000,
    1_001,
    1_033,
    1_047,
    1_083,
    1_084
  ]

  @moduletag timeout: 240_000

  defp use_of(creature), do: {:activate, creature, Challenge.creature_groups(creature)}

  test "the Collect challenges whose units the client offers only while they are locked or active" do
    ids = Challenge.area_index() |> Map.values() |> List.flatten()
    assert ids |> Enum.filter(&Challenge.unlocked_by_use?/1) |> Enum.sort() == @first_use
  end

  test "entering Fort Vigilance leaves Radiant Contraband locked, and the first can starts it at 1" do
    {s, _} = Challenge.zones_entered(%Challenge{}, @zones, 0)
    refute @contraband in Challenge.summary(s, 0).unlocked

    # A can used elsewhere, and another unit here, start nothing.
    {far, _} = Challenge.event(s, use_of(@can), 1_000, %{zones: [483]})
    refute Challenge.active?(far, @contraband)
    refute @contraband in Challenge.summary(far, 0).unlocked
    {other, _} = Challenge.event(s, use_of(26_462), 1_000, %{zones: @zones})
    assert other.active == %{}

    {s, out} = Challenge.event(s, use_of(@can), 1_000, %{zones: @zones})
    assert s.active[@contraband].count == 1
    assert @contraband in Challenge.summary(s, 0).unlocked

    # The client hears of the unlock before the start.
    results = for {:send, %{challenge_id: @contraband, result: result}} <- out, do: result
    assert [:unlock, :activate | _] = results

    {s, _} = Challenge.event(s, use_of(@can), 2_000, %{zones: @zones})
    assert s.active[@contraband].count == 2
  end

  test "a player who walks up to a can in Fort Vigilance and uses it runs the challenge" do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 852_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    guid =
      enter(zone, connection(),
        id: 79_700 + System.unique_integer([:positive]),
        position: @at,
        character: [level: 40, faction_id: 166, world_zone_id: @fort_vigilance]
      )

    Instance.zone_entered(zone, guid, @fort_vigilance)
    _ = Instance.info(zone)
    challenges = fn -> activity(zone, {:player_challenges, guid}).challenges end
    refute @contraband in Challenge.summary(challenges.(), 0).unlocked

    [can | _] = creatures_of(zone, @can, @at, 2.0)
    Instance.activate_unit(zone, guid, can.entity.guid, :cast, 1)

    assert eventually(fn -> match?(%{count: 1}, challenges.().active[@contraband]) end, 10_000),
           "using a Beer Can did not start Radiant Contraband"
  end
end
