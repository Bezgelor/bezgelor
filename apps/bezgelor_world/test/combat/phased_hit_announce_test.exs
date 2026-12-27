defmodule BezgelorWorld.Combat.PhasedHitAnnounceTest do
  @moduledoc """
  A hit whose result waits for its landing (`Spell.Caster` `defer_hit_at_impact/7`) is told to the client with
  ServerSpellEffectResultAnnounce, whatever the cast method, in a real zone instance. The client attaches the
  announce to a cast it still has (0x140561c30), so the cast's ServerSpellFinish follows its last hit. Decimate,
  Concussive Kicks and Razor Storm are Multiphase; before, their hits reached the client only as combat log entries,
  after the Finish, and no number showed.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_761
  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000
  @suit_power 8

  @decimate 48_033
  @decimate_tier8 59_671
  @concussive_kicks 39_671
  @razor_storm 39_561
  # The Northern Wilds adventure's Frenzy: a channel with a Damage row of its own (the class's proxies a single cast).
  @frenzy 31_384
  # A channel whose hits take 1 s to land, and one whose only pulse takes 1.5 s: long enough to end them, or a foe, first.
  @slow_blades 33_005
  @falling_rock 47_436
  # A pulse every 500 ms whose blades strike 537 ms later: each hit lands after the next pulse, the last after the channel.
  @blade_dance_base 19_163
  @blade_dance 33_009
  # "Mending Wind", a Multiphase heal timed by its caster's animation (the classes' own Multiphase heals are not).
  @mending_wind 37_114

  setup tags do
    packet_log()
    {zone, world_id} = start_zone()
    class = tags[:class] || 5
    player = enter_player(zone, @id, class: class, level: 50, position: @pos, health: 1_000_000)
    # No Multi-Hit, whose extra hit has a log entry of its own.
    :ok = Instance.update_entity(zone, player, &Map.put(&1, :properties, %{154 => 0.0}))

    foes =
      for distance <- tags[:foes] || [2.5, 4.0] do
        foe = spawn_creature(world_id, ahead(@pos, 0.0, distance), level: 50, health: @health)
        :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
        view(foe, zone_state(zone).player_info[player].connection)
        foe
      end

    Instance.change_vital(zone, player, @suit_power, 100)
    flush_sent()
    {:ok, zone: zone, player: player, foes: foes}
  end

  for {name, spell, foes} <- [
        {"Decimate", @decimate, [2.5, 4.0]},
        {"Tier 8 Decimate", @decimate_tier8, [2.5, 4.0]},
        {"Concussive Kicks", @concussive_kicks, [2.5]},
        {"Razor Storm", @razor_storm, [2.5, 4.0]},
        {"a channel (Frenzy)", @frenzy, [2.5, 4.0]}
      ] do
    @tag foes: foes
    test "#{name}: every hit on every foe is announced with its damage, then the cast finishes",
         ctx do
      cast(ctx.zone, ctx.player, {:spell4, unquote(spell)}, hd(ctx.foes))
      told = told(collect(3_500, @id), unquote(spell))

      for foe <- ctx.foes do
        lost = @health - creature(ctx.zone, foe).entity.health
        assert lost > 0, "the spell did not hurt #{foe}"
        announced = for {:announce, ^foe, amount} <- told, do: amount

        assert Enum.sum(announced) == lost,
               "#{foe} lost #{lost} health and the client was told of #{inspect(announced)}: #{inspect(told)}"

        assert_all_announced(told, foe)
      end

      assert_finished_after_hits(told)
      assert_nothing_open(ctx)
    end
  end

  test "a cast interrupted with a hit in flight: the hit lands with a log entry, as the client has dropped the cast",
       ctx do
    cast(ctx.zone, ctx.player, {:spell4, @slow_blades}, hd(ctx.foes))
    cast_id = wait_go()
    assert %{impact_results: n} = caster(ctx).pending[cast_id]
    assert n > 0
    Instance.stop_cast(ctx.zone, ctx.player, cast_id)

    packets = collect(3_000, @id)
    assert Enum.any?(packets, &match?({:server_spell_interrupted1, _}, &1))
    refute Enum.any?(packets, &match?({:server_spell_effect_result_announce, _}, &1))
    refute Enum.any?(packets, &match?({:server_spell_finish, <<^cast_id::little-32>>}, &1))
    assert Enum.count(packets, &match?({:server_combat_log, _}, &1)) >= n
    for foe <- ctx.foes, do: assert(creature(ctx.zone, foe).entity.health < @health)
    assert_nothing_open(ctx)
  end

  test "a foe that dies or leaves before the hit lands: no announce for it, and the cast still finishes",
       ctx do
    [dies, leaves] = ctx.foes
    cast(ctx.zone, ctx.player, {:spell4, @falling_rock}, dies)
    cast_id = wait_go(4_000)
    Instance.damage_creature(ctx.zone, dies, 0, @health)
    remove(ctx.zone, leaves)

    assert %{impact_results: 2} = caster(ctx).finishing[cast_id],
           "the cast did not wait for its hits, or they landed before the foes were gone"

    packets = collect(3_000, @id)
    refute Enum.any?(packets, &match?({:server_spell_effect_result_announce, _}, &1))
    assert [_] = for({:server_spell_finish, <<^cast_id::little-32>>} = p <- packets, do: p)
    assert_nothing_open(ctx)
  end

  @tag class: 3, foes: []
  test "a channel against an enemy player: each pulse's hit is announced, then the cast finishes",
       ctx do
    enemy =
      enter_player(ctx.zone, 7_762,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        faction: 167,
        health: 1_000_000
      )

    :ok =
      Instance.update_entity(ctx.zone, enemy, &Map.put(&1, :properties, %{33 => 0.0, 101 => 0.0}))

    Instance.pvp(ctx.zone, {
      :setup,
      %{
        match_id: 62,
        map_id: 27,
        world_id: 797,
        teams: %{@id => 0, 7_762 => 1},
        names: %{@id => "Esper", 7_762 => "Enemy"},
        prep_ms: 1_000,
        match_ms: 60_000,
        wave_ms: 30_000
      }
    })

    Instance.pvp(ctx.zone, {:state, :in_progress})
    # The press spends the Psi Points its channel's rows ask for.
    Instance.change_vital(ctx.zone, ctx.player, 6, 5)
    flush_sent()
    cast(ctx.zone, ctx.player, @blade_dance_base, enemy)
    told = told(collect(5_000, @id), @blade_dance)
    assert_all_announced(told, enemy)
    assert_finished_after_hits(told)
    assert_nothing_open(ctx)
  end

  @tag class: 7, foes: []
  test "a timed heal of a Multiphase cast is announced too", ctx do
    :ok = Instance.update_entity(ctx.zone, ctx.player, &%{&1 | health: 1_000})
    cast(ctx.zone, ctx.player, {:spell4, @mending_wind}, ctx.player)
    told = told(collect(8_500, @id), @mending_wind)
    assert_all_announced(told, ctx.player)
    assert_finished_after_hits(told)
    assert_nothing_open(ctx)
  end

  defp caster(ctx), do: zone_state(ctx.zone).player_info[ctx.player].caster

  # Every hit on `unit` that a Go left open was announced.
  defp assert_all_announced(told, unit) do
    open = for {:go, hits} <- told, {^unit, nil} <- hits, do: unit
    assert open != [], "no Go left a hit on #{unit} open: #{inspect(told)}"

    assert length(for {:announce, ^unit, _} <- told, do: unit) == length(open),
           "#{length(open)} hits on #{unit} were left open: #{inspect(told)}"
  end

  # Out of the world at once, as a creature that despawned.
  defp remove({world_id, instance}, guid) do
    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.zone_creatures.creatures, &Map.delete(&1, guid))
    end)
  end

  defp wait_go(ms \\ 2_000) do
    assert_receive {:sent, @id, :server_spell_go, <<cast_id::little-32, _::binary>>}, ms
    cast_id
  end

  # What the client was told of the cast of `spell`, in order. A hit the Go leaves open has no damage there (nil).
  defp told(packets, spell) do
    ids =
      for {:server_spell_start, bin} <- packets,
          start = SpellPacketDecode.start(bin),
          start.spell4_id == spell,
          do: start.server_unique_id

    Enum.flat_map(packets, fn
      {:server_spell_go, bin} ->
        go = SpellPacketDecode.go(bin)

        if go.server_unique_id in ids,
          do: [
            {:go,
             for(t <- go.targets, e <- t.effects, do: {t.unit_id, e.damage && e.damage.adjusted})}
          ],
          else: []

      {:server_spell_effect_result_announce, bin} ->
        a = SpellPacketDecode.effect_result_announce(bin)

        if a.server_unique_id in ids,
          do: for(r <- a.results, do: {:announce, a.target_id, r.adjusted_damage}),
          else: []

      {:server_spell_finish, <<id::little-32>>} ->
        if id in ids, do: [:finish], else: []

      _ ->
        []
    end)
  end

  defp assert_finished_after_hits(told) do
    assert Enum.count(told, &(&1 == :finish)) == 1, "not one ServerSpellFinish: #{inspect(told)}"

    assert List.last(told) == :finish,
           "a hit was told after the ServerSpellFinish: #{inspect(told)}"
  end

  defp assert_nothing_open(ctx) do
    # (the single casts these spells proxy wait for the auras they put on)
    assert %{pending: pending, finishing: finishing} = caster(ctx)
    assert pending == %{}

    refute Enum.any?(finishing, fn {_id, entry} ->
             entry.due or Map.get(entry, :impact_results, 0) > 0
           end),
           inspect(finishing)

    # (a battleground player is in combat with nobody's threat list naming them)
    assert_consistent(ctx.zone, lenient_combat: true)
  end
end
