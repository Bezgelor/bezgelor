defmodule BezgelorWorld.Scripts.ArboretumCheckIn do
  @moduledoc """
  The Arboretum (8804) ends with a check-in with Queen Myala (TalkTo 15808)
  before the hand-in to Victor. Only the player who finishes that step hears
  her thanks. Loading an already achieved quest has no previous state.
  """
  use BezgelorWorld.Script, map: 990

  alias BezgelorProtocol.Packets.World.ServerStoryTextUnit
  alias BezgelorWorld.Interaction
  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2
  @myala 27_730
  @thanks 426_910

  @impl true
  def on_quest_state_change(player, 8804, @achieved, @accepted, ctx) do
    for queen <- Context.living(ctx, @myala),
        Interaction.within_reach?(player.position, queen.position),
        not Context.unseen?(ctx, player.guid, queen.guid),
        do: {:packet, player.guid, %ServerStoryTextUnit{unit_id: queen.guid, text_id: @thanks}}
  end

  def on_quest_state_change(_player, _quest_id, _new, _old, _ctx), do: :ok
end
