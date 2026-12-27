defmodule BezgelorWorld.Combat.GeistTest do
  @moduledoc """
  The Esper's Geist (Spell4Base 21743, #2911), by its tooltip (text 291623): "While Geist is alive Damage Taken is
  reduced by `$(eff=178023.data02pctSub)`".

  "Geist Buff" (70277) stays while its caster has an active spell of Spell4Group 487 (Prerequisite 29516), which only
  the Geist's nine summons are in. The summon was not counted active, so the buff went on the next zone tick. What ends
  the buff when the Geist dies is `geist_hurt_test.exs`'s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Instance, Pets}

  @pos {1000.0, 10.0, 1000.0}
  @tick 250
  @summon_pet 98
  @spell_obj 129

  @geist_base 21_743
  @geist_t0 36_155
  @geist_t1 55_888
  @geist_t8 55_895
  @buff 70_277
  @while_geist 29_516
  @geist_group 487

  # Spectral Swarm's summon (tier 2): the other Esper pet, which gives no such buff.
  @swarm_summon 55_674

  test "its condition asks for the Geist's summon: no pet, or another pet, does not meet it" do
    assert Prerequisite.met?(@while_geist, %{auras: [], pet_spells: [@geist_t0]})
    assert Prerequisite.met?(@while_geist, %{auras: [], pet_spells: [@swarm_summon, @geist_t8]})
    refute Prerequisite.met?(@while_geist, %{auras: [], pet_spells: []})
    refute Prerequisite.met?(@while_geist, %{auras: []})
    # A Phantom, and a companion or a scanbot, which no spell summoned.
    refute Prerequisite.met?(@while_geist, %{auras: [], pet_spells: [@swarm_summon, nil, 0]})
  end

  test "the group of its condition holds the Geist's nine summons and nothing else" do
    summons = for %{base_spell_id: @geist_base, id: id} <- Store.list(:spells), do: id

    members =
      for %{id: id} <- Store.list(:spells), @geist_group in Store.get_spell4_groups(id), do: id

    assert length(summons) == 9
    assert Enum.sort(members) == Enum.sort(summons)
  end

  # A pet's summon counts for every condition of this type, so these are all the conditions that can change. The second,
  # 29344 (group 484, the Stalker's Clone), gates one row, 84526 of "Stalker - Clone - Mimic" (38974), which no row
  # casts (`Zone.Pets`, `@mimic_creatures`).
  test "of the conditions of its type, one other asks for a group with a pet's summon in it" do
    groups =
      for %{id: id} <- Store.list(:spells),
          Enum.any?(Store.get_spell4_effects(id), &(Map.get(&1, :effectType) == @summon_pet)),
          group <- Store.get_spell4_groups(id),
          into: MapSet.new(),
          do: group

    conditions =
      for row <- Store.list(:prerequisites),
          i <- 0..2,
          Map.get(row, :"prerequisiteTypeId#{i}") == @spell_obj,
          group = Map.get(row, :"objectId#{i}"),
          group in groups,
          do: {Map.get(row, :id) || Map.get(row, :ID), group}

    assert Enum.sort(conditions) == [{29_344, 484}, {@while_geist, @geist_group}]

    gated =
      for %{id: id} <- Store.list(:spells),
          row <- Store.get_spell4_effects(id),
          {key, 29_344} <- row,
          key |> Atom.to_string() |> String.starts_with?("prerequisite"),
          do: {id, row.id}

    assert gated == [{38_974, 84_526}]
  end

  # Tier 8's summon has an aura of its own on the Esper (row 133408), which met the condition before; the others' have
  # none.
  for {name, summon} <- [{"Tier 0", @geist_t0}, {"Tier 1", @geist_t1}, {"Tier 8", @geist_t8}] do
    test "in a zone, a #{name} Geist's 15% less damage taken stays while it lives and goes with it" do
      {zone, _world_id} = start_zone()
      esper = enter_player(zone, 1, class: 3, level: 50, position: @pos, report: false)
      cast(zone, esper, {:spell4, unquote(summon)}, esper, 1)
      # (A new zone's first cast can take some seconds on a busy machine.)
      eventually(fn -> buff(zone, esper) != [] end, 12_000, "the Geist gave no buff")

      # Several zone ticks, each of which checks the condition.
      Process.sleep(5 * @tick)
      assert Pets.pet_of(zone_state(zone), esper, unquote(summon))

      assert [159, 160, 161] =
               zone |> buff(esper) |> Enum.map(& &1.modifier.property) |> Enum.sort()

      for aura <- buff(zone, esper) do
        assert_in_delta aura.modifier.percentage, 0.85, 0.0001
        assert aura.duration == 15_000
      end

      # Gone before its time: the buff does not outlive it.
      dismiss(zone, esper, unquote(summon))
      eventually(fn -> buff(zone, esper) == [] end, 1_500, "the buff outlived the Geist")
    end
  end

  defp buff(zone, esper) do
    auras = Map.get(zone_state(zone).player_info[esper], :auras) || %{}
    for {_, %{spell4_id: @buff} = aura} <- auras, do: aura
  end

  defp dismiss({world, instance}, esper, spell4_id),
    do:
      :sys.replace_state(
        Instance.via_tuple(world, instance),
        &Pets.dismiss_spell(&1, esper, spell4_id)
      )
end
