defmodule BezgelorWorld.Quest.BurnedUnits do
  @moduledoc """
  What a quest has the player burn, and the fire that shows it.

  The client's table has the fire as a unit of its own with a visibility gate. For 4743, 5376, 5754 and 7782 that gate reads the
  step that burning does: the checklist bit of the burned unit, or a hidden step of its own. The fire of 5609 is read under
  a prerequisite that does the same (`BezgelorWorld.Zone.VisibilityGates`). So the fire stands on the unit from the start, with the
  unit's checklist index (`BezgelorWorld.Zone.Creatures`), and `BezgelorWorld.Zone.VisibilityGates` shows it to the
  player who has burned that unit. No capture has these fires; that each stands on its unit's spot is derived
  (docs/design/designed-values.md, Quests: "What a quest has the player burn").

    * 24312, the Dreg Tents of "Fire and Brimstone" (5609): 24415;
    * 17397 to 17399, the Cartel Slaver Shacks of "Fiery Vengeance" (4743): 17672 to 17674, one for each shack's hidden
      step (7616 to 7618, whose `data` is the shack);
    * 23342, the Resistance Tents of "Painfully Predictable" (5376): 30054;
    * 25264 to 25267, the plague victims of "Ashes to Ashes" (5754): 25274;
    * 39082, the Surface Corruption of "Encroaching Corruption" (7782): 59168.

  Its use does not take a unit listed here from the player's view (`BezgelorWorld.Zone.PlayerQuests.kept_when_used?/1`): it
  burns, it is not gone. Its own visibility gate still applies: the plague victims go with the hand-in, and
  the corruption as the fire takes its place. What burns is done
  for that player for as long as the quest has its checklist bit, however long ago it was used: it does not count again
  (`BezgelorWorld.Zone.Instance`).

  The huts of "Fiery Distraction" (3886) are older than this table and are placed by `Zone.Creatures` itself.
  """

  @fires %{
    24_312 => 24_415,
    17_397 => 17_672,
    17_398 => 17_673,
    17_399 => 17_674,
    23_342 => 30_054,
    25_264 => 25_274,
    25_265 => 25_274,
    25_266 => 25_274,
    25_267 => 25_274,
    39_082 => 59_168
  }

  @units Map.keys(@fires)

  @doc "The units (Creature2) a quest has the player burn."
  @spec units() :: [non_neg_integer()]
  def units, do: @units

  @doc "The fire unit (Creature2) that stands on a unit of `creature_id` once it is burned, else nil."
  @spec fire(non_neg_integer() | nil) :: non_neg_integer() | nil
  def fire(creature_id), do: Map.get(@fires, creature_id)
end
