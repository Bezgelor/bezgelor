defmodule BezgelorWorld.Scripts.WalatikiTemple do
  @moduledoc """
  Walatiki Temple (world 797, capture the Moodie Masks): the map script of the
  battleground, after NexusForever's `IContentPvpMapScript` shape
  (`OnPvpMatchState`, `OnPvpMatchFinish`) with the rules of
  `BezgelorWorld.Pvp.Mask` and the data of the client's tables
  (`priv/data/instances/walatiki-temple.json`, the public event 217).

  What it does, in the order of a match:

    * **load**: the two Moodie Totems (Creature2 10459 Red, 10416 Blue) stand
      at the bases; they and every mask are invulnerable objects. Each of the map's
      four team-start door props has a door unit bound to it (`active_prop_id`); the
      units stand shut, and in progress they are sent open;
    * **initialized**: public event 217 starts (objectives 775 and 776, "Red/Blue
      Team Moodie Masks Collected", 5 each; every member joins the team of its
      temporary faction): the client's tracker and scoreboard; and its sub event
      366 ("Complete the Battleground", world 797) with objective 1392 "Prepare for
      Battle", as the Slaughterdome's sub events do;
    * **preparation**: "Prepare for Battle" (1392) shows during the countdown;
    * **in progress**: the door units are sent open, "Prepare for Battle" is done and 1383 ("Participate in the
      Smash and Grab", the client's text) is active; the first neutral mask (3009)
      appears; a timer drives the mask timeouts. Activating a mask or a totem (the client's 3 second cast,
      range 5) picks it up, steals the enemy's, recovers a dropped mask or
      scores at the team's own totem. A carrier gets the carrier spell (Sprint and
      Dash disabled); a carrier who dies or leaves drops the mask where they were;
    * **time expired**: the team with more masks wins (a draw if level);
    * **finish**: both public events end (the scoreboard is shown) and the doors
      open, if they were not open yet; the group finder announces the result and pays the rewards.

  Every step reaches the client's MatchTracker as a LuaEvent
  (`Mask.lua_events/1`; `PvP_CTF_*` in LuaEvent.tbl) and the event stream
  (`pvp.objective`).

  A press on one of the five scoring units that scores nothing writes one line
  for the match (`refused/5`): its instance, the player's team, the unit and the
  reason, once a player and match, with no player's name in it.
  """
  use BezgelorWorld.Script, map: 797

  alias BezgelorWorld.Pvp.{Mask, Rules}
  alias BezgelorWorld.Script.Context

  @event 217
  # The sub event (PublicEvent 366, world 797, type 11 like the Slaughterdome's 209-211): objective
  # 1392 "Prepare for Battle" (flags 0x9), then 1383 "Participate in the Smash and Grab" (0x18).
  @sub_event 366
  @prepare 1392
  @fight 1383
  # PublicEventObjective: Red (team 6) 775, Blue (team 7) 776.
  @objective %{0 => 775, 1 => 776}
  @neutral 3009
  @totem %{0 => 10459, 1 => 10416}
  # A dropped mask: Creature2 3010 "Red Team Moodie Mask", 3011 "Blue Team Moodie Mask".
  @dropped %{0 => 3010, 1 => 3011}
  # What a player presses to score.
  @pressed [@neutral] ++ Map.values(@totem) ++ Map.values(@dropped)
  @neutral_aura 39857
  # The thief of Red's mask carries 1490, of Blue's 1488 (the instance data's carrier_spells).
  @stolen_aura %{0 => 1490, 1 => 1488}
  @invulnerable %{invulnerable: true, passive: true, stationary: true}
  @tick_ms 1_000
  # The client enforces the 5 unit cast range; the server tolerates a little drift.
  @range_slack 3.0

  @doc "The map's public event."
  def public_event, do: @event

  # -- hooks -------------------------------------------------------------------------------

  @impl true
  def on_load(_ctx) do
    config = config()
    [red, blue] = for team <- [0, 1], do: List.to_tuple(Enum.find(config["totems"], &(&1["team"] == team))["position"])
    spawns = for s <- config["neutral_mask"]["spawns"], do: List.to_tuple(s["position"])

    actions = [
      {:spawn, @totem[0], red, tag: :totems, yaw: 0.0},
      {:spawn, @totem[1], blue, tag: :totems, yaw: :math.pi()},
      {:set_flags, {:spawned, :totems}, @invulnerable}
    ]

    doors =
      for %{"position" => [x, y, z]} = d <- doors() do
        {:spawn, d["creature_id"], {x / 1, y / 1, z / 1},
         door: true,
         tag: :doors,
         yaw: d["yaw"] * :math.pi() / 180,
         active_prop_id: d["active_prop_id"],
         display_info: d["display_info"]}
      end

    {actions ++ doors, %{mask: Mask.new(spawns), done: false, result: nil, refused: MapSet.new()}}
  end

  @impl true
  def on_pvp_match_state(:initialized, _ctx),
    do: [{:public_event, :start, @event}, {:public_event, :start, @sub_event}]

  def on_pvp_match_state(:preparation, _ctx), do: [{:public_event, :activate, @sub_event, {@prepare, 1}}]

  def on_pvp_match_state(:in_progress, ctx) do
    s = state(ctx)
    {mask, events} = Mask.start(s.mask, Context.now(ctx))

    sub = [
      {:door, {:spawned, :doors}, :open},
      {:public_event, :advance, @sub_event, {@prepare, 1}},
      {:public_event, :activate, @sub_event, @fight}
    ]

    {sub ++ Enum.flat_map(events, &translate(&1, mask)) ++ [{:timer, :tick, @tick_ms}], %{s | mask: mask}}
  end

  # The clock ran out: the team with more masks wins (NF: always a draw).
  def on_pvp_match_state(:time_expired, ctx) do
    s = state(ctx)

    winner =
      case Mask.leader(s.mask) do
        {:win, team} -> team
        :draw -> :draw
      end

    {[{:match, :finish, {:pvp, winner, :time_expired}}], %{s | done: true}}
  end

  def on_pvp_match_state(_state, _ctx), do: :ok

  @impl true
  def on_pvp_match_finish(winner, reason, ctx) do
    s = state(ctx)
    result = if winner == :draw or reason == :cancelled, do: :failure, else: :success

    # (a match given up in the preparation never opened the doors: who stayed must not stand behind them)
    {[
       {:cancel_timer, :tick},
       {:door, {:spawned, :doors}, :open},
       {:public_event, :complete, @sub_event, result},
       {:public_event, :complete, @event, result}
     ], Map.merge(s, %{done: true, result: {winner, reason}, refused: MapSet.new()})}
  end

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    if s.done do
      :ok
    else
      {mask, events} = Mask.tick(s.mask, Context.now(ctx))
      {Enum.flat_map(events, &translate(&1, mask)) ++ [{:timer, :tick, @tick_ms}], %{s | mask: mask}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_activate(player, unit, kind, ctx) when kind in [:activate, :plain] do
    s = state(ctx)

    cond do
      s.done ->
        :ok

      player.team == nil ->
        :ok

      # A press on anything else (a door, a prop) is not a mask press: nothing of it is read.
      unit.creature_id not in @pressed ->
        :ok

      true ->
        distance = Context.distance(player.position, unit.position)

        if distance > Rules.mask().range + @range_slack do
          refused(s, player, unit.creature_id, "too far (#{Float.round(distance, 1)} m)", ctx)
        else
          interact(s, player, unit.creature_id, Context.now(ctx), ctx)
        end
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A carrier died or left: the mask lies where it was.
  @impl true
  def on_unit_death(%{type: :player} = unit, _killer, ctx), do: drop(unit, ctx)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player} = entity, ctx), do: drop(entity, ctx)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- interactions ------------------------------------------------------------------------

  defp interact(s, player, creature_id, now, ctx) do
    guid = player.guid
    team = player.team

    result =
      cond do
        creature_id == @neutral ->
          Mask.pickup_neutral(s.mask, guid, team, now)

        creature_id == @totem[team] ->
          Mask.socket(s.mask, guid, team, now)

        creature_id in Map.values(@totem) ->
          owner = Enum.find([0, 1], &(@totem[&1] == creature_id))
          Mask.steal(s.mask, guid, team, owner, now)

        creature_id in Map.values(@dropped) ->
          owner = Enum.find([0, 1], &(@dropped[&1] == creature_id))
          Mask.pickup_dropped(s.mask, guid, team, owner, now)
      end

    case result do
      {:error, reason} ->
        refused(s, player, creature_id, reason, ctx)

      {mask, events} ->
        {Enum.flat_map(events, &translate(&1, mask)) ++ win(mask, events), %{s | mask: mask, done: s.done or mask.winner != nil}}
    end
  end

  # A press on a mask or a totem that did nothing: a line in the server's log says why, so that a match in which nobody scored
  # can be explained. One line a player and match, the first refusal, so that clicking cannot fill the log; no name in it.
  defp refused(s, player, creature_id, reason, ctx) do
    # (a match that was running when the scripts were loaded again has a state without the set)
    seen = Map.get(s, :refused, MapSet.new())

    if player.guid in seen do
      :ok
    else
      {_world, instance} = Context.zone(ctx)

      line =
        "instance #{instance}, team #{player.team}: press on creature #{creature_id} refused, #{reason}"

      {[{:log, :info, line}], Map.put(s, :refused, MapSet.put(seen, player.guid))}
    end
  end

  defp win(%Mask{winner: nil}, _events), do: []
  defp win(%Mask{winner: team}, _events), do: [{:match, :finish, {:pvp, team, :completed}}]

  defp drop(unit, ctx) do
    s = state(ctx)
    carried = Mask.carried_by(s.mask, unit.guid)
    {mask, events} = Mask.drop(s.mask, unit.guid, unit.position, Context.now(ctx))

    if events == [] do
      :ok
    else
      lua = if carried, do: Mask.lua_drop(carried), else: []
      {Enum.flat_map(events, &translate(&1, mask)) ++ for({id, arg} <- lua, do: {:lua_event, :players, id, [arg]}), %{s | mask: mask}}
    end
  end

  # -- Mask events to actions ----------------------------------------------------------------

  @doc false
  # The actions of one Mask event; `mask` is the state after it.
  def translate(event, mask), do: lua(event) ++ do_translate(event, mask)

  defp lua(event), do: for({id, arg} <- Mask.lua_events(event), do: {:lua_event, :players, id, [arg]})

  defp do_translate({:neutral_spawned, pos}, _mask),
    do: [{:spawn, @neutral, pos, tag: :neutral}, {:set_flags, {:spawned, :neutral}, @invulnerable}]

  defp do_translate({:neutral_removed}, _mask), do: [{:despawn, {:spawned, :neutral}}]

  defp do_translate({:picked_neutral, guid, team}, _mask),
    do: [{:despawn, {:spawned, :neutral}}, {:apply_aura, guid, @neutral_aura}, {:pvp, :objective, guid, :mask_picked_up, team, nil}]

  defp do_translate({:stolen, guid, thief, owner}, _mask),
    do: [
      {:apply_aura, guid, @stolen_aura[owner]},
      {:pvp, :stat, guid, :custom_1, 1},
      {:pvp, :objective, guid, :mask_stolen, thief, nil}
    ]

  defp do_translate({:dropped, guid, :neutral, pos}, _mask),
    do: [
      {:remove_aura, guid, @neutral_aura},
      {:spawn, @neutral, pos, tag: :neutral},
      {:set_flags, {:spawned, :neutral}, @invulnerable},
      {:pvp, :objective, guid, :mask_dropped, nil, nil}
    ]

  defp do_translate({:dropped, guid, {:stolen, owner}, pos}, _mask),
    do: [
      {:remove_aura, guid, @stolen_aura[owner]},
      {:spawn, @dropped[owner], pos, tag: dropped_tag(owner)},
      {:set_flags, {:spawned, dropped_tag(owner)}, @invulnerable},
      {:pvp, :objective, guid, :mask_dropped, nil, nil}
    ]

  defp do_translate({:picked_dropped, guid, _team, owner}, _mask),
    do: [{:despawn, {:spawned, dropped_tag(owner)}}, {:apply_aura, guid, @stolen_aura[owner]}]

  # The dropped mask goes home: its creature goes (its owner's team sent it, or it timed out).
  defp do_translate({:recovered, owner, _why}, _mask), do: [{:despawn, {:spawned, dropped_tag(owner)}}]

  defp do_translate({:socketed, guid, team, kind}, mask) do
    aura = if kind == :neutral, do: @neutral_aura, else: @stolen_aura[elem(kind, 1)]

    [
      {:remove_aura, guid, aura},
      {:pvp, :stat, guid, :objectives, 1},
      {:pvp, :objective, guid, :mask_placed, team, mask.score[team]},
      {:public_event, :advance, @event, {@objective[team], 1}}
    ]
  end

  defp do_translate({:score, team, n}, _mask), do: [{:log, :info, "team #{team} has #{n} masks"}]
  defp do_translate({:won, team}, _mask), do: [{:log, :info, "team #{team} has won"}]
  defp do_translate(_event, _mask), do: []

  defp dropped_tag(owner), do: :"dropped_#{owner}"

  # -- data --------------------------------------------------------------------------------------

  defp config do
    case BezgelorData.Instances.get("walatiki-temple") do
      %{"pvp" => pvp} -> pvp
      _ -> raise "walatiki-temple instance data missing"
    end
  end

  defp doors, do: BezgelorData.Instances.get("walatiki-temple")["doors"] || []
end
