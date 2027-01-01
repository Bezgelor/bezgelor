defmodule BezgelorWorld.Scripts.TutorialMap do
  @moduledoc """
  The tutorial maps' script: the New Player Experience (world 3460; NF
  `TutorialMapScript`, which only queues the awakening cinematic) and the
  arkships (worlds 1537 and 1634, `BezgelorWorld.Tutorial.Arkship`). It runs the tutorial chain from
  the world's instance data (`BezgelorWorld.Tutorial`, whose moduledoc lists
  what the server does): arrival, the quests nobody gives or receives, the
  projectors, the Primal Manifestations' buffs, the construct and the departure to
  Nexus. One player per instance (the world is a `tutorial` instanced map).

  State: `spawned?` (the instance's extra spawns are out), `construct?` (the
  construct was spawned), `pending` (guid => `{cinematic module, expires_at}`: a
  cinematic a teleport scheduled for the arrival; the teleport's own arrival plays
  it once and clears it, and it lapses after 30 s so a relog into
  the instance does not replay it), `run` (an arkship's pads, stages and defences,
  `Tutorial.Arkship.tick/5`), `follow_at` (when its follower was last told where to go).

  Logging `[Tutorial]`; telemetry `[:bezgelor, :tutorial, :arrival | :step |
  :departure]`.
  """
  use BezgelorWorld.Script, map: [3460, 1537, 1634], kind: :instanced_map

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Tutorial
  alias BezgelorWorld.Tutorial.Arkship

  @impl true
  def on_load(ctx) do
    {world_id, _instance} = Context.zone(ctx)

    {[],
     %{
       spec: Tutorial.spec(world_id),
       spawned?: false,
       construct?: false,
       pending: %{},
       deficits: %{},
       run: Arkship.new_run(),
       follow_at: nil
     }}
  end

  @impl true
  def on_add_to_map(%{type: :player} = player, ctx) do
    s = Context.state(ctx)

    case s.spec do
      nil ->
        :ok

      spec ->
        actions = engine(spec).arrival(spec, player, quests(ctx, player.guid), s.spawned?)
        construct? = s.construct? or Enum.any?(actions, &construct_spawn?/1)

        :telemetry.execute([:bezgelor, :tutorial, :arrival], %{count: 1}, %{
          world_id: spec.world_id,
          character_id: player.character_id,
          first: Enum.any?(actions, &match?({:cinematic, _, _}, &1))
        })

        Logger.info("[Tutorial] #{player.name} entered world #{spec.world_id} (#{length(actions)} actions)",
          character_id: player.character_id
        )

        {pending, arrived} = take_pending(s.pending, player.guid, Context.now(ctx))
        {actions ++ arrived, %{s | spawned?: true, construct?: construct?, pending: pending}}
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(player, quest_id, new, old, ctx) do
    s = Context.state(ctx)

    with %{} = spec <- s.spec,
         [_ | _] = actions <- engine(spec).quest_changed(spec, player, quest_id, new, quests(ctx, player.guid)) do
      :telemetry.execute([:bezgelor, :tutorial, :step], %{count: 1}, %{quest_id: quest_id, state: new, character_id: player.character_id})

      Logger.info("[Tutorial] #{player.name}: quest #{quest_id} #{inspect(old)} -> #{inspect(new)}",
        character_id: player.character_id
      )

      {actions, scheduled} = split_scheduled(actions)

      if scheduled == [],
        do: actions,
        else: {actions, %{s | pending: schedule(s.pending, scheduled, Context.now(ctx))}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_objective_update(player, quest_id, index, _progress, ctx) do
    s = Context.state(ctx)

    with %{} = spec <- s.spec,
         [_ | _] = actions <-
           engine(spec).objective_changed(spec, player, quest_id, index, quests(ctx, player.guid), s.construct?) do
      construct? = Enum.any?(actions, &construct_spawn?/1)
      if construct?, do: Logger.info("[Tutorial] #{player.name}: the construct appears", character_id: player.character_id)
      {actions, %{s | construct?: s.construct? or construct?}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_activate(player, unit, kind, ctx) do
    s = Context.state(ctx)

    with %{} = spec <- s.spec,
         [_ | _] = actions <- engine(spec).activated(spec, player, unit, kind, quests(ctx, player.guid)) do
      if Enum.any?(actions, &match?({:teleport, _, %{world_id: w}} when w != spec.world_id, &1)),
        do: :telemetry.execute([:bezgelor, :tutorial, :departure], %{count: 1}, %{character_id: player.character_id, creature_id: unit.creature_id})

      actions
    else
      _ -> :ok
    end
  end

  @impl true
  def on_unit_death(%{type: :creature, creature_id: 73_499}, _killer, ctx) do
    # The construct is gone: a reset (another visit) may spawn it again.
    {[], %{Context.state(ctx) | construct?: false}}
  end

  def on_unit_death(%{type: :creature, creature_id: creature_id}, _killer, ctx) do
    case Context.state(ctx) do
      %{spec: %{variant: "arkship"} = spec} = s ->
        {[], %{s | run: Arkship.died(spec, s.run, creature_id, Context.now(ctx))}}

      _ ->
        :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def update(_elapsed_ms, ctx) do
    case Context.state(ctx) do
      %{spec: %{variant: "arkship"} = spec} = s -> arkship(spec, s, Context.players(ctx), ctx)
      s -> experience(s, ctx)
    end
  end

  @follow_every_ms 500

  defp arkship(_spec, _s, [], _ctx), do: :ok

  defp arkship(spec, s, players, ctx) do
    now = Context.now(ctx)
    {actions, run} = Arkship.tick(spec, players, &quests(ctx, &1), s.run, now)
    due? = s.follow_at == nil or now - s.follow_at >= @follow_every_ms
    moves = if due?, do: followers(spec, hd(players), ctx), else: []

    cond do
      actions == [] and moves == [] and run == s.run -> :ok
      moves == [] -> {actions, %{s | run: run}}
      true -> {actions ++ moves, %{s | run: run, follow_at: now}}
    end
  end

  defp followers(spec, player, ctx) do
    for %{follow: true, id: id} <- spec.stages,
        guid <- Context.spawned(ctx, Arkship.stage_tag(id)),
        %{position: at} <- [Context.creature(ctx, guid)],
        action <- Arkship.follow(id, at, player.position),
        do: action
  end

  defp experience(s, ctx) do
    with %{manifestations: %{}} = spec <- s.spec,
         players when players != [] <- Context.players(ctx) do
      guides = Enum.flat_map(players, &guide(spec, &1, quests(ctx, &1.guid), ctx))
      {refills, deficits} = refill(spec, players, Map.get(s, :deficits, %{}), ctx)
      actions = guides ++ refills

      cond do
        deficits != Map.get(s, :deficits, %{}) -> {actions, %{s | deficits: deficits}}
        actions == [] -> :ok
        true -> actions
      end
    else
      _ -> :ok
    end
  end

  # The combat step's final group is spawned once; one killed before the step counts is spawned
  # again once it has been missing for `@refill_after_ms` (the kill's own credit lands within a tick).
  @refill_after_ms 3_000

  defp refill(spec, players, deficits, ctx) do
    now = Context.now(ctx)

    Enum.reduce(players, {[], %{}}, fn player, {acc, kept} ->
      living = for id <- group_ids(spec, player), c <- Context.creatures(ctx, id), do: c

      case refill_spawns(spec, player, quests(ctx, player.guid), living) do
        [] ->
          {acc, kept}

        spawns ->
          since = Map.get(deficits, player.guid, now)

          if now - since >= @refill_after_ms do
            Logger.info("[Tutorial] #{player.name}: the combat step's group is short, #{length(spawns)} spawned again",
              character_id: player.character_id
            )

            {acc ++ spawns, kept}
          else
            {acc, Map.put(kept, player.guid, since)}
          end
      end
    end)
  end

  defp refill_spawns(%{variant: "arkship"}, _player, _quests, _living), do: []
  defp refill_spawns(spec, player, quests, living), do: Tutorial.refill(spec, player, quests, living)

  defp group_ids(spec, player) do
    key = Tutorial.faction_key(player.faction)

    for s <- spec.spawns, s.group == "combat_final", s.faction in ["both", key], uniq: true, do: s.creature_id
  end

  # "Accept the quest from the guide": met by coming near her (the client can't talk to her then).
  defp guide(spec, player, q, ctx) do
    if Tutorial.guide_pending?(spec, player, q) do
      units = Enum.flat_map(Tutorial.guides(spec, player), &Context.creatures(ctx, &1))
      Tutorial.guide(spec, player, units, q)
    else
      []
    end
  end

  @pending_ms 30_000

  # Cinematics the rules want played once the teleport in the same list has arrived.
  defp split_scheduled(actions) do
    {scheduled, rest} = Enum.split_with(actions, &match?({:cinematic_on_arrival, _, _}, &1))
    {rest, scheduled}
  end

  defp schedule(pending, scheduled, now) do
    Enum.reduce(scheduled, pending, fn {:cinematic_on_arrival, guid, module}, acc ->
      Map.put(acc, guid, {module, now + @pending_ms})
    end)
  end

  # The player is on the map: its scheduled cinematic, if still due, plays (once).
  defp take_pending(pending, guid, now) do
    case Map.pop(pending, guid) do
      {{module, expires}, rest} when expires >= now -> {rest, [{:cinematic, guid, module}]}
      {_, rest} -> {rest, []}
    end
  end

  # The New Player Experience's rules, or the arkships'.
  defp engine(%{variant: "arkship"}), do: Arkship
  defp engine(_spec), do: Tutorial

  defp quests(ctx, guid) do
    fn quest_id ->
      case Context.quest_state(ctx, guid, quest_id) do
        nil -> nil
        state -> {state, Context.quest_objectives(ctx, guid, quest_id) || []}
      end
    end
  end

  defp construct_spawn?({:spawn, _id, _pos, opts}), do: opts[:tag] == :npe_construct
  defp construct_spawn?(_), do: false
end
