defmodule BezgelorWorld.Spell.LocusOfPowerTest do
  @moduledoc """
  The Esper's Locus of Power (Spell4Base 63009) lays a field where the Esper stands, which raises their magic damage
  while they are in it (text 766988). The field (base 63010: 87948, from tier 4 88378, at tier 8 88379) is for the
  Esper alone: its target mechanic (69) counts the caster and names neither allies nor foes. At tier 8 the field
  collapses 10 s after it was laid (88382, base 63239) and halves the magic damage of an Esper still inside
  (text 768389). GitHub #2911.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Ability.Persistence

  @esper 17_231
  @ally 17_232

  # The pressed spell of a tier, and the field it casts.
  @t0 87_947
  @t0_field 87_948
  @t4 88_247
  @t4_field 88_378
  @t8 88_251
  @t8_field 88_379
  @collapse 88_382

  # Creature2 of the field's invisible unit.
  @field_unit 12_045

  @magic_damage 143
  @damage_taken [159, 160, 161]

  @centre {1000.0, 10.0, 1000.0}
  @beside {1002.0, 10.0, 1000.0}
  @outside {1040.0, 10.0, 1000.0}

  setup do
    Persistence.reset(@esper)
    on_exit(fn -> Persistence.reset(@esper) end)
    {{world, _} = zone, _world} = start_zone()

    %{
      zone: zone,
      world: world,
      esper: enter_player(zone, @esper, level: 50, class: 3, position: @centre)
    }
  end

  for {tier, press, field, bonus, taken, ms} <- [
        {0, @t0, @t0_field, 1.1, nil, 40_000},
        {4, @t4, @t4_field, 1.35, 0.9, 10_000},
        {8, @t8, @t8_field, 1.5, 0.9, 10_500}
      ] do
    test "tier #{tier} gives the Esper its own bonus, for its own time", %{
      zone: zone,
      esper: esper
    } do
      lay(zone, esper, unquote(press), unquote(field))
      mods = mods(zone, esper, unquote(field))
      assert_in_delta mods[@magic_damage], unquote(bonus), 0.001

      assert mods
             |> Map.delete(@magic_damage)
             |> Map.new(fn {id, m} -> {id, Float.round(m, 3)} end) ==
               if(unquote(taken), do: Map.new(@damage_taken, &{&1, unquote(taken)}), else: %{})

      assert_in_delta time_left(zone, esper, unquote(field)), unquote(ms), 1_000
    end
  end

  test "a foe and an ally in the field get nothing, however near they stand", %{
    zone: zone,
    world: world,
    esper: esper
  } do
    foe = spawn_creature(world, @centre, level: 50, health: 50_000_000)
    ally = enter_player(zone, @ally, level: 50, position: @centre)
    lay(zone, esper, @t8, @t8_field)
    Process.sleep(600)

    assert spells_on(creature(zone, foe)) == []
    assert mods(zone, ally, @t8_field) == %{}
    assert map_size(mods(zone, esper, @t8_field)) == 4

    # The field takes one unit: with the Esper out of it, its place goes to neither of them ...
    move(zone, esper, @outside)
    eventually(fn -> mods(zone, esper, @t8_field) == %{} end, 2_000)
    Process.sleep(600)
    assert spells_on(creature(zone, foe)) == [], "a foe took the Esper's place in the field"
    assert mods(zone, ally, @t8_field) == %{}, "an ally took the Esper's place in the field"

    # ... and the Esper has it again, however much nearer they stand.
    move(zone, esper, @beside)

    eventually(
      fn -> map_size(mods(zone, esper, @t8_field)) == 4 end,
      2_000,
      "no bonus on coming back"
    )
  end

  test "the field stays where it was laid: the bonus goes when the Esper leaves it and is back for the time left",
       %{
         zone: zone,
         esper: esper
       } do
    lay(zone, esper, @t8, @t8_field)
    ends = ends_at(zone, esper, @t8_field)
    assert [%{entity: %{position: @centre}}] = field_units(zone)

    move(zone, esper, @outside)

    eventually(
      fn -> mods(zone, esper, @t8_field) == %{} end,
      2_000,
      "the bonus followed the Esper out of the field"
    )

    move(zone, esper, @beside)

    eventually(
      fn -> map_size(mods(zone, esper, @t8_field)) == 4 end,
      2_000,
      "no bonus on coming back"
    )

    assert_in_delta ends_at(zone, esper, @t8_field), ends, 100
    assert mods(zone, esper, @collapse) == %{}, "coming back set off the collapse"
    assert [%{entity: %{position: @centre}}] = field_units(zone)
  end

  test "a new Locus of Power ends the Esper's earlier one", %{zone: zone, esper: esper} do
    lay(zone, esper, @t0, @t0_field)
    move(zone, esper, @outside)

    eventually(
      fn -> mods(zone, esper, @t0_field) == %{} end,
      2_000,
      "the bonus followed the Esper out of the field"
    )

    # (its cooldown is 5 s from the end of the cast, its field lasts 40 s)
    Process.sleep(5_500)
    lay(zone, esper, @t0, @t0_field, 2)
    assert [%{entity: %{position: @outside}}] = eventually(fn -> one(field_units(zone)) end)

    move(zone, esper, @centre)

    eventually(
      fn -> mods(zone, esper, @t0_field) == %{} end,
      2_000,
      "the bonus followed the Esper out of the field"
    )

    Process.sleep(600)
    assert mods(zone, esper, @t0_field) == %{}, "the earlier field still gives its bonus"
  end

  test "a new Locus of Power laid inside the earlier one keeps the bonus, for its own 40 s", %{
    zone: zone,
    esper: esper
  } do
    lay(zone, esper, @t0, @t0_field)
    first_ends = ends_at(zone, esper, @t0_field)
    assert [%{entity: %{guid: first_unit}}] = field_units(zone)

    # (its cooldown is 5 s from the end of the cast; the Esper stays where they are)
    Process.sleep(5_500)
    cast(zone, esper, {:spell4, @t0}, 0, 2)

    eventually(
      fn -> match?([%{entity: %{guid: guid}}] when guid != first_unit, field_units(zone)) end,
      4_000,
      "the new field's unit did not take the earlier one's place"
    )

    # At once, and after a few looks of the field (every 250 ms): the earlier field's end took only its own rows.
    for wait <- [0, 300, 300, 300] do
      Process.sleep(wait)

      held = auras(zone, esper, @t0_field)
      assert held != [], "the end of the earlier field took the new one's bonus"
      assert [%{modifier: %{property: @magic_damage}} = aura] = held
      assert_in_delta aura.modifier.percentage, 1.1, 0.001
      assert aura.expires_at > first_ends + 5_000, "the bonus still ends with the earlier field"
      assert_in_delta aura.expires_at - System.monotonic_time(:millisecond), 40_000, 1_500
      assert [%{entity: %{guid: guid}}] = field_units(zone)
      assert guid != first_unit
    end
  end

  @tag timeout: 60_000
  test "tier 8: the field collapses after 10 s on the Esper still inside, and on nobody else", %{
    zone: zone,
    world: world,
    esper: esper
  } do
    foe = spawn_creature(world, @beside, level: 50, health: 50_000_000)
    ally = enter_player(zone, @ally, level: 50, position: @centre)
    lay(zone, esper, @t8, @t8_field)
    laid = ends_at(zone, esper, @t8_field) - 10_500
    Process.sleep(8_500)
    assert mods(zone, esper, @collapse) == %{}

    eventually(fn -> mods(zone, esper, @collapse) != %{} end, 3_000, "the field did not collapse")
    assert_in_delta mods(zone, esper, @collapse)[@magic_damage], 0.5, 0.001
    assert_in_delta ends_at(zone, esper, @collapse) - 10_000 - laid, 10_000, 400
    assert spells_on(creature(zone, foe)) == []
    assert mods(zone, ally, @collapse) == %{}

    # Its ForcedMove row (231479, 8 m) takes the Esper out of the circle of 4 m, and so ends the bonus.
    {x, _y, z} = zone_state(zone).entities[esper].position
    {cx, _cy, cz} = @centre
    assert_in_delta :math.sqrt((x - cx) ** 2 + (z - cz) ** 2), 8.0, 0.01
    eventually(fn -> mods(zone, esper, @t8_field) == %{} end, 2_000)
    eventually(fn -> field_units(zone) == [] end, 2_000, "the field's unit outlived the field")
  end

  @tag timeout: 60_000
  test "tier 8: an Esper who left the field before it collapses keeps their damage", %{
    zone: zone,
    esper: esper
  } do
    lay(zone, esper, @t8, @t8_field)
    move(zone, esper, @outside)
    Process.sleep(11_500)
    assert mods(zone, esper, @collapse) == %{}
    assert field_units(zone) == []
  end

  @tag timeout: 60_000
  test "below tier 8 the field ends without a collapse", %{zone: zone, esper: esper} do
    lay(zone, esper, @t4, @t4_field)
    eventually(fn -> mods(zone, esper, @t4_field) == %{} end, 12_000)
    Process.sleep(700)
    assert mods(zone, esper, @collapse) == %{}
    assert field_units(zone) == []
    assert zone_state(zone).player_info[esper].caster.finishing == %{}
  end

  defp lay(zone, esper, press, field, n \\ 1) do
    cast(zone, esper, {:spell4, press}, 0, n)

    eventually(
      fn -> mods(zone, esper, field) != %{} end,
      4_000,
      "the Esper got no bonus from #{press}"
    )
  end

  defp auras(zone, guid, spell4_id) do
    for {_id, %{spell4_id: ^spell4_id, modifier: %{}} = aura} <-
          Map.get(zone_state(zone).player_info[guid], :auras, %{}),
        do: aura
  end

  # Property => multiplier.
  defp mods(zone, guid, spell4_id),
    do: Map.new(auras(zone, guid, spell4_id), &{&1.modifier.property, &1.modifier.percentage})

  defp ends_at(zone, guid, spell4_id), do: hd(auras(zone, guid, spell4_id)).expires_at

  defp time_left(zone, guid, spell4_id),
    do: ends_at(zone, guid, spell4_id) - System.monotonic_time(:millisecond)

  defp spells_on(creature),
    do: for({_id, aura} <- Map.get(creature, :auras, %{}), do: aura.spell4_id)

  defp field_units(zone) do
    for {_guid, %{entity: %{creature_id: @field_unit}} = unit} <-
          zone_state(zone).zone_creatures.creatures,
        do: unit
  end

  defp one([_] = list), do: list
  defp one(_list), do: nil
end
