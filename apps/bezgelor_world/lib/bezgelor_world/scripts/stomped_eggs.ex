defmodule BezgelorWorld.Scripts.StompedEggs do
  @moduledoc """
  The eggs two pairs of quests have the player squash with their boots: walking over one breaks it.

    * Derelict Silo Egg (Creature2 27378), "Decontamination Protocol: Sterilize" (6157 objective 9382, 6461
      objective 9969), Farside, Derelict Silo E23: fifty of them.
    * Squirg Egg (24352), "Walking on Eggshells" (5536 objective 8282, 5723 objective 8538), Whitevale, Squirg
      Cave: forty of them.

  Both have the same model, no activate spell and no prompt, so the client offers nothing to press, and it lets
  nobody click a Derelict Silo Egg (uiFlags 0xA0). The quests' own words say how it is done: the player is told to
  stomp on the eggs, and has dirty boots at the hand-in. A player who comes within `stomp_range/0` of a living egg
  kills it (`{:hurt, :self, amount, player}`: the kill path, as a blow would), so the objective counts the kill
  (`BezgelorWorld.Quest.ObjectiveRules`), and the egg comes back after its spawn's respawn time. A player who
  stands still where an egg comes back does not break it: only coming into the range does.

  A step is not a fight: an egg broken under a boot gives the quest's credit, and neither loot nor kill experience.

  Derived: that a walk breaks them (the quests' texts). Designed: the range, that of the Xenobite Eggs
  (`BezgelorWorld.Scripts.ColdburrowXenobiteEggs`), and no reward but the credit. docs/design/designed-values.md, "The eggs a player stomps".
  Logs `[StompedEggs]`.
  """
  use BezgelorWorld.Script, creature: [24_352, 27_378], range: 2.0

  require Logger

  # More than any egg's health: one step breaks it.
  @stomp 1_000_000

  @doc "How close a player comes to break an egg (m)."
  def stomp_range, do: 2.0

  @impl true
  def on_enter_range(%{guid: player} = p, _ctx) do
    if Map.get(p, :alive?, true) do
      Logger.debug("[StompedEggs] #{player} broke an egg")

      # (the kill is settled within `:hurt`; the flags must not stay on the egg that comes back)
      [
        {:set_flags, :self, %{no_loot: true, no_experience: true}},
        {:hurt, :self, @stomp, player},
        {:clear_flags, :self, [:no_loot, :no_experience]}
      ]
    else
      :ok
    end
  end
end
