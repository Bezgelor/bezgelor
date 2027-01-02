defmodule BezgelorWorld.Shiphand.FragmentZeroUseTest do
  @moduledoc """
  They Came from Fragment Zero!: the steps the player does by using a unit, done as the client does them rather than through
  the GM interface (the run in `fragment_zero_test.exs` advances them).

    * 4424 "Search Crewmate Jo's corpse inside the Incubation Complex" (TargetGroup 12274 = Creature2 67966): the corpse's
      activate spell 78314, behind prerequisite 36790 (objective 4424 Active).
    * 4635 "Deactivate all of the Facility Defense Control Panels inside the Biomatics Chamber" (ActivateTargetGroupChecklist,
      count 3, TargetGroup 12461 = Creature2 68856): each panel's activate spell 1817 (2 s, activateSpellMaxRange 5.0).
    * 4445 "Locate Captain Hugo inside the Life-Overseer's Creche" (TargetGroup 12267 = Creature2 67961): Hugo's activate
      spell 1817 (3 s, activateSpellMaxRange 1.0); he is shown while 4445 has not succeeded (prerequisite 36463).
    * 4641 "See if Captain Hugo has a way out of this mess!" (TalkTo, TargetGroup 12471 = Creature2 68886) and 4642 "Speak
      with Captain Hugo before leaving Fragment Zero" (TalkTo, TargetGroup 12458 = Creature2 68854): ClientEntityInteract.

  Reports 976, 1401 and 1775: the dead crew cannot be used, the defences cannot be turned off and Captain Hugo is not there.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.FragmentZero

  @event 680
  @jo 67_966
  @panel 68_856
  @locate_hugo 67_961
  @aura_hugo 68_886
  @end_hugo 68_854

  defp zone, do: shiphand_zone(FragmentZero, FragmentZero.Event, @event)

  defp unit(zone, creature_id) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    unit
  end

  # Is the player under a Disable (crowd-control state 12)?
  defp disabled?({world_id, instance} = _zone, player) do
    state = GenServer.call(Instance.via_tuple(world_id, instance), :get_state, 10_000)
    info = state.player_info[player] || %{}

    12 in BezgelorWorld.Spell.Auras.cc_states(
      Map.get(info, :auras, %{}),
      System.monotonic_time(:millisecond)
    )
  end

  defp use_unit(zone, player, unit) do
    move(zone, player, unit.entity.position)
    Process.sleep(200)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast, 1)
  end

  # The run up to the Biomatics Chamber (4417 and 4432 open); the earlier steps advanced (not what is tested here).
  defp to_the_biomatics_chamber do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 6])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    move(zone, player, wl(48_521))
    await_status(zone, @event, 4421, :succeeded)
    for id <- [4423, 4449, 4450, 4424], do: advance(zone, @event, id)
    await_status(zone, @event, 4427, :active)
    move(zone, player, wl(48_717))
    await_status(zone, @event, 4427, :succeeded)
    await_status(zone, @event, 4429, :active)
    assert eventually(fn -> count_of(zone, @panel) == 3 end, 10_000)
    move(zone, player, wl(48_712))
    await_status(zone, @event, 4420, :active)
    move(zone, player, wl(48_732))
    await_status(zone, @event, 4417, :active)
    {zone, player}
  end

  test "Crewmate Jo's corpse is searched by using it, once the group is inside the Incubation Complex (4424)" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(48_725), character: [level: 6])
    flush()
    assert eventually(fn -> event(zone, @event) end, 3_000)

    for id <- [4397, 4422, 4425], do: advance(zone, @event, id, 8)
    await_status(zone, @event, 4426, :active)

    assert eventually(fn -> count_of(zone, @jo) == 1 end, 10_000),
           "Crewmate Jo is not in the Incubation Complex"

    move(zone, player, wl(48_521))
    Instance.zone_entered(zone, player, 4625)
    move(zone, player, wl(48_711))
    await_status(zone, @event, 4426, :succeeded)
    await_status(zone, @event, 4421, :succeeded, 5_000)
    await_status(zone, @event, 4424, :active)

    # Entering the Incubation Complex springs the Skeech ambush: the group is stunned for 6 s (Spell4 76786 "Ambush Stun",
    # a Disable), and a cast pressed meanwhile is refused (CastResult 0xD4). Use the corpse once the stun is over.
    assert eventually(fn -> not disabled?(zone, player) end, 10_000),
           "the ambush stun did not end"

    use_unit(zone, player, unit(zone, @jo))
    await_status(zone, @event, 4424, :succeeded, 6_000)
  end

  test "the three defence panels are turned off by using them (4635)" do
    {zone, player} = to_the_biomatics_chamber()
    assert %{status: :active, count: 0} = objective(zone, @event, 4635)

    panels = creatures_of(zone, @panel, {0.0, 0.0, 0.0}, 100_000.0)
    assert length(panels) == 3

    for panel <- panels do
      use_unit(zone, player, panel)
      Process.sleep(2_600)
    end

    await_status(zone, @event, 4635, :succeeded, 5_000)
  end

  test "a defence panel counts once for the group, whoever uses it again (4635)" do
    {zone, player} = to_the_biomatics_chamber()
    [first, second | _] = panels = creatures_of(zone, @panel, {0.0, 0.0, 0.0}, 100_000.0)
    # Each panel is its own entry of the checklist: with none, the client is asked about no panel (255) and every use counts.
    assert panels |> Enum.map(& &1.spawn_def.quest_checklist_idx) |> Enum.sort() == [0, 1, 2]

    friend = enter_sturdy(zone, connection(), position: first.entity.position, id: 7_741, character: [level: 6])

    use_unit(zone, player, first)
    assert eventually(fn -> match?(%{count: 1}, objective(zone, @event, 4635)) end, 5_000)

    use_unit(zone, friend, first)
    Process.sleep(2_600)
    assert %{status: :active, count: 1} = objective(zone, @event, 4635)

    use_unit(zone, friend, second)
    assert eventually(fn -> match?(%{count: 2}, objective(zone, @event, 4635)) end, 5_000)
  end

  test "Captain Hugo is found, talked to and taken back to the ship by using him (4445, 4641, 4642)" do
    {zone, player} = to_the_biomatics_chamber()
    for id <- [4417, 4432], do: advance(zone, @event, id)
    move(zone, player, wl(48_657))
    await_status(zone, @event, 4418, :succeeded)

    await_status(zone, @event, 4430, :active)

    assert eventually(fn -> count_of(zone, @locate_hugo) == 1 end, 10_000),
           "Captain Hugo is not in the Creche"

    move(zone, player, wl(48_713))
    await_status(zone, @event, 4430, :succeeded)
    move(zone, player, wl(48_680))
    await_status(zone, @event, 4443, :succeeded)
    kill_all(zone, [67_522])
    await_status(zone, @event, 4444, :succeeded)
    await_status(zone, @event, 4445, :active)

    flush()
    use_unit(zone, player, unit(zone, @locate_hugo))
    await_status(zone, @event, 4445, :succeeded, 6_000)

    move(zone, player, wl(48_682))
    await_status(zone, @event, 4446, :succeeded)
    await_status(zone, @event, 4641, :active)

    assert eventually(fn -> count_of(zone, @aura_hugo) == 1 end, 10_000),
           "Captain Hugo (his way out) is not there"

    hugo = unit(zone, @aura_hugo)
    move(zone, player, hugo.entity.position)
    Instance.entity_interact(zone, player, hugo.entity.guid)
    await_status(zone, @event, 4641, :succeeded, 5_000)

    await_status(zone, @event, 4447, :active)

    assert eventually(fn -> count_of(zone, @end_hugo) == 1 end, 10_000),
           "Captain Hugo is not at the ship"

    move(zone, player, wl(48_683))
    await_status(zone, @event, 4447, :succeeded)
    await_status(zone, @event, 4642, :active)
    hugo = unit(zone, @end_hugo)
    move(zone, player, hugo.entity.position)
    Instance.entity_interact(zone, player, hugo.entity.guid)
    await_status(zone, @event, 4642, :succeeded, 5_000)
  end
end
