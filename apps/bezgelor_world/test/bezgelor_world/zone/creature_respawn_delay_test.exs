defmodule BezgelorWorld.Zone.CreatureRespawnDelayTest do
  @moduledoc "Per-creature respawn delays (creature_respawns.json): `Respawn.for_creature/4`."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.CreatureRespawns
  alias BezgelorWorld.Zone.{Creatures, Respawn}

  @placeholder 300_000

  test "a listed creature with the placeholder time comes back after its own delay" do
    assert CreatureRespawns.get(12_836) == 22_668
    assert Respawn.for_creature(@placeholder, 1, 12_836, fn lo, _ -> lo end) == 22_668
  end

  # Battlesworn Medallion Collector (492): twelve kills in five minutes, with three Slaughterers 113 to 215 m apart.
  test "a Battlesworn Slaughterer is back in time for the gold of its challenge" do
    assert Respawn.for_creature(@placeholder, 5, 61_989, fn lo, _ -> lo end) == 40_000
  end

  test "an unlisted creature keeps its rank's range" do
    random = fn lo, _ -> lo end
    assert CreatureRespawns.get(1) == nil
    assert Respawn.for_creature(@placeholder, 1, 1, random) == Respawn.delay(@placeholder, 1, random)
    assert Respawn.for_creature(@placeholder, 1, nil, random) == Respawn.delay(@placeholder, 1, random)
  end

  test "a spawn with its own time keeps it" do
    assert Respawn.for_creature(60_000, 1, 12_836, fn lo, _ -> lo end) == 60_000
  end

  test "a used unit is back for its player after the same delay: 45 s for a Defiled Protector (8604), five minutes unlisted" do
    unit = fn creature_id, ms ->
      %{entity: %{creature_id: creature_id}, spawn_def: %{respawn_time_ms: ms}}
    end

    assert Creatures.life_ms(unit.(41_884, @placeholder)) == 45_000
    assert Creatures.life_ms(unit.(41_884, 60_000)) == 60_000
    # (a construct bay stands on for 9.5 s after its scan; the next one comes 0.3 s after it has gone)
    assert Respawn.for_creature(@placeholder, 1, 58_829) == 300
    assert Creatures.life_ms(unit.(58_829, @placeholder)) == 15_000
    assert Creatures.life_ms(unit.(1, @placeholder)) == 300_000
    assert Creatures.life_ms(%{}) == 300_000
  end

  test "the entries whose spawns carry their own time are not in the file" do
    for id <- [26_047, 26_049], do: assert(CreatureRespawns.get(id) == nil)
  end
end
