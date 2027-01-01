defmodule BezgelorWorld.Scripts.CorneredPrey do
  @moduledoc """
  "Cornered Prey" (Quest2 3160, Western Deradune; GitHub #923): "Use the detonator from a safe distance" (QuestObjective
  4115, ActivateEntity with no `data` and no TargetGroup, marker 41108 above Jagged Rock Cove). Spell4 7622 "Q3160 -
  Detonate Explosives - Quest Self Signal" is the detonator: a RavelSignal to retail's script, granted by no table. With
  nothing to use, the step was a place, and coming near the marker set the charges off.

  `BezgelorWorld.Quest.Abilities` puts the detonator on the tracker for the step (`@designed_casts`), and a cast of it does
  the step. Designed (docs/design/designed-values.md, "Cornered Prey's detonator"): a safe distance is `safe/0` from the
  ship, and the detonator reaches `reach/0`. Closer or farther away the player is told so.
  """
  use BezgelorWorld.Script, spell: [7622], objectives: [4115]

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @quest 3160
  @step 4115
  @accepted 1
  # WorldLocation2 6930, the middle of the Exile ship, with a radius of 19.3 m around it and its engines.
  @ship {-5686.8, -999.3, 120.7}
  @safe 30.0
  @reach 150.0

  @too_near "You are too close to the Exile Ship. Detonate the charges from a safe distance."
  @too_far "The detonator does not reach the Exile Ship in Jagged Rock Cove from here."

  @doc "How far from the ship the charges can be set off (m)."
  def safe, do: @safe

  @doc "How far the detonator reaches (m)."
  def reach, do: @reach

  @impl true
  def on_cast(player, _spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         %{position: at} <- Context.player(ctx, player) do
      case Context.distance(at, @ship) do
        away when away < @safe -> [{:packet, player, ServerChat.system(@too_near)}]
        away when away > @reach -> [{:packet, player, ServerChat.system(@too_far)}]
        _ -> [{:advance_objective, player, @step, 1}]
      end
    else
      _ -> :ok
    end
  end
end
