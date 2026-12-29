defmodule BezgelorWorld.Scripts.TechCacheClues do
  @moduledoc """
  The clues to the codes of "Batteries Not Included" (quest 9585, the Corrupted Laboratory's; GitHub #1020), whose second
  step opens three Tech-Caches of Grimvault. Two of them and the Teleport Console to the third have a keypad
  (ClientSideInteraction 1139, 1148 and 1149; the client checks the code). "Analyzing" a clue (its activate spell is the
  generic 1817, which does nothing by itself) tells the player what it says:

    * a Code Fragment (63737): "TRANSMIT: NQEN", 6736 on a telephone's keys: Tech-Cache Alpha;
    * a Code Fragment (63741): "SPECTRAL SUM", four greens whose twelve colour values add up to 1206: the console;
    * a Code Fragment (63740): "SEQUENCE PROGRESSIVE CRYSTAL CODED", with four crystals named 2, 12, 72 and 432, each six
      times the one before, so 2592: Tech-Cache Omega;
    * the Adventurer's Notes (63739): somebody who found the console and one digit of its four.

  The lines are the client's (LocalizedText), and no table says which unit has which: they are matched here by what they
  say (docs/design/designed-values.md, "The clues of Batteries Not Included"). A fragment's line is a whisper, which stays in
  the chat while the keypad is open; the notes are a paper panel. Research:
  `docs/research/2026-12-23-housing-useful-plugs.md`.
  """
  use BezgelorWorld.Script, creature: [63_737, 63_739, 63_740, 63_741]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow

  @fragments %{63_737 => 596_843, 63_740 => 596_879, 63_741 => 596_880}
  @notes 63_739
  @notes_text 596_881
  @notes_ms 20_000

  @doc "What each Code Fragment says (creature => LocalizedText)."
  def fragments, do: @fragments

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @notes}, kind, _ctx)
      when kind in [:activate, :plain],
      do: [
        {:packet, player,
         ServerStoryPanelCustomShow.new(:default, @notes_text, duration_ms: @notes_ms, style: 1)}
      ]

  def on_activate(%{guid: player}, %{creature_id: fragment, guid: unit}, kind, _ctx)
      when is_map_key(@fragments, fragment) and kind in [:activate, :plain],
      do: [{:whisper, unit, player, {:text_id, @fragments[fragment]}}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
