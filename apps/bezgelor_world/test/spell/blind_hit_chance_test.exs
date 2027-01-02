defmodule BezgelorWorld.Spell.BlindHitChanceTest do
  @moduledoc """
  A Blind (CCState 15) lowers its holder's Hit Chance by the amount of its own row (GitHub #2911): the
  CCStateSet effect names a CCStateAdditionalData row in `dataBits07`, whose `dataFloat00` the tooltips
  print ("Blind: Hinders vision and reduces Hit Chance by $(cc=138084.dataFloat00pct)", text 508511;
  "increases chance to be Deflected by $(cc=110721.dataFloat00pct)", text 444374).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, DamageCalculator, Unit}

  # Spell4, its Blind's Spell4Effects row, the CCStateAdditionalData row and its amount.
  @blinds [
    {57_712, 138_084, 19, 0.2},
    {44_620, 102_932, 123, 0.2},
    {71_450, 183_318, 178, 0.5},
    {36_229, 74_940, 136, 1.0}
  ]

  @source %{
    guid: 0x2000_0001,
    type: :player,
    entity_type: 20,
    faction: 166,
    level: 50,
    health: 1_000,
    max_health: 1_000,
    alive?: true,
    shield: 0,
    max_shield: 0,
    # No Deflect Chance of its own.
    properties: %{101 => 0.0}
  }
  @creature %{
    guid: 0x4000_0001,
    creature_id: nil,
    faction: 171,
    level: 50,
    health: 1_000,
    max_health: 1_000,
    position: {0.0, 0.0, 0.0},
    rotation: {0.0, 0.0, 0.0},
    # No Strikethrough.
    properties: %{104 => 0.0}
  }
  @damage %{
    effectType: 8,
    damageType: 1,
    dataBits00: 1_065_353_216,
    parameterType00: 10,
    parameterValue00: 4.0
  }

  test "the client's rows: each Blind names an amount of its own" do
    for {spell, row, data, amount} <- @blinds do
      assert %{effectType: 4, dataBits00: 15, dataBits07: ^data} = effect(spell, row)
      assert %{ccStatesId: 15, dataFloat00: share} = Store.cc_state_additional_data(data)
      assert_in_delta share, amount, 0.000_001
    end
  end

  test "a Blinded creature's attacks are deflected that much more often, until the Blind ends" do
    now = System.monotonic_time(:millisecond)

    for {spell, row, _data, amount} <- @blinds do
      aura = blind(spell, row)
      attacker = creature([aura], now)
      last = now + aura.duration - 1
      threshold = round(amount * 10_000)

      assert attack(attacker, threshold, last) == :deflect,
             "Blind #{spell} did not take #{amount} from the Hit Chance"

      if amount < 1.0, do: assert(attack(attacker, threshold + 1, last) == :hit)
      assert attack(attacker, 1, now + aura.duration) == :hit, "Blind #{spell} outlived its time"
    end

    assert attack(creature([], now), 1, now) == :hit
  end

  test "the Blind adds to the victim's Deflect Chance, and Strikethrough does not reduce it" do
    now = System.monotonic_time(:millisecond)
    blinded = creature([blind(57_712, 138_084)], now)
    dodgy = put_in(@source.properties[101], 0.1)

    assert attack(blinded, 3_000, now, dodgy) == :deflect
    assert attack(blinded, 3_001, now, dodgy) == :hit

    striker = put_in(blinded.properties[104], 0.5)
    assert attack(striker, 2_000, now, dodgy) == :deflect
    assert attack(striker, 2_001, now, dodgy) == :hit
  end

  test "of two Blinds the stronger counts, and the other once that has ended" do
    now = System.monotonic_time(:millisecond)
    weak = %{blind(44_620, 102_932) | effect_unique_id: 1}
    strong = %{blind(71_450, 183_318) | effect_unique_id: 2}
    assert strong.duration < weak.duration
    attacker = creature([weak, strong], now)

    assert attack(attacker, 5_000, now) == :deflect
    assert attack(attacker, 5_001, now) == :hit
    assert attack(attacker, 2_000, now + strong.duration) == :deflect
    assert attack(attacker, 2_001, now + strong.duration) == :hit
  end

  test "a Blind and Blunder both count" do
    now = System.monotonic_time(:millisecond)
    blinded = creature([blind(57_712, 138_084)], now) |> Map.put(:deflected_chance, 0.15)

    assert attack(blinded, 3_500, now) == :deflect
    assert attack(blinded, 3_501, now) == :hit
  end

  test "a hit that cannot be deflected lands through a Blind of 100%" do
    now = System.monotonic_time(:millisecond)
    blinded = creature([blind(36_229, 74_940)], now)

    assert {:hit, _} =
             DamageCalculator.calculate(blinded, @source, @damage,
               random: rolls(1),
               now: now,
               no_deflect: true
             )
  end

  test "a Blind whose row names no amount takes none" do
    now = System.monotonic_time(:millisecond)
    # The Hobo Train's "Blind Drunk".
    row = effect(47_135, 110_505)
    assert row.dataBits00 == 15
    assert Map.get(row, :dataBits07, 0) in [nil, 0]

    assert %{cc_state: 15} = aura = blind(47_135, 110_505)
    assert attack(creature([aura], now), 1, now) == :hit
  end

  test "an amount of another state's row is no Blind's" do
    now = System.monotonic_time(:millisecond)
    # CCStateAdditionalData 8 is a Snare's 20%.
    assert %{ccStatesId: 21, dataFloat00: snare} = Store.cc_state_additional_data(8)
    assert_in_delta snare, 0.2, 0.000_001

    for overrides <- [%{dataBits00: 21, dataBits07: 8}, %{dataBits07: 8}] do
      aura = blind(57_712, 138_084, overrides)
      assert attack(creature([aura], now), 1, now) == :hit
    end
  end

  test "damage over time asks whether its caster is Blinded now, not when it was cast" do
    now = System.monotonic_time(:millisecond)
    plain = creature([], now)
    blinded = creature([blind(36_229, 74_940)], now)

    tick = fn cast_as, live ->
      dot = %{
        effect_unique_id: 1,
        periodic: %{kind: :damage, effect: @damage, spell4: %{id: 1}, caster: cast_as}
      }

      opts = [random: rolls(9_999), now: now, blinds: Map.get(live, :blinds, [])]
      actions = Caster.periodic_tick(dot, @source, opts)
      if Enum.any?(actions, &match?({:damage, _, _, _}, &1)), do: :hit, else: :deflect
    end

    assert tick.(plain, plain) == :hit
    assert tick.(plain, blinded) == :deflect
    assert tick.(blinded, plain) == :hit
  end

  defp effect(spell, row), do: Enum.find(Store.get_spell4_effects(spell), &(&1.id == row))

  # The aura the effect row puts on the creature.
  defp blind(spell_id, row, overrides \\ %{}) do
    {:ok, spell} = Store.get(:spells, spell_id)
    target = %{unit: creature([], 0), effects: []}
    effect = Map.merge(effect(spell_id, row), overrides)

    assert {_, [{:apply_aura, _, aura}], []} =
             AuraEffects.apply(effect, 1, target, 0, spell, @source, {[target], [], []})

    aura
  end

  defp creature(auras, now) do
    auras =
      Enum.reduce(auras, %{}, fn aura, held ->
        {held, _} = Auras.add(held, aura, now)
        held
      end)

    Unit.from_creature(%{entity: @creature, ai: %{state: :idle}, auras: auras})
  end

  defp attack(attacker, roll, now, victim \\ @source) do
    case DamageCalculator.calculate(attacker, victim, @damage, random: rolls(roll), now: now) do
      :deflect -> :deflect
      {:hit, _} -> :hit
    end
  end

  defp rolls(chance) do
    fn
      95, 103 -> 100
      1, 10_000 -> chance
    end
  end
end
