defmodule BezgelorWorld.Scripts.CrimelordsOfWhitevale.TetherBomb do
  @moduledoc """
  Captain Onghr's Redmoon Tether Bomb (Creature2 39839), the mine of his fight ("tether mines" in the archived guide).

  His encounter puts the bomb at a player, where it casts Detonate (Spell4 41716: 10 s, a circle of 5 m). This script chains
  that player to it: Onghr throws The Ol' Bomb and Chain (41709), a Tether of 11 s whose CCStateAdditionalData row 97 names this
  very unit and a length of 5 m, the circle of the blast. So the player cannot walk out of it, and has to destroy the bomb.

  The player is free as soon as the bomb is gone, whatever took it: destroyed, gone off, or Onghr dead or back home.
  """
  use BezgelorWorld.Script, creature: 39_839

  alias BezgelorWorld.Script.Context

  @onghr [23_832, 52_102]
  @chain 41_709
  # How far from the bomb its player is looked for: the chain's length.
  @length 5.0
  # (after the encounter has set the bomb up: it makes its helpers invulnerable, and this one can be destroyed)
  @chain_after_ms 200

  @impl true
  def on_add_to_map(_ctx), do: [{:timer, :chain, @chain_after_ms}]

  @impl true
  def on_timer(:chain, _data, ctx) do
    open = {:set_flags, :self, %{invulnerable: false}}

    with %{position: at} <- Context.owner(ctx),
         %{guid: player} <- nearest(Context.players_in_range(ctx, at, @length), at),
         %{guid: onghr} <- onghr(ctx) do
      # (`origin:` the chain is measured from the bomb)
      {[open, {:apply_aura, player, @chain, onghr, origin: :self, keep_cast: true}], player}
    else
      _ -> [open]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Nothing is left of it, and it does not go off.
  @impl true
  def on_death(_killer, _ctx), do: [{:despawn, :self}]

  # (a bomb that is taken away does not die, so the chain is let go here)
  @impl true
  def on_unload(ctx) do
    case Context.state(ctx) do
      player when is_integer(player) -> [{:remove_aura, player, @chain}]
      _ -> :ok
    end
  end

  defp nearest(players, at),
    do: Enum.min_by(players, &Context.distance(&1.position, at), fn -> nil end)

  defp onghr(ctx), do: Enum.find(Enum.flat_map(@onghr, &Context.creatures(ctx, &1)), & &1.alive?)
end
