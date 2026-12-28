defmodule BezgelorWorld.Spell.VitalTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Vital

  # Warrior: ResourceMax1 (property 10) = 1000.
  @warrior %{10 => 1000.0}

  test "Kinetic Energy (Resource1) is Stat 3, capped by property 10" do
    assert {:ok, 6, 3, 10} = Vital.resource(6)
    assert :error = Vital.resource(1)
  end

  test "modify adds, clamps to 0..max and reports the stat to send" do
    assert {:changed, %{6 => 180.0}, 3, 180.0} = Vital.modify(%{}, @warrior, 6, 180)
    assert {:changed, %{6 => 1000.0}, 3, 1000.0} = Vital.modify(%{6 => 900.0}, @warrior, 6, 180)
    assert :unchanged = Vital.modify(%{6 => 1000.0}, @warrior, 6, 180)
    # Drain ticks (Augmented Blade: -5) stop at 0.
    assert {:changed, %{6 => +0.0}, 3, +0.0} =
             Vital.modify(%{6 => 3.0}, @warrior, 6, Vital.signed(4_294_967_291))

    # Not a class resource.
    assert :unchanged = Vital.modify(%{}, @warrior, 1, 50)
  end

  test "VitalModifier amounts are signed 32-bit" do
    assert Vital.signed(180) == 180
    assert Vital.signed(4_294_967_291) == -5
    assert Vital.signed(nil) == 0
  end

  test "dataBits05 is a share of the maximum only without a fixed amount" do
    bits = fn value ->
      <<bits::unsigned-32>> = <<value::float-32>>
      bits
    end

    assert_in_delta Vital.max_share(%{dataBits00: 15, dataBits05: bits.(0.04)}), 0.04, 1.0e-6
    assert_in_delta Vital.max_share(%{dataBits00: 1, dataBits05: bits.(-0.025)}), -0.025, 1.0e-6
    assert Vital.max_share(%{dataBits00: 8, dataBits05: bits.(-1.0)}) == -1.0
    # 100.0 is full as a share and as a percentage; 10.0 and 20.0 are not the same in both.
    assert Vital.max_share(%{dataBits00: 15, dataBits05: bits.(100.0)}) == 1.0
    assert Vital.max_share(%{dataBits00: 15, dataBits05: bits.(10.0)}) == nil
    assert Vital.max_share(%{dataBits00: 15, dataBits05: bits.(20.0)}) == nil

    # A fixed amount (Sprint's drain, a builder's gain) stays the amount.
    for share <- [1.0, 60.0, 100.0] do
      assert Vital.max_share(%{dataBits00: 6, dataBits01: 5, dataBits05: bits.(share)}) == nil
    end

    assert Vital.max_share(%{dataBits00: 6, dataBits01: 180}) == nil
    assert Vital.max_share(%{dataBits00: 6}) == nil
  end

  test "absolute and percent requirements compare below, at and above the threshold" do
    for {eval, expected} <- [
          {0, [false, true, false]},
          {1, [false, false, true]},
          {2, [false, true, true]},
          {3, [true, false, false]},
          {4, [true, true, false]}
        ] do
      for {comparison, threshold} <- [{eval, 250}, {eval + 5, 50}] do
        results =
          for current <- [249.0, 250.0, 251.0] do
            unit = %{vitals: %{6 => current}, properties: %{10 => 500}}
            Vital.check_requirements(unit, [[6, threshold, comparison]])
          end

        assert results == Enum.map(expected, &if(&1, do: :ok, else: {:error, 6}))
      end
    end
  end

  test "health and shield requirements use the unit's own maximums" do
    unit = %{health: 300, max_health: 600, shield: 20, max_shield: 100}

    assert :ok = Vital.check_requirements(unit, [[1, 50, 7], [3, 20, 5]])
    assert {:error, 1} = Vital.check_requirements(unit, [[1, 50, 6]])
    assert {:error, 3} = Vital.check_requirements(unit, [[3, 20, 8]])
    assert Vital.cast_result(1) == 0x2C
    assert Vital.cast_result(3) == 0xB0
  end

  test "requirements skip unknown modes and unavailable values" do
    assert :ok = Vital.check_requirements(%{}, [[6, 100, 10], [6, 100, 7], [20, 1, 2]])
    assert :ok = Vital.check_requirements(%{}, [])
    assert Vital.cast_result(6) == 0x33
    assert Vital.cast_result(20) == 0xAF
  end

  test "legacy casting data keeps the old minimum but does not enforce newly decoded comparisons" do
    low = %{vitals: %{6 => 249}, properties: @warrior}
    threshold = %{low | vitals: %{6 => 250}}

    assert :ok = Vital.check_requirements(low, [[6, 250, 1], [6, 50, 7]], :legacy)
    assert {:error, 6} = Vital.check_requirements(low, [[6, 250, 2]], :legacy)
    assert :ok = Vital.check_requirements(threshold, [[6, 250, 2]], :legacy)
  end

  # -- other classes (Class.vitalEnumResource aliases, costs, regen) -----------

  test "class vitals resolve to their resource slot (Class.vitalEnumResource)" do
    # Medic Actuator (18) is slot 1 = Resource1 (6): Stat 3, ResourceMax_1 (10).
    assert {:ok, 6, 3, 10} = Vital.resource(18, 4)
    # Stalker Suit Power (12) is slot 3 = Resource3 (8): Stat 5, property 12.
    assert {:ok, 8, 5, 12} = Vital.resource(12, 5)
    # Spellslinger Spell Surge (19) is slot 4 = Resource4 (9): Stat 6, property 13.
    assert {:ok, 9, 6, 13} = Vital.resource(19, 7)
    # Engineer Volatility (26) is slot 1.
    assert {:ok, 6, 3, 10} = Vital.resource(26, 2)
    # Focus is Stat 1, capped by BaseFocusPool (5).
    assert {:ok, 15, 1, 5} = Vital.resource(15, 3)
    # A Medic has no Suit Power.
    assert :error = Vital.resource(12, 4)

    # A Medic's Actuators read the same whichever vital names them.
    medic = %{class: 4, vitals: %{6 => 2.0}}
    assert Vital.value(medic, 18) == 2.0
    assert Vital.value(medic, 6) == 2.0
  end

  test "cast results name the class's resource slot" do
    assert Vital.cast_result(18, 4) == 0x33
    assert Vital.cast_result(12, 5) == 0x35
    assert Vital.cast_result(15, 3) == 0xA7
  end

  test "innate costs come from Spell4 (Spell4Casting.json)" do
    # Gamma Rays: 2 Actuators (18). Mind Burst: 1 Psi Point, EMM 4.
    assert [%{vital: 18, amount: 2, emm: 0}] = Vital.costs(29874)
    assert [%{vital: 6, amount: 1, emm: 4}] = Vital.costs(32809)
    # Reverie: 1 Psi Point (EMM 7) and 89 Focus.
    assert [%{vital: 6, amount: 1, emm: 7}, %{vital: 15, amount: 89, emm: 0}] = Vital.costs(33181)
    assert [] = Vital.costs(32078)
  end

  test "an EMM cost spends up to its extra and picks effects by it" do
    costs = Vital.costs(32809)
    esper = fn psi -> %{class: 3, vitals: %{6 => psi}} end

    assert {:error, 6} = Vital.check_costs(esper.(0.0), costs)
    assert {[{6, 1}], 0} = Vital.spend(esper.(1.0), costs)
    assert {[{6, 3}], 2} = Vital.spend(esper.(3.0), costs)
    # Five Psi Points: 1 + the most extra (4).
    assert {[{6, 5}], 4} = Vital.spend(esper.(5.0), costs)

    assert Vital.emm_applies?(%{emmValue: 2}, 2)
    refute Vital.emm_applies?(%{emmValue: 2}, 3)
    assert Vital.emm_applies?(%{emmComparison: 1, emmValue: 2}, 3)
    # No EMM cost: every effect applies.
    assert Vital.emm_applies?(%{emmValue: 4}, nil)
  end

  test "regenerating resources start full and refill per second" do
    # Endurance and Dash (every class) are full here: only the class resource moves.
    full = %{5 => 500.0, 16 => 200.0}
    stalker = BezgelorWorld.Spell.PlayerProperties.base(5, 3)
    assert %{8 => 100.0} = Vital.initial(stalker)
    # 7% of 100 per second (retail's 7 Suit Power a second, #2530).
    assert [{8, delta}] = Vital.regen(Map.put(full, 8, 50.0), stalker, true, 1000)
    assert_in_delta delta, 7.0, 0.001
    assert [] = Vital.regen(Map.put(full, 8, 100.0), stalker, true, 1000)

    esper = BezgelorWorld.Spell.PlayerProperties.base(3, 3)
    assert %{15 => 1000.0} = Vital.initial(esper)
    assert [{15, focus}] = Vital.regen(Map.put(full, 15, 0.0), esper, false, 1000)
    assert_in_delta focus, 11.0, 0.001

    # Warriors have no class resource that regenerates (Kinetic Energy only
    # drains); only the sprint meter and Dash.
    assert Vital.initial(BezgelorWorld.Spell.PlayerProperties.base(1, 3)) == full
  end

  # Client text 500710 (the Medic resource): Actuators "start full and
  # regenerate while out of combat". Vital 6 is Resource1 for every class; only
  # a Medic's Resource1 is the Actuator (Class.vitalEnumResource01 = 18).
  test "a Medic's Actuators start full and come back out of combat, not in it" do
    medic = BezgelorWorld.Spell.PlayerProperties.base(4, 1)
    assert Vital.initial(medic, 4)[6] == 4.0
    # Without the class id it is just Resource1, which starts at 0, and so do
    # the other classes' Resource1 builders.
    refute Map.has_key?(Vital.initial(medic), 6)
    refute Map.has_key?(Vital.initial(BezgelorWorld.Spell.PlayerProperties.base(1, 1), 1), 6)
    refute Map.has_key?(Vital.initial(BezgelorWorld.Spell.PlayerProperties.base(3, 1), 3), 6)

    actuators = fn vitals, in_combat, ms, class ->
      for {6, delta} <- Vital.regen(vitals, medic, in_combat, ms, [], class), do: delta
    end

    # One Actuator per 1.5 s out of combat (a designed rate), none in combat.
    assert actuators.(%{6 => 0.0}, false, 1_500, 4) == [1.0]
    assert [delta] = actuators.(%{6 => 0.0}, false, 1_000, 4)
    assert_in_delta delta, 2 / 3, 0.001
    # Stops at the maximum.
    assert actuators.(%{6 => 3.0}, false, 1_500, 4) == [1.0]
    assert actuators.(%{6 => 4.0}, false, 1_500, 4) == []
    assert actuators.(%{6 => 1.0}, true, 1_500, 4) == []
    # Another class's Resource1 does not regenerate.
    warrior = BezgelorWorld.Spell.PlayerProperties.base(1, 1)
    assert [] = for({6, delta} <- Vital.regen(%{6 => 1.0}, warrior, false, 1_500, [], 1), do: delta)
  end

  # The zone regenerates once a second, so a Medic gets 2/3 of an Actuator per
  # tick. Refilling to 2.67, casting Gamma Rays (2 Actuators) and refilling two
  # more ticks left 1.9999999999999996 on the server, which the float32 stat
  # update shows the client as 2.0: two full cubes (the client's
  # ClassResources.lua lights cube n when GetResource(1) >= n), yet the cast
  # failed with "Not enough Actuators".
  test "a resource is kept as the client is sent it, so full cubes can be spent" do
    medic = BezgelorWorld.Spell.PlayerProperties.base(4, 1)

    # One zone tick of the Actuators alone, as `PlayerResources.regen/5` applies it.
    tick = fn vitals ->
      regen = Vital.regen(vitals, medic, false, 1_000, [], 4)
      {6, delta} = List.keyfind(regen, 6, 0)
      {:changed, vitals, _stat, _value} = Vital.modify(vitals, medic, 6, delta, 4)
      vitals
    end

    vitals = Enum.reduce(1..4, %{6 => 0.0}, fn _, vitals -> tick.(vitals) end)
    {:changed, vitals, _stat, _value} = Vital.modify(vitals, medic, 18, -2, 4)
    vitals = vitals |> tick.() |> tick.()

    # What the server holds is what the client was sent: two full cubes...
    assert vitals[6] == Vital.as_sent(vitals[6])
    assert vitals[6] == 2.0
    # ...which pay for Gamma Rays.
    assert Vital.check_costs(%{class: 4, vitals: vitals}, Vital.costs(29874)) == :ok
  end
end
