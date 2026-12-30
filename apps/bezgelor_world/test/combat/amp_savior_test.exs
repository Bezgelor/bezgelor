defmodule BezgelorWorld.Combat.AmpSaviorTest do
  @moduledoc """
  Savior (Spellslinger AMP 214, augment 56692): "Landing a direct heal grants Savior to the target for 4s"
  (row 135354 on trigger 20 casts 80485 at the unit healed). Savior (80485) has two rows that cast its heal over
  time 56696 (row 135367, a tick as it lands and every 2 s for 4 s: 0, 2 and 4 s), both at 30% health or less (prerequisite 9307): 213209, a
  Proxy that looks once, as Savior lands, and 213211, a proc on trigger 40 that waits on a unit above 30%
  (37998) for its health to fall. 56696 takes Savior off (row 213212).

  A real zone: the Spellslinger casts Dual Fire's heal (39068) and hits on the ally go through the zone's
  impact path.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @warrior 1
  @spellslinger 7

  @savior_amp 214
  @savior 80_485
  @savior_proc_row 213_211
  @savior_heal 56_696
  @savior_heal_row 135_367
  @dual_fire 39_068
  @yeti_swing 3_941

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp slinger(ctx, id, amp) do
    guid =
      enter_player(ctx.zone, id,
        class: @spellslinger,
        level: 50,
        position: @pos,
        health: 1_000_000
      )

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, guid, [], [augment]})

      eventually(
        fn -> has?(ctx, guid, augment) end,
        5_000,
        "AMP #{amp}'s augment #{augment} never landed"
      )
    end

    guid
  end

  defp ally(ctx, id),
    do:
      enter_player(ctx.zone, id,
        class: @warrior,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        health: 1_000_000
      )

  defp foe(ctx) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 5.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp auras(ctx, guid), do: Map.get(zone_state(ctx.zone).player_info[guid], :auras) || %{}

  defp ids(ctx, guid),
    do: auras(ctx, guid) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp has?(ctx, guid, spell4), do: spell4 in ids(ctx, guid)

  defp percent(ctx, guid) do
    %{health: health, max_health: max} = player(ctx.zone, guid)
    health * 100 / max
  end

  defp set_percent(ctx, guid, pct),
    do: set_player_health(ctx.zone, guid, div(player(ctx.zone, guid).max_health * pct, 100))

  # A settled hit from `attacker` that leaves `victim` at `pct` percent health.
  defp hit_down_to(ctx, attacker, victim, pct) do
    %{health: health, max_health: max} = player(ctx.zone, victim)
    source = %{spell4_id: @yeti_swing, root_spell4_id: 0}
    damage = {:damage, victim, health - div(max * pct, 100), source}

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, after_hit} =
        Instance.handle_info({:creature_spell_impact, attacker, victim, [damage], nil}, state)

      after_hit
    end)
  end

  # Dual Fire's heal lands on the ally.
  defp heal(ctx, slinger, ally) do
    before = player(ctx.zone, ally).health
    :ok = cast(ctx.zone, slinger, {:spell4, @dual_fire})

    eventually(
      fn -> player(ctx.zone, ally).health > before + 500 end,
      3_000,
      "Dual Fire did not heal the ally: #{before} -> #{player(ctx.zone, ally).health}"
    )
  end

  # Savior is on the ally, whose health is above the threshold.
  defp grant(ctx, slinger, ally) do
    heal(ctx, slinger, ally)

    eventually(
      fn -> has?(ctx, ally, @savior) end,
      3_000,
      "no Savior on the ally: #{inspect(ids(ctx, ally))}"
    )
  end

  defp heal_aura(ctx, guid),
    do: Enum.find(Map.values(auras(ctx, guid)), &(&1.effect_id == @savior_heal_row))

  # Increases of the unit's health above 300 in `ms`.
  defp gains(ctx, guid, ms) do
    until = System.monotonic_time(:millisecond) + ms
    gains(ctx, guid, until, player(ctx.zone, guid).health, [])
  end

  defp gains(ctx, guid, until, last, acc) do
    if System.monotonic_time(:millisecond) >= until do
      Enum.reverse(acc)
    else
      Process.sleep(50)
      health = player(ctx.zone, guid).health

      gains(
        ctx,
        guid,
        until,
        health,
        if(health - last > 300, do: [health - last | acc], else: acc)
      )
    end
  end

  # The ticks at 2 and 4 s, and the one of the landing unless it came before the test looked.
  defp assert_ticks(gains), do: assert(length(gains) in 2..3, "the heal ticked #{inspect(gains)}")

  test "Savior's own proc listens for its holder's health; the Medic's resurrection on trigger 40 does not" do
    aura = %{spell4_id: @savior, effect_id: @savior_proc_row, proc: %{trigger: 40}}
    assert Procs.listens?(aura)
    assert Procs.watches_health_changes?(%{1 => aura})
    refute Procs.listens?(%{spell4_id: 30_330, effect_id: 95_248, proc: %{trigger: 40}})
  end

  test "health falling below 30% under Savior starts the heal, which ticks three times and takes Savior off",
       ctx do
    slinger = slinger(ctx, 2141, @savior_amp)
    ally = ally(ctx, 2142)
    foe = foe(ctx)
    set_percent(ctx, ally, 50)
    grant(ctx, slinger, ally)
    refute has?(ctx, ally, @savior_heal), "the heal ran at #{percent(ctx, ally)}% health"

    hit_down_to(ctx, foe, ally, 20)

    eventually(
      fn -> heal_aura(ctx, ally) end,
      1_500,
      "no Savior heal at #{percent(ctx, ally)}% health; the ally's auras: #{inspect(ids(ctx, ally))}"
    )

    assert heal_aura(ctx, ally).caster_guid == slinger
    refute has?(ctx, ally, @savior), "Savior stayed on beside its heal"
    refute has?(ctx, slinger, @savior_heal), "the heal went to the Spellslinger"

    assert_ticks(gains(ctx, ally, 5_000))
    refute has?(ctx, ally, @savior_heal), "the heal outlived its 4 s"
  end

  test "the last of two Spellslingers to grant Savior owns its healing ticks", ctx do
    first = slinger(ctx, 2151, @savior_amp)
    second = slinger(ctx, 2152, @savior_amp)
    target = ally(ctx, 2153)
    attacker = foe(ctx)
    set_percent(ctx, target, 50)

    # Both the waiting proc and the heal use a shared slot with a cap of one.
    owners = fn row ->
      for %{effect_id: ^row, caster_guid: owner} <- Map.values(auras(ctx, target)), do: owner
    end

    grant(ctx, first, target)
    assert owners.(@savior_proc_row) == [first]
    heal(ctx, second, target)

    eventually(
      fn -> owners.(@savior_proc_row) == [second] end,
      3_000,
      "the second Savior did not replace the first"
    )

    refute has?(ctx, target, @savior_heal)
    hit_down_to(ctx, attacker, target, 20)

    eventually(
      fn -> owners.(@savior_heal_row) == [second] end,
      1_500,
      "the new Savior did not start its heal on the ally"
    )

    refute has?(ctx, target, @savior)
    refute has?(ctx, first, @savior_heal)
    refute has?(ctx, second, @savior_heal)
    assert_ticks(gains(ctx, target, 5_000))
    refute has?(ctx, target, @savior_heal)
  end

  test "a heal on an ally still below 30% starts the heal at once", ctx do
    slinger = slinger(ctx, 2143, @savior_amp)
    ally = ally(ctx, 2144)
    set_percent(ctx, ally, 10)
    heal(ctx, slinger, ally)

    eventually(
      fn -> heal_aura(ctx, ally) end,
      1_500,
      "no Savior heal at #{percent(ctx, ally)}% health; the ally's auras: #{inspect(ids(ctx, ally))}"
    )
  end

  test "health that falls but stays above 30% starts nothing", ctx do
    slinger = slinger(ctx, 2145, @savior_amp)
    ally = ally(ctx, 2146)
    foe = foe(ctx)
    set_percent(ctx, ally, 60)
    grant(ctx, slinger, ally)

    hit_down_to(ctx, foe, ally, 40)
    Process.sleep(500)
    assert has?(ctx, ally, @savior)
    refute has?(ctx, ally, @savior_heal), "the heal ran at #{percent(ctx, ally)}% health"
  end

  test "after Savior's 4 s a fall below 30% starts nothing", ctx do
    slinger = slinger(ctx, 2147, @savior_amp)
    ally = ally(ctx, 2148)
    foe = foe(ctx)
    set_percent(ctx, ally, 50)
    grant(ctx, slinger, ally)
    eventually(fn -> not has?(ctx, ally, @savior) end, 6_000, "Savior never ended")

    hit_down_to(ctx, foe, ally, 20)
    Process.sleep(500)
    refute has?(ctx, ally, @savior_heal)
  end

  test "without the AMP a healed ally gets neither Savior nor its heal", ctx do
    slinger = slinger(ctx, 2149, nil)
    ally = ally(ctx, 2150)
    foe = foe(ctx)
    set_percent(ctx, ally, 50)
    heal(ctx, slinger, ally)

    hit_down_to(ctx, foe, ally, 20)
    Process.sleep(500)
    refute has?(ctx, ally, @savior)
    refute has?(ctx, ally, @savior_heal)
  end
end
