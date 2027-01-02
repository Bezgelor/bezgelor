defmodule BezgelorWorld.Scripts.MalgraveTrail.Event do
  @moduledoc """
  The public events of the Malgrave Trail (the adventure's own event 53 for its votes, the intro Exodus 56, the 20 destinations'
  events, the three ships and the road and camp events). One script per running event, bound to every event id of the adventure; the
  event's data is its entry in the `adventure` block of `malgrave-trail.json` (`tools/research/malgrave_events.py`):

    * a **variant** (the destination's alternatives: a Draken clan, a gang of ambushers) is a **chain** of steps, played by
      `Scripts.AdventureChain` (shared with the Crimelords of Whitevale): a step's objectives are active together, the next step's
      creatures arrive when it is done, a deadline loses the event, the creatures go when the event ends;
    * a **road event** has `relative` spawns: its creatures arrive around the place where the caravan stopped;
    * a freed **hostage** of Nelly's Fill-'Em-Up (48) leaves for the whole group;
    * the objectives that **gather resources** (`gain`) are relayed to the map script as they progress;
    * votes of event 53 are relayed to the map script (`:vote`);
    * the **Protostar employees** of Area 77 stay where they are once asked, whichever way the client asked them;
    * the **Lost Caravan Member** (219) is found by coming near him: the client offers neither a talk nor a press on him.
  """
  use BezgelorWorld.Script,
    public_event: [28, 29, 33, 34, 35, 36, 37, 38, 40, 41, 45, 46, 47, 48, 50, 51, 53, 54, 55, 56, 77, 79, 82, 101, 102, 103, 104, 219, 220, 234, 239, 513, 514, 515]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.AdventureChain
  alias BezgelorWorld.Scripts.MalgraveTrail, as: Adventure

  @world 1181

  # The Protostar employees of Area 77 (event 35, objectives 4383 and 42). The client talks to one, the thief too, while their entry of
  # 4383 is open, and presses them after that. A unit that is used up leaves the view of the player who pressed it: people who were only
  # asked stay.
  @area_77 35
  @employees 19_643..19_650

  # "Find the lost Caravan Member" (795): somebody alive within this many metres of him on the ground plane, looked at twice a second.
  @lost_member 219
  @find_him 795
  @found_within 12.0
  @look_ms 500

  defp cfg, do: %{world: @world, adventure: &Adventure.adventure/0, name: "Malgrave Trail"}

  @impl true
  def on_load(_ctx), do: {[], AdventureChain.new_state()}

  @impl true
  def on_signal(:begin, %{variant: _} = data, %{owner: @lost_member} = ctx) do
    with {actions, s} <- AdventureChain.begin(ctx, cfg(), data), do: {actions ++ [{:timer, :look_for_him, @look_ms}], s}
  end

  def on_signal(:begin, %{variant: _} = data, ctx), do: AdventureChain.begin(ctx, cfg(), data)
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

  # The Hostages of Nelly's Fill-'Em-Up. Free Hostage (Spell4 28135) has been cast on one, and it is counted: it leaves for everybody, so the ten that are asked
  # for are the ten that stand there. (Only `:activate`, the spell's own use: a plain press counts nothing.)
  @nellys 48
  @hostages [19_735, 19_736]

  @impl true
  def on_activate(_player, %{guid: guid, creature_id: id}, :activate, %{owner: @nellys})
      when id in @hostages,
      do: [{:despawn, guid}]

  # An employee of Area 77 who was asked stays before the player.
  def on_activate(%{guid: player}, %{guid: unit, creature_id: id}, _kind, %{owner: @area_77})
      when id in @employees,
      do: [{:keep_used, player, unit}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:deadline, stage}, _data, ctx), do: AdventureChain.deadline_passed(ctx, cfg(), stage)

  def on_timer(:look_for_him, _data, ctx) do
    s = Context.state(ctx)

    cond do
      s.done or s.at == nil -> :ok
      found?(ctx, s.at) -> [{:public_event, :advance, @lost_member, @find_him, 1}]
      true -> [{:timer, :look_for_him, @look_ms}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (Without the height: the caravan's road is a straight line between two places, the ground beside it is not.)
  defp found?(ctx, {x, _y, z}) do
    Enum.any?(Context.players(ctx), fn p ->
      {px, _, pz} = p.position
      p.alive? and Context.distance({px, 0.0, pz}, {x, 0.0, z}) <= @found_within
    end)
  end

  @impl true
  def on_vote_finished(vote_id, winner, _ctx), do: [{:signal, :map, :vote, {vote_id, winner}}]

  # The event ended: its creatures go.
  @impl true
  def on_public_event_status(result, ctx) when result in [:success, :failure], do: AdventureChain.ended(ctx)
  def on_public_event_status(_status, _ctx), do: :ok
end
