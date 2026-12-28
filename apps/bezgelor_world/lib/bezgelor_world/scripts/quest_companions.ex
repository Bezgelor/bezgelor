defmodule BezgelorWorld.Scripts.QuestCompanions do
  @moduledoc """
  The unit that goes with a player through a quest (`BezgelorData.QuestCompanions`): Professor Stephanus in "Adventures
  in Archaeology" (9182).

  A player who has the quest and is alive within `reach/0` of the place of the step to do now has a companion of their
  own, whom nobody else sees or hears (each escorts their own). One who accepts the quest near its giver is joined
  where the giver stands, anybody else (with a quest shared from afar, back after a death, or from another zone) beside
  them. It follows as a vanity pet does (`BezgelorWorld.Zone.VanityPets.leg/3`), looking at its player every
  `tick_ms/0`, cloaked where its record has a cloak, and does at each stop what the record says. It cannot be fought.
  The step's place is marked by the record's marker unit, for that player too.

  It does no step of the quest itself: the holdouts (`BezgelorWorld.Scripts.QuestHoldouts`), a used console and a
  reached place do. The exception is a stop with `reach_m`, a place whose row in the client's table names units, so that
  the general rules wait for one of them to be used or killed: it is done here as the player comes within that range
  ("Escort Specialist Trinette to the makeshift camp", 18187, names the attacker and the crystals of the step before).
  It goes when the quest is achieved, abandoned or lost, and when its player dies or leaves.
  """
  use BezgelorWorld.Script, map: [1061], objectives: [18_187]

  alias BezgelorData.QuestCompanions
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PathHoldout
  alias BezgelorWorld.Zone.VanityPets

  @accepted 1
  @scientist 2
  @tick_ms 500
  # A leg of its walk: a little more than the time to the next look, so that it does not stop between two behind a
  # player who runs.
  @leg_ms 600
  @reach 250.0
  # A giver nearer than this to who accepts is the one it takes the place of.
  @giver_m 15.0
  @run_speed 8.0

  @inert %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  def tick_ms, do: @tick_ms
  def reach, do: @reach

  @impl true
  def on_load(ctx) do
    companions = QuestCompanions.in_world(ctx.world_id)
    # (a world without one has nothing to look at)
    timers = if companions == [], do: [], else: [{:timer, :tick, @tick_ms}]
    {timers, %{companions: companions, runs: %{}}}
  end

  # -- its player's quest ------------------------------------------------------------------------

  @impl true
  def on_quest_state_change(%{guid: guid}, quest_id, new, _old, ctx) do
    s = state(ctx)

    with %{} = companion <- Enum.find(s.companions, &(&1.quest_id == quest_id)) do
      if new == @accepted,
        do: join(s, companion, guid, ctx, giver(companion, guid, ctx)),
        else: leave(s, {guid, quest_id})
    else
      _ -> :ok
    end
  end

  @impl true
  def on_objective_update(%{guid: guid}, quest_id, _index, _progress, ctx) do
    s = state(ctx)

    case s.runs[{guid, quest_id}] do
      nil -> :ok
      run -> next_stop(s, run, ctx)
    end
  end

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: leave_all(state(ctx), guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_unit_death(%{type: :player, guid: guid}, _killer, ctx), do: leave_all(state(ctx), guid)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # -- the holdout of a stop -----------------------------------------------------------------------

  @impl true
  def on_signal({:quest_holdout_started, objective_id}, players, ctx) do
    s = state(ctx)

    for(
      {{guid, _}, run} <- s.runs,
      guid in players,
      stop(run).objective_id == objective_id,
      do: run
    )
    |> Enum.reduce({[], s}, fn run, {actions, s} ->
      {more, s} = begin(s, run)
      {actions ++ more, s}
    end)
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # The signal is for its start alone: a player can come into a holdout that runs, and be let go before it ends.
  defp fight(s, %{key: {guid, _quest}} = run, ctx) do
    case {PathHoldout.takes_part?(ctx, guid, stop(run).objective_id), run.begun?} do
      {true, false} -> begin(s, run)
      {false, true} -> lose(s, run)
      _ -> {[], s}
    end
  end

  defp begin(s, run) do
    run = %{run | begun?: true}
    {does(run, :begun), put_run(s, run)}
  end

  # One who had not gone to a place of its own follows again.
  defp lose(s, run) do
    run = %{run | begun?: false}
    if run.working?, do: {[], put_run(s, run)}, else: follow(s, run)
  end

  # -- time ---------------------------------------------------------------------------------------

  @impl true
  def on_timer(:tick, _data, ctx) do
    s = state(ctx)

    {actions, s} =
      for(c <- s.companions, player <- Context.players(ctx), do: {c, player})
      |> Enum.reduce({[], s}, fn {companion, player}, {actions, s} ->
        {more, s} = look(s, companion, player, ctx)
        {actions ++ more, s}
      end)

    {actions ++ [{:timer, :tick, @tick_ms}], s}
  end

  def on_timer({:does, key, at, _n}, step, ctx) do
    s = state(ctx)

    case s.runs[key] do
      nil -> :ok
      run -> if due?(run, at, step), do: act(s, run, step.act, ctx), else: :ok
    end
  end

  def on_timer({:arrived, key}, look, ctx) do
    case state(ctx).runs[key] do
      %{working?: true} = run -> [{:face, {:spawned, run.tag}, look}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # What follows a step done is still said on the way to the next; the rest belongs to the stop it was meant for.
  defp due?(_run, _at, %{on: on}) when on in [:done, :joined], do: true
  defp due?(run, at, %{on: :idle}), do: run.at == at and run.near? and not run.begun?
  # (nobody is asked to use what is in use)
  defp due?(%{begun?: true}, _at, %{on: :approach, act: {:say, _, _}}), do: false
  defp due?(run, at, %{on: :approach}), do: run.at == at and run.near?
  defp due?(run, at, %{on: :begun}), do: run.at == at and run.begun?
  defp due?(run, at, _step), do: run.at == at

  # -- looking at a player -------------------------------------------------------------------------

  defp look(s, companion, player, ctx) do
    key = {player.guid, companion.quest_id}

    case s.runs[key] do
      nil ->
        if player.alive? and not player.arriving? and
             Context.quest_state(ctx, player.guid, companion.quest_id) == @accepted,
           do: join(s, companion, player.guid, ctx, nil),
           else: {[], s}

      run ->
        away = Context.distance(player.position, stop(run).position)

        if away > @reach do
          leave(s, key)
        else
          {fought, s} = fight(s, run, ctx)
          {actions, s} = near(s, s.runs[key], away)

          # (its walk first: a step done here can send it away, and a unit put beside the player after that would stay)
          {walk(s.runs[key], player, ctx) ++ fought ++ actions, s}
        end
    end
  end

  # Has the player come to the stop, or left it?
  defp near(s, run, away) do
    %{approach_m: approach_m, reach_m: reach_m} = stop(run)

    cond do
      reach_m != nil and away <= reach_m and not run.near? ->
        {guid, _quest} = run.key

        {[{:advance_objective, guid, stop(run).objective_id, 1}],
         put_run(s, %{run | near?: true})}

      not run.near? and away <= approach_m ->
        run = %{run | near?: true}
        {does(run, :approach) ++ does(run, :idle), put_run(s, run)}

      run.near? and run.working? and away > VanityPets.teleport_distance() ->
        follow(s, %{run | near?: false, called?: false})

      run.near? and run.working? and not run.called? and
          away > approach_m + QuestCompanions.away_m() ->
        {does(run, :away), put_run(s, %{run | called?: true})}

      true ->
        {[], s}
    end
  end

  # Nearer to its player, unless it works at a stop.
  defp walk(%{working?: true}, _player, _ctx), do: []

  defp walk(run, player, ctx) do
    with [guid] <- Context.spawned(ctx, run.tag),
         %{position: here} <- Context.creature(ctx, guid) do
      case VanityPets.leg(here, player.position, @leg_ms) do
        nil -> []
        {:walk, to, speed} -> [{:move_to, guid, to, speed}]
        {:place, to} -> [{:despawn, guid} | appear(run, to)] ++ cloak(run)
      end
    else
      _ -> []
    end
  end

  # -- coming and going ----------------------------------------------------------------------------

  # The giver's own unit beside who accepts, or nil.
  defp giver(companion, guid, ctx) do
    with %{position: position} <- Context.player(ctx, guid) do
      ctx
      |> Context.creatures(companion.giver)
      |> Enum.filter(&(Context.distance(&1.position, position) <= @giver_m))
      |> Enum.min_by(&Context.distance(&1.position, position), fn -> nil end)
    end
  end

  defp join(s, companion, guid, ctx, giver) do
    key = {guid, companion.quest_id}
    player = Context.player(ctx, guid)
    at = current(ctx, guid, companion)

    if player == nil or at == nil or Map.has_key?(s.runs, key) or
         Context.distance(player.position, Enum.at(companion.stops, at).position) > @reach do
      {[], s}
    else
      run = %{
        key: key,
        companion: companion,
        tag: {:companion, key},
        at: at,
        near?: false,
        begun?: false,
        # At a place of its own: it does not follow.
        working?: false,
        called?: false
      }

      come =
        if giver,
          do:
            appear(run, giver.position, elem(giver.rotation, 0)) ++
              for(
                {step, n} <- Enum.with_index(joined(companion)),
                do: {:timer, {:does, key, :joined, n}, step.at_ms, step}
              ),
          else: appear(run, beside(player)) ++ cloak(run)

      {come ++ mark(run), put_run(s, run)}
    end
  end

  defp joined(companion), do: for(step <- companion.joined, do: Map.put(step, :on, :joined))

  defp appear(run, position, yaw \\ 0.0) do
    {guid, _quest} = run.key

    [
      {:spawn, run.companion.creature_id, position, only_for: guid, tag: run.tag, yaw: yaw},
      {:set_flags, {:spawned, run.tag}, @inert}
    ]
  end

  defp beside(%{position: {x, y, z}}), do: {x + VanityPets.follow_distance(), y, z}

  defp leave(s, key) do
    case s.runs[key] do
      nil ->
        {[], s}

      run ->
        {[{:despawn, {:spawned, run.tag}}, {:despawn, {:spawned, {:marker, key}}}],
         %{s | runs: Map.delete(s.runs, key)}}
    end
  end

  defp leave_all(s, guid) do
    for({{^guid, _} = key, _run} <- s.runs, do: key)
    |> Enum.reduce({[], s}, fn key, {actions, s} ->
      {more, s} = leave(s, key)
      {actions ++ more, s}
    end)
  end

  # -- stops ---------------------------------------------------------------------------------------

  defp next_stop(s, run, ctx) do
    {guid, _quest} = run.key

    case current(ctx, guid, run.companion) do
      # (every step done: its quest is achieved, and it goes with that)
      nil ->
        {[], s}

      at when at == run.at ->
        {[], s}

      at ->
        done = does(run, :done)
        run = %{run | at: at, near?: false, begun?: false, called?: false}
        {done ++ [{:despawn, {:spawned, {:marker, run.key}}} | mark(run)], put_run(s, run)}
    end
  end

  # The first of its stops whose step is not done, or nil.
  defp current(ctx, guid, companion) do
    with %{} = log <- Context.quest_log(ctx, guid),
         {:ok, info} <- Info.get(companion.quest_id) do
      Enum.find_index(companion.stops, fn stop ->
        index = Enum.find_index(info.objectives, &(&1.id == stop.objective_id))
        index != nil and not QuestLog.objective_complete?(log, companion.quest_id, index)
      end)
    else
      _ -> nil
    end
  end

  defp stop(run), do: Enum.at(run.companion.stops, run.at)

  defp mark(%{companion: %{marker: nil}}), do: []

  defp mark(%{key: {guid, _} = key} = run),
    do: [
      {:spawn, run.companion.marker, stop(run).position,
       only_for: guid, tag: {:marker, key}, entity_type: 10}
    ]

  # -- what it does ---------------------------------------------------------------------------------

  defp does(run, on) do
    for {%{on: ^on} = step, n} <- Enum.with_index(stop(run).does),
        do: {:timer, {:does, run.key, run.at, n}, max(step.at_ms, 1), step}
  end

  defp act(_s, run, {:say, text, scientist}, ctx) do
    {guid, _quest} = run.key
    path = with %{path: path} <- Context.player(ctx, guid), do: path
    text = if scientist && path == @scientist, do: scientist, else: text
    [{:say, {:spawned, run.tag}, {:text_id, text}}]
  end

  defp act(s, run, {:go, to, look}, ctx) do
    here =
      for unit <- Context.spawned(ctx, run.tag),
          %{position: at} <- [Context.creature(ctx, unit)],
          do: at

    ms =
      here
      |> Enum.map(&round(Context.distance(&1, to) / @run_speed * 1000))
      |> Enum.max(fn -> 1 end)

    {uncloak(run) ++
       [
         {:move_to, {:spawned, run.tag}, to, @run_speed},
         {:timer, {:arrived, run.key}, max(ms, 1), flat_at(look, to)}
       ], put_run(s, %{run | working?: true})}
  end

  defp act(_s, run, :uncloak, _ctx), do: uncloak(run)
  defp act(s, run, :follow, _ctx), do: follow(s, run)

  # (a point to look at, at the height of `at`: it turns, it does not tilt)
  defp flat_at({x, _, z}, {_, y, _}), do: {x, y, z}

  defp follow(s, run), do: {cloak(run), put_run(s, %{run | working?: false})}

  defp cloak(%{companion: %{cloak: nil}}), do: []
  # (taken off first: a second one would lie over the first)
  defp cloak(run), do: uncloak(run) ++ [{:apply_aura, {:spawned, run.tag}, run.companion.cloak}]

  defp uncloak(%{companion: %{cloak: nil}}), do: []
  defp uncloak(run), do: [{:remove_aura, {:spawned, run.tag}, run.companion.cloak, :any}]

  defp put_run(s, run), do: %{s | runs: Map.put(s.runs, run.key, run)}
end
