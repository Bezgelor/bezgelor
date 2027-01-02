defmodule BezgelorWorld.Shiphand.FragmentZeroSkeechKillsTest do
  @moduledoc """
  They Came from Fragment Zero!: the optional objective "Eliminate Skeech" (4416, count 20, TargetGroup 12254 = the Space
  Skeech Brawler, Fighter, Berserker and Shaman, Creature2 67516 / 67518 / 67519 / 67520) counts the Skeech the group kills,
  through the normal kill path: the surface hordes and the Skeech of the Biomatics Chamber (reports 1249 and 1750: the kills
  did not count). On veteran the objective is "Kill Skeech" (4686, count 250) instead (report 1571).
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @skeech [67_516, 67_518, 67_519, 67_520]
  @veteran_skeech [69_629, 69_630, 69_631, 69_632]

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  defp veteran_zone,
    do:
      start_zone(
        scripts: [
          {:map, :all, FragmentZero, nil},
          {:public_event, [@event], FragmentZero.Event, nil}
        ],
        instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []}
      )

  defp alive_skeech(zone, ids \\ @skeech) do
    for id <- ids,
        c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state != :dead,
        do: c
  end

  # ServerPublicEventObjectiveUpdate starts with the objective id (15 bits).
  defp objective_update?(id, timeout) do
    receive do
      {:sent, :server_public_event_objective_update, data, _verdict} ->
        {:ok, got, _} =
          BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

        got == id or objective_update?(id, timeout)

      {:sent, _op, _data, _verdict} ->
        objective_update?(id, timeout)
    after
      timeout -> false
    end
  end

  defp start(zone \\ zone()) do
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert %{status: :active, count: 0} = objective(zone, @event, 4416)
    {zone, player}
  end

  test "each surface Skeech the group kills counts for Eliminate Skeech" do
    {zone, _player} = start()

    for _ <- 1..4, do: trigger(zone, "FragmentZero", :on_timer, [{:wave, "hordes"}, nil])
    assert eventually(fn -> length(alive_skeech(zone)) == 12 end, 5_000)

    flush()

    for n <- 1..12 do
      [c | _] = alive_skeech(zone)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)

      assert eventually(fn -> objective(zone, @event, 4416).count == n end, 5_000),
             "after #{n} kills: #{inspect(objective(zone, @event, 4416))}"
    end

    # and the group's tracker is told: an objective update of 4416 reaches the player
    assert objective_update?(4416, 5_000), "no ServerPublicEventObjectiveUpdate of 4416"
  end

  test "the Skeech of the Biomatics Chamber count too" do
    {zone, player} = start()

    # The run to the Biomatics Chamber, as in fragment_zero_test.
    move(zone, player, wl(48_709))
    await_status(zone, @event, 4422, :active)
    move(zone, player, wl(49_225))
    await_status(zone, @event, 4425, :active)
    assert eventually(fn -> count_of(zone, 67_999) + count_of(zone, 68_000) == 8 end, 10_000)
    kill_all(zone, [67_999, 68_000])
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, 67_526) == 1 end, 10_000)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded)
    kill_all(zone, [67_527, 67_528, 67_526])
    for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
    advance(zone, @event, 4424)
    await_status(zone, @event, 4424, :succeeded)
    move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded)
    await_status(zone, @event, 4429, :active)
    move(zone, player, wl(48_712))
    assert eventually(fn -> length(alive_skeech(zone)) >= 20 end, 10_000)

    before = objective(zone, @event, 4416).count

    for n <- 1..3 do
      [c | _] = alive_skeech(zone)
      damage(zone, c.entity.guid, player_guid(), 100_000_000)

      assert eventually(fn -> objective(zone, @event, 4416).count == before + n end, 5_000),
             "after #{n} kills: #{inspect(objective(zone, @event, 4416))}"
    end
  end

  # A retail veteran run (report 1571) shows "Kill Skeech" with a percent bar in place of "Eliminate Skeech": objective
  # 4686, count 250. Its TargetGroup 12567 names the race, no creatures, so the definition names the veteran Skeech.
  describe "on veteran" do
    test "the group is asked for 250 Skeech, not for 20" do
      {zone, _player} = start_veteran()

      assert %{status: :active, required: 250} = objective(zone, @event, 4686)
      assert %{status: :inactive} = objective(zone, @event, 4416)
      assert %{status: :active} = objective(zone, @event, 4690)
    end

    test "each veteran Skeech of the hordes counts" do
      {zone, _player} = start_veteran()

      for _ <- 1..2, do: wave(zone, "hordes")
      assert eventually(fn -> length(alive_skeech(zone, @veteran_skeech)) == 6 end, 5_000)
      assert alive_skeech(zone) == []

      for n <- 1..6 do
        [c | _] = alive_skeech(zone, @veteran_skeech)
        damage(zone, c.entity.guid, player_guid(), 100_000_000)

        assert eventually(fn -> objective(zone, @event, 4686).count == n end, 5_000),
               "after #{n} kills: #{inspect(objective(zone, @event, 4686))}"
      end

      assert script_errors(zone) == []
    end

    test "the surface fills up behind the Incubation Complex, the chamber after it, until the 250 are done" do
      {zone, player} = start_veteran()

      # Nothing more than the hordes before the first wing is done. (The waves' own timers run beside the ones fired here,
      # and the hordes bring three at a time, twelve at most: the counts leave room for them.)
      wave(zone, "veteran_surface")
      Process.sleep(300)
      assert surface(zone) < 12

      through_the_incubation_complex(zone, player)

      assert eventually(fn -> objective(zone, @event, 4686).count >= 8 end, 5_000),
             "the ambush's eight Skeech count too: #{inspect(objective(zone, @event, 4686))}"

      wave(zone, "veteran_surface")
      assert eventually(fn -> surface(zone) >= 12 end, 5_000)
      for _ <- 1..3, do: wave(zone, "veteran_surface")
      assert eventually(fn -> surface(zone) >= 48 end, 5_000)
      for _ <- 1..3, do: wave(zone, "veteran_surface")
      Process.sleep(300)
      assert surface(zone) <= 48 + 12, "the cap holds"

      # In the chamber the surface stops filling and the chamber begins.
      move(zone, player, wl(48_712))
      await_status(zone, @event, 4420, :active)
      move(zone, player, wl(48_732))
      await_status(zone, @event, 4420, :succeeded)
      kill_all(zone, @veteran_skeech)
      wave(zone, "veteran_surface")
      Process.sleep(300)
      assert surface(zone) < 12
      wave(zone, "veteran_chamber")
      assert eventually(fn -> chamber(zone) >= 10 end, 5_000)

      # Done: no more anywhere, the hordes of the start included.
      advance(zone, @event, 4686, 250)
      await_status(zone, @event, 4686, :succeeded)
      kill_all(zone, @veteran_skeech)
      assert eventually(fn -> alive_skeech(zone, @veteran_skeech) == [] end, 5_000)
      for id <- ["hordes", "veteran_surface", "veteran_chamber"], do: wave(zone, id)
      Process.sleep(300)
      assert alive_skeech(zone, @veteran_skeech) == []
      assert script_errors(zone) == []
    end
  end

  # What is left of the packs stands there when the group brings the captain back over the surface. A creature notices a
  # player within 12 m, and a pack stands on a ring of 4 m.
  test "no pack of the surface stands in sight of the captain's way" do
    config = BezgelorWorld.Scripts.Shiphand.config(3180)
    %{"sites" => [_ | _] = sites} = Enum.find(config["waves"], &(&1["id"] == "veteran_surface"))

    way =
      for p <- config["escort"]["path"] do
        case p do
          [x, _y, z] -> {x, z}
          id -> with {x, _y, z} <- wl(id), do: {x, z}
        end
      end

    for [x, _y, z] <- sites, {from, to} <- Enum.zip(way, tl(way)) do
      assert distance_to_leg({x, z}, from, to) > 30.0, "#{x}, #{z} is near the way"
    end
  end

  test "a normal run has the hordes only" do
    {zone, player} = start()
    assert %{status: :inactive} = objective(zone, @event, 4686)
    through_the_incubation_complex(zone, player, [67_999, 68_000], [67_527, 67_528, 67_526])
    wave(zone, "veteran_surface")
    Process.sleep(300)
    assert surface(zone, @skeech) < 12
    assert script_errors(zone) == []
  end

  # The surface lies above -800 m, the Biomatics Chamber below.
  defp surface(zone, ids \\ @veteran_skeech),
    do: Enum.count(alive_skeech(zone, ids), &(height(&1) > -800.0))

  defp chamber(zone), do: Enum.count(alive_skeech(zone, @veteran_skeech), &(height(&1) < -800.0))
  defp height(%{entity: %{position: {_x, y, _z}}}), do: y

  defp distance_to_leg({x, z}, {ax, az}, {bx, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    t = ((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz)
    t = t |> max(0.0) |> min(1.0)
    :math.sqrt((x - ax - t * dx) ** 2 + (z - az - t * dz) ** 2)
  end

  defp start_veteran do
    zone = veteran_zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_701)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)
    {zone, player}
  end

  defp wave(zone, id), do: trigger(zone, "FragmentZero", :on_timer, [{:wave, id}, nil])

  # From the ship to the way out of the first wing (4429 opens), as in fragment_zero_test.
  defp through_the_incubation_complex(
         zone,
         player,
         ambush \\ [69_681, 69_682],
         prototypes \\ [69_673, 69_674, 69_672]
       ) do
    move(zone, player, wl(48_709))
    await_status(zone, @event, 4422, :active)
    move(zone, player, wl(49_225))
    await_status(zone, @event, 4425, :active)

    assert eventually(
             fn -> Enum.sum(for id <- ambush, do: count_of(zone, id)) == 8 end,
             10_000
           )

    kill_all(zone, ambush)
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, List.last(prototypes)) == 1 end, 10_000)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded)
    kill_all(zone, prototypes)
    for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
    advance(zone, @event, 4424)
    await_status(zone, @event, 4424, :succeeded)
    move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded)
    await_status(zone, @event, 4429, :active)
  end
end
