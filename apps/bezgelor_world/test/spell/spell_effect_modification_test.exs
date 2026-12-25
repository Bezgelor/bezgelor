defmodule BezgelorWorld.Spell.SpellEffectModificationTest do
  @moduledoc """
  ModifySpellEffect (effect 56) through Spell4EffectModification, as the client of build 16042 selects
  (0x1405d8ea1) and folds it (0x1403d4910, the delta 0x1403d6f20; `Spell.SpellModification.effect/2`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, SpellModification}

  defp unit(spell_mods, class \\ 1) do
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
      auras: [],
      spell_mods: spell_mods
    }
  end

  defp row(id) do
    {:ok, row} = Store.get(:spell4_effects, id)
    row
  end

  defp float(bits) do
    <<f::float-little-32>> = <<bits::unsigned-little-32>>
    Float.round(f, 4)
  end

  defp signed(bits) do
    <<i::signed-little-32>> = <<bits::unsigned-little-32>>
    i
  end

  defp modified(id, mods), do: SpellModification.effect(row(id), unit(mods))

  test "Void Touch's buff: its heal lasts 4 s more for each stack, at most 20 s" do
    assert row(98_945).durationTime == 12_000
    assert modified(98_945, [{99_029, 1}]).durationTime == 16_000
    assert modified(98_945, [{99_029, 3}]).durationTime == 20_000
  end

  test "Combat Tactics lengthens Juggernaut's and Overdrive's stance rows (effect group 13)" do
    assert modified(61_543, [{147_641, 1}]).durationTime == 8_800
    assert modified(109_482, [{147_654, 1}]).durationTime == 9_600
    # Not past the 10 s bound.
    assert modified(109_482, [{147_656, 1}]).durationTime == 10_000
    # An effect outside group 13 is left alone.
    assert modified(98_945, [{147_641, 1}]) == row(98_945)
  end

  test "Can't Stop, Won't Stop takes a fifth off the Kinetic Energy drains (effect group 23)" do
    drain = row(210_352)
    assert signed(drain.dataBits01) == -5

    changed = modified(210_352, [{228_531, 1}])
    assert signed(changed.dataBits01) == -4
    assert signed(changed.dataBits02) == -4
    assert changed.dataBits00 == drain.dataBits00
  end

  test "the Engineer's stance AMPs raise the stance's own values" do
    assert float(row(174_533).dataBits03) == 0.1
    assert float(modified(174_533, [{136_481, 1}]).dataBits03) == 0.12
    assert float(modified(104_980, [{160_024, 1}]).dataBits02) == 1.01
  end

  test "the damage Empowers raise their spells' damage rows, for each stack" do
    # Electro-Drill: +0.1 a stack on spell group 765's Damage rows.
    assert float(row(230_323).dataBits00) == 1.0
    assert float(modified(230_323, [{230_321, 2}]).dataBits00) == 1.2
    # Atomic Slash: +0.15 on Tremor's Damage rows (group 666), not its other rows.
    assert float(modified(85_035, [{231_845, 1}]).dataBits00) == 1.15
    assert modified(84_635, [{231_845, 1}]) == row(84_635)
    # Mind Burst's tier 8: +1.0 on Concentrated Blade's damage (group 752).
    assert float(modified(103_005, [{228_936, 1}]).dataBits00) == 2.0
    assert modified(103_006, [{228_936, 1}]) == row(103_006)
  end

  test "a spell-group row changes only the effects of its effect type" do
    # Electro-Drill's damage row taken for a Heal: its Damage modification does not reach it.
    as_heal = %{row(230_323) | effectType: 10}
    assert SpellModification.effect(as_heal, unit([{230_321, 1}])) == as_heal
  end

  test "a unit without the aura, or an unverified row, changes nothing" do
    assert modified(230_323, []) == row(230_323)
    # The Rune Set row 228124 is not in the verified list.
    assert modified(230_323, [{228_124, 1}]) == row(230_323)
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

    {_c, actions} =
      Enum.reduce_while(1..20, {c, actions}, fn _, {c, acc} ->
        case for({:schedule, delay, id} <- acc, do: {delay, id}) do
          [] ->
            {:halt, {c, acc}}

          scheduled ->
            {c, more} =
              Enum.reduce(scheduled, {c, []}, fn {delay, id}, {c, more} ->
                {c, m} = Caster.execute(c, id, unit, delay, world)
                {c, more ++ m}
              end)

            {:cont, {c, Enum.reject(acc, &match?({:schedule, _, _}, &1)) ++ more}}
        end
      end)

    actions
    |> Enum.filter(&match?({:apply_aura, guid, _} when guid == unit.guid, &1))
    |> Enum.reduce(%{}, fn {:apply_aura, _, aura}, acc ->
      {acc, _} = Auras.add(acc, aura, 0)
      acc
    end)
    |> Map.values()
    |> SpellModification.auras()
  end

  test "the AMP's passive keeps its row on the Warrior" do
    assert [{228_531, 1}] = self_auras(59_210, unit([]))
  end
end

defmodule BezgelorWorld.Spell.SpellEffectModificationCastTest do
  @moduledoc "A cast's effect rows go through the caster's ModifySpellEffect auras (`Spell.Caster`)."
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  defp warrior(spell_mods) do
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
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      in_combat?: true,
      # Augmented Blade's drain counts the stacks of its 79757 (Spell.Caster).
      aura_caster_stacks: %{{79_757, 0x2000_0001} => 2},
      vitals: %{6 => 500},
      abilities: [],
      action_set: [],
      auras: [],
      spell_mods: spell_mods
    }
  end

  defp actions(unit) do
    world = %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {c, actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: 79_758, user_initiated: false, target_id: unit.guid},
        unit,
        0
      )

    Enum.reduce(for({:schedule, d, id} <- actions, do: {d, id}), actions, fn {d, id}, acc ->
      {_c, more} = Caster.execute(c, id, unit, d, world)
      acc ++ more
    end)
  end

  test "Augmented Blade's Kinetic Energy drain takes 4 instead of 5 a stack under Can't Stop, Won't Stop" do
    assert {:modify_vital, _, 6, -10} = List.keyfind(actions(warrior([])), :modify_vital, 0)

    assert {:modify_vital, _, 6, -8} =
             List.keyfind(actions(warrior([{228_531, 1}])), :modify_vital, 0)
  end
end

defmodule BezgelorWorld.Spell.ElectroDrillTier5Test do
  @moduledoc """
  Electro-Drill's tier 5 (87986): "Empower now affects Quick Burst and Bio Shell". The Empower (87978)
  carries rows 231205 (group 769, Quick Burst) and 231755 (group 782, Bio Shell's blast), held by 44288
  (Electro-Drill on the bar, its rank against tier 5).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Prerequisite, SpellModification}

  defp engineer(rank) do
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
      properties: PlayerProperties.base(2, 50),
      alive?: true,
      class: 2,
      vitals: %{},
      abilities: [],
      action_set: [63_039],
      ability_tiers: %{63_039 => rank},
      auras: []
    }
  end

  defp rows(unit) do
    world = %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {c, actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: 87_978, user_initiated: false, target_id: unit.guid},
        unit,
        0
      )

    actions =
      Enum.reduce(for({:schedule, d, id} <- actions, do: {d, id}), actions, fn {d, id}, acc ->
        {_c, more} = Caster.execute(c, id, unit, d, world)
        acc ++ more
      end)

    for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura)
    |> Enum.reduce(%{}, fn aura, acc ->
      {acc, _} = Auras.add(acc, aura, 0)
      acc
    end)
    |> Map.values()
    |> SpellModification.auras()
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  test "the rank gate reads Electro-Drill's tier" do
    assert Prerequisite.met?(44_288, engineer(5))
    refute Prerequisite.met?(44_288, engineer(4))
  end

  test "at tier 5 the Empower also reaches Quick Burst and Bio Shell's blast" do
    assert rows(engineer(5)) == [230_321, 231_205, 231_755]
    assert rows(engineer(4)) == [230_321]
  end
end
