defmodule BezgelorWorld.Scripts.ObjectPanels do
  @moduledoc """
  Shows an object's story panel to the player who used it (`BezgelorWorld.ObjectPanels`, whose record of the object is
  the script's `args`), as the use's cast ends. A talk with it, which has no cast, shows the panel too: "Into the Woods"
  (6649) asks to talk to Radiant Scout Bagum, whose panel is his last words. The panel of a record with
  `only_on_quest` is shown only to a player who has one of its quests accepted or achieved. Bound by
  `BezgelorWorld.Script.Registry`.

  The panel before it is closed first (`ServerStoryPanelHide`): without that the client closes the new one when the old
  one's time is up. In the recordings each sign's panel stays for its 10 s or until the next.
  """
  use BezgelorWorld.Script

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerStoryPanelHide}

  # QuestState accepted and achieved.
  @in_log [1, 2]

  @impl true
  def on_activate(%{guid: player}, _unit, kind, ctx)
      when kind in [:activate, :plain, :interact] do
    %{text_id: text, window: window, duration_ms: ms, style: style, quests: quests, only_on_quest: only?} = args(ctx)

    if only? and not Enum.any?(quests, &(quest_state(ctx, player, &1) in @in_log)) do
      :ok
    else
      panel = ServerStoryPanelCustomShow.new(window, text, duration_ms: ms, style: style)
      [{:packet, player, %ServerStoryPanelHide{}}, {:packet, player, panel}]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
