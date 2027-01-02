defmodule BezgelorWorld.Scripts.DisarmedMines do
  @moduledoc """
  Quest objects that blow up once the player has used them: mines that are disarmed or detonated, and
  munitions that are sabotaged. As the activation of a mine ends the
  mine casts, at itself and together, "Q4544 - Detonate Mine - Fluff" 26537 (the mine's visual) and its
  own Disarm Explosion, whose cast shows the red circle the player has to step out of before it knocks
  back (ForcedMove), damages and debuffs (Proxy 40192) the units in it.

    * **Exile Mine** 24251, "Beware of Mines and Scrabions" (5593, and 5595): activate spell 42303 (2 s,
      Activate, QuestAdvanceObjective for both quests, SetBusy 6 s), then "Q5593 - Mine Disarm Explosion"
      30675 (5 s cast; it also knocks down for 3.5 s and despawns the mine, DespawnUnit, which comes back by
      its spawn's respawn). Both spells were cast 2.0 s after the disarm began (three disarms on record).
    * **Marauder Mine** 16718, "Sweep and Clear" (4544, Tremor Ridge, Algoroc; "Safely detonate Marauder
      Mines"): activate spell 1817 (Generic Quest Spell, Activate only; Creature2 cast time 2 s, "Detonating
      Mine"), then "Q4544 - Mine Disarm Explosion - Gallow" 26443 (2 s cast, telegraph 2298). The pairing
      follows the Exile Mine's: Jabbithole lists Detonate 26440 and 26443 as the Marauder Mine's two
      abilities, the fluff is this quest's own, and the mines' challenge in the same place, "Minefield
      Mayhem" (114), reads "Detonate mines and avoid the blast damage", which the 2 s circle allows and the
      instant 26440 would not. 26443 has no DespawnUnit row: the spent mine leaves the player's view when
      the explosion ends (`Zone.Instance` hides a used unit once its own cast is over).
    * **Munitions Cache** 19755, "Fire and Forget" (5021, Gallow Fields, Algoroc; "Sabotage Munitions
      Caches"): activate spell 1817 too, then the quest's own explosion, "[HAZARD] Q5021 - Knock Back" 28157
      (named "Explosion": 3 s cast with a circle of 6 m, then a push, 3 % of the maximum health, a knockdown
      and DespawnUnit on its caster). The mines' visual 26537 is not cast: it is the other quest's.

  Nothing in the tables casts 26537, 26443, 30675 or 28157 from the activation (no effect row of the activate
  spells names them): the objects' own scripts did. Logs `[DisarmedMine]`.
  """
  use BezgelorWorld.Script, creature: [24_251, 16_718, 19_755]

  require Logger

  # "Q4544 - Detonate Mine - Fluff", the visual of a mine going off.
  @fluff 26_537
  @mines [24_251, 16_718]

  # Creature2 id => its explosion (Spell4).
  @explosions %{24_251 => 30_675, 16_718 => 26_443, 19_755 => 28_157}

  @doc "The explosion a used mine or cache of `creature_id` casts at itself."
  def disarm_explosion(creature_id), do: Map.fetch!(@explosions, creature_id)

  @impl true
  def on_activate(player, %{creature_id: creature_id}, :activate, _ctx)
      when is_map_key(@explosions, creature_id) do
    Logger.info("[DisarmedMine] #{Map.get(player, :name)} sets off #{creature_id}")
    fluff = if creature_id in @mines, do: [{:cast, :self, @fluff, :self}], else: []
    fluff ++ [{:cast, :self, disarm_explosion(creature_id), :self}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
