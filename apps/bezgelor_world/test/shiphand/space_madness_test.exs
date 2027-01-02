defmodule BezgelorWorld.Shiphand.SpaceMadnessTest do
  @moduledoc """
  Space Madness in a real zone instance (ScriptCase), every packet checked by the client oracle when it is available: the
  captain, the major, the airlock, the panicked workers, the lab, the hazmat suit, the four stages of madness (each ends with its
  boss, whose death brings the next stage in), the livestock, the air scrubbers' waves and the engineering computer.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.SpaceMadness

  @event 390

  # The floor of the station under each place, read from the client's map with tools/placement_check: the observation deck is
  # a walkway, and its marker's height (7.4) is right on the walkway alone.
  @floors %{
    datapads:
      {[45_993],
       [{-37.3, 4.89, 202.0}, {-75.3, 4.82, 192.0}, {-85.6, -0.05, 153.3}, {-57.6, -0.15, 129.3}, {-18.6, -2.91, 135.3}, {-21.3, 7.4, 167.0}]},
    panicked_workers:
      {[46_062, 46_063],
       [{-33.3, 7.55, 164.0}, {-37.3, 7.77, 173.0}, {-47.3, 5.0, 178.0}, {-46.3, 7.4, 168.0}, {-51.3, 7.4, 162.0}, {-52.3, 7.52, 159.0}, {-47.3, 7.4, 157.0}, {-37.3, 7.52, 157.0}]},
    helm_workers:
      {[45_903, 45_904],
       [{166.0, -2.88, 284.5}, {139.0, -2.71, 291.5}, {90.0, -2.62, 280.5}, {86.0, -3.51, 243.5}, {130.0, -2.71, 216.5}, {155.0, -2.69, 240.5}]}
  }

  defp zone, do: shiphand_zone(SpaceMadness, SpaceMadness.Event, @event)

  defp tick(zone, holdout), do: trigger(zone, "SpaceMadness", :on_timer, [{:holdout, holdout}, nil])

  # Plays a holdout to its end: for each wave, ticks until one of the wave's creatures stands (a wave of the theme drawn), kills them all.
  defp run_holdout(zone, holdout, waves) do
    for {ids, n} <- Enum.with_index(waves, 1) do
      assert eventually(
               fn ->
                 tick(zone, holdout)
                 Enum.any?(ids, &(alive_of(zone, &1) > 0))
               end,
               20_000
             ),
             "wave #{n} of #{holdout} did not come"

      kill_all(zone, ids)
    end

    # the last wave is counted on the next look
    assert eventually(fn -> tick(zone, holdout) && true end, 500)
  end

  # (GitHub #4500: a Datapad hung 7.5 m over the corridor)
  test "the Datapads and the workers stand on the station's floor" do
    spawns = BezgelorData.Instances.for_world(2149)["spawns"]

    for {what, {creatures, floors}} <- @floors do
      places = for %{"creature_id" => id, "position" => p} <- spawns, id in creatures, do: p
      assert length(places) == length(floors), "#{what}: #{length(places)}"

      for [x, y, z] <- places do
        {_, floor, _} = Enum.min_by(floors, fn {fx, _, fz} -> (fx - x) ** 2 + (fz - z) ** 2 end)
        assert_in_delta y, floor, 0.3, "#{what}: the one at #{x}, #{z} is #{Float.round(y - floor, 2)} m off its floor"
      end
    end
  end

  # A player walks up to each Datapad on the floor and reads it: "Access log files contained on crew Datapads" (1596).
  test "a player on the floor beside each Datapad reads it, and the sixth ends the objective" do
    zone =
      start_zone(
        world_id: 2149,
        instance_id: 896_000 + System.unique_integer([:positive]),
        instance: %{kind: :expedition, owner: {:solo, 1}},
        scripts: [{:map, :all, SpaceMadness, nil}, {:public_event, [@event], SpaceMadness.Event, nil}]
      )

    player = enter_sturdy(zone, connection(), position: wl(37_466), id: 7_701)
    assert eventually(fn -> event(zone, @event) end, 3_000)
    assert eventually(fn -> count_of(zone, 45_993) == 6 end, 10_000)
    {_, floors} = @floors.datapads

    for {{x, y, z}, n} <- Enum.with_index(floors, 1) do
      move(zone, player, {x + 1.0, y, z})
      assert [pad] = creatures_of(zone, 45_993, {x, y, z}, 1.5), "no Datapad on the floor at #{x}, #{z}"
      Process.sleep(200)
      Instance.activate_unit(zone, player, pad.entity.guid, :cast, n)
      assert eventually(fn -> objective(zone, @event, 1596).count == n end, 8_000), "Datapad #{n} did not count"
    end

    assert %{status: :succeeded} = objective(zone, @event, 1596)
  end

  test "from Captain Tero to the engineering computer: the stages follow one another; gold with every optional objective" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(37_466), id: 7_701)
    flush()

    assert eventually(fn -> event(zone, @event) end, 3_000)
    for id <- [1579, 1594, 1596, 4705], do: assert(%{status: :active} = objective(zone, @event, id))

    advance(zone, @event, 1579)
    advance(zone, @event, 1588)
    move(zone, player, wl(37_702))
    await_status(zone, @event, 1602, :succeeded)

    # The observation deck: the computer and the workers the nightmares attack (phase 1).
    await_status(zone, @event, 1589, :active)
    assert eventually(fn -> count_of(zone, 46_062) + count_of(zone, 46_063) == 8 end, 10_000)
    advance(zone, @event, 1589)
    kill_all(zone, [46_131, 46_721, 46_720])
    await_status(zone, @event, 1590, :succeeded)
    advance(zone, @event, 1596, 6)

    # The lab, the hazmat suit.
    move(zone, player, wl(37_621))
    await_status(zone, @event, 1591, :succeeded)
    advance(zone, @event, 1592)
    await_status(zone, @event, 1656, :active)
    advance(zone, @event, 1656)

    # The lab's four waves come one after the other, each counted when it is cleared; the last is Exact Change 3.0.
    await_status(zone, @event, 1662, :active)
    run_holdout(zone, "lab", [[46_131, 46_720], [46_721, 46_124], [46_723, 46_722], [46_483, 46_186]])
    await_status(zone, @event, 1662, :succeeded)

    # The livestock (phase 6), the helms for the workers (optional).
    await_status(zone, @event, 1593, :active)
    assert eventually(fn -> count_of(zone, 45_903) + count_of(zone, 45_904) == 6 end, 10_000)
    kill_all(zone, [45_724, 45_726, 45_727, 45_728, 45_729, 45_730])
    await_status(zone, @event, 1593, :succeeded)
    advance(zone, @event, 1594, 6)

    # The air scrubbers and their six waves of a theme (the boss in the sixth).
    await_status(zone, @event, 1595, :active)
    advance(zone, @event, 1595)
    await_status(zone, @event, 2115, :active)

    run_holdout(zone, "scrubbers", [
      [46_661, 46_714, 46_476, 46_621],
      [46_856, 46_858, 48_098, 48_099, 48_345, 48_346],
      [46_881, 46_882, 48_101, 48_102, 48_347, 48_348],
      [46_883, 46_884, 48_103, 48_104, 48_349, 48_350],
      [46_885, 46_887, 48_105, 48_106, 48_351, 48_352],
      [46_889, 48_107, 48_353]
    ])

    await_status(zone, @event, 2115, :succeeded)

    # The engineering computer ends the mission.
    advance(zone, @event, 1603)
    assert %{status: :success} = event(zone, @event)
    assert event(zone, @event).medals == %{7_701 => 3}
    assert_action(zone, {:match, :finish, :success})
    assert_packets_accepted()
  end
end
