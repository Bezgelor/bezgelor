defmodule BezgelorProtocol.Packets.World.ServerStoryPanelHide do
  @moduledoc """
  ServerStoryPanelHide (0x0759): the client closes its story panels of every kind (the StoryPanel add-on,
  `StoryPanelDialog_Hide`) and stops their timers. No payload.

  Sent before an object's panel (`BezgelorWorld.Scripts.ObjectPanels`), which can follow another within that one's
  time: the add-on forgets the timer of a panel that is replaced without stopping it, so that timer closes the new
  panel (seen in the client: a panel 5 s after another of 10 s was gone after 5 s, in three tries of three, and stayed
  its 10 s after this message, in two of two).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  defstruct []

  @type t :: %__MODULE__{}

  @impl true
  def opcode, do: :server_story_panel_hide

  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end
