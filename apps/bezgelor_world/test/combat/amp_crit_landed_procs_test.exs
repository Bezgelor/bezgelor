defmodule BezgelorWorld.Combat.AmpCritLandedProcsTest do
  @moduledoc """
  AMPs that act when their holder lands a critical hit (Proc trigger 49, `Spell.Procs`
  `@crit_landed_amps`) or a critical heal (Proc trigger 147, `@heal_crit_amps`):

    * Keep Up (Stalker): "Landing a Critical Hit has a 100% chance to grant a Swiftness" (row 142295
      casts 61026 on the holder; direct hits: group 333).
    * Hyper Shield (Spellslinger): "Landing a direct Critical Heal grants a 100% absorb for 5s" (row
      135971 casts 78866 at the unit healed; heals: group 248).

  The AMPs' proc auras come from a real zone instance (the augment put on the player as the spec does);
  the events are fired on those auras as the zone fires them. A critical direct heal must also report
  `:heal_crit`, a critical tick of a heal over time not.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{Caster, Procs}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5
  @spellslinger 7

  # Keep Up (Stalker AMP 878): augment 59414, row 142295 casts the Swiftness 61026.
  @keep_up 878
  @keep_up_swiftness 61_026
  # Hyper Shield (Spellslinger AMP 260): augment 57034, row 135971 casts the absorb 78866.
  @hyper_shield 260
  @hyper_absorb 78_866

  # Shred, a direct hit (group 333); Vitality Burst, a heal (group 248).
  @shred 38_767
  @vitality_burst 39_223

  @foe 0x4000_0001
  @ally 0x2000_0099

  @heal %{id: 10, effectType: 10, targetFlags: 2, dataBits00: 0x3F80_0000, dataBits01: 100}
  @spell %{id: 200_000}

  defp healer_unit(guid, health) do
    %{
      guid: guid,
      type: :player,
      faction: 167,
      level: 50,
      alive?: true,
      health: health,
      max_health: 1_000,
      properties: %{102 => 1.0, 112 => 0.0, 154 => 0.25, 158 => 0.0, 162 => 1.0, 163 => 1.0}
    }
  end

  # Every 1-in-10,000 roll is 1: the heal crits.
  defp crit_roll(95, 103), do: 100
  defp crit_roll(1, 10_000), do: 1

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

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  defp fire(ctx, player, event, other, spell4) do
    {_auras, _events, casts} =
      Procs.fire(auras(ctx, player), event, player, other, System.monotonic_time(:millisecond),
        source: %{spell4_id: spell4, root_spell4_id: 0},
        random: fn -> 0.0 end
      )

    for {_caster, request} <- casts, do: request
  end

  test "the class AMPs listen on triggers 49 and 147; the item special on 147 does not" do
    for {spell4, row, trigger} <- [
          {59_082, 147_629, 49},
          {40_933, 91_485, 49},
          {40_963, 91_568, 49},
          {59_414, 142_295, 49},
          {57_133, 136_258, 147},
          {57_644, 137_867, 147},
          {57_034, 135_971, 147}
        ] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # Item Special "Probing Strike" stays off.
    refute Procs.listens?(%{spell4_id: 40_433, effect_id: 100_418, proc: %{trigger: 147}})

    assert 333 in Store.get_spell4_groups(@shred)
    assert 248 in Store.get_spell4_groups(@vitality_burst)
  end

  test "Keep Up: a direct critical hit casts the Swiftness, a critical tick does not", ctx do
    stalker = holder(ctx, 991, @stalker, @keep_up)

    assert [%{spell4_id: @keep_up_swiftness}] = fire(ctx, stalker, :crit_landed, @foe, @shred)
    assert [] == fire(ctx, stalker, :periodic_crit_landed, @foe, @shred)
  end

  test "Hyper Shield: a critical heal casts the absorb at the unit healed; a critical hit does not", ctx do
    slinger = holder(ctx, 992, @spellslinger, @hyper_shield)

    assert [%{spell4_id: @hyper_absorb, target_id: @ally}] = fire(ctx, slinger, :heal_crit, @ally, @vitality_burst)
    assert [] == fire(ctx, slinger, :crit_landed, @foe, @shred)
  end

  describe "a critical heal reports :heal_crit" do
    test "a direct critical heal does, a critical tick of a heal over time does not" do
      caster = healer_unit(1, 1_000)
      target = healer_unit(2, 500)
      targets = [%{unit: target, flags: 2, effects: []}]
      world = %{effect_id: fn -> 1 end, random: &crit_roll/2}

      {[%{effects: [%{damage: %{combat_result: 1}}]}], actions, []} =
        Caster.run_effect(@heal, @spell, caster, {targets, [], []}, world, %{root_spell4_id: 0})

      assert [{:heal_crit, 1, 2, %{spell4_id: 200_000}}] = for({:heal_crit, _, _, _} = a <- actions, do: a)

      tick = %{
        effect_unique_id: 1,
        periodic: %{kind: :heal, effect: Map.put(@heal, :tickTime, 1_000), spell4: @spell, caster: caster}
      }

      tick_actions = Caster.periodic_tick(tick, target, random: &crit_roll/2)
      assert Enum.any?(tick_actions, &match?({:heal, 2, _}, &1))
      refute Enum.any?(tick_actions, &match?({:heal_crit, _, _, _}, &1))
    end
  end
end
