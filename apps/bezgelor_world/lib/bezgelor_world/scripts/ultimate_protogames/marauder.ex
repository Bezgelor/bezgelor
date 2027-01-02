defmodule BezgelorWorld.Scripts.UltimateProtogames.Marauder do
  @moduledoc """
  A marauder of the H.M.S. Phineas room: it goes overboard, and counts as a kick, once it has taken `extra.kick.damage`
  (its block in `ultimate-protogames.json`), however much health it has left.

  The game's own room was won with the Cosmic Kick (71680), a player's action bar that sends a marauder overboard; it is
  not built, and a kill counts as a kick. A hundred kills in 300 s (the client's numbers) at the original game's health
  would ask 65,000 damage a second of a group of five. So what a kick needs is what a marauder had until 1.2.13 (designed).
  """
  use BezgelorWorld.Scripts.UltimateProtogames.Boss

  alias BezgelorWorld.Script.Encounter
  alias BezgelorWorld.Scripts.UltimateProtogames.Boss

  @impl true
  def on_damaged(attacker, amount, ctx) do
    Encounter.chain(Boss.on_damaged(attacker, amount, ctx), ctx, fn ctx ->
      kick = get_in(args(ctx).extra || %{}, ["kick", "damage"])

      case owner(ctx) do
        %{alive?: true, health: health, max_health: most} when is_integer(kick) and most - health >= kick -> {[{:kill, :self}], state(ctx)}
        _ -> {[], state(ctx)}
      end
    end)
  end
end
