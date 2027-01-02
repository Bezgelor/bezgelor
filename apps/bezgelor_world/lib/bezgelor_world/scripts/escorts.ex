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
      has not yet passed; for a way that ends beside its start see `at_home/4`) is not waited for, and not lost;
    * a route with a **scene** (`Escorts.route/1`; 4749's Pack Kurg, as a recording shows it) has companions who walk
      behind the unit, and ambushes: at the point of one the attackers come at it from ahead, the unit stands and its
      companions run at them until the last is dead, then it goes on. An ambush waits for its player, one who went ahead too;
    * at the last point the objective is done (`{:advance_objective, ...}`); the unit stays
      `Escorts.park_ms/0`, then goes (in a scene at once: a parked one stands there from then on).

  An escort that `starts_on_use` waits where the world's own unit stands: the player's copy takes its place there when
  they have used it, and not before, wherever they are.

  The escort fails, and its unit goes, when the player leaves the zone or logs out, dies, abandons the
  quest, falls farther than `Escorts.fail_range/0` behind the unit (one ahead of it is not lost; a watch:
  leaves `Escorts.watch_range/0` of its end), or the unit dies (it is passive, and can be attacked as its
  faction allows). The objective stays open: the player starts it again by coming back (or by the use). The world's own
  units of that creature (Calidor where he gives his quests) are out of the escorting player's view while
  their copy walks (`{:hide_from, ...}`), and back after it.

  One copy per player: two players escort two units, each credited for their own. Designed
  (docs/design/designed-values.md, "Escorts and tours").
  """
  use BezgelorWorld.Script

  alias BezgelorProtocol.Packets.World.ServerCombatLog
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.CreatureCombat

  # The client's combat log: a Damage effect (Spell4EffectType 8) that hit (CombatResult 2), physical (1).
  @effect_damage 0x08
  @combat_result_hit 2
  @damage_physical 1

  @tick_ms 1_000
  # An escort checks back this often while it waits for its player.
  @wait_ms 1_000
  # A unit with a `call` line speaks to a player this near.
  @call_range 15.0
  # Who is this near the end of a way that ends beside its start has gone ahead to it (`at_home/4`; designed).
  @end_range 10.0
  # An ambush (designed, docs/design/designed-values.md, "Escorts and tours"): how far ahead of the unit its attackers
  # come up and how far apart, how often it is looked at, how fast the companions run at them, how near they fight.
  @ambush_ahead 12.0
  @ambush_apart 3.0
  @ambush_ms 500
  @companion_run 7.0
  @companion_reach 2.0
  # A unit whose use starts an escort stands this near the start of its way.
  @use_range 5.0
  # In a scene the unit used stays in view this long beside the player's own, which its client fades in meanwhile: hidden at
  # once it left an empty place for half a second (seen in the client; the recording has one kurg throughout).
  @overlap_ms 1_000
  # The companions stand about where the escort ended for a while.
  @linger_ms 10_000

  @impl true
  def on_load(ctx) do
    world_id = args(ctx)[:world_id] || elem(Context.zone(ctx), 0)

    {[{:timer, :tick, @tick_ms}],
     %{routes: Escorts.for_world(world_id), runs: %{}, n: 0, called: MapSet.new()}}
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
      for {key, run} <- s.runs,
          failed?(key, run, ctx),
          left_behind?(run, ctx),
          action <- line(run, :lost),
          do: action

    {fail, s} = stop_runs(s, ctx, &failed?(&1, &2, ctx))
    fail = lost ++ fail
    {start, s} = start_ready(s, ctx, Context.players(ctx))
    {maul, s} = mauled(s, ctx)
    {call, s} = calls(s, ctx)
    {fail ++ start ++ maul ++ call ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({:leg, key, leg}, _data, ctx), do: leg_end(state(ctx), key, leg, ctx)

  def on_timer({:depart, key}, from, ctx) do
    case state(ctx).runs[key] do
      %{done: false} = run -> walk(run, from, ctx)
      _ -> :ok
    end
  end

  def on_timer({:hide, {guid, _} = key}, home, ctx) do
    if Map.has_key?(state(ctx).runs, key), do: Enum.map(home, &{:hide_from, guid, &1}), else: :ok
  end

  def on_timer({:greeting, _key, _i}, %{creature_id: id, text_id: text}, _ctx),
    do: [{:say, {:creature_id, id}, {:text_id, text}}]

  def on_timer({:park, key}, _data, ctx) do
    s = state(ctx)

    case s.runs[key] do
      %{done: true} = run -> {finish(run), %{s | runs: Map.delete(s.runs, key)}}
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The player used the world's own unit of an escort that starts so.
  @impl true
  def on_activate(player, %{creature_id: creature_id, guid: unit}, :activate, ctx) do
    s = state(ctx)

    with %{} = route <-
           Enum.find(s.routes, &(&1.starts_on_use and creature_id in Escorts.creatures(&1))),
         key = {player.guid, route.objective_id},
         false <- Map.has_key?(s.runs, key),
         %{alive?: true} <- Context.player(ctx, player.guid),
         %{position: at} <- Context.creature(ctx, unit),
         # (where the way starts: another player's, on its road, starts nothing)
         true <- flat(at, hd(route.points)) <= @use_range,
         true <- Escorts.ready?(Context.quest_log(ctx, player.guid), route) do
      start(s, key, route, ctx, at)
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # A route with a `call` line: the world's own unit at its start says it to a player who comes near while the step before
  # the walk is open, once each time they enter the zone ("You! Grab that urn and follow me.", An Earnest Request).
  defp calls(s, ctx) do
    for %{lines: %{call: text}, index: index, points: [start | _]} = route when index > 0 <-
          s.routes,
        player <- Context.players(ctx),
        key = {player.guid, route.objective_id},
        not MapSet.member?(s.called, key),
        flat(player.position, start) <= @call_range,
        log = Context.quest_log(ctx, player.guid),
        log != nil and QuestLog.objective_active?(log, route.quest_id, index - 1),
        unit = caller(route, start, ctx),
        unit != nil,
        reduce: {[], s} do
      {actions, s} ->
        {actions ++ [{:say, unit, {:text_id, text}}], %{s | called: MapSet.put(s.called, key)}}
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

        if not route.starts_on_use and not Map.has_key?(s.runs, key) and player.alive? and
             starts_for?(player, route) and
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
  # designed-values.md, "Escorts and tours", rule 1). One that `starts_on_use` starts by neither.
  defp starts_for?(player, %{kind: :watch, points: points}),
    do: flat(player.position, List.last(points)) <= Escorts.watch_range()

  defp starts_for?(player, %{points: [start | _] = points} = route),
    do:
      flat(player.position, start) <= Escorts.start_range() or
        flat(player.position, List.last(points)) <= Escorts.start_range() or
        at_marker?(player, route)

  # Is the player at the objective's marker, where the walk ends elsewhere (the pad inside, the marker at the surface)?
  defp at_marker?(player, %{marker: {_, _, _} = marker}),
    do: flat(player.position, marker) <= Escorts.start_range()

  defp at_marker?(_player, _route), do: false

  defp start(s, {guid, _} = key, route, ctx, at \\ nil) do
    n = s.n + 1
    tag = {:escort, guid, route.objective_id, n}
    [first, next | _] = route.points
    start = at || first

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
      # A protect escort or a scene's ambushes: the wave points it has already sent (point index => true), and the
      # truffle points it has already dug up.
      waves: MapSet.new(),
      dug: MapSet.new()
    }

    actions =
      hide(run, home) ++
        [
          {:spawn, walker, start, %{tag: tag, yaw: yaw(start, next)}},
          {:set_flags, {:spawned, tag}, %{passive: true}}
        ] ++ line(run, :start) ++ set_out(run, start, next, ctx)

    {actions, %{s | n: n, runs: Map.put(s.runs, key, run)}}
  end

  defp hide(%{route: %{scene: nil}, guid: guid}, home),
    do: Enum.map(home, &{:hide_from, guid, &1})

  defp hide(run, home), do: [{:timer, {:hide, run.key}, @overlap_ms, home}]

  # On the way at once, or as the scene has it: the companions come up behind the unit, the first of them speaks, and it
  # sets out after a moment.
  defp set_out(%{route: %{scene: %{} = scene}} = run, start, next, _ctx) do
    companions =
      for {{creature_id, behind}, i} <- Enum.with_index(companions(run.route)),
          tag = companion(run, i),
          action <- [
            {:spawn, creature_id, trail(start, next, -behind),
             %{tag: tag, yaw: yaw(start, next), ground: true}},
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}}
          ],
          do: action

    companions ++
      [
        {:say, {:spawned, companion(run, 0)}, {:text_id, scene.companions.text_id}},
        {:apply_aura, run.guid, scene.player_spell},
        {:timer, {:depart, run.key}, scene.depart_ms, start}
      ]
  end

  defp set_out(run, start, _next, ctx), do: walk(run, start, ctx)

  # Walk to the run's next point; check back when it should be there.
  defp walk(%{route: route, leg: leg, key: key, tag: tag} = run, from, ctx) do
    to = Enum.at(route.points, leg)
    speed = Escorts.speed(route)
    ms = max(round(flat(from, to) / speed * 1000), 50)

    [{:move_to, {:spawned, tag}, to, speed}, {:timer, {:leg, key, leg}, ms}] ++
      along(run, from, to, ms, ctx)
  end

  # The companions of the scene, each as far behind the unit as it keeps, in the time the unit takes.
  defp along(run, from, to, ms, ctx) do
    for {{_creature_id, behind}, i} <- Enum.with_index(companions(run.route)),
        unit <- Context.spawned(ctx, companion(run, i)),
        %{position: at} <- [Context.creature(ctx, unit)],
        goal = behind([to, from | before(run)], behind),
        away = flat(at, goal),
        away > 0.5,
        do: {:move_to, unit, goal, min(away / ms * 1000, @companion_run)}
  end

  # The points the unit has passed before the leg it is on, the last first.
  defp before(run), do: run.route.points |> Enum.take(max(run.leg - 1, 0)) |> Enum.reverse()

  # The point `metres` back along the way.
  defp behind([a, b | rest], metres) do
    length = flat(a, b)

    cond do
      length >= metres and length > 0 -> trail(a, b, metres)
      rest == [] -> b
      true -> behind([b | rest], metres - length)
    end
  end

  defp companions(%{scene: %{companions: %{creature_ids: ids, behind: behind}}}),
    do: Enum.zip(ids, behind)

  defp companions(_route), do: []

  defp companion(run, i), do: {:companion, run.tag, i}

  # The point `metres` from `a` towards `b` (away from it when negative).
  defp trail({ax, ay, az} = a, {bx, by, bz} = b, metres) do
    k = metres / max(flat(a, b), 0.1)
    {ax + (bx - ax) * k, ay + (by - ay) * k, az + (bz - az) * k}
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

          # An ambush of the scene here waits for the player, ahead or behind.
          Escorts.ambush(run.route, leg) != nil and not MapSet.member?(run.waves, leg) and
              flat(player.position, unit.position) > Escorts.wait_range() ->
            [{:timer, {:leg, key, leg}, @wait_ms}]

          # It stands until the last of them is dead.
          (ambush = Escorts.ambush(run.route, leg)) != nil and
              (not MapSet.member?(run.waves, leg) or foes(run, leg, ctx) != []) ->
            {actions, run} =
              if MapSet.member?(run.waves, leg),
                do: {fight(run, leg, player, ctx), run},
                else: ambush(run, leg, ambush, unit)

            {actions ++ [{:timer, {:leg, key, leg}, @ambush_ms}], put_run(s, run)}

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

            challenge =
              if id = run.route.challenge_id,
                do: [{:challenge, run.guid, {:advance, 1}, id}],
                else: []

            actions =
              more ++
                line(run, :end) ++
                challenge ++ [{:advance_objective, run.guid, run.route.objective_id, 1}]

            {actions ++ arrive(done), put_run(s, done)}

          true ->
            # (a player who trails at the edge of her patience is not called again at every point: only one who had caught up)
            called =
              run.called and flat(player.position, unit.position) > Escorts.wait_range() / 2

            next = %{run | leg: leg + 1, called: called}
            {more, next} = at_point(next, leg, ctx)
            near = if leg == div(4 * length(run.route.points), 5), do: line(run, :near), else: []

            rest =
              for i <- ambushed(run, leg), do: {:show_fight, {:spawned, companion(run, i)}, false}

            {event(run, leg, ctx) ++ more ++ near ++ rest ++ walk(next, at, ctx),
             put_run(s, next)}
        end

      _ ->
        :ok
    end
  end

  # The unit stays a moment and goes. In a scene the parked one of the quest's end (a copy whose visibility gate opens
  # with the quest achieved) takes its place at once, those there greet it, and the companions walk on to that one and
  # stand about.
  defp arrive(%{route: %{scene: %{} = scene}, key: key} = run) do
    greetings =
      for {greeting, i} <- Enum.with_index(scene.greetings),
          do: {:timer, {:greeting, key, i}, max(greeting.after_ms, 1), greeting}

    walk_on =
      for {_companion, i} <- Enum.with_index(companions(run.route)),
          goal = trail(run.route.destination, List.last(run.route.points), 4.0 + 3.0 * i),
          do: {:move_to, {:spawned, companion(run, i)}, goal, Escorts.speed(run.route)}

    [{:despawn, {:spawned, run.tag}}, {:remove_aura, run.guid, scene.player_spell}] ++
      Enum.map(run.hidden, &{:show_to, run.guid, &1}) ++
      greetings ++ walk_on ++ [{:timer, {:park, key}, @linger_ms}]
  end

  defp arrive(run), do: [{:timer, {:park, run.key}, Escorts.park_ms()}]

  # -- a scene's ambushes ----------------------------------------------------------------------------

  # The attackers come up ahead on the road, side by side, and go for the escorting player (as a protect escort's do,
  # `waves/3`, whose tags, leash and blows on the unit they share). A map script's spawns give loot and experience: the
  # recording shows the loot and the money.
  defp ambush(run, leg, %{creature_ids: ids, text_id: text, speaker: speaker}, %{position: at}) do
    tag = {:wave, run.tag, leg}
    next = Enum.at(run.route.points, leg + 1) || at
    {x, y, z} = trail(at, next, @ambush_ahead)
    # (across the road)
    across = yaw(at, next) + :math.pi() / 2

    spawns =
      for {id, i} <- Enum.with_index(ids) do
        aside = (i - (length(ids) - 1) / 2) * @ambush_apart

        {:spawn, id, {x + aside * :math.sin(across), y, z + aside * :math.cos(across)},
         %{tag: tag, ground: true, aggro: true, yaw: yaw(next, at)}}
      end

    says =
      if speaker == "attacker", do: {:spawned, tag}, else: {:spawned, companion(run, 0)}

    {spawns ++
       [
         {:say, says, {:text_id, text}},
         {:set_leash, {:spawned, tag}, Escorts.attacker_leash()},
         {:fixate, {:spawned, tag}, run.guid, Escorts.attacker_fixate_ms()}
       ], %{run | waves: MapSet.put(run.waves, leg)}}
  end

  # Each companion runs at the nearest attacker and strikes at it (for show: `visual_only`; a creature fights players
  # only, and the player is to win the fight); an attacker who gave the fight up goes for the player again.
  defp fight(run, leg, player, ctx) do
    foes = foes(run, leg, ctx)

    again =
      for %{in_combat?: false, guid: foe, position: at} <- foes,
          flat(player.position, at) <= Escorts.attacker_leash(),
          do: {:engage, foe, player.guid}

    strikes =
      for {_companion, i} <- Enum.with_index(companions(run.route)),
          unit <- Context.spawned(ctx, companion(run, i)),
          %{position: at} = view <- [Context.creature(ctx, unit)],
          foe = Enum.min_by(foes, &flat(&1.position, at)),
          action <- strike(view, foe, ctx),
          do: action

    again ++ strikes
  end

  defp strike(%{guid: unit, position: at} = view, foe, ctx) do
    if flat(at, foe.position) > @companion_reach + 1.0 do
      [
        {:show_fight, unit, true},
        {:move_to, unit, trail(foe.position, at, @companion_reach), @companion_run}
      ]
    else
      case CreatureCombat.auto_attacks(view.creature_id, view[:display_info]) do
        [spell | _] ->
          if Context.casting?(ctx, unit),
            do: [],
            else: [{:cast, unit, spell, foe.guid, visual_only: true, visual_target: true}]

        [] ->
          []
      end
    end
  end

  # The living attackers of the ambush at point `leg`.
  defp foes(run, leg, ctx) do
    for guid <- Context.spawned(ctx, {:wave, run.tag, leg}),
        %{alive?: true} = foe <- [Context.creature(ctx, guid)],
        do: foe
  end

  # The companions who fought at point `leg`, by their places.
  defp ambushed(run, leg) do
    if Escorts.ambush(run.route, leg),
      do: Enum.to_list(0..(length(companions(run.route)) - 1)//1),
      else: []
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
  # the passive walker in combat and send it home). The escorting player's combat log names the
  # attacker of each share, with the creature's own auto-attack (`mauled_log/5`): without it the
  # walker's health fell with nothing shown as the cause, and the player took it for their own pets'
  # doing (report 2713). Ignore a group and the walker falls, and his death fails the escort as any
  # unit's does.
  defp mauled(s, ctx) do
    Enum.reduce(s.runs, {[], s}, fn {_key, run}, {actions, s} ->
      {actions ++ mauled_run(run, ctx), s}
    end)
  end

  defp mauled_run(%{done: true}, _ctx), do: []

  defp mauled_run(run, ctx) do
    with true <- MapSet.size(run.waves) > 0,
         %{position: at, health: health, max_health: max} when is_integer(health) and health > 0 <-
           unit_view(run, ctx) do
      standing = standing_attackers(run, at, ctx)
      # (in a scene the attackers never bring it below a tenth: its ambushes come one after the other and nothing heals
      # it between them, so a player who fights slowly would lose it at the last one, each time)
      floor = if run.route[:scene], do: min(health, div(max, 10)), else: 0
      share = min(length(standing) * maul(run), Escorts.attacker_maul_cap())
      amount = min(round(max * share), health - floor)
      walker = walker_guid(run, ctx)

      if amount > 0 do
        # (the log first: at 0 the health action is the walker's death)
        mauled_log(run.guid, walker, standing, amount, amount == health) ++
          [{:set_health, walker, health - amount}]
      else
        []
      end
    else
      _ -> []
    end
  end

  # (in a scene what the recording shows of the ambush under way, else the designed share)
  defp maul(run) do
    case Escorts.ambush(run.route, run.leg) do
      %{maul: share} -> share
      nil -> Escorts.attacker_maul()
    end
  end

  # One combat log line per attacker for its part of `amount`, to the escorting player.
  defp mauled_log(player, walker, attackers, amount, killed?) do
    count = length(attackers)

    for {attacker, n} <- Enum.with_index(attackers),
        part = div(amount, count) + if(n < rem(amount, count), do: 1, else: 0),
        part > 0,
        [spell4_id | _] <- [CreatureCombat.auto_attacks(attacker.creature_id)] do
      {:packet, player,
       %ServerCombatLog{
         entry:
           {:damage,
            %{
              mitigated_damage: part,
              raw_damage: part,
              damage_type: @damage_physical,
              effect_type: @effect_damage,
              killed: killed? and n == 0,
              cast_data: %{
                caster_id: attacker.guid,
                target_id: walker,
                spell4_id: spell4_id,
                combat_result: @combat_result_hit
              }
            }}
       }}
    end
  end

  # The run's attackers that stand within `Escorts.attacker_maul_range/0` of the walker.
  defp standing_attackers(run, at, ctx) do
    for node <- MapSet.to_list(run.waves),
        guid <- Context.spawned(ctx, {:wave, run.tag, node}),
        %{alive?: true, position: position} = attacker <- [Context.creature(ctx, guid)],
        flat(position, at) <= Escorts.attacker_maul_range(),
        do: attacker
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
  # not lost; the unit goes on to them. One nearest a point it has passed has fallen behind. For a way that comes back to
  # where it began see `at_home/4`. A marker away from the walk's end (`at_marker?/2`) counts as its end.
  defp ahead?(player, %{route: %{points: points} = route, leg: leg}) do
    {passed, to_come} = Enum.split(points, leg)
    {behind, _at} = nearest(player, passed)
    {ahead, at} = nearest(player, to_come)

    case at_home(player, passed, to_come, at) do
      nil -> (ahead < behind and ahead <= Escorts.fail_range()) or at_marker?(player, route)
      answer -> answer == :ahead
    end
  end

  # A way that comes back to where it began (5064, 9087) ends beside its start, so who is there is as near its end as its
  # beginning. While the unit has the longer part of the way to them before it, one within `Escorts.start_range/0` of the
  # start has stayed (or gone back): `:behind`. From the middle of the way on, one beside its end has gone on ahead to it:
  # `:ahead`. nil: neither, or another way. `at`: the index in `to_come` of the point nearest them (a point less than
  # `Escorts.fail_range/0` on is no end of the way: they are a little ahead).
  defp at_home(player, [start | _] = passed, [next | _] = to_come, at) do
    walked = way(passed ++ [next])
    last = List.last(to_come)

    cond do
      flat(start, last) > Escorts.start_range() ->
        nil

      flat(player.position, start) <= Escorts.start_range() and
          to_come |> Enum.take(at + 1) |> way() > max(Escorts.fail_range(), walked) ->
        :behind

      flat(player.position, last) <= @end_range and way(to_come) <= walked ->
        :ahead

      true ->
        nil
    end
  end

  defp at_home(_player, _passed, _to_come, _at), do: nil

  # The point nearest the player (sideways): how far it is from them, and its index.
  defp nearest(player, points) do
    points
    |> Enum.with_index(&{flat(player.position, &1), &2})
    |> Enum.min(fn -> {:infinity, 0} end)
  end

  # The length of the way through `points` (sideways).
  defp way(points), do: points |> Enum.zip_reduce(tl(points), 0.0, &(flat(&1, &2) + &3))

  # End the runs `match?` picks: their units go and the world's are shown again.
  defp stop_runs(s, _ctx, match?) do
    {stopped, kept} = Enum.split_with(s.runs, fn {key, run} -> match?.(key, run) end)
    {Enum.flat_map(stopped, fn {_key, run} -> finish(run) end), %{s | runs: Map.new(kept)}}
  end

  defp finish(run) do
    aura =
      if scene = run.route.scene, do: [{:remove_aura, run.guid, scene.player_spell}], else: []

    [
      {:despawn, {:spawned, run.tag}},
      {:cancel_timer, {:depart, run.key}},
      {:cancel_timer, {:hide, run.key}}
    ] ++
      aura ++
      Enum.map(tags(run), &{:despawn, {:spawned, &1}}) ++
      Enum.map(run.hidden, &{:show_to, run.guid, &1})
  end

  # The tags of the units a protect escort's or a scene's run made besides its walker: a wave's attackers and a
  # dug-up truffle each have one of their own.
  defp tags(run),
    do:
      Enum.map(MapSet.to_list(run.waves), &{:wave, run.tag, &1}) ++
        Enum.map(MapSet.to_list(run.dug), &{:truffle, run.tag, &1}) ++
        for({_companion, i} <- Enum.with_index(companions(run.route)), do: companion(run, i))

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
