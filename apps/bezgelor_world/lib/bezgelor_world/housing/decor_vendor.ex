defmodule BezgelorWorld.Housing.DecorVendor do
  @moduledoc """
  Vendor Deckard on a residence's arrival platform: the housing decor, the FABkits and the items that unlock a plug or
  a remodel option that no source tells of, for renown. Pure.

  ## The client

  Creature2 26949 "Vendor Deckard" is described as a vendor of housing decorations, and greets a player with an offer
  to buy something for their house (text 234303). Its display is its Creature2DisplayGroup's only one (23925). No source shows where
  it stood or that it was ever placed.

  ## Ours

  That it stands at home, what it sells and the prices (`BezgelorData.DecorSources`, `decor_vendors.json`;
  docs/design/designed-values.md, "Housing decor sources" and "Housing plug and remodel sources"), and the spot: on the platform's floor, 3.7 m beside the
  renown vendor's stand (`BezgelorWorld.Housing.RenownVendor`) and facing as it does, 5 m from the arrival point and
  out of reach of the exit teleporter and the holiday microphone. It is shown to both factions.
  """

  @creature 26_949
  @display_info 21_338
  # "Friendly To All" (Faction2), as the traders of the home plugs.
  @faction 219
  @position [1578.3, -707.93, 1322.4]
  @yaw 1.999

  @doc "The vendor's Creature2 id."
  @spec creature_id() :: pos_integer()
  def creature_id, do: @creature

  @doc "Its definition for `Zone.Creatures.spawn_dynamic/2`."
  @spec spawn_def() :: map()
  def spawn_def do
    %{
      entity_type: 0,
      creature_id: @creature,
      position: @position,
      rotation: {@yaw, 0.0, 0.0},
      area_id: 0,
      display_info: @display_info,
      outfit_info: 0,
      faction1: @faction,
      faction2: @faction,
      respawn_time_ms: 0,
      designed: true,
      housing: %{kind: :decor_vendor}
    }
  end
end
