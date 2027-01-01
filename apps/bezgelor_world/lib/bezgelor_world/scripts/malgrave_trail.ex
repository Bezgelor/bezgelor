defmodule BezgelorWorld.Scripts.MalgraveTrail do
  @moduledoc """
  The Malgrave Trail (world 1181, an adventure): the caravan, the road and the votes that the sub-events and the bosses do not have
  by themselves. Runs once per instance. Research and the label of every value: `docs/research/2026-10-13-malgrave-trail.md`,
  `docs/dungeons/malgrave-trail.md`; the data is the `adventure` block of `malgrave-trail.json` (`tools/research/malgrave.py`).

    * starts the adventure's event 53 (the medals, the votes) and the intro **Exodus** (56): the survivors, the supplies loaded onto
      the kurg (each supply loaded is a resource for the road);
    * the **caravan** (`Caravan`, pure): 30 members, 3 kurg, food, water and kurg feed, fatigue; it eats, tires and loses members on
      the road (timer, every 10 s), is fed by the destinations' events and the road events, and is shaped by the Paths of the group;
    * **votes**: "Choose Your Path" (2 to 19, 22, 55; `Route`) names the next destination, "Camp Here?" (20) and "Break Camp?" (21) the
      camp, "Which Faction Will You Aid?" (23) the Draken clan of Sunstorm Village; a vote that nobody casts takes the destination nearest
      the end;
    * **the road**: the caravan walks to the destination (its speed is the caravan's), and a **road event** may stop it on the way
      (Ambushed!, Chompacabra Attack!, Supply Thief!, Lost Caravan Member, Gorgefly Swarm, Flux Outbreak, Hunting, Dropped Supplies;
      Extinguish Fire in Your Camp while camping); the Protostar ship from Area 77, the abandoned ship at Dusthaven and the Winged Fury
      Crest teleporter are legs of their own (a ship event, a cap of members);
    * **arrival**: the caravan master and the kurg appear at the destination, its sub-event begins (a chain, `MalgraveTrail.Event`),
      and when it ends its rewards or losses are applied (`events.<id>.on_success / on_failure`, the resources its objectives gather);
      Hellrose Nectar, from a village it saved or from stills left whole, eases the caravan's fatigue (`events.<id>.nectar`);
    * **the end**: Uboshwa's Bash Brothers, then the Marauder ship to Fort Westwatch (47) wins; no members left loses; the three unnamed
      main objectives 5222 to 5224 are the medals (bronze 1 survivor, silver 20, gold all 30: each holds unless failed); the
      `instance.completed` event carries the medal.

  GM signals (`/c script signal <name>`): `skip` (finish the running sub-event as a success), `vote` (`{vote_id, winner}`), `goto_<node>`
  (the caravan is at that destination now), `road_<event id>` (a road event now), `arrive`, `food_<n>` / `water_<n>` / `feed_<n>` (add),
  `lose_<n>` (members), `fatigue_<n>` (set).
  """
  use BezgelorWorld.Script, map: 1181

  require Logger

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorWorld.Scripts.MalgraveTrail.{Caravan, Route}
  alias BezgelorData.Instances

  @world 1181
  @main 53
  @tick_ms 10_000
  # "The Hellrose Nectar has reduced the caravan's fatigue. It packs quite a kick!"
  @nectar_shared 178_762

  @doc "The adventure's data (`adventure` of the instance document)."
  def adventure, do: (Instances.for_world(@world) || %{})["adventure"] || %{}

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    adv = adventure()

    state = %{
      difficulty: (instance && instance[:difficulty]) || 0,
      started_at: now(ctx),
      step: :intro,
      node: adv["start_node"],
      from: nil,
      dest: nil,
      visited: [],
      facts: %{},
      caravan: Caravan.new(adv["caravan"]),
      vote: nil,
      current: nil,
      road: nil,
      arrive_at: nil,
      gained: %{},
      leg_roads: 0,
      roads_seen: [],
      pending_event: nil,
      warned: [],
      camps: 0,
      deaths: 0,
      complete: false,
      failed_medals: []
    }

    Logger.info("[Dungeon] Malgrave Trail started (difficulty #{state.difficulty}, #{inspect(instance && instance.owner)})", zone_id: @world)

    actions =
      [{:public_event, :start, @main}, {:timer, :tick, @tick_ms}] ++ begin(adv["intro_event"], 0, nil)

    {actions, %{state | current: adv["intro_event"]}}
  end

  # -- signals ---------------------------------------------------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx), ctx)

  defp signal("vote", {vote_id, winner}, state, ctx), do: voted(vote_id, winner, state, ctx)
  defp signal("vote", %{vote: vote_id, winner: winner}, state, ctx), do: voted(vote_id, winner, state, ctx)

  # An objective of a destination's event moved: the resources it gathers.
  defp signal("progress", %{event: event, objective: objective, count: count}, state, _ctx), do: gather(state, event, objective, count)

  # One of the Bash Brothers fell: the other mourns and is Confused with Rage (vulnerable) (Spell4 39529, 39382).
  defp signal("boss_down", data, state, _ctx) do
    boss = (is_map(data) && (data["boss"] || data[:boss])) || nil

    case adventure()["boss_links"][to_string(boss)] do
      %{"other" => other, "mourning" => mourning, "rage" => rage} ->
        mechanic("mourning", boss)
        {[{:cast, {:creature_id, other}, mourning, :self}, {:apply_aura, {:creature_id, other}, rage}], state}

      _ ->
        {[], state}
    end
  end

  defp signal("skip", _data, %{current: event} = state, _ctx) when is_integer(event), do: {[{:public_event, :complete, event, :success}], state}
  defp signal("arrive", _data, %{dest: dest, step: :travel} = state, ctx), do: arrive(dest, state, ctx)
  defp signal("goto_" <> node, _data, state, ctx), do: arrive(node, %{state | step: :travel}, ctx)

  defp signal("road_" <> id, _data, state, ctx) do
    case Integer.parse(id) do
      {event, ""} -> road(event, state, ctx)
      _ -> {[], state}
    end
  end

  defp signal(name, _data, state, ctx) do
    adv = adventure()

    case String.split(name, "_", parts: 2) do
      [res, n] when res in ~w(food water feed) ->
        {n, _} = Integer.parse(n)
        {[], %{state | caravan: Caravan.add(state.caravan, adv["caravan"], String.to_existing_atom(res), n)}}

      ["lose", n] ->
        {n, _} = Integer.parse(n)
        members_lost(state, n, "event", ctx)

      ["fatigue", n] ->
        {n, _} = Integer.parse(n)
        {[], %{state | caravan: %{state.caravan | fatigue: n / 1}}}

      _ ->
        {[], state}
    end
  end

  # -- the votes -------------------------------------------------------------------------------------

  # Only the vote the script waits for counts (a late or repeated relay is ignored).
  defp voted(vote_id, _winner, %{vote: waiting} = state, _ctx) when vote_id != waiting, do: {[], state}

  defp voted(vote_id, winner, state, ctx) do
    adv = adventure()
    state = %{state | vote: nil}
    mechanic("vote #{vote_id}", winner)
    camp = adv["camp"]

    cond do
      vote_id == camp["vote"] -> if winner == 1, do: make_camp(state, ctx), else: next_vote(state, ctx)
      vote_id == camp["break_vote"] -> if winner == 1, do: break_camp(state, ctx), else: {[{:timer, :break_offer, camp["stay_s"] * 1000}], %{state | step: :camping}}
      vote_id == adv["faction_vote"]["vote"] -> faction(winner, state)
      true -> go(Route.resolve(adv, vote_id, winner, [state.node | state.visited]), vote_id, state, ctx)
    end
  end

  # After a destination: the vote of its node (the facts of the road decide which of its votes), or straight on.
  defp next_vote(state, ctx) do
    adv = adventure()
    node = state.node
    prices = adv["caravan"]["transport_prices"]
    price = if state.facts[:thief] == :found, do: prices["discount"], else: prices["full_price"]
    afford = Caravan.can_pay?(state.caravan, price)

    case Route.vote_after(adv, node, Map.put(state.facts, :afford, afford)) do
      nil ->
        case adv["nodes"][node]["next"] do
          nil -> {[], state}
          to -> go(to, nil, state, ctx)
        end

      vote ->
        default = Route.default_choice(adv, vote, [node | state.visited])
        Logger.info("[Dungeon] Malgrave Trail: choose your path (vote #{vote}) at #{node}", zone_id: @world)
        {[{:public_event, :vote, @main, {vote, default}}], %{state | step: :vote, vote: vote}}
    end
  end

  # The caravan sets out for `dest`: the costs of its leg (a ship's price, a teleporter's cap), then the road.
  defp go(dest, vote_id, state, ctx) do
    adv = adventure()
    from = state.node
    leg = Route.leg(adv, from, dest)
    cost = (vote_id && get_in(adv, ["votes", to_string(vote_id), "cost", dest])) || nil
    cap = (vote_id && get_in(adv, ["votes", to_string(vote_id), "caps", dest])) || nil
    c = state.caravan
    c = if cost, do: Caravan.pay(c, cost), else: c
    c = Caravan.cap_members(c, cap)
    state = %{state | caravan: c, from: from, dest: dest, leg_roads: 0, road: nil}
    state = refresh_paths(state, ctx)
    {fails, state} = medal_failures(state)
    Logger.info("[Dungeon] Malgrave Trail: #{from} to #{dest}#{if leg, do: " (" <> (leg["kind"] || "leg") <> ")", else: ""}, #{c.members} members", zone_id: @world)
    mechanic("leg #{from} to #{dest}", c.members)

    cond do
      leg && leg["event"] ->
        # a ship: its event is the boarding; the arrival follows its end
        event = leg["event"]
        actions = [{:despawn, {:spawned, :caravan}}] ++ begin(event, 0, nil)
        {fails ++ actions, %{state | step: :boarding, current: event, arrive_at: nil}}

      true ->
        ms = Route.travel_ms(adv, from, dest, Caravan.speed(state.caravan, adv["caravan"]))
        roads = road_timers(adv, ms, state)

        {fails ++ [{:despawn, {:spawned, :caravan}}, {:timer, {:arrive, dest}, ms}] ++ roads,
         %{state | step: :travel, current: nil, arrive_at: now(ctx) + ms}}
    end
  end

  # Road events are rolled when the leg starts: each of up to `max_per_leg` happens with the data's chance at a point of the way.
  defp road_timers(adv, ms, _state) do
    cfg = adv["road"]

    for i <- 1..cfg["max_per_leg"]//1, :rand.uniform() < cfg["chance"], ms > cfg["min_leg_ms"] do
      at = trunc(ms * (0.2 + 0.6 * :rand.uniform()) * i / cfg["max_per_leg"])
      {:timer, {:road, i}, max(at, 5_000)}
    end
  end

  # -- arrival ---------------------------------------------------------------------------------------

  defp arrive(dest, state, ctx) do
    adv = adventure()
    node = adv["nodes"][dest]
    leg = state.from && Route.leg(adv, state.from, dest)
    [x, y, z] = node["anchor"]
    state = refresh_paths(state, ctx)
    state = %{state | node: dest, dest: nil, visited: Enum.uniq([dest | state.visited]), step: :event, road: nil}
    event = node["event"]
    fort? = node["fort"] == true
    Logger.info("[Dungeon] Malgrave Trail: the caravan reaches #{node["name"]} (event #{event}, #{state.caravan.members} members)", zone_id: @world)
    mechanic("destination #{dest}", state.caravan.members)

    pushes = if leg && (leg["kind"] == "ship" || leg["kind"] == "teleporter"), do: carried(ctx, leg, {x, y, z}), else: []

    base = [{:cancel_timer, {:arrive, dest}}, {:cancel_timer, {:road, 1}}, {:cancel_timer, {:road, 2}}] ++ pushes ++ caravan_units(adv, {x, y, z}, state.caravan) ++ [report(state, node["name"])]

    case node["pre_vote"] do
      # Fort Westwatch: the caravan is home
      _ when fort? ->
        {more, state} = win(state, ctx)
        {base ++ more, state}

      # the event waits for the vote (Sunstorm Village: which clan to aid)
      vote when is_integer(vote) ->
        {base ++ [{:public_event, :vote, @main, {vote, 0}}], %{state | step: :pre_vote, vote: vote, pending_event: event, current: nil}}

      _ ->
        {base ++ begin(event, pick_variant(event), nil), %{state | current: event}}
    end
  end

  # The players near the departure volume of a ship or teleporter are put at the destination with the caravan.
  defp carried(ctx, leg, to) do
    case leg["volume"] do
      [vx, vy, vz] -> for p <- Context.players_in_range(ctx, {vx, vy, vz}, leg["radius"] || 40.0), do: {:push, p.guid, to}
      _ -> []
    end
  end

  # Caravan Master Braithwait, the kurg and a few members stand at the destination.
  defp caravan_units(adv, {x, y, z}, caravan) do
    c = adv["caravan_units"]
    shown = min(caravan.members, c["shown_members"])

    [{:spawn, c["master"], {x, y, z}, tag: :caravan, faction: c["faction"]}] ++
      [{:spawn, c["kurg"], {x + 4.0, y, z + 3.0}, tag: :caravan, count: min(c["kurg_count"], 3), faction: c["faction"]}] ++
      [{:spawn, hd(c["members"]), {x - 5.0, y, z - 3.0}, tag: :caravan, count: shown, faction: c["faction"]}]
  end

  # -- sub-events finishing ----------------------------------------------------------------------------

  @impl true
  def on_public_event_finish(@main, result, ctx), do: finished_main(result, state(ctx), ctx)

  def on_public_event_finish(event_id, result, ctx) do
    state = state(ctx)
    if event_id == state.current, do: event_done(event_id, result, state, ctx), else: :ok
  end

  # Hellrose Nectar is shared out as its objective is done: the event has not ended, so its stills still stand.
  @impl true
  def on_public_event_objective(event_id, objective_id, :succeeded, _count, ctx) do
    state = state(ctx)

    case adventure()["events"][to_string(event_id)] do
      %{"nectar" => %{"objective" => ^objective_id} = nectar} when event_id == state.current -> share_nectar(nectar, state, ctx)
      _ -> :ok
    end
  end

  def on_public_event_objective(_event_id, _objective_id, _status, _count, _ctx), do: :ok

  defp share_nectar(nectar, state, ctx) do
    shares = if still = nectar["standing"], do: length(Context.living(ctx, still)), else: 1
    c = Caravan.ease(state.caravan, nectar["relief"] * shares)

    if c.fatigue < state.caravan.fatigue do
      mechanic("hellrose nectar", shares)
      {[{:say, {:creature_id, adventure()["caravan_units"]["master"]}, {:line, @nectar_shared}}], %{state | caravan: c}}
    else
      :ok
    end
  end

  defp event_done(event_id, result, %{step: :intro} = state, ctx) do
    adv = adventure()
    Logger.info("[Dungeon] Malgrave Trail: Exodus #{result}; the caravan leaves", zone_id: @world)
    {effects, state} = apply_effects(adv["events"][to_string(event_id)], result, %{state | current: nil}, ctx)
    {more, state} = start_vote(state)
    {effects ++ more, state}
  end

  # A destination's event ended: what it gives or costs, then the camp or the next vote (the finale goes on to the ship).
  defp event_done(event_id, result, %{step: :event} = state, ctx) do
    adv = adventure()
    {effects, state} = apply_effects(adv["events"][to_string(event_id)], result, %{state | current: nil}, ctx)
    state = learn(state, event_id, result)
    mechanic("event #{event_id}", result)

    cond do
      state.complete -> {effects, state}
      adv["nodes"][state.node]["last"] -> last_leg(effects, state, ctx)
      state.caravan.fatigue >= adv["camp"]["offer_fatigue"] -> offer_camp(effects, state)
      true -> then_next(effects, state, ctx)
    end
  end

  # A ship's boarding ended: whoever stands at the volume goes with the caravan.
  defp event_done(_event_id, _result, %{step: :boarding, dest: dest} = state, ctx), do: arrive(dest, %{state | step: :travel}, ctx)

  defp event_done(event_id, result, %{step: :road} = state, ctx) do
    adv = adventure()
    {effects, state} = apply_effects(adv["events"][to_string(event_id)], result, %{state | current: nil}, ctx)
    mechanic("road event #{event_id}", result)
    # the road goes on
    remaining = max(state.arrive_at - now(ctx), 1_000)
    {effects ++ [{:timer, {:arrive, state.dest}, remaining}], %{state | step: :travel, arrive_at: now(ctx) + remaining}}
  end

  defp event_done(event_id, result, %{step: :camp_fire} = state, ctx) do
    adv = adventure()
    {effects, state} = apply_effects(adv["events"][to_string(event_id)], result, %{state | current: nil, step: :camping}, ctx)
    {effects, state}
  end

  defp event_done(_event_id, _result, state, _ctx), do: {[], state}

  defp then_next(effects, state, ctx) do
    {more, state} = next_vote(state, ctx)
    {effects ++ more, state}
  end

  defp start_vote(state) do
    adv = adventure()
    vote = adv["start_vote"]
    default = Route.default_choice(adv, vote, [])
    {[{:public_event, :vote, @main, {vote, default}}], %{state | step: :vote, vote: vote, node: adv["start_node"]}}
  end

  # What a sub-event's result teaches the road (the facts that choose the next vote).
  defp learn(state, event_id, result) do
    cond do
      event_id == 36 -> put_in(state.facts[:teleporter], if(result == :success, do: :good, else: :rough))
      event_id == 35 -> put_in(state.facts[:thief], if(result == :success, do: :found, else: :lost))
      true -> state
    end
  end

  # Effects of an event: `on_success` / `on_failure` lists.
  defp apply_effects(nil, _result, state, _ctx), do: {[], state}

  defp apply_effects(spec, result, state, ctx) do
    adv = adventure()
    cfg = adv["caravan"]

    effects = (result == :success && spec["on_success"]) || (result != :success && spec["on_failure"]) || []

    Enum.reduce(effects, {[], state}, fn effect, {actions, state} ->
      case effect do
        ["resource", res, n] ->
          {actions, %{state | caravan: Caravan.add(state.caravan, cfg, String.to_existing_atom(res), n)}}

        ["members", n, reason] ->
          {more, state} = members_lost(state, n, reason, ctx)
          {actions ++ more, state}

        ["buff", name] ->
          {actions, %{state | caravan: Caravan.buff(state.caravan, name)}}

        _ ->
          {actions, state}
      end
    end)
  end

  # The resources a destination's objectives gather: `events.<id>.gain` = [{objective, resource, per}], per unit of progress.
  defp gather(state, event, objective, count) do
    adv = adventure()
    cfg = adv["caravan"]

    case Enum.find(get_in(adv, ["events", to_string(event), "gain"]) || [], &(&1["objective"] == objective)) do
      nil ->
        {[], state}

      %{"resource" => res, "per" => per} ->
        key = {event, objective}
        delta = count - Map.get(state.gained, key, 0)

        if delta > 0 do
          resources = if res == "all", do: Caravan.resources(), else: [String.to_existing_atom(res)]
          c = Enum.reduce(resources, state.caravan, &Caravan.add(&2, cfg, &1, delta * per))
          Logger.info("[Dungeon] Malgrave Trail: #{delta * per} #{res} gathered (event #{event}, objective #{objective})", zone_id: @world)
          {[], %{state | caravan: c, gained: Map.put(state.gained, key, count)}}
        else
          {[], state}
        end
    end
  end

  # Braithwait tells the group how the caravan stands.
  defp report(state, place) do
    c = state.caravan

    {:say, {:creature_id, adventure()["caravan_units"]["master"]},
     "#{place}: #{c.members} of 30 are with us. Food #{Caravan.amount(c, :food)}, water #{Caravan.amount(c, :water)}, kurg feed #{Caravan.amount(c, :feed)}; fatigue #{round(c.fatigue)}."}
  end

  # A resource that runs low is said once (again after it has been filled up to 30).
  defp warnings(state) do
    c = state.caravan
    low = for r <- Caravan.resources(), Caravan.amount(c, r) < 20, r not in state.warned, do: r
    ok = for r <- state.warned, Caravan.amount(c, r) >= 30, do: r
    state = %{state | warned: (state.warned ++ low) -- ok}

    say =
      for r <- low do
        {:say, {:creature_id, adventure()["caravan_units"]["master"]}, "We are running low on #{if r == :feed, do: "kurg feed", else: r}!"}
      end

    {say, state}
  end

  # -- camp ------------------------------------------------------------------------------------------------

  defp offer_camp(effects, state) do
    camp = adventure()["camp"]
    Logger.info("[Dungeon] Malgrave Trail: camp here? (fatigue #{round(state.caravan.fatigue)})", zone_id: @world)
    {effects ++ [{:public_event, :vote, @main, {camp["vote"], 0}}], %{state | step: :camp_vote, vote: camp["vote"]}}
  end

  defp make_camp(state, _ctx) do
    camp = adventure()["camp"]
    mechanic("camp", round(state.caravan.fatigue))
    # a fire may break out in the camp
    fire = if :rand.uniform() < camp["fire_chance"], do: [{:timer, :camp_fire, trunc(camp["stay_s"] * 1000 * 0.6)}], else: []
    {[{:timer, :break_offer, camp["min_s"] * 1000}] ++ fire, %{state | step: :camping, camps: state.camps + 1}}
  end

  defp break_camp(state, ctx) do
    mechanic("break camp", round(state.caravan.fatigue))
    next_vote(%{state | step: :event}, ctx)
  end

  # -- the road events ----------------------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx), do: tick(state(ctx), ctx)

  def on_timer({:arrive, dest}, _data, ctx) do
    s = state(ctx)
    if s.step == :travel and s.dest == dest, do: arrive(dest, s, ctx), else: :ok
  end

  def on_timer({:road, _i}, _data, ctx) do
    s = state(ctx)
    if s.step == :travel, do: road(pick_road(s), s, ctx), else: :ok
  end

  def on_timer({:event_timeout, event_id}, _data, ctx) do
    s = state(ctx)

    if s.current == event_id and not s.complete do
      Logger.info("[Dungeon] Malgrave Trail: event #{event_id} took too long; it is lost", zone_id: @world)
      mechanic("event #{event_id}", "timeout")
      [{:public_event, :complete, event_id, :failure}]
    else
      :ok
    end
  end

  def on_timer(:break_offer, _data, ctx) do
    s = state(ctx)
    camp = adventure()["camp"]

    if s.step == :camping,
      do: {[{:public_event, :vote, @main, {camp["break_vote"], 1}}], %{s | step: :break_vote, vote: camp["break_vote"]}},
      else: :ok
  end

  def on_timer(:camp_fire, _data, ctx) do
    s = state(ctx)
    fire = adventure()["camp"]["fire_event"]

    if s.step in [:camping, :break_vote] do
      [x, y, z] = adventure()["nodes"][s.node]["anchor"]
      {begin(fire, 0, {x, y, z}), %{s | step: :camp_fire, current: fire}}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A road event stops the caravan where it is: the event's creatures arrive around that place.
  defp road(event, state, ctx) do
    adv = adventure()
    spec = adv["events"][to_string(event)]

    if state.step != :travel or state.dest == nil or spec == nil do
      {[], state}
    else
      total = Route.travel_ms(adv, state.from, state.dest, Caravan.speed(state.caravan, adv["caravan"]))
      t = 1.0 - max(state.arrive_at - now(ctx), 0) / max(total, 1)
      at = Route.along(adv, state.from, state.dest, min(max(t, 0.0), 1.0))
      Logger.info("[Dungeon] Malgrave Trail: road event #{event} (#{spec["name"]}) on the way to #{state.dest}", zone_id: @world)
      mechanic("road event #{event}", "started")
      remaining = max(state.arrive_at - now(ctx), 1_000)

      {[{:cancel_timer, {:arrive, state.dest}}] ++ begin(event, pick_variant(event), at),
       %{state | step: :road, current: event, arrive_at: now(ctx) + remaining, leg_roads: state.leg_roads + 1, roads_seen: [event | state.roads_seen]}}
    end
  end

  # Which road event: the pool of the data, weighted; what the caravan is short of changes the odds (Hunting when food is low).
  defp pick_road(state) do
    adv = adventure()
    pool = adv["road"]["pool"]
    c = state.caravan

    weighted =
      for %{"event" => e, "weight" => w} = entry <- pool,
          do: {e, w * if(entry["when_short"] && Caravan.amount(c, String.to_existing_atom(entry["when_short"])) < 30, do: 3, else: 1)}

    total = weighted |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    pick = :rand.uniform() * total

    Enum.reduce_while(weighted, pick, fn {e, w}, left -> if left <= w, do: {:halt, e}, else: {:cont, left - w} end)
    |> case do
      e when is_integer(e) -> e
      _ -> hd(weighted) |> elem(0)
    end
  end

  # -- the tick --------------------------------------------------------------------------------------------------

  # Every 10 s: the caravan eats, tires and may lose members.
  defp tick(state, ctx) do
    adv = adventure()
    cfg = adv["caravan"]

    mode =
      case state.step do
        :travel -> :travel
        s when s in [:camping, :break_vote] -> :camp
        :intro -> nil
        _ -> :halt
      end

    if mode == nil or state.complete do
      {[{:timer, :tick, @tick_ms}], state}
    else
      state = refresh_paths(state, ctx)
      {c, losses} = Caravan.tick(state.caravan, cfg, @tick_ms / 1000, mode)
      state = %{state | caravan: c}

      for {reason, n} <- losses do
        Logger.info("[Dungeon] Malgrave Trail: #{n} caravan member(s) lost to #{reason} (#{c.members} left)", zone_id: @world)
        mechanic("lost to #{reason}", n)
      end

      {fails, state} = medal_failures(state)
      {end_actions, state} = check_lost(state, ctx)
      {said, state} = warnings(state)
      {[{:timer, :tick, @tick_ms}] ++ fails ++ end_actions ++ said, state}
    end
  end

  defp members_lost(state, n, reason, ctx) do
    cfg = adventure()["caravan"]
    c = Caravan.lose(state.caravan, cfg, n, reason)
    state = %{state | caravan: c}
    Logger.info("[Dungeon] Malgrave Trail: #{reason} costs #{state.caravan.members} left (#{n} asked)", zone_id: @world)
    mechanic("lost to #{reason}", n)
    {fails, state} = medal_failures(state)
    {end_actions, state} = check_lost(state, ctx)
    {fails ++ end_actions, state}
  end

  # The medals that the number of members left no longer allows.
  defp medal_failures(state) do
    adv = adventure()
    new = Caravan.failed_medals(state.caravan, adv["caravan"]) -- state.failed_medals

    if state.complete or new == [] do
      {[], state}
    else
      {for(tier <- new, do: {:public_event, :fail, @main, adv["medal_objectives"][tier]}), %{state | failed_medals: state.failed_medals ++ new}}
    end
  end

  defp check_lost(%{complete: false, caravan: %{members: 0}} = state, _ctx) do
    Logger.info("[Dungeon] Malgrave Trail: no caravan member is left; the adventure is lost", zone_id: @world)
    {[{:public_event, :complete, @main, :failure}, {:cancel_timers}], %{state | complete: true, step: :lost}}
  end

  defp check_lost(state, _ctx), do: {[], state}

  defp refresh_paths(state, ctx), do: %{state | caravan: Caravan.set_paths(state.caravan, Caravan.paths_of(Context.players(ctx)))}

  # -- the faction vote and the finale ----------------------------------------------------------------------------

  # Sunstorm Village (event 41): which Draken clan the group aids picks the variant of the event (option 0 aids Sunstorm: kill
  # the Bonebreaker warmongers, objective 65; option 1 aids Bonebreaker: kill the Sunstorm warmongers, objective 50).
  defp faction(winner, state) do
    event = state.pending_event
    variant = min(winner, length(adventure()["events"][to_string(event)]["variants"]) - 1)
    {begin(event, variant, nil), %{state | current: event, pending_event: nil, step: :event, facts: Map.put(state.facts, :faction, winner)}}
  end

  # A last-stage destination is done: the caravan goes on to Fort Westwatch (from Uboshwa by the Marauder ship, event 47).
  defp last_leg(effects, state, ctx) do
    {more, state} = go(adventure()["fort"], nil, %{state | step: :event}, ctx)
    {effects ++ more, state}
  end

  defp win(state, ctx) do
    adv = adventure()
    elapsed = now(ctx) - state.started_at
    Logger.info("[Dungeon] Malgrave Trail won in #{div(elapsed, 1000)} s (#{state.caravan.members} members, #{state.deaths} deaths)", zone_id: @world)
    mechanic("fort westwatch", state.caravan.members)

    {[{:public_event, :advance, @main, adv["main_objective"], 1}, {:public_event, :complete, @main, :success}, {:cancel_timers}], %{state | complete: true, step: :won, current: nil}}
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

    Logger.info("[Dungeon] Malgrave Trail finished: #{result}, medal #{medal}, #{state.caravan.members} members, #{state.deaths} deaths", zone_id: world)
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  # -- deaths ------------------------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player} = player, _killer, ctx) do
    state = state(ctx)
    Logger.info("[Dungeon] Malgrave Trail: #{player.name} died (#{state.deaths + 1} deaths)", zone_id: @world)
    {[], %{state | deaths: state.deaths + 1}}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- events ---------------------------------------------------------------------------------------------------------

  # Start a sub-event and tell its script which variant to play (and where, for a road event).
  defp begin(event_id, variant, at) do
    Logger.info("[Dungeon] Malgrave Trail: event #{event_id} (variant #{variant})", zone_id: @world)
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Malgrave Trail", mechanic: "event #{event_id}", outcome: "started"})
    data = if at, do: %{variant: variant, at: at}, else: %{variant: variant}
    adv = adventure()
    # an event nobody can finish (the group gone, a creature stuck) is lost after a while so that the caravan goes on
    timeout = get_in(adv, ["events", to_string(event_id), "timeout_ms"]) || adv["event_timeout_ms"]
    timer = if is_integer(timeout), do: [{:timer, {:event_timeout, event_id}, timeout}], else: []
    [{:public_event, :start, event_id}, {:signal, {:public_event, event_id}, :begin, data}] ++ timer
  end

  # Variants of an event are alternatives (district, faction, the clan the group aids): any one.
  defp pick_variant(event_id) do
    spec = adventure()["events"][to_string(event_id)] || %{"variants" => [%{}]}
    Enum.random(0..(length(spec["variants"]) - 1))
  end

  defp mechanic(mechanic, outcome),
    do: Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: "Malgrave Trail", mechanic: mechanic, outcome: to_string(outcome)})
end
