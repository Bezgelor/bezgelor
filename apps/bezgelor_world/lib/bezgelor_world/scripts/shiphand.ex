defmodule BezgelorWorld.Scripts.Shiphand do
  @moduledoc """
  What the shiphand missions have in common: the 1 to 5 player instanced missions the group finder runs (the final client
  calls them expeditions): They Came from Fragment Zero!, Infestation, Rage Logic, Space Madness, Deep Space Exploration and
  The Gauntlet. (Evil from the Ether and Outpost M-13 are the older scripts of the same shape.)

  NexusForever's script for each is an `EventBaseContentMapScript` with one line: create the map's public event on load, put
  every player on its team, finish the match when the event finishes. All the gameplay is in the event's objectives (client
  data) and the creatures of its phases. So here a shiphand is

    * its **event definition** (`public_event_expeditions.json`): the order of the objectives, which creature completes which,
      which phase begins when (`BezgelorWorld.PublicEvent`);
    * its **instance document** (`instances/<slug>.json`): the creatures of each phase, the bosses' encounter scripts, the
      entrance, and a `shiphand` block for what else the mission does (below);
    * a **map script** (`use BezgelorWorld.Scripts.Shiphand, world: ..., event: ..., name: ...`) and an **event script**
      (`use BezgelorWorld.Scripts.Shiphand.Phases, world: ..., event: ...`): two lines each. They start the event on load, report its
      end to the group finder, count the group's deaths, emit `instance.completed` per player, bring a phase's creatures in, and do
      what the `shiphand` block says. No objective, creature, spell or place is named in the code: they are all in the data
      (GitHub #242).

  ## The `shiphand` block (written by `tools/research/shiphand_*.py`; every entry has a provenance and a basis)

    * `start_event` - the event started on load when it is not the mission's own (Rage Logic's vehicle choice, 213);
    * `events` - `%{"213" => %{"on_success" => %{"start" => 214, "teleport" => 24756}}}`: what the end of an event before the
      mission's own does;
    * `teleports` - `%{"2" => wl}`: the group is taken to a WorldLocation2 when a phase begins; a player who enters the map at a
      place the group has left by one (after a death, `/c stuck` or a late join) is taken after them ("Left behind");
    * `phase_auras` - `%{"2" => [spell]}`: every player gets these auras when a phase begins;
    * `phase_traps` - `%{"2" => [%{creature, spell, linger_ms, lift}]}`: when a phase begins a unit of `creature` appears at every live
      player (raised `lift` metres, as its model reaches below its origin) and casts `spell` at them, and goes after `linger_ms` (Fragment Zero's Skeech ambush: a Bone Trap roots each player;
      the root is a crowd control, which a player's cast on themselves does not land, `Spell.AuraEffects`);
    * `phase_engages` - `%{"3" => %{"at" => wl, "range" => m}}`: a phase's creatures go for the nearest player within `range` of the
      place as the phase begins, whatever the player's level (`Script.Actions` `:engage`: not a stealthed one); one who is further
      away is left to their ordinary notice (The Gauntlet's Handler and his pets);
    * `phase_activates` - `%{"4" => [%{event, objective}]}`: objectives a phase activates (an optional objective that is not one of the
      event's `bonus` ones from the start: Fragment Zero's Cargo Crates come when the first wing is done);
    * `objective_activates` - `[%{on: %{event, objective, status}, activate: [%{event, objective}]}]`: objectives another
      objective's status activates (Fragment Zero's wings' optional objectives show once the group is inside the wing);
    * `join_auras` - `[spell]`: a player who joins gets them (Fragment Zero's space helmet);
    * `death_spawns` - `[%{creatures, spawn, aggro}]`: what comes out of a creature that dies (the Xenobite eggs' hatchlings);
    * `activate_spawns` - `[%{creatures, spawn, count, radius, aggro}]`: what comes out of a unit a player uses, once per unit:
      `count` creatures (`spawn` is one id or a list, cycled) in a ring of `radius` round it (Infestation's vents, closed);
    * `waves` - `[%{id, creatures, sites, pack, every_ms, cap, start, stop, aggro, difficulty}]`: a pack of creatures appears at a
      site every `every_ms` while fewer than `cap` stand, from `start` (`"load"`, or an objective status) until `stop` (an objective
      status, or a list of them: the first ends it) (the Skeech hordes); with a `difficulty` (`"normal"` or `"veteran"`) only there;
    * `holdouts` - `[%{id, start, site, radius, gap_ms, aggro, advance, waves | variants}]`: waves one after the other (the next comes in
      `gap_ms` after the one before is dead; `waves` is a list of waves, each a list of `%{creature, count}`; `variants` is a list of such
      lists, one of which is drawn when the holdout begins); each wave cleared advances `advance`'s objective (Space Madness's
      lab waves and air scrubbers);
    * `auras` - `[%{id, points, range, spell, every_ms, start, stop}]`: every `every_ms` a player who has come within `range` of a point
      gets the spell and one who has left loses it, from `start` until `stop`, when it comes off everybody (Infestation's open
      vents: Bio Contamination, which lasts until removed);
    * `escort` - a creature that runs along a path, waits for the group and is met by waves on the way (Captain Hugo);
    * `guide` - the same walk for a creature the phase already spawned (`adopt`), which stays where it ends (Fragment Zero's
      friendly Skeech leads the group to the ambush, the objective that starts the ambush counts the group there);
    * `projections` - `[%{creature, at, yaw, start, stop}]`: a unit that stands at a WorldLocation2 from `start` until `stop`
      (Fragment Zero's Life-Overseer projections, which the group follows from the ambush to each wing); one of each at a
      time, and none is left when the event ends;
    * `rings` - the same for an objective's ring (`%{creature, at, start, stop, lift, entity_type}`): the blue circle the client
      shows at a trigger-volume objective while the objective is active (the ring's Creature2 visibility prerequisite), raised
      `lift` metres, as its model reaches below its origin (Fragment Zero's "Objective Ring - Shiphand Level 6" units); `floor`, when
      given, is the ground's height measured in game, used instead of the anchor's;
    * `exit` - `%{creature, at, yaw, start, ship, switch}`: the way out (`exit_ship/1`), and the `ship` (`%{creature, at, yaw}`) that
      waits for the group beside it from the start (Fragment Zero's smuggler fighter and its ladder);
    * `beams` - `%{creature, spell, repeat_ms, radius, speed, step, points, sources, projector, start, stop}`: from `start` until `stop`
      a unit of `creature` stands at each of `points` and holds `spell` on itself (one cast held on, its last execution again
      every `repeat_ms`), and wanders slowly and at random (`speed` m/s): with `tracks` (one list of ground points per
      point) from one point of its track to another at least `step` m away, else in legs of up to `step` m within `radius` m
      of its point; `sources` (`[%{creature, at, yaw}]`) are units that only stand where the beams come from; `projector`
      (`%{creature, height}`) is a unit that floats `height` m above each beam and follows it, from which the client draws
      the laser itself (its Creature2ActionSet) (Fragment Zero's defence lasers, which the three panels of objective 4635
      switch off).

  ## Left behind

  A mission with `teleports` (or an event whose success moves the group) has places with no way between them but those moves, and
  each happens once: nothing leads on from a place the group has left, and a step that gathers the group waits for every member.
  So a player who is left behind is taken to the last of the places (`behind/4`):

    * one who was with the group for fewer moves than there have been (`seen` in the script's state) and does not stand at the
      last place: they were offline, or dead, when the group moved (a dead player is not teleported);
    * any other, when they stand further than `@behind_m` from the last place and nearer to the mission's start or to an earlier
      place: a late join, a death (the Holo-Crypt is the start) or `/c stuck`. Within `@behind_m` they can walk
      (Deep Space Exploration ends where it began).

  This is looked at `@catch_up_ms` after a player enters the map (`joined/3`) or dies (`died/4`), and again while they are dead. While
  anyone is in combat they wait, so that nobody is put down in the middle of a fight, but no longer than `@combat_wait_ms`.

  Logging `[Shiphand]`; telemetry `[:bezgelor, :shiphand, :started | :finished | :wave | :escort]`; event stream `instance.completed`.
  """

  require Logger

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Expedition

  @holdout_tick_ms 2_000
  # "Left behind": the distance and the wait of the Protogames Academy's late arrivals; how near to the group's last place a
  # player has arrived there; and the longest a player waits for a fight to end.
  @behind_m 300.0
  @catch_up_ms 2_000
  @arrived_m 25.0
  @combat_wait_ms 300_000

  defmacro __using__(opts) do
    world = Keyword.fetch!(opts, :world)
    event = Keyword.fetch!(opts, :event)
    name = Keyword.fetch!(opts, :name)

    quote do
      use BezgelorWorld.Script, map: unquote(world)

      alias BezgelorWorld.Scripts.Shiphand

      @shiphand_world unquote(world)
      @shiphand_event unquote(event)
      @shiphand_name unquote(name)

      @doc "The mission's public event."
      def public_event, do: @shiphand_event

      @impl true
      def on_load(ctx), do: Shiphand.load(ctx, @shiphand_world, @shiphand_event, @shiphand_name)

      @impl true
      def on_add_to_map(entity, ctx), do: Shiphand.joined(ctx, @shiphand_world, entity)

      @impl true
      def on_public_event_finish(event, result, ctx),
        do:
          Shiphand.event_finished(
            ctx,
            @shiphand_world,
            @shiphand_event,
            @shiphand_name,
            event,
            result
          )

      @impl true
      def on_public_event_objective(event, objective, status, count, ctx),
        do: Shiphand.objective(ctx, @shiphand_world, event, objective, status, count)

      @impl true
      def on_unit_death(unit, killer, ctx), do: Shiphand.died(ctx, @shiphand_world, unit, killer)

      @impl true
      def on_timer(name, data, ctx), do: Shiphand.timer(ctx, @shiphand_world, name, data)

      @impl true
      def on_activate(player, unit, kind, ctx),
        do: Shiphand.activated(ctx, @shiphand_world, player, unit, kind)

      defoverridable on_load: 1,
                     on_add_to_map: 2,
                     on_public_event_finish: 3,
                     on_public_event_objective: 5,
                     on_unit_death: 3,
                     on_timer: 3,
                     on_activate: 4
    end
  end

  @doc "The `shiphand` block of a world's instance document (empty when there is none)."
  @spec config(non_neg_integer()) :: map()
  def config(world), do: (Instances.for_world(world) || %{})["shiphand"] || %{}

  # -- the map script -------------------------------------------------------------------

  @doc "On load: start the mission's public event (or the block's `start_event`), and the waves that begin with the instance."
  def load(ctx, world, event, name) do
    cfg = config(world)
    start = cfg["start_event"] || event
    instance = Context.instance(ctx)

    Logger.info("[Shiphand] #{name} started (#{inspect(instance && instance.owner)})",
      zone_id: world
    )

    :telemetry.execute([:bezgelor, :shiphand, :started], %{count: 1}, %{
      world_id: world,
      event_id: start,
      name: name
    })

    waves =
      for w <- waves(ctx, cfg),
          into: %{},
          do: {w["id"], %{running: w["start"] in [nil, "load"], n: 0}}

    timers =
      for w <- waves(ctx, cfg),
          w["start"] in [nil, "load"],
          do: {:timer, {:wave, w["id"]}, w["every_ms"]}

    auras =
      for a <- cfg["auras"] || [],
          into: %{},
          do: {a["id"], %{running: a["start"] in [nil, "load"]}}

    aura_timers =
      for a <- cfg["auras"] || [],
          a["start"] in [nil, "load"],
          do: {:timer, {:aura, a["id"]}, a["every_ms"]}

    holdout_timers =
      for h <- cfg["holdouts"] || [],
          h["start"] in [nil, "load"],
          do: {:timer, {:holdout, h["id"]}, @holdout_tick_ms}

    {[{:public_event, :start, start}] ++
       waiting_ship(world) ++ timers ++ aura_timers ++ holdout_timers,
     %{
       started_at: Context.now(ctx),
       event: event,
       deaths: 0,
       waves: waves,
       auras: auras,
       holdouts: %{},
       escort: nil,
       guide: nil
     }}
  end

  @doc "A player joined the map: the block's `join_auras`, and the way to the group when it has moved on (\"Left behind\")."
  def joined(ctx, world, %{type: :player, guid: guid} = player) do
    s = forget_wait(Context.state(ctx) || %{}, guid)
    auras = for spell <- config(world)["join_auras"] || [], do: {:apply_aura, guid, spell}

    if behind(ctx, world, guid, player[:position]),
      do: {auras ++ [catch_up_timer(guid)], seen(s, guid, seen_moves(s, guid) || 0)},
      else: {auras, seen(s, guid, length(moves_so_far(ctx, world)))}
  end

  def joined(_ctx, _world, _entity), do: :ok

  defp catch_up_timer(guid), do: {:timer, {:catch_up, guid}, @catch_up_ms}

  # How many of the group's moves the player was with it for (nil: never seen).
  defp seen_moves(s, guid), do: Map.get(s[:seen] || %{}, guid)
  defp seen(s, guid, n), do: Map.put(s, :seen, Map.put(s[:seen] || %{}, guid, n))

  defp forget_wait(s, guid), do: Map.put(s, :waits, Map.delete(s[:waits] || %{}, guid))

  # The WorldLocation2 to take player `guid` at `at` to, or nil for one who is where the group is.
  defp behind(ctx, world, guid, {_, _, _} = at) do
    with [_ | _] = moves <- moves_so_far(ctx, world),
         last = List.last(moves),
         away when away > @arrived_m <- Context.distance(at, position(last)) do
      seen = seen_moves(Context.state(ctx) || %{}, guid)

      cond do
        is_integer(seen) and seen < length(moves) -> last
        away > @behind_m and left?(world, moves, at, away) -> last
        true -> nil
      end
    else
      _ -> nil
    end
  end

  defp behind(_ctx, _world, _guid, _at), do: nil

  # Is the mission's start, or a place before the last, nearer than the last one (`away`)?
  defp left?(world, moves, at, away) do
    [start(world) | moves |> Enum.drop(-1) |> Enum.map(&position/1)]
    |> Enum.reject(&is_nil/1)
    |> Enum.any?(&(Context.distance(at, &1) < away))
  end

  # The WorldLocation2s the group was taken to so far, in order: by the end of an event before the mission's own, then by
  # the phases that have begun.
  defp moves_so_far(ctx, world) do
    cfg = config(world)

    case Context.public_event_phase(ctx, (Context.state(ctx) || %{})[:event]) do
      nil ->
        []

      phase ->
        before =
          for {_event, %{"on_success" => %{"teleport" => at}}} <- cfg["events"] || %{}, do: at

        begun =
          for {key, at} <- cfg["teleports"] || %{},
              n = String.to_integer(key),
              n <= phase,
              do: {n, at}

        before ++ (begun |> Enum.sort() |> Enum.map(&elem(&1, 1)))
    end
  end

  # Does the mission move its group at all?
  defp moves?(world) do
    cfg = config(world)

    map_size(cfg["teleports"] || %{}) > 0 or
      Enum.any?(cfg["events"] || %{}, fn {_event, e} -> get_in(e, ["on_success", "teleport"]) end)
  end

  defp start(world) do
    case Instances.start(Instances.for_world(world)) do
      %{position: position} -> position
      _ -> nil
    end
  end

  @doc """
  An event ended. The mission's own event: the group finder is told and `instance.completed` goes out for each player. Another event
  of the block's `events` (Rage Logic's vehicle choice): what its success starts and where it takes the group.
  """
  def event_finished(ctx, world, main, name, main, result),
    do: finish(ctx, world, main, name, result)

  def event_finished(_ctx, world, _main, _name, event, result) do
    case get_in(config(world), ["events", to_string(event), "on_success"]) do
      %{} = next when result == :success ->
        ((next["start"] && [{:public_event, :start, next["start"]}]) || []) ++
          ((next["teleport"] && [{:teleport, :players, {:world_location, next["teleport"]}}]) ||
             [])

      _ ->
        :ok
    end
  end

  @doc "Something died: a player (counted), or a creature that leaves another (the block's `death_spawns`)."
  def died(ctx, world, %{type: :player, guid: guid}, _killer) do
    s = Context.state(ctx) || %{}
    # (the group may move on while they are dead: "Left behind")
    look = if moves?(world), do: [catch_up_timer(guid)], else: []
    {look, Map.put(s, :deaths, (s[:deaths] || 0) + 1)}
  end

  def died(ctx, world, %{creature_id: _id} = unit, _killer) do
    case death_spawns(ctx, world, config(world), unit) do
      [] -> :ok
      actions -> actions
    end
  end

  def died(_ctx, _world, _unit, _killer), do: :ok

  defp death_spawns(ctx, world, cfg, %{creature_id: id, position: position})
       when not is_nil(position) do
    for d <- cfg["death_spawns"] || [], id in (d["creatures"] || []) do
      {:spawn, creature(d["spawn"], difficulty(ctx)), position,
       spawn_opts(ctx, world, d, :death_spawn)}
    end
  end

  defp death_spawns(_ctx, _world, _cfg, _unit), do: []

  @doc """
  A player used a unit (its activate spell succeeded on it): the block's `activate_spawns` for its creature come out round it, once
  per unit (`state.activated` keeps the units already used).
  """
  def activated(
        ctx,
        world,
        _player,
        %{guid: guid, creature_id: id, position: {_, _, _} = at},
        kind
      )
      when kind in [:activate, :plain, :interact] do
    s = Context.state(ctx) || %{}
    used = s[:activated] || MapSet.new()
    entries = for a <- config(world)["activate_spawns"] || [], id in (a["creatures"] || []), do: a

    if entries == [] or MapSet.member?(used, guid) do
      :ok
    else
      difficulty = difficulty(ctx)

      spawns =
        for a <- entries,
            kinds = Enum.take(Stream.cycle(List.wrap(a["spawn"])), a["count"] || 1),
            {c, p} <- Enum.zip(kinds, ring(at, a["radius"] || 3.0, length(kinds))),
            do: {:spawn, creature(c, difficulty), p, spawn_opts(ctx, world, a, :activate_spawn)}

      {spawns, Map.put(s, :activated, MapSet.put(used, guid))}
    end
  end

  def activated(_ctx, _world, _player, _unit, _kind), do: :ok

  @doc "An objective of an event changed: the block's waves start and stop, its escort starts."
  def objective(ctx, world, event, objective, status, _count) do
    cfg = config(world)
    s = Context.state(ctx) || %{}

    {actions, waves} =
      Enum.reduce(waves(ctx, cfg), {[], s[:waves] || %{}}, fn w, {acc, waves} ->
        state = Map.get(waves, w["id"], %{running: false, n: 0})

        cond do
          trigger?(w["start"], event, objective, status) and not state.running ->
            {acc ++ [{:timer, {:wave, w["id"]}, w["every_ms"]}],
             Map.put(waves, w["id"], %{state | running: true})}

          trigger?(w["stop"], event, objective, status) and state.running ->
            {acc ++ [{:cancel_timer, {:wave, w["id"]}}],
             Map.put(waves, w["id"], %{state | running: false})}

          true ->
            {acc, waves}
        end
      end)

    {aura_actions, auras} =
      Enum.reduce(cfg["auras"] || [], {[], s[:auras] || %{}}, fn a, {acc, auras} ->
        state = Map.get(auras, a["id"], %{running: false})

        cond do
          trigger?(a["start"], event, objective, status) and not state.running ->
            {acc ++ [{:timer, {:aura, a["id"]}, a["every_ms"]}],
             Map.put(auras, a["id"], %{running: true})}

          trigger?(a["stop"], event, objective, status) and state.running ->
            # (the spell lasts until removed: it comes off whoever still has it)
            off = for guid <- Map.get(state, :inside, []), do: {:remove_aura, guid, a["spell"]}

            {acc ++ [{:cancel_timer, {:aura, a["id"]}}] ++ off,
             Map.put(auras, a["id"], %{running: false})}

          true ->
            {acc, auras}
        end
      end)

    {holdout_actions, holdouts} =
      Enum.reduce(cfg["holdouts"] || [], {[], s[:holdouts] || %{}}, fn h, {acc, holdouts} ->
        if trigger?(h["start"], event, objective, status) and not Map.has_key?(holdouts, h["id"]) do
          variants = h["variants"] || [h["waves"]]

          {acc ++ [{:timer, {:holdout, h["id"]}, @holdout_tick_ms}],
           Map.put(holdouts, h["id"], %{
             wave: 0,
             variant: Enum.random(variants),
             next_at: 0,
             running: true
           })}
        else
          {acc, holdouts}
        end
      end)

    {escort_actions, escort} =
      escort_trigger(ctx, world, :escort, cfg["escort"], event, objective, status, s[:escort])

    {guide_actions, guide} =
      escort_trigger(ctx, world, :guide, cfg["guide"], event, objective, status, s[:guide])

    {projection_actions, standing} =
      projections(ctx, world, standing_units(cfg), event, objective, status, s[:projections])

    {beam_actions, beams} = beams(ctx, world, cfg["beams"], event, objective, status, s[:beams])

    activate_actions =
      for a <- cfg["objective_activates"] || [],
          trigger?(a["on"], event, objective, status),
          o <- a["activate"] || [],
          do: {:public_event, :activate, o["event"], o["objective"]}

    result =
      actions ++
        aura_actions ++
        holdout_actions ++ escort_actions ++ guide_actions ++ projection_actions ++ beam_actions ++ activate_actions

    if result == [] and waves == s[:waves] and escort == s[:escort] and guide == s[:guide],
      do: :ok,
      else:
        {result,
         Map.merge(s, %{
           waves: waves,
           auras: auras,
           holdouts: holdouts,
           escort: escort,
           guide: guide,
           projections: standing,
           beams: beams
         })}
  end

  # A projection stands at its place from its `start` until its `stop` (Fragment Zero's Life-Overseer projections, which the
  # group follows from the ambush to each wing: the client shows each while its visibility prerequisite holds). It is put up
  # once: an objective reports `active` again on every count it makes (each of the ambush's eight kills), and each report
  # used to put up another copy on the same spot (retest A27, 1.1.4: "5 copies on top of each other"). `standing`: the
  # creature ids of the projections up now.
  defp projections(ctx, world, list, event, objective, status, standing) do
    Enum.reduce(list || [], {[], standing || MapSet.new()}, fn p, {acc, standing} ->
      id = p["creature"]
      tag = {:projection, id}

      cond do
        trigger?(p["start"], event, objective, status) and not MapSet.member?(standing, id) ->
          {x, y, z} = position(p["at"])

          spawn =
            {:spawn, creature(id, difficulty(ctx)), {x, (p["floor"] || y) + (p["lift"] || 0.0), z},
             %{tag: tag, aggro: false, yaw: (p["yaw"] || 0.0) / 1}
             |> then(&if(p["faction"], do: Map.put(&1, :faction, p["faction"]), else: &1))
             |> then(&if(p["entity_type"], do: Map.put(&1, :entity_type, p["entity_type"]), else: &1))
             |> then(&if(l = level(world, ctx), do: Map.put(&1, :level, l), else: &1))}

          {acc ++ [spawn], MapSet.put(standing, id)}

        trigger?(p["stop"], event, objective, status) ->
          {acc ++ [{:despawn, {:spawned, tag}}], MapSet.delete(standing, id)}

        true ->
          {acc, standing}
      end
    end)
  end

  # The event is over (done, failed or reset): no projection or ring is left standing.
  defp projections_down(world) do
    for p <- standing_units(config(world)),
        do: {:despawn, {:spawned, {:projection, p["creature"]}}}
  end

  # -- beams ----------------------------------------------------------------------------

  # The defence beams (`beams`): from their `start` a unit at each point holds the beam spell on itself and wanders about the
  # point; at their `stop` they all go. `running`: whether they are up.
  defp beams(_ctx, _world, nil, _event, _objective, _status, state), do: {[], state}

  defp beams(ctx, world, b, event, objective, status, state) do
    running = match?(%{running: true}, state)

    cond do
      trigger?(b["start"], event, objective, status) and not running ->
        level = level(world, ctx)
        opts = fn tag, yaw -> %{tag: tag, aggro: false, yaw: yaw / 1} |> then(&if(level, do: Map.put(&1, :level, level), else: &1)) end

        sources =
          for {src, k} <- Enum.with_index(b["sources"] || []),
              do: {:spawn, src["creature"], position(src["at"]), opts.({:beam_source, k}, src["yaw"] || 0.0)}

        flags = %{passive: true, stationary: true, untargetable: true, invulnerable: true}

        movers =
          for {point, i} <- Enum.with_index(b["points"] || []), tag = {:beam, i}, action <- [
                {:spawn, b["creature"], position(point), opts.(tag, 0.0)},
                {:set_flags, {:spawned, tag}, flags},
                {:cast, {:spawned, tag}, b["spell"], :self, [repeat_ms: b["repeat_ms"] || 250]},
                {:timer, {:beam, i}, 1_000 + 250 * i}
              ],
              do: action

        # The projector above each beam: the client draws the laser from it (its Creature2ActionSet), the server sends nothing.
        projectors =
          case b["projector"] do
            %{"creature" => cid} = pr ->
              for {point, i} <- Enum.with_index(b["points"] || []), tag = {:beam_projector, i}, action <- [
                    {:spawn, cid, above(position(point), pr), opts.(tag, 0.0)},
                    {:set_flags, {:spawned, tag}, flags}
                  ],
                  do: action

            _ ->
              []
          end

        {sources ++ movers ++ projectors, %{running: true}}

      trigger?(b["stop"], event, objective, status) and running ->
        {beams_down(world), %{running: false}}

      true ->
        {[], state}
    end
  end

  defp beams_down(world) do
    case config(world)["beams"] do
      %{} = b ->
        for(i <- 0..(length(b["points"] || []) - 1)//1,
            action <- [{:cancel_timer, {:beam, i}}, {:despawn, {:spawned, {:beam, i}}}, {:despawn, {:spawned, {:beam_projector, i}}}],
            do: action) ++
          for {_src, k} <- Enum.with_index(b["sources"] || []), do: {:despawn, {:spawned, {:beam_source, k}}}

      _ ->
        []
    end
  end

  # A beam's next leg: to a random point of its `track` when it has one, else a short way within `radius` of its point; the
  # next step comes when the leg is walked.
  defp beam_step(ctx, world, i) do
    s = Context.state(ctx) || %{}

    with %{running: true} <- s[:beams],
         %{} = b <- config(world)["beams"],
         point when is_list(point) <- Enum.at(b["points"] || [], i),
         [guid | _] <- Context.spawned(ctx, {:beam, i}),
         %{position: {x, y, z}} <- Context.creature(ctx, guid) do
      speed = (b["speed"] || 1.5) / 1

      {nx, hy, nz} =
        case Enum.at(b["tracks"] || [], i) do
          [_ | _] = track -> track_step(track, {x, z}, (b["step"] || 5.0) / 1)
          _ -> circle_step(point, b, {x, z})
        end

      walked = :math.sqrt((nx - x) * (nx - x) + (nz - z) * (nz - z))
      ms = max(round(walked / speed * 1000), 500)
      _ = y

      projector =
        case b["projector"] do
          %{} = pr -> [{:move_to, {:spawned, {:beam_projector, i}}, above({nx, hy, nz}, pr), speed}]
          _ -> []
        end

      {[{:move_to, {:spawned, {:beam, i}}, {nx, hy, nz}, speed}] ++ projector ++ [{:timer, {:beam, i}, ms}], s}
    else
      _ -> :ok
    end
  end

  # Within `radius` of the point: a short way in a random direction (a leg that would leave the circle aims at a random spot
  # inside it instead).
  defp circle_step(point, b, {x, z}) do
    {hx, hy, hz} = position(point)
    radius = (b["radius"] || 15.0) / 1
    step = (b["step"] || 5.0) / 1
    a = :rand.uniform() * 2 * :math.pi()
    d = step * (0.5 + :rand.uniform() / 2)
    {nx, nz} = {x + d * :math.cos(a), z + d * :math.sin(a)}

    if :math.sqrt((nx - hx) * (nx - hx) + (nz - hz) * (nz - hz)) <= radius do
      {nx, hy, nz}
    else
      a = :rand.uniform() * 2 * :math.pi()
      r = radius * 0.8 * :math.sqrt(:rand.uniform())
      {hx + r * :math.cos(a), hy, hz + r * :math.sin(a)}
    end
  end

  # Along its track (the ground points where the beam was seen): to a random one of them at least `step` m away, so the beam
  # roams the whole of the ground it covered in retail, at the height of that point.
  defp track_step(track, {x, z}, step) do
    points = Enum.map(track, &position/1)
    away = Enum.filter(points, fn {px, _, pz} -> :math.sqrt((px - x) * (px - x) + (pz - z) * (pz - z)) >= step end)
    Enum.random(if away == [], do: points, else: away)
  end

  defp above({x, y, z}, projector), do: {x, y + (projector["height"] || 18.0) / 1, z}

  # The projections and the objectives' rings: units that stand at a place from a start until a stop.
  defp standing_units(cfg), do: (cfg["projections"] || []) ++ (cfg["rings"] || [])

  defp trigger?(%{"event" => e, "objective" => o, "status" => st}, event, objective, status),
    do: e == event and o == objective and st == to_string(status)

  defp trigger?(any, event, objective, status) when is_list(any),
    do: Enum.any?(any, &trigger?(&1, event, objective, status))

  defp trigger?(_, _, _, _), do: false

  @doc "A timer: a wave is due, the escort looks round."
  def timer(ctx, world, {:wave, id}, _data), do: wave(ctx, world, id)
  def timer(ctx, world, {:aura, id}, _data), do: aura(ctx, world, id)
  def timer(ctx, world, {:holdout, id}, _data), do: holdout(ctx, world, id)
  def timer(ctx, world, {:beam, i}, _data), do: beam_step(ctx, world, i)

  def timer(ctx, world, :escort, _data),
    do: escort_tick(ctx, world, :escort, config(world)["escort"])

  def timer(ctx, world, :guide, _data),
    do: escort_tick(ctx, world, :guide, config(world)["guide"])

  # A player who may be left behind ("Left behind").
  def timer(ctx, world, {:catch_up, guid}, _data) do
    s = Context.state(ctx) || %{}

    case Context.player(ctx, guid) do
      nil ->
        :ok

      %{alive?: false} ->
        {[catch_up_timer(guid)], s}

      %{position: at} ->
        case behind(ctx, world, guid, at) do
          nil -> {[], s |> forget_wait(guid) |> seen(guid, length(moves_so_far(ctx, world)))}
          to -> catch_up(ctx, world, s, guid, to)
        end
    end
  end

  def timer(_ctx, _world, _name, _data), do: :ok

  defp catch_up(ctx, world, s, guid, to) do
    waits = s[:waits] || %{}
    since = Map.get(waits, guid, Context.now(ctx))

    if Context.players_in_combat?(ctx) and Context.now(ctx) - since < @combat_wait_ms do
      {[catch_up_timer(guid)], Map.put(s, :waits, Map.put(waits, guid, since))}
    else
      Logger.info("[Shiphand] A player left behind is taken to the group (WorldLocation2 #{to})",
        zone_id: world
      )

      {[{:teleport, guid, {:world_location, to}}], forget_wait(s, guid)}
    end
  end

  # -- waves ----------------------------------------------------------------------------

  # The block's waves at the instance's difficulty.
  defp waves(ctx, cfg) do
    difficulty = to_string(difficulty(ctx))
    Enum.filter(cfg["waves"] || [], &(&1["difficulty"] in [nil, difficulty]))
  end

  defp wave(ctx, world, id) do
    cfg = config(world)
    s = Context.state(ctx) || %{}

    with %{} = w <- Enum.find(cfg["waves"] || [], &(&1["id"] == id)),
         %{running: true, n: n} = state <- get_in(s, [:waves, id]) do
      difficulty = difficulty(ctx)
      tag = String.to_atom("wave_#{id}")

      alive =
        Enum.count(Context.spawned(ctx, tag), fn guid ->
          match?(%{alive?: true}, Context.creature(ctx, guid))
        end)

      again = {:timer, {:wave, id}, w["every_ms"]}

      if alive >= (w["cap"] || 12) do
        {[again], s}
      else
        sites = w["sites"]
        site = Enum.at(sites, rem(n, length(sites)))
        center = position(site)
        pack = Enum.take(Stream.cycle(w["creatures"]), w["pack"] || 3)
        points = ring(center, w["radius"] || 4.0, length(pack))

        spawns =
          for {c, p} <- Enum.zip(pack, points),
              do: {:spawn, creature(c, difficulty), p, spawn_opts(ctx, world, w, tag)}

        :telemetry.execute([:bezgelor, :shiphand, :wave], %{count: length(pack)}, %{
          world_id: world,
          wave: id,
          n: n + 1
        })

        {spawns ++ [again], put_in(s, [:waves, id], %{state | n: n + 1})}
      end
    else
      _ -> :ok
    end
  end

  # -- holdouts -------------------------------------------------------------------------

  defp holdout(ctx, world, id) do
    s = Context.state(ctx) || %{}

    with %{} = h <- Enum.find(config(world)["holdouts"] || [], &(&1["id"] == id)),
         %{running: true, wave: wave, variant: variant, next_at: next_at} = state <-
           get_in(s, [:holdouts, id]) do
      now = Context.now(ctx)
      tag = String.to_atom("holdout_#{id}")

      alive =
        Enum.count(Context.spawned(ctx, tag), fn guid ->
          match?(%{alive?: true}, Context.creature(ctx, guid))
        end)

      again = {:timer, {:holdout, id}, @holdout_tick_ms}
      advance = h["advance"]

      spawn_wave = fn ->
        center = position(h["site"])
        list = Enum.at(variant, wave)

        kinds =
          Enum.flat_map(list, fn %{"creature" => c, "count" => n} ->
            List.duplicate(creature(c, difficulty(ctx)), n)
          end)

        spawns =
          for {c, p} <- Enum.zip(kinds, ring(center, h["radius"] || 10.0, length(kinds))),
              do: {:spawn, c, p, spawn_opts(ctx, world, h, tag)}

        :telemetry.execute([:bezgelor, :shiphand, :wave], %{count: length(kinds)}, %{
          world_id: world,
          wave: id,
          n: wave + 1
        })

        {spawns ++ [again], put_in(s, [:holdouts, id], %{state | wave: wave + 1, next_at: 0})}
      end

      cond do
        # still fighting
        alive > 0 ->
          {[again], s}

        # the first wave
        wave == 0 ->
          spawn_wave.()

        # a wave is dead and not yet counted: it counts, and the next one is due after the gap
        next_at == 0 ->
          counted =
            (advance &&
               [
                 {:public_event, :advance, advance["event"], advance["objective"],
                  advance["amount"] || 1}
               ]) || []

          if wave >= length(variant) do
            {counted, put_in(s, [:holdouts, id], %{state | running: false})}
          else
            {counted ++ [again],
             put_in(s, [:holdouts, id], %{state | next_at: now + (h["gap_ms"] || 3_000)})}
          end

        # the gap has passed
        now >= next_at ->
          spawn_wave.()

        true ->
          {[again], s}
      end
    else
      _ -> :ok
    end
  end

  # -- auras ----------------------------------------------------------------------------

  defp aura(ctx, world, id) do
    s = Context.state(ctx) || %{}

    with %{} = a <- Enum.find(config(world)["auras"] || [], &(&1["id"] == id)),
         %{running: true} <- get_in(s, [:auras, id]) do
      points = Enum.map(a["points"], &position/1)
      range = (a["range"] || 10.0) / 1

      # The spell lasts until removed (Bio Contamination, 42376: until-removed rows that tick every second):
      # a player gets it on coming within range and loses it on leaving (or dying, or when the aura stops).
      was = MapSet.new(get_in(s, [:auras, id, :inside]) || [])

      now_in =
        for p <- Context.players(ctx),
            p.alive?,
            Enum.any?(points, &(Context.distance(p.position, &1) <= range)),
            into: MapSet.new(),
            do: p.guid

      on = for guid <- MapSet.difference(now_in, was), do: {:apply_aura, guid, a["spell"]}
      off = for guid <- MapSet.difference(was, now_in), do: {:remove_aura, guid, a["spell"]}
      s = put_in(s, [:auras, id], %{running: true, inside: MapSet.to_list(now_in)})

      {on ++ off ++ [{:timer, {:aura, id}, a["every_ms"]}], s}
    else
      _ -> :ok
    end
  end

  # -- the escorts ---------------------------------------------------------------------
  #
  # An escort walks along its `path` with the group: `escort` (Captain Hugo) is spawned when its objective starts and is removed
  # at the end of its path. `guide` (Fragment Zero's friendly Skeech) is already on the map (the phase that starts with its objective
  # spawns it: `adopt`); it walks the group to the ambush and stays there (`stay`). Its `stop` ends the walk.

  defp escort_trigger(ctx, world, name, %{"start" => start} = e, event, objective, status, nil) do
    if trigger?(start, event, objective, status) do
      difficulty = difficulty(ctx)

      spawn =
        if e["adopt"],
          do: [],
          else: [
            {:spawn, creature(e["creature"], difficulty), position(hd(e["path"])),
             %{tag: name, faction: e["faction"], level: level(world, ctx), yaw: 0.0}}
          ]

      Logger.info("[Shiphand] #{name} #{inspect(e["creature"])} sets off", zone_id: world)
      :telemetry.execute([:bezgelor, :shiphand, :escort], %{leg: 0}, %{event: "started"})

      {spawn ++
         [
           {:set_flags, escort_ref(name, e, ctx), %{passive: true}},
           {:timer, name, e["tick_ms"] || 2_000}
         ], %{leg: 0}}
    else
      {[], nil}
    end
  end

  defp escort_trigger(
         _ctx,
         _world,
         name,
         %{"stop" => stop},
         event,
         objective,
         status,
         %{} = escort
       ) do
    if trigger?(stop, event, objective, status),
      do: {[{:cancel_timer, name}], :done},
      else: {[], escort}
  end

  defp escort_trigger(_ctx, _world, _name, _e, _event, _objective, _status, escort),
    do: {[], escort}

  # The creature an escort's actions name: the one the phase spawned (`adopt`), or the one this escort spawned.
  defp escort_ref(_name, %{"adopt" => true} = e, ctx),
    do: {:creature_id, creature(e["creature"], difficulty(ctx))}

  defp escort_ref(name, _e, _ctx), do: {:spawned, name}

  defp escort_tick(ctx, world, name, %{} = e) do
    s = Context.state(ctx) || %{}
    again = {:timer, name, e["tick_ms"] || 2_000}

    case {s[name], Context.creatures(ctx, creature(e["creature"], difficulty(ctx)))} do
      {%{leg: leg} = escort, [runner | _]} ->
        escort_walk(ctx, world, name, e, s, escort, leg, runner)

      # the adopted creature is not on the map yet (the phase that spawns it has not begun): look again
      {%{}, []} ->
        if e["adopt"], do: {[again], s}, else: :ok

      _ ->
        :ok
    end
  end

  defp escort_tick(_ctx, _world, _name, _e), do: :ok

  defp escort_walk(ctx, world, name, e, s, escort, leg, runner) do
    again = {:timer, name, e["tick_ms"] || 2_000}
    ref = escort_ref(name, e, ctx)
    path = e["path"]
    target = position(Enum.at(path, leg + 1))
    near = Context.players_in_range(ctx, runner.position, e["near"] || 45.0)

    cond do
      near == [] ->
        {[{:stop, ref}, again], s}

      # at an anchor whose wave is still alive: the escort stays put (see wave_holds?/3)
      escort[:hold] && wave_holds?(ctx, e, escort[:hold]) ->
        {[{:stop, ref}, again], s}

      # the wave is dead, or its wait ran out: walk on to the next anchor
      escort[:hold] ->
        {[{:move_to, ref, target, e["speed"] || 6.0}, again],
         Map.put(s, name, Map.delete(escort, :hold))}

      Context.distance(runner.position, target) < (e["arrive"] || 5.0) ->
        next = leg + 1
        last? = next + 1 >= length(path)
        wave_tag = :"#{name}_wave_#{next}"

        waves =
          for c <- get_in(e, ["waves", to_string(next)]) || [],
              do:
                {:spawn, creature(c, difficulty(ctx)), ring(target, 8.0, 3),
                 spawn_opts(ctx, world, %{"aggro" => true}, wave_tag)}

        cond do
          last? ->
            :telemetry.execute([:bezgelor, :shiphand, :escort], %{leg: next}, %{event: "arrived"})
            {[if(e["stay"], do: {:stop, ref}, else: {:despawn, ref})], Map.put(s, name, :done)}

          e["wait_for_waves"] == true and waves != [] ->
            {waves ++ [{:stop, ref}, again],
             Map.put(
               s,
               name,
               escort
               |> Map.put(:leg, next)
               |> Map.put(:hold, %{tag: wave_tag, since: Context.now(ctx)})
             )}

          true ->
            ahead = position(Enum.at(path, next + 1))

            {waves ++ [{:move_to, ref, ahead, e["speed"] || 6.0}, again],
             Map.put(s, name, %{escort | leg: next})}
        end

      runner.ai_state in [:idle, :aware] ->
        {[{:move_to, ref, target, e["speed"] || 6.0}, again], s}

      true ->
        {[again], s}
    end
  end

  # An escort that waits for its wave (`wait_for_waves` in its block) holds at the anchor while any creature the wave
  # spawned is alive. The hold ends `wave_wait_max_ms` after the arrival (default 90 s), so a wave that never dies
  # cannot stall the walk.
  defp wave_holds?(ctx, e, %{tag: tag} = hold) do
    escort_hold?(
      hold,
      e,
      Context.now(ctx),
      Enum.any?(Context.spawned(ctx, tag), &match?(%{alive?: true}, Context.creature(ctx, &1)))
    )
  end

  @doc """
  Whether an escort holds at its anchor: `hold` is `%{since: ms}`, the time it arrived; `living?` says whether a creature of its
  wave is alive. It holds while the wave lives and `wave_wait_max_ms` (default 90 s) has not passed since the arrival.
  """
  def escort_hold?(%{since: since}, e, now, living?) do
    now - since < (e["wave_wait_max_ms"] || 90_000) and living?
  end

  # -- the end --------------------------------------------------------------------------

  @doc "The mission ended: the group finder is told, `instance.completed` goes out for each player."
  def finish(ctx, world, event, name, result) do
    s = Context.state(ctx) || %{}
    elapsed_s = div(max(Context.now(ctx) - (s[:started_at] || Context.now(ctx)), 0), 1000)
    pe = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[event]
    medal = if pe && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(pe, 0), else: 0
    points = if pe, do: BezgelorWorld.PublicEvent.medal_points(pe), else: 0
    outcome = if result == :success, do: :success, else: :failure

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: BezgelorWorld.Script.Encounter.difficulty(ctx),
        duration_s: elapsed_s,
        medal: medal,
        medal_points: points,
        deaths: s[:deaths] || 0,
        outcome: to_string(outcome)
      })
    end

    :telemetry.execute(
      [:bezgelor, :shiphand, :finished],
      %{duration_s: elapsed_s, deaths: s[:deaths] || 0, medal: medal},
      %{world_id: world, event_id: event, name: name, outcome: outcome}
    )

    Logger.info(
      "[Shiphand] #{name} finished: #{outcome}, medal #{medal}, #{elapsed_s} s, #{s[:deaths] || 0} deaths",
      zone_id: world
    )

    {projections_down(world) ++
       beams_down(world) ++ exit_at_end(world) ++ [{:match, :finish, outcome}, {:cancel_timers}],
     Map.put(s, :projections, MapSet.new())}
  end

  @instance_portal 14
  @simple_collidable 32

  @doc """
  The way out. A shiphand's `shiphand.exit` block names the client's exit object of the world (an InstancePortal of type 3,
  Creature2 69013 "Transport from Fragment Zero" with its Teleport from Fragment Zero activate spell) and where it stands. With
  `start: "load"` it stands from the moment the instance starts, else it is put up when the mission's event has ended, in success
  or in failure, so a group is never left on the asteroid with nothing to click. Without a block, or with the block's `switch`
  (a `:bezgelor_world` key, `fragment_zero_exit`) false, nothing is put up. Basis: docs/design/designed-values.md, "Shiphand exits".

  The block may be a list. An exit that is no portal has an `entity_type` of its own and may stand on a prop of the client's map
  (`active_prop_id`, `pitch`, `roll`): Rage Logic's Escape Pods, whose activate spell takes the player out (`Scripts.RageLogicExit`).
  """
  def exit_ship(world), do: exit_spawns(List.wrap(config(world)["exit"]))

  defp exit_spawns(blocks) do
    for %{"creature" => creature, "at" => at} = block <- blocks, exit_switch?(block) do
      opts = %{
        entity_type: block["entity_type"] || @instance_portal,
        tag: :exit,
        yaw: radians(block["yaw"])
      }

      # (on a prop of the client's map, with the prop's tilt)
      on_prop =
        if prop = block["active_prop_id"],
          do: %{
            active_prop_id: prop,
            pitch: radians(block["pitch"]),
            roll: radians(block["roll"])
          },
          else: %{}

      # (its place from the start is measured)
      height = if exit_from_start?(block), do: %{keep_height: true}, else: %{}

      {:spawn, creature, position(at), opts |> Map.merge(on_prop) |> Map.merge(height)}
    end
  end

  # What waits for the group from the start: the exit block's `ship`, a SimpleCollidable by its Creature2 row (the client gives
  # it a body), and with `start: "load"` the exit itself. The client's map has neither.
  defp waiting_ship(world) do
    blocks = List.wrap(config(world)["exit"])

    ships =
      for %{"ship" => %{"creature" => creature, "at" => at} = ship} <- blocks do
        {:spawn, creature, position(at),
         %{
           entity_type: @simple_collidable,
           tag: :exit_ship,
           yaw: radians(ship["yaw"]),
           keep_height: true
         }}
      end

    ships ++ exit_spawns(Enum.filter(blocks, &exit_from_start?/1))
  end

  # (an exit that stands from the start is not put up a second time)
  defp exit_at_end(world),
    do: exit_spawns(Enum.reject(List.wrap(config(world)["exit"]), &exit_from_start?/1))

  defp exit_from_start?(%{"start" => "load"}), do: true
  defp exit_from_start?(_), do: false

  defp radians(degrees), do: (degrees || 0.0) * :math.pi() / 180

  defp exit_switch?(%{"switch" => switch}) when is_binary(switch),
    do: Application.get_env(:bezgelor_world, String.to_atom(switch), true) != false

  defp exit_switch?(_), do: true

  # -- the event script -----------------------------------------------------------------

  @doc """
  The actions that begin a phase: its creatures (the instance document's spawns of that phase at the instance's difficulty,
  `Scripts.Expedition.phase_actions/3`), the block's teleport, auras, traps and the objectives it activates.
  """
  def phase(world, phase, ctx) do
    cfg = config(world)
    key = to_string(phase)

    Expedition.phase_actions(world, phase, difficulty(ctx)) ++
      ((cfg["teleports"][key] && [{:teleport, :players, {:world_location, cfg["teleports"][key]}}]) ||
         []) ++
      for(spell <- cfg["phase_auras"][key] || [], do: {:apply_aura, :players, spell}) ++
      traps(cfg["phase_traps"][key] || [], ctx) ++
      engages(cfg["phase_engages"][key], phase, ctx) ++
      for(a <- cfg["phase_activates"][key] || [], do: {:public_event, :activate, a["event"], a["objective"]})
  end

  # The phase's creatures (`Scripts.Expedition.phase_actions/3` tags them) go for the nearest player in the place.
  defp engages(%{"at" => at, "range" => range}, phase, ctx) do
    near = for p <- Context.players_in_range(ctx, position(at), range), do: p.guid
    [{:engage, {:spawned, :"phase_#{phase}"}, near}]
  end

  defp engages(nil, _phase, _ctx), do: []

  # A trap unit at each live player, which casts its spell at that player and goes after `linger_ms`.
  defp traps(traps, ctx) do
    for t <- traps, p <- Context.players(ctx), p.alive?, action <- trap(t, p), do: action
  end

  defp trap(t, player) do
    tag = {:trap, t["creature"], player.guid}
    {x, y, z} = player.position

    [
      # birth: the client plays the trap's OnBirth action (Creature2ActionSet 3852, "OnBirth - Trap Sping": Default_Birth),
      # the trap snapping shut, only when the unit is created with UseDefaultBirthSequence
      {:spawn, t["creature"], {x, y + (t["lift"] || 0.0), z},
       [tag: tag, birth: true] ++ if(t["faction"], do: [faction: t["faction"]], else: [])},
      {:apply_aura, player.guid, t["spell"], {:spawned, tag}},
      {:timer, {:trap_gone, tag}, t["linger_ms"] || 6_500}
    ]
  end

  @doc "A trap's time is up (`phase_traps`)."
  def trap_gone(tag), do: [{:despawn, {:spawned, tag}}]

  @doc "`:normal` or `:veteran`."
  def difficulty(ctx) do
    case BezgelorWorld.Script.Encounter.difficulty(ctx) do
      "veteran" -> :veteran
      _ -> :normal
    end
  end

  # -- helpers --------------------------------------------------------------------------

  # A creature id of the data: one id, or `%{"normal" => n, "veteran" => v}`.
  defp creature(%{} = ids, :veteran), do: ids["veteran"] || ids["normal"]
  defp creature(%{} = ids, _), do: ids["normal"] || ids["veteran"]
  defp creature(id, _), do: id

  defp level(world, ctx) do
    key =
      if difficulty(ctx) == :veteran, do: "veteran_creature_level", else: "normal_creature_level"

    get_in(Instances.for_world(world) || %{}, ["level", key])
  end

  defp spawn_opts(ctx, world, w, tag) do
    %{tag: tag, aggro: w["aggro"] == true}
    |> then(&if(w["faction"], do: Map.put(&1, :faction, w["faction"]), else: &1))
    |> then(&if(l = level(world, ctx), do: Map.put(&1, :level, l), else: &1))
  end

  # A position of the data: [x, y, z] or a WorldLocation2 id.
  defp position([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp position(id) when is_integer(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp ring({x, y, z}, radius, count) do
    for i <- 0..(count - 1) do
      a = 2 * :math.pi() * i / count
      {x + radius * :math.cos(a), y, z + radius * :math.sin(a)}
    end
  end
end

defmodule BezgelorWorld.Scripts.Shiphand.Phases do
  @moduledoc """
  The event script of a shiphand mission: `use BezgelorWorld.Scripts.Shiphand.Phases, world: 3180, event: 680`. A phase of the
  event brings its creatures in and does what the instance document's `shiphand` block says (`Shiphand.phase/3`).
  """
  defmacro __using__(opts) do
    world = Keyword.fetch!(opts, :world)
    event = Keyword.fetch!(opts, :event)

    quote do
      use BezgelorWorld.Script, public_event: unquote(event)

      @impl true
      def on_public_event_phase(phase, ctx),
        do: BezgelorWorld.Scripts.Shiphand.phase(unquote(world), phase, ctx)

      @impl true
      def on_timer({:trap_gone, tag}, _data, _ctx), do: BezgelorWorld.Scripts.Shiphand.trap_gone(tag)
      def on_timer(_name, _data, _ctx), do: :ok
    end
  end
end
