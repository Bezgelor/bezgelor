defmodule BezgelorWorld.Scripts.ArboretumCheckIn do
  @moduledoc """
  Both versions of The Arboretum end with a check-in with Queen Myala
  before the hand-in to Victor. She inspects the mushrooms for Mordesh
  players (7499) and thanks other players for helping the Mordesh (8804).
  Only the player finishing the step gets the reply. Loading an already
  achieved quest has no previous state.
  """
  use BezgelorWorld.Script, map: 990

  alias BezgelorProtocol.Packets.World.ServerStoryTextUnit
  alias BezgelorWorld.Interaction
  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2
  @myala 27_730
  @replies %{7499 => 469_990, 8804 => 426_910}

  @impl true
  def on_quest_state_change(player, quest, @achieved, @accepted, ctx)
      when is_map_key(@replies, quest) do
    reply = @replies[quest]

    for queen <- Context.living(ctx, @myala),
        Interaction.within_reach?(player.position, queen.position),
        not Context.unseen?(ctx, player.guid, queen.guid),
        do: {:packet, player.guid, %ServerStoryTextUnit{unit_id: queen.guid, text_id: reply}}
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
