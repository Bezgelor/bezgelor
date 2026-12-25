defmodule BezgelorWorld.Spell.FalseRetreatInterruptTest do
  @moduledoc """
  False Retreat at its displayed Tier 8 (tier index 9, Spell4 60287; GitHub #2911), text 515310: "If you
  successfully interrupt a foe's spell cast there is a 50% chance that False Retreat's cooldown is reduced
  by 6s". The interrupt, the roll and the cooldown are checked one by one. In the zone the chance of row
  145697 is set to always or never, so no test depends on a roll.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CooldownModifier, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @stalker 5
  @false_retreat 23_587
  # The first press and the Damage Proxy (the Knockdown) at tier index 9, and the Damage Proxy at 8.
  @tier_8 60_287
  @knockdown 60_313
  @knockdown_below 60_312
  @proxy 60_340
  @reduction 60_341
  @chance_row 145_697
  @effects :bezgelor_data_spell4_effects

  # "Dagun (Packleader) - Gnashing Teeth": a channel of 3.6 s.
  @gnashing_teeth 34_564
  # Mind Over Body (Esper, 1250 ms cast) and Gate's stun (Spellslinger).
  @mind_over_body 32_820
  @gate_stun 30_436

  @always 0x3F80_0000
  @never 0

  defp via({world_id, instance}), do: GenServer.whereis(Instance.via_tuple(world_id, instance))
  defp now, do: System.monotonic_time(:millisecond)

  defp zone(_ctx) do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp chance(bits) do
    [{id, row}] = :ets.lookup(@effects, @chance_row)
    on_exit(fn -> :ets.insert(@effects, {id, row}) end)
    :ets.insert(@effects, {id, %{row | dataBits03: bits}})
  end

  defp stalker(ctx),
    do: enter_player(ctx.zone, 961, class: @stalker, level: 50, position: @pos, health: 50_000)

  defp other_player(ctx),
    do:
      enter_player(ctx.zone, 962,
        class: 3,
        level: 50,
        position: ahead(@pos, 0.0, 2.0),
        faction: 167
      )

  defp foe(ctx, opts \\ []) do
    guid =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0), [level: 50, health: 50_000_000] ++ opts)

    :ok = Instance.update_creature(ctx.zone, guid, &Map.put(&1, :auto_attack, false))
    guid
  end

  # The creature's channel is under way in the zone.
  defp channel(ctx, foe, target) do
    :sys.replace_state(via(ctx.zone), fn state ->
      unit = Instance.spell_world(state).unit.(foe)
      request = %{spell4_id: @gnashing_teeth, target_id: target, user_initiated: false}
      {caster, _actions} = Caster.cast(Caster.new(), request, unit, now())
      put_in(state.creature_casters[foe], caster)
    end)

    assert channelling?(ctx, foe), "the foe's channel did not start"
  end

  defp channelling?(ctx, foe), do: Caster.under_way?(zone_state(ctx.zone).creature_casters[foe])

  defp cooldown(ctx, player, spell4),
    do: zone_state(ctx.zone).player_info[player].caster.cooldowns[spell4]

  defp caster(ctx, player), do: zone_state(ctx.zone).player_info[player].caster

  defp press(ctx, player, n),
    do:
      Instance.cast_spell(ctx.zone, player, %{
        spell4_base_id: @false_retreat,
        tier: 9,
        client_cast_id: n
      })

  # Both presses, the foe channelling before the second unless `cast?` is false. Returns the length of
  # False Retreat's cooldown, counted from the second press.
  defp both_presses(ctx, player, foe, opts \\ []) do
    health = creature(ctx.zone, foe).entity.health
    press(ctx, player, 1)
    Process.sleep(600)
    if Keyword.get(opts, :cast?, true), do: channel(ctx, foe, player)

    pressed_at = now()
    press(ctx, player, 2)

    eventually(
      fn -> creature(ctx.zone, foe).entity.health < health end,
      3_000,
      "the second press did not hit the foe"
    )

    # The hit and the cast it sets off are both handled by now.
    Process.sleep(300)

    cooldown(ctx, player, @tier_8) - pressed_at
  end

  # False Retreat is on cooldown for 20 s; returns when it ends.
  defp on_cooldown(ctx, player) do
    until = now() + 20_000

    :sys.replace_state(via(ctx.zone), fn state ->
      put_in(state.player_info[player].caster.cooldowns[@tier_8], until)
    end)

    until
  end

  defp crowd_control(caster, spell4, cc) do
    %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: spell4,
      type: 4,
      cc_state: cc,
      caster_guid: caster,
      duration: 2_000,
      persistence: []
    }
  end

  defp land(ctx, player, target, aura),
    do: send(via(ctx.zone), {:spell_impact, player, target, [{:apply_aura, target, aura}], nil})

  describe "the client's rows" do
    test "the tier's Knockdown, the 50% chance and the 6 s off False Retreat" do
      assert {:ok, %{id: @tier_8}} = Store.get_spell4_for_tier(@false_retreat, 9)
      assert {:ok, %{id: @knockdown}} = Store.get_spell4_for_tier(23_595, 9)

      assert Enum.any?(
               Store.get_spell4_effects(@knockdown),
               &match?(%{effectType: 4, dataBits00: 8}, &1)
             )

      assert [%{id: @chance_row, dataBits00: @reduction, dataBits03: 0x3F00_0000}] =
               Store.get_spell4_effects(@proxy)

      assert [row] = Store.get_spell4_effects(@reduction)
      assert CooldownModifier.from_effect(row) == {:modify_cooldown, 1, @tier_8, 2, -6_000.0}
    end
  end

  describe "the roll" do
    test "is won below the row's chance and lost from it on" do
      assert DesignedLinks.on_interrupt(@knockdown, fn -> 0.0 end) == [@reduction]
      assert DesignedLinks.on_interrupt(@knockdown, fn -> 0.4999 end) == [@reduction]
      assert DesignedLinks.on_interrupt(@knockdown, fn -> 0.5 end) == []
      assert DesignedLinks.on_interrupt(@knockdown, fn -> 0.9999 end) == []
    end

    test "is not made for a lower tier, another spell or none" do
      for spell4 <- [@knockdown_below, 39_255, @tier_8, @gate_stun, 0, nil],
          do:
            assert(
              DesignedLinks.on_interrupt(spell4, fn -> flunk("rolled for #{inspect(spell4)}") end) ==
                []
            )
    end
  end

  describe "both presses in a zone" do
    setup :zone

    test "a won roll takes 6 s off the cooldown when the Knockdown stops the foe's cast", ctx do
      chance(@always)
      player = stalker(ctx)
      foe = foe(ctx)

      left = both_presses(ctx, player, foe)
      refute channelling?(ctx, foe)
      assert_in_delta left, 16_000, 500, "the cooldown was not cut by 6 s"
    end

    test "a lost roll leaves the cooldown", ctx do
      chance(@never)
      player = stalker(ctx)
      foe = foe(ctx)

      left = both_presses(ctx, player, foe)
      refute channelling?(ctx, foe)
      assert_in_delta left, 22_000, 500
    end

    test "a foe that casts nothing is knocked down, not interrupted", ctx do
      chance(@always)
      player = stalker(ctx)

      assert_in_delta both_presses(ctx, player, foe(ctx), cast?: false), 22_000, 500
    end

    test "a Knockdown that Interrupt Armor blocks interrupts nothing", ctx do
      chance(@always)
      player = stalker(ctx)
      foe = foe(ctx, interrupt_armor: 3)

      left = both_presses(ctx, player, foe)
      assert channelling?(ctx, foe)
      assert_in_delta left, 22_000, 500
    end
  end

  describe "which interrupt counts" do
    setup :zone

    for {name, spell4, cc} <- [
          {"another spell's interrupt", @gate_stun, 0},
          {"the tier below's", @knockdown_below, 8}
        ] do
      test "#{name} leaves the cooldown", ctx do
        chance(@always)
        player = stalker(ctx)
        foe = foe(ctx)
        until = on_cooldown(ctx, player)

        channel(ctx, foe, player)
        land(ctx, player, foe, crowd_control(player, unquote(spell4), unquote(cc)))

        eventually(
          fn -> not channelling?(ctx, foe) end,
          2_000,
          "the crowd control did not stop the channel"
        )

        Process.sleep(300)
        assert cooldown(ctx, player, @tier_8) == until
      end
    end

    test "an idle player knocked down does not count", ctx do
      chance(@always)
      player = stalker(ctx)
      other = other_player(ctx)
      until = on_cooldown(ctx, player)

      land(ctx, player, other, crowd_control(player, @knockdown, 8))
      Process.sleep(300)
      auras = zone_state(ctx.zone).player_info[other].auras

      assert Enum.any?(Map.values(auras), &(&1.spell4_id == @knockdown)),
             "the Knockdown did not land"

      assert cooldown(ctx, player, @tier_8) == until
    end

    test "a player's interrupted cast counts", ctx do
      chance(@always)
      player = stalker(ctx)
      other = other_player(ctx)
      until = on_cooldown(ctx, player)

      :sys.replace_state(via(ctx.zone), fn state ->
        unit = Instance.spell_world(state).unit.(other)

        {caster, _actions} =
          Caster.cast(Caster.new(), %{spell4_id: @mind_over_body, target_id: other}, unit, now())

        put_in(state.player_info[other].caster, caster)
      end)

      assert Caster.under_way?(caster(ctx, other)), "the other player's cast did not start"
      land(ctx, player, other, crowd_control(player, @knockdown, 8))

      eventually(
        fn -> cooldown(ctx, player, @tier_8) != until end,
        2_000,
        "the cooldown did not change after a player's cast was interrupted"
      )

      assert_in_delta cooldown(ctx, player, @tier_8), until - 6_000, 50
    end
  end
end
