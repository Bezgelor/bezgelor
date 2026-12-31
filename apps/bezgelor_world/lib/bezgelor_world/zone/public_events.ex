defmodule BezgelorWorld.Zone.PublicEvents do
  @moduledoc """
  The public events of one zone instance (kept in its state as
  `public_events`; NexusForever `PublicEventManager`, one per map): starts
  them (by proximity, timer, zone entry, a script, a GM or the portal), keeps
  their members (the players in the event's area: ServerPublicEventStart on
  joining, ServerPublicEventLeave on leaving), feeds them the zone's kills,
  damage, activations and interactions, ticks them once a second, and carries
  out what `BezgelorWorld.PublicEvent` returns: packets (encoded once per
  broadcast), unit spawns, rewards, achievements, script hooks
  (`BezgelorWorld.Zone.ScriptHooks.public_event_transitions/4`) and the
  history (`BezgelorDb.PublicEvents`, written off the zone process).

  The zone calls one function per event, each taking the zone state and its
  `effect` function (`{:reward, guid, actions}`, `{:introduce_creature, guid}`)
  and returning the new state.

  Logging is tagged `[PublicEvent]`; telemetry is `[:bezgelor, :public_event,
  :started | :joined | :left | :objective | :finished]`.
  """

  require Logger

  alias BezgelorCore.Entity
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards, Run}
  alias BezgelorWorld.Instances.Rules, as: InstanceRules
  alias BezgelorWorld.Loot.DecorFinds
  alias BezgelorWorld.Quest.{ContentSteps, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.{Creatures, EventFoes, ScriptHooks}

  @tick_ms 1_000
  @leave_margin 1.25
  @max_last 20

  defstruct events: %{},
            definitions: %{},
            cooldowns: %{},
            next_timer: %{},
            last: %{},
            meta: %{},
            runs: %{},
            zones: %{},
            empty_since: %{}

  @type t :: %__MODULE__{}

  # -- state ----------------------------------------------------------------------

  # QuestObjectiveType CompleteEvent.
  @complete_event_objective 25

  @doc "The zone's public events."
  def get(state), do: Map.get(state, :public_events) || %__MODULE__{}

  defp put(state, %__MODULE__{} = pe), do: Map.put(state, :public_events, pe)

  @doc "The tick interval (ms)."
  def tick_ms, do: @tick_ms

  # -- zone lifecycle ---------------------------------------------------------------

  @doc """
  The zone loaded: its world's event definitions (`zone_data[:public_events]`,
  a list of definitions, replaces them in tests); timer events get their
  first start time.
  """
  def zone_loaded(state) do
    defs =
      case get_in(state, [:zone_data, :public_events]) do
        nil -> Definitions.for_world(state.zone_id)
        list -> list
      end
      |> Enum.map(&drop_unknown_music/1)

    now = now()

    next =
      for %{start: %{kind: :timer} = s} = d <- defs, into: %{} do
        {d.id, now + s.initial_delay_ms + jitter(s.jitter_ms)}
      end

    if defs != [] do
      Logger.info(
        "[PublicEvent] World #{state.zone_id}: #{length(defs)} open-world events defined",
        zone_id: state.zone_id
      )
    end

    put(state, %__MODULE__{definitions: Map.new(defs, &{&1.id, &1}), next_timer: next})
  end

  # A cast of a spell nobody knows does nothing and says nothing: a wrong `music` is told once, as the zone loads, and
  # the event runs without it.
  defp drop_unknown_music(%{music: music} = d) when music != nil do
    case BezgelorData.get_spell(music) do
      {:ok, _} ->
        d

      :error ->
        Logger.warning(
          "[PublicEvent] #{name(d.id)} (#{d.id}): its music, Spell4 #{inspect(music)}, is no spell"
        )

        %{d | music: nil}
    end
  end

  defp drop_unknown_music(d), do: d

  defp jitter(0), do: 0
  defp jitter(ms), do: :rand.uniform(ms)

  # -- starting and stopping -------------------------------------------------------------

  @doc """
  Start event `id` (`by`: :proximity, :timer, :zone, :script, :gm, :portal):
  `{state, :ok | {:error, reason}}`. An event the client tables don't have
  only starts from a script (a stand-in template).

  An event whose definition has a `run` (`BezgelorWorld.PublicEvent.Run`) draws one here, so every
  entry plays its own: the stations drawn from the pool, in the drawn order, then the Main Event. The
  seed is fresh for the first entry and worked forward from the run before it for the next ones
  (`Run.draw_again/3`), so a second entry does not play the same set again.
  """
  def start(state, id, by, effect) do
    pe = get(state)
    template = Data.template(id)

    cond do
      Map.has_key?(pe.events, id) ->
        {state, {:error, :already_active}}

      template == nil and by not in [:script] ->
        {state, {:error, :unknown_event}}

      template != nil and template.world_id not in [state.zone_id, 0] and by not in [:script] and
          not Map.has_key?(pe.definitions, id) ->
        {state, {:error, {:other_world, template.world_id}}}

      not live_event_on?(Map.get(pe.definitions, id) || Definitions.get(id)) ->
        {state, {:error, :event_closed}}

      true ->
        template = template || PublicEvent.synthetic_template(id)
        definition = Map.get(pe.definitions, id) || Definitions.get(id)
        {definition, seed} = drawn(pe, id, definition)
        now = now()
        {event, out} = PublicEvent.new(template, definition, now)

        pe = %{
          pe
          | events: Map.put(pe.events, id, event),
            meta:
              Map.put(pe.meta, id, %{
                started_by: by,
                started_at: DateTime.utc_now(),
                run_seed: seed,
                anchor: anchor(template, definition)
              }),
            empty_since: Map.put(pe.empty_since, id, now)
        }

        Logger.info("[PublicEvent] #{name(id)} (#{id}) started (#{by}) in world #{state.zone_id}",
          zone_id: state.zone_id,
          public_event_id: id
        )

        :telemetry.execute([:bezgelor, :public_event, :started], %{count: 1}, %{
          event_id: id,
          by: by,
          zone_id: state.zone_id
        })

        state = state |> put(pe) |> apply_out(id, out, effect)
        state = tag_static_units(state, id, effect)
        state = update_members(state, id, effect)
        {state, :ok}
    end
  end

  # The definition an entry plays and the seed it drew with (`PublicEvent.Run`): the definition as
  # the file gives it, with one run drawn from it. The first entry of a zone draws from a fresh seed;
  # a later one draws again from the run that ended (`Run.draw_again/3`), so the mall does not play
  # the same five stations twice running. An event without a `run` keeps its definition unchanged.
  defp drawn(pe, id, definition) do
    case Map.get(definition, :run) do
      nil ->
        {definition, nil}

      _run ->
        seed =
          case Map.get(pe.runs, id) do
            %{seed: seed, plays: plays} -> Run.hash(seed, {plays, :next_run})
            _ -> fresh_seed()
          end

        {Run.draw(definition, seed), seed}
    end
  end

  # The seed the first run of an event in a zone is drawn from: the process's own generator, so two
  # zones (and two days of a zone) draw different sets.
  defp fresh_seed, do: :rand.uniform(0x3FFF_FFFF)

  @doc "Stop event `id`: `:failure` ends it as failed (End packets), `:reset` quietly (Leave packets)."
  def stop(state, id, how, effect) do
    case get(state).events[id] do
      nil ->
        {state, {:error, :not_active}}

      event ->
        {event, out} =
          case how do
            :reset -> PublicEvent.reset(event, now())
            :success -> PublicEvent.finish(event, :success, now())
            _ -> PublicEvent.finish(event, :failure, now())
          end

        state = put_event(state, id, event)
        {apply_out(state, id, out, effect), :ok}
    end
  end

  @doc "A script's `{:public_event, op, ...}` action (`BezgelorWorld.Script.Actions`)."
  def script_op(state, :start, id, :stays, effect) do
    state = elem(start(state, id, :script, effect), 0)
    pe = get(state)

    if Map.has_key?(pe.events, id),
      do: put(state, %{pe | meta: Map.update!(pe.meta, id, &Map.put(&1, :stays, true))}),
      else: state
  end

  # Somebody began it: they count as present although they have done nothing yet (`PublicEvent.began/2`).
  def script_op(state, :start, id, {:by, guid}, effect) do
    case start(state, id, :script, effect) do
      {state, :ok} ->
        with_event(state, id, effect, fn e, _now -> {PublicEvent.began(e, guid), []} end)

      {state, _error} ->
        state
    end
  end

  def script_op(state, :start, id, _arg, effect), do: elem(start(state, id, :script, effect), 0)

  # (with the player whose doing it was, who is credited with it as for any other step)
  def script_op(state, :advance, id, {objective_id, amount, guid}, effect),
    do: with_event(state, id, effect, &PublicEvent.advance(&1, objective_id, amount, &2, guid))

  # A deed only the script knows of (`PublicEvent.deed/2`).
  def script_op(state, :took_part, id, guid, effect),
    do: with_event(state, id, effect, fn e, _now -> {PublicEvent.deed(e, guid), []} end)

  # Who takes part in an event whose script says so (`scope: :script`): these players and nobody else.
  def script_op(state, :members, id, guids, effect) when is_list(guids) do
    pe = get(state)

    if Map.has_key?(pe.events, id),
      do:
        state
        |> put(%{pe | meta: Map.update!(pe.meta, id, &Map.put(&1, :named, guids))})
        |> update_members(id, effect),
      else: state
  end

  def script_op(state, :advance, id, {objective_id, amount}, effect),
    do: with_event(state, id, effect, &PublicEvent.advance(&1, objective_id, amount, &2))

  def script_op(state, :activate, id, {objective_id, max}, effect),
    do: with_event(state, id, effect, &PublicEvent.activate(&1, objective_id, &2, max))

  def script_op(state, :activate, id, objective_id, effect) when is_integer(objective_id),
    do: with_event(state, id, effect, &PublicEvent.activate(&1, objective_id, &2))

  def script_op(state, :deactivate, id, objective_id, effect) when is_integer(objective_id),
    do: with_event(state, id, effect, &PublicEvent.deactivate(&1, objective_id, &2))

  # A battleground's victory points (set, not added: they start again every round).
  def script_op(state, :set, id, {objective_id, count}, effect),
    do: with_event(state, id, effect, &PublicEvent.set_count(&1, objective_id, count, &2))

  # The team that owns an objective: a round's winner (public event team 6 or 7, 0 nobody).
  def script_op(state, :owner, id, {objective_id, team}, effect),
    do: with_event(state, id, effect, &PublicEvent.set_owner(&1, objective_id, team, &2))

  def script_op(state, :phase, id, phase, effect),
    do: with_event(state, id, effect, fn e, _now -> PublicEvent.set_phase(e, phase) end)

  # The medal thresholds of this run (opt-in, a script's choice): a dungeon whose difficulties offer different
  # objectives (the Ruins of Kel Voreth: two optional objectives are veteran's) sets its own on normal.
  def script_op(state, :thresholds, id, [_, _, _] = thresholds, effect),
    do: with_event(state, id, effect, fn e, _now -> {%{e | thresholds: thresholds}, []} end)

  # Who is rewarded when it is won, instead of every member (`PublicEvent.reward_only/2`).
  def script_op(state, :rewarded, id, %{} = characters, effect),
    do: with_event(state, id, effect, fn e, _now -> PublicEvent.reward_only(e, characters) end)

  def script_op(state, :fail, id, objective_id, effect),
    do: with_event(state, id, effect, &PublicEvent.fail(&1, objective_id, &2))

  # An objective succeeds whatever it counts (`BezgelorWorld.Instances.BossStart`: a tester's start at a boss).
  def script_op(state, :succeed, id, objective_id, effect),
    do: with_event(state, id, effect, &PublicEvent.succeed(&1, objective_id, &2))

  def script_op(state, :complete, id, result, effect),
    do:
      with_event(
        state,
        id,
        effect,
        &PublicEvent.finish(&1, if(result == :failure, do: :failure, else: :success), &2)
      )

  # A script ends an event: `:reset` quietly, with no result and no reward (the run's players are
  # gone), or as a success or a failure.
  def script_op(state, :stop, id, how, effect) when how in [:reset, :success, :failure] do
    {state, _reply} = stop(state, id, how, effect)
    state
  end

  def script_op(state, :vote, id, {vote_id, default}, effect) do
    case Data.vote(vote_id) do
      nil -> state
      vote -> with_event(state, id, effect, &PublicEvent.start_vote(&1, vote, default, &2))
    end
  end

  # A ResourcePool (type 21) objective is drained by `amount`: the meter the client draws is what is left of it
  # (`PublicEvent.drain/5`). `{objective_id, amount}` credits nobody; `{objective_id, amount, attacker}` credits
  # the member's share.
  def script_op(state, :drain, id, {objective_id, amount}, effect),
    do: script_op(state, :drain, id, {objective_id, amount, nil}, effect)

  def script_op(state, :drain, id, {objective_id, amount, attacker}, effect) do
    case get(state).events[id] do
      nil ->
        state

      event ->
        {event, out} = PublicEvent.drain(event, objective_id, amount, now(), attacker)
        state |> put_event(id, event) |> apply_out(id, out, effect)
    end
  end

  # A running ResourcePool grows by `amount`, what is left of it alike (`PublicEvent.raise_pool/4`).
  def script_op(state, :raise, id, {objective_id, amount}, effect),
    do: with_event(state, id, effect, &PublicEvent.raise_pool(&1, objective_id, amount, &2))

  def script_op(state, op, id, arg, _effect) do
    Logger.warning(
      "[PublicEvent] Unknown script operation #{inspect(op)} on #{id} (#{inspect(arg)})"
    )

    state
  end

  @doc "GM and portal: advance an objective (activating it first if inactive)."
  def advance(state, id, objective_id, amount, effect) do
    if get(state).events[id],
      do:
        {with_event(state, id, effect, &PublicEvent.advance(&1, objective_id, amount, &2)), :ok},
      else: {state, {:error, :not_active}}
  end

  @doc "GM and portal: activate an objective."
  def activate(state, id, objective_id, effect) do
    if get(state).events[id],
      do: {with_event(state, id, effect, &PublicEvent.activate(&1, objective_id, &2)), :ok},
      else: {state, {:error, :not_active}}
  end

  defp with_event(state, id, effect, fun) do
    case get(state).events[id] do
      nil ->
        state

      event ->
        {event, out} = fun.(event, now())
        state |> put_event(id, event) |> apply_out(id, out, effect)
    end
  end

  defp put_event(state, id, event) do
    pe = get(state)
    put(state, %{pe | events: Map.put(pe.events, id, event)})
  end

  # -- the tick -------------------------------------------------------------------------

  @doc """
  Once a second: start proximity, zone and timer events whose time has come,
  update every event's members, tick its objectives and vote, and end events
  nobody has been in for their idle time.
  """
  def tick(state, effect) do
    now = now()

    state =
      Enum.reduce(Map.values(get(state).definitions), state, &maybe_start(&2, &1, now, effect))

    Enum.reduce(Map.keys(get(state).events), state, fn id, state ->
      state
      |> end_with_live_event(id, effect)
      |> keep_music(id, effect)
      |> tag_static_units(id, effect)
      |> update_members(id, effect)
      |> tick_event(id, now, effect)
    end)
  end

  @doc "End closed holidays' runs while their creatures can still hear the reset."
  def live_events_changed(state, active, effect) do
    Enum.reduce(Map.keys(get(state).events), state, fn id, state ->
      end_with_live_event(state, id, effect, &(&1 in active))
    end)
  end

  # A running event ends with the live event it names (a holiday switched off, or its last day over): quietly, with
  # no result and no pay, as `stop/4`'s `:reset`; its members' buttons go, and its scripts hear the end. An event of a
  # whole instance (`scope: :instance`, the SuperMall) is left alone: a mall that shuts sends its players home itself.
  defp end_with_live_event(state, id, effect, on? \\ &BezgelorWorld.LiveEvents.active?/1) do
    case get(state).events[id] do
      %PublicEvent{status: :active, definition: %{live_event: live_event} = d}
      when is_binary(live_event) ->
        if Map.get(d, :scope) == :instance or on?.(live_event) do
          state
        else
          Logger.info("[PublicEvent] #{name(id)} (#{id}) reset: #{live_event} is over",
            zone_id: state.zone_id,
            public_event_id: id
          )

          elem(stop(state, id, :reset, effect), 0)
        end

      _ ->
        state
    end
  end

  # The event's music again for each member who is awake and has it no more: death ends it with the player's other timed
  # auras, and a player who joined dead never got it.
  defp keep_music(state, id, effect) do
    case get(state).events[id] do
      %PublicEvent{status: :active, definition: %{music: music}, members: members}
      when music != nil ->
        silent = for {guid, _} <- members, awake_without?(state, guid, music), do: guid
        apply_out(state, id, Enum.map(silent, &{:music, &1, music, true}), effect)

      _ ->
        state
    end
  end

  defp awake_without?(state, guid, spell4_id) do
    case {state.player_info[guid], state.entities[guid]} do
      {%{ghost: nil} = info, %Entity{health: health}} when health > 0 ->
        spell4_id not in Auras.spell_ids(Map.get(info, :auras, %{}))

      _ ->
        false
    end
  end

  defp maybe_start(state, %{id: id} = d, now, effect) do
    pe = get(state)

    cond do
      Map.has_key?(pe.events, id) ->
        state

      not live_event_on?(d) ->
        state

      Map.get(pe.cooldowns, id, now) > now ->
        with true <- quest_waiting?(state, d),
             started = start_if_due(state, d, now, effect),
             true <- Map.has_key?(get(started).events, id) do
          Logger.info(
            "[PublicEvent] #{name(id)} (#{id}) restarted while resting: a player's quest waits for it",
            zone_id: state.zone_id,
            public_event_id: id
          )

          started
        else
          _ -> state
        end

      true ->
        start_if_due(state, d, now, effect)
    end
  end

  # An event of a live event (a holiday's, `live_event` in its definition) runs only while that event is on
  # (`BezgelorWorld.LiveEvents`): none of its starts applies, and a GM's or the portal's is refused the same way.
  @doc "May the definition's event run now (the live event it names, when it names one, is on)?"
  def live_event_on?(%{live_event: id}) when is_binary(id),
    do: BezgelorWorld.LiveEvents.active?(id)

  def live_event_on?(_d), do: true

  # An event resting after a run starts again for a player whose quest waits for it and who stands in its area (or its
  # zone): a CompleteEvent objective is never out of reach for five minutes (designed, docs/design/designed-values.md).
  defp quest_waiting?(state, %{start: %{kind: kind}} = d) when kind in [:proximity, :zone] do
    waiting = fn guid ->
      case state.player_info[guid] do
        %{quests: %QuestLog{} = log} -> QuestLog.waiting_for_event?(log, d.id)
        _ -> false
      end
    end

    with %{} = template <- Data.template(d.id) do
      case kind do
        :proximity ->
          case anchor(template, d) do
            {_, _, _} = a -> Enum.any?(players_near(state, a, radius(template, d)), waiting)
            _ -> false
          end

        :zone ->
          Enum.any?(get(state).zones, fn {guid, z} ->
            d.start.zone_id in zone_and_parents(z) and waiting.(guid)
          end)
      end
    else
      _ -> false
    end
  end

  defp quest_waiting?(_state, _d), do: false

  defp start_if_due(state, %{start: %{kind: :proximity}} = d, _now, effect) do
    template = Data.template(d.id)

    with %{} <- template,
         anchor when anchor != nil <- anchor(template, d),
         true <- arrived(state, players_near(state, anchor, radius(template, d))) != [],
         true <- static_units_alive?(state, d, anchor, radius(template, d)) do
      elem(start(state, d.id, :proximity, effect), 0)
    else
      _ -> state
    end
  end

  defp start_if_due(state, %{start: %{kind: :timer} = s} = d, now, effect) do
    pe = get(state)

    if Map.get(pe.next_timer, d.id, now + 1) <= now do
      pe = %{
        pe
        | next_timer: Map.put(pe.next_timer, d.id, now + s.interval_ms + jitter(s.jitter_ms))
      }

      state = put(state, pe)

      if map_size(state.player_info) > 0,
        do: elem(start(state, d.id, :timer, effect), 0),
        else: state
    else
      state
    end
  end

  defp start_if_due(state, %{start: %{kind: :zone, zone_id: zone_id}} = d, _now, effect)
       when is_integer(zone_id) do
    inside = for {guid, z} <- get(state).zones, zone_id in zone_and_parents(z), do: guid

    if arrived(state, inside) != [],
      do: elem(start(state, d.id, :zone, effect), 0),
      else: state
  end

  defp start_if_due(state, _d, _now, _effect), do: state

  defp static_units_alive?(state, d, anchor, radius) do
    ids = d |> Map.get(:units, []) |> Enum.flat_map(& &1.creature_ids)

    ids == [] or
      Enum.all?(ids, fn cid -> find_creatures(state, [cid], anchor, radius * 2) != [] end)
  end

  defp tick_event(state, id, now, effect) do
    state = reveal_reached(state, id, now, effect)

    case get(state).events[id] do
      nil ->
        state

      event ->
        presence = presence(state, event)
        {event, out} = PublicEvent.tick(event, now, presence)
        {event, vote_out} = PublicEvent.vote_tick(event, now)
        state = state |> put_event(id, event) |> apply_out(id, out ++ vote_out, effect)
        idle_check(state, id, now, effect)
    end
  end

  # An event that reveals its objectives by area (`reveal: "area"`) keeps them closed until the group reaches them
  # (`PublicEvent.gated/1`). Each tick a gated objective opens when a member is in its place:
  #
  #   * by zone (derived from the client data): the member's client last reported (ClientZoneChange) the objective's
  #     WorldLocation2 `worldZoneId`, or a sub-zone of it, and that zone is a strict sub-zone of the event's own
  #     WorldZone (an objective placed in the event's root zone would otherwise open on entry), or
  #   * by distance (designed, docs/design/designed-values.md, "Public events: reveal radius"): the member stands
  #     within the objective's `radii` entry, else the larger of its WorldLocation2 radius and @reveal_radius, of
  #     the location (or its `centers` entry).
  #
  # The ids reached in one tick open together through `PublicEvent.reveal/3`.
  @reveal_radius 50.0

  defp reveal_reached(state, id, now, effect) do
    with %PublicEvent{status: :active, members: members} = event when map_size(members) > 0 <-
           get(state).events[id],
         [_ | _] = gated <- PublicEvent.gated(event),
         [_ | _] = ids <- reached(state, event, gated) do
      Logger.info(
        "[PublicEvent] #{name(id)} (#{id}) revealed objectives #{inspect(ids)}: the group reached them",
        zone_id: state.zone_id,
        public_event_id: id
      )

      {event, out} = PublicEvent.reveal(event, ids, now)
      state |> put_event(id, event) |> apply_out(id, out, effect)
    else
      _ -> state
    end
  end

  defp reached(state, event, gated) do
    root = Map.get(event.template, :world_zone_id, 0)
    radii = Map.get(event.definition, :radii, %{})
    centers = Map.get(event.definition, :centers, %{})
    zones = get(state).zones
    guids = Map.keys(event.members)
    member_zones = guids |> Enum.map(&zone_and_parents(zones[&1])) |> Enum.reject(&(&1 == []))

    positions =
      for guid <- guids, %Entity{position: {_, _, _} = p} <- [state.entities[guid]], do: p

    for %{id: oid, location: loc} <- gated,
        reached_zone?(loc, root, member_zones) or
          reached_near?(loc, centers[oid], radii[oid], positions),
        do: oid
  end

  defp reached_zone?(_loc, _root, []), do: false

  defp reached_zone?(loc, root, member_zones) when is_integer(root) and root > 0 do
    case BezgelorData.get_world_location(loc) do
      {:ok, %{worldZoneId: zone}} when is_integer(zone) and zone > 0 and zone != root ->
        root in zone_and_parents(zone) and Enum.any?(member_zones, &(zone in &1))

      _ ->
        false
    end
  end

  defp reached_zone?(_loc, _root, _member_zones), do: false

  defp reached_near?(_loc, _center, _radius, []), do: false

  defp reached_near?(loc, center, radius, positions) do
    Enum.any?(area_of(loc, center), fn {c, wl_radius} ->
      r = radius || max(wl_radius || 0.0, @reveal_radius)
      Enum.any?(positions, &(distance(&1, c) <= r))
    end)
  end

  # Whom the script names (`scope: :script`) is where the event's gather objectives want them.
  defp presence(_state, %{definition: %{scope: :script}} = event) do
    for {oid, %{def: %{type: :participants_in_trigger_volume}}} <- event.objectives,
        into: %{},
        do: {oid, map_size(event.members)}
  end

  # Members within an objective's WorldLocation2 radius (ParticipantsInTriggerVolume).
  defp presence(state, event) do
    enter = Map.get(event.definition, :enter, [])
    radii = Map.get(event.definition, :radii, %{})
    centers = Map.get(event.definition, :centers, %{})
    enter_zones = enter_zones(event.definition)
    zones = get(state).zones

    for {oid, %{status: :active, def: %{type: type, location: loc}}} <- event.objectives,
        type == :participants_in_trigger_volume or oid in enter,
        {center, wl_radius} <- area_of(loc, centers[oid]),
        into: %{} do
      # (the definition's radius where it gives one, `radii`)
      r = radii[oid] || max(wl_radius || 0.0, 5.0)

      # For an `enter` objective of `enter_zones` a member inside that WorldZone (as its client last reported it) is there too.
      zone = if oid in enter, do: enter_zones[oid]

      {oid,
       Enum.count(event.members, fn {guid, _} ->
         inside? = zone != nil and zone in zone_and_parents(zones[guid])

         inside? or
           case state.entities[guid] do
             %Entity{position: p} -> distance(p, center) <= r
             _ -> false
           end
       end)}
    end
  end

  # An objective's area: its WorldLocation2, or the definition's centre (`centers`) where it gives one.
  defp area_of(loc, nil) when loc > 0 do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} -> [{{wl.position0, wl.position1, wl.position2}, wl.radius}]
      _ -> []
    end
  end

  defp area_of(_loc, nil), do: []
  defp area_of(_loc, {_, _, _} = center), do: [{center, nil}]

  # `enter_zones` (designed reading of the client data, docs/design/designed-values.md, Public events).
  defp enter_zones(definition), do: Map.get(definition, :enter_zones, %{})

  # An event whose script keeps it (`{:public_event, :start, id, :stays}`: a world boss's) has no idle time.
  defp idle_check(state, id, now, effect) do
    pe = get(state)

    case not match?(%{stays: true}, pe.meta[id]) && pe.events[id] do
      false ->
        state

      %PublicEvent{} = event ->
        if PublicEvent.attended?(event),
          do: put(state, %{pe | empty_since: Map.delete(pe.empty_since, id)}),
          else: unattended(state, id, event, now, effect)

      nil ->
        state
    end
  end

  # Nobody in it (or nobody who takes part): after its idle time it ends quietly.
  defp unattended(state, id, event, now, effect) do
    pe = get(state)
    since = Map.get(pe.empty_since, id, now)
    idle = Map.get(event.definition, :idle_reset_ms, 180_000)

    if now - since >= idle do
      Logger.info(
        "[PublicEvent] #{name(id)} (#{id}) reset: nobody took part for #{div(idle, 1000)} s",
        zone_id: state.zone_id
      )

      {event, out} = PublicEvent.reset(event, now)
      state |> put_event(id, event) |> apply_out(id, out, effect)
    else
      put(state, %{pe | empty_since: Map.put_new(pe.empty_since, id, since)})
    end
  end

  # -- members ----------------------------------------------------------------------------

  # Players in the event's area join (ServerPublicEventStart); members who
  # moved well out of it leave (ServerPublicEventLeave, LeftArea).
  defp update_members(state, id, effect) do
    pe = get(state)

    case pe.events[id] do
      %PublicEvent{status: :active, definition: %{scope: :instance}} = event ->
        # An expedition's event: every player of the instance takes part
        # (NexusForever EventBaseContentMapScript joins on add-to-map).
        joining =
          for {guid, _} <- state.player_info, not PublicEvent.member?(event, guid), do: guid

        gone = for {guid, _} <- event.members, not Map.has_key?(state.player_info, guid), do: guid
        state = Enum.reduce(joining, state, &join(&2, id, &1, effect))
        Enum.reduce(gone, state, &leave(&2, id, &1, :logout, effect))

      %PublicEvent{status: :active, definition: %{scope: :zone, start: %{zone_id: zone_id}}} =
          event
      when is_integer(zone_id) ->
        # An event named after a zone (a cave, a lab): everyone inside the WorldZone, or a sub-zone of it, takes part
        # wherever they stand in it; the units spawn at the anchor.
        inside =
          for {guid, z} <- pe.zones,
              Map.has_key?(state.player_info, guid),
              zone_id in zone_and_parents(z),
              into: MapSet.new(),
              do: guid

        set_members(state, id, event, inside, effect)

      %PublicEvent{status: :active, definition: %{scope: :script}} = event ->
        named =
          for guid <- Map.get(pe.meta[id], :named, []),
              Map.has_key?(state.player_info, guid),
              into: MapSet.new(),
              do: guid

        set_members(state, id, event, named, effect)

      _ ->
        update_area_members(state, id, effect)
    end
  end

  # The event's members are `players`, no more and no fewer.
  defp set_members(state, id, event, players, effect) do
    joining = for guid <- players, not PublicEvent.member?(event, guid), do: guid
    leaving = for {guid, _} <- event.members, not MapSet.member?(players, guid), do: guid
    state = Enum.reduce(joining, state, &join(&2, id, &1, effect))

    Enum.reduce(leaving, state, fn guid, state ->
      leave(
        state,
        id,
        guid,
        if(Map.has_key?(state.player_info, guid), do: :left_area, else: :logout),
        effect
      )
    end)
  end

  defp update_area_members(state, id, effect) do
    pe = get(state)

    with %PublicEvent{status: :active} = event <- pe.events[id],
         {_, _, _} = anchor <- pe.meta[id][:anchor] do
      r = radius(event.template, event.definition)
      # No level gate: NexusForever comments out JoinEvent's MinPlayerLevel
      # check, and a low-level player near a world boss still sees the event.
      joining =
        for guid <- players_near(state, anchor, r),
            not PublicEvent.member?(event, guid),
            do: guid

      leaving =
        for {guid, _} <- event.members,
            match?(%Entity{}, state.entities[guid]),
            distance(state.entities[guid].position, anchor) > r * @leave_margin,
            do: guid

      gone = for {guid, _} <- event.members, not Map.has_key?(state.player_info, guid), do: guid

      state = Enum.reduce(joining, state, &join(&2, id, &1, effect))
      state = Enum.reduce(leaving, state, &leave(&2, id, &1, :left_area, effect))
      Enum.reduce(gone, state, &leave(&2, id, &1, :logout, effect))
    else
      _ -> state
    end
  end

  defp join(state, id, guid, effect) do
    case player(state, guid) do
      nil ->
        state

      player ->
        event = get(state).events[id]
        player = Map.put(player, :rookie, rookie?(event, player.character_id))
        {event, out} = PublicEvent.join(event, player, now())
        vote = PublicEvent.vote_packet(event, guid, now())
        out = if vote, do: out ++ [{:send, guid, vote}], else: out

        if out != [] do
          Logger.info("[PublicEvent] Character #{player.character_id} joined #{name(id)} (#{id})",
            zone_id: state.zone_id,
            character_id: player.character_id
          )

          Bezgelor.Events.emit(:public_event_joined, %{
            character_id: player.character_id,
            public_event_id: id,
            world_id: state.zone_id,
            instance_id: state.instance_id
          })
        end

        state |> put_event(id, event) |> apply_out(id, out, effect)
    end
  end

  # A member who has never finished the event successfully (the rookie challenge,
  # `PublicEvent.rookie_objective?/1`); only asked of events that have one. Without the
  # database, nobody is a rookie.
  defp rookie?(%PublicEvent{} = event, character_id) when is_integer(character_id) do
    if Enum.any?(Map.values(event.objectives), &PublicEvent.rookie_objective?(&1.def)) do
      try do
        not BezgelorDb.PublicEvents.succeeded?(character_id, event.id)
      rescue
        _ -> false
      catch
        :exit, _ -> false
      end
    else
      false
    end
  end

  defp rookie?(_event, _character_id), do: false

  defp leave(state, id, guid, reason, effect) do
    case get(state).events[id] do
      nil ->
        state

      event ->
        {event, out} = PublicEvent.leave(event, guid, reason)

        if out != [] do
          Logger.debug("[PublicEvent] Player #{guid} left #{id} (#{reason})")

          :telemetry.execute([:bezgelor, :public_event, :left], %{count: 1}, %{
            event_id: id,
            reason: reason
          })
        end

        state |> put_event(id, event) |> apply_out(id, out, effect)
    end
  end

  defp player(state, guid) do
    with %{character: c} <- state.player_info[guid],
         %Entity{} = e <- state.entities[guid] do
      %{
        guid: guid,
        character_id: Map.get(c, :id) || guid,
        name: Map.get(c, :name) || e.name,
        class: Map.get(c, :class) || 0,
        path: Map.get(c, :active_path) || 0,
        level: e.level || Map.get(c, :level) || 1,
        # In a battleground the temporary team faction (the event's teams are by faction).
        faction: BezgelorWorld.Zone.PvpHooks.faction_of(state, guid) || Map.get(c, :faction_id)
      }
    else
      _ -> nil
    end
  end

  @doc """
  A player's spell executed, on the units it hit. The zone's creatures turn the hit units into Creature2 ids
  (`Zone.Creatures.creature_ids/2`): an objective's ability (`ability_spell?/3`).
  """
  def spell_cast(state, guid, spell4_id, hit, effect) do
    pe = get(state)

    if map_size(pe.events) == 0 do
      state
    else
      creature_ids = Creatures.creature_ids(state.zone_creatures, hit)
      units = for g <- hit, cid <- Creatures.creature_ids(state.zone_creatures, [g]), do: {g, cid}

      Enum.reduce(Map.keys(pe.events), state, fn id, state ->
        with_event(
          state,
          id,
          effect,
          &PublicEvent.ability_cast(&1, guid, spell4_id, creature_ids, &2, units)
        )
      end)
    end
  end

  @doc """
  Is `guid` a member of a running event that has an active objective whose ability is Spell4 `spell4_id`
  (`abilities`)? If so the cast may be made with the quest ability key besides quest and path abilities.
  """
  @spec ability_cast?(map(), non_neg_integer(), non_neg_integer()) :: boolean()
  def ability_cast?(state, guid, spell4_id) do
    Enum.any?(Map.values(get(state).events), fn e ->
      PublicEvent.active?(e) and PublicEvent.member?(e, guid) and
        PublicEvent.ability_cast?(e, spell4_id)
    end)
  end

  @doc "A player is leaving the zone (any reason; NF `OnRemoveFromMap`): it leaves every event."
  def player_removed(state, guid, reason, effect) do
    reason = if reason in [:logout, :disconnect], do: :logout, else: :left_area
    state = Enum.reduce(Map.keys(get(state).events), state, &leave(&2, &1, guid, reason, effect))
    pe = get(state)
    put(state, %{pe | zones: Map.delete(pe.zones, guid)})
  end

  @doc "A player entered a WorldZone (ClientZoneChange): zone-started events."
  def zone_entered(state, guid, world_zone_id) do
    pe = get(state)
    put(state, %{pe | zones: Map.put(pe.zones, guid, world_zone_id)})
  end

  @doc "A player died: the deaths stat of its events."
  def player_died(state, guid) do
    pe = get(state)

    put(state, %{
      pe
      | events: Map.new(pe.events, fn {id, e} -> {id, PublicEvent.died(e, guid)} end)
    })
  end

  # -- zone events -----------------------------------------------------------------------

  @doc """
  A creature died (`credited`: the players credited with the kill, killer
  first): event units and kill objectives of every active event.
  """
  def creature_killed(state, credited, %Entity{guid: guid, creature_id: cid}, effect)
      when is_integer(cid) do
    pe = get(state)

    if map_size(pe.events) == 0 do
      state
    else
      groups = target_groups(cid)
      killer = Enum.find(List.wrap(credited), &Map.has_key?(state.player_info, &1))

      Enum.reduce(Map.keys(pe.events), state, fn id, state ->
        state =
          if killer && Map.has_key?(get(state).events[id].units, guid),
            do: join(state, id, killer, effect),
            else: state

        with_event(
          state,
          id,
          effect,
          &PublicEvent.unit_killed(&1, guid, cid, groups, killer, &2, called_by(state, guid))
        )
      end)
    end
  end

  def creature_killed(state, _credited, _creature, _effect), do: state

  # The creature id of the unit whose script called creature `guid` into its fight (`add_of`), if one did.
  defp called_by(state, guid) do
    creatures = state.zone_creatures.creatures

    with %{spawn_def: %{add_of: caller}} <- creatures[guid],
         %{entity: %Entity{creature_id: id}} <- creatures[caller],
         do: id,
         else: (_ -> nil)
  end

  @doc "A player damaged a creature: stats, contribution, health bars; hitting an event unit joins the event."
  def creature_damaged(state, attacker, target, amount, effect) do
    pe = get(state)

    if map_size(pe.events) == 0 or not Map.has_key?(state.player_info, attacker) do
      state
    else
      health =
        case state.zone_creatures.creatures[target] do
          %{entity: %Entity{health: h, max_health: m}} -> {h || 0, m || 0}
          _ -> nil
        end

      Enum.reduce(Map.keys(pe.events), state, fn id, state ->
        event = get(state).events[id]

        state =
          if Map.has_key?(event.units, target) and not PublicEvent.member?(event, attacker),
            do: join(state, id, attacker, effect),
            else: state

        state = hit(state, id, attacker, target)
        event = get(state).events[id]
        put_event(state, id, PublicEvent.damaged(event, attacker, target, amount, health))
      end)
    end
  end

  # A hit is a deed of an event whose members take part by what they do (`takes_part`); one is enough.
  defp hit(state, id, attacker, target) do
    event = get(state).events[id]

    with true <-
           PublicEvent.member?(event, attacker) and not PublicEvent.took_part?(event, attacker),
         %{entity: %Entity{creature_id: cid}} when is_integer(cid) <-
           state.zone_creatures.creatures[target] do
      put_event(state, id, PublicEvent.fought(event, attacker, target, cid, target_groups(cid)))
    else
      _ -> state
    end
  end

  @doc """
  A player healed or shielded somebody whom a creature fights (`Zone.HealThreat`): whoever helps one who takes part in
  an event takes part in it as well.
  """
  def fighter_healed(state, healer, target) do
    Enum.reduce(Map.keys(get(state).events), state, fn id, state ->
      put_event(state, id, PublicEvent.helped(get(state).events[id], healer, target))
    end)
  end

  # A veteran twin counts for its normal row's TargetGroups (`BezgelorData.Instances.normal_rows/1`).
  defp target_groups(creature_id) do
    [creature_id | BezgelorData.Instances.normal_rows(creature_id)]
    |> Enum.flat_map(&Relations.target_groups/1)
    |> Enum.uniq()
  end

  @doc """
  A player activated (`:activate`) or interacted with (`:interact`) a creature. The
  objectives in `except` are not advanced: the unit already counted for them for this
  player (`Zone.Instance`, one count per unit per player and objective). `entry`: the unit's own
  checklist entry (0 to 31) when it has one, marked in the checklist objectives it counts for.
  """
  def creature_used(state, guid, kind, creature_id, effect, except \\ [], entry \\ nil)
      when kind in [:activate, :interact] do
    pe = get(state)

    if map_size(pe.events) == 0 do
      state
    else
      groups = Relations.target_groups(creature_id)
      depot = depot_for(creature_id)

      Enum.reduce(Map.keys(pe.events), state, fn id, state ->
        state =
          with_event(
            state,
            id,
            effect,
            &PublicEvent.credit(&1, guid, {kind, creature_id, groups}, &2, except, entry)
          )

        # (a part counts when it is handed in: `ScriptHooks.hands_in?/5`)
        if depot && ScriptHooks.hands_in?(state, id, guid, kind, creature_id),
          do: with_event(state, id, effect, &PublicEvent.credit(&1, guid, {:depot, depot}, &2)),
          else: state
      end)
    end
  end

  @doc """
  A creature died or was used: the virtual items of the running events that a unit of `creature_id`
  yields (`PublicEvent.virtual_yields/3`). The zone drops them for the player as loot pinatas
  (`Zone.Loot.virtual_dropped/4`); looting one is the pickup (`virtual_picked_up/5`).
  """
  def virtual_yields(state, creature_id) do
    pe = get(state)

    if map_size(pe.events) == 0 do
      []
    else
      groups = Relations.target_groups(creature_id)

      Enum.reduce(Map.keys(pe.events), [], fn id, acc ->
        event = event_of(state, id)
        Enum.reduce(PublicEvent.virtual_yields(event, creature_id, groups), acc, &[&1 | &2])
      end)
      |> Enum.uniq()
    end
  end

  defp event_of(state, id), do: get(state).events[id]

  @doc """
  Player `guid` picked up `count` of a virtual item of a running event (`Zone.Loot.virtual_dropped/4`'s
  pick-up): the VirtualCollect (22) objective whose item it is advances, and the item is the player's
  for the event (`PublicEvent.held_virtual_items/2`).
  """
  def virtual_picked_up(state, guid, virtual_item_id, count, effect) do
    pe = get(state)

    Enum.reduce(Map.keys(pe.events), state, fn id, state ->
      with_event(
        state,
        id,
        effect,
        &PublicEvent.credit(&1, guid, {:virtual_item, virtual_item_id, count}, &2)
      )
    end)
  end

  @doc """
  Player `guid` used a virtual item depot of `creature_id`
  (`BezgelorData.PublicEvents.virtual_item_depot_for_creature/1`): the VirtualItemDeposit (28)
  objective the depot belongs to advances by what the player held of its items
  (`PublicEvent.credit/6`, `{:virtual_deposit, depot}`), and the deposited items leave the player's
  hands.
  """
  def virtual_deposited(state, guid, creature_id, effect) do
    case Data.virtual_item_depot_for_creature(creature_id) do
      nil ->
        state

      depot ->
        Enum.reduce(Map.keys(get(state).events), state, fn id, state ->
          with_event(
            state,
            id,
            effect,
            &PublicEvent.credit(&1, guid, {:virtual_deposit, depot}, &2)
          )
        end)
    end
  end

  @doc """
  The objectives of the running events that using (`:activate`, `:interact`) a unit of
  `creature_id` would advance: ids of PublicEventObjective. (The depot credit is not
  among them: it counts each use that hands something in.)
  """
  @spec crediting(map(), :activate | :interact, non_neg_integer()) :: [non_neg_integer()]
  def crediting(state, kind, creature_id) when kind in [:activate, :interact] do
    pe = get(state)

    if map_size(pe.events) == 0 do
      []
    else
      what = {kind, creature_id, Relations.target_groups(creature_id)}
      Enum.flat_map(Map.values(pe.events), &PublicEvent.crediting(&1, what))
    end
  end

  # PublicEventDepot rows by depot creature: interacting with it counts for
  # InteractDepot objectives (designed: without taking the item, unless the event's script does).
  defp depot_for(creature_id) do
    case :persistent_term.get({__MODULE__, :depots}, nil) do
      nil ->
        map = Map.new(BezgelorData.Store.list(:public_event_depots), &{&1.creature2Id, &1.id})
        if map_size(map) > 0, do: :persistent_term.put({__MODULE__, :depots}, map)
        Map.get(map, creature_id)

      map ->
        Map.get(map, creature_id)
    end
  end

  @doc "ClientPublicEventVote."
  def vote(state, guid, %{event_id: id, vote_id: vote_id, choice: choice}, effect),
    do: with_event(state, id, effect, &PublicEvent.vote(&1, guid, vote_id, choice, &2))

  @doc "Add `amount` to a member's stat of event `id` (a battleground's scoreboard); nothing when the event isn't running."
  def stat(state, nil, _guid, _stat, _amount), do: state

  def stat(state, id, guid, stat, amount) do
    case get(state).events[id] do
      nil -> state
      event -> put_event(state, id, PublicEvent.stat(event, guid, stat, amount))
    end
  end

  @doc "ClientPublicEventRequestScoreboard: the event's stats to the asking member (ServerPublicEventStatsUpdate)."
  def scoreboard(state, guid, %{event_id: id}) do
    case get(state).events[id] do
      %PublicEvent{} = e ->
        packet = %World.ServerPublicEventStatsUpdate{
          event_id: id,
          team_stats: PublicEvent.summary_team_stats(e),
          participants: PublicEvent.summary_participants(e)
        }

        send_to(state, guid, packet)
        state

      nil ->
        state
    end
  end

  # -- out ------------------------------------------------------------------------------

  defp apply_out(state, _id, [], _effect), do: state

  defp apply_out(state, id, out, effect) do
    {state, transitions} =
      Enum.reduce(out, {state, []}, fn item, {state, ts} ->
        apply_item(state, id, item, ts, effect)
      end)

    transitions = Enum.reverse(transitions)
    state = log_transitions(state, id, transitions)
    state = ScriptHooks.public_event_transitions(state, id, transitions, effect)

    if Enum.any?(transitions, &match?({:finished, _}, &1)),
      do: finished(state, id, transitions),
      else: state
  end

  defp apply_item(state, _id, {:send, guid, packet}, ts, _effect) do
    send_to(state, guid, packet)
    {state, ts}
  end

  defp apply_item(state, id, {:members, %module{} = packet}, ts, _effect) do
    case get(state).events[id] do
      %PublicEvent{members: members} when map_size(members) > 0 ->
        data = encode(packet)

        for {guid, _} <- members,
            %{connection: conn} <- [state.player_info[guid]],
            do: Connection.send_packet(conn, module.opcode(), data)

      _ ->
        :ok
    end

    {state, ts}
  end

  defp apply_item(state, _id, {:transition, t}, ts, _effect), do: {state, [t | ts]}

  defp apply_item(state, id, {:foes_wanted, objective_id}, ts, _effect),
    do: {EventFoes.opened(state, id, objective_id), ts}

  defp apply_item(state, id, {:spawn, objective_id, spec}, ts, effect) do
    {spawn_units(state, id, objective_id, spec, effect), ts}
  end

  defp apply_item(state, _id, {:despawn_units, guids}, ts, effect) do
    {Enum.reduce(guids, state, &ScriptHooks.despawn_unit(&2, &1, effect)), ts}
  end

  defp apply_item(state, id, {:reward, guid, character_id, tier, contribution}, ts, effect) do
    if match?(%{no_reward: true}, get(state).events[id] && get(state).events[id].definition),
      do: {state, ts},
      else: pay_reward(state, id, guid, character_id, tier, contribution, ts, effect)
  end

  # The event's music for a member, on or off, the way a script's `{:apply_aura, ...}` and `{:remove_aura, ...}` do it.
  defp apply_item(state, _id, {:music, guid, spell4_id, on?}, ts, effect) do
    change =
      if on?,
        do: {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}},
        else: {:remove_aura, guid, spell4_id}

    {if(Map.has_key?(state.player_info, guid), do: effect.(state, change), else: state), ts}
  end

  # A run was completed (`PublicEvent.run_completed/1`): what it pays each member, the pay of the run's medal
  # (`PublicEvent.Run.payout/2`), through the reward path, so the player sees the usual gain. The event pays
  # it once, when it completes.
  # A run's pay is owed to the members at its finish, and the finish pays them in the callback that removes a
  # leaving player (`PublicEvent.leave/3`, through `player_removed`): a member still in the event is in the zone.
  # A pay whose member is not here is not paid, and that is logged, never dropped silently.
  defp apply_item(state, id, {:run_pay, guid, character_id, actions}, ts, effect)
       when is_list(actions) and actions != [] do
    if Map.has_key?(state.player_info, guid) and Map.has_key?(state.entities, guid) do
      {effect.(state, {:reward, guid, actions}), ts}
    else
      Logger.error(
        "[PublicEvent] run pay not made: event #{id}, character #{character_id}, not in the zone at the finish: #{inspect(actions)}"
      )

      {state, ts}
    end
  end

  defp apply_item(state, _id, {:vote_finished, vote_id, winner}, ts, _effect),
    do: {state, [{:vote, vote_id, winner} | ts]}

  defp apply_item(state, _id, other, ts, _effect) do
    Logger.warning("[PublicEvent] Unknown output #{inspect(other, limit: 5)}")
    {state, ts}
  end

  defp pay_reward(state, id, guid, character_id, tier, contribution, ts, effect) do
    level = (state.entities[guid] && state.entities[guid].level) || 1
    character = state.player_info |> Map.get(guid, %{}) |> Map.get(:character, %{})
    class = Map.get(character, :class)
    instance = get_in(state, [:zone_data, :instance])
    kind = ContentSteps.content_kind(id, instance)
    looter = BezgelorWorld.Loot.Roller.looter(character)
    # (the process's own generator, unless a test build has fixed the loot seed: BezgelorWorld.Loot.Seed)
    rand = BezgelorWorld.Loot.Seed.rand({:event_reward, id, class})

    # A veteran expedition gives an item of its own in place of the open world's.
    gear =
      with [] <- Rewards.expedition_item(kind, tier, state.zone_id, instance, looter, rand) do
        place = BezgelorWorld.Loot.Place.of_reward(state.zone_id, instance)
        Rewards.loot(:event, tier, level, looter, rand, place)
      end

    # Housing decor of the content's end chest, and an expedition's supplies (Loot.DecorFinds).
    decor =
      DecorFinds.event(id, BezgelorWorld.Loot.Seed.rand({:event_decor, id, class})) ++
        DecorFinds.expedition(
          kind,
          state.zone_id,
          tier
        )

    actions = Rewards.for_event(tier, level) ++ gear ++ decor

    Logger.info(
      "[PublicEvent] Character #{character_id} completed #{name(id)} (#{id}): tier #{tier}, contribution #{contribution}",
      zone_id: state.zone_id,
      character_id: character_id
    )

    # Achievements count it through the stream (Progress.Feed).
    Bezgelor.Events.emit(:public_event_finished, %{
      character_id: character_id,
      public_event_id: id,
      tier: tier,
      contribution: contribution,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })

    state = effect.(state, {:reward, guid, actions})

    # The group finder's bonus of the reward rotation, once per rotation (Rewards.Rotations), told when it is saved.
    with %{character: %{account_id: account_id}, connection: conn} when is_integer(account_id) <-
           state.player_info[guid] do
      told = fn packets -> Enum.each(packets, &send_packet(conn, &1)) end
      BezgelorWorld.Rewards.Rotations.claim_behind(character_id, account_id, id, told)
    end

    # A success is "completing the event" for the quest objective that names
    # it (QuestObjectiveType 25 CompleteEvent, data = the PublicEvent id).
    state = effect.(state, {:quest_objective, guid, @complete_event_objective, id, 1})
    state = prime_steps(state, id, guid, effect)
    {content_steps(state, id, guid, tier, effect), ts}
  end

  # The end of an expedition, a dungeon or an adventure does the steps that ask for any of its kind
  # (`Quest.ContentSteps`).
  defp content_steps(state, id, guid, medal, effect) do
    for objective_id <- ContentSteps.completed_by(id, get_in(state, [:zone_data, :instance]), state.zone_id, medal),
        reduce: state,
        do: (state -> effect.(state, {:quest_advance, guid, objective_id, 1}))
  end

  # On veteran difficulty the expedition's success also does its "Expedition: Prime" quest's step
  # (`ObjectiveRules.prime_event_success_objectives/0`).
  defp prime_steps(state, id, guid, effect) do
    if InstanceRules.difficulty_name(get_in(state, [:zone_data, :instance, :difficulty])) ==
         :veteran do
      for {objective_id, ^id} <- ObjectiveRules.prime_event_success_objectives(),
          reduce: state,
          do: (state -> effect.(state, {:quest_advance, guid, objective_id, 1}))
    else
      state
    end
  end

  defp log_transitions(state, id, transitions) do
    Enum.each(transitions, fn
      {:objective, oid, status, count} when status in [:succeeded, :failed, :active] ->
        Logger.debug("[PublicEvent] #{id} objective #{oid} #{status} (#{count})")

        :telemetry.execute([:bezgelor, :public_event, :objective], %{count: 1}, %{
          event_id: id,
          objective_id: oid,
          status: status
        })

      {:phase, phase} ->
        # An expedition's next room (event stream: expedition.phase).
        if match?(%{scope: :instance}, get(state).events[id] && get(state).events[id].definition) do
          Bezgelor.Events.emit(:expedition_phase, %{
            event_id: id,
            phase: phase,
            world_id: state.zone_id,
            instance_id: state.instance_id
          })
        end

      _ ->
        :ok
    end)

    state
  end

  # How long the event rests now. One that a passer-by only woke rests for its `untouched_cooldown_ms`, where it has one.
  defp rest_ms(%PublicEvent{definition: d} = event) do
    rest = Map.get(d, :cooldown_ms, 60_000)
    untouched = Map.get(d, :untouched_cooldown_ms)
    if untouched != nil and not PublicEvent.touched?(event), do: untouched, else: rest
  end

  # The event ended: its record goes to the history (off the zone process),
  # the cooldown starts, and the summary is kept for scripts and the portal.
  defp finished(state, id, transitions) do
    pe = get(state)
    event = pe.events[id]
    meta = Map.get(pe.meta, id, %{})
    {:finished, result} = Enum.find(transitions, &match?({:finished, _}, &1))
    now = now()

    Logger.info("[PublicEvent] #{name(id)} (#{id}) finished: #{result}",
      zone_id: state.zone_id,
      public_event_id: id
    )

    :telemetry.execute(
      [:bezgelor, :public_event, :ended],
      %{duration: PublicEvent.elapsed(event, now), participants: map_size(event.participants)},
      %{
        event_id: id,
        result: result,
        zone_id: state.zone_id
      }
    )

    record_run(state, event, meta, result, now)
    state = forget_run_units(state, event)
    cooldown = rest_ms(event)
    # (a finished event holds no units: its own are despawned or were never the event's)
    summary =
      event
      |> Map.put(:units, %{})
      |> PublicEvent.summary(now)
      |> Map.put(:finished_at, DateTime.utc_now())

    runs =
      case {Map.get(pe.runs, id), event.definition |> Map.get(:seed)} do
        {%{seed: _} = r, _} -> Map.put(pe.runs, id, %{r | plays: Map.get(r, :plays, 1) + 1})
        {nil, seed} when is_integer(seed) -> Map.put(pe.runs, id, %{seed: seed, plays: 1})
        _ -> pe.runs
      end

    put(state, %{
      pe
      | events: Map.delete(pe.events, id),
        meta: Map.delete(pe.meta, id),
        runs: runs,
        empty_since: Map.delete(pe.empty_since, id),
        cooldowns: Map.put(pe.cooldowns, id, now + cooldown),
        last: pe.last |> Map.put(id, summary) |> trim_last()
    })
  end

  # A unit counts once for a player and an objective until its next life (`Zone.Instance`, `event_units`). The
  # units of a run that draws its stations (the SuperMall) stand on for the next run, which counts them
  # again: when such a run ends, what its objectives recorded is forgotten. Other events keep their records.
  defp forget_run_units(state, %{definition: %{run: %{}}, objectives: objectives}) do
    ids = Map.keys(objectives)

    units =
      Map.new(Map.get(state, :event_units, %{}), fn {guid, records} ->
        {guid, Enum.reject(records, fn {what, _key, _expires} -> what in ids end)}
      end)

    Map.put(state, :event_units, units)
  end

  defp forget_run_units(state, _event), do: state

  defp trim_last(last) when map_size(last) <= @max_last, do: last

  defp trim_last(last),
    do:
      last
      |> Enum.sort_by(fn {_id, s} -> s.finished_at end, {:desc, DateTime})
      |> Enum.take(@max_last)
      |> Map.new()

  defp record_run(state, event, meta, result, now) do
    if Application.get_env(:bezgelor_world, :public_event_history, true) and
         Map.get(event.definition, :scope) != :script and
         not Map.get(event.template, :synthetic, false) do
      finished_at = DateTime.utc_now()
      started_at = Map.get(meta, :started_at, finished_at)

      attrs = %{
        event_id: event.id,
        world_id: state.zone_id,
        instance_id: state.instance_id,
        result: to_string(if(result in [:success, :failure, :reset], do: result, else: :stopped)),
        started_by: to_string(Map.get(meta, :started_by, :script)),
        started_at: started_at,
        finished_at: finished_at,
        duration_ms: PublicEvent.elapsed(event, now),
        participants: map_size(event.participants),
        objectives:
          Map.new(event.objectives, fn {oid, o} ->
            {to_string(oid), %{"status" => to_string(o.status), "count" => o.count}}
          end)
      }

      participations =
        for {cid, p} <- event.participants, is_integer(cid) do
          contribution = trunc(Map.get(p.stats, :contributions, 0))

          %{
            character_id: cid,
            result: attrs.result,
            tier: if(result == :success, do: PublicEvent.tier(event, contribution), else: 0),
            contribution: contribution,
            stats: Map.new(p.stats, fn {k, v} -> {to_string(k), trunc(v)} end)
          }
        end

      Task.start(fn ->
        try do
          case BezgelorDb.PublicEvents.record_run(attrs, participations) do
            {:ok, _} ->
              :ok

            error ->
              Logger.warning(
                "[PublicEvent] History of #{event.id} not written: #{inspect(error, limit: 5)}"
              )
          end
        rescue
          error ->
            Logger.warning(
              "[PublicEvent] History of #{event.id} not written: #{Exception.message(error)}"
            )
        catch
          kind, reason ->
            Logger.warning(
              "[PublicEvent] History of #{event.id} not written: #{inspect({kind, reason}, limit: 5)}"
            )
        end
      end)
    end
  rescue
    error ->
      Logger.warning(
        "[PublicEvent] History of #{event.id} not written: #{Exception.message(error)}"
      )
  end

  # -- units ----------------------------------------------------------------------------

  # The definition's static units near the anchor become the event's units
  # (a boss spawned later by a script is found on a later tick).
  defp tag_static_units(state, id, effect) do
    pe = get(state)

    # Only while some unit objective has no unit yet: the scan of the zone's
    # creatures stops once the event has its units.
    with %PublicEvent{status: :active} = event <- pe.events[id],
         defs = Map.get(event.definition, :units, []),
         tagged = MapSet.new(Map.values(event.units), & &1.objective),
         [_ | _] = defs <- Enum.reject(defs, &MapSet.member?(tagged, &1.objective)),
         {_, _, _} = anchor <- pe.meta[id][:anchor] do
      r = radius(event.template, event.definition) * 2

      Enum.reduce(defs, state, fn %{objective: oid, creature_ids: cids}, state ->
        state
        |> find_creatures(cids, anchor, r)
        |> Enum.reject(&Map.has_key?(get(state).events[id].units, &1.entity.guid))
        |> Enum.reduce(state, fn c, state ->
          unit = %{
            creature_id: c.entity.creature_id,
            health: c.entity.health,
            max_health: c.entity.max_health,
            spawned: false
          }

          with_event(state, id, effect, fn e, _now ->
            PublicEvent.add_unit(e, c.entity.guid, oid, unit)
          end)
        end)
      end)
    else
      _ -> state
    end
  end

  defp find_creatures(state, creature_ids, anchor, radius) do
    state.zone_creatures.creatures
    |> Map.values()
    |> Enum.filter(fn c ->
      c.entity.creature_id in creature_ids and (c.entity.health || 0) > 0 and
        Map.get(c[:ai] || %{}, :state) != :dead and distance(c.entity.position, anchor) <= radius
    end)
  end

  # A ring of units round the anchor stands on the terrain under each of its points, not at the anchor's
  # height: the ground falls and rises over a 35 m ring (Pikefall Expedition: 3.4 m), and a unit above it
  # hangs in the air until it moves and the chase puts it down. Where the map has no terrain, or its
  # height is more than `@ring_snap` m from the anchor's (a cliff, a cave), the anchor's height stays.
  @ring_snap 10.0

  defp ground_y(world_id, x, z, fallback) do
    case BezgelorData.Terrain.height_at(world_id, x, z) do
      h when is_number(h) and abs(h - fallback) <= @ring_snap -> h * 1.0
      _ -> fallback
    end
  end

  defp spawn_units(state, id, objective_id, spec, effect) do
    pe = get(state)

    case pe.meta[id][:anchor] do
      {ax, ay, az} ->
        {ox, oy, oz} = spec.offset
        {cx, cy, cz} = {ax + ox, ay + oy, az + oz}
        count = spec.count

        Enum.reduce(0..(count - 1)//1, state, fn i, state ->
          angle = 2 * :math.pi() * i / max(count, 1)
          r = if count == 1, do: 0.0, else: spec.radius
          {x, z} = {cx + r * :math.cos(angle), cz + r * :math.sin(angle)}
          position = {x, ground_y(state.zone_id, x, z, cy), z}

          spawn_one(state, id, objective_id, spec, position, effect)
        end)

      _ ->
        Logger.warning("[PublicEvent] #{id}: no anchor to spawn #{spec.creature_id} at")
        state
    end
  end

  # A unit of the creature the event's objective brings already stands where it would go (the zone's own spawn, a quest's
  # designed one within `PublicEvent.twin_radius/0`): it becomes the objective's unit instead of a second copy of it on
  # the same spot, so one use of it counts for the event and for the quest alike (#2358).
  defp spawn_one(state, id, objective_id, spec, position, effect) do
    case PublicEvent.twin(standing_units(state, id), spec, position) do
      guid when is_integer(guid) ->
        claim_unit(state, id, objective_id, guid, effect)

      nil ->
        spawn_own_unit(state, id, objective_id, spec, position, effect)
    end
  end

  defp spawn_own_unit(state, id, objective_id, spec, position, effect) do
    case ScriptHooks.spawn_unit(state, spec.creature_id, position, %{aggro: spec.aggro}, effect) do
      {state, nil} ->
        state

      {state, guid} ->
        c = state.zone_creatures.creatures[guid]

        unit = %{
          creature_id: spec.creature_id,
          health: c && c.entity.health,
          max_health: c && c.entity.max_health,
          spawned: true
        }

        with_event(state, id, effect, fn e, _now ->
          PublicEvent.add_unit(e, guid, objective_id, unit)
        end)
    end
  end

  # The living units of the zone `[ {guid, creature_id, position} ]`, without the ones this event already holds.
  defp standing_units(state, id) do
    taken =
      case get(state).events[id] do
        nil -> MapSet.new()
        event -> for {guid, _} <- event.units, into: MapSet.new(), do: guid
      end

    for {guid, c} <- state.zone_creatures.creatures,
        (c.entity.health || 0) > 0,
        not Map.get(c, :despawned, false),
        Map.get(c[:ai] || %{}, :state) != :dead,
        not MapSet.member?(taken, guid),
        do: {guid, c.entity.creature_id, c.entity.position}
  end

  # The unit the zone already had is the objective's: it stays when the event ends (the event did not spawn it).
  defp claim_unit(state, id, objective_id, guid, effect) do
    case state.zone_creatures.creatures[guid] do
      nil ->
        state

      c ->
        unit = %{
          creature_id: c.entity.creature_id,
          health: c.entity.health,
          max_health: c.entity.max_health,
          spawned: false
        }

        with_event(state, id, effect, fn e, _now ->
          PublicEvent.add_unit(e, guid, objective_id, unit)
        end)
    end
  end

  # -- views ----------------------------------------------------------------------------

  @doc """
  For scripts and tests: event id => `%{status, phase, objectives: %{id =>
  count}}`, the running events and the last result of finished ones.
  """
  def summaries(state) do
    pe = get(state)
    now = now()
    running = Map.new(pe.events, fn {id, e} -> {id, PublicEvent.summary(e, now)} end)
    Map.merge(pe.last, running)
  end

  @doc """
  What prerequisite types 117 and 118 read about a player (`Spell.Prerequisite`):
  `:public_events`, the ids of the running events the player is in, and
  `:public_event_objectives`, objective id => PublicEventStatus code (0 Inactive,
  1 Active, 2 Succeeded, 3 Failed) for the objectives of those events. The
  client knows exactly the events it was told about (it reads a status of 0 for
  an objective of any other event). Type 120 reads `:public_event_teams`, event
  id => the team the player joined (the `PublicEventTeamId` of its
  ServerPublicEventStart), for the active events the player is in; type 123 reads
  `:public_event_objective_counts`, objective id => its count, for those active events.
  """
  @spec unit_view(map(), non_neg_integer()) :: %{
          public_events: MapSet.t(),
          public_event_objectives: map(),
          public_event_teams: %{non_neg_integer() => non_neg_integer()},
          public_event_objective_counts: %{non_neg_integer() => non_neg_integer()}
        }
  def unit_view(state, guid) do
    mine = for {id, e} <- get(state).events, PublicEvent.member?(e, guid), do: {id, e}

    %{
      public_events: MapSet.new(mine, &elem(&1, 0)),
      public_event_objectives:
        for(
          {_id, e} <- mine,
          {oid, o} <- e.objectives,
          into: %{},
          do: {oid, status_code(o.status)}
        ),
      public_event_teams:
        for(
          {id, e} <- mine,
          PublicEvent.active?(e),
          team = PublicEvent.team_of(e, guid),
          into: %{},
          do: {id, team}
        ),
      # Type 123: the count of each objective of the active events the player is in.
      public_event_objective_counts:
        for(
          {_id, e} <- mine,
          PublicEvent.active?(e),
          {oid, o} <- e.objectives,
          into: %{},
          do: {oid, o.count}
        )
    }
  end

  @doc """
  The area of a defined event whose members are the players near it: `{anchor, join_radius, leave_radius}`. A
  player inside `join_radius` of the anchor joins the running event, a member leaves beyond `leave_radius`. `nil`
  for an event the server doesn't define, has no anchor for, or whose members are the whole instance or zone.
  The quest data test reads it to keep a "not in event" quest's giver outside its event's area.
  """
  @spec area(non_neg_integer()) :: {{float(), float(), float()}, float(), float()} | nil
  def area(id) do
    with %{} = d <- Map.get(Definitions.all(), id),
         :area <- Map.get(d, :scope, :area),
         %{} = template <- Data.template(id),
         {_, _, _} = anchor <- anchor(template, d) do
      r = radius(template, d)
      {anchor, r, r * @leave_margin}
    else
      _ -> nil
    end
  end

  defp status_code(:inactive), do: 0
  defp status_code(:active), do: 1
  defp status_code(:succeeded), do: 2
  defp status_code(:failed), do: 3

  @doc "For the portal: running events with names, members and objectives, and recently finished ones."
  def list(state) do
    pe = get(state)
    now = now()

    running =
      for {id, e} <- pe.events do
        meta = Map.get(pe.meta, id, %{})

        PublicEvent.summary(e, now)
        |> Map.merge(%{
          name: name(id),
          started_by: Map.get(meta, :started_by),
          started_at: Map.get(meta, :started_at),
          members_list:
            for {guid, cid} <- e.members do
              p = e.participants[cid]

              %{
                guid: guid,
                character_id: cid,
                name: p && p.name,
                contribution: PublicEvent.contribution(e, cid)
              }
            end
        })
      end

    defined =
      for {id, d} <- pe.definitions do
        %{
          id: id,
          name: name(id),
          start: d.start.kind,
          cooldown_until_ms: max(Map.get(pe.cooldowns, id, now) - now, 0),
          next_timer_ms: if(t = pe.next_timer[id], do: max(t - now, 0)),
          active: Map.has_key?(pe.events, id)
        }
      end

    %{
      running: running,
      defined: Enum.sort_by(defined, & &1.id),
      finished:
        pe.last
        |> Enum.map(fn {id, s} -> Map.put(s, :name, name(id)) end)
        |> Enum.sort_by(& &1.finished_at, {:desc, DateTime})
    }
  end

  # -- helpers ----------------------------------------------------------------------------

  defp anchor(template, definition) do
    case Map.get(definition || %{}, :anchor) do
      {_, _, _} = a -> a
      _ -> location_position(template)
    end
  end

  defp location_position(%{location: loc} = t) when loc > 0,
    do: wl_position(loc) || objective_position(t)

  defp location_position(t), do: objective_position(t)

  defp objective_position(%{objectives: objectives}) do
    Enum.find_value(objectives, fn o -> o.location > 0 && wl_position(o.location) end)
  end

  defp objective_position(_), do: nil

  defp wl_position(loc) do
    case BezgelorData.get_world_location(loc) do
      {:ok, wl} -> {wl.position0 / 1, wl.position1 / 1, wl.position2 / 1}
      _ -> nil
    end
  end

  defp radius(template, definition) do
    case Map.get(definition || %{}, :radius) do
      r when is_number(r) ->
        r

      _ ->
        location_radius =
          case Map.get(template, :location, 0) > 0 &&
                 BezgelorData.get_world_location(template.location) do
            {:ok, %{radius: r}} when is_number(r) -> r * 2
            _ -> 0.0
          end

        max(location_radius, Definitions.default_radius())
    end
  end

  # Those of `guids` whose client is past its arrival: only they start an event (Zone.Arrival).
  defp arrived(state, guids),
    do: Enum.reject(guids, &BezgelorWorld.Zone.Arrival.arriving?(state.player_info[&1]))

  defp players_near(state, anchor, radius) do
    for {guid, _info} <- state.player_info,
        %Entity{position: p} <- [state.entities[guid]],
        p != nil and distance(p, anchor) <= radius,
        do: guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp distance(_, _), do: :infinity

  defp zone_and_parents(zone_id, depth \\ 0)
  defp zone_and_parents(nil, _), do: []
  defp zone_and_parents(0, _), do: []
  defp zone_and_parents(_zone_id, 16), do: []

  defp zone_and_parents(zone_id, depth) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zone_and_parents(parent, depth + 1)]

      _ ->
        [zone_id]
    end
  end

  defp send_to(state, guid, packet) do
    with %{connection: conn} <- state.player_info[guid], do: send_packet(conn, packet)
  end

  defp send_packet(conn, %module{} = packet),
    do: Connection.send_packet(conn, module.opcode(), encode(packet))

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  @doc "An event's name."
  def name(id), do: Data.name(id)

  defp now, do: System.monotonic_time(:millisecond)
end
