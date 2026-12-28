defmodule BezgelorWorld.Spell.ProxyCooldownChanceTest do
  @moduledoc """
  A Proxy row's dataBits03 is the chance of its cast, a float32 fraction, where the spell it casts modifies a
  cooldown (ModifySpellCooldown, effect type 73). The client's tooltips print the column of these rows as
  "$(eff=N.data03pct) chance": Reaver's tier 8 (text 512926, row 143767, 0.3), Breaching Strikes' tier 4 (517819,
  177412, 0.25), Antidote and Dematerialize (533182, 147297, 0.2), False Retreat's interrupt (515310, 145697, 0.5).
  The server cast them every time.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite}

  @reaver_t8 59_789
  @breaching_strikes_t0 32_353
  @breaching_strikes_t4 49_991
  @false_retreat_proxy 60_340
  @false_retreat 60_287
  @nano_virus 39_361

  # {spell, its Proxy row, the spell it casts, chance in ten thousandths}
  @chances [
    {@reaver_t8, 143_767, 59_799, 3_000},
    {@breaching_strikes_t4, 177_412, 50_008, 2_500},
    {41_420, 147_297, 60_817, 2_000},
    {@false_retreat_proxy, 145_697, 60_341, 5_000}
  ]

  defp player(class) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      in_combat?: true,
      auras: %{}
    }
  end

  defp row(spell4_id, effect_id),
    do: Enum.find(Store.get_spell4_effects(spell4_id), &(&1.id == effect_id))

  # The chance's roll is `roll` (0 to 9,999); every other roll is its lowest.
  defp world(unit, roll) do
    test = self()

    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      effect_id: fn -> System.unique_integer([:positive]) end,
      random: fn
        0, 10_000 ->
          send(test, :rolled)
          roll

        low, _high ->
          low
      end
    }
  end

  # The spells the row casts, run on its caster, with the row's own caster prerequisite left out (the in-a-row limit
  # of Breaching Strikes and Antidote's Dematerialize have their own rules).
  defp proxied(spell4_id, effect, roll, unit \\ player(5)) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    targets = [%{flags: 0xF, unit: unit, effects: []}]
    effect = Map.delete(effect, :prerequisiteIdCasterApply)

    {_targets, _actions, proxies} =
      Caster.run_effect(effect, spell4, unit, {targets, [], []}, world(unit, roll))

    Enum.map(proxies, & &1.spell4_id)
  end

  defp chance(effect) do
    <<value::float-32>> = <<effect[:dataBits03] || 0::32>>
    value
  end

  defp proxy_rows do
    for %{id: id} <- Store.list(:spells),
        effect <- Store.get_spell4_effects(id),
        effect[:effectType] == 26,
        do: {id, effect}
  end

  defp modifies_cooldown?(effect),
    do: Enum.any?(Store.get_spell4_effects(effect[:dataBits00] || 0), &(&1[:effectType] == 73))

  for {spell4_id, effect_id, proxied_id, chance} <- @chances do
    test "row #{effect_id} casts #{proxied_id} on #{chance} of 10,000 rolls" do
      effect = row(unquote(spell4_id), unquote(effect_id))
      assert proxied(unquote(spell4_id), effect, 0) == [unquote(proxied_id)]
      assert proxied(unquote(spell4_id), effect, unquote(chance) - 1) == [unquote(proxied_id)]
      assert proxied(unquote(spell4_id), effect, unquote(chance)) == []
      assert proxied(unquote(spell4_id), effect, 9_999) == []
    end
  end

  describe "a whole cast" do
    defp run(c, [], _unit, _world, _now), do: c

    defp run(c, [{:schedule, delay, id} | rest], unit, world, now) do
      {c, more} = Caster.execute(c, id, unit, now + delay, world)
      run(c, rest ++ more, unit, world, now + delay)
    end

    defp run(c, [_ | rest], unit, world, now), do: run(c, rest, unit, world, now)

    # What is left of the cooldown of `spell4_id` (30 s) once the cast of `cast_id` is over.
    defp left(cast_id, spell4_id, class, roll) do
      unit = player(class)
      caster = %{Caster.new() | cooldowns: %{spell4_id => 30_000}}

      {c, actions} =
        Caster.cast(
          caster,
          %{spell4_id: cast_id, user_initiated: false, target_id: unit.guid},
          unit,
          0
        )

      Map.get(run(c, actions, unit, world(unit, roll), 0).cooldowns, spell4_id, 0)
    end

    test "Reaver's tier 8 takes 2 s off a Support Ability's cooldown, or nothing" do
      assert left(@reaver_t8, @nano_virus, 5, 2_999) == 28_000
      assert left(@reaver_t8, @nano_virus, 5, 3_000) == 30_000
    end

    # The reset names the ability (Spell4Base 18580), so another tier's cooldown stands in for the one the cast
    # starts: a spell cannot be cast while its own runs.
    test "Breaching Strikes' tier 4 ends the ability's cooldown, or leaves it" do
      assert left(@breaching_strikes_t4, @breaching_strikes_t0, 1, 2_499) == 0
      assert left(@breaching_strikes_t4, @breaching_strikes_t0, 1, 2_500) == 30_000
    end

    test "the interrupt's proxy shortens False Retreat's cooldown, or not" do
      assert left(@false_retreat_proxy, @false_retreat, 5, 4_999) < 30_000
      assert left(@false_retreat_proxy, @false_retreat, 5, 5_000) == 30_000
    end
  end

  test "without a given random the chance is still rolled" do
    unit = player(5)
    {:ok, spell4} = Store.get(:spells, @reaver_t8)
    targets = [%{flags: 0xF, unit: unit, effects: []}]
    effect = row(@reaver_t8, 143_767)

    fired =
      Enum.count(1..2_000, fn _ ->
        {_, _, proxies} = Caster.run_effect(effect, spell4, unit, {targets, [], []})
        proxies != []
      end)

    # 600 expected, standard deviation 20.5
    assert fired in 450..750
  end

  test "Breaching Strikes' in-a-row limit is still asked first: a caster at the limit rolls nothing" do
    unit = player(1)
    {:ok, spell4} = Store.get(:spells, @breaching_strikes_t4)
    effect = row(@breaching_strikes_t4, 177_412)
    limit = effect.prerequisiteIdCasterApply
    assert Prerequisite.met?(limit, unit)

    at_limit = Map.put(unit, :aura_stacks, %{79_955 => 99})
    refute Prerequisite.met?(limit, at_limit)
    targets = [%{flags: 1, unit: at_limit, effects: []}]

    assert {_, _, []} =
             Caster.run_effect(effect, spell4, at_limit, {targets, [], []}, world(at_limit, 0))

    refute_received :rolled
  end

  describe "other proxies cast as before, on any roll" do
    test "a cooldown proxy whose chance is 1.0" do
      certain = for {id, e} <- proxy_rows(), modifies_cooldown?(e), chance(e) == 1.0, do: {id, e}
      assert length(certain) > 100

      {id, effect} =
        Enum.find(certain, fn {_id, e} ->
          e.targetFlags == 1 and Map.drop(e, [:dataBits06, :dataBits07]) == e
        end)

      assert proxied(id, effect, 9_999) == [effect.dataBits00]
      refute_received :rolled
    end

    test "a proxy below 1.0 that modifies no cooldown: Flame Burst, Mending Banner" do
      for {id, effect_id} <- [{46_741, 148_750}, {33_345, 228_668}] do
        effect = row(id, effect_id)
        assert chance(effect) < 1.0
        assert [_] = proxied(id, effect, 9_999)
      end

      refute_received :rolled
    end

    test "every row whose chance is rolled is a cooldown proxy between 0 and 1" do
      rolled =
        for {_id, e} <- proxy_rows(),
            modifies_cooldown?(e),
            chance(e) != 1.0,
            do: Float.round(chance(e), 4)

      assert rolled != []
      assert Enum.uniq(rolled) -- [0.2, 0.25, 0.3, 0.5] == []
    end
  end
end
