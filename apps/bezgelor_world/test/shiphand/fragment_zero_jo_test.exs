defmodule BezgelorWorld.Shiphand.FragmentZeroJoTest do
  @moduledoc """
  They Came from Fragment Zero!: "Search inside the Incubation Complex for Crewmate Jo" (objective 4421) is done by being
  inside the Incubation Complex, so the three prototypes and Jo's corpse open while the group is still at the airlock.

  Reports 1361, 1430, 1609, 1749, 1766, 1798 (Jo's corpse cannot be used, until the player left and came back) and 1335,
  1536, 1720 (the prototypes' kills do not count; killed early they stay dead and the step is lost). The client tables:
  4421 (Script, "Search inside the Incubation Complex for $(creature=67966)") has WorldLocation2 48521, a 1 m marker in
  WorldZone 4625 "Incubation Complex", outside the airlock's outer door; the step before, 4426, is done at WorldLocation2
  48711 inside the airlock, 28 m further in. The definition made 4421 an `enter` objective of 48521 alone, so it opened
  after the group had passed its spot and stayed open while the group went in: the prototypes (4423, 4449, 4450) and Jo
  (4424) never opened, the kills counted for nothing, and Jo's activate spell 78314 (prerequisite 36790: objective 4424
  Active) was refused. Walking back out past 48521 opened them, with the prototypes already dead.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PublicEvents

  @event 680
  @incubation_complex 4625
  # Creature2 67966 "Crew Mate Jo": spell4IdActivate00 78314 behind prerequisiteIdActivateSpell00 36790
  # (type 118 PublicEventObjective, Equal: objective 4424 is 1 Active).
  @jo_activate_prerequisite 36_790

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)
  defp zone_state({world_id, instance_id}), do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp jo_usable?(zone, player),
    do: Prerequisite.met?(@jo_activate_prerequisite, PublicEvents.unit_view(zone_state(zone), player))

  # The run up to the airlock: the first search, the friendly Skeech, the ambush (advanced: not what is tested here).
  # `report_zone`: the client reports the Incubation Complex as it walks in (ClientZoneChange), as the real one does.
  defp to_the_airlock(report_zone \\ true) do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_711)
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)
    assert eventually(fn -> count_of(zone, 67_966) == 1 and count_of(zone, 67_526) == 1 end, 10_000)

    # The way in from the ambush: past the marker 48521, into the airlock.
    move(zone, player, wl(48_521))

    if report_zone do
      # Inside the wing the way to it (4426) is done, wherever the player stands in it.
      Instance.zone_entered(zone, player, @incubation_complex)
    else
      Process.sleep(1_200)
      assert %{status: :inactive} = objective(zone, @event, 4421)
      move(zone, player, wl(48_711))
    end

    await_status(zone, @event, 4426, :succeeded)
    {zone, player}
  end

  describe "reports 1361, 1430, 1609, 1749, 1766, 1798, 1335, 1536, 1720: the search inside the Incubation Complex" do
    test "is done while the group is inside: the prototypes and Jo's corpse open before the group reaches them" do
      {zone, player} = to_the_airlock()

      # On through the inner door toward the prototypes, never back past 48521.
      move(zone, player, {9_640.0, -767.6, -6_100.0})
      await_status(zone, @event, 4421, :succeeded, 5_000)

      for id <- [4423, 4449, 4450, 4424],
          do: assert(%{status: :active} = objective(zone, @event, id))

      # Jo's corpse can be used (its activate prerequisite reads 4424 Active), and the prototypes' kills count.
      assert jo_usable?(zone, player)
      kill_all(zone, [67_526, 67_527, 67_528])
      for id <- [4423, 4449, 4450], do: await_status(zone, @event, id, :succeeded)
    end

    test "control: before the step opens, being inside does nothing" do
      zone = zone()
      player = enter_sturdy(zone, connection(), position: wl(48_725), id: 7_712)
      flush()
      assert eventually(fn -> event(zone, @event) end, 3_000)

      # Inside the Incubation Complex while the ambush is still ahead: 4421 is not active, nothing counts.
      Instance.zone_entered(zone, player, @incubation_complex)
      move(zone, player, wl(48_521))
      Process.sleep(1_200)
      assert %{status: :inactive} = objective(zone, @event, 4421)
      refute jo_usable?(zone, player)
    end

    test "control: for a client that reports no zone, the marker 48521 still does the step, and only it" do
      {zone, player} = to_the_airlock(false)
      move(zone, player, {9_640.0, -767.6, -6_100.0})
      Process.sleep(1_500)
      assert %{status: :active} = objective(zone, @event, 4421)
      refute jo_usable?(zone, player)
      move(zone, player, wl(48_521))
      await_status(zone, @event, 4421, :succeeded, 5_000)
      assert jo_usable?(zone, player)
    end

    test "control: only the wings' own steps and the two ways to a wing are done by their zones" do
      d = BezgelorWorld.PublicEvent.Definitions.get(@event)

      assert d.enter_zones == %{
               4426 => @incubation_complex,
               4421 => @incubation_complex,
               4429 => 4622,
               4420 => 4622,
               4430 => 4623,
               4443 => 4623
             }

      assert Enum.sort(d.enter) == [4397, 4420, 4421, 4430, 4443, 4447]
    end
  end
end
