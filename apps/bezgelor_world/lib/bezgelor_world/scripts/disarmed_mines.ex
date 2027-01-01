defmodule BezgelorWorld.Scripts.DisarmedMines do
  @moduledoc """
  Quest mines that go off once the player has disarmed (or detonated) them: as the activation ends the
  mine casts, at itself and together, "Q4544 - Detonate Mine - Fluff" 26537 (the mine's visual) and its
  own Disarm Explosion, whose cast shows the red circle the player has to step out of before it knocks
  back (ForcedMove), damages and debuffs (Proxy 40192) the units in it.

    * **Exile Mine** 24251, "Beware of Mines and Scrabions" (5593, and 5595): activate spell 42303 (2 s,
      Activate, QuestAdvanceObjective for both quests, SetBusy 6 s), then "Q5593 - Mine Disarm Explosion"
      30675 (5 s cast; it also knocks down for 3.5 s and despawns the mine, DespawnUnit, which comes back by
      its spawn's respawn). Both spells were cast 2.0 s after the disarm began (three disarms on record). One that
      a player steps on goes off by itself (30674, `BezgelorWorld.Zone.Hazards`).
    * **Marauder Mine** 16718, "Sweep and Clear" (4544, Tremor Ridge, Algoroc; "Safely detonate Marauder
      Mines"): activate spell 1817 (Generic Quest Spell, Activate only; Creature2 cast time 2 s, "Detonating
      Mine"), then "Q4544 - Mine Disarm Explosion - Gallow" 26443 (2 s cast, telegraph 2298). The pairing
      follows the Exile Mine's: Jabbithole lists Detonate 26440 and 26443 as the Marauder Mine's two
      abilities, the fluff is this quest's own, and the mines' challenge in the same place, "Minefield
      Mayhem" (114), reads "Detonate mines and avoid the blast damage", which the 2 s circle allows and the
      instant 26440 would not. 26443 has no DespawnUnit row: the spent mine leaves the player's view when
      the explosion ends (`Zone.Instance` hides a used unit once its own cast is over).

  Nothing in the tables casts 26537, 26443 or 30675 from the activation (no effect row of the activate
  spells names them): the mines' own scripts did. Logs `[DisarmedMine]`.
  """
  use BezgelorWorld.Script, creature: [24_251, 16_718]

  require Logger

  @fluff 26_537

  # Creature2 id => its Disarm Explosion (Spell4).
  @explosions %{24_251 => 30_675, 16_718 => 26_443}

  @doc "The spell a disarmed mine of `creature_id` casts at itself."
  def disarm_explosion(creature_id), do: Map.fetch!(@explosions, creature_id)

  @impl true
  def on_activate(player, %{creature_id: creature_id}, :activate, _ctx)
      when is_map_key(@explosions, creature_id) do
    Logger.info("[DisarmedMine] #{Map.get(player, :name)} sets off mine #{creature_id}")
    [{:cast, :self, @fluff, :self}, {:cast, :self, disarm_explosion(creature_id), :self}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
