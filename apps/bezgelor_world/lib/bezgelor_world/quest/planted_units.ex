defmodule BezgelorWorld.Quest.PlantedUnits do
  @moduledoc """
  What stands where a quest has the player put something down: the mine on its marker, the charge on the drill.

  The client's table has the two as a pair: the marker, whose visibility gate asks that the unit's checklist bit in the
  step is clear, and what takes its place, whose gate asks that the same bit is set. No capture has the second, so the
  marker went and nothing came. It now stands on the marker's spot from the start, with the marker's checklist index
  (`BezgelorWorld.Zone.Creatures`), and `BezgelorWorld.Zone.VisibilityGates` shows it by its own gate, to the player who
  has used that marker (docs/design/designed-values.md, Quests: "What a quest has the player put down").

    * 17576, "Antitank Mine Indicator" (4762, Galeras): the mine 18720;
    * 44320, "Bomb Plant Loc" (5110, Whitevale): the Explosive Charge 20686;
    * 45043, 45046, 45047, the "Bomb Plant Loc" of the drill sites Alice, Bertha and Chuck ("Miner Cutoff" 5357,
      Whitevale): the Explosive Charges 45091, 45092, 45094, and the Blazing Fires 45154, 45158, 45160, whose gate is the
      whole step done. The Exile Drillbot of each site has its animation for that in its own row (State_Dead);
    * 22733, "Plant Explosive Charge Indicator" (5375, Whitevale): the Explosive Charge 45277;
    * 35238, the Protostar Marketing Kit (7167, Malgrave): the Protostar Ad Sign 35461;
    * 59192, the Scourwind Feather Banner (7410, Malgrave): its replacement 59197;
    * 39082, the Surface Corruption (7782, Wilderrun): the fire 59168;
    * 42552, the Defiled Console (8356, Grimvault): the Cleansed Console 42554.
  """

  @planted %{
    17_576 => [18_720],
    44_320 => [20_686],
    45_043 => [45_091, 45_154],
    45_046 => [45_092, 45_158],
    45_047 => [45_094, 45_160],
    22_733 => [45_277],
    35_238 => [35_461],
    59_192 => [59_197],
    39_082 => [59_168],
    42_552 => [42_554]
  }

  # What shows by the marker's bit comes first in each list. The second of the three drill sites, the fire, reads the
  # step, which any player's quest log answers.
  @by_bit Enum.map(@planted, fn {_marker, [first | _by_step]} -> first end)

  @doc "The markers (Creature2), each with the units that take its place."
  @spec pairs() :: %{non_neg_integer() => [non_neg_integer()]}
  def pairs, do: @planted

  @doc "The units (Creature2) that take the place of a marker of `creature_id`."
  @spec on(non_neg_integer() | nil) :: [non_neg_integer()]
  def on(creature_id), do: Map.get(@planted, creature_id, [])

  @doc "The units that show by the checklist bit of the marker they stand on."
  @spec by_bit() :: [non_neg_integer()]
  def by_bit, do: @by_bit
end
