defmodule BezgelorWorld.Combat.UnstableVolatilityTest do
  @moduledoc """
  The Engineer AMP Unstable Volatility (587, augment 57424) in a real zone instance. Tooltip 532092:
  "Landing a hit with direct damage applies 1 stack of $(spell=57425). Reaching $(spell=57425.sc)
  stacks of $(spell=57425) deals $(eff=137152.input0pct) damage." The stack cap is 3 (Spell4StackGroup
  1218). Its two Proc rows (trigger 12, spell group 333) test the caster's stacks on the foe: 137149
  marks it (57425) below 2 (Prerequisite 23512) and 137151 casts the burst (57426) at exactly 2
  (23513), which removes the marks. So every third hit bursts, also when hits land together.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @max_health 50_000_000
  @amp 587
  @mark 57_425
  @burst 57_426
  # Bolt Caster (Spell4Base 20763, its tier 1 Spell4 34836) lands three direct hits a cast.
  @bolt_caster_base 20_763
  @bolt_caster 34_836
  @direct_hits 333
  # Energy Auger's damage over time.
  @auger_dot 35_911

  # Assault Rating 4000 is 1000 Assault Power (GameFormula 1266); no critical hits or Multi-Hits.
  @properties %{35 => 4_000.0, 34 => 0.0, 102 => 0.0, 29 => 0.0, 154 => 0.0}
  # Row 137152: 0.1 x Assault Power + 6.99 x level, at level 50.
  @burst_raw trunc(0.1 * 1_000 + 6.99 * 50)

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # A level 50 Engineer, with the AMP's augment spell on unless `amp?` is false, and its target.
  defp engineer(ctx, id, amp? \\ true) do
    player = enter_player(ctx.zone, id, class: 2, level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 4.0), health: @max_health, level: 50)
    view(creature, zone_state(ctx.zone).player_info[player].connection)
    Instance.set_target(ctx.zone, player, creature)

    :sys.replace_state(zone_pid(ctx), fn state ->
      update_in(state.player_info[player].properties, &Map.merge(&1, @properties))
    end)

    if amp? do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(@amp)
      send(zone_pid(ctx), {:spec_auras, player, [], [augment]})

      eventually(fn ->
        auras = Map.get(zone_state(ctx.zone).player_info[player], :auras, %{})
        Enum.count(Map.values(auras), &(&1.spell4_id == augment and is_map(&1[:proc]))) == 2
      end)
    end

    flush_sent()
    %{id: id, player: player, creature: creature}
  end

  defp zone_pid(%{zone: {world_id, instance}}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  # `n` hits of 1 damage from `spell4_id`, all in the zone's mailbox before it handles the first,
  # as the bolts of one cast can be.
  defp land_together(ctx, fight, n, spell4_id \\ @bolt_caster) do
    pid = zone_pid(ctx)
    source = %{spell4_id: spell4_id, root_spell4_id: spell4_id}
    :ok = :sys.suspend(pid)

    for _ <- 1..n,
        do:
          send(
            pid,
            {:spell_impact, fight.player, fight.creature, [{:damage, fight.creature, 1, source}],
             nil}
          )

    :ok = :sys.resume(pid)
    # The hits are handled once the zone answers (its first proc cast can be slow).
    zone_state(ctx.zone)
  end

  defp stacks(ctx, fight),
    do:
      ctx.zone
      |> creature(fight.creature)
      |> Map.get(:auras, %{})
      |> Auras.stack_counts()
      |> Map.get(@mark, 0)

  defp lost(ctx, fight), do: @max_health - creature(ctx.zone, fight.creature).entity.health

  # The AMP's casts the client was shown within `ms`, in order, and the bursts' damage results.
  defp shown(fight, ms) do
    packets = collect(ms, fight.id)

    casts =
      for {:server_spell_start, bin} <- packets,
          %{caster_id: caster} = start <- [SpellPacketDecode.start(bin)],
          caster == fight.player and start.spell4_id in [@mark, @burst],
          do: start

    burst_ids = for %{spell4_id: @burst, server_unique_id: id} <- casts, do: id

    bursts =
      for {:server_spell_go, bin} <- packets,
          go = SpellPacketDecode.go(bin),
          go.server_unique_id in burst_ids,
          target <- go.targets,
          %{damage: %{} = damage} <- target.effects,
          do: damage

    {Enum.map(casts, & &1.spell4_id), bursts}
  end

  test "hits one at a time: mark, mark, burst and reset, for two cycles", ctx do
    fight = engineer(ctx, 2_911)

    trace =
      for _ <- 1..6 do
        before = lost(ctx, fight)
        land_together(ctx, fight, 1)
        {casts, bursts} = shown(fight, 100)
        # The hit's own 1 damage aside, the foe loses what the burst shows and nothing else.
        assert lost(ctx, fight) - before - 1 == bursts |> Enum.map(& &1.adjusted) |> Enum.sum()
        {casts, stacks(ctx, fight), Enum.map(bursts, & &1.raw)}
      end

    cycle = [{[@mark], 1, []}, {[@mark], 2, []}, {[@burst], 0, [@burst_raw]}]
    assert trace == cycle ++ cycle
  end

  test "hits landing together: each third one bursts, none passes the burst's stack count", ctx do
    fight = engineer(ctx, 2_912)

    land_together(ctx, fight, 6)
    {casts, bursts} = shown(fight, 300)

    assert casts == [@mark, @mark, @burst, @mark, @mark, @burst]
    assert Enum.map(bursts, & &1.raw) == [@burst_raw, @burst_raw]
    assert stacks(ctx, fight) == 0
    assert lost(ctx, fight) == 6 + (bursts |> Enum.map(& &1.adjusted) |> Enum.sum())
  end

  test "Bolt Caster's three bolts burst once a cast", ctx do
    fight = engineer(ctx, 2_913)

    for n <- 1..2 do
      Instance.change_vital(ctx.zone, fight.player, 6, 1_000)
      cast(ctx.zone, fight.player, @bolt_caster_base, fight.creature, n)
      {casts, bursts} = shown(fight, 1_800)
      assert casts == [@mark, @mark, @burst], "cast #{n}: #{inspect(casts)}"
      assert Enum.map(bursts, & &1.raw) == [@burst_raw]
      assert stacks(ctx, fight) == 0
    end

    assert_consistent(ctx.zone, grace_ms: 800)
  end

  # One damage row for the main target and one for the area (38093), or one for both (41343): one hit either way.
  for {name, spell4_id} <- [{"Target Acquisition", 38_093}, {"Bio Shell", 41_343}] do
    test "#{name}'s main target, which stands in its area too, is marked once a cast", ctx do
      fight = engineer(ctx, 2_917)

      casts =
        for n <- 1..3 do
          Instance.cast_spell(ctx.zone, fight.player, %{
            spell4_id: unquote(spell4_id),
            target_id: fight.creature,
            client_cast_id: n,
            user_initiated: false
          })

          before = lost(ctx, fight)
          {casts, _bursts} = shown(fight, 1_500)
          assert lost(ctx, fight) > before, "cast #{n} did not hit"
          casts
        end

      assert casts == [[@mark], [@mark], [@burst]]
    end
  end

  test "two hits together mark twice and do not burst", ctx do
    fight = engineer(ctx, 2_914)
    land_together(ctx, fight, 2)
    assert {[@mark, @mark], []} = shown(fight, 300)
    assert stacks(ctx, fight) == 2
    assert lost(ctx, fight) == 2
  end

  test "damage over time neither marks nor bursts", ctx do
    assert @direct_hits in Store.get_spell4_groups(@bolt_caster)
    refute @direct_hits in Store.get_spell4_groups(@auger_dot)

    fight = engineer(ctx, 2_915)
    land_together(ctx, fight, 3, @auger_dot)
    assert {[], []} = shown(fight, 300)
    assert stacks(ctx, fight) == 0
    assert lost(ctx, fight) == 3
  end

  test "without the AMP the same hits do neither", ctx do
    fight = engineer(ctx, 2_916, false)
    land_together(ctx, fight, 3)
    assert {[], []} = shown(fight, 300)
    assert stacks(ctx, fight) == 0
    assert lost(ctx, fight) == 3
  end
end
