defmodule BezgelorWorld.Scripts.PathTracking do
  @moduledoc """
  Runs the Explorer's TRACKING missions of a world (`BezgelorWorld.Path.Tracking`, which also says what the client does
  with each message). Bound by `BezgelorWorld.Script.Registry` to every world with a row in
  `path_tracking.json`; the missions without a row are not run.

  An Explorer with such a mission open who stands at its start is told so (Entered, and Exited as they leave). Their
  press on Start (`{:path_tracking, :start}` from `BezgelorWorld.Zone.PathHooks`) brings the traveler, which only they
  see: it stands for a moment, then flies its way and waits for nobody. At the nodes whose event its row names it
  leaves a cloud; the player who touches one gets its spell, and it counts, beyond what is needed too. The units that
  stand at the start and at the end by the mission's state come and go with the run (`BezgelorWorld.Zone.VisibilityGates`).

  At the end of its way the traveler waits. A player who comes near it with enough clouds before the
  wait is over has done the mission. The run fails when the wait ends without that, when the player falls farther behind than the
  mission allows, or dies. Then, or after leaving the zone, the mission can be started again at its place. A run is not
  saved: only the mission's completion is.
  """
  use BezgelorWorld.Script

  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorWorld.Path.{Explorer, Tracking}
  alias BezgelorWorld.Script.Context

  # PathEnum.
  @explorer 3
  # Who is at a start, how far behind a player is, who is at the end.
  @look_ms 1_000
  # Clouds: a player runs some 3 m in this time.
  @tick_ms 250
  # The client must have the traveler before Started names it: its window reads the unit at once.
  @seen_ms 100
  # The window with the mission's text comes as the traveler has set off (the recording of 3145).
  @panel_ms 300
  # From the traveler's last words until the mission can be done or its wait begins (3145: 0.5 s to the light of the
  # completion, 1 s until it is gone).
  @last_words_ms 1_000
  # From the mission's completion until its vehicle takes the player back (the recording of 1317: done at 1:41.8, the butterfly at 1:43.0).
  @ride_ms 1_000

  @impl true
  def on_load(ctx) do
    world_id = args(ctx)[:world_id] || elem(Context.zone(ctx), 0)

    # (Loaded into a zone that runs, by a reload: an Explorer can stand there already.)
    looking? = Context.on_path?(ctx, @explorer)

    {if(looking?, do: [{:timer, :look, @look_ms}], else: []),
     %{
       plans: Tracking.for_world(world_id),
       ready: MapSet.new(),
       runs: %{},
       n: 0,
       # {unit, text} => when a bystander last said it (ctx.now).
       said: %{},
       looking?: looking?,
       ticking?: false
     }}
  end

  # -- hooks --------------------------------------------------------------------------------------

  @impl true
  def on_signal({:path_tracking, :start}, {guid, power_map_id}, ctx) do
    s = state(ctx)

    with {mission_id, plan} <-
           Enum.find(s.plans, fn {_id, plan} -> plan.power_map_id == power_map_id end),
         false <- Map.has_key?(s.runs, guid),
         %{alive?: true, arriving?: false} = player <- Context.player(ctx, guid),
         true <- at_start?(player, plan) and open?(ctx, guid, mission_id) do
      start(s, guid, plan)
    else
      _ -> :ok
    end
  end

  def on_signal({:path_tracking, :path_changed}, _guid, ctx), do: look(ctx)
  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player}, ctx), do: look(ctx)
  def on_add_to_map(_entity, _ctx), do: :ok

  # The starts are looked at only while an Explorer is in the zone: what a zone's scripts do is kept in a short log, and
  # a look a second in a zone nobody plays this in would push the rest out of it.
  defp look(ctx) do
    s = state(ctx)

    if s.looking? or not Context.on_path?(ctx, @explorer),
      do: :ok,
      else: {[{:timer, :look, @look_ms}], %{s | looking?: true}}
  end

  @impl true
  def on_timer(:look, _data, ctx) do
    {ended, s} = look_at_runs(state(ctx), ctx)
    {told, s} = look_at_starts(s, ctx)

    if s.runs != %{} or Context.on_path?(ctx, @explorer),
      do: {ended ++ told ++ [{:timer, :look, @look_ms}], s},
      else: {ended ++ told, %{s | looking?: false}}
  end

  # (Only while somebody runs: a zone at rest has nothing to look at four times a second.)
  def on_timer(:tick, _data, ctx) do
    case take_clouds(state(ctx), ctx) do
      {taken, %{runs: runs} = s} when map_size(runs) == 0 -> {taken, %{s | ticking?: false}}
      {taken, s} -> {taken ++ [{:timer, :tick, @tick_ms}], s}
    end
  end

  def on_timer({:started, guid, n}, _data, ctx) do
    with_run(ctx, guid, n, fn run, _s ->
      case Context.spawned(ctx, run.tag) do
        [unit | _] ->
          if Context.sees?(ctx, guid, unit),
            do: [
              {:packet, guid,
               %W.ServerPathExplorerPowerMapStarted{
                 path_explorer_power_map_id: run.plan.power_map_id,
                 unit_id: unit
               }}
            ],
            else: [{:timer, {:started, guid, n}, @seen_ms}]

        [] ->
          :ok
      end
    end)
  end

  def on_timer({:leg, guid, n, ms}, _data, ctx) do
    with_run(ctx, guid, n, fn run, _s ->
      leg = Enum.find(run.plan.legs, &(&1.ms == ms))
      [{:move_path, {:spawned, run.tag}, leg.points, leg.speed}]
    end)
  end

  def on_timer({:cloud, guid, n, node}, _data, ctx) do
    with_run(ctx, guid, n, fn run, s ->
      cloud = Enum.find(run.plan.clouds, &(&1.node == node))
      text_id = next_words(run)

      {[
         {:spawn, cloud.creature_id, cloud.at,
          %{tag: cloud_tag(run, node), only_for: guid, keep_height: true}}
         | says(run, text_id)
       ], put_run(s, %{run | left: [cloud | run.left], said: text_id})}
    end)
  end

  # A bystander: the living units of that creature within `Tracking.hearing/0` of the node are counted from the one
  # placed nearest to it (0), and `nth` says which of them speaks. None: no line.
  def on_timer({:line, guid, n, i}, _data, ctx) do
    with_run(ctx, guid, n, fn run, s ->
      line = Enum.at(run.plan.lines, i)

      speaker =
        ctx
        |> Context.living(line.creature_id)
        |> Enum.filter(&(Context.distance(&1.position, line.at) <= Tracking.hearing()))
        |> Enum.sort_by(&{Context.distance(&1.spawn_position || &1.position, line.at), &1.guid})
        |> Enum.at(line.nth)

      # (Everybody near hears it: runs less than `silence_ms/0` apart do not make it say the line for each.)
      with %{guid: unit} <- speaker,
           key = {unit, line.text_id},
           true <- s.said[key] == nil or ctx.now - s.said[key] >= Tracking.silence_ms() do
        words = if line.bubble?, do: {:line, line.text_id}, else: {:text_id, line.text_id}
        {[{:say, unit, words}], %{s | said: Map.put(s.said, key, ctx.now)}}
      else
        _ -> :ok
      end
    end)
  end

  def on_timer({:panel, guid, n}, _data, ctx) do
    with_run(ctx, guid, n, fn run, _s ->
      [{:packet, guid, W.ServerStoryPanelCustomShow.new(:default, run.plan.panel)}]
    end)
  end

  # The first of the traveler's own words. (At each cloud it says others, at the end its last.)
  def on_timer({:says, guid, n}, _data, ctx),
    do: with_run(ctx, guid, n, fn run, _s -> says(run, run.plan.says.start) end)

  # The traveler is at the end. One that has last words says them first: with the mission done it is gone at once.
  def on_timer({:arrived, guid, n}, _data, ctx) do
    with_run(ctx, guid, n, fn
      %{plan: %{says: %{end: text_id}}} = run, _s ->
        says(run, text_id) ++ [{:timer, {:there, guid, n}, @last_words_ms}]

      run, s ->
        wait_for(run, s, ctx)
    end)
  end

  def on_timer({:there, guid, n}, _data, ctx),
    do: with_run(ctx, guid, n, fn run, s -> wait_for(run, s, ctx) end)

  def on_timer({:over, guid, n}, _data, ctx) do
    with_run(ctx, guid, n, fn run, s ->
      if done?(run, Context.player(ctx, guid)), do: complete(s, run), else: fail(s, run)
    end)
  end

  def on_timer({:ride_back, guid, creature_id}, _data, ctx) do
    case Context.player(ctx, guid) do
      %{alive?: true} -> [{:ride_route, guid, creature_id}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx) do
    s = state(ctx)
    s = %{s | ready: s.ready |> Enum.reject(&(elem(&1, 0) == guid)) |> MapSet.new()}

    case s.runs[guid] do
      nil -> {[], s}
      run -> stop(s, run)
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # -- the start ----------------------------------------------------------------------------------

  # Who can press Start: told as they come to a start, and as they leave it.
  defp look_at_starts(s, ctx) do
    now =
      for player <- Context.players(ctx),
          player.alive? and not player.arriving? and not Map.has_key?(s.runs, player.guid),
          near = for({id, plan} <- s.plans, at_start?(player, plan), do: id),
          near != [],
          id <- near,
          open?(ctx, player.guid, id),
          into: MapSet.new(),
          do: {player.guid, id}

    # (Started closes the window's Start itself: no Exited for a mission that runs)
    left =
      for {guid, _} = key <- MapSet.difference(s.ready, now),
          not Map.has_key?(s.runs, guid),
          do: key

    {for(
       {guid, id} <- left,
       do:
         {:packet, guid,
          %W.ServerPathExplorerPowerMapExited{
            path_explorer_power_map_id: s.plans[id].power_map_id
          }}
     ) ++
       for(
         {guid, id} <- MapSet.difference(now, s.ready),
         do:
           {:packet, guid,
            %W.ServerPathExplorerPowerMapEntered{
              path_explorer_power_map_id: s.plans[id].power_map_id
            }}
       ), %{s | ready: now}}
  end

  defp at_start?(player, plan),
    do: Context.distance(player.position, plan.place) <= plan.start_range

  defp open?(ctx, guid, mission_id),
    do: mission_id in Context.open_path_missions(ctx, guid, [Explorer.power_map_type()])

  defp start(s, guid, plan) do
    n = s.n + 1
    hold = plan.hold_ms
    [%{points: [next | _]} | _] = plan.legs

    run = %{
      n: n,
      guid: guid,
      plan: plan,
      tag: {:traveler, guid, n},
      # The clouds that stand, and how many the player has touched.
      left: [],
      count: 0,
      waiting?: false,
      # The text the traveler said last at a cloud.
      said: nil
    }

    {[
       {:spawn, plan.creature_id, plan.start,
        %{tag: run.tag, only_for: guid, keep_height: true, yaw: yaw(plan.start, next)}},
       {:set_flags, {:spawned, run.tag}, %{passive: true}},
       {:path_mission, guid, plan.mission_id, {:running, true}},
       {:timer, {:started, guid, n}, @seen_ms},
       {:timer, {:arrived, guid, n}, hold + plan.fly_ms}
     ] ++
       if(s.ticking?, do: [], else: [{:timer, :tick, @tick_ms}]) ++
       for(
         {text_id, creature_id} <- List.wrap(plan.call),
         do: {:talking_head, guid, {:text, text_id, creature_id}}
       ) ++
       for(leg <- plan.legs, do: {:timer, {:leg, guid, n, leg.ms}, hold + leg.ms}) ++
       for(cloud <- plan.clouds, do: {:timer, {:cloud, guid, n, cloud.node}, hold + cloud.ms}) ++
       for(
         {line, i} <- Enum.with_index(plan.lines),
         do: {:timer, {:line, guid, n, i}, hold + line.ms}
       ) ++
       if(plan.panel, do: [{:timer, {:panel, guid, n}, hold + @panel_ms}], else: []) ++
       if(plan.says, do: [{:timer, {:says, guid, n}, @seen_ms}], else: []),
     put_run(
       %{s | n: n, ticking?: true, ready: MapSet.delete(s.ready, {guid, plan.mission_id})},
       run
     )}
  end

  # -- the traveler's words and its wait -----------------------------------------------------------

  # A bubble over the traveler, which only its player sees.
  defp says(_run, nil), do: []
  defp says(run, text_id), do: [{:say, {:spawned, run.tag}, {:line, text_id}}]

  # What it says at a cloud: any of its texts but the one it said last.
  defp next_words(%{plan: %{says: %{clouds: [_ | _] = ids}}, said: last}) do
    case ids -- [last] do
      [] -> last
      others -> Enum.random(others)
    end
  end

  defp next_words(_run), do: nil

  # It waits at the end, unless its player is there already.
  defp wait_for(run, s, ctx) do
    run = %{run | waiting?: true}

    if done?(run, Context.player(ctx, run.guid)) do
      complete(s, run)
    else
      {[
         {:packet, run.guid,
          %W.ServerPathExplorerPowerMapWaiting{
            path_explorer_power_map_id: run.plan.power_map_id
          }},
         {:timer, {:over, run.guid, run.n}, run.plan.pause_ms}
       ], put_run(s, run)}
    end
  end

  # -- the run ------------------------------------------------------------------------------------

  defp look_at_runs(s, ctx) do
    for {guid, run} <- s.runs, reduce: {[], s} do
      {actions, s} ->
        player = Context.player(ctx, guid)

        {more, s} =
          cond do
            # (completed by a GM; or another path or episode is the player's now, and `Zone.PlayerPaths` has told the
            # client that the run failed)
            not open?(ctx, guid, run.plan.mission_id) -> end_run(s, run)
            run.waiting? and done?(run, player) -> complete(s, run)
            lost?(run, player, ctx) -> fail(s, run)
            true -> {[], s}
          end

        {actions ++ more, s}
    end
  end

  defp lost?(_run, %{alive?: false}, _ctx), do: true

  defp lost?(run, %{position: position}, ctx) do
    with [unit | _] <- Context.spawned(ctx, run.tag),
         %{position: at} <- Context.creature(ctx, unit) do
      Context.distance(position, at) > run.plan.threshold
    else
      _ -> false
    end
  end

  defp lost?(_run, nil, _ctx), do: false

  defp done?(run, %{alive?: true, position: position}) do
    run.count >= run.plan.needed and
      flat(position, List.last(List.last(run.plan.legs).points)) <= Tracking.near()
  end

  defp done?(_run, _player), do: false

  defp complete(s, run) do
    {gone, s} = end_run(s, run)

    ride =
      for(id <- List.wrap(run.plan.ride_back), do: {:timer, {:ride_back, run.guid, id}, @ride_ms})

    {[{:path_mission, run.guid, run.plan.mission_id, :complete} | gone] ++ ride, s}
  end

  defp fail(s, run) do
    {gone, s} = end_run(s, run)

    {[
       {:packet, run.guid,
        %W.ServerPathExplorerPowerMapFailed{path_explorer_power_map_id: run.plan.power_map_id}}
       | gone
     ], s}
  end

  # A run ends with its player still in the zone: the units their client shows by the mission's state come and go with
  # it. (Not for one who leaves: they would be sent to a client that is on its way to another map.)
  defp end_run(s, run) do
    {gone, s} = stop(s, run)

    {gone ++ [{:path_mission, run.guid, run.plan.mission_id, {:running, false}}], s}
  end

  defp stop(s, run) do
    tags = [run.tag | for(cloud <- run.left, do: cloud_tag(run, cloud.node))]
    {for(tag <- tags, do: {:despawn, {:spawned, tag}}), %{s | runs: Map.delete(s.runs, run.guid)}}
  end

  # -- clouds -------------------------------------------------------------------------------------

  defp take_clouds(s, ctx) do
    for {guid, %{left: [_ | _]} = run} <- s.runs, reduce: {[], s} do
      {actions, s} ->
        player = Context.player(ctx, guid)
        {touched, left} = Enum.split_with(run.left, &touched?(&1, player))
        run = %{run | left: left, count: run.count + length(touched)}
        {actions ++ Enum.flat_map(touched, &taken(run, &1)), put_run(s, run)}
    end
  end

  defp touched?(cloud, %{alive?: true, position: position}),
    do: Context.distance(position, cloud.at) <= Tracking.cloud_radius()

  defp touched?(_cloud, _player), do: false

  defp taken(run, cloud) do
    [
      {:apply_aura, run.guid, cloud.spell_id},
      {:packet, run.guid,
       %W.ServerPathMissionAdvanced{path_explorer_power_map_id: run.plan.power_map_id}},
      {:despawn, {:spawned, cloud_tag(run, cloud.node)}}
    ]
  end

  defp cloud_tag(run, node), do: {:cloud, run.tag, node}

  # -- helpers ------------------------------------------------------------------------------------

  # A timer of the player's run `n`; one of a run that has ended does nothing.
  defp with_run(ctx, guid, n, fun) do
    s = state(ctx)

    case s.runs[guid] do
      %{n: ^n} = run -> fun.(run, s)
      _ -> :ok
    end
  end

  defp put_run(s, run), do: %{s | runs: Map.put(s.runs, run.guid, run)}

  defp flat({x1, _, z1}, {x2, _, z2}), do: Context.distance({x1, 0.0, z1}, {x2, 0.0, z2})

  # The facing from `a` to `b` (the client's yaw: atan2(-dx, -dz)).
  defp yaw({ax, _, az}, {bx, _, bz}), do: :math.atan2(-(bx - ax), -(bz - az))
end
