defmodule BezgelorWorld.ChallengeLabelledUnitsTest do
  @moduledoc """
  Some General challenges count the uses of units that no table ties to them but the units' own
  Creature2 label ("Dominion Bio-Mech Security - Challenge 504 - Ellevar T2E2 - KLW"): their target
  is nothing a unit can match, and they have no reward pane. Dig Site Security (504, GitHub #2329)
  has as target the number 3513, a group of two Pell factions and an unused Esper spell, so no light
  counted; the others have no target and were read as "reach the indicator". Retail recordings show
  the count: 0/4 at the start of 504, 1/6 at the first use of 467, 505 and 710, 1/4 for 185.

  Veggie Delight (294, GitHub #2240; reports 2711 and 3155) starts where its indicator is, so it was
  won with gold a second after the player walked in. The client offers its radishes and carrots only
  for the challenge (Prerequisite 22390 reads "challenge 294 is active"), which ties the units of
  Shifting Priorities (437), Speeder Beater (424) and Here Comes the Boom (490) to theirs as well.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  # challenge => {units, first tier}. The two Hot Feet (952, 954) share their Fire Motes: the world
  # data has one Creature2 in both halls.
  @challenges %{
    185 => {[21_185, 21_187], 4},
    236 => {[23_151], 8},
    294 => {[25_444, 25_445], 0},
    424 => {[29_638], 4},
    437 => {[29_893], 2},
    467 => {[31_600], 6},
    490 => {[32_060], 5},
    504 => {[33_146], 4},
    505 => {[33_152], 6},
    515 => {[33_548], 0},
    603 => {[36_879], 5},
    710 => {[41_173], 6},
    952 => {[45_263, 45_271], 10},
    954 => {[45_263, 45_271], 10}
  }

  defp active(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
    s
  end

  defp use_unit(s, creature_id, now \\ 2_000),
    do: Challenge.event(s, {:activate, creature_id, Challenge.creature_groups(creature_id)}, now)

  for {id, {units, first_tier}} <- @challenges, unit <- units do
    test "challenge #{id} counts the use of #{unit}" do
      id = unquote(id)
      assert %{type: 2, tiers: [unquote(first_tier) | _]} = Challenge.info(id)

      {s, _} = use_unit(active(id), unquote(unit))
      assert s.active[id].count == 1
    end
  end

  test "another unit's use does not count, nor does a spoiled or plagued vegetable, nor a starter" do
    # 21202 and 29862 are the beacons of Mortar Dodger (183) and Cannon Blast Evade (433), 31482 the
    # bottle that begins What's on Tap? (460): labelled with their challenge, but not what it counts.
    for {id, _} <- @challenges,
        unit <- [26_462, 21_186, 21_188, 25_447, 25_448, 21_202, 29_862, 31_482] do
      {s, _} = use_unit(active(id), unit)
      assert s.active[id].count == 0, "challenge #{id} counted #{unit}"
    end
  end

  test "the last tier of Dig Site Security completes it" do
    {s, out} =
      Enum.reduce(1..8, {active(504), []}, fn n, {s, _} -> use_unit(s, 33_146, 2_000 + n) end)

    assert s.active == %{}
    assert Enum.any?(out, &match?({:reward, 504, 2, _gold}, &1))
  end

  test "standing at the indicator does not complete a challenge that counts uses" do
    for {id, _} <- @challenges do
      info = Challenge.info(id)
      {:ok, wl} = BezgelorData.get_world_location(info.indicator)

      {s, _} =
        Challenge.tick(active(id), 2_000, %{
          zones: [info.zone_id, info.restriction_zone],
          position: {wl.position0, wl.position1, wl.position2}
        })

      assert %{count: 0} = s.active[id], "challenge #{id} was completed at its indicator"
    end
  end

  test "Can You Dig It? (508) is not won where it starts, nor by a clue, but by the treasure" do
    info = Challenge.info(508)
    {:ok, wl} = BezgelorData.get_world_location(info.indicator)

    {s, _} =
      Challenge.tick(active(508), 2_000, %{
        zones: [info.zone_id, info.restriction_zone],
        position: {wl.position0, wl.position1, wl.position2}
      })

    {s, _} = use_unit(s, 33_475)
    assert %{count: 0} = s.active[508]

    {s, out} = use_unit(s, 33_474)
    assert s.active == %{}
    assert Enum.any?(out, &match?({:reward, 508, _tiers, _gold}, &1))
  end

  test "a unit that starts a challenge is not one it counts" do
    for id <- [183, 433, 460], do: assert(Challenge.info(id).labelled == [])
  end

  describe "Veggie Delight (294)" do
    # In Sallec Farmstead (WorldZone 1234), at the middle of its circle.
    defp sallec do
      {:ok, wl} = BezgelorData.get_world_location(Challenge.info(294).start_location)
      %{zones: [1234, 36], world_id: 22, position: {wl.position0, wl.position1, wl.position2}}
    end

    test "walking up to it neither starts nor completes it; the first vegetable starts it" do
      {s, _} = Challenge.unlock(%Challenge{}, 294, 0)
      {s, _} = Challenge.arrived(s, 1_000, %{sallec() | position: {-2300.0, -920.0, -1364.0}})
      {s, out} = Challenge.arrived(s, 2_000, sallec())
      {s, more} = Challenge.tick(s, 2_000, sallec())
      assert out ++ more == []
      assert s.active == %{}

      {s, _} =
        Challenge.event(
          s,
          {:activate, 25_444, Challenge.creature_groups(25_444)},
          3_000,
          sallec()
        )

      assert %{count: 1} = s.active[294]
      assert %{goal_count: 12, current_count: 1} = Challenge.entry(s, 294, 3_000)
    end

    test "the twelfth vegetable completes it, with the medal of the time left" do
      limit = Challenge.duration_ms(294)

      # The challenge is active from 1_000 (`active/1`): gold with 2 minutes left, silver with 1.
      for {left, tiers} <- [{120_000, 3}, {119_000, 2}, {60_000, 2}, {59_000, 1}] do
        now = 1_000 + limit - left

        {s, _} =
          Enum.reduce(1..11, {active(294), []}, fn _, {s, _} -> use_unit(s, 25_445, now) end)

        assert %{count: 11} = s.active[294]

        {s, out} = use_unit(s, 25_445, now)
        assert s.active == %{}
        assert Enum.any?(out, &match?({:reward, 294, ^tiers, _gold}, &1)), "#{left} ms left"
      end
    end
  end

  test "a lit light is not made a foe by the challenge" do
    refute BezgelorWorld.Faction.kill_target?(33_146)
  end

  test "a challenge with a spell target or a reward pane keeps it; a race keeps its indicator" do
    # Radish Pull (521) counts its pull; Can You Dig It? (508) is a timed search.
    {s, _} = use_unit(active(521), 33_717)
    assert s.active[521].count == 0

    {s, _} = use_unit(active(508), 33_475)
    assert s.active[508].count == 0
  end
end
