defmodule BezgelorWorld.Scripts.MalgraveTrail.Event do
  @moduledoc """
  The public events of the Malgrave Trail (the adventure's own event 53 for its votes, the intro Exodus 56, the 20 destinations'
  events, the three ships and the road and camp events). One script per running event, bound to every event id of the adventure; the
  event's data is its entry in the `adventure` block of `malgrave-trail.json` (`tools/research/malgrave_events.py`):

    * a **variant** (the destination's alternatives: a Draken clan, a gang of ambushers) is a **chain** of steps, played by
      `Scripts.AdventureChain` (shared with the Crimelords of Whitevale): a step's objectives are active together, the next step's
      creatures arrive when it is done, a deadline loses the event, the creatures go when the event ends;
    * a **road event** has `relative` spawns: its creatures arrive around the place where the caravan stopped;
    * the objectives that **gather resources** (`gain`) are relayed to the map script as they progress;
    * the parts of two repairs are **carried** from the scrap piles to what is repaired (`carry`, `.Parts`): this script hands them out,
      takes them off their carriers and counts what is fitted;
    * votes of event 53 are relayed to the map script (`:vote`).
  """
  use BezgelorWorld.Script,
    public_event: [28, 29, 33, 34, 35, 36, 37, 38, 40, 41, 45, 46, 47, 48, 50, 51, 53, 54, 55, 56, 77, 79, 82, 101, 102, 103, 104, 219, 220, 234, 239, 513, 514, 515]

  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Scripts.MalgraveTrail, as: Adventure
  alias BezgelorWorld.Scripts.MalgraveTrail.Parts
  alias BezgelorWorld.Script.Context

  @world 1181

  # How often the carriers are looked at, while there are any.
  @look_ms 250

  defp cfg, do: %{world: @world, adventure: &Adventure.adventure/0, name: "Malgrave Trail"}

  @impl true
  def on_load(_ctx), do: {[], Map.merge(AdventureChain.new_state(), %{carry: nil, parts: Parts.new()})}

  @impl true
  def on_signal(:begin, %{variant: _} = data, ctx) do
    with {actions, s} <- AdventureChain.begin(ctx, cfg(), data),
         do: {actions, %{s | carry: AdventureChain.spec(cfg(), ctx.owner)["carry"]}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_objective_status(objective_id, count, ctx) do
    relay = relay_gain(ctx, objective_id, count)

    case AdventureChain.objective_status(ctx, cfg(), objective_id) do
      nil -> if relay == [], do: :ok, else: relay
      {actions, s} -> {actions ++ relay, s}
    end
  end

  # A gathering objective tells the caravan how far it is.
  defp relay_gain(ctx, objective_id, count) do
    gain = get_in(AdventureChain.spec(cfg(), ctx.owner) || %{}, ["gain"]) || []

    if Enum.any?(gain, &(&1["objective"] == objective_id)),
      do: [{:signal, :map, :progress, %{event: ctx.owner, objective: objective_id, count: count}}],
      else: []
  end

  @impl true
  def on_timer({:deadline, stage}, _data, ctx), do: AdventureChain.deadline_passed(ctx, cfg(), stage)

  def on_timer(:carriers, _data, ctx) do
    s = Context.state(ctx)
    if s.done, do: :ok, else: look(s, ctx)
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_vote_finished(vote_id, winner, _ctx), do: [{:signal, :map, :vote, {vote_id, winner}}]

  # The event ended: its creatures go, and nobody carries its parts on.
  @impl true
  def on_public_event_status(result, ctx) when result in [:success, :failure] do
    {actions, s} = AdventureChain.ended(ctx)
    {let_go, s} = let_go(s, ctx)
    {actions ++ let_go, s}
  end

  def on_public_event_status(_status, _ctx), do: :ok

  # -- the parts that are carried --------------------------------------------------------------------------------

  @doc "Is a use of a unit refused before its cast (`Zone.ScriptHooks.use_refused?/3`)? See `Parts.refuses?/4`."
  def refuses_use?(guid, creature_id, %{carry: %{} = carry, parts: parts}), do: Parts.refuses?(carry, parts, guid, creature_id)
  def refuses_use?(_guid, _creature_id, _s), do: false

  # A pile is searched, or a part is fitted.
  @impl true
  def on_activate(%{guid: player}, %{guid: unit, creature_id: creature_id}, :activate, ctx) do
    %{carry: carry, parts: parts} = s = Context.state(ctx)

    cond do
      carry == nil or not open?(carry, ctx) or Parts.refuses?(carry, parts, player, creature_id) -> :ok
      creature_id == carry["pile"] -> search(s, ctx, player)
      creature_id == carry["to"] -> fit(s, ctx, player, unit)
      true -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp search(s, ctx, player) do
    case Parts.find(s.carry, s.parts, targets(s, ctx), player) do
      nil -> :ok
      {part, parts} -> {[{:apply_aura, player, part}, {:timer, :carriers, @look_ms}], %{s | parts: parts}}
    end
  end

  defp fit(s, ctx, player, unit) do
    case Parts.fit(s.carry, s.parts, targets(s, ctx), player, unit) do
      :no ->
        :ok

      {:fitted, _part, whole?, spare, parts} ->
        repaired = if whole? and s.carry["repaired"], do: [{:apply_aura, unit, s.carry["repaired"]}], else: []
        counts? = whole? or s.carry["per"] == "part"
        count = if counts?, do: [{:public_event, :advance, ctx.owner, {s.carry["objective"], 1, player}}], else: []
        {empty_hands(s, ctx, [player | spare]) ++ repaired ++ count, %{s | parts: parts}}
    end
  end

  # Who dropped a part (the client's "Drop Object"), died or left has none; while the repair is not under way nobody has.
  defp look(s, ctx) do
    if open?(s.carry, ctx) do
      {parts, lost} = Parts.look(s.parts, seen(s, ctx))
      again = if parts.loads == %{}, do: [], else: [{:timer, :carriers, @look_ms}]
      {empty_hands(s, ctx, lost) ++ again, %{s | parts: parts}}
    else
      let_go(s, ctx)
    end
  end

  defp seen(s, ctx) do
    for {player, %{part: part}} <- s.parts.loads, view = Context.player(ctx, player), into: %{} do
      {player, %{alive?: view.alive?, holds?: Context.has_aura?(ctx, player, part)}}
    end
  end

  defp let_go(s, ctx), do: {empty_hands(s, ctx, Map.keys(s.parts.loads)), %{s | parts: %{s.parts | loads: %{}}}}

  # (Who is not in the zone gave theirs up on leaving.)
  defp empty_hands(%{carry: nil}, _ctx, _players), do: []

  defp empty_hands(s, ctx, players) do
    for player <- players, Context.player(ctx, player) != nil, part <- s.carry["parts"], do: {:remove_aura, player, part}
  end

  defp targets(s, ctx), do: for(unit <- Context.living(ctx, s.carry["to"]), do: unit.guid)
  defp open?(carry, ctx), do: AdventureChain.status(ctx, ctx.owner, carry["objective"]) == :active
end
