defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale do
  @moduledoc """
  Crimelords of Whitevale (world 1323, an adventure): the flow that the sub-events and the bosses do not have by
  themselves. Runs once per instance. Research and the label of every value: `docs/research/2026-10-13-crimelords-of-whitevale.md`,
  `docs/dungeons/crimelords-of-whitevale.md`; the flow's data is the `adventure` block of `crimelords-of-whitevale.json`.

    * starts the adventure's event 146 and the intro "No Place Like Home" (109). "Get on your Hoverbike" (309) is done by the first
      player who rides one (`vehicle_routes.json`), or when the group has reached Thermock without. The intro done, the **Retaliation vote** (24)
      names the gang that killed the Blood Scions (nobody voting: the Redmoon line, the documented gold route);
    * **six rounds**: the first is the gang's first vengeance event, then each round is a "What's Next?" vote
      (28-33: a pair of Vengeance / Alliance / Criminal Enterprise / War in the Streets, `Flow.candidates/2`); an
      alliance has its own "Which Gang?" vote (34-37); the group's choice brings an event (`Flow.event_for/5`); a played
      event may bring an interlude (a reputation fight after a crime, the curfew after the Rollers, a hostage rescue after the
      fourth round);
    * after the sixth round: "Become the biggest gangsters" (318) is done, the Null Point is attacked (151, the
      adventure's own world event), then "Return to the Clubhouse" (1482) and the **Loose Ends** event of the chosen gang
      (367 Protostar / 368 Redmoon / 369 Darkspur): surviving its onslaught is 1483, its boss (Overbot, Cap'n Barugh,
      Haggar the Hammer) 1484, and the adventure is won;
    * **medals** (the three unnamed bonus objectives of event 146, guess): each holds unless failed, bronze unless the
      adventure is lost, silver unless an hour passes, gold unless somebody dies; 1000 points each (thresholds 1000 / 2000 / 3000);
      the `instance.completed` event carries the medal.

  The events themselves (their chain of objectives, their creatures, the variant played) are
  `Scripts.CrimelordsOfWhitevale.Event`; this script starts them, hears them finish and relays the votes.

  GM signals: `/c script signal gang_<darkspur|redmoon|protostar>` (before the vote), `event_<id>` (start that sub-event now,
  outside the rounds), `skip` (finish the running sub-event as a success).
  """
  use BezgelorWorld.Script, map: 1323

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.Flow
  alias BezgelorData.Instances

  @world 1323
  @main 146

  @doc "The adventure's data (`adventure` of the instance document)."
  def adventure, do: (Instances.for_world(@world) || %{})["adventure"] || %{}

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    adv = adventure()

    state = %{
      difficulty: (instance && instance[:difficulty]) || 0,
      started_at: now(ctx),
      flow: Flow.new(),
      step: :intro,
      current: nil,
      category: nil,
      alliance_gang: nil,
      queue: [],
      deaths: 0,
      complete: false,
      forced_gang: nil,
      vote: nil
    }

    Logger.info("[Dungeon] Crimelords of Whitevale started (difficulty #{state.difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)

    actions =
      [{:public_event, :start, @main}, {:public_event, :activate, @main, adv["main_objectives"]["mount"]}, {:timer, :silver, adv["timer_minutes"] * 60_000}] ++
        begin(adv["intro_event"], 0)

    {actions, %{state | current: adv["intro_event"]}}
  end

  # -- signals ---------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  defp signal("vote", {vote_id, winner}, state, ctx), do: voted(vote_id, winner, state, ctx)
  defp signal("vote", %{vote: vote_id, winner: winner}, state, ctx), do: voted(vote_id, winner, state, ctx)

  # An objective of the finale was done: its onslaught (1483) and its boss (1484, which wins the adventure).
  defp signal("finale", _data, %{complete: true} = state, _ctx), do: {[], state}

  defp signal("finale", %{part: part}, state, ctx) do
    main = adventure()["main_objectives"]

    case part do
      "onslaught" -> {ensure(ctx, main["survive"]), state}
      "boss" -> win(%{state | step: :won}, ctx, ensure(ctx, main["survive"]) ++ ensure(ctx, main["avenge"]))
      _ -> {[], state}
    end
  end

  defp signal("gang_" <> gang, _data, state, _ctx) when gang in ~w(darkspur redmoon protostar),
    do: {[], %{state | forced_gang: gang, flow: %{state.flow | gang: gang}}}

  defp signal("event_" <> id, _data, state, _ctx) do
    case Integer.parse(id) do
      {event_id, ""} -> {begin(event_id, pick_variant(event_id, state)), state}
      _ -> {[], state}
    end
  end

  defp signal("skip", _data, %{current: event} = state, _ctx) when is_integer(event),
    do: {[{:public_event, :complete, event, :success}], state}

  defp signal(_name, _data, state, _ctx), do: {[], state}

  # -- events finishing --------------------------------------------------------------------------------

  # The group has reached Thermock: on foot, it has done without the bikes.
  @impl true
  def on_public_event_objective(event_id, objective, :succeeded, _count, ctx) do
    adv = adventure()
    if event_id == adv["intro_event"] and objective == adv["ride_objective"], do: ensure(ctx, adv["main_objectives"]["mount"]), else: :ok
  end

  def on_public_event_objective(_event_id, _objective, _status, _count, _ctx), do: :ok

  @impl true
  def on_public_event_finish(@main, result, ctx), do: finished_main(result, state(ctx), ctx)

  def on_public_event_finish(event_id, result, ctx) do
    state = state(ctx)
    if event_id == state.current, do: event_done(event_id, result, state, ctx), else: :ok
  end

  defp event_done(_event_id, _result, %{step: :intro} = state, ctx) do
    adv = adventure()

    vote = adv["retaliation"]["vote"]
    state = %{state | step: :retaliation, current: nil, vote: vote}

    {actions, state} =
      if state.forced_gang,
        do: voted(vote, 0, state, ctx),
        else: {[{:public_event, :vote, @main, {vote, Flow.retaliation_default(adv)}}], state}

    {ensure(ctx, adv["main_objectives"]["mount"]) ++ actions, state}
  end

  defp event_done(event_id, result, %{step: :event} = state, ctx) do
    adv = adventure()
    flow = Flow.played(state.flow, event_id, state.category, state.alliance_gang, result)
    Logger.info("[Dungeon] Crimelords: round #{flow.rounds} (#{state.category}, event #{event_id}) #{result}", zone_id: @world)
    mechanic("round #{flow.rounds}", "#{state.category} #{event_id} #{result}")
    state = %{state | flow: flow, current: nil, queue: Flow.interludes(adv, flow, state.category, state.alliance_gang)}
    next_step(adv, state, ctx)
  end

  defp event_done(event_id, _result, %{step: :interlude} = state, ctx),
    do: next_step(adventure(), %{state | current: nil, flow: Flow.interlude_played(state.flow, event_id)}, ctx)

  defp event_done(_event_id, _result, %{step: :defend} = state, _ctx) do
    adv = adventure()
    finale = adv["finales"][state.flow.gang || adv["retaliation"]["default"]]
    {begin(finale, 0), %{state | step: :finale, current: finale}}
  end

  defp event_done(event_id, :failure, %{step: :finale, complete: false} = state, _ctx) do
    Logger.info("[Dungeon] Crimelords: the finale (#{event_id}) failed; it starts again", zone_id: @world)
    {begin(event_id, 0), state}
  end

  defp event_done(_event_id, _result, state, _ctx), do: {[], state}

  # After a round (or an interlude): the next interlude of the queue, the next round, or the way to the finale.
  defp next_step(_adv, %{queue: [next | rest]} = state, _ctx),
    do: {begin(next, pick_variant(next, state)), %{state | queue: rest, current: next, step: :interlude}}

  defp next_step(adv, state, ctx) do
    if Flow.rounds_left(adv, state.flow) > 0, do: next_round(adv, state, ctx), else: before_finale(adv, state, ctx)
  end

  defp next_round(adv, state, ctx) do
    case Flow.candidates(adv, state.flow) do
      [] ->
        before_finale(adv, state, ctx)

      [only] ->
        choose(only, adv, state, ctx)

      candidates ->
        {vote, options} = Flow.next_vote(adv, Flow.pair(candidates))
        Logger.info("[Dungeon] Crimelords: What's Next? #{inspect(options)} (vote #{vote})", zone_id: @world)
        {[{:public_event, :vote, @main, {vote, 0}}], %{state | step: :vote, current: nil, vote: vote}}
    end
  end

  defp before_finale(adv, state, ctx) do
    main = adv["main_objectives"]
    defend = adv["defend_event"]
    mechanic("finale", state.flow.gang)
    actions = ensure(ctx, main["gangsters"]) ++ ensure(ctx, main["return"]) ++ begin(defend, 0)
    {actions, %{state | step: :defend, current: defend, category: "defend", queue: []}}
  end

  # -- the votes -------------------------------------------------------------------------------------------------

  # Only the vote the script waits for counts (a late or repeated relay is ignored).
  defp voted(vote_id, _winner, %{vote: waiting} = state, _ctx) when vote_id != waiting, do: {[], state}

  defp voted(vote_id, winner, state, ctx) do
    adv = adventure()
    state = %{state | vote: nil}

    cond do
      vote_id == adv["retaliation"]["vote"] ->
        gang = state.forced_gang || Flow.retaliation_gang(adv, winner)
        Logger.info("[Dungeon] Crimelords: the gang is the #{gang}", zone_id: @world)
        mechanic("retaliation", gang)
        state = %{state | flow: %{state.flow | gang: gang}, step: :event, category: "vengeance", alliance_gang: nil}
        event = Flow.vengeance_event(adv, state.flow)
        {ensure(ctx, adv["main_objectives"]["find_out"]) ++ begin(event, pick_variant(event, state)), %{state | current: event}}

      Map.has_key?(adv["next_votes"], to_string(vote_id)) ->
        options = adv["next_votes"][to_string(vote_id)]
        choose(Enum.at(options, winner) || hd(options), adv, state, ctx)

      Map.has_key?(adv["alliance_votes"], to_string(vote_id)) ->
        options = adv["alliance_votes"][to_string(vote_id)]
        bring("alliance", Enum.at(options, winner) || hd(options), adv, state)

      true ->
        {[], state}
    end
  end

  defp choose("alliance", adv, state, _ctx) do
    case Flow.alliance_gangs(adv, state.flow) do
      [only] ->
        bring("alliance", only, adv, state)

      many ->
        case Flow.alliance_vote(adv, many) do
          {vote, _options} -> {[{:public_event, :vote, @main, {vote, 0}}], %{state | step: :vote, current: nil, vote: vote}}
          nil -> bring("alliance", hd(many), adv, state)
        end
    end
  end

  defp choose(category, adv, state, _ctx), do: bring(category, nil, adv, state)

  defp bring(category, gang, adv, state) do
    event = Flow.event_for(adv, state.flow, category, gang, &Enum.random/1)
    state = %{state | category: category, alliance_gang: gang, current: event, step: :event}
    {begin(event, pick_variant(event, state)), state}
  end

  # -- events -----------------------------------------------------------------------------------------------------

  # Start a sub-event and tell its script which variant to play.
  defp begin(event_id, variant) do
    Logger.info("[Dungeon] Crimelords: event #{event_id} (variant #{variant})", zone_id: @world)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Crimelords of Whitevale", mechanic: "event #{event_id}", outcome: "started"})
    [{:public_event, :start, event_id}, {:signal, {:public_event, event_id}, :begin, %{variant: variant}}]
  end

  # War events carry a variant per gang (the chosen one's); the others any variant.
  defp pick_variant(event_id, state) do
    spec = adventure()["events"][to_string(event_id)] || %{"variants" => [%{}], "category" => nil}

    candidates =
      if spec["category"] == "war",
        do: Flow.variants_for(spec, state.flow.gang),
        else: Enum.to_list(0..(length(spec["variants"]) - 1))

    Enum.random(candidates)
  end

  # -- deaths, the end ------------------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    state = state(ctx)
    Logger.info("[Dungeon] Crimelords: #{player.name} died (#{state.deaths + 1} deaths)", zone_id: @world)
    {fail_medal(state, "gold"), %{state | deaths: state.deaths + 1}}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # Silver: the hour is up.
  @impl true
  def on_timer(:silver, _data, ctx), do: fail_medal(state(ctx), "silver")
  def on_timer(_name, _data, _ctx), do: :ok

  defp fail_medal(state, tier) do
    if state.complete, do: [], else: [{:public_event, :fail, @main, adventure()["medal_objectives"][tier]}]
  end

  # The boss is down: the last main objectives, and the adventure ends with them (the medal objectives hold unless failed).
  defp win(state, ctx, actions) do
    elapsed = now(ctx) - state.started_at
    Logger.info("[Dungeon] Crimelords of Whitevale won in #{div(elapsed, 1000)} s (#{state.deaths} deaths)", zone_id: @world)
    {actions ++ [{:public_event, :complete, @main, :success}, {:cancel_timers}], %{state | complete: true}}
  end

  defp finished_main(result, state, ctx) do
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@main]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - state.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: state.deaths,
        challenges: 0,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Crimelords of Whitevale finished: #{result}, medal #{medal}, #{state.deaths} deaths", zone_id: world)
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  # -- helpers ----------------------------------------------------------------------------------------------------

  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @main, objective, 1}]
      _ -> [{:public_event, :activate, @main, objective}, {:public_event, :advance, @main, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@main],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  defp mechanic(mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Crimelords of Whitevale", mechanic: mechanic, outcome: to_string(outcome)})
end
