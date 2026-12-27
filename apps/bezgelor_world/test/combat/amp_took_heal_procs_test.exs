defmodule BezgelorWorld.Combat.AmpTookHealProcsTest do
  @moduledoc """
  AMPs that act on something done to their holder (`Spell.Procs`):

    * Boosted Armor (Engineer): "On Taking a Heal grants a Defense for 5s" (row 136804 on trigger 21, the
      holder took a heal, casts 57333; heals: group 248).
    * Reflexive Actions (Engineer): "Taking critical damage restores ? Dash Token" (row 98740 on trigger 50,
      the holder took a critical direct hit, casts 43208; direct hits: group 333).
    * Feedback (Esper): "When your shields become depleted, you apply a ... Snare to ? foes within ?m for
      10s" (row 136376 on trigger 115, a hit took the holder's last shield, casts 57197).

  The AMPs' proc auras come from a real zone instance (the augment put on the player as the spec does). The
  heal and the critical hit are fired on those auras as the zone fires them; the shield hit is fed into the
  zone's impact path as a settled result, as `AmpDeflectedProcsTest` does.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @engineer 2
  @esper 3

  @boosted_armor 505
  @reflexive_actions 563
  @feedback 382
  @feedback_augment 57_191

  # Vitality Burst, a heal (group 248); Shred, a direct hit (group 333).
  @vitality_burst 39_223
  @shred 38_767
  @yeti_swing 3_941

  @other 0x4000_0001

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, class, amp) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    send(via(ctx.zone), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}

  defp fire(ctx, player, event, spell4) do
    {_auras, _events, casts} =
      Procs.fire(auras(ctx, player), event, player, @other, System.monotonic_time(:millisecond),
        source: %{spell4_id: spell4, root_spell4_id: 0},
        random: fn -> 0.0 end
      )

    for {_caster, request} <- casts, do: request.spell4_id
  end

  # A shield of 1,000 (property 41, ShieldCapacityMax: a test character wears no shield) holding `left`.
  defp set_shield(ctx, player, left) do
    :sys.replace_state(via(ctx.zone), fn state ->
      update_in(state.player_info[player], fn info ->
        info
        |> Map.put(:properties, Map.put(Map.get(info, :properties) || %{}, 41, 1000.0))
        |> Map.put(:shield, left)
      end)
    end)
  end

  defp foe(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # `attacker`'s hit takes `amount` of `victim`'s shield, fed in as a settled result.
  defp shield_hit(ctx, attacker, victim, amount) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} =
        Instance.handle_info(
          {:creature_spell_impact, attacker, victim, [{:consume_shield, victim, amount}], nil},
          state
        )

      settled
    end)
  end

  defp feedback_fired?(ctx, player) do
    Enum.any?(Map.values(auras(ctx, player)), fn aura ->
      aura.spell4_id == @feedback_augment and is_map(aura[:proc]) and aura.proc[:window_at] != nil
    end)
  end

  test "the three AMPs listen on triggers 21, 50 and 115; the other rows on them do not" do
    for {spell4, row, trigger} <- [{57_332, 136_804, 21}, {43_207, 98_740, 50}, {57_191, 136_376, 115}] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # A row on 21 no tooltip was checked for, a Stalker milestone (50), the Explosive Shields milestone (115).
    # (Affinity's rows on 21 listen: AffinityHealTakenTest.)
    refute Procs.listens?(%{spell4_id: 76_452, effect_id: 198_221, proc: %{trigger: 21}})
    refute Procs.listens?(%{spell4_id: 41_001, effect_id: 91_686, proc: %{trigger: 50}})
    refute Procs.listens?(%{spell4_id: 37_548, effect_id: 79_980, proc: %{trigger: 115}})

    assert 248 in Store.get_spell4_groups(@vitality_burst)
    assert 333 in Store.get_spell4_groups(@shred)
  end

  test "Boosted Armor: a heal taken casts the Defense, a hit taken does not", ctx do
    engineer = holder(ctx, 1011, @engineer, @boosted_armor)

    assert [57_333] == fire(ctx, engineer, :took_heal, @vitality_burst)
    assert [] == fire(ctx, engineer, :took_heal, @shred)
  end

  test "Reflexive Actions: a critical direct hit taken restores the Dash Token", ctx do
    engineer = holder(ctx, 1012, @engineer, @reflexive_actions)

    assert [43_208] == fire(ctx, engineer, :took_critical_damage, @yeti_swing)
  end

  test "Feedback: a hit that empties the shield sets it off, one that leaves some does not", ctx do
    esper = holder(ctx, 1013, @esper, @feedback)
    creature = foe(ctx)

    set_shield(ctx, esper, 500)
    shield_hit(ctx, creature, esper, 100)
    Process.sleep(200)
    refute feedback_fired?(ctx, esper), "Feedback fired with #{info(ctx, esper).shield} shield left"

    set_shield(ctx, esper, 50)
    shield_hit(ctx, creature, esper, 100)

    eventually(
      fn -> feedback_fired?(ctx, esper) end,
      3_000,
      "Feedback never fired when the shield ran out (shield now #{info(ctx, esper).shield})"
    )
  end
end
