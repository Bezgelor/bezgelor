defmodule BezgelorWorld.Scripts.SpaceMadness do
  @moduledoc """
  Space Madness (world 2149, a shiphand for level 31 and up): NexusForever `SpaceMadnessMapScript`, an `EventBaseContentMapScript`
  for public event 390, with the rest as designed in `docs/research/2026-10-13-shiphands.md`.

  The mission: Venture Labs' research station has gone mad. Talk to Captain Tero and Major Lee Barmy, pass the airlock, save the
  panicked workers from the nightmares, enter the lab, put on a hazmat suit and fight down through the lab's waves of hallucinations
  (the last is Exact Change 3.0, a vending machine); kill the hallucinating livestock, start the air scrubbers and hold out through
  their waves (the sixth is a theme's boss), and report the lab safe at the engineering computer. The optional
  objectives (helms for six workers, six crew datapads, the 35 minute timer) make the medal.

  The lab's four waves (objective 1662) and the air scrubbers' six (2115, a fire, electric or shadow theme with its boss in the sixth) come one after
  the other as the `shiphand` block's holdouts: a wave comes in when the one before is dead, and counts when it is cleared.

  On veteran an escaped experiment stands in the lab during each of its first three waves, the "stages of madness" (4709 to 4711:
  an Experimental Slank, an Experimental Rockmite and a Party Downgrazer, Creature2 69899 to 69901). Using one collects it, and the
  three together are the optional objective 4712 (the block's `collects`). The medal does not ask for them.
  """
  use BezgelorWorld.Scripts.Shiphand, world: 2149, event: 390, name: "Space Madness"
end

defmodule BezgelorWorld.Scripts.SpaceMadness.Event do
  @moduledoc """
  Space Madness's public event 390: each phase's creatures come in as its step begins, and the instance document's `shiphand` block
  does the rest (`BezgelorWorld.Scripts.Shiphand.phase/3`).
  """
  use BezgelorWorld.Scripts.Shiphand.Phases, world: 2149, event: 390
end

defmodule BezgelorWorld.Scripts.SpaceMadness.Doors do
  @moduledoc """
  Space Madness's doors that open on the way (issue 3747): the airlock's, Access Control's and the lab's, as the instance
  document's `shiphand` block says (`BezgelorWorld.Scripts.Shiphand.Doors`). The others stand open from the start.
  """
  use BezgelorWorld.Scripts.Shiphand.Doors, world: 2149
end
