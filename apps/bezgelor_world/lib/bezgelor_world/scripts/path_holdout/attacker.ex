defmodule BezgelorWorld.Scripts.PathHoldout.Attacker do
  @moduledoc """
  One attacker of a quest's holdout, as the run (`BezgelorWorld.Scripts.PathHoldout`) listens to it: the first hit of
  each player on it from within 80 m of the holdout's place is told to the run (`{:quest_holdout_hit, objective_id}`),
  which gives the holdout's window to a player who does not have it. A pet's hit is its owner's, as for the kill.

  It also casts on itself what the plan says it does as its health falls (`at_health`): `{percent, spell4_id}` each,
  once a fight, at the first hit that leaves it alive at or below that share. One it is casting then goes on
  (`keep_cast`).

  It is loaded beside whatever scripts the creature has of its own. Args: `%{objective_id, position}`, the
  position that of the holdout's place, and where wanted `at_health`. Signal: `:forget`, players who are no longer in the run: their next hit from
  within 80 m is told again.
  """
  use BezgelorWorld.Script, name: "PathHoldoutAttacker"

  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.Context

  @impl true
  def on_load(ctx), do: {[], %{told: MapSet.new(), at_health: Map.get(args(ctx), :at_health, [])}}

  @impl true
  def on_damaged(player, _amount, ctx) do
    s = state(ctx)
    {casts, waiting} = fallen(s.at_health, ctx)

    if MapSet.member?(s.told, player) or not near?(ctx, player),
      do: if(casts == [], do: :ok, else: {casts, %{s | at_health: waiting}}),
      else:
        {casts ++ [{:signal, :map, {:quest_holdout_hit, args(ctx).objective_id}, player}],
         %{s | told: MapSet.put(s.told, player), at_health: waiting}}
  end

  # The casts its health has fallen to, and those still to come.
  defp fallen([], _ctx), do: {[], []}

  defp fallen(at_health, ctx) do
    # (started by the run, it has no owner; its key names the attacker)
    {:creature, unit, _module} = ctx.key

    case Context.creature(ctx, unit) do
      %{health_pct: pct, alive?: true} ->
        {due, waiting} = Enum.split_with(at_health, fn {below, _spell} -> pct <= below end)
        {for({_below, spell} <- due, do: {:apply_aura, unit, spell, unit, keep_cast: true}), waiting}

      _ ->
        {[], at_health}
    end
  end

  # It left the fight, and is whole again: what it did as its health fell comes again in the next.
  @impl true
  def on_evade(ctx), do: {[], %{state(ctx) | at_health: Map.get(args(ctx), :at_health, [])}}

  @impl true
  def on_signal(:forget, players, ctx),
    do: {[], Map.update!(state(ctx), :told, &MapSet.difference(&1, MapSet.new(players)))}

  def on_signal(_name, _data, _ctx), do: :ok

  # A player can hit an attacker from farther off than they may go from the place: from there a hit would open the window
  # and the run's next look close it again.
  defp near?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: position} ->
        Context.distance(position, args(ctx).position) <= Holdout.leave_range()

      nil ->
        false
    end
  end
end
