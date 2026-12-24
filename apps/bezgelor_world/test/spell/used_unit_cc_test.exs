defmodule BezgelorWorld.Spell.UsedUnitCCTest do
  @moduledoc """
  A CCState row on the primary target of a unit's own activate spell (Creature2 `spell4IdActivate00` to `03`) lands on
  the unit a player used, hostile or not: the Deadstar and Grimvoid Pugilists of "So, Ye Wanna Be a Pirate" (GitHub
  #2962) are thrown down by 87571 and lie for 4 s, as both recordings of the quest show. The server let such a row land
  on a hostile target only, so the beaten Pugilist stood on.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{AuraEffects, AuraPackets, Auras}

  @me 0x2000_0001
  @unit 0x4000_0001
  @knockdown 8
  @disable 12
  @root 2

  defp player(attrs \\ %{}),
    do:
      Map.merge(
        %{guid: @me, type: :player, entity_type: 20, health: 100, faction: 167, level: 50, alive?: true, auras: []},
        attrs
      )

  defp unit(creature, attrs \\ %{}),
    do:
      Map.merge(
        %{
          guid: @unit,
          type: :creature,
          entity_type: 0,
          health: 100,
          creature_id: creature,
          faction: 219,
          level: 50,
          alive?: true,
          interrupt_armor: 0
        },
        attrs
      )

  # Runs every CCState row of `spell4_id` on `target`: `{listed effect ids, auras}`.
  defp land(spell4_id, target, caster \\ player()) do
    t = %{flags: 2, unit: target, effects: []}
    rows = for %{effectType: 4} = row <- BezgelorData.Store.get_spell4_effects(spell4_id), do: row
    assert rows != []

    Enum.reduce(rows, {[], []}, fn row, {ids, auras} ->
      {[t2], actions, _} =
        AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, caster, {[t], [], []})

      {ids ++ Enum.map(t2.effects, & &1.entry.id),
       auras ++ for({:apply_aura, @unit, a} <- actions, do: a)}
    end)
  end

  for {name, spell, creature, state, ms} <- [
        {"Snap Out of It!", 24_301, 12_954, @knockdown, 4_000},
        {"Slap", 29_247, 22_200, @knockdown, 4_000},
        {"Freeing Traveler", 42_461, 39_689, @knockdown, 2_000},
        {"Totem Incineration", 43_140, 43_173, @disable, 5_000},
        {"Mugging", 54_146, 47_110, @root, 4_000}
      ] do
    test "#{name} (#{spell}) lands on the unit used, for its own time" do
      assert {[_], [%{cc_state: unquote(state), duration: unquote(ms)} = aura]} =
               land(unquote(spell), unit(unquote(creature)))

      refute Map.has_key?(aura, :client_holds)
    end
  end

  for {name, creature} <- [deadstar: 75_497, grimvoid: 75_489] do
    test "the #{name} Pugilist is knocked down until his spell's other rows end, 4 s" do
      assert {[229_281], [%{cc_state: @knockdown, duration: 4_000, client_holds: true}]} =
               land(87_571, unit(unquote(creature)))
    end
  end

  test "a row that names no state does not land: Diffuse Bomb" do
    assert {[], []} = land(29_217, unit(22_105))
  end

  test "only the unit whose own activate spell it is, and not one in a fight" do
    assert {[], []} = land(87_571, unit(75_496))
    assert {[], []} = land(87_571, unit(75_497, %{fighting?: true}))
  end

  test "not one that is dead or on its way back" do
    assert {[], []} = land(87_571, unit(75_497, %{alive?: false}))
    assert {[], []} = land(87_571, unit(75_497, %{evading?: true}))
  end

  test "never a player, and never from a creature's cast" do
    assert {[], []} = land(87_571, player(%{guid: @unit}))
    assert {[], []} = land(87_571, unit(75_497), unit(75_497, %{guid: 0x4000_0002}))
  end

  test "a unit immune to crowd control, or with interrupt armor, stays up" do
    assert {[], []} = land(87_571, unit(75_497, %{cc_immune?: true}))
    assert {[], []} = land(87_571, unit(75_497, %{interrupt_armor: 1}))
  end

  # A hostile target: a Warrior's Boot Strike (28187, Knockdown 2 s), as before.
  test "a class ability's crowd control lands on a hostile unit only" do
    assert {[_ | _], [%{cc_state: @knockdown} = aura | _]} =
             land(28_187, unit(75_497, %{faction: 171}), player(%{faction: 166}))

    refute Map.has_key?(aura, :client_holds)
    assert {[], []} = land(28_187, unit(75_497))
  end

  describe "the end" do
    defp ended(extra) do
      base = %{
        spell4_id: 87_571,
        caster_guid: @me,
        cast_id: 7,
        duration: 4_000,
        effect_id: 1,
        persistence: []
      }

      look = Map.merge(base, %{type: 17, effect_unique_id: 71, cc_state: nil})

      down =
        base
        |> Map.merge(%{type: 4, effect_unique_id: 72, cc_state: @knockdown})
        |> Map.merge(extra)

      {auras, _} = Auras.add(%{}, look, 0)
      {auras, _} = Auras.add(auras, down, 100)
      {auras, at_4000} = Auras.expire(auras, 4_000)
      {auras, at_4100} = Auras.expire(auras, 4_100)
      assert auras == %{}
      late = for {op, _} <- AuraPackets.for_events(@unit, at_4000 ++ at_4100, %{}), do: op
      apart = for {op, _} <- AuraPackets.for_events(@unit, at_4100, %{}), do: op
      {late, apart}
    end

    # Seen in the client: after the single message, or while the buff is there, the state's removal does nothing.
    test "of a state the client holds: the full buff removal, then the state's" do
      expected = [:server_spell_buff_remove, :server_entity_cc_state_remove]
      {together, apart} = ended(%{client_holds: true})
      assert Enum.filter(together, &(&1 != :server_combat_log)) == expected
      assert Enum.filter(apart, &(&1 != :server_combat_log)) == expected
    end

    test "of any other state is as before" do
      {_, apart} = ended(%{})

      assert Enum.filter(apart, &(&1 != :server_combat_log)) == [
               :server_entity_cc_state_remove,
               :server_spell_buff_remove_single
             ]
    end
  end
end
