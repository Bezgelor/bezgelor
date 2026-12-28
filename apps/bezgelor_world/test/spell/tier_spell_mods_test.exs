defmodule BezgelorWorld.Spell.TierSpellModsTest do
  @moduledoc """
  The class tier buffs that are ModifySpell rows (`Spell.SpellModification`), put on by their class's
  On Start rows (`Spell.Procs`) and gated by the ability's rank (`Spell.Prerequisite`):

    * Engineer, Bio Shell tier 5: "Instant cast while between 30 and 70 Volatility" (row 174680, buff
      69557, ModifySpell row 174678, persistence 28977).
    * Engineer, Ricochet tier 5: the same with 70521 (rows 179192, 179193, 29841).
    * Esper, Pyrokinetic Flame: "is now instant" at 3 Psi Points (row 205153, buff 78231, 205149, 36657).
    * Engineer, Mortar Strike tier 5: a direct hit of Target Acquisition grants "Next Mortar Strike is
      free" (row 200684, trigger 12, buff 77119, ModifySpell row 200475 on Spell4Base 25739).
    * Esper AMP 57747: a landed Finisher grants Empower, Telekinetic Strike and Mind Over Body 0.25 s
      faster (row 138268, trigger 27, buff 57753, ModifySpell row 208792).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Prerequisite, Procs, SpellModification, Vital}

  @engineer_start 58_450
  @esper_start 75_261

  defp unit(class, opts) do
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
      vitals: Keyword.get(opts, :vitals, %{}),
      abilities: [],
      action_set: Keyword.get(opts, :action_set, []),
      ability_tiers: Keyword.get(opts, :tiers, %{}),
      amps: Keyword.get(opts, :amps, []),
      in_combat?: true,
      auras: [],
      spell_mods: Keyword.get(opts, :spell_mods, [])
    }
  end

  defp world(unit) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world(unit))
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  defp own_auras(spell4_id, unit) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false, target_id: unit.guid}, unit, 0)

    {_c, actions} = run(c, actions, unit, actions)

    Enum.reduce(for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura), %{}, fn aura, acc ->
      {acc, _events} = Auras.add(acc, aura, 0)
      acc
    end)
  end

  # The spells the holder's procs cast for `trigger`, with the real prerequisites.
  defp proc_casts(holder, trigger, unit, source \\ nil) do
    met? = fn prerequisite, _unit, _other -> Prerequisite.met?(prerequisite, unit) end
    opts = [met?: met?, random: fn -> 0.0 end]
    opts = if source, do: Keyword.put(opts, :source, %{spell4_id: source, root_spell4_id: source}), else: opts
    {_auras, _events, casts} = Procs.fire(own_auras(holder, unit), trigger, unit.guid, unit.guid, 0, opts)
    for {_, %{spell4_id: id}} <- casts, do: id
  end

  # The unit as the zone sees it once the buff is on.
  defp buffed(unit, buff) do
    %{unit | spell_mods: SpellModification.auras(Map.values(own_auras(buff, unit)))}
  end

  defp cast_time(spell4_id, unit) do
    {:ok, spell4} = BezgelorData.Store.get(:spells, spell4_id)
    SpellModification.apply(spell4, unit).cast_time
  end

  describe "Engineer, Bio Shell tier 5" do
    defp engineer(volatility, rank),
      do: unit(2, vitals: %{6 => volatility}, action_set: [25_538, 25_626], tiers: %{25_538 => rank, 25_626 => rank})

    test "between 30 and 70 Volatility a Volatility change puts on the buff" do
      assert 69_557 in proc_casts(@engineer_start, :vital_changed, engineer(50, 5))
      refute 69_557 in proc_casts(@engineer_start, :vital_changed, engineer(20, 5))
      refute 69_557 in proc_casts(@engineer_start, :vital_changed, engineer(50, 4))
    end

    test "under the buff Bio Shell is instant while the gate holds" do
      unit = buffed(engineer(50, 5), 69_557)
      assert [{174_678, 1}] = unit.spell_mods
      assert cast_time(55_335, unit) == 0
      assert cast_time(55_335, %{unit | vitals: %{6 => 80}}) == 1900
      assert cast_time(55_335, engineer(50, 5)) == 1900
    end

    test "Ricochet is instant under its own buff" do
      unit = engineer(50, 5)
      assert 70_521 in proc_casts(@engineer_start, :vital_changed, unit)
      assert cast_time(54_832, buffed(unit, 70_521)) == 0
      assert cast_time(54_832, unit) == 1250
    end
  end

  describe "Esper, Pyrokinetic Flame" do
    defp esper(psi), do: unit(3, vitals: %{6 => psi}, action_set: [22_282, 19_102], tiers: %{22_282 => 1})

    test "at 3 Psi Points it is instant" do
      assert 78_231 in proc_casts(@esper_start, :vital_changed, esper(3))
      refute 78_231 in proc_casts(@esper_start, :vital_changed, esper(2))
      assert cast_time(36_821, buffed(esper(3), 78_231)) == 0
      assert cast_time(36_821, %{buffed(esper(3), 78_231) | vitals: %{6 => 1}}) == 1250
    end
  end

  describe "Engineer, Mortar Strike tier 5" do
    defp mortar(rank), do: unit(2, vitals: %{6 => 50}, action_set: [25_739], tiers: %{25_739 => rank})

    test "a Target Acquisition hit makes the next Mortar Strike free" do
      assert 77_119 in proc_casts(@engineer_start, :dealt_damage, mortar(5), 38_093)
      refute 77_119 in proc_casts(@engineer_start, :dealt_damage, mortar(4), 38_093)
      refute 77_119 in proc_casts(@engineer_start, :dealt_damage, mortar(5), 55_504)

      assert [%{vital: 6, amount: 25}] = Vital.costs(55_504, mortar(5))
      assert [%{vital: 6, amount: 0}] = Vital.costs(55_504, buffed(mortar(5), 77_119))
    end
  end

  describe "Esper AMP 57747, Empower" do
    test "a landed Finisher shortens Telekinetic Strike's cast by 0.25 s" do
      unit = unit(3, vitals: %{6 => 0})
      assert 57_753 in proc_casts(57_747, :spell_landed, unit, 32_809)
      refute 57_753 in proc_casts(57_747, :spell_landed, unit, 52_354)
      assert cast_time(52_354, buffed(unit, 57_753)) == 1000
      assert cast_time(32_820, buffed(unit, 57_753)) == 1000
    end
  end
end
