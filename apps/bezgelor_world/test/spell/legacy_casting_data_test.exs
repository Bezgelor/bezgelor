defmodule BezgelorWorld.Spell.LegacyCastingDataTest do
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.Caster

  test "base Plasma Wall still casts at low energy when its casting data predates the waiver" do
    table = :bezgelor_data_spell4_casting
    spell = 38_787
    original = :ets.take(table, spell)

    on_exit(fn ->
      :ets.delete(table, spell)
      :ets.insert(table, original)
    end)

    request = %{spell4_id: spell}

    unit = %{
      guid: 0x2000_0001,
      position: {1.0, 2.0, 3.0},
      rotation: {1.5, 0.0, 0.0},
      type: :player,
      class: 1,
      auras: [42_908],
      vitals: %{6 => 249}
    }

    # The old exporter omitted Plasma Wall entirely. It could export other
    # spells' flags and costs, but never their caster prerequisite.
    for legacy <- [nil, %{propertyFlags: 0x100404}] do
      if legacy, do: :ets.insert(table, {spell, legacy})
      {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end
  end

  test "legacy Haunt data preserves Cooldown Reduction without losing the fresh-export rules" do
    table = :bezgelor_data_spell4_auras
    haunt = 32_943
    original = :ets.take(table, haunt)

    on_exit(fn ->
      :ets.delete(table, haunt)
      :ets.insert(table, original)
    end)

    request = %{spell4_id: haunt}
    unit = %{
      guid: 0x2000_0001,
      position: {1.0, 2.0, 3.0},
      rotation: {1.5, 0.0, 0.0},
      type: :player,
      class: 3,
      alive?: true,
      properties: %{136 => 0.85},
      vitals: %{15 => 100.0}
    }

    aura = %{spellCoolDownId00: 229}

    for {row, shared_ms} <- [
          {aura, nil},
          {Map.put(aura, :sharedCooldownUsesReduction, true), 6_800},
          {Map.put(aura, :sharedCooldownUsesReduction, false), 8_000}
        ] do
      :ets.insert(table, {haunt, row})
      {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
      assert {:schedule, now, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
      {caster, actions} = Caster.execute(caster, cast_id, unit, now)

      # Haunt is tagged Assault. A row that says untagged keeps the table's 8 s
      # for its personal cooldown and shared cooldown alike.
      personal_ms = if shared_ms == 8_000, do: 8_000, else: 6_800
      assert caster.cooldowns[haunt] == now + personal_ms
      available_at = now + max(shared_ms || 0, personal_ms)

      assert {_, [{:to_caster, :server_spell_cast_result, _}]} =
               Caster.cast(caster, request, unit, available_at - 1)

      assert {_, [{:to_all, :server_spell_start, _} | _]} =
               Caster.cast(caster, request, unit, available_at)

      expected = if shared_ms, do: %{229 => {haunt, now + shared_ms}}, else: %{}
      assert caster.shared_cooldowns == expected

      packets = for {:to_caster, :server_spell_cooldown_start, _} <- actions, do: :cooldown
      assert length(packets) == if(shared_ms, do: 2, else: 1)
    end
  end
end
