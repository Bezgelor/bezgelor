defmodule BezgelorWorld.Spell.SpellModificationTest do
  @moduledoc """
  ModifySpell (effect 55) through Spell4Modification, as the client of build 16042 folds it
  (0x1403d4210, the delta of each row 0x1403d6d70; `Spell.SpellModification`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, SpellModification, Vital}

  defp mod(param, type, data, priority \\ 0) do
    [d0, d1, d2, d3] = data

    %{
      modificationParameterEnum: param,
      modificationTypeEnum: type,
      priority: priority,
      data00: d0,
      data01: d1,
      data02: d2,
      data03: d3
    }
  end

  describe "value/3, the client's fold" do
    test "type 0 with data03 lowers, not below data02" do
      # Bio Shell's "is now instant": 1900 ms, -3000 ms, not below 0.
      assert SpellModification.value([mod(0, 0, [1.0, -3000.0, 0.0, 1.0])], 0, 1900) == 0
      # Crisis Wave's second use: 1250 ms, -1250.
      assert SpellModification.value([mod(0, 0, [1.0, -1250.0, 0.0, 1.0])], 0, 1250) == 0
      # The Path action cooldown: 0.83 of the base.
      assert SpellModification.value([mod(3, 0, [0.83, 0.0, 0.0, 1.0])], 3, 10_000) == 8300
      # Set to nothing: 0 x base.
      assert SpellModification.value([mod(0, 0, [0.0, 0.0, 0.0, 1.0])], 0, 1250) == 0
    end

    test "a lowering row never raises" do
      assert SpellModification.value([mod(8, 0, [1.0, 5.0, 0.0, 1.0])], 8, 15) == 15
    end

    test "type 0 without data03 raises, not above data02" do
      # Neutralize's debuff: +5 Suit Power, cap 1000.
      assert SpellModification.value([mod(8, 0, [1.0, 5.0, 1000.0, 0.0])], 8, 15) == 20
      # Concussive Kicks' row: +15, not above 15.
      assert SpellModification.value([mod(8, 0, [1.0, 15.0, 15.0, 0.0])], 8, 10) == 15
      # A raising row never lowers.
      assert SpellModification.value([mod(8, 0, [1.0, -5.0, 1000.0, 0.0])], 8, 15) == 15
    end

    test "type 1 multiplies the running value, bounded by data01" do
      # Thresher's tier 4: half its Volatility, not below 1.
      assert SpellModification.value([mod(8, 1, [0.5, 1.0, 1.0, 0.0])], 8, 50) == 25
      # Running on Empty: no Actuator cost.
      assert SpellModification.value([mod(8, 1, [0.0, 0.0, 1.0, 0.0])], 8, 2) == 0
      # The Stalker's 6%: 35 x 0.94.
      assert SpellModification.value([mod(8, 1, [0.94, 1.0, 1.0, 0.0])], 8, 35) == 33
    end

    test "rows of one priority read the same starting value and add up" do
      rows = [mod(8, 1, [0.5, 0.0, 1.0, 0.0]), mod(8, 1, [0.5, 0.0, 1.0, 0.0])]
      # Each takes half of 40 from 40: 40 - 20 - 20.
      assert SpellModification.value(rows, 8, 40) == 0
    end

    test "a later priority reads the value the earlier ones left" do
      rows = [mod(8, 1, [0.5, 0.0, 1.0, 0.0], 0), mod(8, 1, [0.5, 0.0, 1.0, 0.0], 1)]
      assert SpellModification.value(rows, 8, 40) == 10
    end

    test "a type 2 row bounds its priority's sum" do
      # Running on Empty's "5 s cooldown instead": at least +5000 on a spell without one.
      assert SpellModification.value([mod(3, 2, [5000.0, 1.0, 1.0, 0.0], 100)], 3, 0) == 5000
      # At most -10 with data01 unset.
      rows = [mod(8, 0, [1.0, -30.0, 0.0, 1.0], 0), mod(8, 2, [-10.0, 0.0, 0.0, 0.0], 0)]
      assert SpellModification.value(rows, 8, 40) == 10
    end

    test "other parameters are left alone" do
      assert SpellModification.value([mod(2, 0, [1.0, 5.0, 1000.0, 0.0])], 8, 15) == 15
    end
  end

  defp stalker(spell_mods) do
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
      properties: PlayerProperties.base(5, 50),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      spell_mods: spell_mods
    }
  end

  defp world(unit) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world(unit))
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  # The auras a cast of `spell4_id` leaves on the caster, as the zone keeps them, and the unit's
  # `spell_mods` from them as the zone builds it.
  defp spell_mods_after(spell4_id, unit, times \\ 1) do
    auras =
      Enum.reduce(1..times, %{}, fn _, acc ->
        {c, actions} =
          Caster.cast(
            Caster.new(),
            %{spell4_id: spell4_id, user_initiated: false, target_id: unit.guid},
            unit,
            0
          )

        {_c, actions} = run(c, actions, unit, actions)

        Enum.reduce(
          for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura),
          acc,
          fn aura, acc ->
            {acc, _events} = Auras.add(acc, aura, 0)
            acc
          end
        )
      end)

    SpellModification.auras(Map.values(auras))
  end

  defp suit_power(spell4_id, unit) do
    spell4_id |> Vital.costs(unit) |> Enum.find(&(&1.vital == 8)) |> Map.get(:amount)
  end

  test "Neutralize's debuff raises Neutralize's Suit Power cost by 5 for each stack" do
    assert suit_power(59_530, stalker([])) == 15
    one = spell_mods_after(58_664, stalker([]))
    assert [{140_721, 1}] = one
    assert suit_power(59_530, stalker(one)) == 20
    assert suit_power(59_530, stalker([{140_721, 3}])) == 30
  end

  test "the Stalker's Utility AMPs lower Suit Power costs by 2, 4 and 6%" do
    mods = spell_mods_after(59_388, stalker([]))
    assert [{148_054, 1}] = mods
    # Impale, 35 Suit Power: 35 x 0.94.
    assert suit_power(38_779, stalker(mods)) == 33
    assert suit_power(38_779, stalker([{148_031, 1}])) == 34
    # A spell outside group 327 keeps its cost (Mind Over Body's Focus, an Esper spell).
    assert Vital.costs(54_900, stalker(mods)) == Vital.costs(54_900, stalker([]))
  end

  test "the Spellslinger's AMP shortens the Path action's cooldown by 17%" do
    mods = spell_mods_after(57_796, stalker([]))
    assert [{148_947, 1}] = mods
    {:ok, spell4} = BezgelorData.Store.get(:spells, 57_781)

    assert SpellModification.apply(spell4, stalker(mods)).cooldown ==
             round(spell4.cooldown * 0.83)

    assert SpellModification.apply(spell4, stalker([])) == spell4
  end

  test "Fusion Probe's marker takes the amounts its nine ranks ask for to 0, and no other spell's" do
    medic = %{class: 4, spell_mods: [{231_994, 1}]}

    for id <- [88_568 | Enum.to_list(88_571..88_578)] do
      {:ok, spell4} = BezgelorData.Store.get(:spells, id)
      assert spell4.caster_innate_requirements == [[18, 1, 2], [15, 40, 2]]

      assert SpellModification.apply(spell4, medic).caster_innate_requirements == [
               [18, 0, 2],
               [15, 0, 2]
             ]
    end

    # [TEST] [ST - SM] Medic Ability 1 Style 1, which has a requirement too.
    {:ok, other} = BezgelorData.Store.get(:spells, 22_499)
    assert other.caster_innate_requirements != []
    assert SpellModification.apply(other, medic) == other
  end

  test "an unverified ModifySpell row leaves no modifier" do
    # Emission's tier 4 cost row (179433) is not in the verified list (`Spell.Vital` has its own rule).
    refute SpellModification.row?(179_433)
    assert spell_mods_after(70_574, stalker([])) == []
  end
end

defmodule BezgelorWorld.Spell.UnfairAdvantageTest do
  @moduledoc """
  GitHub #2517: the Stalker AMP Unfair Advantage (865, Spell4 59400), "Attacks that consume Suit Power when
  used from Stealth cost 8 less Suit Power". Entering stealth (proc trigger 217, row 142276) puts on
  60985, whose ModifySpell row 148126 takes 8 off the Suit Power cost of spell group 327, not below 1,
  while the Stalker is stealthed (target persistence 8127).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Procs, SpellModification, Vital}

  defp stalker(stealthed?, spell_mods) do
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
      properties: PlayerProperties.base(5, 50),
      alive?: true,
      class: 5,
      stealthed?: stealthed?,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      spell_mods: spell_mods
    }
  end

  defp self_auras(spell4_id, unit) do
    world = %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {c, actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: spell4_id, user_initiated: false, target_id: unit.guid},
        unit,
        0
      )

    actions =
      Enum.reduce(for({:schedule, d, id} <- actions, do: {d, id}), actions, fn {d, id}, acc ->
        {_c, more} = Caster.execute(c, id, unit, d, world)
        acc ++ more
      end)

    Enum.reduce(
      for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura),
      %{},
      fn aura, acc ->
        {acc, _} = Auras.add(acc, aura, 0)
        acc
      end
    )
  end

  defp suit_power(spell4_id, unit),
    do: spell4_id |> Vital.costs(unit) |> Enum.find(&(&1.vital == 8)) |> Map.get(:amount)

  test "entering stealth puts on the discount" do
    {_auras, _events, casts} =
      Procs.fire(self_auras(59_400, stalker(true, [])), :entered_stealth, 0x2000_0001, nil, 0,
        met?: fn _, _, _ -> true end
      )

    assert 60_985 in for({_, %{spell4_id: id}} <- casts, do: id)
  end

  test "from stealth, Impale costs 8 less Suit Power" do
    mods = SpellModification.auras(Map.values(self_auras(60_985, stalker(true, []))))
    assert [{148_126, 1}] = mods
    assert suit_power(38_779, stalker(true, [])) == 35
    assert suit_power(38_779, stalker(true, mods)) == 27
    # Out of stealth the row no longer holds.
    assert suit_power(38_779, stalker(false, mods)) == 35
  end
end
