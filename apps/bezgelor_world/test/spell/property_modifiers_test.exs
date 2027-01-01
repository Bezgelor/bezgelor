defmodule BezgelorWorld.Spell.PropertyModifiersTest do
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Spell.PropertyModifiers

  defp bits(f), do: :binary.decode_unsigned(<<f::float-32>>)

  defp aura(fields), do: %{modifier: PropertyModifiers.from_effect(fields)}

  test "flat, percentage and per-level modifiers, highest priority first" do
    # Property 35 (AssaultRating)
    flat = aura(%{dataBits00: 35, dataBits01: 1, dataBits03: bits(50.0)})
    pct = aura(%{dataBits00: 35, dataBits01: 2, dataBits02: bits(1.5)})
    level = aura(%{dataBits00: 35, dataBits01: 0, dataBits04: bits(2.0)})

    # Priority 2 (x1.5) first, then +50, then +2 per level (level 3).
    assert %{35 => 206.0} = PropertyModifiers.apply(%{35 => 100.0}, [flat, pct, level], 3)
  end

  test "auras without modifiers and absent properties (defaults) are handled" do
    assert PropertyModifiers.apply(%{1 => 5.0}, [%{cc_state: 8}], 1) == %{1 => 5.0}

    m = aura(%{dataBits00: 7, dataBits03: bits(10.0)})
    assert %{7 => 110.0} = PropertyModifiers.apply(%{}, [m], 1, fn 7 -> 100.0 end)
  end

  describe "stacks (#1314)" do
    # the Explorer Trailblazing buff 46279: run speed x1.3 per stack, up to five stacks
    defp stacked(spell4_id, stacks),
      do:
        aura(%{dataBits00: 100, dataBits02: bits(1.3)})
        |> Map.merge(%{spell4_id: spell4_id, stacks: stacks})

    test "the Trailblazing buff adds its percentage once per stack" do
      assert %{100 => v1} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(46_279, 1)], 1)
      assert %{100 => v3} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(46_279, 3)], 1)
      assert_in_delta v1, 1.3, 1.0e-5
      assert_in_delta v3, 1.9, 1.0e-5
    end

    test "other spells keep one application of their modifier unless the switch says all" do
      assert %{100 => v} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(1_234, 3)], 1)
      assert_in_delta v, 1.3, 1.0e-5

      Application.put_env(:bezgelor_world, :stack_property_modifiers, :all)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :stack_property_modifiers) end)

      assert %{100 => v} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(1_234, 3)], 1)
      assert_in_delta v, 1.9, 1.0e-5
    end
  end

  test "rating conversion adds the modified source without subtracting it" do
    row = %{id: 157_947, effectType: 145, dataBits00: 47, dataBits01: 60, dataBits02: bits(0.5)}
    conversion = %{modifier: PropertyModifiers.conversion_from_effect(row)}
    source_buff = aura(%{dataBits00: 47, dataBits03: bits(50.0)})
    base = %{47 => 100.0, 60 => 20.0}

    assert PropertyModifiers.apply(base, [conversion, source_buff], 50) == %{
             47 => 150.0,
             60 => 95.0
           }

    assert PropertyModifiers.apply(base, [source_buff, conversion], 50) == %{
             47 => 150.0,
             60 => 95.0
           }

    assert PropertyModifiers.apply(base, [source_buff], 50) == %{47 => 150.0, 60 => 20.0}
    assert PropertyModifiers.conversion_from_effect(%{row | id: 228_153}) == nil
  end

  test "tank Strikethrough adds unrounded Support Power at the row's priority" do
    effect = %{
      id: 220_114,
      dataBits00: 32,
      dataBits01: 3,
      parameterType00: 13,
      parameterValue00: 0.8
    }

    caster = %{properties: %{36 => 251.0}}
    tank = %{modifier: PropertyModifiers.from_effect(effect, caster)}
    strikethrough = aura(%{dataBits00: 32, dataBits01: 1, dataBits02: bits(2.0)})
    properties = %{32 => 10.0}

    # 251 rating gives 62.75 power and +50.2 rating, then the lower-priority multiplier applies.
    result = PropertyModifiers.apply(properties, [strikethrough, tank], 15)
    assert_in_delta result[32], 120.4, 0.0001

    other = %{modifier: PropertyModifiers.from_effect(%{effect | id: 1}, caster)}
    assert PropertyModifiers.apply(properties, [other], 15)[32] == 10.0
  end
