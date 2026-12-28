defmodule BezgelorWorld.Housing.RenownVendor do
  @moduledoc """
  The renown vendor on a residence's arrival platform: a hologram on the stand
  opposite the exit teleporter, there without any plug. Pure.

  ## Retail

  Creature2 68423 "Sergeant Syrrus" ("Social - Housing Exile Renown Vendor") and
  68424 "Agent Tetch" ("Social Housing Renown Dominion") are the housing copies of
  the capitals' renown vendors (51882 in Thayd, 40534 in Illium): the same name,
  display, outfit and vendor affiliation. Two recordings of housing tours show one on
  the platform: Tetch in red with the nameplate "Agent Tetch <Renown Vendor>"
  (January 2016), and a blue one whose name cannot be read (February 2016).

  Each is for one faction: the visibility prerequisites (19 and 18) are BaseFaction
  equal to 167 and 166. Both stand at the same spot, and a player is shown the one
  of its own faction (`BezgelorWorld.Zone.HousingVendor`).

  The hologram is the creature's client action set (1973 blue, 1750 red), sent as
  its creation effects (`BezgelorData.CreatureVisualEffects`).

  ## Derived

  The spot is the client map's own: the sky plot (world 1229) has one hologram
  stand (`PRP_Machinery_Generic_Holostation_000`) on the platform, at (1578.64,
  -708.31, 1326.06). The vendor stands on its top, 1.32 m up, facing as the stand
  does (toward the plot), as the recordings show. See
  `docs/design/designed-values.md`, "Housing".
  """

  @exile 167
  @dominion 166

  # The holostation's place in the map, with the height of its top at its centre, and its yaw.
  @position [1578.64, -706.99, 1326.06]
  @yaw 1.999

  # Display, outfit and faction are those of the capitals' captured spawns, which the Creature2 rows share.
  @vendors [
    %{
      creature_id: 68_423,
      player_faction: @exile,
      display_info: 32_799,
      outfit_info: 9902,
      faction: 171
    },
    %{
      creature_id: 68_424,
      player_faction: @dominion,
      display_info: 28_454,
      outfit_info: 9269,
      faction: 170
    }
  ]

  @doc "The vendors as `{player_faction, spawn_def}`: the faction that sees it, and its definition for `Zone.Creatures.spawn_dynamic/2`."
  @spec spawn_defs() :: [{pos_integer(), map()}]
  def spawn_defs do
    for v <- @vendors do
      {v.player_faction,
       %{
         entity_type: 0,
         creature_id: v.creature_id,
         position: @position,
         rotation: {@yaw, 0.0, 0.0},
         area_id: 0,
         display_info: v.display_info,
         outfit_info: v.outfit_info,
         faction1: v.faction,
         faction2: v.faction,
         respawn_time_ms: 0,
         designed: true,
         housing: %{kind: :renown_vendor}
       }}
    end
  end
end
