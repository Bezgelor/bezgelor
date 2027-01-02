defmodule BezgelorWorld.Scripts.Sulak do
  @moduledoc """
  Sulak the Xenophage (Creature2 44661; world boss, public event 641, the Empyreal's Last Voyage on the Halon
  Ring): the encounter block in `world-bosses.json` plus the mechanics his Spell4 rows imply, Level 2. Research:
  `docs/world-bosses/sulak.md`, `docs/research/2026-10-13-world-bosses-level-2c.md`.

  **What the public record says** (reference): very little. He is not in the official list of November 2015, the
  Dulfy guide of 2014-07-24 and the Reloaded patch notes do not name him, no archived Jabbithole page survives, the
  fact store has nothing. The client's texts say "Looks like that Sulak thing done came outa its cave again" (a
  quest line), "The Plague Prevention Team has requested a biological sample from Sulak the Xenophage" and, for the
  fight, "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks inflict more damage!". The kit is
  the client's (**derived**: "Sulak - Strain Mauler (BOSS - Tank)", 23 rows of the final build); how the pieces fit
  is read from their names (**guess**), and every cadence is a guess.

    * **Maw Gouge** and **Strain Stomp** (the autos), **Triple Leap Stomp** (84334: a 10 m circle under a player, a
      knockdown, then a Corrupting Wave and three Noxious Waves), **Corruption Eruption** (84155: a 15 m circle under
      him) and **Sustained Life Drain** (84164: a Transference channel on a player) are the spell pipeline's.
    * **Corruption Eruption's blasts** (84157, the "damage ae" proxy of the 40 m circle): a 5 m blast of technology
      damage under every player, 1.5 s after the eruption (hazard units, one on each player).
    * **Call of the Mutated** (84172: its Proxies change the crew's faction and aggro): the nearby Mutated Crew
      join the fight. There is no capture of the Empyreal wreck, so the module brings them (**designed**): two
      Xenophage Bursters (73216) and two Xenophage Binders (73227) round him at each call, at most eight alive. A
      Burster channels **Mutant Bloom** (84090: 8 m circles, 8 s) and a Binder **Binding** (84102: a root and damage for
      12 s) at a player every so often (16 s and 24 s, **guess**).
    * **The Mutated Ship Captain** (73249) emerges at 50% of his health (**guess**) with the text above. While he
      lives the crew's attacks hit 50% harder (**designed** reading of Captain's Orders, 84349: "more damage"; the
      aura's number is not in the tables' Fluff rows) and he casts **Pheromones** (84291: a 7.5 s cast, a 60 s channel
      over 45 m). Killed, he comes back once, 6 s later (**Mutagenic Resurrection**, 84393: a 6 s cast, a cooldown that
      never ends within a fight), with half his health (**designed**).

  Not built: Binding's FactionSet (the bound player turned), the Pheromones debuff (84193) that draws the crew, the
  Corrupting Wave's and Noxious Waves' own AI (the summons are the pipeline's), Sustained Life Drain's stun
  (84333), a warning before instant casts (#273), a simulator run (#278).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.BossKit

  @call 84_172
  @eruption 84_155
  @eruption_blast 84_157
  @blast_after_ms 1_500

  @burster 73_216
  @binder 73_227
  @captain 73_249
  @bursters_per_call 2
  @binders_per_call 2
  @crew_max 8
  @mutant_bloom 84_090
  @binding 84_102
  @bloom_every_ms 16_000
  @binding_every_ms 24_000
  @pheromones 84_291
  # "The Mutated Ship Captain has emerged! All nearby Mutated Crew attacks inflict more damage!"
  @emerged_text 746_438
  @captain_below 50.0
  @orders 1.5
  @rez_ms 6_000
  @rez_health_pct 50

  @crew_faction 1233
  # The adds hit as hard as the boss's tuning (the encounter's damage scale: 1.0, the retail formula).
  # (his damage value: `Script.HeldHazards`)
  @add_scale BezgelorWorld.Script.HeldHazards.adds(44_661)

  @boss_name "Sulak the Xenophage"
  # Casts that go on the event stream (`encounter.mechanic`, outcome "cast").
  @mechanics %{84_334 => "triple_leap_stomp", 84_155 => "corruption_eruption", 84_164 => "sustained_life_drain", 84_172 => "call_of_the_mutated"}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{calls: 0, captain: false, risen: false, rez: false})}
    end)
  end

  # The captain emerges when his health reaches 50%.
  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(super(attacker, amount, ctx), ctx, fn ctx ->
      s = state(ctx)

      with false <- s.captain,
           true <- s.phase != nil,
           %{health_pct: pct, alive?: true} <- Context.owner(ctx),
           true <- pct <= @captain_below do
        emerge(s, ctx)
      else
        _ -> :ok
      end
    end)
  end

  @impl true
  def on_timer({:ability, index} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  def on_timer({:burst, index, _n} = name, data, ctx),
    do: follow(super(name, data, ctx), Enum.at(args(ctx).abilities, index), ctx)

  # Each Burster channels a Mutant Bloom at a player.
  def on_timer(:bloom, _data, ctx), do: crew_cast(ctx, @burster, @mutant_bloom, :bloom, @bloom_every_ms)

  # Each Binder binds a player.
  def on_timer(:binding, _data, ctx), do: crew_cast(ctx, @binder, @binding, :binding, @binding_every_ms)

  # Is the captain still on his feet? (Mutagenic Resurrection: once.)
  def on_timer(:captain_check, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil or not s.captain -> :ok
      living(ctx, :captain) != [] -> [{:timer, :captain_check, 1_000}]
      s.risen or s.rez -> [{:timer, :captain_check, 1_000}]
      true -> {[{:timer, :captain_rez, @rez_ms}], %{s | rez: true}}
    end
  end

  def on_timer(:captain_rez, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.risen do
      :ok
    else
      Logger.info("[Script] Sulak's Mutated Ship Captain rises again", zone_id: ctx.world_id)
      BossKit.mechanic(@boss_name, "mutagenic_resurrection", "risen")

      {[
         {:despawn, {:spawned, :captain}},
         {:spawn, @captain, {:around, :self, 15.0}, tag: :captain, count: 1, level: 50, faction: @crew_faction, aggro: true},
         {:set_health, {:spawned, :captain}, {:pct, @rez_health_pct}},
         {:set_damage_scale, {:spawned, :captain}, @add_scale},
         {:timer, :captain_check, 1_000}
       ], %{s | risen: true, rez: false}}
    end
  end

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_evade(ctx), do: BossKit.cleanup_first(super(ctx), gone(), ctx, &reset/1)

  @impl true
  def on_death(killer, ctx), do: BossKit.cleanup_first(super(killer, ctx), gone(), ctx, &reset/1)

  # -- what a cast implies -----------------------------------------------------------

  defp follow(result, nil, _ctx), do: result

  defp follow(result, %{spell4_id: spell}, ctx) do
    if BossKit.cast?(result, spell) do
      BossKit.mechanic(@boss_name, Map.get(@mechanics, spell), "cast")
      Encounter.chain(result, ctx, fn ctx -> after_cast(spell, ctx) end)
    else
      result
    end
  end

  # The blasts come under every player 1.5 s after the eruption.
  defp after_cast(@eruption, ctx), do: Enum.reject([BossKit.trigger(ctx, @eruption_blast, @blast_after_ms)], &is_nil/1)

  # The crew joins the fight.
  defp after_cast(@call, ctx) do
    s = state(ctx)
    room = max(@crew_max - length(living(ctx, :crew)), 0)
    bursters = min(@bursters_per_call, room)
    binders = min(@binders_per_call, room - bursters)
    scale = crew_scale(s)
    Logger.info("[Script] Sulak calls the Mutated (#{bursters} Bursters, #{binders} Binders)", zone_id: ctx.world_id)

    spawns =
      for {id, n} <- [{@burster, bursters}, {@binder, binders}], n > 0 do
        {:spawn, id, {:around, :self, 20.0}, tag: :crew, count: n, level: 50, faction: @crew_faction, aggro: true}
      end

    {spawns ++
       [
         {:set_damage_scale, {:spawned, :crew}, scale},
         {:timer, :bloom, 6_000},
         {:timer, :binding, 10_000}
       ], %{s | calls: s.calls + 1}}
  end

  defp after_cast(_spell, _ctx), do: :ok

  # The captain emerges.
  defp emerge(s, ctx) do
    Logger.info("[Script] Sulak's Mutated Ship Captain emerges", zone_id: ctx.world_id)
    BossKit.mechanic(@boss_name, "mutated_ship_captain", "emerged")
    s = %{s | captain: true}

    {[
       {:yell, :self, {:text_id, @emerged_text}},
       {:spawn, @captain, {:around, :self, 15.0}, tag: :captain, count: 1, level: 50, faction: @crew_faction, aggro: true},
       {:set_damage_scale, {:spawned, :captain}, @add_scale},
       {:set_damage_scale, {:spawned, :crew}, crew_scale(s)},
       {:cast, {:spawned, :captain}, @pheromones, {:spawned, :captain}},
       {:timer, :captain_check, 1_000}
     ], s}
  end

  # While the captain lives the crew's attacks hit harder (Captain's Orders).
  defp crew_scale(%{captain: true}), do: @add_scale * @orders
  defp crew_scale(_s), do: @add_scale

  # Every living crew member of `creature_id` casts `spell` at a player of his own.
  defp crew_cast(ctx, creature_id, spell, timer, every_ms) do
    if state(ctx).phase == nil do
      :ok
    else
      # (Mutant Bloom and Binding reach 3 and 5 m: a cast at a player far off is wasted)
      near = Context.within_reach(ctx, BossKit.group_within(ctx, 40.0))
      players = for p <- Enum.shuffle(near), do: p.guid

      casts =
        for {guid, i} <- Enum.with_index(living(ctx, :crew)),
            (Context.creature(ctx, guid) || %{})[:creature_id] == creature_id,
            players != [],
            do: {:cast, guid, spell, Enum.at(players, rem(i, length(players)))}

      casts ++ [{:timer, timer, every_ms}]
    end
  end

  # -- helpers -------------------------------------------------------------------------

  # Unit ids of the live creatures this script spawned with `tag`.
  defp living(ctx, tag),
    do: Enum.filter(Context.spawned(ctx, tag), &((Context.creature(ctx, &1) || %{alive?: false}).alive?))

  # What to take away when the fight ends: the crew and the captain.
  defp gone, do: [{:despawn, {:spawned, :crew}}, {:despawn, {:spawned, :captain}}]

  defp reset(s), do: %{s | calls: 0, captain: false, risen: false, rez: false}
end
