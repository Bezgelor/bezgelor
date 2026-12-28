defmodule BezgelorWorld.Zone.HouseBar do
  @moduledoc """
  The house's own action bar (Landscape, Remodel, Crate, Vendor, List, Edit mode and Escape), as a residence's zone
  keeps it for each player.

  `BezgelorWorld.Housing.Login` sends the bar once, with the map entry, to everybody who enters: the owner and their
  visitors. It stands in the FloatingSpellBar slot (7), and so does the bar of an ActionBarSet aura whose slot word
  is 0: the Training Grounds' workbench and computer, the Tiki Lounge's bell and board, the Wishing Well, a
  challenge's. The client shows one bar in a slot, so the end of such an aura must give the slot back to the house's
  bar, not hide it (GitHub #3387).

  The zone notes in the player's info (`:house_bar`) that the bar is up when they enter a residence (`entered/1`),
  and forgets it as they leave (`left/1`), before anything takes their auras off: a player on their way out is sent
  no house bar. The bar is the last of the sources of the slot: whatever else holds the slot is shown over it.
  """

  alias BezgelorProtocol.Packets.World.Housing.ServerShowActionBar

  # The packet's defaults are the bar the map entry sends.
  @bar %ServerShowActionBar{}
  @slot @bar.shortcut_set
  @set @bar.shortcut_set_id

  @doc "The player is in a residence: the house's bar is up."
  @spec entered(map()) :: map()
  def entered(info), do: Map.put(info, :house_bar, true)

  @doc "The player is leaving."
  @spec left(map()) :: map()
  def left(info), do: Map.delete(info, :house_bar)

  @doc "The ActionBarShortcutSet that ShortcutSet slot `slot` goes back to when it is free: the house's in a residence, or 0 (hidden)."
  @spec under(map() | nil, non_neg_integer()) :: non_neg_integer()
  def under(%{house_bar: true}, @slot), do: @set
  def under(_info, _slot), do: 0
end
