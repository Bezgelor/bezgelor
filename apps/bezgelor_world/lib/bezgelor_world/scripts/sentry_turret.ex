defmodule BezgelorWorld.Scripts.SentryTurret do
  @moduledoc """
  "We Built This Sentry" (8574, Dominion, and 8984, Exile): the Turret Control Board, the quest's last step, brings the
  Eldan sentry turret in, which the player sees as a cinematic (`BezgelorWorld.Cinematic.SentryTurret`). It plays as the
  quest goes from Accepted to Achieved, and handing the quest in or resetting it does not play it.
  """
  use BezgelorWorld.Script, map: 1061

  @quests [8574, 8984]
  @accepted 1
  @achieved 2

  @impl true
  def on_quest_state_change(%{guid: guid}, quest, @achieved, @accepted, _ctx)
      when quest in @quests,
      do: [{:cinematic, guid, BezgelorWorld.Cinematic.SentryTurret}]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok
end
