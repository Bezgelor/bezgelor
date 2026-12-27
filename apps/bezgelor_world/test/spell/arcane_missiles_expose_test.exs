defmodule BezgelorWorld.Spell.ArcaneMissilesExposeTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorWorld.Zone.{Duels, Instance}

  @arcane_missiles 27_736
  @expose 58_631
  @pos {1_000.0, 10.0, 1_000.0}

  test "Arcane Missiles exposes its target to Magic damage alone until the aura expires" do
    {{world, instance} = zone, _} = start_zone()
    caster = enter_player(zone, 1, class: 7, level: 24, position: @pos, health: 10_000)
    target = enter_player(zone, 2, level: 24, position: ahead(@pos, 0.0, 5.0), health: 10_000)

    Instance.set_target(zone, caster, target)
    Instance.duel(zone, caster, :initiate)
    assert_receive {:sent, 2, :server_duel_challenge, _}, 2_000
    Instance.duel(zone, target, :accept)
    assert_receive {:sent, 1, :server_duel_countdown, _}, 2_000
    duel = Duels.duel_of(zone_state(zone).duels, caster)
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    send(pid, {:duel_timer, duel.id, :countdown})
    assert_receive {:sent, 1, :server_duel_start, _}, 2_000

    [physical, tech, {magic_health, magic_shield}] = baseline = hits(zone, caster, target)
    assert magic_health > 0 and magic_shield > 0

    started = System.monotonic_time(:millisecond)
    cast(zone, caster, @arcane_missiles, target)

    aura =
      eventually(fn ->
        state = zone_state(zone)
        caster_state = state.player_info[caster].caster

        # Wait for the final application before expiring it: the third missile leaves after 1.5 s, and its debuff
        # comes as it lands, after the cast itself is over.
        if caster_state.pending == %{} do
          auras = Map.get(state.player_info[target], :auras, %{})

          Enum.find(
            Map.values(auras),
            &(&1.spell4_id == @expose and &1.caster_guid == caster and &1.applied_at >= started + 1_500)
          )
        end
      end)

    assert aura.expires_at - aura.applied_at == 8_000
    assert %{property: 161} = aura.modifier

    damage = round((magic_health + magic_shield) * 1.10)
    expected_shield = div(damage, 2)
    magic = {damage - expected_shield, expected_shield}
    assert hits(zone, caster, target) == [physical, tech, magic]

    expire_spell_auras(zone, target, @expose)
    assert hits(zone, caster, target) == baseline
  end

  defp hits(zone, caster, target) do
    for school <- [1, 2, 3] do
      set_test_shield(zone, target)
      fixed_hit(zone, caster, target, school)
    end
  end
end
