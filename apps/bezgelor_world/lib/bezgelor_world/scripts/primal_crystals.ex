defmodule BezgelorWorld.Scripts.PrimalCrystals do
  @moduledoc """
  The primal crystals of Tanglevine Village (Farside, world 1421), for "Power Denied" (Quest2 7728, Exile) and
  "Cut Off the Source" (7729, Dominion): two Focus, two Power and two Life Crystals.

  The crystal a player sees is a prop of the client's map with two units: the harvest unit that is broken (38425, 38445,
  38446), which has no model of its own, and the prop's (38448, 38449, 38450; `designed_scenery.json`), by which the
  client shows it whole or broken by the player's own quest step (its animation priority, Prerequisites 14832 to 14834).

  A player with the step still to do who comes near gets Researcher Shanov's call and the crystal's "Aligned" buff, a
  column of light in its colour, and loses the buff on the way out ([Kirsti, Let's Play WildStar Part
  76](https://www.youtube.com/watch?v=4euUaA8luac&t=1689)). The texts are no CommunicatorMessages rows. The range is
  derived from the recording (docs/design/designed-values.md, Quests). No recording shows the Dominion quest: it is
  taken to play the same, with the three calls the client has for its own giver, Biologist Dekari (a guess).
  """
  use BezgelorWorld.Script, creature: [38_448, 38_449, 38_450], range: 25.0

  alias BezgelorWorld.Script.Context

  @accepted 1
  # The count of each step: progress is 0 or this, but for a quest begun when a crystal gave one fragment.
  @fragments 10

  # The quests that break them, and who calls.
  @quests [{7728, 37_897}, {7729, 37_898}]

  # By the crystal seen: the index of its step, its buff and the call for each quest.
  @crystals %{
    38_448 => %{step: 0, buff: 45_028, calls: %{7728 => 407_138, 7729 => 407_899}},
    38_449 => %{step: 1, buff: 45_029, calls: %{7728 => 407_156, 7729 => 407_897}},
    38_450 => %{step: 2, buff: 45_030, calls: %{7728 => 407_155, 7729 => 407_898}}
  }

  @impl true
  def on_enter_range(%{type: :player, guid: player}, ctx) do
    crystal = crystal(ctx)

    case Enum.find(@quests, fn {quest, _caller} -> on_step?(ctx, player, quest, crystal.step) end) do
      {quest, caller} ->
        [
          {:talking_head, player, {:text, crystal.calls[quest], caller}},
          {:apply_aura, player, crystal.buff}
        ]

      nil ->
        :ok
    end
  end

  def on_enter_range(_entity, _ctx), do: :ok

  @impl true
  def on_exit_range(%{type: :player, guid: player}, ctx),
    do: [{:remove_aura, player, crystal(ctx).buff}]

  def on_exit_range(_entity, _ctx), do: :ok

  defp crystal(ctx), do: Map.fetch!(@crystals, owner(ctx).creature_id)

  defp on_step?(ctx, player, quest, step) do
    Context.quest_state(ctx, player, quest) == @accepted and
      Enum.at(Context.quest_objectives(ctx, player, quest) || [], step, 0) < @fragments
  end
end
