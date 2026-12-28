defmodule BezgelorWorld.DefensiveEffectsCase do
  @moduledoc false

  import ExUnit.Assertions
  import BezgelorWorld.CombatCase, only: [eventually: 1, zone_state: 1]

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  def passive_attacker(zone) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})
    :ok = Instance.update_creature(zone, guid, &Map.put(&1, :script_flags, %{passive: true}))
    guid
  end

  def set_test_shield(zone, guid) do
    :sys.replace_state(via(zone), fn state ->
      state
      |> update_in(
        [:player_info, guid, :properties],
        &Map.merge(&1, %{41 => 1_000.0, 175 => 0.5})
      )
      |> put_in([:player_info, guid, :shield], 1_000)
    end)
  end

  # Fix the incoming hit, not the defense. Roll against the live aura properties and
  # let the same zone callback as a timed hit settle shields, absorbs and health.
  # `extra` is merged into the hit (`attack:`, the attack it belongs to).
  def fixed_hit(zone, attacker_guid, target_guid, damage_type, amount \\ 200, extra \\ %{}) do
    test = self()
    ref = make_ref()

    :sys.replace_state(via(zone), fn state ->
      health = state.entities[target_guid].health
      info = state.player_info[target_guid]
      shield = PlayerResources.shield(info)
      spell = %{id: 0}

      effect = %{
        id: 0,
        effectType: 8,
        damageType: damage_type,
        dataBits00: 1_065_353_216,
        dataBits01: amount
      }

      attacker = %{guid: attacker_guid, level: state.entities[target_guid].level, properties: %{}}
      target = %{level: attacker.level, properties: PlayerResources.effective_properties(info)}

      assert {:hit, roll} =
               DamageCalculator.calculate(attacker, target, effect,
                 random: &fixed_roll/2,
                 defer_shield: true,
                 defer_hit: true
               )

      hit = %{
        roll: roll,
        caster: attacker,
        effect: effect,
        spell4: spell,
        source: %{spell4_id: spell.id, root_spell4_id: 0},
        announce_cast_id: nil
      }

      callback =
        if EntityId.player?(attacker_guid), do: :spell_impact, else: :creature_spell_impact

      actions = [{:resolve_hit, target_guid, Map.merge(hit, extra)}]

      {:noreply, state} =
        Instance.handle_info({callback, attacker_guid, target_guid, actions, nil}, state)

      send(
        test,
        {ref, health - state.entities[target_guid].health,
         shield - PlayerResources.shield(state.player_info[target_guid])}
      )

      state
    end)

    assert_received {^ref, health, shield}
    {health, shield}
  end

  def expire_spell_auras(zone, guid, spell4_id) do
    :sys.replace_state(via(zone), fn state ->
      now = System.monotonic_time(:millisecond)

      update_in(state.player_info[guid].auras, fn auras ->
        Map.new(auras, fn
          {id, %{spell4_id: ^spell4_id} = aura} -> {id, %{aura | expires_at: now}}
          pair -> pair
        end)
      end)
    end)

    eventually(fn ->
      Enum.all?(zone_state(zone).player_info[guid].auras, fn {_id, aura} ->
        aura.spell4_id != spell4_id
      end)
    end)
  end

  defp fixed_roll(95, 103), do: 100
  defp fixed_roll(1, 10_000), do: 9_999
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
