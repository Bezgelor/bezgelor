defmodule BezgelorWorld.Scripts.StormtalonsLair do
  @moduledoc """
  Stormtalon's Lair (world 382, dungeon, level 20 / veteran 50): the map
  script, one per instance. Research: `docs/dungeons/stormtalons-lair.md`;
  data: `stormtalons-lair.json` (spawns, the three bosses' and two
  minibosses' encounter blocks) and `public_event_dungeons.json` (event 145).

  What it runs:

    * **Public event 145** "The Birth of a Corrupted God" (derived): started on
      load for every player of the instance; the intro rush (539), the bosses
      (312, 313, 314), the arena (540) in order; the optionals and challenges
      the event definition holds.
    * **One miniboss per run** (reference, [SL]: "only one of Breeze-Binder and
      Drift-Catcher spawns, chosen at random and revealed after Blade-Wind"):
      the other is despawned on load; its objective (556 or 828) opens when
      Blade-Wind dies. Breeze-Binder's death opens the Data Altar (555).
    * **Doors** (Creature2 35180, 36078, 36079, 40735): invisible door units
      bound to the layout's four boss walls (ActivePropId, derived); each
      boss's door opens when it dies; Aethros's entrance (40735) closes while
      he fights; the wall at the top of the ramp into Stormtalon's arena
      (36079) stands open.
    * **Stormtalon's summoning** (objective 540, WorldLocation2 12736 r25): a
      player entering the arena after Aethros is dead summons him (he isn't
      spawned before; reference [ST]: "drops from an egg on the ceiling").
    * **Challenges** (derived objectives, script-held): Deathless 842 (a player
      death fails it), Tornado Chasing 844 (a Twister hit), Lightning Reflexes
      2382 (Stormtalon's Lightning Strike 39596 hit), Stormchaser 2380 (a phase-2
      Lightning Strike of Blade-Wind that hit no Channeler, from his module),
      Swift Sweeper 2381/2487 (Gusts of Aethros alive for 15 s).
    * **The end**: Stormtalon's death completes 314 and the event (with the
      40-minute timer bonus 3201 when in time), opens the exit (Creature2 40770,
      InstancePortal 41) at WorldLocation2 50168, and emits `instance.completed`
      per player with the medal.

  Every trash kill counts towards "Kill Enemies" (5343, designed: the 2017
  base-population objective's target group points at another dungeon's unit).

  Logging `[Dungeon]`; events `encounter.*`, `instance.completed`.
  """
  use BezgelorWorld.Script, map: 382

  require Logger

  alias BezgelorWorld.Script.Context

  @event 145
  @world 382

  # Objectives (PublicEventObjective, derived)
  @obj_blade_wind 312
  @obj_aethros 313
  @obj_stormtalon 314
  @obj_arena 540
  @obj_data_altar 555
  @obj_breeze_binder 556
  @obj_drift_catcher 828
  @obj_deathless 842
  @obj_tornado_chasing 844
  @obj_stormchaser 2380
  @obj_swift_sweeper 2381
  @obj_swift_sweeper_wave 2487
  @obj_lightning_reflexes 2382
  @obj_timer_bonus 3201
  @obj_kill_enemies 5343

  # Creature2 (derived)
  @blade_wind [17_160, 33_405]
  @aethros [17_166, 32_703]
  @stormtalon %{"normal" => 17_163, "veteran" => 33_406}
  @breeze_binder [24_474, 34_711]
  @drift_catcher [33_361, 33_362]
  @drift_catcher_treasure 33_364
  @exit_portal 40_770
  @bosses @blade_wind ++ @aethros ++ Map.values(@stormtalon)

  # Spell4 (derived): Stormtalon's Lightning Strike damage proxy; Aethros's Twister proxy.
  @stormtalon_lightning_strike 39_596
  @twister_hit 39_648

  # WorldLocation2 (derived): the arena, Stormtalon's perch, the unassigned anchor past the arena.
  @arena {54.27, -11.57, 257.23}
  @exit_position {81.83, -10.61, 305.7}
  @swift_sweeper_ms 15_000
  @timer_bonus_ms 40 * 60_000
  @instance_portal 14

  @doc "Public event 145."
  def public_event, do: @event

  @doc "Where Stormtalon is summoned (the arena volume's centre, WorldLocation2 12736)."
  def arena, do: @arena

  @impl true
  def on_load(ctx) do
    miniboss = pick_miniboss(ctx)
    {other, other_treasure} = if miniboss == :breeze_binder, do: {@drift_catcher, [@drift_catcher_treasure]}, else: {@breeze_binder, []}

    Logger.info("[Dungeon] Stormtalon's Lair #{inspect(Context.zone(ctx))} (#{difficulty(ctx)}): miniboss #{miniboss}", zone_id: @world)

    actions =
      [{:public_event, :start, @event}] ++
        for(id <- other ++ other_treasure, do: {:despawn, {:creature_id, id}}) ++
        doors()

    {actions,
     %{
       started_at: now(ctx),
       miniboss: miniboss,
       checkpoint: nil,
       approach: :invoker,
       summoned: false,
       aethros_dead: false,
       complete: false,
       deaths: 0,
       gusts_at: nil,
       failed: MapSet.new()
     }}
  end

  @doc "The last Holo-Crypt reached in this run of event 145, shared across wipes and replacements."
  def checkpoint(%{checkpoint: point}), do: point
  def checkpoint(_), do: nil

  # Reloaded (2015-09-28, lines 1287-1293): before the Invoker and Stormtalon, and
  # between the Invoker and Aethros on engagement. The two approach regions are
  # estimates. Always land on the checked WorldLocation2 anchors (50172, 50145).
  defp unlock(%{approach: :invoker} = s) do
    at = point({-47.25, -8.71, 143.59}, {87.1 * :math.pi() / 180, 0.0, 0.0}, "the Conduit entrance")
    %{s | approach: nil, checkpoint: at}
  end

  defp unlock(%{approach: :stormtalon} = s) do
    at = point({114.21, -17.13, 321.24}, {0.0, 0.0, 0.0}, "the ramp to Stormtalon")
    %{s | approach: nil, checkpoint: at}
  end

  @impl true
  def update(_elapsed, %{state: %{approach: approach, complete: false, summoned: false} = s} = ctx)
      when approach in [:invoker, :stormtalon] do
    if not Context.players_in_combat?(ctx) and Enum.any?(Context.players(ctx), &on_approach?(&1, approach, ctx)) do
      {[], unlock(s)}
    else
      :ok
    end
  end

  def update(_elapsed, _ctx), do: :ok

  defp on_approach?(p, approach, ctx) do
    p.alive? and not p.arriving? and approaching?(approach, p.position) and
      BezgelorWorld.Zone.FallDamage.footing(ctx.z, p.guid) == :ground
  end

  # East of the Channelers (WL12819/12820), then the head of the ramp
  # (door 36079, WL50145), well outside the 25 m summoning volume.
  defp approaching?(:invoker, {x, y, z}),
    do: x >= -56 and x <= -40 and y >= -14 and y <= -6 and z >= 97 and z <= 145

  defp approaching?(:stormtalon, {x, y, z}),
    do: x >= 91 and x <= 120 and y >= -20 and y <= -8 and z >= 293 and z <= 328

  defp point(position, rotation, label),
    do: {:ok, %{world_id: @world, position: position, rotation: rotation}, label}

  # A test or the portal may choose (`args: %{miniboss: :drift_catcher}`); otherwise random.
  defp pick_miniboss(ctx) do
    case Context.args(ctx) do
      %{miniboss: m} when m in [:breeze_binder, :drift_catcher] -> m
      _ -> Enum.random([:breeze_binder, :drift_catcher])
    end
  end

  # The doors (the research JSON's `doors`): closed until their boss dies; Aethros's entrance stands open
  # until he is pulled. Each Stone Wall has no model: it is bound to one of the four boss walls the client
  # draws itself (`active_prop_id`), which stays shut unless a bound door unit says open.
  # 36079's wall (prop 5507) stands at the top of the ramp from Aethros, between it and Stormtalon's arena,
  # whose volume summons him: it stands open, or nobody could walk in (derived from the layout's floor).
  @open_on_load [40_735, 36_079]

  defp doors do
    for d <- BezgelorData.Instances.for_world(@world)["doors"] || [], [x, y, z] = d["position"] do
      {:spawn, d["creature_id"], {x / 1, y / 1, z / 1},
       %{door: true, tag: {:door, d["creature_id"]}, yaw: (d["yaw"] || 0) * :math.pi() / 180, active_prop_id: d["active_prop_id"]}}
    end
    |> Enum.flat_map(fn {:spawn, id, _, _} = spawn ->
      if id in @open_on_load, do: [spawn, {:door, {:spawned, {:door, id}}, :open}], else: [spawn]
    end)
  end

  # -- signals from the encounters ---------------------------------------------------

  @impl true
  def on_signal(:arena_entered, _player, ctx) do
    s = state(ctx)

    cond do
      s.summoned or not s.aethros_dead ->
        :ok

      true ->
        id = @stormtalon[difficulty(ctx)] || @stormtalon["normal"]
        s = if s.approach == :stormtalon, do: unlock(s), else: s
        Logger.info("[Dungeon] Stormtalon summoned", zone_id: @world)

        {ensure(ctx, @obj_arena) ++
           [
             {:public_event, :activate, @event, @obj_stormtalon},
             {:spawn, id, @arena, %{tag: :stormtalon, yaw: 210.0 * :math.pi() / 180}}
           ], %{s | summoned: true}}
    end
  end

  # Aethros engaged / reset: his entrance door.
  def on_signal(:aethros_engaged, _data, ctx) do
    close = {:door, {:spawned, {:door, 40_735}}, :close}
    s = state(ctx)

    if s.approach == :aethros do
      # WL20741 (floor beside construction platform WL20740, objectives 558/4867).
      # Its use as the wake point is inferred; the platform itself is above the floor.
      crypt = point({-300.98, 10.53, 244.38}, {-41.4 * :math.pi() / 180, 0.0, 0.0}, "the Invoker's Holo-Crypt")
      {[close], %{s | checkpoint: crypt}}
    else
      [close]
    end
  end

  def on_signal(:aethros_reset, _data, ctx) do
    open = {:door, {:spawned, {:door, 40_735}}, :open}

    if difficulty(ctx) == "normal" do
      {[open, {:cancel_timer, :swift_sweeper}], %{state(ctx) | gusts_at: nil}}
    else
      [open]
    end
  end

  # Gusts of Aethros: Swift Sweeper (2487 is the wave's own 15 s objective; 2381 the challenge).
  def on_signal(:gusts_spawned, _data, ctx) do
    {[{:public_event, :activate, @event, @obj_swift_sweeper_wave}, {:timer, :swift_sweeper, @swift_sweeper_ms}],
     %{state(ctx) | gusts_at: now(ctx)}}
  end

  def on_signal(:gusts_cleared, _data, ctx) do
    s = state(ctx)

    cond do
      is_nil(s.gusts_at) ->
        {[], s}

      now(ctx) - s.gusts_at <= @swift_sweeper_ms ->
        {[
           {:cancel_timer, :swift_sweeper},
           {:public_event, :advance, @event, @obj_swift_sweeper_wave, 1}
         ], %{s | gusts_at: nil}}

      difficulty(ctx) == "normal" ->
        swift_failure(ctx)

      true ->
        {[], %{s | gusts_at: nil}}
    end
  end

  # Blade-Wind's phase-2 Lightning Strike hit no Channeler.
  def on_signal(:strike_missed, _data, ctx), do: fail(ctx, @obj_stormchaser, "Stormchaser: a Lightning Strike missed the Channelers")

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer(:swift_sweeper, _data, ctx) do
    # A clear on the deadline counts even when the timer message arrives first.
    started = state(ctx).gusts_at

    cond do
      difficulty(ctx) != "normal" ->
        swift_failure(ctx)

      is_nil(started) ->
        :ok

      now(ctx) <= started + @swift_sweeper_ms ->
        [{:timer, :swift_sweeper, started + @swift_sweeper_ms + 1 - now(ctx)}]

      true ->
        swift_failure(ctx)
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp swift_failure(ctx) do
    {actions, s} = fail(ctx, @obj_swift_sweeper, "Swift Sweeper: Gusts of Aethros alive for 15 s")
    {actions, %{s | gusts_at: nil}}
  end

  # -- deaths ------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    s = state(ctx)
    Logger.info("[Dungeon] #{player.name} died (#{s.deaths + 1} deaths this run)", zone_id: @world)
    {actions, s} = fail(%{ctx | state: %{s | deaths: s.deaths + 1}}, @obj_deathless, "Deathless: #{player.name} died")
    {actions, s}
  end

  def on_unit_death(%{type: :creature, creature_id: id}, _killer, ctx) do
    s = state(ctx)

    cond do
      id in @blade_wind ->
        objective = if s.miniboss == :breeze_binder, do: @obj_breeze_binder, else: @obj_drift_catcher
        actions = ensure(ctx, @obj_blade_wind) ++ [{:door, {:spawned, {:door, 35_180}}, :open}, {:public_event, :activate, @event, objective}]
        {actions, if(s.aethros_dead, do: s, else: %{s | approach: :aethros})}

      id in @aethros ->
        # Out-of-order credit still opens the door, but cannot skip the Invoker's gate.
        approach = if s.approach == :aethros, do: :stormtalon
        {ensure(ctx, @obj_aethros) ++ [{:door, {:spawned, {:door, 36_078}}, :open}, {:door, {:spawned, {:door, 40_735}}, :open}],
         %{s | aethros_dead: true, approach: approach}}

      id in Map.values(@stormtalon) ->
        finish(ctx)

      id in @breeze_binder ->
        [{:public_event, :activate, @event, @obj_data_altar}]

      id in @drift_catcher ->
        :ok

      true ->
        if trash?(id), do: [{:public_event, :advance, @event, @obj_kill_enemies, 1}], else: :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The lair's trash: the research's trash packs (spawns with a `pack`), both difficulties.
  @doc "Creature2 ids of the trash packs (the research JSON's spawns with a `pack`)."
  def trash_ids do
    for %{"pack" => _, "creature_id" => ids} <- BezgelorData.Instances.for_world(@world)["spawns"] || [],
        id <- if(is_map(ids), do: Map.values(ids), else: [ids]),
        into: MapSet.new(),
        do: id
  end

  defp trash?(creature_id), do: creature_id not in @bosses and MapSet.member?(trash_ids(), creature_id)

  # -- challenges from creature spells -----------------------------------------------

  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] -> :ok
      spell4_id == @stormtalon_lightning_strike -> fail(ctx, @obj_lightning_reflexes, "Lightning Reflexes: Lightning Strike hit")
      spell4_id == @twister_hit -> fail(ctx, @obj_tornado_chasing, "Tornado Chasing: caught by a tornado")
      true -> :ok
    end
  end

  # A main objective done, whatever the order the group took (the event's
  # sequence opens each boss after the previous one; a group that skipped
  # ahead still gets each kill): activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  defp fail(ctx, objective, why) do
    s = state(ctx)

    if MapSet.member?(s.failed, objective) or s.complete do
      {[], s}
    else
      Logger.info("[Dungeon] challenge lost: #{why}", zone_id: @world)
      Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Stormtalon's Lair", mechanic: "challenge #{objective}", outcome: "failed"})
      {[{:public_event, :fail, @event, objective}], %{s | failed: MapSet.put(s.failed, objective)}}
    end
  end

  # -- the end -----------------------------------------------------------------------

  defp finish(ctx) do
    s = state(ctx)
    elapsed = now(ctx) - s.started_at
    in_time? = elapsed <= @timer_bonus_ms
    Logger.info("[Dungeon] Stormtalon's Lair cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{s.deaths} deaths)", zone_id: @world)

    actions =
      ensure(ctx, @obj_stormtalon) ++
        if(in_time?, do: [{:public_event, :advance, @event, @obj_timer_bonus, 1}], else: []) ++
        [
          {:public_event, :complete, @event, :success},
          {:door, {:spawned, {:door, 36_079}}, :open},
          {:spawn, @exit_portal, @exit_position, %{entity_type: @instance_portal, tag: :exit, yaw: 54.0 * :math.pi() / 180}}
        ]

    {actions, %{s | complete: true}}
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    elapsed_s = div(now(ctx) - s.started_at, 1000)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new([@obj_deathless, @obj_tornado_chasing, @obj_stormchaser, @obj_swift_sweeper, @obj_lightning_reflexes]), s.failed) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: @world,
        difficulty: difficulty(ctx),
        duration_s: elapsed_s,
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] event 145 finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: @world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp difficulty(ctx), do: BezgelorWorld.Script.Encounter.difficulty(ctx)
end
