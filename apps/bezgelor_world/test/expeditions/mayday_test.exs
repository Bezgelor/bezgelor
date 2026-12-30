defmodule BezgelorWorld.Expeditions.MaydayTest do
  @moduledoc """
  Mayday (housing expedition 504, world 1901, public event 337) played from the Comm Console to the shot of the Mega Freeze Ray by one
  character in the real zone (`BezgelorWorld.Test.ExpeditionRun`), and the parts of it that a run turns on: the hydras that split
  unless they are frozen, the Artaxian Terror, and Vyntus's defence, won and lost.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @vyntus 38_821
  @hydra 38_815
  @hydra_spawn 48_643
  @wave_hydra 48_975
  @terror 38_810
  @giant 50_366
  @door 48_571
  @freeze_chamber 47_108
  @freeze_ray 46_976
  @frozen 71_493

  @works {2.83, 2.62, 373.16}
  @bag 31_476

  setup do
    PlugHome.build_fast()
    {:ok, run: start(Expeditions.for_world(1901))}
  end

  # (the way there is the first test's)
  defp skip(run, objectives) do
    for id <- objectives do
      await(run, id, :active)
      advance(run, id, 6)
      await(run, id, :succeeded)
    end

    run
  end

  defp to_the_freeze_ray(run), do: skip(run, [1283, 1284, 1285, 1885, 1286, 1287, 1288, 1289])

  defp to_the_defence(run) do
    to_the_freeze_ray(run)
    skip(run, [1290])
    # (Vyntus has not been led through the hall: he runs from where he stands)
    go(run, @works)
    await(run, 1861, :active, 60_000)
    run
  end

  test "the console, the tools, the hall, the Freeze Ray, the power station, the defence and the shot, to the reward bag",
       %{run: run} do
    await(run, 1283, :active)
    assert opened(run) == []
    use_unit(run, unit!(run, 48_782))

    await(run, 1284, :active)
    # A door that is ready opens for who comes near; the next one stays shut.
    go(run, {54.5, 6.0, 330.0})
    go(run, {-47.0, 6.0, 320.6})
    until(fn -> opened(run) == [{-51, 321}] end, 5_000, fn -> inspect(opened(run)) end)
    [tools] = await_units(run, 48_780)
    use_unit(run, tools)

    await(run, 1285, :active)
    [vyntus] = units(run, @vyntus)
    go(run, vyntus)

    # He walks ahead, and waits for who stays behind.
    await(run, 1885, :active)
    go(run, {-20.0, 6.0, 321.0})
    Process.sleep(1_500)
    %{entity: %{position: waits}} = unit!(run, @vyntus)
    Process.sleep(1_500)
    assert distance(unit!(run, @vyntus).entity.position, waits) < 0.5

    until(
      fn ->
        go(run, unit!(run, @vyntus))
        Process.sleep(200)
        status(run, 1885) == :succeeded
      end,
      90_000,
      fn ->
        "Vyntus at #{inspect(unit!(run, @vyntus).entity.position)}, #{inspect(log(run) |> Enum.reject(&match?({:timer, _, _}, &1)) |> Enum.take(-30), limit: 200)}"
      end
    )

    # The pack that cut off the hall is frozen to death in the coolant station, and did not split.
    assert Enum.any?(log(run), &match?({:cast, _, @freeze_chamber, :self}, &1))
    assert units(run, @hydra_spawn) == []

    # The tank, and only then its filling.
    for id <- [1286, 1288], do: await(run, id, :active)
    assert status(run, 1287) == :inactive
    use_unit(run, unit!(run, 48_786))
    await(run, 1286, :succeeded)
    await(run, 1287, :active)
    use_unit(run, unit!(run, 48_788))
    await(run, 1287, :succeeded)
    assert length(units(run, 48_789)) == 8

    for n <- 1..6 do
      use_unit(run, unit!(run, 48_789))

      until(
        fn -> status(run, 1288) == :succeeded or objective(run, 1288).count == n end,
        15_000,
        fn -> "#{n}: #{inspect(objective(run, 1288))}" end
      )
    end

    await(run, 1289, :active)
    until(fn -> units(run, 48_789) == [] end)
    [core] = await_units(run, 48_791)
    use_unit(run, core)

    await(run, 1290, :active)
    await(run, 1862, :active)
    [station] = await_units(run, 48_797)
    win(run, station)

    await(run, 1860, :active)
    go(run, @works)
    await(run, 1860, :succeeded)
    await(run, 1861, :active, 60_000)
    until(fn -> distance(unit!(run, @vyntus).entity.position, @works) < 1.5 end)
    assert units(run, @terror) == []
    await_units(run, @wave_hydra, 2)

    # The 120 s are over: the Terror comes out of the floor, and the ray takes him.
    out_of_time(run, 1861)
    await(run, 1895, :active)
    [giant] = await_units(run, @giant)
    assert health_of(run, giant) == 1.0
    await_success(run, @bag)
    # (the shot did it, not the end of the time it is given)
    assert Enum.any?(log(run), &match?({:cast, _, 47_167, _}, &1))
    refute Enum.any?(log(run), &match?({:kill, _}, &1))
    until(fn -> units(run, [@hydra, @wave_hydra]) == [] end)
  end

  test "a hydra splits into three unless it is frozen; the Freeze Ray is there from the power core on",
       %{run: run} do
    await(run, 1283, :active)
    [hydra | _] = units(run, @hydra)
    go(run, hydra)
    kill(run, hydra)
    spawn = await_units(run, @hydra_spawn, 3)
    assert length(spawn) == 3
    # Its spawn does not split.
    for s <- spawn, do: kill(run, s)
    until(fn -> units(run, @hydra_spawn) == [] end)
    Process.sleep(500)
    assert units(run, [@hydra_spawn, 48_976]) == []

    to_the_freeze_ray(run)
    await(run, 1862, :active)
    [hydra | _] = units(run, @hydra)
    {x, y, z} = hydra.entity.position
    go(run, {x + 4.0, y, z})
    [hydra | _] = units(run, @hydra)
    look_at(run, hydra)
    cast(run, @freeze_ray, hydra.entity.guid)

    until(fn -> @frozen in on(run, hydra) end, 5_000, fn ->
      "#{inspect(on(run, hydra))} on it, #{inspect(health_of(run, hydra))} of its health"
    end)

    Process.sleep(500)
    kill(run, hydra)
    until(fn -> health_of(run, hydra) == nil end)
    Process.sleep(500)
    assert units(run, @hydra_spawn) == []
    # The ray stays on the tracker.
    assert status(run, 1862) == :active
    assert errors(run) == []
  end

  test "the Artaxian Terror walks his round, nothing hurts him, and he kills whom he reaches", %{
    run: run
  } do
    skip(run, [1283, 1284, 1285, 1885])
    await(run, 1286, :active)
    [terror] = await_units(run, @terror)
    at = terror.entity.position
    until(fn -> distance(unit!(run, @terror).entity.position, at) > 8.0 end)

    # (before the fight: one that has killed whom it fought is whole again)
    wear(run, terror, 0.5)
    assert health_of(run, terror) == 1.0

    go(run, unit!(run, @terror))
    until(fn -> health(run) <= 0 end, 10_000, fn -> "alive with #{health(run)}" end)
    assert health_of(run, terror) == 1.0
    assert event(run).status == :active
    assert errors(run) == []
  end

  test "the hydras of the waves go for Vyntus, and the run is lost when he dies", %{run: run} do
    to_the_defence(run)
    # Out of their sight, up on the gallery.
    go(run, {-47.0, 6.0, 340.0})
    until(fn -> left(run) < 1.0 end, 60_000, fn -> waves(run) end)
    before = left(run)
    until(fn -> left(run) < before - 0.02 end, 30_000, fn -> waves(run) end)

    # A second wave, before the first is dealt with.
    until(fn -> length(units(run, @wave_hydra)) >= 4 end, 30_000, fn -> waves(run) end)

    vyntus = unit!(run, @vyntus)
    Instance.damage_creature(run.key, vyntus.entity.guid, 0, 1_000_000_000)
    until(fn -> ended?(run, :failure) end, 10_000, fn -> inspect(event(run), limit: 30) end)
    until(fn -> units(run, @wave_hydra) == [] end)
    Process.sleep(1_000)
    assert items(run)[@bag] == nil
    assert errors(run) == []
  end

  defp left(run), do: health_of(run, unit!(run, @vyntus))

  defp waves(run) do
    "Vyntus #{inspect(left(run))} at #{inspect(unit!(run, @vyntus).entity.position)}; " <>
      inspect(for(h <- units(run, @wave_hydra), do: {h.entity.position, h.ai.state})) <>
      inspect(errors(run), limit: 6)
  end

  # The spells that are on a creature.
  defp on(run, %{entity: %{guid: guid}}) do
    c = Instance.get_creature(run.key, guid)
    for {_, aura} <- (c && c[:auras]) || %{}, uniq: true, do: aura.spell4_id
  end

  # The doors that stand open, as {x, z}.
  defp opened(run),
    do: for(%{open: true, at: {x, _, z}} <- doors(run, @door), do: {round(x), round(z)})
end
