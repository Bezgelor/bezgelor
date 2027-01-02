defmodule BezgelorWorld.Combat.ShockAndAweCritTest do
  @moduledoc """
  The Empower of the Spellslinger's Shock & Awe (AMP 279), in a real zone instance: "Interrupting or Stunning
  a foe grants you an Empower for 5s. Empower: Your next attack has a 100% chance to critically hit" (text
  531698). It is the ForcedAction row 149361 of Spell4 61345: one direct hit (group 333) is certain to crit.
  That the stun gives the Empower is in `test/combat/amp_interrupt_procs_test.exs`.

  The Spellslinger's own critical hit chance is set to 0, so every critical hit here is the Empower's. The
  hits are read from what the client is sent (ServerSpellGo and ServerSpellEffectResultAnnounce).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureViewers, DefensiveEffectsCase}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @amp 279
  @empower 61_345
  # Gate's stun (group 365), which the AMP listens for.
  @gate_stun 30_436
  # Wild Barrage: one damage row on every foe in its area.
  @barrage 34_774
  # The Medic's Dual Shock at its last tier, in group 333 too: a direct hit, then a tick a second for 3 s.
  @dual_shock 52_048
  # Healing Salve's heal.
  @salve 39_127
  # A direct hit that is not in group 333.
  @outside 42_286
  # Mind Burst's Spell4Base.
  @mind_burst 19_019
  @hit 2
  @critical 1

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    id = 46
    player = enter_player(zone, id, class: 7, level: 50, position: @pos, yaw: 0.0)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 1_000_000, max_health: 2_000_000})

    ctx = %{zone: zone, id: id, player: player}

    # No critical hit chance (rating 34, base 102) and no Multi-Hit (rating 29, base 154) of its own.
    properties(ctx, %{34 => 0.0, 102 => 0.0, 29 => 0.0, 154 => 0.0})

    foes =
      for d <- [2.5, 3.0, 3.5] do
        foe = spawn_creature(world_id, ahead(@pos, 0.0, d), level: 50, health: 50_000_000)
        :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
        foe
      end

    Map.put(ctx, :foes, foes)
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)

  defp update_info(ctx, fun),
    do: :sys.replace_state(via(ctx.zone), &update_in(&1.player_info[ctx.player], fun))

  defp properties(ctx, values),
    do: update_info(ctx, fn info -> update_in(info.properties, &Map.merge(&1, values)) end)

  defp auras(ctx), do: Map.get(zone_state(ctx.zone).player_info[ctx.player], :auras) || %{}

  defp empowered?(ctx),
    do: Enum.any?(auras(ctx), fn {_id, aura} -> aura.spell4_id == @empower end)

  defp empower(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @empower}, ctx.player)
    eventually(fn -> empowered?(ctx) end, 2_000, "61345 left no buff (its row 149361)")
  end

  # Kept on past its 5 s, so that only a use can end it.
  defp keep(ctx) do
    update_info(ctx, fn info ->
      until = System.monotonic_time(:millisecond) + 60_000
      update_in(info.auras, &Map.new(&1, fn {id, aura} -> {id, kept(aura, until)} end))
    end)
  end

  defp kept(%{spell4_id: @empower} = aura, until), do: %{aura | expires_at: until}
  defp kept(aura, _until), do: aura

  defp deflecting(ctx, foes, chance) do
    for foe <- foes,
        do:
          :ok =
            Instance.update_creature(ctx.zone, foe, fn c ->
              put_in(c.entity.properties[101], chance)
            end)
  end

  # Everything the client is sent in the `ms` after `spell4_id` is cast, with no cooldown in its way.
  defp packets(ctx, spell4_id, target, ms \\ 1_500) do
    update_info(ctx, &put_in(&1.caster.cooldowns, %{}))
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, spell4_id}, target)
    collect(ms, ctx.id)
  end

  # The results of the hits on the foes the client is told of in one cast.
  defp strike(ctx, spell4_id, ms \\ 1_500) do
    results = ctx |> packets(spell4_id, hd(ctx.foes), ms) |> results(ctx)
    assert results != [], "Spell4 #{spell4_id} hit nobody"
    results
  end

  defp results(packets, ctx), do: for(hit <- hits(packets, ctx), do: hit.combat_result)

  defp hits(packets, ctx), do: Enum.flat_map(packets, &shown(&1, ctx.foes))

  # A hit in the ServerSpellGo, with its Multi-Hit (`additional`), and one announced later (a tick).
  defp shown({:server_spell_go, data}, foes) do
    for %{unit_id: unit, effects: effects} <- SpellPacketDecode.go(data).targets,
        unit in foes,
        %{damage: %{} = damage} = effect <- effects,
        do: Map.put(damage, :additional, effect.additional)
  end

  defp shown({:server_spell_effect_result_announce, data}, foes) do
    %{target_id: unit, results: results} = SpellPacketDecode.effect_result_announce(data)
    if unit in foes, do: results, else: []
  end

  defp shown(_packet, _foes), do: []

  # The casts whose buffs the client was told have ended.
  defp removed(packets) do
    for {op, data} <- packets,
        op in [:server_spell_buff_remove, :server_spell_buff_remove_single] do
      {:ok, cast, _} = PacketReader.read_uint32(PacketReader.new(data))
      cast
    end
  end

  defp only_foe(%{foes: [foe | rest]} = ctx) do
    for other <- rest,
        do:
          Instance.update_creature(
            ctx.zone,
            other,
            &Map.put(&1, :script_flags, %{invulnerable: true})
          )

    %{ctx | foes: [foe]}
  end

  test "a stun's Empower makes the next hit crit, ends with it, and the client is told", ctx do
    ctx = only_foe(ctx)
    [foe] = ctx.foes
    {:ok, %{spell4IdAugment: augment}} = Amps.get(@amp)
    send(GenServer.whereis(via(ctx.zone)), {:spec_auras, ctx.player, [], [augment]})

    eventually(fn ->
      Enum.any?(auras(ctx), fn {_, a} -> a.spell4_id == augment and is_map(a[:proc]) end)
    end)

    stun = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: @gate_stun,
      type: 4,
      cc_state: 0,
      caster_guid: ctx.player,
      duration: 2_000,
      persistence: []
    }

    send(
      GenServer.whereis(via(ctx.zone)),
      {:spell_impact, ctx.player, foe, [{:apply_aura, foe, stun}], nil}
    )

    eventually(fn -> empowered?(ctx) end, 3_000, "the stun gave no Empower")
    [cast_id] = for {_, %{spell4_id: @empower} = a} <- auras(ctx), uniq: true, do: a.cast_id

    packets = packets(ctx, @barrage, foe)
    assert results(packets, ctx) == [@critical]
    assert cast_id in removed(packets), "the client was not told that the Empower ended"
    refute empowered?(ctx)
    assert strike(ctx, @barrage) == [@hit]
  end

  test "one hit of a cast on three foes crits, and only that cast", ctx do
    empower(ctx)
    assert Enum.sort(strike(ctx, @barrage)) == [@critical, @hit, @hit]
    refute empowered?(ctx)
    assert strike(ctx, @barrage) == [@hit, @hit, @hit]
  end

  test "the Multi-Hit of the critical hit does not crit", ctx do
    ctx = only_foe(ctx)
    properties(ctx, %{154 => 1.0, 112 => 0.3})
    empower(ctx)

    assert [%{combat_result: @critical} = hit] =
             ctx |> packets(@barrage, hd(ctx.foes)) |> hits(ctx)

    assert [%{adjusted: extra}] = hit.additional

    # 30% of the hit before its critical half: a fifth of what landed. A critical Multi-Hit would be 30% of it.
    assert_in_delta extra / hit.adjusted, 0.2, 0.02
  end

  test "ticks of damage over time neither crit by it nor use it", ctx do
    # A client is sent the ticks on a creature once it has the creature.
    connection = zone_state(ctx.zone).player_info[ctx.player].connection
    for foe <- ctx.foes, do: CreatureViewers.add(foe, connection)
    assert @hit in strike(ctx, @dual_shock, 300)
    empower(ctx)
    flush_sent()
    ticks = 2_300 |> collect(ctx.id) |> results(ctx)
    assert length(ticks) >= 2, "no ticks: #{inspect(ticks)}"
    assert Enum.uniq(ticks) == [@hit]
    assert empowered?(ctx), "a tick used the Empower up"
  end

  test "a heal does not use it", ctx do
    empower(ctx)
    keep(ctx)
    before = zone_state(ctx.zone).entities[ctx.player].health
    packets(ctx, @salve, ctx.player, 800)
    assert zone_state(ctx.zone).entities[ctx.player].health > before, "the heal did not land"
    assert empowered?(ctx), "a heal used the Empower up"
  end

  test "a hit outside group 333 neither crits by it nor uses it", ctx do
    empower(ctx)
    keep(ctx)
    assert strike(ctx, @outside) == [@hit]
    assert empowered?(ctx)
  end

  test "a deflected hit leaves it for the next one", ctx do
    empower(ctx)
    keep(ctx)
    deflecting(ctx, ctx.foes, 10.0)
    assert ctx |> packets(@barrage, hd(ctx.foes)) |> results(ctx) == []
    assert empowered?(ctx), "a deflected hit used the Empower up"

    # One foe deflects, the next one hit takes the critical hit.
    deflecting(ctx, tl(ctx.foes), 0.0)
    assert Enum.sort(strike(ctx, @barrage)) == [@critical, @hit]
    refute empowered?(ctx)
  end

  test "a missile uses it as it is launched: of two in the air, only the first crits", ctx do
    # The Esper's Mind Burst, in group 333 too: its bird flies 684 ms to a foe 15 m away.
    id = 47
    player = enter_player(ctx.zone, id, class: 3, level: 50, position: @pos, yaw: 0.0)
    {world_id, _instance} = ctx.zone
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 15.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    # (its blast is an area's: the nearer foes take nothing)
    ctx = only_foe(%{ctx | id: id, player: player, foes: [foe | ctx.foes]})
    deflecting(ctx, [foe], 0.0)
    properties(ctx, %{34 => 0.0, 102 => 0.0, 29 => 0.0, 154 => 0.0})
    empower(ctx)
    keep(ctx)
    flush_sent()

    for _ <- 1..2 do
      Instance.change_vital(ctx.zone, player, 6, 5)
      update_info(ctx, &put_in(&1.caster.cooldowns, %{}))
      cast(ctx.zone, player, @mind_burst, foe)
      eventually(fn -> zone_state(ctx.zone).player_info[player].caster.pending == %{} end)
    end

    assert creature(ctx.zone, foe).entity.health == 50_000_000,
           "a missile landed before the second was launched"

    refute empowered?(ctx), "the Empower waited for the missile to land"
    assert 2_000 |> collect(id) |> results(ctx) |> Enum.sort() == [@critical, @hit]
  end

  test "an Empower that ran out gives nothing", ctx do
    empower(ctx)
    DefensiveEffectsCase.expire_spell_auras(ctx.zone, ctx.player, @empower)
    assert strike(ctx, @barrage) == [@hit, @hit, @hit]
  end
end
