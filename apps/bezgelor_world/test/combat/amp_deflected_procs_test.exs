defmodule BezgelorWorld.Combat.AmpDeflectedProcsTest do
  @moduledoc """
  AMPs that act when their holder's attack is deflected (Proc trigger 52, `Spell.Procs` `@deflected_amps`),
  in a real zone instance:

    * Riposte (Stalker): "When your attack is Deflected gain an Empower" (row 148234 casts 61031).

  The deflect is fed into the zone's impact path as a settled result, as `DecimateDeflectTest` does: the
  dispatch, the proc checks and the proc's cast run through their normal paths.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.{Procs, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5

  # Riposte (Stalker AMP 899): augment 59438, row 148234 casts the Empower 61031 (direct hits: group 333).
  @riposte 899
  @empower 61_031

  # "Riposte Regen" (79258): +10 to Resource3 (Vital 8), the Stalker's Suit Power, while under the Empower.
  @suit_power 8

  # Shred's damage (38767, group 333) under its base spell 38765.
  @shred %{spell4_id: 38_767, root_spell4_id: 38_765}
  # A creature's swing (Ice Yeti Swing 3941).
  @yeti_swing %{spell4_id: 3_941, root_spell4_id: 0}

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, amp) do
    player = enter_player(ctx.zone, id, class: @stalker, level: 50, position: @pos)

    if amp do
      {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
      send(via(ctx.zone), {:spec_auras, player, [], [augment]})

      eventually(
        fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
        5_000,
        "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
      )
    end

    player
  end

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  defp foe(ctx) do
    {world_id, _instance} = ctx.zone
    guid = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # `victim` deflects `attacker`'s hit with `source`, fed in as a settled result.
  defp deflect(ctx, impact_kind, attacker, victim, source) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} =
        Instance.handle_info({impact_kind, attacker, victim, [{:avoided, victim, attacker, source}], nil}, state)

      settled
    end)
  end

  test "the three class AMPs listen for a deflected attack; the shared Engineer row does not" do
    for {spell4, row} <- [{57_019, 135_922}, {58_879, 141_471}, {59_438, 148_234}, {59_438, 208_372}] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: 52}}), "row #{row}"
    end

    refute Procs.listens?(%{spell4_id: 57_429, effect_id: 137_156, proc: %{trigger: 52}})
  end

  test "Riposte: the Stalker's deflected Shred brings the Empower", ctx do
    stalker = holder(ctx, 971, @riposte)
    creature = foe(ctx)

    deflect(ctx, :spell_impact, stalker, creature, @shred)

    eventually(
      fn -> has?(ctx, stalker, @empower) end,
      3_000,
      "no Riposte Empower (#{@empower}) after a deflected Shred; auras: #{inspect(ids(ctx, stalker))}"
    )
  end

  test "Riposte: a second deflect while under the Empower gives 10 Suit Power", ctx do
    stalker = holder(ctx, 974, @riposte)
    creature = foe(ctx)
    {:ok, key, _stat, _max} = Vital.resource(@suit_power, @stalker)
    suit_power = fn -> Map.get(zone_state(ctx.zone).player_info[stalker].vitals, key, 0) || 0 end

    :sys.replace_state(via(ctx.zone), fn state -> put_in(state.player_info[stalker].vitals[key], 0) end)

    deflect(ctx, :spell_impact, stalker, creature, @shred)
    eventually(fn -> has?(ctx, stalker, @empower) end, 3_000, "no Riposte Empower after the first deflect")
    first = suit_power.()

    # The rows fire once a second (dataBits04 1000).
    Process.sleep(1_100)
    deflect(ctx, :spell_impact, stalker, creature, @shred)

    eventually(
      fn -> suit_power.() >= first + 10 end,
      3_000,
      "no +10 Suit Power on the second deflect (#{first} -> #{suit_power.()}); auras: #{inspect(ids(ctx, stalker))}"
    )
  end

  test "Riposte: the Stalker deflecting a creature's swing brings no Empower", ctx do
    stalker = holder(ctx, 972, @riposte)
    creature = foe(ctx)

    deflect(ctx, :creature_spell_impact, creature, stalker, @yeti_swing)
    Process.sleep(300)
    refute has?(ctx, stalker, @empower)
  end

  test "without the AMP a deflected attack brings no Empower", ctx do
    stalker = holder(ctx, 973, nil)
    creature = foe(ctx)

    deflect(ctx, :spell_impact, stalker, creature, @shred)
    Process.sleep(300)
    refute has?(ctx, stalker, @empower)
  end
end
