defmodule BezgelorWorld.Scripts.AdventureChain do
  @moduledoc """
  The sub-events of an adventure as chains (shared by the Crimelords of Whitevale and the Malgrave Trail).

  An adventure's map script starts a sub-event and tells its event script which **variant** to play (`:begin`); a variant is a chain of
  steps, each a list of objectives that are active together. When every objective of a step has succeeded the next step's objectives
  activate and its creatures arrive (the instance spawns of the step's phase, `Scripts.Expedition.phase_actions/3`); the last step done
  wins the event; a deadline (a failure time the tables give the event as a whole) loses it; when the event ends its living creatures go.
  A variant's `beside` (`%{"0" => [objective]}`) names the objectives that become active with a step and that the chain does not wait for.

  The event scripts are thin: they bind the adventure's event ids and call these functions with `cfg`:

      %{world: 1181, adventure: fn -> map end, name: "Malgrave Trail"}

  `adventure` returns the `adventure` block of the instance document (`events.<id>.variants[].chain / phases`, `deadline_ms`).

  **Relative events** (the Malgrave Trail's road events, which happen wherever the caravan is): a spec with `"relative": true` has its
  spawn positions as offsets, and `:begin` carries the place (`at`) they are added to.
  """
  require Logger

  alias BezgelorWorld.Scripts.Expedition
  alias BezgelorWorld.Script.Context

  @doc "The initial state of an event script."
  def new_state, do: %{variant: nil, stage: nil, phases: [], done: false, at: nil}

  @doc "`:begin`: the variant is played from its first step."
  def begin(ctx, cfg, %{variant: variant} = data) do
    case chain(cfg, ctx.owner, variant) do
      nil ->
        :ok

      %{"chain" => [first | _]} = v ->
        s = Context.state(ctx)
        at = Map.get(data, :at)
        Logger.info("[Dungeon] #{cfg.name}: event #{ctx.owner} plays #{v["label"]}", zone_id: cfg.world)
        s = %{s | variant: variant, stage: 0, phases: phases_of(v, 0, s.phases), at: at}
        {activate(ctx.owner, first ++ beside(v, 0)) ++ spawn_stage(ctx, cfg, v, 0, at) ++ deadline(cfg, ctx.owner, 0), s}
    end
  end

  @doc "An objective of the event changed: the chain moves on when its step is done. `nil` when the objective is not in the chain."
  def objective_status(ctx, cfg, objective_id) do
    s = Context.state(ctx)
    event_id = ctx.owner

    with true <- s.variant != nil and not s.done,
         %{"chain" => chain} = v <- chain(cfg, event_id, s.variant),
         true <- Enum.any?(chain, &(objective_id in &1)) do
      progress(ctx, cfg, event_id, s, v, chain)
    else
      _ -> nil
    end
  end

  defp progress(ctx, cfg, event_id, s, v, chain) do
    case Enum.find_index(chain, fn step -> not Enum.all?(step, &(status(ctx, event_id, &1) == :succeeded)) end) do
      nil ->
        Logger.info("[Dungeon] #{cfg.name}: event #{event_id} done", zone_id: cfg.world)
        {[{:public_event, :complete, event_id, :success}], %{s | done: true}}

      idx when idx > s.stage ->
        step = Enum.at(chain, idx)
        {activate(event_id, step ++ beside(v, idx)) ++ spawn_stage(ctx, cfg, v, idx, s.at) ++ deadline(cfg, event_id, idx), %{s | stage: idx, phases: phases_of(v, idx, s.phases)}}

      _ ->
        {[], s}
    end
  end

  @doc "The deadline of a step passed: the event is lost (when it is still on that step)."
  def deadline_passed(ctx, cfg, stage) do
    s = Context.state(ctx)

    if s.stage == stage and not s.done and running?(ctx, ctx.owner) do
      Logger.info("[Dungeon] #{cfg.name}: event #{ctx.owner} ran out of time (step #{stage})", zone_id: cfg.world)
      {[{:public_event, :complete, ctx.owner, :failure}], %{s | done: true}}
    else
      :ok
    end
  end

  @doc """
  The event ended: its creatures go, except the dead. The kill that completed the last step is credited before the dying creature's own
  death hooks run (`encounter.defeated`, on-death reactions); despawning it here would unload them unseen. A corpse leaves with the
  zone's corpse decay.
  """
  def ended(ctx) do
    s = Context.state(ctx)
    {for(phase <- s.phases, do: {:despawn, {:alive, {:spawned, :"phase_#{phase}"}}}), %{s | done: true}}
  end

  @doc "The status of an objective of a running event (`nil` when unknown)."
  def status(ctx, event_id, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[event_id],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  @doc "The progress count of an objective of a running event."
  def count(ctx, event_id, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[event_id],
         %{count: count} <- event.objectives[objective],
         do: count,
         else: (_ -> 0)
  end

  # -- data ----------------------------------------------------------------------------------------------------

  @doc "The event's entry in the adventure block."
  def spec(cfg, event_id), do: get_in(cfg.adventure.(), ["events", to_string(event_id)])

  defp chain(cfg, event_id, variant), do: get_in(spec(cfg, event_id) || %{}, ["variants"]) |> List.wrap() |> Enum.at(variant)

  defp beside(v, stage), do: get_in(v, ["beside", to_string(stage)]) || []

  defp activate(event_id, step), do: for(objective <- step, do: {:public_event, :activate, event_id, objective})

  defp spawn_stage(ctx, cfg, v, stage, at) do
    case get_in(v, ["phases", to_string(stage)]) do
      nil -> []
      phase -> cfg.world |> Expedition.phase_actions(phase, difficulty(ctx)) |> shift(spec(cfg, ctx.owner), at)
    end
  end

  # A relative event's spawns are offsets from the place it happens at.
  defp shift(actions, %{"relative" => true}, {ax, ay, az}) do
    for action <- actions do
      case action do
        {:spawn, cid, {x, y, z}, opts} -> {:spawn, cid, {x + ax, y + ay, z + az}, opts}
        other -> other
      end
    end
  end

  defp shift(actions, _spec, _at), do: actions

  defp phases_of(v, stage, known) do
    case get_in(v, ["phases", to_string(stage)]) do
      nil -> known
      phase -> Enum.uniq([phase | known])
    end
  end

  defp deadline(cfg, event_id, stage) do
    case get_in(spec(cfg, event_id) || %{}, ["deadline_ms", to_string(stage)]) do
      ms when is_integer(ms) -> [{:timer, {:deadline, stage}, ms}]
      _ -> []
    end
  end

  defp difficulty(ctx), do: if((Context.instance(ctx) || %{})[:difficulty] == 1, do: :veteran, else: :normal)

  defp running?(ctx, event_id), do: Map.has_key?(BezgelorWorld.Zone.PublicEvents.get(ctx.z).events, event_id)
end
