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

    test "the Cloudblazing buff stacks its two speeds and its jump height, not its gravity" do
      # Spell4 70728 is "x5 Stackable Jump Buff"; its jump row is x1.05, the x1 buff's (47899) x2.0.
      # "Increases run speed by 20% and mount speed by 10% (stacks up to 5 times). Also increases jump height."
      effects =
        if BezgelorData.DataDir.available?() do
          BezgelorData.Store.get_spell4_effects(70_728)
        else
          # Exercise the same stack rules without the client tables. A missing
          # effect in a real extraction must still fail the assertions below.
          for {property, scale} <- [{100, 1.2}, {191, 1.1}, {129, 1.05}, {130, 0.7}] do
            %{id: 0, effectType: 11, dataBits00: property, dataBits02: bits(scale)}
          end
        end

      auras = fn stacks ->
        for effect <- effects, effect.effectType == 11 do
          %{
            modifier: PropertyModifiers.from_effect(effect),
            effect_id: effect.id,
            spell4_id: 70_728,
            stacks: stacks
          }
        end
      end

      base = %{100 => 1.0, 191 => 1.0, 129 => 1.0, 130 => 1.0}
      one = PropertyModifiers.apply(base, auras.(1), 1)
      five = PropertyModifiers.apply(base, auras.(5), 1)

      assert_in_delta one[100], 1.2, 1.0e-5
      assert_in_delta one[191], 1.1, 1.0e-5
      assert_in_delta five[100], 2.0, 1.0e-5
      assert_in_delta five[191], 1.5, 1.0e-5
      assert_in_delta one[129], 1.05, 1.0e-5
      assert_in_delta five[129], 1.25, 1.0e-5
      assert_in_delta one[130], 0.7, 1.0e-5
      assert five[130] == one[130]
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

  # {row, property, amount per stack, stack cap}: the abilities whose stacks were left out of the old list.
  @compounded [
    {149_377, 36, 1.01, 7},
    {200_749, 143, 1.05, 3},
    {148_140, 42, 1.025, 5},
    {148_173, 35, 1.07, 3},
    {147_120, 142, 1.03, 5}
  ]
  @added [{138_261, 127, 0.08, 3}, {220_105, 196, 0.025, 3}, {147_880, 163, 0.02, 3}]

  for {row, property, factor, cap} <- @compounded do
    test "effect #{row} multiplies its property by #{factor} for each stack" do
      for n <- 1..unquote(cap) do
        aura = modifier(unquote(row), n)
        result = PropertyModifiers.apply(%{unquote(property) => 1000.0}, [aura], 50)
        assert_in_delta result[unquote(property)], 1000.0 * :math.pow(unquote(factor), n), 0.01
      end
    end
  end

  for {row, property, amount, cap} <- @added do
    test "effect #{row} adds #{amount} for each stack" do
      for n <- 1..unquote(cap) do
        aura = modifier(unquote(row), n)
        result = PropertyModifiers.apply(%{unquote(property) => 1.0}, [aura], 50)
        assert_in_delta result[unquote(property)], 1.0 + unquote(amount) * n, 0.0001
      end
    end
  end

  test "Holy Roller's stacks give the Support Power the retail logs show" do
    # WildStar Logs, a Spellslinger with 5915 Support Power, the median at each stack count (each point of the
    # log is a whole number).
    for {stacks, logged} <- [{1, 5974}, {3, 6094}, {5, 6217}, {7, 6342}] do
      result = PropertyModifiers.apply(%{36 => 5915.0}, [modifier(149_377, stacks)], 50)
      assert_in_delta result[36], logged, 1.0
    end
  end

  test "each new stack, and the end of them all, names the property the client is sent" do
    alias BezgelorWorld.Zone.{PlayerAuras, PlayerResources}
    {:ok, row} = Store.get(:spell4_effects, 149_377)
    info = %{character: %{level: 50}, properties: %{36 => 1000.0}}

    buff = fn cast ->
      %{
        effect_unique_id: cast,
        effect_id: row.id,
        spell4_id: 61_352,
        type: 11,
        cc_state: nil,
        caster_guid: 1,
        cast_id: cast,
        duration: 10_000,
        modifier: PropertyModifiers.from_effect(row)
      }
    end

    info =
      Enum.reduce(1..3, info, fn cast, info ->
        {info, _packets, changes} = PlayerAuras.apply(info, 1, buff.(cast), cast * 1_000)
        assert changes.properties == [36]

        assert_in_delta PlayerResources.effective_properties(info)[36],
                        1000.0 * :math.pow(1.01, cast),
                        0.01

        info
      end)

    # One timer for all the stacks: they end together 10 s after the last.
    assert {^info, [], _} = PlayerAuras.expire(info, 1, 12_999)
    assert {ended, _, %{properties: [36]}} = PlayerAuras.expire(info, 1, 13_000)
    assert PlayerResources.effective_properties(ended)[36] == 1000.0
  end

  test "the rows of creatures' and instances' spells keep one application's amount until they are measured" do
    # Static Field (40599), Stacking Buff (62940), Melt Armor (50233), Acid Etched (73181), Freezing Blast (88195): their
    # texts name an amount for each stack, and designed_stacking_modifiers.json marks them as held.
    for {row, property} <- [
          {158_490, 159},
          {158_491, 160},
          {158_492, 161},
          {154_975, 159},
          {119_509, 42},
          {189_470, 42},
          {230_841, 100}
        ] do
      refute BezgelorWorld.Spell.StackingModifiers.grows?(row)
      one = PropertyModifiers.apply(%{property => 1.0}, [modifier(row, 1)], 50)[property]
      four = PropertyModifiers.apply(%{property => 1.0}, [modifier(row, 4)], 50)[property]
      assert one != 1.0
      assert four == one
    end
  end

  test "a held row is left out, the others are read" do
    rows = [%{"effect_id" => 1}, %{"effect_id" => 2, "held" => true}]
    assert BezgelorWorld.Spell.StackingModifiers.parse(%{"modifiers" => rows}) == MapSet.new([1])
  end

  test "a stack count without a tooltip that names stacks leaves the modifier as it is" do
    # Overload's Threat (199168) has a sentence of its own, without "per stack", beside the damage taken that has it.
    for {row, property} <- [{199_168, 132}, {137_190, 136}] do
      assert PropertyModifiers.apply(%{property => 1.0}, [modifier(row, 3)], 50) ==
               PropertyModifiers.apply(%{property => 1.0}, [modifier(row, 1)], 50)
    end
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
