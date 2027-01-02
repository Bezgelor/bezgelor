defmodule BezgelorWorld.Zone.FalkrinDamJumpZoneTest do
  @moduledoc """
  The hoverboard ramp at Falkrin Dam (Creature2 71910, quest 10116; GitHub #2431) did nothing. It throws its rider to its
  own target on top of the dam (71911): the rider casts 82857 at it, whose ForcedMove row (kind 9) the client flies to the
  cast's primary target. What is checked is what the client is told. Data: `speed_pads.json`; docs/design/designed-values.md,
  "Speed pads".
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @ramp 71_910
  @target 71_911
  @ramp_at {-4472.2, -944.0, -1427.8}
  @jump 82_857
  # How long an event may take on a loaded machine; the test goes on as soon as it comes.
  @wait 20_000

  test "the jump throws a rider to its target, and not a player on foot" do
    zone = start_zone(world_id: 22, instance_id: 870_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: 77_000 + System.unique_integer([:positive]),
        position: @ramp_at,
        character: [level: 50],
        health: 1_000_000
      )

    assert [%{entity: %{position: {x, y, z}}}] = creatures_of(zone, @ramp, @ramp_at, 20.0)
    assert [target] = creatures_of(zone, @target, @ramp_at, 400.0)

    step(zone, guid, {x - 12.0, y, z}, {x - 1.0, y, z})
    refute @jump in starts(500)

    ride(zone, guid)
    step(zone, guid, {x - 12.0, y, z}, {x - 1.0, y, z})
    start = @jump |> await_spell_start(@wait) |> SpellPacketDecode.start()
    assert start.caster_id == guid
    assert start.primary_target_id == target.entity.guid

    row = move_row().id
    go = await_go(start.server_unique_id)

    assert Enum.any?(
             go.targets,
             &(&1.unit_id == guid and Enum.any?(&1.effects, fn e -> e.spell4_effect_id == row end))
           ),
           "the jump went off without its move for the rider"
  end

  test "the rider's client flies the jump: the server moves nothing, and the landing is a thrown player's" do
    row = move_row()
    assert %{dataBits00: 9, dataBits03: 3_000} = row
    rider = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, type: :player}
    aim = %{guid: 9, position: {0.0, 148.0, -83.0}, rotation: {0.0, 0.0, 0.0}, type: :creature}
    flown = %{unit: rider, flags: 1, effects: []}
    aimed = %{unit: aim, flags: 2, effects: []}

    assert {[%{effects: [%{entry: ^row}]}, _] = targets, [], []} =
             SupportEffects.apply(
               3,
               row,
               1,
               flown,
               0,
               %{id: @jump},
               rider,
               [],
               {[flown, aimed], [], []}
             )

    assert SupportEffects.thrown(targets, rider) == [{:thrown, 7, 0, 3_000}]
    # Not a second jump before the flight is over.
    assert SpeedPads.cooldown(@jump) >= 3_000
  end

  defp move_row, do: Enum.find(Store.get_spell4_effects(@jump), &(&1.effectType == 3))

  # Put down at `from`, then a move to `to`.
  defp step(zone, guid, from, to) do
    Instance.player_relocated(zone, guid, from, nil)
    _ = Instance.info(zone)
    collect_packets(200)
    Instance.player_moved(zone, guid, to, nil)
  end

  defp await_go(cast_id) do
    go = :server_spell_go |> await_packet(@wait) |> SpellPacketDecode.go()
    if go.server_unique_id == cast_id, do: go, else: await_go(cast_id)
  end

  # The spells whose casts start within `ms`.
  defp starts(ms) do
    for {:server_spell_start, data} <- collect_packets_for(ms),
        do: SpellPacketDecode.start(data).spell4_id
  end

  defp ride({world, instance}, guid) do
    mount = %{
      guid: 1_000_073,
      owner: guid,
      spell4_id: 28_223,
      creature_id: 8_725,
      vehicle_id: 411,
      item_display_id: 0,
      display_info: 0,
      position: @ramp_at,
      rotation: {0.0, 0.0, 0.0},
      faction: 167
    }

    :sys.replace_state(
      Instance.via_tuple(world, instance),
      &put_in(&1.player_info[guid].mount, mount)
    )
  end
end
