defmodule BezgelorWorld.Expeditions.TestLabTest do
  @moduledoc """
  Abandoned Eldan Test Lab (housing expedition 310, world 1894, public event 330) played from the Caretaker to the Gronyx's death by one
  character in the real zone (`BezgelorWorld.Test.ExpeditionRun`), and the parts of it that can go wrong: the turrets against the clock,
  a fall in the jumping room, and the platforms that come and go.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.Test.ExpeditionRun

  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Test.PlugHome
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @moduletag timeout: 300_000

  @caretaker 38_864
  @intro %{2296 => {54_258, 45_849, 1}, 2297 => {54_259, 45_830, 3}, 2298 => {54_260, 45_857, 9}}
  @field [47_156, 47_278, 47_279]
  @door 38_752
  @comes_and_goes 40_716
  @terminal 38_855
  @predecessors [54_316, 54_317, 54_318, 54_319, 54_320, 54_321]
  @gronyx 38_851

  @powers 45_858
  @stage {-86.92, -1.77, 104.1}
  @bag 31_478

  setup do
    PlugHome.build_fast()
    {:ok, run: start(Expeditions.for_world(1894))}
  end

  defp to_the_powers(run) do
    await(run, 1707, :active)
    use_unit(run, unit!(run, @caretaker))
    await(run, 2299, :active)
    go(run, @stage)
    await(run, 2296, :active)
    until(fn -> @powers in auras(run) end)
    run
  end

  # (the powers' own test plays them)
  defp to_the_field(run) do
    to_the_powers(run)

    for id <- [2296, 2297, 2298] do
      await(run, id, :active)
      advance(run, id, 9)
    end

    await(run, 1696, :active)
    run
  end

  defp to_the_jumps(run) do
    to_the_field(run)
    advance(run, 1696, 50)
    await(run, 1234, :active)
    run
  end

  test "the Caretaker, the powers, the turrets, the terminal, the predecessors and the Gronyx, to the reward bag",
       %{run: run} do
    to_the_powers(run)
    assert [true, true] == for(d <- doors(run, @door), do: not d.open)

    # Each power on the turrets it is for.
    for id <- [2296, 2297, 2298] do
      {turret, power, count} = @intro[id]
      await(run, id, :active)
      await_units(run, turret, count)

      until(
        fn ->
          case unit(run, turret) do
            nil -> :ok
            t -> use_power(run, power, t)
          end

          # (as long as Heavenly Wind's five strikes take)
          Process.sleep(1_800)
          status(run, id) == :succeeded
        end,
        40_000,
        fn ->
          "#{power} did not do for #{turret}: #{inspect(for t <- units(run, turret), do: health_of(run, t))}, #{inspect(objective(run, id))}"
        end
      )
    end

    # Fifty of them, which grow again.
    await(run, 1696, :active)
    assert length(await_units(run, @field, 49)) == 49

    until(
      fn ->
        for t <- Enum.take(units(run, @field), 7), do: kill(run, t)
        Process.sleep(200)
        status(run, 1696) == :succeeded
      end,
      60_000,
      fn -> inspect(objective(run, 1696)) end
    )

    # The powers are gone, the jumping room is open, and the platforms lead up to the terminal.
    await(run, 1234, :active)
    until(fn -> @powers not in auras(run) end)
    until(fn -> units(run, @field) == [] end)
    assert [%{open: true}, %{open: false}] = doors(run, @door)
    use_unit(run, unit!(run, @terminal))

    # Back at the first room, with the way to the third one open.
    await(run, 2303, :active)
    until(fn -> elem(position(run), 1) < 3.0 end)
    assert [%{open: true}, %{open: true}] = doors(run, @door)
    packs = await_units(run, @predecessors, 6)
    assert packs |> Enum.map(& &1.entity.creature_id) |> Enum.sort() == @predecessors
    assert units(run, @gronyx) == []
    for p <- packs, do: kill(run, p)

    await(run, 1235, :active)
    [boss] = await_units(run, @gronyx)
    kill(run, boss)
    await_success(run, @bag)
  end

  test "Golden Spear: a dash to the turret ahead and its share of that turret's health, or fifteen metres ahead with nobody there",
       %{run: run} do
    to_the_powers(run)
    await(run, 2296, :active)
    [turret] = await_units(run, 54_258)
    {x, y, z} = turret.entity.position

    # From twelve metres away: beside it, not past it, and 21% of its health, once: the row that hits it names the target
    # and the area (targetFlags 6), and such a row takes a unit once.
    share = fn ->
      before = health_of(run, turret)
      go(run, {x + 12.0, y, z})
      Instance.update_entity(run.key, run.guid, &%{&1 | rotation: {:math.pi() / 2, 0.0, 0.0}})
      cast(run, 45_849, turret.entity.guid)

      # (longer than the dash, its hit and the power's cooldown)
      Process.sleep(2_000)
      assert health_of(run, turret), "the turret is destroyed by one hit"
      before - health_of(run, turret)
    end

    # A turret deflects a hit now and then, as any creature: a cast that took nothing is made again.
    shares =
      Enum.reduce_while(1..3, [], fn _, acc ->
        with(s <- share.(), do: {if(s > 0.0, do: :halt, else: :cont), [s | acc]})
      end)

    assert_in_delta hd(shares),
                    0.21,
                    0.03,
                    "the turret lost #{inspect(shares)} of its health, the last cast first"

    {x_now, _, _} = position(run)
    assert_in_delta x_now, x, 4.0

    # Away from it.
    left = health_of(run, turret)
    go(run, {x + 4.0, y, z})
    Instance.update_entity(run.key, run.guid, &%{&1 | rotation: {-:math.pi() / 2, 0.0, 0.0}})
    cast(run, 45_849, 0)
    until(fn -> elem(position(run), 0) > x + 15.0 end, 5_000, fn -> inspect(position(run)) end)
    assert_in_delta health_of(run, turret), left, 0.001
  end

  test "a turret grows again after it is destroyed, and the count begins again when the time runs out",
       %{run: run} do
    to_the_field(run)
    [turret | _] = await_units(run, @field, 49)
    %{entity: %{guid: first, creature_id: kind, position: at}} = turret
    kill(run, turret)
    until(fn -> objective(run, 1696).count == 1 end)

    grown =
      until(fn ->
        Enum.find(
          units(run, kind),
          &(&1.entity.guid != first and distance(&1.entity.position, at) < 1.0)
        )
      end)

    assert health_of(run, grown) == 1.0

    out_of_time(run, 1696)
    until(fn -> objective(run, 1696).count == 0 end)
    assert status(run, 1696) == :active
    until(fn -> Instance.get_creature(run.key, grown.entity.guid) == nil end)
    assert length(await_units(run, @field, 49)) == 49
    assert @powers in auras(run)
    assert errors(run) == []
  end

  test "who falls stands before the first platform again, and the platforms of the second level come and go",
       %{run: run} do
    to_the_jumps(run)

    # Every other one: never all four, never two neighbours away at once.
    await_units(run, @comes_and_goes)

    seen =
      for _ <- 1..60, into: MapSet.new() do
        Process.sleep(150)

        run
        |> units(@comes_and_goes)
        |> Enum.map(&round(elem(&1.entity.position, 1)))
        |> Enum.sort()
      end

    assert MapSet.size(seen) > 1
    refute [] in seen

    for there <- seen,
        {a, b} <- [{9, 10}, {10, 11}, {11, 13}],
        do: assert(a in there or b in there, "#{a} and #{b} are both away: #{inspect(there)}")

    for y <- [9, 10, 11, 13],
        do: assert(Enum.any?(seen, &(y not in &1)), "the platform at #{y} never goes")

    go(run, {-110.0, -30.0, 195.0})

    until(fn -> distance(position(run), {-88.0, 1.35, 168.0}) < 2.0 end, 5_000, fn ->
      "still at #{inspect(position(run))}"
    end)

    assert status(run, 1234) == :active
    assert errors(run) == []
  end

  test "the Gronyx: the ground breaks up under every player while Stone Eruption is cast, and that cast cannot be interrupted",
       %{run: run} do
    to_the_jumps(run)
    advance(run, 1234)
    await(run, 2303, :active)
    for p <- await_units(run, @predecessors, 6), do: kill(run, p)
    [boss] = await_units(run, @gronyx)
    go(run, boss)
    before = health(run)
    # (its swing, so that it fights)
    wear(run, boss, 0.95)

    eruptions = fn -> for {:spawn, 51_032, _, _} = s <- log(run), do: s end

    assert interrupt_armor(run, boss) == 2
    until(fn -> interrupt_armor(run, boss) == -1 end, 60_000)

    until(fn -> length(eruptions.()) >= 3 end, 60_000, fn -> inspect(Enum.take(log(run), -30)) end)

    until(fn -> interrupt_armor(run, boss) == 2 end)

    assert health(run) < before
    assert errors(run) == []
  end

  defp interrupt_armor(run, %{entity: %{guid: guid}}) do
    {armor, _} = Creatures.interrupt_armor(:sys.get_state(run.pid).zone_creatures, guid)
    armor
  end

  defp use_power(run, power, %{entity: %{guid: guid, position: {x, y, z}}}) do
    go(run, {x + 2.0, y, z})
    Instance.update_entity(run.key, run.guid, &%{&1 | rotation: {:math.pi() / 2, 0.0, 0.0}})

    cast(run, power, guid)
  end
end