end

defmodule BezgelorWorld.Spell.ClassStackPropertyModifiersTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.PropertyModifiers

  # Build 16042 per-stack tooltip amounts, not values derived from the tested rows.
  @flat [
    {91_462, 102, 0.01},
    {96_025, 122, 0.04},
    {135_046, 141, 0.025},
    {135_127, 143, 0.025},
    {138_554, 143, 0.01},
    {138_560, 143, 0.02},
    {138_561, 143, 0.03},
    {145_187, 12, 2.0},
    {147_246, 142, 0.015},
    {147_783, 122, 0.025},
    {148_125, 100, 0.075},
    {148_057, 141, 0.02},
    {148_058, 142, 0.02},
    {148_059, 143, 0.02},
    {149_167, 102, 0.03},
    {178_585, 142, 0.025},
    {209_925, 141, 0.05},
    {209_926, 142, 0.05},
    {209_927, 143, 0.05},
    {229_864, 141, 0.03},
    {229_865, 142, 0.03},
    {229_866, 143, 0.03},
    {229_930, 101, 0.075},
    {231_832, 136, -0.04},
    {231_836, 136, -0.04},
    {231_841, 136, -0.04}
  ]
  @multiplier [
    {137_162, 42, 0.025},
    {137_224, 35, 0.015},
    {137_226, 36, 0.015},
    {219_304, 138, 0.01},
    {221_395, 36, 0.15}
  ]

  for {mode, rows} <- [flat: @flat, multiplier: @multiplier],
      {effect_id, property, amount} <- rows do
    test "effect #{effect_id} applies its #{mode} amount per stack" do
      effect_id = unquote(effect_id)
      property = unquote(property)
      amount = unquote(amount)
      multiplier? = unquote(mode == :multiplier)
      base = if multiplier?, do: 100.0, else: 1.0
      change = if multiplier?, do: base * amount, else: amount

      for stacks <- [1, 2, 1] do
        aura = modifier(effect_id, stacks)
        result = PropertyModifiers.apply(%{property => base}, [aura], 50)
        assert_in_delta result[property], base + stacks * change, 0.0001
      end
    end
  end

  test "a count by itself does not opt an unverified modifier into per-stack scaling" do
    # Indomitable's tooltip gives the armor amount but not its stack formula.
    assert PropertyModifiers.apply(%{42 => 100.0}, [modifier(148_140, 3)], 50) ==
             PropertyModifiers.apply(%{42 => 100.0}, [modifier(148_140, 1)], 50)
  end

  test "Core Damage's row does not opt in the similar flat row no AMP grants" do
    # 147242 (Spell4 60801) is the same Tech Damage buff at 1%; the AMP's augment casts 60803 (row 147246).
    assert %{142 => value} = PropertyModifiers.apply(%{142 => 1.0}, [modifier(147_242, 4)], 50)
    assert_in_delta value, 1.01, 0.0001
  end

  test "Atomic Rush's rows do not opt in another Cooldown Reduction row" do
    # 137190's tooltip (551334) names one amount and no stacks.
    assert %{136 => one} = PropertyModifiers.apply(%{136 => 1.0}, [modifier(137_190, 1)], 50)
    assert one < 1.0
    assert %{136 => ^one} = PropertyModifiers.apply(%{136 => 1.0}, [modifier(137_190, 2)], 50)
  end

  defp modifier(effect_id, stacks) do
    {:ok, row} = Store.get(:spell4_effects, effect_id)
    %{effect_id: effect_id, stacks: stacks, modifier: PropertyModifiers.from_effect(row)}
  end
end
