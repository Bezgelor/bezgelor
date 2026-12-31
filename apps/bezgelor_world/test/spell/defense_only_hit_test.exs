defmodule BezgelorWorld.Spell.DefenseOnlyHitTest do
  @moduledoc """
  A hit that a player's absorb takes whole, at its impact. Tier 8 Gamma Rays gives its Actuator back for it (Medic
  row 212574); an Esper's Psychic Frenzy, whose hits name their press as well, gets no Psi Point.

  A hit that waits for its caster's swing or a missile keeps only part of the caster, without the class. For this
  Human only the first of the three beams waits, so in the zone (`test/pvp/combat_state_zone_test.exs`) one of the
  others can give the Actuator back and hide a fault of the first.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, PlayerProperties, Procs}

  @me 0x2000_0001
  @foe 0x2000_0002
  @root 77

  @medic 4
  @gamma_rays_t8 52_427
  @medic_start 52_081
  @gamma_refund_row 212_574
  @gamma_refund 52_449

  @esper 3
  @blade 36_009
  @focus_add 36_163
  @focus_add_row 74_544

  test "Gamma Rays' refund answers the hit" do
    source = absorbed_hit(@medic, @gamma_rays_t8)
    assert source.cast_root == @root

    assert source[:defense_only?],
           "the hit in flight is not known as one the absorb took: #{inspect(source)}"

    auras = proc_aura(@medic, @medic_start, @gamma_refund_row)

    assert {_, [], [{@me, %{spell4_id: @gamma_refund}}]} =
             Procs.fire(auras, :dealt_defense_damage, @me, @foe, 0, source: source)
  end

  test "Psychic Frenzy's Psi Point does not" do
    source = absorbed_hit(@esper, @blade)
    auras = proc_aura(@esper, @focus_add, @focus_add_row)

    assert {^auras, [], []} =
             Procs.fire(auras, :dealt_defense_damage, @me, @foe, 0, source: source)

    # (a hit that costs health does)
    assert {_, [], [_point]} = Procs.fire(auras, :dealt_damage, @me, @foe, 0, source: source)
  end

  # What the damage row of `spell4_id` tells the procs when it lands on a player whose absorb takes all of it.
  defp absorbed_hit(class, spell4_id) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    row = spell4_id |> Store.get_spell4_effects() |> Enum.find(&(&1.effectType == 8))
    me = player(@me, class) |> Map.put(:duel_opponent, @foe)
    foe = player(@foe, 1) |> Map.merge(%{duel_opponent: @me, absorb_pools: [1_000_000]})
    target = %{unit: foe, flags: row.targetFlags, effects: []}
    world = %{effect_id: fn -> 1 end, random: &fixed/2}

    {_, actions, _} =
      Caster.run_effect(row, spell4, me, {[target], [], []}, world, %{
        cast_root: @root
      })

    assert [hit] =
             for(
               {:impact, _ms, @foe, landed, _} <- actions,
               {:resolve_hit, @foe, hit} <- landed,
               do: hit
             )

    refute is_map_key(hit.caster, :class)

    assert [{0, source}] =
             for(
               {:damage, @foe, dealt, source} <- Caster.resolve_hit(foe, hit),
               do: {dealt, source}
             )

    source
  end

  defp proc_aura(class, spell4_id, row_id) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    {:ok, row} = Store.get(:spell4_effects, row_id)
    me = player(@me, class)
    target = %{unit: me, flags: 1, effects: []}

    assert {_, [{:apply_aura, @me, aura}], []} =
             AuraEffects.apply(row, row_id, target, 0, spell4, me, {[target], [], []})

    {auras, _} = Auras.add(%{}, Map.put(aura, :cast_id, 1), 0)
    auras
  end

  defp player(guid, class) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      class: class,
      # (the model whose swing times the hit, `Spell.HitTiming`)
      race: 1,
      sex: 0,
      level: 50,
      position: {100.0, 0.0, 100.0 - 3 * (guid - @me)},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      health: 10_000,
      max_health: 10_000,
      alive?: true,
      properties: PlayerProperties.base(class, 50) |> Map.merge(%{35 => 1_000.0, 36 => 1_000.0})
    }
  end

  # No critical, Multi-Hit, deflect or glance.
  defp fixed(1, 10_000), do: 9_999
  defp fixed(lo, _hi), do: lo
end
