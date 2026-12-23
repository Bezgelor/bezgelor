defmodule BezgelorWorld.Scripts.IcebloodSoulstone do
  @moduledoc """
  The Iceblood Soulstone (Creature2 72373) in the Ruins of Milug in Arcterra starts the race Diabolic Drift Dash
  (challenge 1134) of the daily Spirited Snowdrift Sprint (10449, 10446).

  Both givers say so (Papovich, text 733958: "To trigger the test, activate the Iceblood Soulstone"; Claremont, 733739:
  "Activate the Iceblood Soulstone to begin the test"), and so does the client's row: the stone can be used while the
  quest's own step is open, or from level 47 while the race neither runs nor rests (prerequisites 39524 and 39525). Its
  activate spell 1817 only counts as a use, so nothing in the tables starts the race. Walking up to the stone starts it
  too (`BezgelorWorld.Challenge.arrived/3`); this is for the player who stands there already, after a new login or a
  failed run. A race that runs is left alone, its clock too, and one that rests is refused as from the challenge log.
  """
  use BezgelorWorld.Script, creature: [72_373]

  @race 1134

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, _ctx),
    do: [{:challenge, player, :start, @race}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
