defmodule BezgelorWorld.Scripts.LucyTheEquivar do
  @moduledoc """
  "An Equivar Named Lucy" (Quest2 5552, Auroria): the player finds Bilvus's equivar Lucy on Greystone Hill
  and rides her back to Camp Reclamation, as the quest's summary says ("rode her back to Camp Reclamation").

  From the client data: Lucy on the hill is Creature2 25455 (objective 0, use her), out of view once that
  step is done; Lucy to ride is 13054, "Q5552 - Quest Mount", on UnitVehicle 192, and Prerequisite 3543 asks for
  the quest accepted and the player on 13054. No spell summons 13054, so the script does.

    * Using Lucy puts the player on 13054, off a mount of their own first.
    * The ride ends when the quest is no longer Accepted: at the camp (objective 1, WorldLocation2 9588), or
      when the quest is given up.
    * She is an ordinary mount otherwise: a hit, a cast or the mount key take the player off her. She is gone
      then and the rest is on foot; the camp counts all the same.

  Choices of ours (docs/design/designed-values.md, "Lucy the equivar"). Her bar (ActionBarShortcutSet
  224: Spell4 31104 "Calm Your Mount", 1527 dismount) is not shown: what frightened her on the way, and so
  what calming did, is in no source.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 5552
  @accepted 1
  @find_her 0
  @mount 13_054

  @impl true
  def on_objective_update(%{guid: guid}, @quest, @find_her, progress, ctx) when progress >= 1 do
    if Context.quest_state(ctx, guid, @quest) == @accepted,
      do: [{:ride, guid, @mount}],
      else: []
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, @accepted, _ctx) when new != @accepted,
    do: [{:end_ride, guid, @mount}]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok
end
