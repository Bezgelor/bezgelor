defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.Event do
  @moduledoc """
  The public events of the Crimelords of Whitevale adventure (the sub-events 109-369, the adventure's own event 146 for its vote).
  One script per running event, bound to every event id of the adventure; the event's data is its entry in the `adventure` block of
  `crimelords-of-whitevale.json` (`tools/research/crimelords_events.py`):

    * a **variant** (the district, the gang, the prison; chosen by the map script and sent as `:begin`) is a **chain** of steps, each a list
      of objectives that are active together; when every objective of a step has succeeded the next step's objectives activate, its
      creatures arrive (the instance spawns of that step's phase, `Scripts.Expedition.phase_actions/3`) and its deadline (a
      failure time the tables give the event as a whole, e.g. Galixio's four lieutenants in 360 s) starts;
    * the last step done wins the event (`{:public_event, :complete, id, :success}`); a deadline missed loses it;
    * when the event ends its creatures are removed;
    * the goods of a robbery are carried (`.Hauls`): this script takes them off the ground, counts what arrives, and puts back what
      was dropped;
    * votes of event 146 are relayed to the map script (`:vote`); the finales' onslaught and boss objectives are relayed too (`:finale`).

  The chain itself is `Scripts.AdventureChain`, shared with the Malgrave Trail. The crediting of objectives (a kill, an activation, a
  conversation, being there) is the event definition's (`public_event_dungeons.json`, `credit` / `counts` / `enter`) and
  `BezgelorWorld.PublicEvent`.
  """
  use BezgelorWorld.Script,
    public_event: [109, 111, 112, 113, 114, 146, 151, 281, 282, 283, 284, 285, 286, 288, 289, 290, 291, 292, 293, 294, 295, 296, 298, 299, 300, 301, 302,
                   308, 309, 310, 313, 315, 317, 320, 321, 338, 339, 340, 350, 367, 368, 369]

  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale, as: Adventure
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.Hauls
  alias BezgelorWorld.Script.Context

  @world 1323

  # How often the carriers are looked at.
  @look_ms 250

  defp cfg, do: %{world: @world, adventure: &Adventure.adventure/0, name: "Crimelords"}

  @impl true
  def on_load(_ctx), do: {[], Map.merge(AdventureChain.new_state(), %{haul: nil, loads: %{}})}

  @impl true
  def on_signal(:begin, %{variant: _} = data, ctx) do
    with {actions, s} <- AdventureChain.begin(ctx, cfg(), data) do
      haul = AdventureChain.spec(cfg(), ctx.owner)["haul"]
      {actions ++ lying(haul) ++ watch(haul), %{s | haul: haul}}
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # A step's objectives succeeded: the next step begins; the last one wins the event.
  @impl true
  def on_objective_status(objective_id, _count, ctx) do
    relay = relay_finale(ctx, objective_id)

    case AdventureChain.objective_status(ctx, cfg(), objective_id) do
      nil -> if relay == [], do: :ok, else: relay
      {actions, s} -> {actions ++ lying(s.haul) ++ relay, s}
    end
  end

  # The finale events tell the map script when their onslaught and their boss are done.
  defp relay_finale(ctx, objective_id) do
    case Adventure.adventure()["finale_objectives"][to_string(ctx.owner)] do
      %{"onslaught" => ^objective_id} -> signal_if_done(ctx, objective_id, "onslaught")
      %{"boss" => ^objective_id} -> signal_if_done(ctx, objective_id, "boss")
      _ -> []
    end
  end

  defp signal_if_done(ctx, objective_id, part) do
    if AdventureChain.status(ctx, ctx.owner, objective_id) == :succeeded, do: [{:signal, :map, :finale, %{part: part}}], else: []
  end

  @impl true
  def on_timer({:deadline, stage}, _data, ctx), do: AdventureChain.deadline_passed(ctx, cfg(), stage)

  def on_timer(:hauls, _data, ctx) do
    s = Context.state(ctx)
    if s.done, do: :ok, else: look(s, ctx)
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_vote_finished(vote_id, winner, _ctx), do: [{:signal, :map, :vote, {vote_id, winner}}]

  # The event ended: its creatures go.
  @impl true
  def on_public_event_status(result, ctx) when result in [:success, :failure] do
    {actions, s} = AdventureChain.ended(ctx)
    {actions ++ let_go(s.haul, Map.keys(s.loads)) ++ [{:despawn, {:spawned, :hauls}}], %{s | loads: %{}}}
  end

  def on_public_event_status(_status, _ctx), do: :ok

  # -- the goods -------------------------------------------------------------------------------------------------

  @doc "Is a use of a unit refused before its cast (`Zone.ScriptHooks.use_refused?/3`)? See `Hauls.refuses?/4`."
  def refuses_use?(guid, creature_id, s), do: Hauls.refuses?(s.haul, s.loads, guid, creature_id)

  # Goods are picked up, or handed to the one who takes them.
  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature_id} = unit, kind, ctx) when kind in [:activate, :plain] do
    s = Context.state(ctx)

    cond do
      s.haul == nil or s.done or Hauls.refuses?(s.haul, s.loads, player, creature_id) -> :ok
      creature_id == s.haul["good"] -> take(s, ctx, player, unit)
      creature_id == s.haul["to"] -> {delivered(s.haul, ctx, [player]), %{s | loads: Map.delete(s.loads, player)}}
      true -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp take(s, ctx, player, unit) do
    ride = if vehicle = s.haul["vehicle"], do: [{:mount, player, vehicle}], else: []
    taken = s.haul["taken"]
    first = if taken && active?(ctx, taken), do: [{:public_event, :advance, ctx.owner, {taken, 1, player}}], else: []

    {[{:despawn, unit.guid}] ++ ride ++ first, %{s | loads: Hauls.take(s.loads, player, unit.position)}}
  end

  defp look(s, ctx) do
    seen = for {player, _} <- s.loads, into: %{}, do: {player, seen(s.haul, ctx, player)}
    {loads, drivers, lost} = Hauls.look(s.haul, s.loads, seen, container(s.haul, ctx))

    back = for {_player, at} <- lost, do: {:spawn, s.haul["good"], at, %{tag: :hauls}}
    back = if back == [], do: [], else: back ++ lying(s.haul)

    {let_go(s.haul, for({player, _} <- lost, seen[player] != nil, do: player)) ++ back ++ delivered(s.haul, ctx, drivers) ++ watch(s.haul),
     %{s | loads: loads}}
  end

  defp seen(haul, ctx, player) do
    with %{} = view <- Context.player(ctx, player) do
      holds? = if vehicle = haul["vehicle"], do: Context.mounted(ctx, player) == vehicle, else: Context.has_aura?(ctx, player, haul["carrying"])
      %{position: view.position, alive?: view.alive?, holds?: holds?}
    end
  end

  # The sign at the shipping container.
  defp container(%{"marker" => marker}, ctx) do
    with [%{position: at} | _] <- Context.living(ctx, marker), do: at, else: (_ -> nil)
  end

  defp container(_haul, _ctx), do: nil

  # A delivery counts for the objective of the route being played.
  defp delivered(haul, ctx, players) do
    counted =
      for player <- players, objective <- Enum.filter(haul["objectives"], &active?(ctx, &1)),
          do: {:public_event, :advance, ctx.owner, {objective, 1, player}}

    let_go(haul, players) ++ counted
  end

  defp let_go(%{"vehicle" => _}, players), do: for(player <- players, do: {:dismount, player})
  defp let_go(%{"carrying" => spell}, players), do: for(player <- players, do: {:remove_aura, player, spell})
  defp let_go(nil, _players), do: []

  # The client's pick-up spells of the crate and the part take the unit off the ground themselves (effect DespawnUnit), before the
  # use of it is heard here. These units stay until this script has taken them.
  defp lying(nil), do: []
  defp lying(%{"good" => good}), do: [{:set_flags, {:creature_id, good}, %{no_despawn_unit: true}}]

  defp watch(nil), do: []
  defp watch(_haul), do: [{:timer, :hauls, @look_ms}]

  defp active?(ctx, objective), do: AdventureChain.status(ctx, ctx.owner, objective) == :active
end
