defmodule BezgelorWorld.Expeditions.UnderforgeTest do
  @moduledoc """
  Kel Voreth Underforge (housing expedition 309, world 1892, public event 319) played from the first Steelshaper to the way out by one
  character in the real zone (`BezgelorWorld.Test.ExpeditionRun`), and the parts of it that can go wrong: barrels not rigged in time, a
  death on the way out, time that runs out; and the Warp Hammer with its amplifiers.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Zone.{Instance, PublicEvents}

  @moduletag timeout: 300_000

  @steelshaper 38_241
  @essence 45_889
  @karg 41_293
  @barrel 46_240
  @amplifier 46_391
  @geyser 45_956
  @meteor_caster 46_118
  @growler 38_242

  @forge {-80.0, -17.09, 386.0}
  @way_out {0.0, -0.28, 95.0}

  @warp_hammer 45_093
  @charge 45_217
  @bag 31_444

  setup do
    PlugHome.build_fast()
    {:ok, run: start(Expeditions.for_world(1892))}
  end

  # (the way there is the first test's)
  defp to_the_barrels(run) do
    await(run, 1171, :active)
    for id <- [1171, 1584], do: advance(run, id, 4)
    await(run, 1615, :active)
    go(run, @forge)
    await(run, 1445, :active)
    [karg] = await_units(run, @karg)
    kill(run, karg)
    await(run, 1616, :active)
    run
  end

  defp to_the_escape(run) do
    to_the_barrels(run)
    advance(run, 1616, 3)
    await(run, 1585, :active)
    run
  end

  test "Steelshapers, essences, Karg, the barrels and the way out, to the reward bag", %{run: run} do
    await(run, 1171, :active)
    await(run, 1584, :active)
    assert length(await_units(run, @steelshaper, 4)) == 4
    essences = await_units(run, @essence, 4)
    assert length(essences) == 4
    # One in each part of the caves.
    for a <- essences,
        b <- essences,
        a.entity.guid != b.entity.guid,
        do: assert(distance(a.entity.position, b.entity.position) > 40.0)

    for n <- 1..4 do
      go(run, unit(run, @essence))
      until(fn -> length(units(run, @essence)) == 4 - n end)
      if n < 4, do: until(fn -> objective(run, 1584).count == n end)
    end

    await(run, 1584, :succeeded)
    # Nobody is at the forge yet.
    assert units(run, @karg) == []
    for _ <- 1..4, do: kill(run, unit(run, @steelshaper))
    await(run, 1615, :active)
    [karg] = await_units(run, @karg)

    go(run, @forge)
    await(run, 1445, :active)
    go(run, karg)
    until(fn -> hurt?(run) end)
    kill(run, karg)

    await(run, 1616, :active)
    barrels = await_units(run, @barrel, 3)
    assert length(barrels) == 3

    for {barrel, n} <- Enum.with_index(barrels, 1) do
      use_unit(run, barrel)
      until(fn -> status(run, 1616) == :succeeded or objective(run, 1616).count == n end)
      # A second bomb on it is nothing.
      if n == 1 do
        use_unit(run, barrel)
        Process.sleep(2_500)
        assert objective(run, 1616).count == 1
      end
    end

    await(run, 1585, :active)
    await_units(run, @geyser, 7)
    # (the portal is behind it, and takes who walks into it)
    go(run, @way_out)
    await_success(run, @bag)
    # The fire stops.
    until(fn -> units(run, [@geyser, @meteor_caster]) == [] end)
  end

  test "three barrels in 45 s, or all three again", %{run: run} do
    to_the_barrels(run)
    [%{entity: %{guid: first}} = barrel | _] = await_units(run, @barrel, 3)
    use_unit(run, barrel)
    until(fn -> objective(run, 1616).count == 1 end)
    out_of_time(run, 1616)
    until(fn -> objective(run, 1616).count == 0 end)
    assert status(run, 1616) == :active
    until(fn -> not Enum.any?(units(run, @barrel), &(&1.entity.guid == first)) end)

    for {barrel, n} <- Enum.with_index(await_units(run, @barrel, 3), 1) do
      use_unit(run, barrel)
      until(fn -> status(run, 1616) == :succeeded or objective(run, 1616).count == n end)
    end

    await(run, 1616, :succeeded)
    await(run, 1585, :active)
    assert errors(run) == []
  end

  test "who dies on the way out has not escaped: with nobody left the run is lost, and there is no bag",
       %{run: run} do
    to_the_escape(run)
    [geyser | _] = await_units(run, @geyser, 7)

    # Fire falls where a player is, and the lava of a geyser burns who stands in it.
    go(run, geyser)
    lava = geyser.entity.guid
    share = round(max_health(run) * 0.075)

    until(
      fn -> Enum.count(log(run), &(&1 == {:hurt, run.guid, share, lava})) >= 3 end,
      6_000,
      fn -> inspect(Enum.take(log(run), -20)) end
    )

    until(fn -> hurt?(run) end)
    frail(run)
    until(fn -> health(run) == 0 end)
    until(fn -> ended?(run, :failure) end)
    refute Map.has_key?(items(run), @bag)
    assert errors(run) == []
  end

  test "the meteors fall where a player is, and the run is lost when the time is up", %{run: run} do
    to_the_escape(run)
    [meteor | _] = await_units(run, @meteor_caster, 13)
    before = health(run)
    go(run, meteor)
    until(fn -> health(run) < before - before / 20 end, 20_000)
    assert status(run, 1585) == :active
    out_of_time(run, 1585)
    until(fn -> ended?(run, :failure) end)
    refute Map.has_key?(items(run), @bag)
  end

  test "the Warp Hammer is there for the whole run, and hits harder with an amplifier's charge",
       %{run: run} do
    await(run, 1587, :active)
    [growler | _] = await_units(run, @growler, 10)
    go(run, growler)

    lost = hammer(run, growler)
    until(fn -> lost.() > 1 end, 10_000, fn -> "the hammer did nothing" end)
    Process.sleep(500)
    plain = lost.()
    # (its cooldown of 45 s is the player's own: not waited for here)
    rested(run)
    use_unit(run, unit(run, @amplifier))
    until(fn -> @charge in auras(run) end)
    await(run, 2294, :succeeded)
    assert status(run, 1587) == :active
    [growler | _] = units(run, @growler)
    go(run, growler)
    lost = hammer(run, growler)
    # (the charge's own blow lands beside the hammer's, about four times as hard)
    until(fn -> lost.() > 3 * plain end, 10_000, fn -> "#{lost.()} charged, #{plain} without" end)
  end

  # A leap with the Warp Hammer onto `target`: a function that says what it has taken from it so far.
  defp hammer(run, %{entity: %{guid: guid}}) do
    until(fn -> PublicEvents.ability_cast?(:sys.get_state(run.pid), run.guid, @warp_hammer) end)
    tough(run, guid)
    %{entity: %{health: health, position: at}} = Instance.get_creature(run.key, guid)

    Instance.cast_objective_ability(run.key, run.guid, %{
      spell4_id: @warp_hammer,
      target_id: 0,
      ground_position: at
    })

    fn -> health - Instance.get_creature(run.key, guid).entity.health end
  end

  # A creature that a blow does not kill.
  defp tough(run, guid) do
    :sys.replace_state(run.pid, fn state ->
      update_in(
        state.zone_creatures.creatures[guid].entity,
        &%{&1 | health: 10_000_000, max_health: 10_000_000}
      )
    end)
  end

  defp rested(run),
    do:
      :sys.replace_state(run.pid, fn state ->
        update_in(state.player_info[run.guid].caster, &%{&1 | cooldowns: %{}})
      end)
end
