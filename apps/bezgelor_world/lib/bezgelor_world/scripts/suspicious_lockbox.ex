defmodule BezgelorWorld.Scripts.SuspiciousLockbox do
  @moduledoc """
  The Eldan Lockbox (30056) in the secret room of Exo-Lab A37 (path mission 1304, "Dark Mysteries") and its four Eldan
  Protectors (30055).

  A retail recording (youtu.be/kHUNJJkbwxg, 1:45 to 2:08) shows the Protectors folded up at the walls, hostile, and still
  while the player walks about the room 8 m from them; the moment the lockbox is open (achievement 1844, "Don't Touch
  Anything!") all of them stand up and go for the player. So they attack nobody of themselves until then, and stand
  guard again once they are back at their places. One that is attacked fights back alone (not in the recording: the
  usual rule of a passive creature).
  """
  use BezgelorWorld.Script, creature: [30_056, 30_055]

  alias BezgelorWorld.Script.Context

  @lockbox 30_056
  @protector 30_055
  @still %{passive: true}

  @impl true
  def on_add_to_map(ctx), do: stand_still(ctx)

  @impl true
  def on_reset(ctx), do: stand_still(ctx)

  # (a respawn keeps the creature's flags and calls no hook)
  @impl true
  def on_death(_killer, ctx), do: stand_still(ctx)

  # (a creature with a script's flag gives up its listed abilities: none of it in a fight)
  @impl true
  def on_enter_combat(_target, ctx) do
    if protector?(ctx), do: [{:clear_flags, :self, Map.keys(@still)}], else: :ok
  end

  @impl true
  def on_activate(player, %{creature_id: @lockbox}, :activate, _ctx),
    do: [{:engage, {:creature_id, @protector}, player.guid}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp stand_still(ctx), do: if(protector?(ctx), do: [{:set_flags, :self, @still}], else: :ok)
  defp protector?(ctx), do: match?(%{creature_id: @protector}, Context.owner(ctx))
end
