defmodule BezgelorWorld.Spell.AnnihilationT4Test do
  @moduledoc """
  GitHub #2588 (and report 3190): the Medic's Annihilation at its fourth tier should have its cooldown
  reduced by casting other abilities, and it was not.

  Client data: the Medic's "On Start" passive (Spell4 52081) has a Proc row (Spell4Effects 210374) on
  trigger 4, the holder finished casting a spell, filtered to spell group 509 (dataBits07 2, dataBits08
  509) and held by condition 37389 (Spell233: Annihilation's rank, Spell4 60022). It casts "Medic -
  Annihilation - T4 CDR/T8 Proc" (Spell4 79767), whose one row is a ModifySpellCooldown on Spell4Base 27080
  (Annihilation), mode 2, -1000 ms. The server read no trigger 4, so the row never fired.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Procs}

  @medic_start 52_081
  @t4_row 210_374
  @t4_cdr 79_767
  @annihilation 27_080
  @group 509

  defp medic do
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
      properties: PlayerProperties.base(4, 50),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: %{}
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn _low, high -> high end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world())
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  # The passive's lasting rows, as the zone keeps them.
  defp passive_auras(unit) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @medic_start, user_initiated: false}, unit, 0)

    {_c, actions} = run(c, actions, unit, actions)

    Enum.reduce(
      for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura),
      %{},
      fn aura, acc ->
        {acc, _events} = Auras.add(acc, aura, 0)
        acc
      end
    )
  end

  # A Spell4 the row names (group 509, read as the client's ModifySpellCooldown selector 2 reads it).
  defp spell_in_group do
    Enum.find_value(Store.list(:spells), fn s ->
      id = Map.get(s, :id)
      if is_integer(id) and BezgelorWorld.Spell.CooldownModifier.matches?(2, @group, id), do: id
    end)
  end

  test "casting a spell of group 509 casts Annihilation's tier 4 cooldown reduction" do
    unit = medic()
    auras = passive_auras(unit)

    assert Enum.any?(Map.values(auras), &(Map.get(&1, :effect_id) == @t4_row)),
           "the passive has no row 210374"

    source = spell_in_group()
    assert is_integer(source)

    {_auras, _events, casts} =
      Procs.fire(auras, :cast_any, unit.guid, unit.guid, 0,
        source: %{spell4_id: source, root_spell4_id: source}
      )

    assert [{_, %{spell4_id: @t4_cdr}}] = for({_, %{spell4_id: @t4_cdr}} = c <- casts, do: c)
  end

  test "the reduction takes a second off Annihilation's running cooldown" do
    unit = medic()
    # Annihilation at its fourth tier (Spell4 60022) has 8 s of its cooldown left.
    caster = %{Caster.new() | cooldowns: %{60_022 => 8_000}}

    {c, actions} =
      Caster.cast(
        caster,
        %{spell4_id: @t4_cdr, user_initiated: false, target_id: unit.guid},
        unit,
        0
      )

    {c, _actions} = run(c, actions, unit, actions)

    assert c.cooldowns[60_022] == 7_000
  end

  test "the row's holder condition holds from Annihilation's fourth tier (rank 5) on" do
    alias BezgelorWorld.Spell.Prerequisite

    assert Prerequisite.met?(37_389, %{ability_tiers: %{@annihilation => 5}})
    assert Prerequisite.met?(37_389, %{ability_tiers: %{@annihilation => 9}})
    refute Prerequisite.met?(37_389, %{ability_tiers: %{@annihilation => 4}})
  end
end
