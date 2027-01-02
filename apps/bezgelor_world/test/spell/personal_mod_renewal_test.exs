defmodule BezgelorWorld.Spell.PersonalModRenewalTest do
  @moduledoc """
  When repeated applications of a PersonalDmgHealMod row (Spell4Effects 151) add up. A cast that puts its row
  on a unit again (each half-second pulse of the Medic's Fusion Probe) renews it: every copy still on the ally
  counted, so the 20% more healing of text 768078 grew to 44% and 73%. What adds up are stacks, up to the cap of
  the spell's stack group (Spell4StackGroup): Tier 8 Nerve Induction's 50% each.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, DamageCalculator}

  @medic 1
  @other_medic 2
  @ally 3

  # "Medic - Fusion Probe - Aura", Tier 4 to Tier 8 (stack group 2464: cap 1, type 1).
  @fusion_probe 88_057..88_061
  @flash 41_926
  @nerve_induction 88_226
  @nerve_induction_t8 88_227

  @pulse 500
  # A pulse's rows last two ticks.
  @lasts 1_000

  describe "a cast that puts its row on again" do
    test "leaves every personal modifier of the client's table as one application has it" do
      spells = personal_spells()
      assert Enum.all?(@fusion_probe, &(&1 in spells))
      assert @nerve_induction_t8 in spells and 60_738 in spells

      for spell4 <- spells do
        once = %{} |> pulse(spell4, @medic, 1, 0) |> factors()
        renewed = Enum.reduce(0..3, %{}, &pulse(&2, spell4, @medic, 1, &1 * 100)) |> factors()

        assert renewed == once,
               "Spell4 #{spell4}, put on 4 times by one cast: #{inspect(renewed)}, once: #{inspect(once)}"
      end
    end

    test "gives the ally of a Fusion Probe 20% more healing from its Medic at every pulse" do
      base = heal(@medic, %{})

      for spell4 <- @fusion_probe do
        Enum.reduce(1..8, %{}, fn n, auras ->
          now = n * @pulse
          auras = auras |> pulse(spell4, @medic, 1, now) |> Auras.expire(now) |> elem(0)
          assert_in_delta heal(@medic, auras) / base, 1.2, 0.001, "Spell4 #{spell4}, pulse #{n}"
          assert heal(@other_medic, auras) == heal(@other_medic, %{})
          auras
        end)
      end
    end

    test "keeps the bonus until the last copy runs out" do
      auras = %{} |> pulse(88_057, @medic, 1, 0) |> pulse(88_057, @medic, 1, @pulse)
      assert [%{expires_at: at}] = Auras.personal_mods(auras)
      assert at == @pulse + @lasts

      {auras, _} = Auras.expire(auras, @lasts)
      assert factors(auras) == [{12, @medic, 1.2}]
      {auras, _} = Auras.expire(auras, @pulse + @lasts)
      assert factors(auras) == []
    end

    test "keeps the bonus until removed when one copy has no end" do
      auras = %{} |> pulse(88_057, @medic, 1, 0, 0) |> pulse(88_057, @medic, 1, @pulse)
      assert [%{expires_at: nil}] = Auras.personal_mods(auras)
    end
  end

  describe "casts of their own" do
    test "of Tier 8 Nerve Induction still add 50% each up to its group's cap of 10, whatever the pulses" do
      Enum.reduce(1..12, %{}, fn cast, auras ->
        auras =
          Enum.reduce(
            1..3,
            auras,
            &pulse(&2, @nerve_induction_t8, @medic, cast, cast * 100 + &1, 60_000)
          )

        assert {7, @medic, 1.0 + 0.5 * min(cast, 10)} in factors(auras)
        # The damage dealt to the Medic is not said to stack.
        assert Enum.filter(factors(auras), &(elem(&1, 0) != 7)) ==
                 for(code <- 3..5, do: {code, @medic, 0.8})

        auras
      end)
    end

    test "of a spell whose group has a cap of 1 replace each other" do
      for spell4 <- [@nerve_induction, 88_057] do
        once = %{} |> pulse(spell4, @medic, 1, 0) |> factors()

        assert %{} |> pulse(spell4, @medic, 1, 0) |> pulse(spell4, @medic, 2, 100) |> factors() ==
                 once
      end
    end
  end

  describe "two Medics" do
    test "share the one place of Fusion Probe's stack group: the last pulse holds it, for its own Medic" do
      assert %{cap: 1, type: 1, shared: true} = Auras.rule(88_057)
      base = heal(@medic, %{})

      auras =
        %{}
        |> pulse(88_057, @medic, 1, 0)
        |> pulse(88_057, @medic, 1, 500)
        |> pulse(88_057, @other_medic, 2, 600)

      assert factors(auras) == [{12, @other_medic, 1.2}]
      assert heal(@medic, auras) == base
      assert_in_delta heal(@other_medic, auras) / base, 1.2, 0.001

      # The first Medic's next pulse takes it back.
      assert auras |> pulse(88_057, @medic, 1, 1_000) |> factors() == [{12, @medic, 1.2}]
    end

    test "of different ranks: the higher stackPriority keeps the place" do
      auras = %{} |> pulse(88_061, @medic, 1, 0) |> pulse(88_057, @other_medic, 2, 100)
      assert factors(auras) == [{12, @medic, 1.2}]
      auras = %{} |> pulse(88_057, @other_medic, 2, 0) |> pulse(88_061, @medic, 1, 100)
      assert factors(auras) == [{12, @medic, 1.2}]
    end

    test "with an ungrouped row (88593, stack group 2) each keep their own" do
      auras =
        for {medic, cast} <- [{@medic, 1}, {@other_medic, 2}],
            n <- 0..2,
            reduce: %{},
            do: (auras -> pulse(auras, 88_593, medic, cast, n * 100))

      assert factors(auras) ==
               for(code <- 3..5, medic <- [@medic, @other_medic], do: {code, medic, 0.8})
    end
  end

  # -- helpers ----------------------------------------------------------------------------------

  # Every spell of the client's table with a 151 row that `Auras.personal_mods/1` reads. (The rows of the class
  # rules, `PersonalSpellModifiers`, are counted once a spell there.)
  defp personal_spells do
    spells =
      for %{effectType: 151, spellId: spell4} <- Store.list(:spell4_effects),
          uniq: true,
          do: spell4

    Enum.reject(spells, &(%{} |> pulse(&1, @medic, 1, 0) |> factors() == []))
  end

  # `spell4_id`'s personal rows land on the ally once more at `now`, from cast `cast` of `medic`.
  defp pulse(auras, spell4_id, medic, cast, now, lasts \\ @lasts) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    targets = [%{flags: 6, unit: unit(@ally), effects: []}]
    ids = %{effect_id: fn -> System.unique_integer([:positive]) end}

    {_targets, actions, _proxies} =
      spell4_id
      |> Store.get_spell4_effects()
      |> Enum.filter(&(Map.get(&1, :effectType) == 151))
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, unit(medic), &2, ids, %{}))

    for {:apply_aura, @ally, %{personal_mod: _} = aura} <- actions, reduce: auras do
      auras ->
        auras |> Auras.add(Map.merge(aura, %{cast_id: cast, duration: lasts}), now) |> elem(0)
    end
  end

  defp factors(auras),
    do:
      auras
      |> Auras.personal_mods()
      |> Enum.map(&{&1.code, &1.caster, Float.round(&1.multiplier, 3)})
      |> Enum.sort()

  # A Flash of `medic` on the ally with `auras`, without the luck of the roll.
  defp heal(medic, auras) do
    row = @flash |> Store.get_spell4_effects() |> Enum.find(&(Map.get(&1, :effectType) == 10))

    rolls = fn
      95, 103 -> 100
      1, 10_000 -> 10_000
    end

    ally = Map.put(unit(@ally), :personal_mods, Auras.personal_mods(auras))
    DamageCalculator.heal(unit(medic), ally, row, random: rolls).adjusted_damage
  end

  defp unit(guid),
    do: %{
      guid: guid,
      type: :player,
      level: 50,
      health: 100,
      max_health: 1_000_000,
      faction: 166,
      properties: %{35 => 20_000.0, 36 => 20_000.0}
    }
end
