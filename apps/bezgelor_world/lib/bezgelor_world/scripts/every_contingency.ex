defmodule BezgelorWorld.Scripts.EveryContingency do
  @moduledoc """
  Every Contingency (Quest2 5372, Dominion, Whitevale; GitHub #4212): "Use the Sensor Array to locate Colonel Phelan in
  Murmurwood Forest" (QuestObjective 7913, marker WorldLocation2 26334, 227 m). The step's unit is an invisible emitter
  that nothing can use, so the step was done on entering the forest.

  The client has the array: Spell4 29701 "Q5372 - Activate Sensor Array - Self Signal" (2 s cast, 9 s cooldown), a Fluff
  and a RavelSignal for retail's script, granted by no table. `BezgelorWorld.Quest.Abilities` puts it on the tracker
  for the step (`@designed_casts`), and a cast of it inside the step's marker while the quest is accepted does the step.
  Designed (docs/design/designed-values.md, "Quest abilities").
  """
  use BezgelorWorld.Script, spell: [29_701]

  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context

  @quest 5372
  @accepted 1
  # WorldLocation2 26334, Murmurwood Forest (world 51).
  @forest {2710.6, -960.2, -669.4}
  @radius 226.9

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at} <- Context.player(ctx, player),
         true <- Context.distance(at, @forest) <= @radius,
         objective when is_integer(objective) <- Abilities.designed_cast_objective(spell4_id) do
      [{:advance_objective, player, objective, 1}]
    else
      _ -> :ok
    end
  end
end
