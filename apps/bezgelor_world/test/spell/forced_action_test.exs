defmodule BezgelorWorld.Spell.ForcedActionTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.ForcedAction

  @moduletag :no_client_data

  @lethal %{
    id: 146_910,
    effectType: 24,
    dataBits00: 1,
    dataBits01: 4_294_967_295,
    dataBits03: 1_065_353_216,
    dataBits04: 2,
    dataBits05: 333
  }

  test "Lethal exposes the matching spell group only while its stealth buff is live" do
    assert ForcedAction.rule(@lethal) == {:lethal_stealth_crit, 333}
    refute ForcedAction.rule(%{@lethal | dataBits05: 334})
    refute ForcedAction.rule(%{@lethal | id: 230_421})

    auras = %{1 => %{forced_action: ForcedAction.rule(@lethal), expires_at: 60}}
    assert ForcedAction.lethal_crit_group(auras, 59) == 333
    refute ForcedAction.lethal_crit_group(auras, 60)
    refute ForcedAction.lethal_crit_group(%{}, 59)
  end

  # Row 205420 (Sentinel's Guard, in game T4); 205424 (T8) is the same with 2 in dataBits01.
  @guard %{
    id: 205_420,
    effectType: 24,
    dataBits01: 1,
    dataBits02: 1,
    dataBits03: 1_065_353_216
  }

  describe "a certain deflect for a number of attacks" do
    test "is read from the row's shape and nothing near it" do
      assert ForcedAction.rule(@guard) == {:deflect_attacks, 1, []}
      assert ForcedAction.rule(%{@guard | dataBits01: 2}) == {:deflect_attacks, 2, []}

      # A chance, no deflect, a critical hit too, one spell group, no limit.
      refute ForcedAction.rule(%{@guard | dataBits03: 1_048_576_000})
      refute ForcedAction.rule(%{@guard | dataBits02: 0})
      refute ForcedAction.rule(Map.put(@guard, :dataBits00, 1))
      refute ForcedAction.rule(Map.merge(@guard, %{dataBits04: 2, dataBits05: 333}))
      refute ForcedAction.rule(%{@guard | dataBits01: 0})
      refute ForcedAction.rule(%{@guard | dataBits01: 4_294_967_295})
    end

    test "is spent once an attack, up to its number, on a live aura" do
      auras = %{1 => %{forced_action: {:deflect_attacks, 2, []}, expires_at: 60}}

      deflects? =
        &ForcedAction.deflects_attack?(%{forced_deflects: ForcedAction.deflects(&1, &3)}, &2)

      assert deflects?.(auras, :a, 59)
      refute deflects?.(auras, :a, 60)
      assert ForcedAction.spend_deflect(auras, :a, 60) == auras

      once = ForcedAction.spend_deflect(auras, :a, 0)
      assert ForcedAction.spend_deflect(once, :a, 0) == once
      assert deflects?.(once, :b, 0)

      twice = ForcedAction.spend_deflect(once, :b, 0)
      assert deflects?.(twice, :a, 0) and deflects?.(twice, :b, 0)
      refute deflects?.(twice, :c, 0)
      assert ForcedAction.spend_deflect(twice, :c, 0) == twice
    end

    test "two auras: the one that ends first is spent first, an endless one last" do
      auras = %{
        1 => %{forced_action: {:deflect_attacks, 1, []}, expires_at: nil},
        2 => %{forced_action: {:deflect_attacks, 1, []}, expires_at: 60}
      }

      once = ForcedAction.spend_deflect(auras, :a, 0)
      assert %{1 => %{forced_action: {_, 1, []}}, 2 => %{forced_action: {_, 1, [:a]}}} = once

      assert %{1 => %{forced_action: {_, 1, [:b]}}, 2 => %{forced_action: {_, 1, [:a]}}} =
               ForcedAction.spend_deflect(once, :b, 0)
    end
  end

  # Row 230421 (Spell4 88014), as the client's table has it: the columns it leaves out are 0.
  @rive %{
    id: 230_421,
    spellId: 88_014,
    effectType: 24,
    durationTime: 5_000,
    dataBits00: 1,
    dataBits01: 10,
    dataBits03: 1_065_353_216,
    dataBits05: 63_050
  }

  test "Rive's follow-up names the next cast of its Spell4Base, while it lasts" do
    assert ForcedAction.rule(@rive) == {:next_cast_crit, {0, 63_050}}

    # The same shape on another row, a deflect, another chance, a spell group: not this rule.
    refute ForcedAction.rule(%{@rive | id: 228_321})
    refute ForcedAction.rule(Map.put(@rive, :dataBits02, 1))
    refute ForcedAction.rule(%{@rive | dataBits03: 1_056_964_608})
    refute ForcedAction.rule(Map.put(@rive, :dataBits04, 2))

    auras = %{
      1 => %{spell4_id: 88_014, forced_action: ForcedAction.rule(@rive), expires_at: 60},
      2 => %{spell4_id: 60_724, forced_action: ForcedAction.rule(@lethal), expires_at: 60},
      3 => %{spell4_id: 1, expires_at: 60}
    }

    assert ForcedAction.next_crits(auras, 59) == [{88_014, {0, 63_050}}]
    assert ForcedAction.next_crits(auras, 60) == []
  end

  # Row 212457 (Surgical's Empower, 79275); 212458 is the same with group 746 (Triage).
  @surgical %{
    id: 212_457,
    spellId: 79_275,
    effectType: 24,
    durationTime: 2_000,
    dataBits00: 1,
    dataBits01: 100,
    dataBits03: 1_065_353_216,
    dataBits04: 2,
    dataBits05: 745
  }

  test "Surgical's Empower names the spell groups that crit while it lasts" do
    assert ForcedAction.rule(@surgical) == {:group_crit, 745}
    assert ForcedAction.rule(%{@surgical | id: 212_458, dataBits05: 746}) == {:group_crit, 746}

    # Another row of the shape, a deflect, another chance: not this rule.
    refute ForcedAction.rule(%{@surgical | id: 228_321})
    refute ForcedAction.rule(Map.put(@surgical, :dataBits02, 1))
    refute ForcedAction.rule(%{@surgical | dataBits03: 1_056_964_608})

    auras = %{
      1 => %{spell4_id: 79_275, forced_action: {:group_crit, 745}, expires_at: 60},
      2 => %{spell4_id: 79_275, forced_action: {:group_crit, 746}, expires_at: 60},
      3 => %{spell4_id: 88_014, forced_action: ForcedAction.rule(@rive), expires_at: 60}
    }

    assert Enum.sort(ForcedAction.group_crits(auras, 59)) == [745, 746]
    assert ForcedAction.group_crits(auras, 60) == []
    assert ForcedAction.next_crits(auras, 59) == [{88_014, {0, 63_050}}]
  end

  # Shock & Awe's Empower (61345).
  @shock_and_awe %{
    id: 149_361,
    spellId: 61_345,
    effectType: 24,
    durationTime: 5_000,
    dataBits00: 1,
    dataBits01: 1,
    dataBits03: 1_065_353_216,
    dataBits04: 2,
    dataBits05: 333
  }

  test "Shock & Awe's Empower names the spell group whose next hit crits, while it lasts" do
    assert ForcedAction.rule(@shock_and_awe) == {:next_hit_crit, 333}

    # Another row of the shape, a deflect, another chance: not this rule.
    refute ForcedAction.rule(%{@shock_and_awe | id: 161_556})
    refute ForcedAction.rule(Map.put(@shock_and_awe, :dataBits02, 1))
    refute ForcedAction.rule(%{@shock_and_awe | dataBits03: 1_056_964_608})

    auras = %{
      1 => %{spell4_id: 61_345, forced_action: ForcedAction.rule(@shock_and_awe), expires_at: 60},
      2 => %{spell4_id: 88_014, forced_action: ForcedAction.rule(@rive), expires_at: 60}
    }

    assert ForcedAction.hit_crits(auras, 59) == [{61_345, 333}]
    assert ForcedAction.hit_crits(auras, 60) == []
  end
end
