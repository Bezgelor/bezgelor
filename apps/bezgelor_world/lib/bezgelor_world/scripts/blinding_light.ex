defmodule BezgelorWorld.Scripts.BlindingLight do
  @moduledoc """
  "Blinding Light" (Quest2 6882, Ellevar; GitHub #2747): the player beats Calidor Antevian in the
  Recombination Chamber and goes to leave by the Exit Teleporter Panel (Creature2 33443, objective
  12812). Using it plays Calidor's augmentation (`BezgelorWorld.Cinematic.CalidorsAugmentation`, GC065) to
  that player, as a retail recording shows, and lights the Exit Teleporter beside it (33884, its look under
  prerequisite 12104, this step done), which the player walks onto to leave (`objective_teleports.json`,
  `BezgelorWorld.Zone.PortalPads`).

  It plays when the step is done in a quest the player holds, so once: a quest completed by other means, or
  one that comes back from the database, does not play it.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Cinematic.CalidorsAugmentation
  alias BezgelorWorld.Script.Context

  @quest 6882
  @accepted 1
  @panel_step 2

  @impl true
  def on_objective_update(%{guid: guid}, @quest, @panel_step, progress, ctx) when progress >= 1 do
    if Context.quest_state(ctx, guid, @quest) == @accepted,
      do: [{:cinematic, guid, CalidorsAugmentation}],
      else: []
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok
end
