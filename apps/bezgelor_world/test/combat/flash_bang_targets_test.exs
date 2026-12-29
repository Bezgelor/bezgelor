defmodule BezgelorWorld.Combat.FlashBangTargetsTest do
  @moduledoc """
  The Warrior's Flash Bang (Spell4Base 18547) hits each foe once and destroys one Interrupt Armor.

  Tier 1 (32320) proxies its blast (47202) at the foes in its area. The blast's Damage and Blind rows
  (Spell4Effects 110720 and 110721) are aimed at its primary target and at its area (targetFlags 0x6), and
  the primary target stands in the area: it took both rows twice, and lost 2 Interrupt Armor for the 1 in
  the Blind row's dataBits03, which the tooltip prints (GitHub #2911).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @flash_bang 32_320
  @blast 47_202
  # Engineer, Target Acquisition's damage: a Damage row for the primary target and one for the area.
  @target_acquisition 38_093
  @health 50_000_000
  @armor 5
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp caster(ctx, id, class) do
    player =
      enter_player(ctx.zone, id,
        class: class,
        level: 50,
        position: @pos,
        yaw: 0.0,
        health: 1_000_000
      )

    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    player
  end

  defp foe(ctx, player, distance, armor \\ @armor) do
    foe =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance),
        health: @health,
        level: 50,
        interrupt_armor: armor
      )

    view(foe, zone_state(ctx.zone).player_info[player].connection)
    foe
  end

  # The player's damage hits by unit, `[{spell4_id, amount}]`, after one cast.
  defp hits(ctx, id, player, spell4_id, target) do
    flush_sent()
    cast(ctx.zone, player, {:spell4, spell4_id}, target, 1)
    shown_hits(id, player, spell4_id)
  end

  defp shown_hits(id, player, spell4_id) do
    2_000 |> collect(id) |> by_unit(player, spell4_id)
  end

  defp by_unit(packets, player, spell4_id) do
    packets
    |> SpellPacketDecode.go_hits({player, spell4_id})
    |> Enum.filter(fn {caster, _, _, _} -> caster == player end)
    |> Enum.group_by(&elem(&1, 1), fn {_, _, spell, amount} -> {spell, amount} end)
  end

  # What the Multi-Hit of the hit of `amount` on `foe` added: one player's hit in twenty has one.
  defp multi_hit(packets, foe, amount) do
    Enum.sum(
      for {:server_spell_go, bin} <- packets,
          %{unit_id: ^foe, effects: effects} <- SpellPacketDecode.go(bin).targets,
          %{damage: %{adjusted: ^amount}, additional: additional} <- effects,
          %{adjusted: extra} <- additional,
          do: extra
    )
  end

  defp armor(ctx, foe), do: Map.get(creature(ctx.zone, foe), :interrupt_armor)
  defp lost(ctx, foe), do: @health - creature(ctx.zone, foe).entity.health

  defp target_flags(spell4_id, type),
    do:
      for(
        %{effectType: ^type, targetFlags: flags} <- Store.get_spell4_effects(spell4_id),
        do: flags
      )

  test "the data: the blast's Damage and Blind rows are aimed at both roles, and the Blind destroys 1" do
    assert target_flags(@blast, 0x08) == [6]

    assert [%{targetFlags: 6, dataBits00: 15, dataBits03: 1}] =
             for(%{effectType: 4} = r <- Store.get_spell4_effects(@blast), do: r)

    assert Enum.sort(target_flags(@target_acquisition, 0x08)) == [2, 4]
  end

  test "a lone foe is hit once and loses 1 Interrupt Armor", ctx do
    player = caster(ctx, 1, 1)
    foe = foe(ctx, player, 4.0)

    flush_sent()
    cast(ctx.zone, player, {:spell4, @flash_bang}, foe, 1)

    # Read as the blast lands, before the auto-attack it starts: both rows land in one step of the zone.
    eventually(fn -> lost(ctx, foe) > 0 end)
    lost = lost(ctx, foe)

    packets = collect(2_000, 1)

    assert %{^foe => [{@blast, amount}]} = by_unit(packets, player, @flash_bang)
    assert lost == amount + multi_hit(packets, foe, amount)
    assert armor(ctx, foe) == @armor - 1
  end

  test "a foe without Interrupt Armor is hit once and blinded once", ctx do
    player = caster(ctx, 2, 1)
    foe = foe(ctx, player, 4.0, 0)

    assert %{^foe => [{@blast, _}]} = hits(ctx, 2, player, @flash_bang, foe)

    assert [%{duration: 3_750}] =
             for(
               %{spell4_id: @blast, cc_state: 15} = aura <-
                 Map.values(creature(ctx.zone, foe).auras),
               do: aura
             )
  end

  test "every foe in the blast is hit once and loses 1 Interrupt Armor", ctx do
    player = caster(ctx, 3, 1)
    foes = for distance <- [3.0, 4.0, 5.0], do: foe(ctx, player, distance)

    hits = hits(ctx, 3, player, @flash_bang, hd(foes))

    for foe <- foes do
      assert [{@blast, _}] = hits[foe]
      assert armor(ctx, foe) == @armor - 1
    end
  end

  # Two rows, one for each role: the main target takes its own and not the area's (`Spell.MainTargetDamageRowTest`).
  test "a spell with one Damage row for each role hits its main target once", ctx do
    player = caster(ctx, 4, 2)
    foe = foe(ctx, player, 4.0)
    beside = foe(ctx, player, 6.0)

    hits = hits(ctx, 4, player, @target_acquisition, foe)
    assert length(hits[foe]) == 1
    assert length(hits[beside]) == 1
  end
end
