defmodule BezgelorWorld.Zone.PublicEvents do
  @moduledoc """
  The public events of one zone instance (kept in its state as
  `public_events`; NexusForever `PublicEventManager`, one per map): starts
  them (by proximity, timer, zone entry, a script, a GM or the portal), keeps
  their members (the players in the event's area: ServerPublicEventStart on
  joining, ServerPublicEventLeave on leaving; a member stays while it stands in
  the circle of a step that has opened), feeds them the zone's kills,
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

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards, Run}
  alias BezgelorWorld.Instances.Rules, as: InstanceRules
  alias BezgelorWorld.Loot.{BossBagDelivery, BossBags, DecorFinds}
  alias BezgelorWorld.Quest.{ContentSteps, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, EventFoes, PlayerQuests, ScriptHooks}

  @tick_ms 1_000
  @leave_margin 1.25
  @max_last 20
  @boss_bags Map.from_keys(BossBags.events(), true)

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

        definition =
          Definitions.for_difficulty(
            Map.get(pe.definitions, id) || Definitions.get(id),
            difficulty(state)
          )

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

  # `:normal` or `:veteran`: the difficulty of the zone's instance (an open world is normal).
  defp difficulty(state),
    do: InstanceRules.difficulty_name(get_in(state, [:zone_data, :instance, :difficulty]))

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

  # A lost fight: what was earned in it is gone (`PublicEvent.start_over/1`).
  def script_op(state, :start_over, id, _arg, effect),
    do: with_event(state, id, effect, fn e, _now -> {PublicEvent.start_over(e), []} end)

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
      |> fit_resting_units(id, effect)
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
    waiting = &waiting?(state, &1, d.id)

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

  defp waiting?(state, guid, id) do
    case state.player_info[guid] do
      %{quests: %QuestLog{} = log} -> QuestLog.waiting_for_event?(log, id)
      _ -> false
    end
  end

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
    case get(state).events[id] do
      nil ->
        state

      event ->
        {event, there} = by_turns(event, presence(state, event))
        presence = Map.new(there, fn {oid, guids} -> {oid, length(guids)} end)
        {event, out} = PublicEvent.tick(event, now, presence)
        {event, vote_out} = PublicEvent.vote_tick(event, now)
        state = state |> put_event(id, event) |> apply_out(id, out ++ vote_out, effect)
        idle_check(state, id, now, effect)
    end
  end

  # Whom the script names (`scope: :script`) is where the event's gather objectives want them.
  defp presence(_state, %{definition: %{scope: :script}} = event) do
    for {oid, %{def: %{type: :participants_in_trigger_volume}}} <- event.objectives,
        into: %{},
        do: {oid, Map.keys(event.members)}
  end

  # The members within an objective's WorldLocation2 radius (ParticipantsInTriggerVolume), by objective.
  defp presence(state, event) do
    enter = Map.get(event.definition, :enter, [])
    enter_zones = enter_zones(event.definition)
    zones = get(state).zones

    for {oid, %{status: :active, def: %{type: type, location: loc}}} <- event.objectives,
        type == :participants_in_trigger_volume or oid in enter,
        {center, r} <- circle_of(event.definition, oid, loc),
        into: %{} do
      # For an objective of `enter_zones` a member inside that WorldZone (as its client last reported it) is there too.
      zone = enter_zones[oid]

      {oid,
       for {guid, _} <- event.members,
           (zone != nil and zone in zone_and_parents(zones[guid])) or
             near?(state.entities[guid], center, r) do
         guid
       end}
    end
  end

  # An objective's circle `[{center, radius}]`, `[]` without a place (the definition's radius where it gives one, `radii`).
  defp circle_of(definition, oid, loc) do
    radius = Map.get(definition, :radii, %{})[oid]

    for {center, wl_radius} <- area_of(loc, Map.get(definition, :centers, %{})[oid]),
        do: {center, radius || max(wl_radius || 0.0, 5.0)}
  end

  defp near?(%Entity{position: p}, center, r), do: distance(p, center) <= r
  defp near?(_entity, _center, _r), do: false

  # The gather objectives of the definition's `by_turns`: whoever has been in the area since the step opened counts, for as
  # long as they are in the event, so a group that passes the spot one after the other is through as well.
  defp by_turns(event, there) do
    event.definition
    |> Map.get(:by_turns, [])
    |> Enum.filter(&Map.has_key?(there, &1))
    |> Enum.reduce({event, there}, fn oid, {event, there} ->
      o = event.objectives[oid]

      been =
        Enum.filter(Map.get(o, :been, []), &Map.has_key?(event.members, &1))
        |> Enum.concat(there[oid])
        |> Enum.uniq()

      objectives = Map.put(event.objectives, oid, Map.put(o, :been, been))
      {%{event | objectives: objectives}, Map.put(there, oid, been)}
    end)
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
        if PublicEvent.attended?(event) and not only_bystanders?(state, id, event),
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

  # Every member is a bystander (`bystander?/5`; the contribution uncut: less than a point is one too).
  defp only_bystanders?(state, id, event) do
    Enum.all?(event.members, fn {guid, character_id} ->
      contribution = get_in(event.participants, [character_id, :stats, :contributions]) || 0
      bystander?(state, id, event, guid, contribution)
    end)
  end

  # -- members ----------------------------------------------------------------------------

  # Players in the event's area join (ServerPublicEventStart); members who
  # moved well out of it leave (ServerPublicEventLeave, LeftArea), unless they
  # stand at a step of the event (`at_step?/4`).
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
        for guid <- players_near(state, anchor, r) ++ returning(state, event),
            not PublicEvent.member?(event, guid),
            uniq: true,
            do: guid

      leaving =
        for {guid, _} <- event.members,
            match?(%Entity{}, state.entities[guid]),
            distance(state.entities[guid].position, anchor) > r * @leave_margin,
            not at_step?(event, opened(event), state.entities[guid].position),
            do: guid

      gone = for {guid, _} <- event.members, not Map.has_key?(state.player_info, guid), do: guid

      state = Enum.reduce(joining, state, &join(&2, id, &1, effect))
      state = Enum.reduce(leaving, state, &leave(&2, id, &1, :left_area, effect))
      Enum.reduce(gone, state, &leave(&2, id, &1, :logout, effect))
    else
      _ -> state
    end
  end

  # An event's steps can lie outside its area (The Iceblood Coven's last room is 569 units from its entrance, its area
  # 300): the circle the client gives a step counts as the event's too, from the step's opening to the event's end.
  # `scale` shrinks the circles for somebody who comes back, so nobody leaves and joins in turn on the edge.
  defp at_step?(event, objective_ids, position, scale \\ 1.0) do
    Enum.any?(objective_ids, fn oid ->
      with %{def: %{location: loc}} <- event.objectives[oid],
           [{center, r}] <- circle_of(event.definition, oid, loc) do
        distance(position, center) <= r * scale
      else
        _ -> false
      end
    end)
  end

  defp opened(event), do: for({oid, %{status: s}} <- event.objectives, s != :inactive, do: oid)

  # Players who took part in this run before (a lost connection, a death) and stand at a step again. Nobody else
  # joins at a step: a passer-by at one far from the entrance is not drawn into the event.
  defp returning(state, event) do
    for {guid, %{character: c}} <- state.player_info,
        not PublicEvent.member?(event, guid),
        Map.has_key?(event.participants, Map.get(c, :id) || guid),
        %Entity{position: p} <- [state.entities[guid]],
        at_step?(event, opened(event), p, 1 / @leave_margin),
        do: guid
  end

  # A member the event holds only by a step's circle, away from its area, who added nothing to it and is not at its
  # last step either (a healer of the last fight is): it took no part, so the event's end pays it nothing, and it does
  # not keep the event from its idle reset.
  defp bystander?(state, id, %PublicEvent{} = event, guid, contribution) when contribution <= 0 do
    with {_, _, _} = anchor <- get(state).meta[id][:anchor],
         :area <- Map.get(event.definition, :scope, :area),
         %Entity{position: p} <- state.entities[guid] do
      last = event.definition |> Map.get(:sequence, []) |> List.last() |> List.wrap()

      distance(p, anchor) > radius(event.template, event.definition) * @leave_margin and
        at_step?(event, opened(event), p) and not at_step?(event, last, p)
    else
      _ -> false
    end
  end

  defp bystander?(_state, _id, _event, _guid, _contribution), do: false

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

  @doc "The ids of the zone's events `guid` is a member of."
  @spec joined(map(), non_neg_integer()) :: [non_neg_integer()]
  def joined(state, guid),
    do: for({id, event} <- get(state).events, PublicEvent.member?(event, guid), do: id)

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
        # (the kill comes before its own hit is reported, `creature_damaged/5`: a first hit that kills counts for the
        # next unit too)
        state =
          if killer && Map.has_key?(get(state).events[id].units, guid),
            do: state |> join(id, killer, effect) |> solo_hit(id, killer, guid),
            else: state

        state = note_fighters(state, id, guid, killer)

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

  # Who took part in the kill of an event's unit, for an event whose medal asks (`medal: :took_part`): the creature knows
  # who hit it and who healed or shielded those it fought (`CreatureCombat.took_part?/2`), so nothing is counted during
  # the fight. Wherever they are on the map, dead or alive; and those who left it during the fight: a wake at a Holo-Crypt
  # is a change of world, and a lost connection is no reason to go without.
  defp note_fighters(state, id, guid, killer) do
    with %PublicEvent{definition: %{medal: :took_part}, units: %{^guid => _}} = event <-
           get(state).events[id] do
      dead = state.zone_creatures.creatures[guid]

      fighters =
        fighters(
          state,
          &(&1 == killer or CreatureCombat.took_part_with_adds?(dead, &1))
        )

      put_event(
        state,
        id,
        PublicEvent.took_part_in_kill(event, fighters, &one_of_each_account(state, &1))
      )
    else
      _ -> state
    end
  end

  @doc """
  Who took part in a fight on this map, `%{character id => unit id}`, where `part?` says so of a unit id: who is here, dead
  or alive, and who has left it since (their unit id is the one they left with).
  """
  @spec fighters(map(), (non_neg_integer() -> boolean())) :: %{integer() => non_neg_integer()}
  def fighters(state, part?) do
    here =
      for {player, %{character: %{id: cid}}} when is_integer(cid) <- state.player_info,
          part?.(player),
          into: %{},
          do: {cid, player}

    away =
      for {cid, player} <- Map.get(state, :left_ids, %{}),
          not is_map_key(state.player_info, player),
          part?.(player),
          into: %{},
          do: {cid, player}

    Map.merge(away, here)
  end

  @doc """
  Of `fighters/2` one for each account: a kill's reward goes once to it, to the character who was there last, that is who
  is on the map, else who left it last. (A character whose account is not known counts for itself.)
  """
  @spec one_of_each_account(map(), %{integer() => non_neg_integer()}) :: %{integer() => non_neg_integer()}
  def one_of_each_account(state, fighters) do
    fighters
    |> Enum.group_by(fn {cid, player} -> account(state, cid, player) end)
    |> Map.new(fn {_account, characters} -> Enum.max_by(characters, &last_there(state, &1)) end)
  end

  defp account(state, cid, player) do
    case {state.player_info[player], get_in(state, [:left_accounts, cid])} do
      {%{character: %{account_id: account}}, _left} when is_integer(account) -> account
      {_player, {account, _when}} -> account
      _ -> {:character, cid}
    end
  end

  defp last_there(state, {cid, player}) do
    case get_in(state, [:left_accounts, cid]) do
      _ when is_map_key(state.player_info, player) -> {1, 0}
      {_account, left} -> {0, left}
      nil -> {-1, 0}
    end
  end

  # The creature id of the unit whose script called creature `guid` into its fight (`add_of`), if one did.
  defp called_by(state, guid) do
    creatures = state.zone_creatures.creatures

    with %{spawn_def: %{add_of: caller}} <- creatures[guid],
         %{entity: %Entity{creature_id: id}} <- creatures[caller],
         do: id,
         else: (_ -> nil)
  end

  @doc "A creature died and nobody killed it: an event that asks to keep it alive has lost it (`PublicEvent.unit_lost/3`)."
  def creature_lost(state, %Entity{guid: guid}, effect) do
    for {id, %{units: %{^guid => _}}} <- get(state).events, reduce: state do
      state -> with_event(state, id, effect, &PublicEvent.unit_lost(&1, guid, &2))
    end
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

        state = state |> hit(id, attacker, target) |> solo_hit(id, attacker, target)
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

  # A veteran twin counts for its normal row's TargetGroups (`BezgelorData.Instances.normal_rows/1`). A group may name
  # its creatures by their faction, as a quest's kill group does: the Offensive Overgrowth of "Burn away the overgrowth"
  # (objective 2281, group 8262, faction 978).
  defp target_groups(creature_id) do
    [creature_id | BezgelorData.Instances.normal_rows(creature_id)]
    |> Enum.flat_map(&(Relations.target_groups(&1) ++ Relations.faction_groups(&1)))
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

  @doc """
  Player `guid` used the unit `unit_id` of `creature_id`: the virtual items it yields to the running events
  (`virtual_yields/2`) as `{state, items to drop}`. A CollectableUnit that a definition names as a source (`yields`:
  Pikefall's Expedition Supplies) puts its item into the player's hands at once, and the client flies it to them, as on
  film (https://www.youtube.com/watch?v=5VRInZDbvcs&t=530); any other unit leaves it as loot.
  """
  def virtual_used(state, guid, creature_id, unit_id, effect) do
    items = virtual_yields(state, creature_id)

    if items != [] and handed_over?(state, creature_id) do
      state =
        Enum.reduce(items, state, fn item, state ->
          send_to(state, guid, PlayerQuests.virtual_flight(unit_id, guid, item, 1))
          virtual_picked_up(state, guid, item, 1, effect)
        end)

      {state, []}
    else
      {state, items}
    end
  end

  defp handed_over?(state, creature_id) do
    Enum.any?(get(state).events, fn {_id, event} ->
      event.definition |> Map.get(:yields, %{}) |> Map.values() |> Enum.any?(&(creature_id in &1))
    end) and PlayerQuests.collectable_unit?(creature_id)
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

  @doc """
  Of `objectives` (ids, and the other things `Zone.ActivityHooks.crediting/4` gives), those of the running events that
  count every use of a unit (`each_use` in the definition).
  """
  @spec each_use(map(), [term()]) :: [non_neg_integer()]
  def each_use(_state, []), do: []

  def each_use(state, objectives) do
    for event <- Map.values(get(state).events),
        id <- Map.get(event.definition, :each_use, []),
        id in objectives,
        do: id
  end

  @doc """
  Of the objectives `ids`, those a unit counts for once for the whole group: of an event that takes in its whole
  instance (`scope: :instance`), a checklist of units to use (type 4) when the unit is an entry of it (`entry`, its
  QuestChecklistIdx, 0 to 31), and the ones the definition names (`once_for_group`).
  """
  @spec once_for_group(map(), [non_neg_integer()], term()) :: [non_neg_integer()]
  def once_for_group(_state, [], _entry), do: []

  def once_for_group(state, ids, entry) do
    entry? = is_integer(entry) and entry in 0..31

    for {_event_id, %{status: :active, definition: %{scope: :instance} = definition} = event} <-
          get(state).events,
        id <- ids,
        %{def: %{type: type}} <- [event.objectives[id]],
        id in Map.get(definition, :once_for_group, []) or
          (entry? and type == :activate_target_group_checklist),
        do: id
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
    {out, late} = Enum.split_with(out, &(not own_reward?(state, id, &1)))

    {state, transitions} =
      Enum.reduce(out, {state, []}, fn item, {state, ts} ->
        apply_item(state, id, item, ts, effect)
      end)

    transitions = Enum.reverse(transitions)
    state = log_transitions(state, id, transitions)
    state = ScriptHooks.public_event_transitions(state, id, transitions, effect)

    {state, _} =
      Enum.reduce(late, {state, []}, fn item, {state, ts} ->
        apply_item(state, id, item, ts, effect)
      end)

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
    event = get(state).events[id]
    definition = (event && event.definition) || %{}
    state = success_spell(state, guid, Map.get(definition, :success_spell), effect)

    if match?(%{no_reward: true}, definition) or bystander?(state, id, event, guid, contribution),
      do: {state, ts},
      else:
        pay_reward(
          state,
          id,
          guid,
          character_id,
          tier,
          contribution,
          ts,
          effect,
          not match?(%{no_pay: true}, definition)
        )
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

  # The blessing an event leaves on its members (`success_spell` of its definition): each casts it on itself,
  # unless it still has it from an earlier run.
  defp success_spell(state, guid, spell4_id, effect) when is_integer(spell4_id) do
    auras = get_in(state.player_info, [guid, :auras]) || %{}

    if Enum.any?(auras, fn {_, aura} -> Map.get(aura, :spell4_id) == spell4_id end),
      do: state,
      else:
        effect.(
          state,
          {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
        )
  end

  defp success_spell(state, _guid, _none, _effect), do: state

  # A world boss's bag for who took part and is not on the map when it falls: by mail (`note_fighters/4`). It is all they
  # get: experience, currencies and quest steps are the zone's to give, and they are not in it.
  defp pay_reward(state, id, guid, character_id, tier, _contribution, ts, _effect, true)
       when tier > 0 and not is_map_key(state.player_info, guid) and is_map_key(@boss_bags, id) do
    world_id = state.zone_id
    instance = get_in(state, [:zone_data, :instance])

    BossBagDelivery.to_absent(character_id, kill(state, id), fn character ->
      rand = &:rand.uniform/0
      level = character.level || 1

      boss_bag(id, tier, level, character, rand) ||
        event_gear(tier, level, character, world_id, instance, rand)
    end)

    {state, ts}
  end

  # (`pays?` false: the credit alone, `no_pay` of the definition)
  defp pay_reward(state, id, guid, character_id, tier, contribution, ts, effect, pays?) do
    level = (state.entities[guid] && state.entities[guid].level) || 1
    event = get(state).events[id]
    paid_level = Rewards.pay_level(level, (event && event.definition) || %{})
    character = state.player_info |> Map.get(guid, %{}) |> Map.get(:character, %{})
    class = Map.get(character, :class)
    instance = get_in(state, [:zone_data, :instance])
    kind = ContentSteps.content_kind(id, instance)
    looter = BezgelorWorld.Loot.Roller.looter(character)
    # (the process's own generator, unless a test build has fixed the loot seed: BezgelorWorld.Loot.Seed)
    rand = BezgelorWorld.Loot.Seed.rand({:event_reward, id, class})
    place = BezgelorWorld.Loot.Place.of_reward(state.zone_id, instance)

    # A world boss gives the bag of that boss to everybody of its level who took part (`BossBagDelivery`).
    bag = boss_bag(id, tier, level, character, rand)

    {pay, gear} =
      case own_rewards(state, id, tier) do
        [] ->
          # A veteran expedition gives an item of its own in place of the open world's.
          gear =
            with nil <- bag && [],
                 [] <- Rewards.expedition_item(kind, tier, state.zone_id, instance, looter, rand),
                 do: event_gear(tier, paid_level, character, state.zone_id, instance, rand)

          {Rewards.for_event(tier, paid_level), gear}

        # An event with a reward of its own pays no credits beside it, but the experience.
        rewards ->
          {Rewards.experience(tier, paid_level), Rewards.own(rewards, paid_level, looter, rand, place)}
      end

    # Housing decor of the content's end chest, and an expedition's supplies (Loot.DecorFinds).
    decor =
      DecorFinds.event(id, BezgelorWorld.Loot.Seed.rand({:event_decor, id, class})) ++
        DecorFinds.expedition(
          kind,
          state.zone_id,
          tier
        )

    actions = if pays?, do: pay ++ Rewards.told(gear) ++ decor, else: []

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

    state = if pays?, do: effect.(state, {:reward, guid, actions}), else: state

    if pays? && bag do
      packets = BossBagDelivery.to_bags(character_id, kill(state, id), bag)

      with %{connection: conn} <- state.player_info[guid],
           do: Enum.each(packets, &send_packet(conn, &1))
    end

    # The group finder's bonus of the reward rotation, once per rotation (Rewards.Rotations), told when it is saved.
    with true <- pays?,
         %{character: %{account_id: account_id}, connection: conn} when is_integer(account_id) <-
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

  defp boss_bag(id, tier, level, %{class: class} = character, rand)
       when tier > 0 and is_integer(class),
       do:
         BossBags.reward(
           id,
           %{class: class, faction_id: Map.get(character, :faction_id), level: level},
           rand
         )

  defp boss_bag(_id, _tier, _level, _character, _rand), do: nil

  # A piece of the open world's gear for the medal.
  defp event_gear(tier, level, character, world_id, instance, rand) do
    looter = BezgelorWorld.Loot.Roller.looter(character)

    Rewards.loot(
      :event,
      tier,
      level,
      looter,
      rand,
      BezgelorWorld.Loot.Place.of_reward(world_id, instance)
    )
  end

  defp event_level(state, id) do
    with %{definition: definition} <- get(state).events[id], do: Map.get(definition, :level)
  end

  # Which kill it was, for the log and the mail.
  defp kill(state, id),
    do: %{event_id: id, name: name(id), began: get(state).meta[id][:started_at]}

  # A reward of the event's own comes after what its script does at the end: "Loftite" Pike's thanks stand in the chat
  # above it (https://www.youtube.com/watch?v=FvQvL8ZhxFo&t=492).
  defp own_reward?(state, id, {:reward, _guid, _character, _tier, _contribution}),
    do: match?(%{definition: %{end_reward: %{medals: _}}}, get(state).events[id])

  defp own_reward?(_state, _id, _item), do: false

  # What the event's own definition pays at this medal (`end_reward`), and for its objectives that succeeded.
  defp own_rewards(state, id, tier) do
    case get(state).events[id] do
      %{definition: %{end_reward: %{medals: medals, objectives: extra}}, objectives: objectives}
      when is_map_key(medals, tier) ->
        done =
          for {objective_id, list} <- Enum.sort(extra),
              match?(%{status: :succeeded}, objectives[objective_id]),
              do: list

        Enum.concat([medals[tier] | done])

      _ ->
        []
    end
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
    if difficulty(state) == :veteran do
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

  @doc """
  What the history keeps of each participant of a finished event: with their medal, the one that was given (an
  expedition's or a dungeon's is the group's, not the share of the work; who left before the end was given none).
  """
  @spec participations(PublicEvent.t(), String.t(), integer()) :: [map()]
  def participations(event, result, now) do
    %{medals: medals, contributions: contributions} = PublicEvent.summary(event, now)

    for {cid, p} <- event.participants, is_integer(cid) do
      %{
        character_id: cid,
        result: result,
        tier: Map.get(medals, cid, 0),
        contribution: contributions[cid],
        stats: Map.new(p.stats, fn {k, v} -> {to_string(k), trunc(v)} end)
      }
    end
  end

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

      participations = participations(event, attrs.result, now)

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

  # A unit that left the map alive is no unit any more: a world boss whose fight reset comes back as a new creature
  # after the countdown, in the same run of its event, and that one has to be found.
  defp forget_gone_units(state, id) do
    with %PublicEvent{status: :active, definition: %{units: [_ | _]}} = event <-
           get(state).events[id],
         creatures = state.zone_creatures.creatures,
         [_ | _] = gone <-
           for(
             {guid, %{spawned: false}} <- event.units,
             not is_map_key(creatures, guid),
             do: guid
           ) do
      put_event(state, id, PublicEvent.forget_units(event, gone))
    else
      _ -> state
    end
  end

  # The definition's static units near the anchor become the event's units
  # (a boss spawned later by a script is found on a later tick).
  defp tag_static_units(state, id, effect) do
    state = forget_gone_units(state, id)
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
    for {_guid, c} <- Creatures.units_among(state.zone_creatures, creature_ids),
        (c.entity.health || 0) > 0,
        Map.get(c[:ai] || %{}, :state) != :dead,
        distance(c.entity.position, anchor) <= radius,
        do: c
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
          y = if Map.get(spec, :on_floor), do: cy, else: ground_y(state.zone_id, x, z, cy)
          position = {x, y, z}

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
    case PublicEvent.twin(standing_units(state, id, spec.creature_id), spec, position) do
      guid when is_integer(guid) ->
        claim_unit(state, id, objective_id, guid, effect)

      nil ->
        spawn_own_unit(state, id, objective_id, spec, position, effect)
    end
  end

  defp spawn_own_unit(state, id, objective_id, spec, position, effect) do
    solo = Map.get(spec, :solo)
    nth = solo_nth(state, id, objective_id)

    opts = %{
      aggro:
        if(spec.aggro && solo, do: {:players, taking_part(state, id, nth)}, else: spec.aggro),
      faction: Map.get(spec, :faction),
      keep_height: Map.get(spec, :on_floor),
      experience: Map.get(spec, :rewards, true),
      yaw: Map.get(spec, :yaw, 0.0),
      respawn_time_ms: Map.get(spec, :respawn_ms, 0),
      level_if_none: event_level(state, id)
    }

    case ScriptHooks.spawn_unit(state, spec.creature_id, position, opts, effect) do
      {state, nil} ->
        state

      {state, guid} ->
        state = if Map.get(spec, :invulnerable, false), do: shield(state, guid), else: state
        state = if opts.experience, do: state, else: ScriptHooks.no_loot(state, guid, effect)
        state = track_solo(state, id, guid, objective_id, nth, solo, effect)
        c = state.zone_creatures.creatures[guid]

        unit = %{
          creature_id: spec.creature_id,
          health: c && c.entity.health,
          max_health: c && c.entity.max_health,
          spawned: true
        }

        state
        |> follows(guid, Map.get(spec, :leash))
        |> with_event(id, effect, fn e, _now ->
          PublicEvent.add_unit(e, guid, objective_id, unit)
        end)
    end
  end

  # A unit to be used and not fought (`invulnerable` in its spec).
  defp shield(state, guid) do
    flags = %{invulnerable: true, passive: true, never_fights: true}

    cs =
      Creatures.update(
        state.zone_creatures,
        guid,
        &Map.update(&1, :script_flags, flags, fn f -> Map.merge(f, flags) end)
      )

    %{state | zone_creatures: cs}
  end

  # -- a unit's strength for one player alone (`solo` of its spec) --------------------------
  # `meta[id]`: `solo` (guid => its spec's scale, its own maximum health, whom it is fitted to now, and which one in the
  # run it is: units of one objective share the number) and `fighters` (player => the number of the last one they hit).

  # The number of the next unit of `objective_id`.
  defp solo_nth(state, id, objective_id) do
    units = Map.values(get_in(get(state).meta, [id, :solo]) || %{})

    case Enum.find(units, &(&1.objective == objective_id)) do
      %{nth: nth} -> nth
      nil -> Enum.reduce(units, 0, &max(&1.nth, &2)) + 1
    end
  end

  defp track_solo(state, _id, _guid, _objective, _nth, nil, _effect), do: state

  defp track_solo(state, id, guid, objective_id, nth, scale, effect) do
    case state.zone_creatures.creatures[guid] do
      %{entity: %{max_health: max}} when is_integer(max) and max > 0 ->
        unit = %{
          scale: scale,
          max_health: max,
          fitted: :group,
          objective: objective_id,
          nth: nth
        }

        state
        |> update_meta(
          id,
          &Map.update(&1, :solo, %{guid => unit}, fn units -> Map.put(units, guid, unit) end)
        )
        |> fit_unit(id, guid, effect)

      _ ->
        state
    end
  end

  # A unit nobody fights is fitted again to who is there: after a death a player left alone does not meet the strength
  # that was meant for two. Of those who hit one, only the players on the quest are in the next try before they hit again.
  defp fit_resting_units(state, id, effect) do
    pe = get(state)

    with %{solo: solo} <- pe.meta[id],
         %PublicEvent{units: units} <- pe.events[id],
         [_ | _] = resting <-
           for({guid, _} <- solo, Map.has_key?(units, guid), resting?(state, guid), do: guid) do
      state = keep_waiting_fighters(state, id)
      Enum.reduce(resting, state, &fit_unit(&2, id, &1, effect))
    else
      _ -> state
    end
  end

  defp resting?(state, guid) do
    case state.zone_creatures.creatures[guid] do
      %{entity: %{health: health}, ai: ai} when is_integer(health) and health > 0 ->
        not AI.in_combat?(ai)

      _ ->
        false
    end
  end

  defp fit_unit(state, id, guid, effect) do
    %{scale: scale, max_health: max, fitted: fitted, nth: nth} =
      unit = get(state).meta[id].solo[guid]

    fit = if match?([_, _ | _], taking_part(state, id, nth)), do: :group, else: :one

    if fit == fitted do
      state
    else
      %{health: health, damage: damage} =
        if fit == :one, do: scale, else: %{health: 1.0, damage: 1.0}

      state
      |> ScriptHooks.scale_unit(guid, max(round(max * health), 1), damage, effect)
      |> update_meta(id, &put_in(&1, [:solo, guid], %{unit | fitted: fit}))
    end
  end

  # (one who is gone from the zone keeps the place: back after a new login, the fight is still theirs)
  defp keep_waiting_fighters(state, id) do
    case get(state).meta[id] do
      %{fighters: fighters} ->
        kept =
          Map.filter(fighters, fn {guid, _} ->
            not Map.has_key?(state.player_info, guid) or waiting?(state, guid, id)
          end)

        update_meta(state, id, &Map.put(&1, :fighters, kept))

      _ ->
        state
    end
  end

  # The living members the event's `nth` foe is for: those who have hit it or the one before it, and as long as there is
  # none, those whose quest waits for the event. A player on the quest who only stands by counts for the first foe alone.
  defp taking_part(state, id, nth) do
    pe = get(state)
    fighters = get_in(pe.meta, [id, :fighters]) || %{}

    case pe.events[id] do
      %PublicEvent{members: members} ->
        living =
          for {guid, _} <- members,
              match?(
                %Entity{health: health} when is_integer(health) and health > 0,
                state.entities[guid]
              ),
              do: guid

        case Enum.filter(living, &(Map.get(fighters, &1, 0) >= max(nth - 1, 1))) do
          [] -> Enum.filter(living, &waiting?(state, &1, id))
          fighting -> fighting
        end

      _ ->
        []
    end
  end

  defp solo_hit(state, id, attacker, target) do
    case get_in(get(state).meta, [id, :solo, target]) do
      %{nth: nth} ->
        update_meta(state, id, fn meta ->
          Map.update(meta, :fighters, %{attacker => nth}, &Map.put(&1, attacker, nth))
        end)

      _ ->
        state
    end
  end

  defp update_meta(state, id, fun) do
    pe = get(state)
    put(state, %{pe | meta: Map.put(pe.meta, id, fun.(Map.get(pe.meta, id, %{})))})
  end

  # How far from where it was put the unit follows a player (`leash`; without it as any creature).
  defp follows(state, _guid, nil), do: state

  defp follows(state, guid, leash),
    do: %{
      state
      | zone_creatures:
          Creatures.update(state.zone_creatures, guid, &Map.put(&1, :leash_range, leash))
    }

  # The living units of creature `creature_id` in the zone `[ {guid, creature_id, position} ]`, in ascending guid, without
  # the ones this event already holds.
  defp standing_units(state, id, creature_id) do
    taken =
      case get(state).events[id] do
        nil -> MapSet.new()
        event -> for {guid, _} <- event.units, into: MapSet.new(), do: guid
      end

    for {guid, c} <- Creatures.units_among(state.zone_creatures, [creature_id]),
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

  @doc "Objective id => PublicEventStatus code (`unit_view/2`) of the running events, whoever is in them."
  @spec running_objectives(map()) :: %{non_neg_integer() => non_neg_integer()}
  def running_objectives(state) do
    for {_id, e} <- get(state).events,
        {oid, o} <- e.objectives,
        into: %{},
        do: {oid, status_code(o.status)}
  end

  @doc "Objective id => PublicEventStatus code (`unit_view/2`) of the events that are over, as their last run left them."
  @spec finished_objectives(map()) :: %{non_neg_integer() => non_neg_integer()}
  def finished_objectives(state) do
    pe = get(state)

    for {event_id, summary} <- pe.last,
        not Map.has_key?(pe.events, event_id),
        %{id: id, status: status} <- summary.objective_states,
        into: %{},
        do: {id, status_code(status)}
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
  player inside `join_radius` of the anchor joins the running event, a member leaves beyond `leave_radius` (when it
  stands at no step of the event either). `nil`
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
