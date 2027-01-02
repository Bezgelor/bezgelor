defmodule BezgelorWorld.Spell.MainTargetDamageRowTest do
  @moduledoc """
  A player's spell with one damage row for its primary target (targetFlags 2) and one for its area (4): the primary
  target that stands in the area takes its own row and not the area's.

  Bio Shell of displayed Tier 8 (55347) has the rows 221376 (1.7765 x Assault Power) and 132051 (1.1629). Retail combat
  logs show one hit on each foe of every landing, and never two foes of a landing at the higher strength
  (docs/design/designed-values.md, "A player's primary target takes its own damage row, not the area's too").

  The edges of the rule are tried on the same two rows with some of their fields changed for the test.
  """
  # Not async: the changed rows are in the shared data tables.
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Spell.Prerequisite

  @bio_shell 55_347
  @own_row 221_376
  @area_row 132_051
  @bio_shell_circle 15_498
  # Target Acquisition's damage, displayed Tiers 0 to 8.
  @target_acquisition [38_093, 54_798, 54_799, 54_800, 54_801, 54_802, 54_803, 54_804, 54_805]
  # Prerequisites: not a player, a player.
  @not_player 960
  @is_player 1050

  @damage 0x08
  @cc_state_set 0x04

  @player_guid 0x2000_0001
  @main 0x4000_0001
  @beside 0x4000_0002

  @player %{
    guid: @player_guid,
    type: :player,
    entity_type: 20,
    position: {100.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 166,
    level: 50,
    class: 2,
    health: 1_000,
    max_health: 1_000,
    alive?: true,
    properties: %{35 => 4_000.0}
  }

  defp foe(guid, z, extra \\ %{}) do
    Map.merge(
      %{
        guid: guid,
        type: :creature,
        entity_type: 0,
        position: {100.0, 0.0, z},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 50,
        health: 10_000_000,
        max_health: 10_000_000,
        alive?: true,
        properties: %{}
      },
      extra
    )
  end

  # The foe the spell is cast at, and one 3 m beside it, in its 6 m circle.
  defp main(extra \\ %{}), do: foe(@main, 90.0, extra)
  defp beside, do: foe(@beside, 87.0)

  # Every action of one cast of `spell4_id` at the main target, those that wait for their impact included.
  defp cast(spell4_id, units, caster_unit \\ @player) do
    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        _, max -> max
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: spell4_id, target_id: @main, user_initiated: false, target_position: {100.0, 0.0, 90.0}}
    {caster, actions} = Caster.cast(Caster.new(), request, caster_unit, 0)
    drain(caster, actions, caster_unit, world, 0)
  end

  defp drain(caster, actions, unit, world, now) do
    now_done = Enum.flat_map(actions, &landed/1)

    later =
      for {:schedule, delay, id} <- actions, reduce: {caster, []} do
        {caster, acc} ->
          {caster, next} = Caster.execute(caster, id, unit, now + delay, world)
          {caster, acc ++ drain(caster, next, unit, world, now + delay)}
      end

    now_done ++ elem(later, 1)
  end

  defp landed({:impact, _ms, _guid, actions, _blocked}), do: actions
  defp landed(action), do: [action]

  # The hits of `spell4_id`'s own rows by unit; the casts it sets off (Target Acquisition's extra damage 83008, from Tier 4)
  # are left out.
  defp hits(actions, spell4_id \\ @bio_shell),
    do:
      for({:damage, guid, amount, %{spell4_id: ^spell4_id}} <- actions, do: {guid, amount})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

  # What each of Bio Shell's two rows deals to such a foe, each row alone.
  defp strong_and_weak do
    %{@main => [strong], @beside => [weak]} = hits(cast(@bio_shell, [main(), beside()]))
    {strong, weak}
  end

  defp change_row(id, fields), do: replace(:bezgelor_data_spell4_effects, id, &Map.merge(&1, fields))

  # A copy of row `id` with `fields` changed, added to Bio Shell under `new_id`.
  defp add_row(id, new_id, fields) do
    [{^id, row}] = :ets.lookup(:bezgelor_data_spell4_effects, id)
    :ets.insert(:bezgelor_data_spell4_effects, {new_id, Map.merge(row, Map.put(fields, :id, new_id))})
    on_exit(fn -> :ets.delete(:bezgelor_data_spell4_effects, new_id) end)
    replace(:bezgelor_index_effects_by_spell, @bio_shell, &(&1 ++ [new_id]))
  end

  defp replace(table, key, fun) do
    [{^key, value}] = original = :ets.lookup(table, key)
    :ets.insert(table, {key, fun.(value)})
    on_exit(fn -> :ets.insert(table, original) end)
  end

  test "the data: one damage row for each role, due together and without a condition" do
    for spell4_id <- [@bio_shell | @target_acquisition] do
      rows = for %{effectType: @damage} = row <- Store.get_spell4_effects(spell4_id), do: row
      assert rows |> Enum.map(& &1.targetFlags) |> Enum.sort() == [2, 4], "spell #{spell4_id}"
      assert rows |> Enum.uniq_by(&{Map.get(&1, :delayTime, 0), Map.get(&1, :phaseFlags)}) |> length() == 1

      for row <- rows, key <- [:prerequisiteIdCasterApply, :prerequisiteIdTargetApply],
          do: assert(Map.get(row, key, 0) == 0)
    end
  end

  test "Bio Shell hits its main target once, with the stronger row, and the foe beside it with the weaker" do
    {strong, weak} = strong_and_weak()
    assert strong > weak
    # (1.7765 x 1000 Assault Power + 19.1 x 50) / (1.1629 x 1000 + 19.1 x 50)
    assert_in_delta strong / weak, 2731.5 / 2117.9, 0.01
    assert hits(cast(@bio_shell, [main()])) == %{@main => [strong]}
  end

  for {spell4_id, tier} <- Enum.with_index(@target_acquisition) do
    test "Target Acquisition of Tier #{tier} (#{spell4_id}) hits each foe once" do
      assert %{@main => [one], @beside => [one]} = hits(cast(unquote(spell4_id), [main(), beside()]), unquote(spell4_id))
    end
  end

  test "a main target outside the area takes its own row once" do
    {strong, weak} = strong_and_weak()
    # The circle round the caster, 10 m from the main target.
    replace(:bezgelor_data_telegraph_damage, @bio_shell_circle, &%{&1 | targetTypeFlags: 1})
    near = foe(@beside, 98.0)
    assert hits(cast(@bio_shell, [main(), near])) == %{@main => [strong], @beside => [weak]}
  end

  test "a deflected own row is not made up for by the area's" do
    clumsy = Map.put(@player, :deflected_chance, 100.0)
    actions = cast(@bio_shell, [main()], clumsy)
    assert hits(actions) == %{}
    assert Enum.count(actions, &match?({_, :server_combat_log, _}, &1)) == 1
  end

  test "a main target immune to damage takes neither row" do
    assert hits(cast(@bio_shell, [main(%{effect_immunities: MapSet.new([@damage])}), beside()])) |> Map.keys() == [@beside]
  end

  describe "when the main target's own row does not apply, the area's lands on it" do
    setup do
      {_strong, weak} = strong_and_weak()
      {:ok, weak: weak}
    end

    test "its condition on the target fails", %{weak: weak} do
      assert Prerequisite.met?(@not_player, main(), @player) and not Prerequisite.met?(@is_player, main(), @player)

      change_row(@own_row, %{prerequisiteIdTargetApply: @is_player})
      assert hits(cast(@bio_shell, [main()])) == %{@main => [weak]}
    end

    test "its condition on the caster fails", %{weak: weak} do
      change_row(@own_row, %{prerequisiteIdCasterApply: @not_player})
      assert hits(cast(@bio_shell, [main()])) == %{@main => [weak]}
    end
  end

  test "a condition that holds changes nothing" do
    {strong, _weak} = strong_and_weak()
    change_row(@own_row, %{prerequisiteIdTargetApply: @not_player, prerequisiteIdCasterApply: @is_player})
    assert hits(cast(@bio_shell, [main()])) == %{@main => [strong]}
  end

  test "rows of different moments both land" do
    {strong, weak} = strong_and_weak()
    change_row(@area_row, %{delayTime: 500})
    assert %{@main => amounts} = hits(cast(@bio_shell, [main()]))
    assert Enum.sort(amounts) == [weak, strong]
  end

  test "with several rows for each role, the main target takes all of its own and none of the area's" do
    {strong, weak} = strong_and_weak()
    add_row(@own_row, 900_000_001, %{})
    add_row(@area_row, 900_000_002, %{})

    assert hits(cast(@bio_shell, [main(), beside()])) == %{@main => [strong, strong], @beside => [weak, weak]}
  end

  test "a row aimed at both roles still lands beside the main target's own" do
    {strong, weak} = strong_and_weak()
    change_row(@area_row, %{targetFlags: 6})
    assert %{@main => amounts, @beside => [^weak]} = hits(cast(@bio_shell, [main(), beside()]))
    assert Enum.sort(amounts) == [weak, strong]
  end

  test "an area row of another effect type lands on the main target beside its damage" do
    {strong, _weak} = strong_and_weak()
    # A 3 s Stun for the area.
    change_row(@area_row, %{effectType: @cc_state_set, dataBits00: 0, durationTime: 3_000})
    actions = cast(@bio_shell, [main()])
    assert hits(actions) == %{@main => [strong]}
    assert [%{effect_id: @area_row}] = for({:apply_aura, @main, %{cc_state: 0} = aura} <- actions, do: aura)
  end

  test "a row aimed at both roles is not the main target's own: the area's row lands beside it" do
    {strong, weak} = strong_and_weak()
    change_row(@own_row, %{targetFlags: 6})
    assert %{@main => amounts} = hits(cast(@bio_shell, [main()]))
    assert Enum.sort(amounts) == [weak, strong]
  end

  test "an area row of another effect type after the damage lands on the main target too" do
    {strong, _weak} = strong_and_weak()
    add_row(@area_row, 900_000_003, %{effectType: @cc_state_set, dataBits00: 0, durationTime: 3_000, orderIndex: 9})
    actions = cast(@bio_shell, [main()])
    assert hits(actions) == %{@main => [strong]}
    assert [%{effect_id: 900_000_003}] = for({:apply_aura, @main, %{cc_state: 0} = aura} <- actions, do: aura)
  end

  test "a creature's cast keeps both rows" do
    boss = Map.merge(@player, %{guid: 0x4000_0009, type: :creature, entity_type: 0, faction: 171})
    victim = main(%{type: :player, entity_type: 20, faction: 166})
    assert %{@main => amounts} = hits(cast(@bio_shell, [victim], boss))
    assert length(amounts) == 2
  end
end
