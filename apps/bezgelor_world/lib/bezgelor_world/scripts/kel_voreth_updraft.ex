defmodule BezgelorWorld.Scripts.KelVorethUpdraft do
  @moduledoc """
  The updrafts of the Fires of Kel Voreth in Auroria (Creature2 32245, "Steam FX - Auroria - T4E2 - C488"; seven captured
  ones) and the challenge "Ride the Updraft" (488: "Use the Mass Inversion Unit and jump into the updraft to collect
  floating embers").

  The challenge's embers hang 15 to 62 m above the ground, 2 to 31 m to the side of a column of steam. One of its seven Mass
  Inversion Units (32242) stands 15 to 19 m from each column; it gives Spell4 35712, nearly no gravity and three times the
  speed for two minutes. The lift, Spell4 35688 "Updraft - Auroria - T4E2 - CH488" (68 m up, flown by the player's own
  client), was cast by nothing.

  A player who has 35712 and comes into a column is lifted by it, each time they come into it. The embers count by
  `BezgelorWorld.Scripts.ChallengePassThrough`.

  Derived (docs/design/designed-values.md, "Ride the Updraft"): that the steam is the updraft, from its label, its place and the
  challenge's text. Designed: `range/0`, and that a player without the low gravity is not lifted (they would only
  fall back down); one in combat is, since hostile creatures stand at every column. The lift is cast on a mounted player
  too; whether their client flies it is not known. Logs `[Updraft]`.
  """
  use BezgelorWorld.Script, creature: [32_245], range: 4.0, sweep: true

  require Logger

  alias BezgelorWorld.Script.Context

  @low_gravity 35_712
  @lift 35_688

  @doc "How near the middle of the column's foot a player is lifted (m)."
  def range, do: 4.0

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    if Context.has_aura?(ctx, player, @low_gravity) do
      Logger.debug("[Updraft] #{ctx.owner} lifts #{player}")
      [{:cast, :self, @lift, player}]
    else
      :ok
    end
  end
end
