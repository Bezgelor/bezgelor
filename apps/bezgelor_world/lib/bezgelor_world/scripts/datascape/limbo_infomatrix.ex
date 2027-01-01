defmodule BezgelorWorld.Scripts.Datascape.LimboInfomatrix do
  @moduledoc """
  The Limbo Infomatrix (Datascape "Void Desert" challenge room, objective 392):
  three Keepers of Sands (Creature2 48041, "mirage miniboss") and the room around
  them. Research: `docs/raids/datascape.md` ("3. Limbo Infomatrix"). The room
  ends when the last Keeper is dead (the objective: "Kill Keepers of Sands to
  dispel their mirages and escape"); the map script saves it.

  One module for the three Keepers; the lowest living one (by unit id) runs the
  room, so it survives a Keeper's death (its clock comes from the pull time).

    * **Exhaust -> Desiccate** (46355, cast 2 s, r40 knockback; 46356, cast 8 s,
      r40; reference: "a group wipe unless interrupted"): every 60 s from 30 s
      (guess); the caster can be interrupted during the Desiccate cast only; one
      that completes kills the raid.
    * **Antlions** (48058; reference: Sand Shatter 74340, Thrash 46561 with a
      Moment of Opportunity; patch 03/03/2015: two per cycle, was three): a wave
      of two every 45 s from 20 s (guess cadence); each antlion killed is counted
      for "Havok in Limbo" (nine, then escape) and brings the Dehydration meter
      down 15 (designed).
    * **The sandworm** (Wormsign 72996, cast 21 s; Giant Sandworm 48096, Consume
      46408; reference): every 90 s from 60 s (guess) a worm erupts at a random
      player and swallows five (Gastric Juices 46364); the Intestinal Wall (48283,
      800,000 health, designed) inside must be broken within 30 s (designed) or they
      die; the worm is gone 10 s after.
    * **Dehydration** (objective 2609, 640 points; reference): one point a second
      since the pull less 15 per antlion killed; at 640 the raid dies of thirst.

  Script state for the simulator: `dehydration`, `kills`, `swallowed`.
  """
  use BezgelorWorld.Script.Encounter

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}

  @keeper 48_041
  @antlion 48_058
  @worm 48_096
  @wall 48_283
  @teleporter 65_631

  @exhaust 46_355
  @desiccate 46_356
  @wormsign 72_996
  @consume 46_408
  @gastric 46_364

  @event 157
  @dehydration_objective 2609
  @dehydration_max 640
  @antlion_water 15

  @exhaust_first 30_000
  @exhaust_every 60_000
  # Desiccate's bar (Spell4 castTime).
  @desiccate_ms 8_000
  # Safety net only: a cast that runs to its end is heard as `on_cast_completed`, which cancels the timer. This much
  # after the bar the timer stands in for a cast that never started or was dropped.
  @net_ms 1_000
  @wave_first 20_000
  @wave_every 45_000
  @wave_size 2
  @antlion_health 600_000
  @worm_first 60_000
  @worm_every 90_000
  @wormsign_ms 21_000
  @swallowed_n 5
  @wall_health 800_000
  @stomach_ms 30_000
  @worm_gone_ms 10_000
  @meter_every 5_000

  defp primary?(ctx) do
    me = ctx.owner
    live = for k <- Context.creatures(ctx, @keeper), k.alive?, do: k.guid
    live != [] and me == Enum.min(live)
  end

  defp anchor(ctx, s), do: s.anchor || (Context.owner(ctx) && Context.owner(ctx).position) || {0.0, 0.0, 0.0}

  @impl true
  def on_load(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      {[], Map.merge(state(ctx), %{anchor: nil, waves: 0, kills: 0, swallowed: [], worms: 0, desiccating: false, pulled_at: nil, cleared: false, wall: nil})}
    end)
  end

  @impl true
  def on_enter_combat(target, ctx) do
    Encounter.chain(super(target, ctx), ctx, fn ctx ->
      s = state(ctx)
      anchor = (Context.owner(ctx) && Context.owner(ctx).position) || {0.0, 0.0, 0.0}

      {[
         {:signal, {:creature_id, @keeper}, :pull, target},
         {:timer, :exhaust, @exhaust_first},
         {:timer, :wave, @wave_first},
         {:timer, :wormsign, @worm_first},
         {:timer, :meter, @meter_every}
       ], %{s | pulled_at: s.pulled_at || now(ctx), anchor: s.anchor || room_centre(ctx, anchor)}}
    end)
  end

  # The room's middle: the mean of the Keepers' places (they stand on a ring around it).
  defp room_centre(ctx, fallback) do
    ps = for k <- Context.creatures(ctx, @keeper), do: k.position

    if ps == [] do
      fallback
    else
      n = length(ps)
      {Enum.sum(for {x, _, _} <- ps, do: x) / n, elem(hd(ps), 1), Enum.sum(for {_, _, z} <- ps, do: z) / n}
    end
  end

  @impl true
  def on_signal(:pull, target, ctx) do
    # Joins the fight (designed): the fixate gets it moving, and its own encounter starts (a fixate alone does not enter combat).
    if state(ctx).phase == nil and is_integer(target) do
      Encounter.chain(on_enter_combat(target, ctx), ctx, fn _ctx -> [{:fixate, :self, target, 2_000}] end)
    else
      :ok
    end
  end

  # An antlion died.
  def on_signal(:antlion_down, _data, ctx) do
    s = state(ctx)
    # (the signal reaches all three Keepers; the one running the room tells the map)
    {if(primary?(ctx), do: [{:signal, :map, :antlion_down, nil}], else: []), %{s | kills: s.kills + 1}}
  end

  def on_signal(:wall_down, _guid, ctx) do
    s = state(ctx)

    if s.swallowed != [] and primary?(ctx) do
      Logger.info("[Script] Limbo Infomatrix: the Intestinal Wall is broken, the swallowed are out", zone_id: ctx.world_id)
      mechanic(ctx, "consume", "wall_broken")
      worm_out(ctx, s, true)
    else
      :ok
    end
  end

  def on_signal(name, data, ctx), do: super(name, data, ctx)

  # -- timers ------------------------------------------------------------------------------------

  @impl true
  def on_timer(:exhaust, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil -> :ok
      not primary?(ctx) -> [{:timer, :exhaust, @exhaust_every}]
      true -> {[{:cast, :self, @exhaust, :self}, {:timer, :desiccate, 2_200}, {:timer, :exhaust, @exhaust_every}], s}
    end
  end

  def on_timer(:desiccate, _data, ctx) do
    s = state(ctx)

    if s.phase != nil and primary?(ctx) do
      Logger.info("[Script] Limbo Infomatrix: Desiccate (interrupt it)", zone_id: ctx.world_id)
      {[{:set_interrupt_armor, :self, 0}, {:cast, :self, @desiccate, :self}, {:timer, :desiccated, @desiccate_ms + @net_ms}], %{s | desiccating: true}}
    else
      :ok
    end
  end

  def on_timer(:desiccated, _data, ctx) do
    s = state(ctx)

    if s.desiccating and s.phase != nil do
      Logger.info("[Script] Limbo Infomatrix: Desiccate completed, the raid dries up", zone_id: ctx.world_id)
      mechanic(ctx, "desiccate", "completed")
      {[{:set_interrupt_armor, :self, -1}, {:hurt, :players, 100_000_000, nil}], %{s | desiccating: false}}
    else
      :ok
    end
  end

  def on_timer(:wave, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil ->
        :ok

      not primary?(ctx) ->
        [{:timer, :wave, @wave_every}]

      true ->
        {cx, cy, cz} = anchor(ctx, s)
        n = s.waves + 1
        tag = {:wave, n}

        spawns =
          for k <- 1..@wave_size do
            a = :rand.uniform() * 2 * :math.pi()
            {:spawn, @antlion, {cx + 18.0 * :math.cos(a) + k, cy, cz + 18.0 * :math.sin(a)}, %{tag: tag, faction: 1209, level: 50, aggro: true}}
          end

        mechanic(ctx, "antlions", "wave_#{n}")

        {spawns ++ [{:timer, {:wave_flags, tag}, 300}, {:timer, :wave, @wave_every}], %{s | waves: n}}
    end
  end

  def on_timer({:wave_flags, tag}, _data, _ctx), do: [{:set_max_health, {:spawned, tag}, @antlion_health}]

  def on_timer(:wormsign, _data, ctx) do
    s = state(ctx)

    cond do
      s.phase == nil -> :ok
      not primary?(ctx) or s.swallowed != [] -> [{:timer, :wormsign, @worm_every}]
      true -> {[{:cast, :self, @wormsign, :self}, {:timer, :erupt, @wormsign_ms}, {:timer, :wormsign, @worm_every}], s}
    end
  end

  def on_timer(:erupt, _data, ctx) do
    s = state(ctx)
    alive = Context.players(ctx) |> Enum.filter(& &1.alive?) |> Enum.shuffle()

    if s.phase == nil or alive == [] or not primary?(ctx) do
      :ok
    else
      [target | _] = alive
      caught = Enum.take(alive, @swallowed_n)
      n = s.worms + 1
      {cx, cy, cz} = anchor(ctx, s)
      stomach = {cx, cy - 40.0, cz}
      Logger.info("[Script] Limbo Infomatrix: the Giant Sandworm swallows #{length(caught)} players", zone_id: ctx.world_id)
      mechanic(ctx, "consume", "swallowed_#{length(caught)}")

      {[{:spawn, @worm, target.position, %{tag: {:worm, n}, faction: 1209, level: 50}}, {:timer, {:worm_flags, n}, 300}, {:cast, :self, @consume, :self}] ++
         for(p <- caught, do: {:push, p.guid, stomach}) ++
         for(p <- caught, do: {:apply_aura, p.guid, @gastric}) ++
         [{:spawn, @wall, {cx + 4.0, cy - 40.0, cz + 4.0}, %{tag: {:wall, n}, faction: 1209, level: 50}}, {:timer, {:wall_flags, n}, 300}, {:timer, :stomach, @stomach_ms}],
       %{s | swallowed: Enum.map(caught, & &1.guid), worms: n, wall: n}}
    end
  end

  def on_timer({:worm_flags, n}, _data, _ctx),
    do: [{:set_flags, {:spawned, {:worm, n}}, %{passive: true, stationary: true, invulnerable: true}}, {:auto_attack, {:spawned, {:worm, n}}, false}]

  def on_timer({:wall_flags, n}, _data, _ctx),
    do: [{:set_flags, {:spawned, {:wall, n}}, %{passive: true, stationary: true}}, {:auto_attack, {:spawned, {:wall, n}}, false}, {:set_max_health, {:spawned, {:wall, n}}, @wall_health}]

  # The stomach's time is up: the swallowed die.
  def on_timer(:stomach, _data, ctx) do
    s = state(ctx)

    if s.swallowed != [] do
      Logger.info("[Script] Limbo Infomatrix: the wall held, the swallowed are digested", zone_id: ctx.world_id)
      mechanic(ctx, "consume", "digested")
      {more, s} = worm_out(ctx, s, false)
      {for(g <- s.swallowed, do: {:hurt, g, 100_000_000, nil}) ++ more, %{s | swallowed: []}}
    else
      :ok
    end
  end

  def on_timer({:gone, n}, _data, _ctx), do: [{:despawn, {:spawned, {:worm, n}}}, {:despawn, {:spawned, {:wall, n}}}]

  def on_timer(:meter, _data, ctx) do
    s = state(ctx)

    if s.phase == nil or s.pulled_at == nil do
      :ok
    else
      points = dehydration(ctx, s)

      if points >= @dehydration_max and primary?(ctx) do
        Logger.info("[Script] Limbo Infomatrix: dehydrated", zone_id: ctx.world_id)
        mechanic(ctx, "dehydration", "dead")
        [{:public_event, :set, @event, {@dehydration_objective, @dehydration_max}}, {:hurt, :players, 100_000_000, nil}]
      else
        [{:public_event, :set, @event, {@dehydration_objective, points}}, {:timer, :meter, @meter_every}]
      end
    end
  end

  def on_timer(:exit_flags, _data, _ctx),
    do: [{:set_flags, {:spawned, :exit}, %{invulnerable: true, passive: true, stationary: true}}, {:auto_attack, {:spawned, :exit}, false}]

  def on_timer(name, data, ctx), do: super(name, data, ctx)

  @doc "The Dehydration meter: a point a second since the pull, less 15 per antlion killed (never below 0)."
  def dehydration_points(elapsed_s, kills), do: max(elapsed_s - @antlion_water * kills, 0) |> min(@dehydration_max)

  defp dehydration(ctx, s), do: dehydration_points(div(now(ctx) - s.pulled_at, 1000), s.kills)

  # The swallowed are put back at the worm's place; the worm and wall go.
  defp worm_out(ctx, s, saved?) do
    n = s.wall
    {cx, cy, cz} = anchor(ctx, s)
    out = if saved?, do: for(g <- s.swallowed, do: {:push, g, {cx + 8.0, cy, cz + 8.0}}), else: []
    drops = for g <- s.swallowed, do: {:remove_aura, g, @gastric}
    {out ++ drops ++ [{:cancel_timer, :stomach}, {:timer, {:gone, n}, @worm_gone_ms}], %{s | swallowed: [], wall: nil}}
  end

  # -- a cast's end, interrupts, evade, death ----------------------------------------------------------

  @impl true
  def on_cast_completed(@desiccate, _hit, ctx), do: Encounter.chain([{:cancel_timer, :desiccated}], ctx, &on_timer(:desiccated, nil, &1))
  def on_cast_completed(_spell, _hit, _ctx), do: :ok

  @impl true
  def on_interrupted(spell4_ids, ctx) do
    s = state(ctx)

    if s.desiccating and @desiccate in spell4_ids do
      Logger.info("[Script] Limbo Infomatrix: Desiccate interrupted", zone_id: ctx.world_id)
      mechanic(ctx, "desiccate", "interrupted")
      {[{:set_interrupt_armor, :self, -1}, {:cancel_timer, :desiccated}], %{s | desiccating: false}}
    else
      :ok
    end
  end

  @impl true
  def on_evade(ctx) do
    Encounter.chain(super(ctx), ctx, fn ctx ->
      s = state(ctx)
      cleanup = for n <- 1..max(s.waves, 1), do: {:despawn, {:spawned, {:wave, n}}}
      worms = for n <- 1..max(s.worms, 1), do: [{:despawn, {:spawned, {:worm, n}}}, {:despawn, {:spawned, {:wall, n}}}]
      home = (s.anchor && for(g <- s.swallowed, do: {:push, g, s.anchor})) || []

      {cleanup ++ List.flatten(worms) ++ home ++ [{:set_interrupt_armor, :self, -1}], %{s | waves: 0, kills: 0, swallowed: [], worms: 0, desiccating: false, pulled_at: nil, wall: nil}}
    end)
  end

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(super(killer, ctx), ctx, fn ctx ->
      s = state(ctx)
      live = for k <- Context.creatures(ctx, @keeper), k.alive?, k.guid != ctx.owner, do: k.guid

      if live == [] and not s.cleared do
        Logger.info("[Script] Limbo Infomatrix: the last Keeper of Sands is dead, the mirages are dispelled", zone_id: ctx.world_id)
        mechanic(ctx, "room", "cleared")
        {x, y, z} = s.anchor || room_centre(ctx, anchor(ctx, s))

        cleanup =
          (for n <- 1..max(s.waves, 1), do: {:despawn, {:spawned, {:wave, n}}}) ++
            List.flatten(for n <- 1..max(s.worms, 1), do: [{:despawn, {:spawned, {:worm, n}}}, {:despawn, {:spawned, {:wall, n}}}])

        {cleanup ++
           [
             {:signal, :map, :room_cleared, %{room: "limbo_infomatrix"}},
             {:spawn, @teleporter, {x, y, z}, %{tag: :exit}},
             {:timer, :exit_flags, 300}
           ], %{s | cleared: true}}
      else
        {[], s}
      end
    end)
  end

  defp mechanic(ctx, mechanic, outcome) do
    {_, instance_id} = Context.zone(ctx)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Limbo Infomatrix", mechanic: mechanic, outcome: outcome, world_id: ctx.world_id, instance_id: instance_id})
  end

  @doc false
  def keeper_id, do: @keeper
end

defmodule BezgelorWorld.Scripts.Datascape.IntestinalWall do
  @moduledoc """
  The Intestinal Wall (Creature2 48283) inside the Giant Sandworm: its death frees
  the swallowed (`BezgelorWorld.Scripts.Datascape.LimboInfomatrix`).
  """
  use BezgelorWorld.Script, creature: [48_283]

  @impl true
  def on_death(_killer, ctx), do: [{:signal, {:creature_id, 48_041}, :wall_down, ctx.owner}]
end

defmodule BezgelorWorld.Scripts.Datascape.InfomatrixAntlion do
  @moduledoc """
  An Infomatrix Antlion (Creature2 48058): Thrash (46561, cast 6 s, r50; interrupt
  it for a Moment of Opportunity) and Sand Shatter (74340), and its death counted
  for "Havok in Limbo" (`BezgelorWorld.Scripts.Datascape.LimboInfomatrix`).
  """
  use BezgelorWorld.Script.Encounter

  @impl true
  def on_death(killer, ctx) do
    BezgelorWorld.Script.Encounter.chain(super(killer, ctx), ctx, fn _ctx ->
      [{:signal, {:creature_id, 48_041}, :antlion_down, nil}]
    end)
  end
end
