defmodule BezgelorWorld.Combat.AmpResourceKillProcsTest do
  @moduledoc """
  AMPs on consuming an Actuator (Proc trigger 103) and on killing a player (Proc trigger 2), `Spell.Procs`:

    * Core Damage (Medic): "Consuming an Actuator grants an Empower for 5s" (row 147248 casts 60803).
    * Antigen Isolation (Medic): "Killing a player grants an Empower for 15s" (row 141630 casts 60763).
    * Headhunter (Spellslinger): "Killing an enemy player restores 10 Spell Power" (row 136386 casts 56656).

  The AMPs' proc auras come from a real zone instance (the augment put on the player as the spec does). The
  paid Actuator cost and the killing hit are fed into the zone's impact path as settled results
  (`{:actuators_spent, spell4}` as `Spell.Caster` reports a paid cost, `{:damage, ...}` as it reports a hit).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Procs
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @medic 4
  @spellslinger 7

  @core_damage 625
  @core_empower 60_803
  @antigen_isolation 747
  @antigen_empower 60_763

  # A Medic spell as the paying spell (Core Damage names none); Shred, any hit.
  @medic_spell 58_832
  @shred 38_767

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp holder(ctx, id, class, amp) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos)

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

  # Players hurt each other only on opposite teams of a running battleground (`Zone.DuelHooks.health_after_hit/4`,
  # `Zone.PvpHooks.hit_allowed?/3`; a duel ends at 1 health and kills nobody), so the kill tests set up a match.
  defp battleground(ctx, teams) do
    Instance.pvp(ctx.zone, {
      :setup,
      %{
        match_id: 61,
        map_id: 27,
        world_id: 797,
        teams: teams,
        names: Map.new(teams, fn {id, _} -> {id, "Player #{id}"} end),
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(ctx.zone, {:state, :in_progress})
    eventually(fn -> match?(%{state: :in_progress}, zone_state(ctx.zone)[:pvp]) end, 3_000, "the match never started")
  end

  # `caster`'s settled impact on `target`, as `Spell.Caster` reports it.
  defp impact(ctx, caster, target, landed) do
    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, settled} = Instance.handle_info({:spell_impact, caster, target, landed, nil}, state)
      settled
    end)
  end

  test "the three AMPs listen on triggers 103 and 2; the other rows on them do not" do
    for {spell4, row, trigger} <- [{58_882, 147_248, 103}, {59_014, 141_630, 2}, {56_655, 136_386, 2}] do
      assert Procs.listens?(%{spell4_id: spell4, effect_id: row, proc: %{trigger: trigger}}), "row #{row}"
    end

    # Running on Empty (its effect is ModifySpell rows), an Engineer milestone, the PvP item set.
    refute Procs.listens?(%{spell4_id: 58_919, effect_id: 141_523, proc: %{trigger: 103}})
    refute Procs.listens?(%{spell4_id: 38_626, effect_id: 83_399, proc: %{trigger: 103}})
    refute Procs.listens?(%{spell4_id: 79_925, effect_id: 210_979, proc: %{trigger: 2}})
  end

  test "Core Damage: a paid Actuator cost brings the Empower, also out of combat", ctx do
    medic = holder(ctx, 1021, @medic, @core_damage)

    impact(ctx, medic, medic, [{:actuators_spent, @medic_spell}])

    eventually(
      fn -> has?(ctx, medic, @core_empower) end,
      3_000,
      "no Core Damage Empower (#{@core_empower}) after paying an Actuator; auras: #{inspect(ids(ctx, medic))}"
    )
  end

  test "Antigen Isolation: killing a player brings the Empower", ctx do
    medic = holder(ctx, 1022, @medic, @antigen_isolation)
    victim = holder(ctx, 1023, @spellslinger, nil)
    battleground(ctx, %{1022 => 0, 1023 => 1})

    impact(ctx, medic, victim, [{:damage, victim, 10_000_000, %{spell4_id: @shred, root_spell4_id: @shred}}])

    eventually(
      fn -> has?(ctx, medic, @antigen_empower) end,
      3_000,
      "no Antigen Isolation Empower (#{@antigen_empower}) after a player kill; auras: #{inspect(ids(ctx, medic))}"
    )
  end

  test "Antigen Isolation: a hit that leaves the player alive brings nothing", ctx do
    medic = holder(ctx, 1024, @medic, @antigen_isolation)
    victim = holder(ctx, 1025, @spellslinger, nil)
    battleground(ctx, %{1024 => 0, 1025 => 1})

    impact(ctx, medic, victim, [{:damage, victim, 10, %{spell4_id: @shred, root_spell4_id: @shred}}])
    Process.sleep(300)
    refute has?(ctx, medic, @antigen_empower)
  end

  test "Headhunter: a player kill casts the Spell Power restore" do
    aura = %{
      effect_unique_id: 1,
      spell4_id: 56_655,
      effect_id: 136_386,
      caster_guid: 7,
      proc: %{trigger: 2, spell4_id: 56_656, chance: 1.0, target: 9, cooldown_ms: 1000, times: 3}
    }

    {_auras, _events, casts} = Procs.fire(%{1 => aura}, :killed_player, 7, 8, 0, random: fn -> 0.0 end)
    assert [{7, %{spell4_id: 56_656}}] = casts
  end
end
