defmodule BezgelorWorld.Shiphand.DeepSpaceGunsTest do
  @moduledoc """
  The Ikthian guns of Deep Space Exploration (objective 4687, five shots at the Steelfin): eight lie in
  the Steel Serpent's hall. Using one (Creature2 69770, activate spell 78967) shows a bar with one button, the gun's shot
  (78959), and takes the gun from the floor; the shot takes the bar away. A shot that hits one of the Steelfin counts.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.DeepSpaceExploration
  alias BezgelorWorld.Zone.Instance

  @event 447
  @forces 1846
  @guns 4687
  @weapon 69_770
  @held 78_967
  # Exoraiders, Trespassers and Xenonauts (six of them), and every other creature of the hall
  @targets [48_713, 48_714, 48_738]
  @others [48_702, 48_705, 48_706, 48_740, 48_742, 48_762, 49_406]
  @parasite 48_750

  # In the hall, the Steelfin forces the step of the tracker.
  defp hall do
    zone =
      start_zone(
        scripts: [
          {:map, :all, DeepSpaceExploration, nil},
          {:public_event, [@event], DeepSpaceExploration.Event, nil},
          {:spell, [78_959], DeepSpaceExploration.IkthianGun, nil}
        ]
      )

    player = enter_sturdy(zone, connection(), position: wl(38_906), character: [level: 50])
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for {step, n} <- [{1843, 1}, {1844, 1}, {1851, 8}, {2000, 1}, {1965, 1}, {1845, 4}] do
      await_status(zone, @event, step, :active)
      advance(zone, @event, step, n)
    end

    await_status(zone, @event, @forces, :active)
    {zone, player}
  end

  defp all(zone, creature), do: creatures_of(zone, creature, {0.0, 0.0, 0.0}, 100_000.0)

  defp holds?(zone, player),
    do:
      Enum.any?(
        (Instance.spell_state(zone, player) || %{})[:auras] || [],
        &(&1.spell4_id == @held)
      )

  defp stand(zone, player, at) do
    move(zone, player, at)

    assert eventually(
             fn -> match?({:ok, %{position: ^at}}, Instance.get_entity(zone, player)) end,
             3_000
           )
  end

  # A player who is hit may have to try again: until `done?` says so, three times at the most.
  defp try_until(done?, action, tries \\ 3) do
    action.()

    cond do
      eventually(done?, 5_000) -> true
      tries > 1 -> try_until(done?, action, tries - 1)
      true -> false
    end
  end

  defp pick_up(zone, player) do
    [gun | _] = all(zone, @weapon)
    stand(zone, player, gun.entity.position)

    assert try_until(fn -> holds?(zone, player) end, fn ->
             Instance.activate_unit(zone, player, gun.entity.guid, :cast, 1)
           end),
           "the gun (78967) is not in hand"

    gun.entity.guid
  end

  # One shot from 8 m at a living creature of the ids; the gun is gone after it.
  defp shoot(zone, player, ids) do
    assert try_until(fn -> not holds?(zone, player) end, fn ->
             [target | _] = for id <- ids, c <- all(zone, id), c.ai.state != :dead, do: c
             {x, y, z} = target.entity.position
             stand(zone, player, {x + 8.0, y, z})

             button = %{
               set: 7,
               index: 0,
               target: target.entity.guid,
               position: nil,
               client_cast_id: 2
             }

             assert Instance.bar_button(zone, player, button) == :cast
           end),
           "the gun is still in hand after its shot"
  end

  test "a gun from the hall's floor has one shot, and one that hits a Steelfin counts" do
    {zone, player} = hall()
    await_status(zone, @event, @guns, :active)
    assert eventually(fn -> count_of(zone, @weapon) == 8 end, 5_000)
    # (six of the Steelfin are left to shoot at, so that the whole hall does not stun the shooter)
    kill_all(zone, @others)

    gun = pick_up(zone, player)

    assert eventually(fn -> gun not in Enum.map(all(zone, @weapon), & &1.entity.guid) end, 3_000),
           "the gun still lies on the floor"

    assert objective(zone, @event, @guns).count == 0
    shoot(zone, player, @targets)
    assert eventually(fn -> objective(zone, @event, @guns).count == 1 end, 3_000)

    assert Instance.bar_button(zone, player, %{
             set: 7,
             index: 0,
             target: 0,
             position: nil,
             client_cast_id: 3
           }) == :none

    # The other four of the five.
    for n <- 2..5 do
      pick_up(zone, player)
      shoot(zone, player, @targets)
      assert eventually(fn -> objective(zone, @event, @guns).count == n end, 3_000)
    end

    await_status(zone, @event, @guns, :succeeded)
    assert count_of(zone, @weapon) == 3
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "a shot at anything but the Steelfin counts nothing" do
    {zone, player} = hall()
    await_status(zone, @event, @guns, :active)
    assert eventually(fn -> count_of(zone, @weapon) == 8 end, 5_000)
    kill_all(zone, @targets ++ @others)

    pick_up(zone, player)
    shoot(zone, player, [@parasite])
    # (the count comes with the shot, before its bar goes)
    assert %{status: :active, count: 0} = objective(zone, @event, @guns)
    assert script_errors(zone) == []
  end
end
