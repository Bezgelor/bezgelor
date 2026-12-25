defmodule BezgelorWorld.Scripts.AnomalyChases do
  @moduledoc """
  Runs the anomaly chases of a world (`BezgelorWorld.AnomalyChases`). Bound by
  `BezgelorWorld.Script.Registry` to every world that has one.

  A player whose chase can be done now (`Escorts.ready?/2`; one with a `greeting` also while the quest is still to be
  handed in at the top) and who stands within `Escorts.start_range/0` of its start gets an anomaly of their own there,
  which no one else sees (one that does its objective at the top also for a player who waits there, as an escort's unit
  does). It stays for the chase's `hold_ms`, then flies its whole spline at one speed (`{:move_path, ...}`), whether or
  not the player follows, and goes a moment after it got to the end. At its residue nodes it leaves a residue: the
  player who comes within its radius casts its spell on themselves, once each time they come to it.

  The objective is done by the quest rules (5684: the player's arrival at its marker), or here once the anomaly has got
  to the top (4526, the chase's `done_ms`) while its player is near it, or comes near while it circles there; the chase
  says its line then. The residues outlast the anomaly, at most until the quest is handed in, so a player who fell can
  climb again; one who comes back to the start after the anomaly has gone, with the objective open or the hand-in still
  to be made at the top, gets a new one, and new residues.

  Two things belong to the top: whoever crosses the ledge's circle at its height the way `crossed` says, or has been in
  it and drops below that height, casts its spell (no falling damage, or a slow fall), and the unit that waits there
  greets the player who has done the objective.

  Designed: docs/design/designed-values.md, "Anomaly chases".
  """
  use BezgelorWorld.Script

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.{AnomalyChases, Escorts}
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  # Residues, the ledge and the greeting: a player falls or runs some 3 m in this time.
  @tick_ms 250
  # Who can start a chase.
  @look_ms 1_000
  # How long the anomaly is seen at the end of its way (a guess: in the recording of 2016-09-23 it is gone about a
  # second after its speed brings it there).
  @park_ms 1_000
  # Who is at the top with the anomaly, for `done_ms`: this near it, and no farther below it (the ground under
  # 4526's top is as near as 40 m to the circles, 39 m down).
  @top_range 40.0
  @top_below 25.0
  # A player is at the ledge's height down to this far below its centre; under it they have fallen past it.
  @ledge_depth 6.0
  # Players this far beyond the ledge's edge are watched.
  @ledge_margin 25.0
  # ChatChannelType Datachron.
  @datachron 23

  @impl true
  def on_load(ctx) do
    world_id = args(ctx)[:world_id] || elem(Context.zone(ctx), 0)

    {[{:timer, :tick, @tick_ms}, {:timer, :look, @look_ms}],
     %{chases: AnomalyChases.for_world(world_id), runs: %{}, ledges: %{}, n: 0}}
  end

  # -- hooks --------------------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, new, _old, ctx) do
    dropped? =
      new not in [
        QuestLog.state(:accepted),
        QuestLog.state(:achieved),
        QuestLog.state(:completed)
      ]

    stop(state(ctx), fn run ->
      run.guid == guid and run.chase.quest_id == quest_id and (dropped? or over?(run, ctx))
    end)
  end

  # (an accept comes here too, with each of the quest's objectives)
  @impl true
  def on_objective_update(%{guid: guid} = player, quest_id, index, _progress, ctx) do
    s = state(ctx)
    log = Context.quest_log(ctx, guid)

    done =
      for %{quest_id: ^quest_id, index: ^index} = chase <- s.chases,
          QuestLog.objective_complete?(log, quest_id, index),
          line <- lines(guid, chase.done),
          do: line

    {started, s} = start_ready(s, ctx, [player])
    {done ++ started, s}
  end

  @impl true
  def on_timer(:look, _data, ctx) do
    {actions, s} = start_ready(state(ctx), ctx, Context.players(ctx))
    {actions ++ [{:timer, :look, @look_ms}], s}
  end

  def on_timer(:tick, _data, ctx) do
    {taken, s} = take_residues(state(ctx), ctx)
    {said, s} = greet(s, ctx)
    {crossed, s} = cross_ledges(s, ctx)
    {taken ++ said ++ crossed ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({:fly, key, n}, _data, ctx) do
    with_run(ctx, key, n, fn run, s ->
      {[{:move_path, {:spawned, run.tag}, tl(run.chase.points), run.chase.speed}], s}
    end)
  end

  def on_timer({:residue, key, n, node}, _data, ctx) do
    with_run(ctx, key, n, fn %{chase: chase} = run, s ->
      residue = Enum.find(chase.residues, &(&1.node == node))
      opts = %{tag: residues_tag(run), only_for: run.guid, keep_height: true}
      said = if residue.silent?, do: [], else: lines(run.guid, chase.residue.left)

      {[{:spawn, chase.residue.creature_id, residue.at, opts} | said],
       put_run(s, %{run | left: [residue | run.left]})}
    end)
  end

  # At the top: the objective is done for a player near the anomaly, looked at again while it circles.
  def on_timer({:done, key, n}, _data, ctx) do
    with_run(ctx, key, n, fn %{guid: guid, chase: chase} = run, s ->
      cond do
        not run.flying? or done?(run, ctx) -> :ok
        at_top?(run, ctx) -> {[{:advance_objective, guid, chase.objective_id, 1}], s}
        true -> {[{:timer, {:done, key, n}, @look_ms}], s}
      end
    end)
  end

  def on_timer({:gone, key, n}, _data, ctx) do
    with_run(ctx, key, n, fn run, s ->
      {ended, s} =
        s |> put_run(%{run | flying?: false}) |> stop(&(&1.key == key and over?(&1, ctx)))

      {[{:despawn, {:spawned, run.tag}} | ended], s}
    end)
  end

  # The greeting's second line, for a player who is still there and has not handed the quest in.
  def on_timer({:greeted, key, n}, _data, ctx) do
    with_run(ctx, key, n, fn run, s ->
      units = if handed_in?(run, ctx), do: [], else: greeter(run, ctx)
      {for(unit <- units, do: {:say, unit, {:text_id, run.chase.greeting.then_text_id}}), s}
    end)
  end

  def on_timer({how, guid, spell_id}, _data, ctx) when how in [:ledge, :drop] do
    case Context.player(ctx, guid) do
      %{alive?: true} -> [{:apply_aura, guid, spell_id}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    {ended, s} = stop(state(ctx), &(&1.guid == guid))
    {ended, %{s | ledges: Map.reject(s.ledges, fn {{g, _}, _} -> g == guid end)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- runs ---------------------------------------------------------------------------------------

  defp start_ready(s, ctx, players) do
    # (one whose client can still be on the loading screen gets theirs after it: `BezgelorWorld.Zone.Arrival`)
    for player <- players,
        player.alive? and not player.arriving?,
        chase <- s.chases,
        reduce: {[], s} do
      {actions, s} ->
        key = {player.guid, chase.objective_id}

        if not match?(%{flying?: true}, s.runs[key]) and starts_for?(player, chase) and
             to_do?(ctx, player.guid, chase) do
          {more, s} = start(s, key, chase)
          {actions ++ more, s}
        else
          {actions, s}
        end
    end
  end

  # Its objective open, or the hand-in still to be made at the top, where only the residues lead.
  defp to_do?(ctx, guid, chase) do
    Escorts.ready?(Context.quest_log(ctx, guid), chase) or
      (chase.greeting != nil and
         Context.quest_state(ctx, guid, chase.quest_id) == QuestLog.state(:achieved))
  end

  defp starts_for?(player, chase) do
    ends =
      if chase.done_ms, do: [hd(chase.points), List.last(chase.points)], else: [hd(chase.points)]

    Enum.any?(ends, &(Context.distance(player.position, &1) <= Escorts.start_range()))
  end

  defp start(s, {guid, _} = key, chase) do
    # (a chase the player starts again: the residues of the last one go, and its first lines are not said again)
    said = if Map.has_key?(s.runs, key), do: [], else: lines(guid, chase.start)
    {ended, s} = stop(s, &(&1.key == key))
    n = s.n + 1
    [at, next | _] = chase.points

    run = %{
      key: key,
      n: n,
      guid: guid,
      chase: chase,
      tag: {:anomaly, key},
      flying?: true,
      # The residues it has left so far, and the nodes of those the player stands in.
      left: [],
      inside: [],
      greeted?: false
    }

    spawn = [
      {:spawn, chase.creature_id, at,
       %{tag: run.tag, only_for: guid, keep_height: true, yaw: yaw(at, next)}},
      {:set_flags, {:spawned, run.tag}, %{passive: true}}
    ]

    timers = [
      {:timer, {:fly, key, n}, chase.hold_ms},
      {:timer, {:gone, key, n}, chase.hold_ms + chase.fly_ms + @park_ms}
      | for(r <- chase.residues, do: {:timer, {:residue, key, n, r.node}, chase.hold_ms + r.ms}) ++
          if(chase.done_ms,
            do: [{:timer, {:done, key, n}, chase.hold_ms + chase.done_ms}],
            else: []
          )
    ]

    {ended ++ spawn ++ said ++ timers, put_run(%{s | n: n}, run)}
  end

  # A timer of run `n` of `key`; one of a run that has ended does nothing.
  defp with_run(ctx, key, n, fun) do
    s = state(ctx)

    case s.runs[key] do
      %{n: ^n} = run -> fun.(run, s)
      _ -> :ok
    end
  end

  # Nothing left to do with it: the anomaly gone, the quest handed in.
  defp over?(run, ctx), do: not run.flying? and handed_in?(run, ctx)

  # The player is near the anomaly, and up there with it.
  defp at_top?(run, ctx) do
    with [unit | _] <- Context.spawned(ctx, run.tag),
         %{position: {_, top, _} = at} <- Context.creature(ctx, unit),
         %{alive?: true, position: {_, y, _} = position} <- Context.player(ctx, run.guid) do
      Context.distance(position, at) <= @top_range and y >= top - @top_below
    else
      _ -> false
    end
  end

  defp done?(%{chase: chase} = run, ctx),
    do:
      QuestLog.objective_complete?(
        Context.quest_log(ctx, run.guid) || QuestLog.new(),
        chase.quest_id,
        chase.index
      )

  defp handed_in?(run, ctx),
    do: Context.quest_state(ctx, run.guid, run.chase.quest_id) == QuestLog.state(:completed)

  defp stop(s, stop?) do
    {stopped, kept} = Enum.split_with(s.runs, fn {_key, run} -> stop?.(run) end)

    {for(
       {_key, run} <- stopped,
       tag <- [run.tag, residues_tag(run)],
       do: {:despawn, {:spawned, tag}}
     ), %{s | runs: Map.new(kept)}}
  end

  defp residues_tag(run), do: {:residues, run.tag}

  defp put_run(s, run), do: %{s | runs: Map.put(s.runs, run.key, run)}

  # -- residues -----------------------------------------------------------------------------------

  defp take_residues(s, ctx) do
    for {_key, %{left: [_ | _]} = run} <- s.runs, reduce: {[], s} do
      {actions, s} ->
        inside = inside(run, Context.player(ctx, run.guid))
        entered = Enum.reject(inside, &(&1.node in run.inside))
        {actions ++ taken(run, entered), put_run(s, %{run | inside: Enum.map(inside, & &1.node)})}
    end
  end

  defp inside(run, %{alive?: true, position: position}),
    do: Enum.filter(run.left, &(Context.distance(position, &1.at) <= run.chase.residue.radius))

  defp inside(_run, _player), do: []

  defp taken(_run, []), do: []

  defp taken(%{guid: guid, chase: %{residue: residue}}, entered) do
    said = if Enum.all?(entered, & &1.silent?), do: [], else: lines(guid, residue.taken)
    [{:apply_aura, guid, residue.spell_id} | said]
  end

  # -- the top ------------------------------------------------------------------------------------

  # Once a run: the unit up there, as the player who has done the objective comes near.
  defp greet(s, ctx) do
    for {_key, %{greeted?: false} = run} <- s.runs, unit <- greeter(run, ctx), reduce: {[], s} do
      {actions, s} ->
        %{text_id: text_id, then_ms: then_ms} = run.chase.greeting

        {[
           {:say, unit, {:text_id, text_id}},
           {:timer, {:greeted, run.key, run.n}, then_ms} | actions
         ], put_run(s, %{run | greeted?: true})}
    end
  end

  defp greeter(%{chase: %{greeting: %{} = greeting, ledge: ledge}} = run, ctx) do
    # (near the top first: the zone's creatures are many)
    with %{alive?: true, position: position} <- Context.player(ctx, run.guid),
         true <- Context.distance(position, ledge.center) <= ledge.radius + greeting.range,
         true <- done?(run, ctx) do
      ctx
      |> Context.creatures(greeting.creature_id)
      |> Enum.filter(&(Context.distance(&1.position, position) <= greeting.range))
      |> Enum.take(1)
      |> Enum.map(& &1.guid)
    else
      _ -> []
    end
  end

  defp greeter(_run, _ctx), do: []

  # Where each player at a ledge's height was at the last look: `on?`, over its circle, and `been?`, over it at some
  # time since they came to that height. One who has crossed the circle since the way `crossed` says, or has been in
  # it and is now below its height, casts its spell a moment later.
  defp cross_ledges(s, ctx) do
    for %{ledge: ledge} = chase <- s.chases,
        player <- Context.players_in_range(ctx, ledge.center, ledge.radius + @ledge_margin),
        reduce: {[], %{s | ledges: %{}}} do
      {actions, new} ->
        key = {player.guid, chase.objective_id}
        {cast, now} = cross_ledge(s.ledges[key], player, ledge)
        {actions ++ cast, if(now, do: put_in(new.ledges[key], now), else: new)}
    end
  end

  defp cross_ledge(was, %{guid: guid, position: {_, y, _} = position}, ledge) do
    on? = flat(position, ledge.center) <= ledge.radius

    cond do
      y < elem(ledge.center, 1) - @ledge_depth ->
        dropped? = match?(%{been?: true}, was) and :out in ledge.crossed
        {if(dropped?, do: [cast_timer(:drop, guid, ledge)], else: []), nil}

      was != nil and was.on? != on? and if(on?, do: :in, else: :out) in ledge.crossed ->
        {[cast_timer(:ledge, guid, ledge)], %{on?: on?, been?: true}}

      true ->
        {[], %{on?: on?, been?: on? or match?(%{been?: true}, was)}}
    end
  end

  # (a name each: the drop just after a crossing must not push back the crossing's cast)
  defp cast_timer(how, guid, ledge),
    do: {:timer, {how, guid, ledge.spell_id}, ledge.delay_ms}

  # -- lines --------------------------------------------------------------------------------------

  defp lines(guid, lines), do: Enum.flat_map(lines, &line(guid, &1))

  # In the chat alone, as the Datachron's.
  defp line(guid, %{as: :datachron, text_id: id}) do
    case BezgelorData.get_text(id) do
      {:ok, text} ->
        [{:packet, guid, %ServerChat{channel_type: @datachron, text: text, unit_id: 0}}]

      _ ->
        []
    end
  end

  # A panel; the client writes its text in the chat too.
  defp line(guid, %{as: type, text_id: id, ms: ms}),
    do: [{:packet, guid, ServerStoryPanelCustomShow.new(type, id, duration_ms: ms)}]

  defp flat({x1, _, z1}, {x2, _, z2}), do: Context.distance({x1, 0.0, z1}, {x2, 0.0, z2})

  # The facing from `a` to `b` (the client's yaw: atan2(-dx, -dz)).
  defp yaw({ax, _, az}, {bx, _, bz}), do: :math.atan2(-(bx - ax), -(bz - az))
end
