defmodule BezgelorWorld.Combat.RestrictorFieldZoneTest do
  @moduledoc """
  GitHub #2911 (M21), in a real zone instance: the Medic's Restrictor blinks 12 m backward and the field it leaves
  snares the foe it was used on. The rows and the timing are in `BezgelorWorld.Spell.RestrictorFieldTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @restrictor 38_279
  @field 38_287
  @snare 77_118
  @pos {1000.0, 10.0, 1000.0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp snared?(zone, guid),
    do:
      Enum.any?(
        Map.values(Map.get(creature(zone, guid), :auras) || %{}),
        &(&1.spell4_id == @snare)
      )

  defp field_units(zone) do
    for {guid, %{spawn_def: %{field_unit: owner}}} <- zone_state(zone).zone_creatures.creatures,
        owner != nil,
        do: guid
  end

  test "the Medic blinks away from the foe, the field snares it, and the field goes", %{
    zone: zone,
    world_id: world_id
  } do
    id = 5_000_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 50_000_000)
    # A foe too, where the Medic lands: behind, and out of the field.
    behind = spawn_creature(world_id, ahead(@pos, 0.0, -14.0), level: 50, health: 50_000_000)

    cast(zone, medic, {:spell4, @restrictor}, medic, 1)
    eventually(fn -> player(zone, medic).position != @pos end, 2_000, "the Medic did not blink")

    {x, _, z} = player(zone, medic).position
    {to_x, _, to_z} = ahead(@pos, 0.0, -12.0)
    assert_in_delta x, to_x, 0.01
    assert_in_delta z, to_z, 0.01

    eventually(fn -> snared?(zone, foe) end, 2_000, "the field did not snare the foe")
    refute snared?(zone, behind)
    assert [_field] = field_units(zone)

    eventually(fn -> field_units(zone) == [] end, 6_000, "the field unit stayed")
    refute snared?(zone, behind)
    assert zone_state(zone).player_info[medic].caster.pending == %{}
  end

  test "a stun on the Medic does not take the field away", %{zone: zone, world_id: world_id} do
    id = 5_000_000 + System.unique_integer([:positive])
    medic = enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)
    stunner = spawn_creature(world_id, ahead(@pos, 0.0, -14.0), level: 50, health: 50_000_000)

    cast(zone, medic, {:spell4, @restrictor}, medic, 1)
    eventually(fn -> player(zone, medic).position != @pos end, 2_000, "the Medic did not blink")
    eventually(fn -> field_down?(zone, medic) end, 2_000, "the field did not go off")

    stun = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: 3_941,
      type: 4,
      cc_state: 0,
      caster_guid: stunner,
      duration: 1_000,
      persistence: []
    }

    pid = GenServer.whereis(Instance.via_tuple(world_id, 1))
    send(pid, {:creature_spell_impact, stunner, medic, [{:apply_aura, medic, stun}], nil})

    auras = Map.values(zone_state(zone).player_info[medic].auras)
    assert Enum.any?(auras, &(&1.spell4_id == 3_941)), "the stun did not land"
    assert field_down?(zone, medic)
    assert [_field] = field_units(zone)

    # A foe that comes into it after the stun is still snared.
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 50_000_000)
    eventually(fn -> snared?(zone, foe) end, 2_000, "the field did not snare after the stun")
  end

  defp field_down?(zone, medic) do
    zone_state(zone).player_info[medic].caster.pending
    |> Map.values()
    |> Enum.any?(&(&1.spell4.id == @field and Map.get(&1, :went) == true))
  end
end
