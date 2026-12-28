defmodule BezgelorWorld.Scripts.Escorts do
  @moduledoc """
  Walks the escort and watch objectives' units (bez-yvb, `BezgelorWorld.Escorts`), but for the anomalies
  (`BezgelorWorld.AnomalyChases`). Bound by `BezgelorWorld.Script.Registry` to every world that has such a unit,
  beside the world's own scripts.

  A player whose escort objective can be done now (`Escorts.ready?/2`: its quest accepted, the objective
  open, the required objectives before it done) and who stands within `Escorts.start_range/0` of the
  route's start, or of its end (a watch: within `Escorts.watch_range/0` of its end), gets their own copy of
  the unit at the route's start, facing along the route. It walks the route point by point (`{:move_to, ...}`, the creature mover) at the
  route's speed:

    * at a point that has a node event it uses the nearest unit of the event's creature for the player
      (`{:use_unit, ...}`: Calidor's Strange Panels, 6878);
    * a **protect** escort's unit (5064) is met by its quest's attackers in small groups at points along
      the route (`waves/3`), and digs its quest's collect units up there for its player to pick up
      (`dug_up/3`); the attackers' hits on it are dealt by the run itself (`mauled/2`), because a
      creature's AI fights players only;
    * an escort's unit waits at a point while its player is farther than `Escorts.wait_range/0` from it,
      and goes on when they come back; a route with `lines` has it call them then, scold one it has lost, and speak
      as it sets out, nears the end and arrives; a player who went on ahead along the way (nearest a point it
      has not yet passed) is not waited for, and not lost;
    * at the last point the objective is done (`{:advance_objective, ...}`); the unit stays
      `Escorts.park_ms/0`, then goes.

  The escort fails, and its unit goes, when the player leaves the zone or logs out, dies, abandons the
  quest, falls farther than `Escorts.fail_range/0` behind the unit (one ahead of it is not lost; a watch:
  leaves `Escorts.watch_range/0` of its end), or the unit dies (it is passive, and can be attacked as its
  faction allows). The objective stays open: the player starts it again by coming back. The world's own
  units of that creature (Calidor where he gives his quests) are out of the escorting player's view while
  their copy walks (`{:hide_from, ...}`), and back after it.

  One copy per player: two players escort two units, each credited for their own. Designed
  (docs/design/designed-values.md, "Escorts and tours").
  """
  use BezgelorWorld.Script

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @tick_ms 1_000
  # An escort checks back this often while it waits for its player.
  @wait_ms 1_000
  # A unit with a `call` line speaks to a player this near.
  @call_range 15.0

  @impl true
  def on_load(ctx) do
    world_id = args(ctx)[:world_id] || elem(Context.zone(ctx), 0)
    {[{:timer, :tick, @tick_ms}], %{routes: Escorts.for_world(world_id), runs: %{}, n: 0, called: MapSet.new()}}
  end

  # -- starting ---------------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: guid} = player, quest_id, new, _old, ctx) do
    s = state(ctx)

    # Abandoned, or done some other way: its escorts end (one that arrived parks first).
    {fail, s} =
      if new != 1,
        do:
          stop_runs(s, ctx, fn {g, _}, run ->
            g == guid and run.route.quest_id == quest_id and not run.done
          end),
        else: {[], s}

    {start, s} = start_ready(s, ctx, [player])
    {fail ++ start, s}
  end

  @impl true
  def on_objective_update(player, _quest_id, _index, _progress, ctx),
    do: start_ready(state(ctx), ctx, [player])

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    lost =
      for {key, run} <- s.runs, failed?(key, run, ctx), left_behind?(run, ctx), action <- line(run, :lost), do: action

    {fail, s} = stop_runs(s, ctx, &failed?(&1, &2, ctx))
    fail = lost ++ fail
    {start, s} = start_ready(s, ctx, Context.players(ctx))
    {maul, s} = mauled(s, ctx)
    {call, s} = calls(s, ctx)
    {fail ++ start ++ maul ++ call ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({:leg, key, leg}, _data, ctx), do: leg_end(state(ctx), key, leg, ctx)

  def on_timer({:park, key}, _data, ctx) do
    s = state(ctx)

    case s.runs[key] do
      %{done: true} = run -> {finish(run), %{s | runs: Map.delete(s.runs, key)}}
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # A route with a `call` line: the world's own unit at its start says it to a player who comes near while the step before
  # the walk is open, once each time they enter the zone ("You! Grab that urn and follow me.", An Earnest Request).
  defp calls(s, ctx) do
    for %{lines: %{call: text}, index: index, points: [start | _]} = route when index > 0 <- s.routes,
        player <- Context.players(ctx),
        key = {player.guid, route.objective_id},
        not MapSet.member?(s.called, key),
        flat(player.position, start) <= @call_range,
        log = Context.quest_log(ctx, player.guid),
        log != nil and QuestLog.objective_active?(log, route.quest_id, index - 1),
        unit = caller(route, start, ctx),
        unit != nil,
        reduce: {[], s} do
      {actions, s} -> {actions ++ [{:say, unit, {:text_id, text}}], %{s | called: MapSet.put(s.called, key)}}
    end
  end

  defp caller(route, start, ctx) do
    route
    |> Escorts.creatures()
    |> Enum.flat_map(&Context.creatures(ctx, &1))
    |> Enum.filter(&(flat(&1.position, start) <= @call_range))
    |> Enum.min_by(&flat(&1.position, start), fn -> %{guid: nil} end)
    |> Map.get(:guid)
  end

  # -- failing ----------------------------------------------------------------------------------

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)
    s = %{s | called: MapSet.reject(s.called, fn {g, _} -> g == guid end)}
    stop_runs(s, ctx, fn {g, _}, _run -> g == guid end)
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx),
    do: stop_runs(state(ctx), ctx, fn {g, _}, run -> g == guid and not run.done end)

  def on_unit_death(%{guid: unit}, _killer, ctx),
    do: stop_runs(state(ctx), ctx, fn _key, run -> not run.done and unit in units(run, ctx) end)

  # -- runs -------------------------------------------------------------------------------------

  defp start_ready(s, ctx, players) do
    Enum.reduce(players, {[], s}, fn player, acc ->
      Enum.reduce(s.routes, acc, fn route, {actions, s} ->
        key = {player.guid, route.objective_id}

        if not Map.has_key?(s.runs, key) and player.alive? and starts_for?(player, route) and
             Escorts.ready?(Context.quest_log(ctx, player.guid), route) do
          {more, s} = start(s, key, route, ctx)
          {actions ++ more, s}
        else
          {actions, s}
        end
      end)
    end)
  end

  # A watch starts near its end. An escort starts near its start, and also near its end: a player who waits at
  # the destination (the quest's marker is there) has the unit come to them from the start (docs/design/
  # designed-values.md, "Escorts and tours", rule 1).
  defp starts_for?(player, %{kind: :watch, points: points}),
    do: flat(player.position, List.last(points)) <= Escorts.watch_range()

  defp starts_for?(player, %{points: [start | _] = points}),
    do:
      flat(player.position, start) <= Escorts.start_range() or
        flat(player.position, List.last(points)) <= Escorts.start_range()

  defp start(s, {guid, _} = key, route, ctx) do
    n = s.n + 1
    tag = {:escort, guid, route.objective_id, n}
    [start, next | _] = route.points

    # The unit: the route's creature, or the copy of it the player's quest state shows (Escorts.walker/2).
    # The world's own units of it and its copies: out of this player's view while theirs walks.
    walker = Escorts.walker(route, Context.quest_log(ctx, guid))
    spawned = s.runs |> Map.values() |> Enum.flat_map(&Context.spawned(ctx, &1.tag))

    home =
      for id <- Escorts.creatures(route),
          c <- Context.creatures(ctx, id),
          c.guid not in spawned,
          do: c.guid

    run = %{
      key: key,
      guid: guid,
      route: route,
      tag: tag,
      leg: 1,
      done: false,
      # Has it called to a player who fell behind and has not caught up since (`line/2`)?
      called: false,
      hidden: home,
      # A protect escort: the wave points it has already sent (point index => true), and the
      # truffle points it has already dug up.
      waves: MapSet.new(),
      dug: MapSet.new()
    }

    actions =
      Enum.map(home, &{:hide_from, guid, &1}) ++
        [
          {:spawn, walker, start, %{tag: tag, yaw: yaw(start, next)}},
          {:set_flags, {:spawned, tag}, %{passive: true}}
        ] ++ line(run, :start) ++ walk(run, start)

    {actions, %{s | n: n, runs: Map.put(s.runs, key, run)}}
  end

  # Walk to the run's next point; check back when it should be there.
  defp walk(%{route: route, leg: leg, key: key, tag: tag}, from) do
    to = Enum.at(route.points, leg)
    speed = Escorts.speed(route)
    ms = max(round(flat(from, to) / speed * 1000), 50)
    [{:move_to, {:spawned, tag}, to, speed}, {:timer, {:leg, key, leg}, ms}]
  end

  defp leg_end(s, key, leg, ctx) do
    case s.runs[key] do
      %{leg: ^leg, done: false} = run ->
        unit = unit_view(run, ctx)
        player = Context.player(ctx, run.guid)
        at = Enum.at(run.route.points, leg)
        last? = leg == length(run.route.points) - 1

        cond do
          unit == nil or player == nil ->
            :ok

          # Still at the point it reached: wait for the player who fell behind (an escort only).
          run.route.kind == :escort and not last? and
            flat(player.position, unit.position) > Escorts.wait_range() and
              not ahead?(player, run) ->
            # (it calls once, however long the player takes)
            call = if run.called, do: [], else: line(run, :far)
            {call ++ [{:timer, {:leg, key, leg}, @wait_ms}], put_run(s, %{run | called: true})}

          last? ->
            done = %{run | done: true}

            {more, done} = at_point(done, leg, ctx)

            challenge = if id = run.route.challenge_id, do: [{:challenge, run.guid, {:advance, 1}, id}], else: []
            actions = more ++ line(run, :end) ++ challenge ++ [{:advance_objective, run.guid, run.route.objective_id, 1}]

            {actions ++ [{:timer, {:park, key}, Escorts.park_ms()}], put_run(s, done)}

          true ->
            # (a player who trails at the edge of her patience is not called again at every point: only one who had caught up)
            called = run.called and flat(player.position, unit.position) > Escorts.wait_range() / 2
            next = %{run | leg: leg + 1, called: called}
            {more, next} = at_point(next, leg, ctx)
            near = if leg == div(4 * length(run.route.points), 5), do: line(run, :near), else: []
            {event(run, leg, ctx) ++ more ++ near ++ walk(next, at), put_run(s, next)}
        end

      _ ->
        :ok
    end
  end

  # -- a protect escort's attackers and its dug-up truffles ----------------------------------------

  # What the walker does when it gets to point `leg`: its attackers come at it, and it digs a truffle
  # up. The last point goes through it too, so a route whose last mark fell there is not skipped.
  defp at_point(run, leg, ctx) do
    {waves, run} = waves(run, leg, ctx)
    {dug, run} = dug_up(run, leg, ctx)
    {waves ++ dug, run}
  end

  # The quest's attackers come at the walker in a group of `Escorts.attacker_group/1`, on a ring
  # `Escorts.attacker_offset/0` round it, at each of the route's wave points, when the walker gets
  # there. They enter the fight on the escorting player, the one the walker is for (`{:fixate, ...}`:
  # plain aggro would take the nearest, a bystander or a player of another quest that names them), and
  # their leash is long enough to follow the walk along the route.
  defp waves(%{route: route} = run, leg, ctx) do
    with [_ | _] = attacker_ids <- Escorts.attackers(route),
         true <- Enum.any?(Escorts.attacker_nodes(route), &(elem(&1, 0) == leg)),
         false <- MapSet.member?(run.waves, leg),
         %{position: at} <- unit_view(run, ctx) do
      group = Escorts.attacker_group(route)
      offset = Escorts.attacker_offset()
      tag = {:wave, run.tag, leg}

      spawns =
        for n <- 0..(group - 1) do
          angle = 2 * :math.pi() * n / group
          attacker = Enum.at(attacker_ids, rem(n, length(attacker_ids)))
          x = elem(at, 0) + offset * :math.cos(angle)
          z = elem(at, 2) + offset * :math.sin(angle)
          {:spawn, attacker, {x, elem(at, 1), z}, %{tag: tag, ground: true, aggro: true}}
        end

      {spawns ++
         [
           {:set_leash, {:spawned, tag}, Escorts.attacker_leash()},
           {:fixate, {:spawned, tag}, run.guid, Escorts.attacker_fixate_ms()}
         ], %{run | waves: MapSet.put(run.waves, leg)}}
    else
      _ -> {[], run}
    end
  end

  # A truffle is dug up at each of the route's truffle points, where the walker stands, for the
  # escorting player alone (`only_for`), usable only by them.
  defp dug_up(%{route: route, guid: guid} = run, leg, _ctx) do
    with creature_id when is_integer(creature_id) <- route.truffle_creature_id,
         true <- Enum.any?(Escorts.truffles(route), &(elem(&1, 0) == leg)),
         false <- MapSet.member?(run.dug, leg) do
      {x, y, z} = Enum.at(route.points, leg)
      offset = Escorts.truffle_offset()
      tag = {:truffle, run.tag, leg}

      {[{:spawn, creature_id, {x + offset, y, z}, %{tag: tag, only_for: guid}}],
       %{run | dug: MapSet.put(run.dug, leg)}}
    else
      _ -> {[], run}
    end
  end

  # The group's attacks on the walker. A creature's own AI fights players only
  # (`Zone.CreatureCombat.aggro_target/3`, `CreatureCombat.fight/3`), so a Pumera cannot swing at
  # Mr. Wiggles however it is fixated; the escort deals their hits on him instead, each second they
  # stand beside him (`{:set_health, ...}`, not damage: a hit with a creature for its source would put
  # the passive walker in combat and send it home). Ignore a group and the walker falls, and his death
  # fails the escort as any unit's does.
  defp mauled(s, ctx) do
    Enum.reduce(s.runs, {[], s}, fn {_key, run}, {actions, s} ->
      case mauled_run(run, ctx) do
        nil -> {actions, s}
        action -> {actions ++ [action], s}
      end
    end)
  end

  defp mauled_run(%{done: true}, _ctx), do: nil

  defp mauled_run(%{route: route} = run, ctx) do
    with [_ | _] <- Escorts.attackers(route),
         %{position: at, health: health, max_health: max} when is_integer(health) and health > 0 <-
           unit_view(run, ctx) do
      standing = standing_attackers(run, at, ctx)
      share = min(standing * Escorts.attacker_maul(), Escorts.attacker_maul_cap())
      amount = round(max * share)

      if amount > 0, do: {:set_health, walker_guid(run, ctx), max(health - amount, 0)}
    else
      _ -> nil
    end
  end

  # How many of the run's attackers stand within `Escorts.attacker_maul_range/0` of the walker.
  defp standing_attackers(run, at, ctx) do
    guids =
      for node <- MapSet.to_list(run.waves),
          guid <- Context.spawned(ctx, {:wave, run.tag, node}),
          %{alive?: true, position: position} <- [Context.creature(ctx, guid)],
          flat(position, at) <= Escorts.attacker_maul_range(),
          do: guid

    length(guids)
  end

  defp walker_guid(run, ctx) do
    case units(run, ctx) do
      [guid | _] -> guid
      [] -> nil
    end
  end

  # -- node events and failing ---------------------------------------------------------------------

  # A node event at point `leg`: the player uses the nearest unit of its creature where the data saw it.
  defp event(run, leg, ctx) do
    with %{creature_id: creature_id, at: [x, y, z]} <- run.route.events[leg],
         %{guid: unit} <-
           ctx
           |> Context.creatures(creature_id)
           |> Enum.filter(&(flat(&1.position, {x, y, z}) <= Escorts.event_range()))
           |> Enum.min_by(&flat(&1.position, {x, y, z}), fn -> nil end) do
      [{:use_unit, run.guid, unit}]
    else
      _ -> []
    end
  end

  defp failed?(_key, %{done: true}, _ctx), do: false

  defp failed?(_key, run, ctx) do
    player = Context.player(ctx, run.guid)
    unit = unit_view(run, ctx)

    cond do
      player == nil or not player.alive? ->
        true

      Context.quest_state(ctx, run.guid, run.route.quest_id) != 1 ->
        true

      unit == nil or not unit.alive? ->
        true

      run.route.kind == :watch ->
        flat(player.position, List.last(run.route.points)) > Escorts.watch_range()

      true ->
        flat(player.position, unit.position) > Escorts.fail_range() and not ahead?(player, run)
    end
  end

  # Did a failed escort lose its player, who is still about, by distance alone?
  defp left_behind?(run, ctx) do
    player = Context.player(ctx, run.guid)

    player != nil and player.alive? and unit_view(run, ctx) != nil and
      Context.quest_state(ctx, run.guid, run.route.quest_id) == 1
  end

  # The unit's line `which` of the route (`Escorts.route/1`), if it has one.
  defp line(run, which) do
    case run.route.lines[which] do
      id when is_integer(id) -> [{:say, {:spawned, run.tag}, {:text_id, id}}]
      _ -> []
    end
  end

  # Has the follower gone on ahead along the way: is the route's point nearest them (sideways) one the unit
  # has not yet passed, and within `Escorts.fail_range/0` of them? The quest's marker is often where the walk
  # ends ("Follow Sera Melfield to the Hologram Base", 5014): a player who went there is not waited for and
  # not lost; the unit goes on to them. One nearest a point it has passed has fallen behind.
  defp ahead?(player, %{route: %{points: points}, leg: leg}) do
    {nearest, index} =
      points
      |> Enum.with_index()
      |> Enum.min_by(fn {point, _index} -> flat(player.position, point) end)

    index >= leg and flat(player.position, nearest) <= Escorts.fail_range()
  end

  # End the runs `match?` picks: their units go and the world's are shown again.
  defp stop_runs(s, _ctx, match?) do
    {stopped, kept} = Enum.split_with(s.runs, fn {key, run} -> match?.(key, run) end)
    {Enum.flat_map(stopped, fn {_key, run} -> finish(run) end), %{s | runs: Map.new(kept)}}
  end

  defp finish(run) do
    [{:despawn, {:spawned, run.tag}}] ++
      Enum.map(tags(run), &{:despawn, {:spawned, &1}}) ++
      Enum.map(run.hidden, &{:show_to, run.guid, &1})
  end

  # The tags of the units a protect escort's run made besides its walker: a wave's attackers and a
  # dug-up truffle each have one of their own.
  defp tags(run),
    do:
      Enum.map(MapSet.to_list(run.waves), &{:wave, run.tag, &1}) ++
        Enum.map(MapSet.to_list(run.dug), &{:truffle, run.tag, &1})

  defp put_run(s, run), do: %{s | runs: Map.put(s.runs, run.key, run)}

  defp units(run, ctx), do: Context.spawned(ctx, run.tag)

  defp unit_view(run, ctx) do
    case units(run, ctx) do
      [unit | _] -> Context.creature(ctx, unit)
      [] -> nil
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  # The facing from `a` to `b` (the client's yaw: atan2(-dx, -dz)).
  defp yaw({ax, _, az}, {bx, _, bz}), do: :math.atan2(-(bx - ax), -(bz - az))
end
