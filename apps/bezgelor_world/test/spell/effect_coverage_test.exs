defmodule BezgelorWorld.Spell.EffectCoverageTest do
  @moduledoc """
  Spell effect coverage of every class's level 1-15 kit (Spell.EffectCoverage).
  `COVERAGE=1 mix test test/spell/effect_coverage_test.exs` prints the table
  (docs/research/2026-10-10-spell-effects.md quotes it).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.EffectCoverage

  @classes [{1, "Warrior"}, {2, "Engineer"}, {3, "Esper"}, {4, "Medic"}, {5, "Stalker"}, {7, "Spellslinger"}]

  test "the kits' closures reach their proxies, thresholds, alternates and designed links" do
    engineer = EffectCoverage.class_kit(2)
    # Pulse Blast's and Volatile Injection's designed links.
    assert 42148 in engineer and 78061 in engineer
    # Volatile Injection's periodic proxy (dataBits01).
    assert 42145 in engineer

    slinger = EffectCoverage.class_kit(7)
    # Quick Draw's surged version (spell4IdMechanicAlternateSpell).
    assert 76002 in slinger
  end

  test "only Assassinate's displayed Tier 8 reaches the killing-blow refill" do
    assert 54_652 in EffectCoverage.closure([49_058])
    refute 54_652 in EffectCoverage.closure([49_057])
  end

  test "types the caster dispatches count as handled (telemetry and the portal)" do
    # HousingTeleport, HousingEscape, TitleGrant, LearnDyeColor, UnlockPetFlair,
    # UnlockVanityPet, SummonVanityPet: Caster.run_effect/6 handles them; the
    # semantic registry's generalisation test found them counted as unhandled.
    for type <- [0x16, 0x74, 0x42, 0x6E, 0x7B, 0x88, 0x89] do
      assert EffectCoverage.outcome(%{effectType: type, dataBits00: 1}) == :handled, "type #{type}"
    end

    # DamageShields dispatches a shield drain on the wearer of an imbued item.
    assert EffectCoverage.outcome(%{effectType: 0x8A}) == :handled

    # DistributedDamage (Warrior Rive): Caster.dispatch_effect/6 deals it as a shared Damage.
    assert EffectCoverage.outcome(%{effectType: 0x21, dataBits00: 1_065_353_216}) == :handled
  end

  test "every class's level 1-15 kit: no more than a few unhandled rows" do
    rows =
      for {class, name} <- @classes do
        c = EffectCoverage.coverage(EffectCoverage.class_kit(class))

        unhandled =
          for {type, outcomes} <- c.by_type, n = Map.get(outcomes, :unhandled, 0), n > 0, do: {type, n}

        {name, c, Enum.sort_by(unhandled, &(-elem(&1, 1)))}
      end

    if System.get_env("COVERAGE") do
      IO.puts("\nclass | rows | handled | visual | unhandled | unhandled types (type x rows)")

      for {name, c, unhandled} <- rows do
        IO.puts(
          "#{name} | #{c.rows} | #{c.handled} | #{c.visual} | #{c.unhandled} | " <>
            Enum.map_join(unhandled, ", ", fn {t, n} -> "#{t}x#{n}" end)
        )
      end

      total = Enum.reduce(rows, %{rows: 0, handled: 0, visual: 0, unhandled: 0}, fn {_, c, _}, acc ->
        %{rows: acc.rows + c.rows, handled: acc.handled + c.handled, visual: acc.visual + c.visual, unhandled: acc.unhandled + c.unhandled}
      end)

      IO.puts("total | #{total.rows} | #{total.handled} | #{total.visual} | #{total.unhandled}")
    end

    for {name, c, _} <- rows do
      assert c.unhandled * 10 <= c.rows, "#{name}: #{c.unhandled} of #{c.rows} rows unhandled"
    end
  end
end
