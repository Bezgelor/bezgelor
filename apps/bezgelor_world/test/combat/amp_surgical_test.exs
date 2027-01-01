defmodule BezgelorWorld.Combat.AmpSurgicalTest do
  @moduledoc """
  The Medic's Surgical (AMP 730, GitHub #2911) in a real zone instance: "Every second cast of Gamma Rays and
  Triage will grant an Empower for 2s. Empower: Gamma Rays and Triage have a 100% chance to Critically hit"
  (text 533151).

  The augment 58997 has two Proc rows on trigger 10, both for spell group 744 (Gamma Rays and Triage): 208502
  casts the counter 79283 while the Medic has none of it and no Empower (prerequisite 43687), 228541 the Empower
  79275 while the counter is there (43688). The Empower takes the counter off (row 228542) and names the spells
  that crit: groups 745 (Gamma Rays with its two side beams) and 746 (Triage).

  The Medic's own critical hit chance is 0, so every critical hit here is the Empower's.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.DefensiveEffectsCase
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log
  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @surgical 730
  @counter 79_283
  @empower 79_275
  # Gamma Rays strikes the foe with its centre beam and, by proxy, its two side beams.
  @gamma_rays 29_874
  @triage 29_888
  # A Medic attack outside groups 744 and 745.
  @discharge 58_832
  @hit 2
  @critical 1

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    %{zone: zone, world_id: world_id, id: 730}
  end

  defp medic(ctx, amp?) do
    player =
      enter_player(ctx.zone, ctx.id, class: @medic, level: 50, position: @pos, health: 1_000_000)

    foe = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 50_000_000)

    # No critical hit chance of the Medic's own (rating 34, base 102).
    update_info(ctx.zone, player, fn info ->
      update_in(info, [:properties], &Map.merge(&1, %{34 => 0.0, 102 => 0.0}))
    end)

    if amp? do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(@surgical)
      send(GenServer.whereis(via(ctx.zone)), {:spec_auras, player, [], [augment]})

      eventually(
        fn ->
          Enum.any?(auras(ctx.zone, player), &(&1.spell4_id == augment and is_map(&1[:proc])))
        end,
        5_000,
        "Surgical's augment spell #{augment} never put its procs on the Medic"
      )
    end

    Map.merge(ctx, %{player: player, foe: foe})
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)

  defp update_info(zone, player, fun),
    do: :sys.replace_state(via(zone), &update_in(&1.player_info[player], fun))

  defp auras(zone, player),
    do: Map.values(Map.get(zone_state(zone).player_info[player], :auras) || %{})

  # Which of Surgical's two buffs the Medic has.
  defp buffs(ctx) do
    ids = Enum.map(auras(ctx.zone, ctx.player), & &1.spell4_id)
    for {name, id} <- [counter: @counter, empower: @empower], id in ids, do: name
  end

  # Keep the Empower on past its 2 s, so that a slow machine does not end it between two casts.
  defp hold_empower(ctx) do
    until = System.monotonic_time(:millisecond) + 60_000

    update_info(ctx.zone, ctx.player, fn info ->
      update_in(
        info.auras,
        &Map.new(&1, fn {id, aura} ->
          {id, if(aura.spell4_id == @empower, do: %{aura | expires_at: until}, else: aura)}
        end)
      )
    end)
  end

  # One cast of `spell4_id` that does `count` things to `target`: their combat results.
  defp use_ability(ctx, spell4_id, target, count) do
    :ok = Instance.update_entity(ctx.zone, ctx.player, &%{&1 | health: 100_000})
    # Gamma Rays spends Actuators (Resource1), which do not come back in combat.
    update_info(ctx.zone, ctx.player, &put_in(&1.vitals[Vital.resource1()], 4.0))
    flush_sent()

    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: spell4_id,
      target_id: target,
      user_initiated: false
    })

    deadline = System.monotonic_time(:millisecond) + 10_000
    results = await_results(target, count, deadline, [])

    assert length(results) == count,
           "Spell4 #{spell4_id} landed #{inspect(results)}, not #{count} result(s)"

    # The zone has taken in what the cast set off.
    Process.sleep(150)
    results
  end

  defp await_results(target, count, deadline, acc) when length(acc) < count do
    receive do
      {:sent, _id, opcode, data} ->
        await_results(target, count, deadline, acc ++ results(opcode, data, target))
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> acc
    end
  end

  defp await_results(_target, _count, _deadline, acc), do: acc

  defp gamma_rays(ctx), do: use_ability(ctx, @gamma_rays, ctx.foe, 3)
  defp triage(ctx), do: use_ability(ctx, @triage, ctx.player, 1)

  defp results(:server_spell_go, data, target) do
    for %{unit_id: ^target, effects: effects} <- SpellPacketDecode.go(data).targets,
        %{damage: %{combat_result: result}} <- effects,
        do: result
  end

  defp results(:server_spell_effect_result_announce, data, target) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{target_id: ^target, results: results} -> Enum.map(results, & &1.combat_result)
      _ -> []
    end
  end

  defp results(_opcode, _data, _target), do: []

  test "every second Gamma Rays grants the Empower, and the next one crits with all three beams",
       ctx do
    ctx = medic(ctx, true)

    # One press counts once, its two side beams (outside group 744) included.
    assert gamma_rays(ctx) == [@hit, @hit, @hit]
    assert buffs(ctx) == [:counter]

    # The cast that grants the Empower does not crit itself, nor do its side beams.
    assert gamma_rays(ctx) == [@hit, @hit, @hit]
    assert buffs(ctx) == [:empower]
    hold_empower(ctx)

    # The Empower is not used up, and a cast under it does not count towards the next.
    assert gamma_rays(ctx) == [@critical, @critical, @critical]
    assert gamma_rays(ctx) == [@critical, @critical, @critical]
    assert buffs(ctx) == [:empower]

    DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.player, @empower)
    assert gamma_rays(ctx) == [@hit, @hit, @hit]
    assert buffs(ctx) == [:counter]
  end

  test "Triage counts too, and its heal crits under the Empower", ctx do
    ctx = medic(ctx, true)

    assert triage(ctx) == [@hit]
    assert buffs(ctx) == [:counter]
    assert gamma_rays(ctx) == [@hit, @hit, @hit]
    assert buffs(ctx) == [:empower]
    hold_empower(ctx)
    assert triage(ctx) == [@critical]
  end

  test "another attack neither counts nor crits under the Empower", ctx do
    ctx = medic(ctx, true)

    assert use_ability(ctx, @discharge, ctx.foe, 1) == [@hit]
    assert buffs(ctx) == []

    gamma_rays(ctx)
    assert use_ability(ctx, @discharge, ctx.foe, 1) == [@hit]
    assert buffs(ctx) == [:counter]

    gamma_rays(ctx)
    hold_empower(ctx)
    assert use_ability(ctx, @discharge, ctx.foe, 1) == [@hit]
    assert buffs(ctx) == [:empower]
  end

  test "without the AMP nothing counts and nothing crits", ctx do
    ctx = medic(ctx, false)

    for _ <- 1..3, do: assert(gamma_rays(ctx) == [@hit, @hit, @hit])
    assert triage(ctx) == [@hit]
    assert buffs(ctx) == []
  end
end
