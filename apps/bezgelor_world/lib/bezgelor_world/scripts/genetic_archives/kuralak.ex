defmodule BezgelorWorld.Scripts.GeneticArchives.Kuralak do
  @moduledoc """
  Kuralak the Defiler (Genetic Archives, objective 412; Creature2 52969), the
  encounter block in `genetic-archives.json` plus the pillars, the hiding, the
  eggs and DNA Siphon. Research: `docs/raids/genetic-archives.md` ("2. Kuralak").

    * **Pillars** (Pillar of the Genetic Library, 53031): four inner pillars at
      RaidCore's coordinates (reference) and six outer ones on a 45 m ring
      (guess: positions unknown). In phase 1 the inner pillars cast Tainted
      Ventilation (60366, the derived cross: four 64 m arms) every 20 s (guess).
    * **Vanish into Darkness** (60121, reference RaidCore: at the pull and 47 s
      later, twice in phase 1): she hides behind a random outer pillar and
      casts Swirling Corruption (60845: 10.5 s, then the 50-150 m ring around
      her for 180 s, derived); interrupt armor 1 while she hides (guess). An
      interrupt brings her back (60161 Moment of Opportunity, teleport to the
      Archive Core, derived). Outside her windows she can't be interrupted.
    * **Phase 2 at 70 %** (RaidCore warns "P2 SOON" at 74 %; the threshold is a
      guess): the outer pillars overload (58408, r28, derived), the lasers
      stop, Outbreak and the rest of the JSON's phase 2 start.
    * **DNA Siphon** (56589, a 3 s tank channel; RaidCore: first 37 s into
      phase 2, then 88 s): interrupt armor 0 for its channel; "only the
      off-tank interrupts" (the interrupter takes her threat, 56596).
    * **Cultivate Corruption** (60446 -> 60559; RaidCore: first 73 s into phase
      2, then 66 s): 1, 2, 4, 8 players (not her two highest threats) are
      incubated (58564: Disable, Disguise) and a Pulsating Cocoon (53535,
      100,000 health, designed) appears on each; the cocoon casts Putrid
      Discharge (57837, 6 s, timed here) 10 s later (guess): an interrupt, or
      killing the cocoon, frees the player (57850); a completed cast kills
      them and hurts the raid (15 % of health, designed). The fifth Cultivate would make
      16 eggs: the enrage (reference): the raid dies.

  Script state for the simulator: `hidden` (she is behind `hide_pillar`),
  `eggs` (`%{cocoon guid => player guid}`), `siphon` (a DNA Siphon channel).
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @pillar 53_031
  @cocoon 53_535
  # RaidCore Kuralak.lua: the inner pillars (reference)
  @inner [{194.44, -110.80, -483.20}, {165.79, -110.80, -464.84}, {144.20, -110.80, -494.38}, {175.00, -110.80, -513.31}]
  @outer_radius 45.0

  @intro 60_120
  @vanish 60_121
  @swirling 60_845
  @return_moo 60_161
  @ventilation 60_366
  @outer_overload 58_408
  @dna_siphon 56_589
  @cultivate 60_446
  @incubating 58_564
  @putrid 57_837
  @cocoon_freed 57_850

  @vanish_first 4_500
  @vanish_again 47_000
  @ventilation_every 20_000
  @siphon_first 37_000
  @siphon_every 88_000
  # DNA Siphon's channel (Spell4 channelMaxTime).
  @siphon_ms 3_000
  # Safety net only: a cast that runs to its end is heard as `on_cast_completed`, which cancels the timer. This much
  # after the bar the timer stands in for a cast that never started or was dropped.
  @net_ms 1_000
  @cultivate_first 73_000
  @cultivate_every 66_000
  @cocoon_cast_after 10_000
  @putrid_pct 0.15
  @putrid_ms 6_000
  @cocoon_health 100_000

  @doc "Where the pillars stand around the anchor: `{inner, outer}` positions."
  def pillars({ax, ay, az}) do
    outer =
      for k <- 0..5 do
        a = k * :math.pi() / 3 + :math.pi() / 6
        {ax + @outer_radius * :math.cos(a), ay, az + @outer_radius * :math.sin(a)}
      end

    {@inner, outer}
  end

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      anchor = anchor(ctx)
      {inner, outer} = pillars(anchor)

      spawns =
        Enum.map(inner, &{:spawn, @pillar, &1, %{tag: :inner_pillar}}) ++
          Enum.map(outer, &{:spawn, @pillar, &1, %{tag: :outer_pillar}}) ++
          for tag <- [:inner_pillar, :outer_pillar] do
            {:set_flags, {:spawned, tag}, %{invulnerable: true, passive: true, stationary: true}}
          end ++ [{:auto_attack, {:spawned, :inner_pillar}, false}, {:auto_attack, {:spawned, :outer_pillar}, false}]

      {spawns ++ [{:set_interrupt_armor, :self, -1}, {:set_flags, :self, %{taunt_immune: true}}],
       Map.merge(state(ctx), %{anchor: anchor, outer: outer, vanishes: 0, hidden: false, hide_pillar: nil, eggs: %{}, cultivates: 0, siphon: false})}
    end)
  end

  defp anchor(ctx) do
    case Context.owner(ctx) do
      %{spawn_position: {_, _, _} = p} -> p
      %{position: p} -> p
      _ -> {0.0, 0.0, 0.0}
    end
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn _ctx ->
      [{:cast, :self, @intro, :self}, {:timer, :vanish, @vanish_first}, {:timer, :ventilation, 8_000}]
    end)
  end

  # Phase 2 (the JSON's phase entry signals "phase_two").
  @impl true
  def on_signal("phase_two", _data, ctx) do
    Logger.info("[Script] Kuralak: phase 2 (the pillars overload)", zone_id: ctx.world_id)
    mechanic(ctx, "phase_two", "started")
    s = state(ctx)

    {[
       {:cancel_timer, :ventilation},
       {:cancel_timer, :vanish},
       {:cast, {:spawned, :outer_pillar}, @outer_overload, {:spawned, :outer_pillar}},
       {:timer, :dna_siphon, @siphon_first},
       {:timer, :cultivate, @cultivate_first}
     ] ++ if(s.hidden, do: return_actions(s), else: []), %{s | hidden: false}}
  end

  # A cocoon's Putrid Discharge was interrupted, or went off.
  def on_signal(:cocoon_freed, cocoon, ctx) do
    s = state(ctx)

    case Map.pop(s.eggs, cocoon) do
      {nil, _} ->
        :ok

      {player, eggs} ->
        Logger.info("[Script] Kuralak: a cocoon was interrupted, the player is free", zone_id: ctx.world_id)
        mechanic(ctx, "cocoon", "freed")
        {[{:remove_aura, player, @incubating}, {:despawn, cocoon}], %{s | eggs: eggs}}
    end
  end

  def on_signal(:cocoon_burst, cocoon, ctx) do
    s = state(ctx)

    case Map.pop(s.eggs, cocoon) do
      {nil, _} ->
        :ok

      {player, eggs} ->
        Logger.info("[Script] Kuralak: a cocoon burst (Putrid Discharge)", zone_id: ctx.world_id)
        mechanic(ctx, "cocoon", "burst")

        raid =
          for p <- Context.players(ctx), p.alive?, p.guid != player,
              do: {:hurt, p.guid, round((p.max_health || 1) * @putrid_pct), nil}

        {[{:hurt, player, 10_000_000, nil}, {:despawn, cocoon}] ++ raid, %{s | eggs: eggs}}
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_timer(:vanish, _data, ctx) do
    s = state(ctx)

    if s.phase == 1 and s.vanishes < 2 and not s.hidden do
      pillar = Enum.random(s.outer)
      {px, py, pz} = pillar
      {ax, _, az} = s.anchor
      # Behind the pillar, seen from the Archive Core.
      {dx, dz} = norm(px - ax, pz - az)
      spot = {px + dx * 4.0, py, pz + dz * 4.0}
      Logger.info("[Script] Kuralak: Vanish into Darkness (#{s.vanishes + 1})", zone_id: ctx.world_id)
      mechanic(ctx, "vanish", "hidden")

      {[
         {:cast, :self, @vanish, :self},
         {:set_flags, :self, %{stationary: true}},
         {:move_to, :self, spot, 60.0},
         {:timer, :hide_cast, 2_500}
       ] ++ if(s.vanishes == 0, do: [{:timer, :vanish, @vanish_again}], else: []),
       %{s | vanishes: s.vanishes + 1, hidden: true, hide_pillar: pillar}}
    else
      :ok
    end
  end

  def on_timer(:hide_cast, _data, ctx) do
    if state(ctx).hidden, do: [{:set_interrupt_armor, :self, 1}, {:cast, :self, @swirling, :self}], else: :ok
  end

  def on_timer(:ventilation, _data, ctx) do
    if state(ctx).phase == 1,
      do: [{:cast, {:spawned, :inner_pillar}, @ventilation, {:spawned, :inner_pillar}}, {:timer, :ventilation, @ventilation_every}],
      else: :ok
  end

  def on_timer(:dna_siphon, _data, ctx) do
    if state(ctx).phase == 2 do
      {[{:set_interrupt_armor, :self, 0}, {:cast, :self, @dna_siphon, :target}, {:timer, :siphon_over, @siphon_ms + @net_ms}, {:timer, :dna_siphon, @siphon_every}],
       %{state(ctx) | siphon: true}}
    else
      :ok
    end
  end

  def on_timer(:siphon_over, _data, ctx) do
    if state(ctx).siphon, do: {[{:set_interrupt_armor, :self, -1}], %{state(ctx) | siphon: false}}, else: :ok
  end

  def on_timer(:cultivate, _data, ctx) do
    s = state(ctx)
    n = s.cultivates + 1
    count = Integer.pow(2, n - 1)

    cond do
      s.phase != 2 ->
        :ok

      count >= 16 ->
        Logger.info("[Script] Kuralak: Cultivate Corruption #{n}: 16 eggs, the raid is lost (enrage)", zone_id: ctx.world_id)
        mechanic(ctx, "enrage", "sixteen_eggs")
        {[{:cast, :self, @cultivate, :self}, {:hurt, :players, 100_000_000, nil}], %{s | cultivates: n}}

      true ->
        owner = Context.owner(ctx)
        egged = MapSet.new(Map.values(s.eggs))
        # Her two highest threats (the tanks) are not incubated (designed: an incubated
        # tank left her nobody to fight and she reset in the simulator).
        tanks = Context.player_threat(ctx) |> Enum.take(2) |> Enum.map(&elem(&1, 0))

        picks =
          Context.players(ctx)
          |> Enum.filter(&(&1.alive? and &1.guid != (owner && owner.target) and &1.guid not in tanks and not MapSet.member?(egged, &1.guid)))
          |> Enum.shuffle()
          |> Enum.take(count)

        Logger.info("[Script] Kuralak: Cultivate Corruption #{n}: #{length(picks)} egg(s)", zone_id: ctx.world_id)
        mechanic(ctx, "cultivate", "#{length(picks)}_eggs")

        actions =
          [{:cast, :self, @cultivate, :self}, {:timer, :cultivate, @cultivate_every}] ++
            Enum.flat_map(picks, fn p ->
              [{:apply_aura, p.guid, @incubating}, {:spawn, @cocoon, p.position, %{tag: {:cocoon, p.guid}, faction: 1209}}, {:timer, {:egg, p.guid}, 200}]
            end)

        {actions, %{s | cultivates: n}}
    end
  end

  # The cocoon has spawned: remember it (its guid) for its player.
  def on_timer({:egg, player}, _data, ctx) do
    s = state(ctx)

    case Context.spawned(ctx, {:cocoon, player}) do
      [cocoon | _] ->
        {[
           {:set_flags, cocoon, %{passive: true, stationary: true}},
           {:auto_attack, cocoon, false},
           {:set_max_health, cocoon, @cocoon_health},
           {:timer, {:putrid, cocoon}, @cocoon_cast_after}
         ], %{s | eggs: Map.put(s.eggs, cocoon, player)}}

      [] ->
        :ok
    end
  end

  # Putrid Discharge: the cocoon's cast (6 s, derived), timed here; freed in the
  # meantime (interrupted or killed), the player lives.
  def on_timer({:putrid, cocoon}, _data, ctx) do
    if Map.has_key?(state(ctx).eggs, cocoon),
      do: [{:set_interrupt_armor, cocoon, 0}, {:cast, cocoon, @putrid, cocoon}, {:timer, {:burst, cocoon}, @putrid_ms}],
      else: :ok
  end

  def on_timer({:burst, cocoon}, _data, ctx), do: on_signal(:cocoon_burst, cocoon, ctx)

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @impl true
  def on_cast_completed(@dna_siphon, _hit, ctx), do: Encounter.chain([{:cancel_timer, :siphon_over}], ctx, &on_timer(:siphon_over, nil, &1))
  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    cond do
      s.hidden and @swirling in spell4_ids ->
        Logger.info("[Script] Kuralak: found and interrupted, she returns to the Archive Core", zone_id: ctx.world_id)
        mechanic(ctx, "vanish", "interrupted")
        {return_actions(s), %{s | hidden: false, hide_pillar: nil}}

      s.siphon and @dna_siphon in spell4_ids ->
        mechanic(ctx, "dna_siphon", "interrupted")
        {[{:set_interrupt_armor, :self, -1}, {:cancel_timer, :siphon_over}], %{s | siphon: false}}

      true ->
        :ok
    end
  end

  defp return_actions(s) do
    [{:set_interrupt_armor, :self, -1}, {:cast, :self, @return_moo, :self}, {:set_flags, :self, %{stationary: false}}] ++
      if(s.anchor, do: [{:move_to, :self, s.anchor, 60.0}], else: [])
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      cleanup = Enum.flat_map(s.eggs, fn {cocoon, player} -> [{:despawn, cocoon}, {:remove_aura, player, @incubating}] end)
      {cleanup ++ [{:set_interrupt_armor, :self, -1}, {:set_flags, :self, %{stationary: false}}],
       %{s | vanishes: 0, hidden: false, hide_pillar: nil, eggs: %{}, cultivates: 0, siphon: false}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      s = state(ctx)
      {Enum.flat_map(s.eggs, fn {cocoon, player} -> [{:despawn, cocoon}, {:remove_aura, player, @incubating}] end), %{s | eggs: %{}}}
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Kuralak the Defiler", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end

  defp norm(dx, dz) do
    d = :math.sqrt(dx * dx + dz * dz)
    if d < 0.001, do: {1.0, 0.0}, else: {dx / d, dz / d}
  end

  @doc false
  def cocoon_id, do: @cocoon
  @doc false
  def putrid_spell, do: @putrid
  @doc false
  def freed_spell, do: @cocoon_freed
end

defmodule BezgelorWorld.Scripts.GeneticArchives.PulsatingCocoon do
  @moduledoc """
  Kuralak's Pulsating Cocoon (Creature2 53535): tells her when its Putrid
  Discharge (57837) is interrupted (the player is freed) or goes off (the
  player dies). See `GeneticArchives.Kuralak`.
  """
  use BezgelorWorld.Script, creature: [53_535]

  @kuralak 52_969
  @putrid 57_837

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    if @putrid in spell4_ids,
      do: [{:cast, :self, BezgelorWorld.Scripts.GeneticArchives.Kuralak.freed_spell(), :self}, {:signal, {:creature_id, @kuralak}, :cocoon_freed, ctx.owner}],
      else: :ok
  end

  # Killed (designed: the cocoon is a unit; destroying it frees the player too).
  @impl true
  def on_death(_killer, ctx), do: [{:signal, {:creature_id, @kuralak}, :cocoon_freed, ctx.owner}]
end
