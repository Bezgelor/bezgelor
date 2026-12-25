defmodule BezgelorWorld.Scripts.PathHoldout.Attacker do
  @moduledoc """
  One attacker of a quest's holdout, as the run (`BezgelorWorld.Scripts.PathHoldout`) listens to it: the first hit of
  each player on it from within 80 m of the holdout's place is told to the run (`{:quest_holdout_hit, objective_id}`),
  which gives the holdout's window to a player who does not have it. A pet's hit is its owner's, as for the kill.

  It is loaded beside whatever scripts the creature has of its own. Args: `%{objective_id, position}`, the
  position that of the holdout's place. Signal: `:forget`, players who are no longer in the run: their next hit from
  within 80 m is told again.
  """
  use BezgelorWorld.Script, name: "PathHoldoutAttacker"

  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Script.Context

  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_damaged(player, _amount, ctx) do
    told = state(ctx)

    if MapSet.member?(told, player) or not near?(ctx, player),
      do: :ok,
      else:
        {[{:signal, :map, {:quest_holdout_hit, args(ctx).objective_id}, player}],
         MapSet.put(told, player)}
  end

  @impl true
  def on_signal(:forget, players, ctx),
    do: {[], MapSet.difference(state(ctx), MapSet.new(players))}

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
