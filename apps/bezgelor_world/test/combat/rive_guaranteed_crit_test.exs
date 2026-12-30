defmodule BezgelorWorld.Combat.RiveGuaranteedCritTest do
  @moduledoc """
  The second half of the Warrior's Menacing Strike follow-up (GitHub #2911), in a real zone instance:
  "causes your next Rive within 5s to have a 100% chance to be a critical hit" (text 767115; the buff's own
  text 767111: "Your next Rive is a guaranteed critical hit"). It is the ForcedAction row 230421 of "Rive -
  Reduce Cooldown" (88014). The reset of the same spell is in `test/spell/rive_reset_test.exs`.

  The Warrior's own critical hit chance is set to 0, so every critical hit here is the buff's.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.DefensiveEffectsCase
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @buff 88_014
  @rive 88_012
  # The fifth tier (in game T4): a second damage row, 10% of the Warrior's shield.
  @rive_t4 88_114
  # Another Warrior attack with one damage row and one execution, as Rive's (Menacing Strike hits in later phases).
  @kick 58_591
  @hit 2
  @critical 1

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    id = 40

    player =
      enter_player(zone, id, class: 1, level: 50, position: @pos, yaw: 0.0)

    # Entering gives the health of the level, and five foes would kill the Warrior before the casts are done.
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 1_000_000, max_health: 1_000_000})

    # No critical hit chance of the Warrior's own (rating 34, base 102), and a shield for the T4 row.
    update_info(zone, player, fn info ->
      info
      |> update_in([:properties], &Map.merge(&1, %{34 => 0.0, 102 => 0.0, 41 => 10_000.0}))
      |> Map.put(:shield, 10_000)
    end)

    foes =
      for d <- [2.5, 3.0, 3.5, 4.0, 4.5],
          do: spawn_creature(world_id, ahead(@pos, 0.0, d), level: 50, health: 50_000_000)

    %{zone: zone, id: id, player: player, foes: foes}
  end

  defp update_info({world_id, instance}, player, fun) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[player], fun)
    end)
  end

  defp buffed?(zone, player) do
    auras = Map.get(zone_state(zone).player_info[player], :auras, %{})
    Enum.any?(auras, fn {_id, aura} -> aura.spell4_id == @buff end)
  end

  defp give_buff(%{zone: zone, player: player}) do
    cast(zone, player, {:spell4, @buff}, player)
    eventually(fn -> buffed?(zone, player) end, 2_000, "88014 left no buff (its row 230421)")
  end

  # The results of the hits `spell4_id` lands, in one cast, with no cooldown in its way.
  defp strike(%{zone: zone, id: id, player: player, foes: foes}, spell4_id) do
    update_info(zone, player, &put_in(&1.caster.cooldowns, %{}))
    flush_sent()
    cast(zone, player, {:spell4, spell4_id}, hd(foes))

    results =
      for {opcode, data} <- collect(2_000, id), result <- results(opcode, data, foes), do: result

    assert results != [], "Spell4 #{spell4_id} hit nobody"
    results
  end

  defp results(:server_spell_go, data, foes) do
    for %{unit_id: unit, effects: effects} <- SpellPacketDecode.go(data).targets,
        unit in foes,
        %{damage: %{combat_result: result}} <- effects,
        do: result
  end

  defp results(:server_spell_effect_result_announce, data, foes) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{target_id: unit, results: results} ->
        if unit in foes, do: Enum.map(results, & &1.combat_result), else: []

      _ ->
        []
    end
  end

  defp results(_opcode, _data, _foes), do: []

  test "the next Rive crits on every foe it hits, and only that one", ctx do
    give_buff(ctx)
    assert strike(ctx, @rive) == List.duplicate(@critical, 5)
    refute buffed?(ctx.zone, ctx.player), "the Rive did not use the buff up"
    assert strike(ctx, @rive) == List.duplicate(@hit, 5)
  end

  test "both damage rows of a fifth tier Rive crit: ten hits, the row's dataBits01", ctx do
    give_buff(ctx)
    assert strike(ctx, @rive_t4) == List.duplicate(@critical, 10)
    refute buffed?(ctx.zone, ctx.player)
  end

  test "a Rive deflected by every foe spends the buff without landing a hit", ctx do
    for foe <- ctx.foes do
      :ok =
        Instance.update_creature(ctx.zone, foe, fn c ->
          put_in(c.entity.properties[101], 10.0)
        end)
    end

    give_buff(ctx)
    update_info(ctx.zone, ctx.player, &put_in(&1.caster.cooldowns, %{}))
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, @rive}, hd(ctx.foes))
    packets = collect(2_000, ctx.id)

    # CombatLogDeflect has a six-bit type, the Multi-Hit bit and the two unit IDs.
    deflected =
      for {:server_combat_log, data} <- packets,
          bits = :binary.decode_unsigned(data, :little),
          Bitwise.band(bits, 63) == 17,
          Bitwise.band(Bitwise.bsr(bits, 7), 0xFFFF_FFFF) == ctx.player,
          do: Bitwise.band(Bitwise.bsr(bits, 39), 0xFFFF_FFFF)

    assert Enum.sort(deflected) == Enum.sort(ctx.foes)
    assert Enum.flat_map(packets, fn {op, data} -> results(op, data, ctx.foes) end) == []
    refute buffed?(ctx.zone, ctx.player)

    for foe <- ctx.foes do
      :ok =
        Instance.update_creature(ctx.zone, foe, fn c ->
          put_in(c.entity.properties[101], 0.0)
        end)
    end

    assert strike(ctx, @rive) == List.duplicate(@hit, 5)
  end

  test "without the buff Rive does not crit", ctx do
    assert strike(ctx, @rive) == List.duplicate(@hit, 5)
  end

  test "another ability neither crits nor uses the buff", ctx do
    give_buff(ctx)
    # Kept on past its 5 s, so that only a use can end it here.
    update_info(ctx.zone, ctx.player, fn info ->
      until = System.monotonic_time(:millisecond) + 60_000

      update_in(
        info.auras,
        &Map.new(&1, fn {id, aura} ->
          {id, if(aura.spell4_id == @buff, do: %{aura | expires_at: until}, else: aura)}
        end)
      )
    end)

    results = strike(ctx, @kick)
    assert Enum.uniq(results) == [@hit], "Kick took the crit meant for Rive: #{inspect(results)}"
    assert buffed?(ctx.zone, ctx.player), "Kick used the buff up"
  end

  test "a buff that ran out gives nothing", ctx do
    give_buff(ctx)
    DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.player, @buff)
    assert strike(ctx, @rive) == List.duplicate(@hit, 5)
  end

  test "a Rive stopped before it goes off keeps the buff for the next", ctx do
    give_buff(ctx)
    cast(ctx.zone, ctx.player, {:spell4, @rive}, hd(ctx.foes))
    [cast_id] = Map.keys(zone_state(ctx.zone).player_info[ctx.player].caster.pending)
    Instance.stop_cast(ctx.zone, ctx.player, cast_id)
    assert zone_state(ctx.zone).player_info[ctx.player].caster.pending == %{}
    assert buffed?(ctx.zone, ctx.player)
    assert strike(ctx, @rive) == List.duplicate(@critical, 5)
  end
end
