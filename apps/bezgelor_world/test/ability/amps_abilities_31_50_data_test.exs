defmodule BezgelorWorld.Ability.AmpsAbilities31To50DataTest do
  @moduledoc """
  What a class gains from level 31 to 50, from the data alone (docs/design/abilities-amps-31-50.md): AMP power, tier
  points, the last tier indexes, the third AMP ability, and no ability by level alone. The follow-up of
  `amps_abilities_26_30_data_test.exs`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Ability.Loadout
  alias BezgelorWorld.{AmpWire, ClassKit}

  @levels 31..50
  @now ~U[2026-10-11 12:00:00.000000Z]

  defp character(class, level), do: %{class: class, level: level, id: nil}
  defp classes, do: Enum.map(ClassKit.classes(), &elem(&1, 0))

  defp validate(set, class, level),
    do: Amps.validate(set, %{class: class, level: level, bonus_power: 0, unlocked: []})

  test "AMP power is 28 at level 31 and one more per level, tier points 22 and one more per level" do
    for level <- @levels do
      assert Abilities.amp_power(level) == level - 3
      assert Abilities.tier_points(level) == level - 9
    end
  end

  test "tier indexes 7, 8 and 9 open at levels 35, 40 and 45, each refused one level earlier" do
    for class <- classes(), {tier, level} <- [{7, 35}, {8, 40}, {9, 45}] do
      assert Abilities.tier_level(tier) == level
      [base | _] = known = AbilityPackets.abilities(character(class, level), [])
      assert Abilities.tier_total_cost(base, tier) <= Abilities.tier_points(level)
      request = %{spec: 0, actions: [base], tiers: [{base, tier}], amps: []}

      hold = fn level ->
        ctx = %{
          level: level,
          class: class,
          known: known,
          alive?: true,
          in_combat?: false,
          now: @now
        }

        Loadout.apply_request(ActionSets.new_state(), ctx, request)
      end

      assert {:error, :spell_action_set_prereq_false} = hold.(level - 1)
      assert {:ok, state, _changes} = hold.(level)
      assert Loadout.tier(state, base) == tier
    end
  end

  test "no level from 31 to 50 brings an ability by itself: the two rows of level 50 ask for the Primal Matrix" do
    for class <- classes() do
      later = Enum.filter(Store.get_class_spell_levels(class), &(&1.characterLevel > 25))
      assert later |> Enum.map(& &1.characterLevel) |> Enum.uniq() == [50]
      assert Enum.all?(later, &(&1.prerequisiteId != 0))

      at_25 = AbilityPackets.abilities(character(class, 25), [])

      for level <- @levels,
          do: assert(AbilityPackets.abilities(character(class, level), []) == at_25)

      matrix = for %{gate: :matrix} = ability <- ClassKit.abilities(class), do: ability
      assert Enum.map(matrix, & &1.level) == [50, 50]
      every_amp = Enum.map(Amps.catalog(class), & &1.id)
      with_amps = AbilityPackets.abilities(character(class, 50), every_amp)
      for ability <- matrix, do: refute(ability.base in with_amps)
    end
  end

  test "all three AMP abilities fit together from level 42, and a character then has them all" do
    for class <- classes() do
      gates =
        for %{gate: {:amp, amp}} = ability <- ClassKit.abilities(class), do: {ability.base, amp}

      set = AmpWire.cheapest_set(class, Enum.map(gates, &elem(&1, 1)))
      assert Amps.power_used(set) == 39

      assert {:error, :not_enough_power, nil} = validate(set, class, 41)
      assert validate(set, class, 42) == :ok

      known = AbilityPackets.abilities(character(class, 42), set)
      for {base, _amp} <- gates, do: assert(base in known)
      assert length(known -- AbilityPackets.abilities(character(class, 42), [])) == 3
    end
  end
end
