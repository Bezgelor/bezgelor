defmodule BezgelorWorld.Spell.EngineerDefensiveEffectsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Zone.Instance

  @player_id 47_411
  @personal_defense_unit 28_614
  @pdu_mitigation 44_521
  @pdu_absorb 49_506
  @provoke_active 47_881
  @provoke_mitigation 51_513
  @provoke_passive 41_504

  setup do
    Persistence.reset(@player_id)
    on_exit(fn -> Persistence.reset(@player_id) end)
    :ok
  end

  test "Personal Defense Unit reduces landed damage of all three schools until it expires" do
    {zone, _} = start_zone()
    engineer = enter_player(zone, @player_id, class: 2, level: 10)
    attacker = passive_attacker(zone)
    baseline = hits(zone, attacker, engineer)

    cast(zone, engineer, @personal_defense_unit)
    await_mitigation(zone, engineer, @pdu_mitigation, 5_000)

    assert hits(zone, attacker, engineer) == scaled(baseline, 0.74)
    expire_spell_auras(zone, engineer, @pdu_mitigation)

    # Its end gives an Absorb (personal_defense_unit_absorb_test.exs), which takes hits of its own.
    eventually(fn ->
      Enum.any?(player_auras(zone, engineer), fn {_id, aura} -> aura.spell4_id == @pdu_absorb end)
    end)

    expire_spell_auras(zone, engineer, @pdu_absorb)
    assert hits(zone, attacker, engineer) == baseline
  end

  test "the Provoke active suit reduces landed damage independently of its passive" do
    {zone, _} = start_zone()
    engineer = enter_player(zone, @player_id, class: 2, level: 15)
    attacker = passive_attacker(zone)
    Instance.spec_request(zone, engineer, {:set_stance, 1})

    eventually(fn ->
      Enum.any?(player_auras(zone, engineer), fn {_id, aura} ->
        aura.spell4_id == @provoke_passive
      end)
    end)

    baseline = hits(zone, attacker, engineer)

    cast(zone, engineer, {:spell4, @provoke_active})
    await_mitigation(zone, engineer, @provoke_mitigation, 10_000)

    assert hits(zone, attacker, engineer) == scaled(baseline, 0.45)
    expire_spell_auras(zone, engineer, @provoke_mitigation)
    assert hits(zone, attacker, engineer) == baseline
  end

  test "switching Provoke on and off updates the health cap and sends the client the same value" do
    {zone, _} = start_zone()
    engineer = enter_player(zone, @player_id, class: 2, level: 15)
    base = player(zone, engineer).max_health

    Instance.spec_request(zone, engineer, {:set_stance, 1})
    raised = await_health_cap_packet(engineer)
    assert_in_delta raised, base * 1.05, 1
    assert %{max_health: ^raised} = player(zone, engineer)

    set_player_health(zone, engineer, raised)
    Instance.spec_request(zone, engineer, {:set_stance, 0})
    assert await_health_cap_packet(engineer) == base
    assert %{max_health: ^base, health: ^base} = player(zone, engineer)
  end

  defp await_mitigation(zone, guid, spell4_id, duration) do
    eventually(fn ->
      properties =
        for {_, %{spell4_id: ^spell4_id, caster_guid: ^guid, modifier: modifier} = aura} <-
              player_auras(zone, guid) do
          assert aura.duration == duration
          modifier.property
        end

      Enum.sort(properties) == [159, 160, 161]
    end)
  end

  defp player_auras(zone, guid), do: Map.get(zone_state(zone).player_info[guid], :auras, %{})

  defp await_health_cap_packet(guid) do
    assert_receive {:sent, @player_id, :server_entity_properties_update,
                    <<^guid::little-32, 1, 7, _base::little-float-32, current::little-float-32>>},
                   2_000

    trunc(current)
  end

  defp hits(zone, attacker, target) do
    set_test_shield(zone, target)

    for school <- [1, 2, 3] do
      {health, shield} = fixed_hit(zone, attacker, target, school)
      assert health > 0 and shield > 0
      {health, shield}
    end
  end

  defp scaled(deltas, factor) do
    Enum.map(deltas, fn {health, shield} ->
      damage = round((health + shield) * factor)
      shield = div(damage, 2)
      {damage - shield, shield}
    end)
  end
end
