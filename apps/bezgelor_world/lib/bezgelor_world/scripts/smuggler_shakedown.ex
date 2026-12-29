defmodule BezgelorWorld.Scripts.SmugglerShakedown do
  @moduledoc """
  "Smuggler Shakedown" (Quest2 5134, Whitevale): the Smuggler's Strongbox (Creature2 21918) on Smuggler Razok's ship. In a
  recording of the live game (https://www.youtube.com/watch?v=dW2jEQ4te-E&t=2167) its lock done, the step is, and
  LocalizedText 187510 comes at once in the small window at the left, for 5 s (the client writes a story panel's text in the
  chat too, as [Datachron]), and the box stays there. No row of the client's StoryPanel has the text.

  The skyboats that go to the ship and back are `BezgelorWorld.Zone.Platforms`'.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context

  # QuestState: accepted, and achieved (the use is counted before this hears of it).
  @on_quest [1, 2]
  @quest 5134
  @strongbox 21_918
  @opened 187_510
  @opened_ms 5_000

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @strongbox, guid: box}, :activate, ctx) do
    if Context.quest_state(ctx, guid, @quest) in @on_quest,
      do: [
        {:keep_used, guid, box},
        {:packet, guid,
         ServerStoryPanelCustomShow.new(:default, @opened, duration_ms: @opened_ms)}
      ],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
