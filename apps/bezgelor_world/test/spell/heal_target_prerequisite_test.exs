defmodule BezgelorWorld.Spell.HealTargetPrerequisiteTest do
  @moduledoc """
  A Heal row lands only on a target that meets its `prerequisiteIdTargetApply` (GitHub #235, #1123, #2911).

  Reverie from its fourth tier and Regenerative Pulse have two Heal rows each, for a target above a share of its
  health and for one at or below it: Prerequisites 17593 (Health > 35) and 2287 (<= 35), 13986 (> 30) and 13985
  (<= 30). Both rows landed on every target, so the heal was their sum at any health.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, PlayerProperties, Prerequisite, Vital}

  # Reverie's heals for 1 to 5 Psi Points, tierIndex 5 (the fourth tier) to 9.
  @reverie_t4 Enum.concat([
                52_250..52_254,
                52_259..52_263,
                52_268..52_272,
                52_277..52_281,
                52_286..52_290
              ])
  @reverie_2pp_t4 52_259
  @pulse [39_646, 51_691, 51_692, 51_693, 51_695, 51_696, 51_697, 51_698, 51_699]
  @pulse_surged 47_080

  @caster 0x2000_0001
  @ally 0x2000_0002
  @pos {100.0, 0.0, 100.0}
  @max_health 1_000_000

  defp player(guid, class, position, health) do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, class)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      health: health,
      max_health: @max_health,
      shield: 0,
      max_shield: 0,
      # No critical hit (34) and no Multi-Hit (154): one row is one heal.
      properties:
        PlayerProperties.base(class, 50)
        |> Map.merge(%{34 => 0.0, 35 => 1_000.0, 36 => 1_000.0, 154 => 0.0}),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ally(class, health),
    do: player(@ally, class, Telegraph.point_for_telegraph(@pos, :math.pi() / 2, 3.0), health)

  # {rows that landed, health restored} for each unit one execution of `spell4_id` by the first of `units` heals.
  defp heals(spell4_id, [caster | _] = units) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end,
      # All of one party: Reverie is for party members.
      same_group?: fn _one, _other -> true end
    }

    {state, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, caster, 0)

    [{:schedule, ms, id}] = for {:schedule, _, _} = s <- actions, do: s
    {_state, more} = Caster.execute(state, id, caster, ms, world)

    for {:dealt_heal, _, guid, _} <- more, uniq: true, into: %{} do
      rows = Enum.count(more, &match?({:dealt_heal, _, ^guid, _}, &1))
      {guid, {rows, Enum.sum(for {:heal, ^guid, n} <- more, do: n)}}
    end
  end

  defp healed_alone(spell4_id, class, health),
    do: Map.fetch!(heals(spell4_id, [player(@caster, class, @pos, health)]), @caster)

  # What Spell4Effects row `id` alone restores, by the same rolls.
  defp row_value(id, class) do
    {:ok, row} = Store.get(:spell4_effects, id)
    unit = player(@caster, class, @pos, 100_000)
    DamageCalculator.heal(unit, unit, row, random: fn _low, high -> high end).adjusted_damage
  end

  test "Reverie's fourth tier heals a target at or below 35% health by its larger row alone" do
    # The same coefficients; dataBits00, the multiplier of the part that grows with level, is 1.2 and 1.0.
    low = row_value(130_445, 3)
    healthy = row_value(123_475, 3)
    assert low > healthy

    assert healed_alone(@reverie_2pp_t4, 3, 100_000) == {1, low}
    assert healed_alone(@reverie_2pp_t4, 3, 350_000) == {1, low}
    assert healed_alone(@reverie_2pp_t4, 3, 350_001) == {1, healthy}
    assert healed_alone(@reverie_2pp_t4, 3, 900_000) == {1, healthy}
  end

  test "each unit Reverie heals gets the row for its own health" do
    low = row_value(130_445, 3)
    healthy = row_value(123_475, 3)

    assert heals(@reverie_2pp_t4, [player(@caster, 3, @pos, 100_000), ally(3, 900_000)]) ==
             %{@caster => {1, low}, @ally => {1, healthy}}

    assert heals(@reverie_2pp_t4, [player(@caster, 3, @pos, 900_000), ally(3, 100_000)]) ==
             %{@caster => {1, healthy}, @ally => {1, low}}
  end

  test "Regenerative Pulse heals a target at or below 30% health by its larger row alone" do
    # The client's rows 204560 and 204551: coefficients 0.9502 and 0.6472, flat 50.68 and 34.51.
    low = row_value(204_560, 7)
    healthy = row_value(204_551, 7)

    assert healed_alone(hd(@pulse), 7, 100_000) == {1, low}
    assert healed_alone(hd(@pulse), 7, 300_000) == {1, low}
    assert healed_alone(hd(@pulse), 7, 300_001) == {1, healthy}
    assert healed_alone(hd(@pulse), 7, 900_000) == {1, healthy}
    assert_in_delta low / healthy, 0.9502 / 0.6472, 0.01
    # Spell Surge's Regenerative Pulse has the larger row alone, at any health.
    assert {1, ^low} = healed_alone(@pulse_surged, 7, 900_000)
  end

  test "one row lands at every tier and Psi Point count, on both sides of the boundary" do
    for {ids, class, limit} <- [{@reverie_t4, 3, 350_000}, {@pulse, 7, 300_000}],
        id <- ids,
        health <- [1, limit, limit + 1, @max_health - 1] do
      assert {1, _} = healed_alone(id, class, health), "spell #{id} at #{health} health"
    end
  end

  test "control: a heal without a target prerequisite is the same at any health" do
    # Spell Surge's Regenerative Pulse has the larger row only.
    assert {1, low} = healed_alone(@pulse_surged, 7, 100_000)
    assert {1, ^low} = healed_alone(@pulse_surged, 7, 900_000)
  end

  test "control: a heal whose prerequisite has a condition without a rule still lands" do
    # Row 123028 (Prerequisite 22071, IsCreature): not checked, as for the damage rows.
    {:ok, row} = Store.get(:spell4_effects, 123_028)
    refute Prerequisite.handled?(row.prerequisiteIdTargetApply)
    refute Prerequisite.met?(row.prerequisiteIdTargetApply, player(@caster, 3, @pos, 100_000))
    assert run_row(row, 100_000) == 1
  end

  test "the same row under a health prerequisite lands only while the target meets it" do
    {:ok, row} = Store.get(:spell4_effects, 123_028)
    assert run_row(%{row | prerequisiteIdTargetApply: 2_287}, 100_000) == 1
    assert run_row(%{row | prerequisiteIdTargetApply: 2_287}, 900_000) == 0
  end

  # How many times one Heal row lands on the player who casts it.
  defp run_row(row, health) do
    unit = player(@caster, 3, @pos, health)
    {:ok, spell4} = Store.get(:spells, row.spellId)
    row = Map.put(row, :targetFlags, 1)
    acc = {[%{unit: unit, flags: 1, effects: []}], [], []}
    world = %{random: fn _low, high -> high end, effect_id: fn -> 1 end}
    {_targets, actions, _proxies} = Caster.run_effect(row, spell4, unit, acc, world)
    Enum.count(actions, &match?({:dealt_heal, _, @caster, _}, &1))
  end
end
