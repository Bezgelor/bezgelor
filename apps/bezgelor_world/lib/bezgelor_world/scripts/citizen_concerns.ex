defmodule BezgelorWorld.Scripts.CitizenConcerns do
  @moduledoc """
  The City Hall Delivery crate (Creature2 25284) applies Carrying Rakon's Crate
  (Spell4 31098), an aura with no expiry. Remove it when Citizen Concerns is
  successfully turned in.

  The crate is a bomb (the text of a later quest in the area, 5662: Rakon was paid "to deliver an
  explosive crate to City Hall"). When the delivery, the quest's last step, is done, the player
  casts the quest's own spell on itself: Spell4 31105 "Q3751_Knockdown", a knockdown of 6 s with no
  damage. The spell is the client's; no source says when it was cast, so the moment is ours
  (GitHub #2061). Only the step itself does it: a player who enters the world with the quest
  Achieved comes from no state.
  """
  use BezgelorWorld.Script, quest: 3751

  @accepted 1
  @achieved 2
  @completed 3
  @carry_spell 31_098
  @explosion 31_105

  @impl true
  def on_quest_state_change(%{guid: guid}, 3751, @achieved, @accepted, _ctx),
    do: [{:apply_aura, guid, @explosion}]

  def on_quest_state_change(%{guid: guid}, 3751, @completed, _old, _ctx),
    do: [{:remove_aura, guid, @carry_spell}]

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
