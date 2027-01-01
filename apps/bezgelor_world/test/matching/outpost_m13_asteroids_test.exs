defmodule BezgelorWorld.Matching.OutpostM13AsteroidsTest do
  @moduledoc """
  Outpost M-13's surface in a real zone instance (ScriptCase): once the Exit Panel
  has set the group down (262 succeeded), asteroids fall at random on the
  surface (Creature2 30936 casts Spell4 34578), none while the group is in the mine
  (`BezgelorWorld.Scripts.OutpostM13Asteroids`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.{OutpostM13, OutpostM13Asteroids}

  @hazard 30_936
  @strike 34_578

  defp m13_zone(difficulty \\ 0),
    do:
      start_zone(
        instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []},
        scripts: [
          {:map, :all, OutpostM13, nil},
          {:map, :all, OutpostM13Asteroids, nil},
          {:public_event, [108], OutpostM13.Event, nil}
        ]
      )

  defp fire(zone, hook, args, module \\ OutpostM13Asteroids) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == module))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  test "after the Exit Panel an asteroid strikes at random on the surface" do
    zone = m13_zone()
    arrival = OutpostM13.Event.outpost_arrival().position
    _player = enter(zone, connection(), position: arrival, id: 7_801, health: 100_000_000)

    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1])

    assert_action(zone, {:spawn, @hazard, _, _}, 8_000)
    {ax, _, az} = at = Enum.find_value(actions(zone), fn {_, {:spawn, @hazard, at, _}} -> at; _ -> nil end)
    {{x0, x1}, {z0, z1}} = OutpostM13Asteroids.area()
    assert ax >= x0 and ax <= x1 and az >= z0 and az <= z1
    refute OutpostM13Asteroids.in_hall?(at)
    assert_action(zone, {:cast, _, @strike, :self}, 2_000)
  end

  test "the asteroids are level 14, in a veteran run level 50 (issue #2956)" do
    for {difficulty, level} <- [{0, 14}, {1, 50}] do
      zone = m13_zone(difficulty)
      arrival = OutpostM13.Event.outpost_arrival().position

      _player =
        enter(zone, connection(), position: arrival, id: 7_810 + difficulty, health: 100_000_000)

      :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1])
      assert_action(zone, {:spawn, @hazard, _, %{level: ^level}}, 8_000)
    end
  end

  test "once on the surface, a player who comes into the map wears the helmet in the low gravity" do
    zone = m13_zone()
    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1], OutpostM13)

    # (the teleport down takes a player out of the map and back in: they arrive here)
    _ = enter(zone, connection(), position: OutpostM13.Event.outpost_arrival().position, id: 7_804, health: 100_000_000)
    player = player_guid(7_804)
    assert_action(zone, {:apply_aura, ^player, 34_077}, 3_000)
    assert_action(zone, {:apply_aura, ^player, 30_398}, 3_000)
  end

  test "before the surface a player who comes in gets neither" do
    zone = m13_zone()
    _ = enter(zone, connection(), position: {9687.39, -928.88, 5036.08}, id: 7_805, health: 100_000_000)
    player = player_guid(7_805)
    Process.sleep(300)
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, s}} when s in [34_077, 30_398], &1))
  end

  test "a broken Hive Pod lets out a Rescued Miner where it stood" do
    zone = m13_zone()
    at = {-364.0, -540.0, 383.0}
    _player = enter(zone, connection(), position: at, id: 7_803, health: 100_000_000)
    pod = %{type: :creature, creature_id: 23_514, guid: 900_002, position: at}

    :ok = fire(zone, :on_unit_death, [pod, nil], OutpostM13)
    assert eventually(fn -> length(creatures_of(zone, 23_571, at, 1.0)) == 1 end, 5_000)
    # then jogs out of the mine (retail): off towards the mine's mouth, and is gone after
    assert_action(zone, {:move_to, {:spawned, {:rescued_miner, 900_002}}, _, 8.0}, 3_000)
  end

  test "by each of the hall's seven dead miners a group of three or four of the hive's young" do
    groups = OutpostM13.Event.hall_groups(false)
    near = fn {x, _, z} -> Enum.min_by(OutpostM13.Event.hall_dead_miners(), fn {mx, _, mz} -> (mx - x) ** 2 + (mz - z) ** 2 end) end
    by_miner = Enum.group_by(groups, fn {:spawn, _, at, _} -> near.(at) end, fn {:spawn, cid, _, _} -> cid end)

    assert map_size(by_miner) == 7
    for {_miner, cids} <- by_miner do
      larvals = Enum.count(cids, &(&1 == 29_612))
      embryos = Enum.count(cids, &(&1 == 29_703))
      assert {larvals, embryos} in [{3, 0}, {2, 2}, {1, 3}, {0, 4}]
    end

    # veteran rows on veteran
    assert Enum.all?(OutpostM13.Event.hall_groups(true), fn {:spawn, cid, _, _} -> cid in [69_084, 69_085] end)
  end

  test "a searched dead miner wakes one to three Infector Embryos, once" do
    zone = m13_zone()
    at = {-230.0, -503.0, 121.0}
    _player = enter(zone, connection(), position: at, id: 7_802, health: 100_000_000)
    player = %{guid: player_guid(7_802)}
    embryos = fn -> length(creatures_of(zone, 29_703, at, 50.0)) end
    miner = %{creature_id: 29_512, guid: 900_001, position: at}

    :ok = fire(zone, :on_activate, [player, miner, :activate], OutpostM13)
    assert eventually(fn -> embryos.() in 1..3 end, 5_000)
    woken = embryos.()

    # The same miner searched again wakes nothing more.
    :ok = fire(zone, :on_activate, [player, miner, :activate], OutpostM13)
    Process.sleep(200)
    assert embryos.() == woken
  end

  test "the mine is spared" do
    refute OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-351.0, -540.0, 431.0}})
    assert OutpostM13Asteroids.on_surface?(%{alive?: true, position: {-121.55, -520.33, -158.35}})
    refute OutpostM13Asteroids.on_surface?(%{alive?: false, position: {-121.55, -520.33, -158.35}})
  end

  test "no asteroid strikes in the outpost hall" do
    # Krause's spot and the barracks gate lie in the hall; the arrival and the field outside do not.
    assert OutpostM13Asteroids.in_hall?({-240.64, -497.86, 17.35})
    assert OutpostM13Asteroids.in_hall?({-332.26, -503.97, 156.84})
    refute OutpostM13Asteroids.in_hall?({-121.55, -520.33, -158.35})
    refute OutpostM13Asteroids.in_hall?({-139.0, -498.0, -78.0})

    # wherever they fall, they fall outside the hall, and not all in one place
    points = for _ <- 1..200, at = OutpostM13Asteroids.strike_point(), at != nil, do: at
    assert length(points) > 150
    refute Enum.any?(points, &OutpostM13Asteroids.in_hall?/1)
    assert length(Enum.uniq_by(points, fn {x, _, z} -> {round(x / 50), round(z / 50)} end)) > 10
  end

  test "a player in the mine draws no asteroid" do
    zone = m13_zone()
    _player = enter(zone, connection(), position: {-350.0, -540.0, 380.0}, id: 7_806, health: 100_000_000)

    :ok = fire(zone, :on_public_event_objective, [108, 262, :succeeded, 1])
    Process.sleep(5_000)
    refute Enum.any?(actions(zone), &match?({_, {:spawn, @hazard, _, _}}, &1))
  end
end
