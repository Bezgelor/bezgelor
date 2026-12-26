defmodule BezgelorWorld.Combat.FlashFreezeSnareTest do
  @moduledoc """
  The Spellslinger's Flash Freeze (Spell4Base 20323) at Tier 8 (issue 2911): "When the Root ends foes are
  Snared by $(cc=141304.dataFloat00pct) for $(eff=141304.durationMS)s" (text 506217). 141304 is the one row
  of "Spellslinger - Flash Freeze - Snare" (58814), which no row casts. In a real zone the Root (49493) ends
  in each way it can: its time runs out, or it is taken off early.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @spellslinger 7
  @tier_4 48_895
  @tier_8 48_899
  @root_t0 35_278
  @root_t4 49_489
  @root_t8 49_493
  @snare 58_814
  @cc_root 2
  @cc_snare 21
  # Longer than the zone's 250 ms aura sweep and the cast it starts.
  @settle_ms 800

  setup do
    packet_log()
    {zone, world_id} = start_zone()

    slinger =
      enter_player(zone, 2_201,
        class: @spellslinger,
        level: 50,
        position: @pos,
        health: 1_000_000
      )

    {:ok, zone: zone, world_id: world_id, slinger: slinger}
  end

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp foe(ctx, distance \\ 3.0) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  defp auras(ctx, guid) do
    state = zone_state(ctx.zone)
    unit = state.player_info[guid] || state.zone_creatures.creatures[guid]
    Map.values(Map.get(unit, :auras) || %{})
  end

  defp of(ctx, guid, spell4), do: Enum.filter(auras(ctx, guid), &(&1.spell4_id == spell4))
  defp has?(ctx, guid, spell4), do: of(ctx, guid, spell4) != []

  # The Root alone, cast as the ability's Proxy row casts it.
  defp root(ctx, guid, spell4 \\ @root_t8) do
    before = Enum.map(of(ctx, guid, spell4), & &1.effect_unique_id)

    Instance.cast_spell(ctx.zone, ctx.slinger, %{
      spell4_id: spell4,
      target_id: guid,
      user_initiated: false
    })

    eventually(
      fn -> Enum.any?(of(ctx, guid, spell4), &(&1.effect_unique_id not in before)) end,
      3_000,
      "no Root #{spell4} on #{guid}"
    )
  end

  # The Root's time is up; the zone's own sweep takes it off.
  defp run_out(ctx, guid, spell4) do
    expire = fn auras ->
      Map.new(auras, fn
        {id, %{spell4_id: ^spell4} = aura} ->
          {id, %{aura | expires_at: System.monotonic_time(:millisecond)}}

        other ->
          other
      end)
    end

    :sys.replace_state(via(ctx.zone), fn state ->
      if is_map_key(state.player_info, guid),
        do: update_in(state.player_info[guid].auras, expire),
        else: update_in(state.zone_creatures.creatures[guid].auras, expire)
    end)
  end

  # What a CCStateBreak row does to a rooted unit, through the zone's impact path.
  defp break(ctx, guid, reason \\ :removed) do
    action = {:remove_auras, guid, {:cc_mask, Bitwise.bsl(1, @cc_root)}, reason, []}

    :sys.replace_state(via(ctx.zone), fn state ->
      {:noreply, state} =
        Instance.handle_info({:spell_impact, ctx.slinger, guid, [action], nil}, state)

      state
    end)
  end

  defp assert_snared(ctx, guid, ending) do
    eventually(
      fn -> has?(ctx, guid, @snare) end,
      2_000,
      "no Snare (#{@snare}) after the Root #{ending}"
    )

    slinger = ctx.slinger

    assert [%{caster_guid: ^slinger, duration: 3_000, cc_state: @cc_snare}] =
             of(ctx, guid, @snare)

    refute has?(ctx, guid, @root_t8)
  end

  defp refute_snared(ctx, guid, why) do
    Process.sleep(@settle_ms)
    refute has?(ctx, guid, @snare), "a Snare (#{@snare}) #{why}"
  end

  # Casts of the Snare shown to the Spellslinger within `ms`.
  defp snare_casts(ms) do
    Enum.count(collect(ms, 2_201), fn
      {:server_spell_start, data} -> SpellPacketDecode.start(data).spell4_id == @snare
      _ -> false
    end)
  end

  test "the client's rows: Tier 8 casts the Root, the Snare is a row of its own, and only that Root leads to it" do
    assert Enum.any?(
             Store.get_spell4_effects(@tier_8),
             &(&1[:effectType] == 26 and &1[:dataBits00] == @root_t8)
           )

    assert [%{id: 141_304, effectType: 4, dataBits00: @cc_snare, durationTime: 3_000}] =
             Store.get_spell4_effects(@snare)

    assert DesignedLinks.on_end(%{spell4_id: @root_t8}) == [@snare]

    for id <- [@root_t0, @root_t4, @snare],
        do: assert(DesignedLinks.on_end(%{spell4_id: id}) == [])
  end

  test "Tier 8 pressed: the foes hit are rooted 4.8 s, then snared 3 s, and the Snare ends too",
       ctx do
    foes = [foe(ctx), foe(ctx, 5.0)]
    cast(ctx.zone, ctx.slinger, {:spell4, @tier_8}, hd(foes))

    eventually(
      fn -> Enum.all?(foes, &has?(ctx, &1, @root_t8)) end,
      3_000,
      "the foes were not rooted"
    )

    # Real time: nothing while the Root holds, the Snare when it has run its 4.8 s.
    Process.sleep(3_500)
    for f <- foes, do: assert(has?(ctx, f, @root_t8) and not has?(ctx, f, @snare))

    for f <- foes, do: assert_snared(ctx, f, "ran its time")
    eventually(fn -> Enum.all?(foes, &(auras(ctx, &1) == [])) end, 4_500, "the Snare did not end")
  end

  test "Tier 4 pressed: its Root ends without a Snare", ctx do
    foe = foe(ctx)
    cast(ctx.zone, ctx.slinger, {:spell4, @tier_4}, foe)
    eventually(fn -> has?(ctx, foe, @root_t4) end, 3_000, "the foe was not rooted")
    run_out(ctx, foe, @root_t4)
    eventually(fn -> not has?(ctx, foe, @root_t4) end)
    refute_snared(ctx, foe, "came at Tier 4")

    root(ctx, foe, @root_t4)
    break(ctx, foe)
    refute has?(ctx, foe, @root_t4)
    refute_snared(ctx, foe, "came at Tier 4 after an early break")
  end

  for reason <- [:removed, :dispelled] do
    test "a creature's Root taken off early (#{reason}) gives the Snare too, once", ctx do
      foe = foe(ctx)
      root(ctx, foe)
      flush_sent()
      break(ctx, foe, unquote(reason))
      assert_snared(ctx, foe, "was taken off (#{unquote(reason)})")
      assert snare_casts(@settle_ms) == 1
    end
  end

  # A duel between the Spellslinger and `foe`, past its countdown.
  defp duel(ctx, foe) do
    slinger = ctx.slinger
    Instance.set_target(ctx.zone, slinger, foe)
    Instance.duel(ctx.zone, slinger, :initiate)
    Instance.duel(ctx.zone, foe, :accept)

    duel =
      eventually(fn -> BezgelorWorld.Zone.Duels.duel_of(zone_state(ctx.zone).duels, slinger) end)

    send(via(ctx.zone), {:duel_timer, duel.id, :countdown})

    eventually(
      fn -> zone_state(ctx.zone).player_info[slinger][:duel_opponent] == foe end,
      3_000,
      "the duel never started"
    )
  end

  test "a player foe: the Snare follows when the Root runs out and when it is broken", ctx do
    foe =
      enter_player(ctx.zone, 2_202,
        class: 1,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        health: 1_000_000
      )

    duel(ctx, foe)

    root(ctx, foe)
    refute_snared(ctx, foe, "came while the Root held")
    root(ctx, foe)
    assert length(of(ctx, foe, @root_t8)) == 1
    refute_snared(ctx, foe, "came with a renewal")
    run_out(ctx, foe, @root_t8)
    assert_snared(ctx, foe, "ran out")

    run_out(ctx, foe, @snare)
    eventually(fn -> not has?(ctx, foe, @snare) end)
    root(ctx, foe)
    break(ctx, foe)
    assert_snared(ctx, foe, "was broken")
  end

  test "a Root renewed by the same Spellslinger has not ended: no Snare until the new one does",
       ctx do
    foe = foe(ctx)
    root(ctx, foe)
    root(ctx, foe)
    assert length(of(ctx, foe, @root_t8)) == 1
    refute_snared(ctx, foe, "came with a renewal")

    run_out(ctx, foe, @root_t8)
    assert_snared(ctx, foe, "ran out")
  end

  test "a Spellslinger who died casts no Snare when the Root ends", ctx do
    foe = foe(ctx)
    root(ctx, foe)

    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:damage, ctx.slinger, 2_000_000, nil, :unpreventable})
    )

    assert player(ctx.zone, ctx.slinger).health == 0
    assert has?(ctx, foe, @root_t8)
    flush_sent()
    break(ctx, foe)
    refute has?(ctx, foe, @root_t8)
    assert snare_casts(@settle_ms) == 0, "a dead Spellslinger cast the Snare"
    refute has?(ctx, foe, @snare)
  end

  test "a foe that dies rooted gets no Snare", ctx do
    foe = foe(ctx)
    root(ctx, foe)
    flush_sent()

    :sys.replace_state(
      via(ctx.zone),
      &Instance.script_effects(&1, {:damage, foe, 60_000_000, ctx.slinger, :unpreventable})
    )

    assert creature(ctx.zone, foe).ai.state == :dead
    assert snare_casts(@settle_ms) == 0, "the Snare was cast at a dead foe"
    refute has?(ctx, foe, @snare)
  end

  test "a foe that evades rooted loses the Root and gets no Snare", ctx do
    foe = foe(ctx)
    Instance.creature_enter_combat(ctx.zone, foe, ctx.slinger)
    root(ctx, foe)
    flush_sent()

    # The fight began 45 units from where it stands: past its leash, it runs back there.
    :ok =
      Instance.update_creature(
        ctx.zone,
        foe,
        &Map.put(&1, :leash_position, ahead(@pos, 0.0, 48.0))
      )

    eventually(
      fn -> creature(ctx.zone, foe).ai.state == :evade end,
      3_000,
      "the foe never evaded"
    )

    refute has?(ctx, foe, @root_t8)
    assert snare_casts(@settle_ms) == 0, "the Snare was cast at an evading foe"
    refute has?(ctx, foe, @snare)
    assert creature(ctx.zone, foe).ai.state == :evade, "the foe was home before the check ended"
  end
end
