defmodule BezgelorWorld.Scripts.RageLogic do
  @moduledoc """
  Rage Logic (world 1627, a shiphand for level 27 and up): NexusForever `RageLogicMapScript` (an `EventBaseContentMapScript` for
  public event 213), with the rest as designed in `docs/research/2026-10-13-shiphands.md`.

  The mission has two public events in one world. Event 213 is on the bridge of the Positron, the group's ship: choose a speeder.
  Event 214 is the assault on asteroid DU-23, in the order a player remembers from retail: obliterate the Ragebots and destroy the
  three thrusters (both from the start, and both needed for the factory; the optional Overseerbots come when the Ragebots are done), enter the Ragebot factory,
  disable it (six machines) and kill its defenders, hack the signal relay, take the teleporter to the corridor before the control
  room and destroy Axiom. The optional objectives (the scanners, the Overseerbots, three hacked Rage Drillers, the 25 minute timer, and on veteran 100 rammed Ragebots)
  make the medal; the Overseerbots' minute and the hacked Drillers are `Scripts.RageLogicAsteroid`'s. The creatures stand where the Jabbithole archive's players saw them. Axiom's room is `Scripts.RageLogicAxiom`'s.

  The ride from one to the other, on the speeders, is `Scripts.RageLogicSpeeders`'s. The end of 214 ends the match.
  """
  use BezgelorWorld.Scripts.Shiphand, world: 1627, event: 214, name: "Rage Logic"
end

defmodule BezgelorWorld.Scripts.RageLogic.Event do
  @moduledoc """
  Rage Logic's public event 214: each phase's creatures come in as its step begins, and the instance document's `shiphand` block
  does the rest (`BezgelorWorld.Scripts.Shiphand.phase/3`).
  """
  use BezgelorWorld.Scripts.Shiphand.Phases, world: 1627, event: 214
end
