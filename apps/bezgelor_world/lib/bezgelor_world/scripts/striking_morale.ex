defmodule BezgelorWorld.Scripts.StrikingMorale do
  @moduledoc """
  "Striking Morale" (4805, Galeras): using the Crimson Legion Battle Flag starts the defence
  (`BezgelorWorld.Scripts.QuestHoldouts`) and does not do the optional step "Replace the Crimson Legion Battle Flag"
  (7742). In the recording the tracker shows that step from before the use until the victory, and only then does the
  blue standard take the flag's place.

  The step is this script's own, so no use of the flag counts for it, and it needs no hook: the victory does the last
  required step, and the optional ones are completed with it (`BezgelorWorld.Quest.QuestLog`).
  """
  use BezgelorWorld.Script, map: 51, objectives: [7742]
end
