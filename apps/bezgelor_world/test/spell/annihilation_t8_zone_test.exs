defmodule BezgelorWorld.Spell.AnnihilationT8ZoneTest do
  @moduledoc """
  Annihilation at Tier 8 (GitHub #2911, #2588). Text 514800: "Each hit of $(spell=29874) and $(spell=41866) deals an
  additional $(eff=210430.input0pct) technology damage to foes affected by your $(spell=42892)."

  Client data: the press at tier index 9 (Spell4 60026) casts two spells, the field (60071, row 144618) and on the
  Medic "T4 CDR/T8 Proc" rank 2 (83745, row 221411). Rank 2 holds two Procs on dealing damage, one filtered to
  Quantum Cascade (221408) and one to Gamma Rays' spell group (221414), that cast "T8 Damage" (79783) at a foe under
  77045 (prerequisite 40089). The field's row 228840 is a Proxy at each foe it hits with 77045 in dataBits01 and
  nothing in dataBits00. Read as spell 0, no foe was ever under 77045. "Your" Annihilation: 40089 asks for a mark
  the Medic who hits put there.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @id 47_427
  @other_id 47_428
  @health 50_000_000

  @annihilation_t4 60_022
  @annihilation_t8 60_026
  @field_t4 60_038
  @field_t8 60_071
  @rank_two 83_745
  @affected 77_045
  @t8_damage 79_783

  @gamma_rays 29_874
  @gamma_rays_t8 52_427
  # Tier index 6. The proc's spell group 689 leaves out the middle beam of the indexes 5 to 8 (52423 to 52426).
  @gamma_rays_middle 52_424
  @quantum_cascade 41_866
  @discharge_base 38_201

  @actuators 6

  setup do
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 4, level: 50, position: @pos, health: 1_000_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: @health, level: 50)
    view(foe, zone_state(zone).player_info[player].connection)
    {:ok, zone: zone, player: player, foe: foe}
  end

  test "the Tier 8 press puts rank two on the Medic and its field marks the foe, until the field ends",
       ctx do
    press(ctx, {:spell4, @annihilation_t8})
    eventually(fn -> @rank_two in auras(ctx, ctx.player) end, 3_000, "no rank two on the Medic")

    eventually(
      fn -> @affected in auras(ctx, ctx.foe) end,
      3_000,
      "the field did not mark the foe"
    )

    refute @affected in auras(ctx, ctx.player)

    # The field stands for 3 s and a mark lasts 1 s.
    eventually(
      fn -> @affected not in auras(ctx, ctx.foe) end,
      8_000,
      "the mark outlived the field"
    )
  end

  test "each hit of Gamma Rays and Quantum Cascade deals the extra damage to the marked foe",
       ctx do
    for spell4 <- [@gamma_rays, @gamma_rays_t8, @quantum_cascade] do
      run = annihilate_then(ctx, @annihilation_t8, {:spell4, spell4})
      extra = extra_hits(run)
      assert extra != [], "no extra damage on a hit of #{spell4}"

      assert Enum.all?(extra, fn {foe, damage} -> foe == ctx.foe and damage > 0 end),
             inspect(extra)

      # Gamma Rays hits with its base spell and its two side lines, Quantum Cascade with each tick.
      own = Enum.reject(run.hits, fn {_foe, id, _damage} -> id in [@field_t8, @t8_damage] end)
      assert length(extra) == length(own), inspect(run.hits)
    end
  end

  test "Gamma Rays at its middle ranks deals it with the two side beams alone, as the client's group has it",
       ctx do
    run = annihilate_then(ctx, @annihilation_t8, {:spell4, @gamma_rays_middle})
    own = Enum.reject(run.hits, fn {_foe, id, _damage} -> id in [@field_t8, @t8_damage] end)

    assert Enum.count(own, &(elem(&1, 1) == @gamma_rays_middle)) == 1, inspect(run.hits)
    assert length(own) == 3, inspect(run.hits)
    assert length(extra_hits(run)) == 2, inspect(run.hits)
  end

  test "Tier 4 has the field, and neither the mark, rank two nor the extra damage", ctx do
    run = annihilate_then(ctx, @annihilation_t4, {:spell4, @gamma_rays})

    assert @field_t4 in run.hit_by, "the Tier 4 field hit nothing"
    assert @gamma_rays in run.hit_by, "Gamma Rays did not hit"
    refute @affected in run.started
    refute @rank_two in run.started
    assert extra_hits(run) == []
  end

  test "a hit of another ability on the marked foe deals none", ctx do
    {:ok, %{id: discharge}} = Store.get_spell4_for_tier(@discharge_base, 1)
    run = annihilate_then(ctx, @annihilation_t8, {:spell4, discharge})

    # Discharge's own damage, beside the field's.
    assert discharge in run.started
    assert run.hit_by -- [@field_t8, @t8_damage] != [], "Discharge did not hit"
    assert @field_t8 in run.hit_by
    assert @affected in run.started
    assert extra_hits(run) == []
  end

  test "under rank two alone, a foe no field has marked takes none", ctx do
    hold_rank_two(ctx)

    run = press_and_collect(ctx, {:spell4, @gamma_rays})
    assert @gamma_rays in run.hit_by, "Gamma Rays did not hit"
    assert extra_hits(run) == []
  end

  test "another Medic's mark gives a Medic under rank two none; their own beside it does", ctx do
    other =
      enter_player(ctx.zone, @other_id, class: 4, level: 50, position: @pos, health: 1_000_000)

    press(%{ctx | player: other}, {:spell4, @annihilation_t8})
    eventually(fn -> markers(ctx, ctx.foe) == [other] end, 3_000, "the other field did not mark")
    hold_rank_two(ctx)
    flush_sent()

    # Gamma Rays lands within this time, and the other Medic's 3 s field still stands after it.
    run = press_and_collect(ctx, {:spell4, @gamma_rays}, [], 1_400)
    assert @gamma_rays in run.hit_by, "Gamma Rays did not hit"

    assert markers(ctx, ctx.foe) == [other],
           "the other Medic's mark did not last through the hits"

    assert extra_hits(run) == [], "extra damage from another Medic's mark"

    # Both fields stand: each Medic's mark is kept, and the Medic's own counts.
    press(%{ctx | player: other}, {:spell4, @annihilation_t8})
    press(ctx, {:spell4, @annihilation_t8})

    eventually(
      fn -> Enum.sort(markers(ctx, ctx.foe)) == Enum.sort([ctx.player, other]) end,
      3_000,
      "the two Medics' marks do not stand side by side"
    )

    run = press_and_collect(ctx, {:spell4, @gamma_rays})
    assert extra_hits(run) != [], "no extra damage from the Medic's own mark"
  end

  test "the field marks every foe it hits, and each takes the extra damage", ctx do
    {world_id, _instance} = ctx.zone
    second = spawn_creature(world_id, ahead(@pos, 0.0, 6.0), health: @health, level: 50)
    view(second, zone_state(ctx.zone).player_info[ctx.player].connection)

    run = annihilate_then(ctx, @annihilation_t8, {:spell4, @gamma_rays})
    hit = for {foe, @gamma_rays, _damage} <- run.hits, uniq: true, do: foe
    assert Enum.sort(hit) == Enum.sort([ctx.foe, second]), "Gamma Rays did not hit both"

    extra = run |> extra_hits() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    assert Enum.sort(extra) == Enum.sort([ctx.foe, second]), inspect(run.hits)
  end

  # -- the fight -------------------------------------------------------------------------------

  # Annihilation, then `spell` while the field stands.
  defp annihilate_then(ctx, annihilation, spell) do
    flush_sent()
    press(ctx, {:spell4, annihilation})
    # The field starts 300 ms after the press and pulses every 500 ms.
    before = collect(700, @id)
    press_and_collect(ctx, spell, before)
  end

  # Rank two on the Medic without a field.
  defp hold_rank_two(ctx) do
    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: @rank_two,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> @rank_two in auras(ctx, ctx.player) end)
  end

  defp press_and_collect(ctx, spell, before \\ [], ms \\ 2_500) do
    press(ctx, spell)
    packets = before ++ collect(ms, @id)
    hits = SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets)

    hits =
      for {caster, foe, spell4, damage} <- hits, caster == ctx.player, do: {foe, spell4, damage}

    %{
      started:
        for({:server_spell_start, data} <- packets, do: SpellPacketDecode.start(data).spell4_id),
      hits: hits,
      hit_by: hits |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    }
  end

  defp extra_hits(run), do: for({foe, @t8_damage, damage} <- run.hits, do: {foe, damage})

  # A press with the Actuators it needs and no cooldown in the way; casts under way go on.
  defp press(ctx, spell) do
    {world_id, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[ctx.player].caster, fn caster ->
        %{caster | cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
      end)
    end)

    Instance.change_vital(ctx.zone, ctx.player, @actuators, 4)
    cast(ctx.zone, ctx.player, spell, ctx.foe)
  end

  # The Medics whose mark the foe is under.
  defp markers(ctx, foe) do
    for {_id, %{spell4_id: @affected} = aura} <- Map.get(creature(ctx.zone, foe), :auras) || %{},
        uniq: true,
        do: aura.caster_guid
  end

  defp auras(ctx, guid) do
    held =
      case zone_state(ctx.zone).player_info[guid] do
        nil -> ctx.zone |> creature(guid) |> Map.get(:auras)
        info -> Map.get(info, :auras)
      end

    for {_id, aura} <- held || %{}, do: aura.spell4_id
  end
end
