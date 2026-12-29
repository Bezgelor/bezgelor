defmodule BezgelorWorld.Scripts.NoRefunds do
  @moduledoc """
  No Refunds (Quest2 6779, Ellevar, Glitterfur Caravan; GitHub #1725): after "Speak to Watti Mozz",
  four steps "Use Prototype Veggie Cannon N.0 to shoot veggies at the target near Glitterfur Caravan"
  (QuestObjective 10594-10597, sequential). Each prototype is a Spell4 no table grants (34887 2.0,
  35581 3.0, 35582 4.0, 35627 5.0, "Prototype Veggie Cannon N.0 - Q6779"), cast behind InSubZone 330,
  whose effects are a RavelSignal to retail's server script (and, for 4.0 and 5.0, the shot's Proxy
  missile): what counted the step was that script.

  `BezgelorWorld.Quest.Abilities` puts each prototype on the tracker for its step; a cast of it while
  the step is open does the step. The target the steps name (Creature2 31716 "Veggie Cannon Marker -
  Personal Phase - Q6779") has no captured spawn; a designed one stands on the steps' marker (GitHub #2807),
  and the cast needs no target. Designed
  (docs/design/designed-values.md, "Quest abilities").
  """
  use BezgelorWorld.Script, spell: [34_887, 35_581, 35_582, 35_627]

  alias BezgelorWorld.Quest.Abilities
  alias BezgelorWorld.Script.Context

  @quest 6779
  @accepted 1

  @impl true
  def on_cast(player, spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         objective when is_integer(objective) <- Abilities.designed_cast_objective(spell4_id) do
      [{:advance_objective, player, objective, 1}]
    else
      _ -> :ok
    end
  end
end
