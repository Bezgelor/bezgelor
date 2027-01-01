defmodule BezgelorWorld.Spell.WarriorDefensiveEffectsTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase
  import BezgelorWorld.DefensiveEffectsCase

  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @warrior 17_101
  @ally 17_102
  @outside 17_103
  @juggernaut 44_932

  setup do
    Persistence.reset(@warrior)
    on_exit(fn -> Persistence.reset(@warrior) end)
    :ok
  end

  test "Juggernaut applies and removes the stance's health, Deflect and Assault Power changes" do
    {zone, _world} = start_zone()
    guid = enter_player(zone, @warrior, level: 30)

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_info[guid].properties, fn props ->
        Map.merge(props, %{32 => 10.0, 35 => 400.0, 36 => 400.0, 101 => 0.1})
      end)
    end)

    %{max_health: base} = player(zone, guid)
    assert %{health: ^base} = player(zone, guid)
    baseline = properties(zone, guid)
    set_juggernaut(zone, guid, 1)

    assert %{health: health, max_health: raised} = player(zone, guid)
    assert_in_delta raised, base * 1.05, 1
    assert health >= base and health < raised
    active = properties(zone, guid)
    assert_in_delta active[35], baseline[35] * 0.80, 0.000_1
    assert_in_delta active[101], baseline[101] + 0.05, 0.000_1

    # Use the existing stance's periodic child as a control for the selected stance.
    # (Its row has no delay: it comes with the stance, before the health has grown back to the new maximum.)
    eventually(fn -> spell_auras(zone, guid, 83_330) != [] end, 7_000)
    eventually(fn -> player(zone, guid).health == raised end, 7_000)
    active = properties(zone, guid)
    assert_in_delta active[32], baseline[32] + active[36] * 0.25 * 0.80, 0.000_1

    set_juggernaut(zone, guid, 0)
    eventually(fn -> spell_auras(zone, guid, 83_330) == [] end)
    assert %{health: ^base, max_health: ^base} = player(zone, guid)
    assert Map.take(properties(zone, guid), [32, 35, 101]) == Map.take(baseline, [32, 35, 101])
  end

  test "Bulwark protects the Warrior for eight seconds on a normal Juggernaut press" do
    {zone, _world} = start_zone()
    guid = enter_player(zone, @warrior, level: 30)
    set_juggernaut(zone, guid, 1)

    assert_mitigation(zone, guid, guid, @warrior, 30_978, 32_596, 8_000, 0.50)
  end

  test "stationary Defense Grid mitigates all three schools on an ally already inside" do
    {zone, _world} = start_zone()
    guid = enter_player(zone, @warrior, level: 30)
    ally = enter_player(zone, @ally, level: 30, position: {1003.0, 10.0, 1000.0})
    outside = enter_player(zone, @outside, level: 30, position: {1020.0, 10.0, 1000.0})

    assert_mitigation(zone, guid, ally, @ally, 35_526, 54_475, 10_000, 0.79, outside)
  end

  test "Bum Rush applies its three-second self-defense from a normal cast" do
    {zone, _world} = start_zone()
    guid = enter_player(zone, @warrior, level: 30)

    assert_mitigation(zone, guid, guid, @warrior, 38_445, 58_502, 3_000, 0.72)
  end

  defp assert_mitigation(
         zone,
         caster,
         target,
         player_id,
         base,
         aura_spell,
         duration,
         factor,
         outside \\ nil
       ) do
    attacker = passive_attacker(zone)
    set_test_shield(zone, target)
    before = hits(zone, attacker, target)
    assert Enum.all?(before, fn {health, shield} -> health > 0 and shield > 0 end)

    cast(zone, caster, base)

    auras =
      eventually(fn ->
        modifiers = Enum.filter(spell_auras(zone, target, aura_spell), &matching_school?/1)
        if length(modifiers) == 3, do: modifiers
      end)

    assert [159, 160, 161] == Enum.sort(Enum.map(auras, & &1.modifier.property))
    assert Enum.all?(auras, &(&1.caster_guid == caster and &1.duration == duration))
    if outside, do: assert(spell_auras(zone, outside, aura_spell) == [])

    assert hits(zone, attacker, target) ==
             Enum.map(before, fn {health, shield} ->
               total = round((health + shield) * factor)
               {total - div(total, 2), div(total, 2)}
             end)

    assert [cast_id] = Enum.uniq(Enum.map(auras, & &1.cast_id))

    assert_receive {:sent, ^player_id, :server_spell_go,
                    <<^cast_id::little-32, _::binary>> = packet},
                   1_000

    assert %{effects: effects} =
             Enum.find(SpellPacketDecode.go(packet).targets, &(&1.unit_id == target))

    for %{effect_unique_id: id} <- auras do
      assert %{time_remaining: ^duration} = Enum.find(effects, &(&1.effect_unique_id == id))
    end

    expire_spell_auras(zone, target, aura_spell)

    assert_receive {:sent, ^player_id, :server_spell_buff_remove_single,
                    <<^cast_id::little-32, ^target::little-32>>},
                   1_000

    assert hits(zone, attacker, target) == before
  end

  defp hits(zone, attacker, target) do
    for school <- [1, 2, 3], do: fixed_hit(zone, attacker, target, school)
  end

  defp matching_school?(%{modifier: %{property: property}}), do: property in [159, 160, 161]
  defp matching_school?(_aura), do: false

  defp set_juggernaut(zone, guid, stance) do
    Instance.spec_request(zone, guid, {:set_stance, stance})
    eventually(fn -> spell_auras(zone, guid, @juggernaut) != [] == (stance == 1) end)
  end

  defp spell_auras(zone, guid, spell) do
    zone_state(zone).player_info[guid]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.filter(&(&1.spell4_id == spell))
  end

  defp properties(zone, guid),
    do: PlayerResources.effective_properties(zone_state(zone).player_info[guid])

  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
