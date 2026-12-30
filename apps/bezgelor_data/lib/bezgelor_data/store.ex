defmodule BezgelorData.Store do
  @moduledoc """
  ETS-backed storage for game data.

  Each data type gets its own ETS table for fast concurrent reads.
  Data is loaded at application startup from ETF files (compiled from JSON).

  ## Concurrency Model

  This module uses ETS (Erlang Term Storage) for storing static game data.
  The concurrency model is designed for a write-once, read-many pattern:

  ### Table Configuration

  All ETS tables are created with the following options:
  - `:named_table` - Tables are accessible by name globally
  - `:set` - Each key has at most one entry (O(1) lookup)
  - `:public` - Any process can read from the tables
  - `read_concurrency: true` - Optimized for concurrent reads

  ### Write Safety

  Writes are only performed during application startup by the Store GenServer.
  No writes should occur after initialization is complete. This is safe because:

  1. **Single Writer**: Only the Store GenServer writes to tables during `init/1`
  2. **Atomic Writes**: ETS inserts are atomic per-row
  3. **No Updates**: Data is static and never modified after loading

  ### Read Safety

  Reads are safe from any process at any time:

  1. **Concurrent Reads**: ETS supports unlimited concurrent readers
  2. **No Locks**: `read_concurrency: true` eliminates reader locks
  3. **No Copying**: Data is read directly from shared ETS storage

  ### Thread Safety Guarantees

  - `:ets.lookup/2` is always safe for concurrent access
  - `:ets.insert/2` is atomic per-row
  - No coordination needed between readers
  - Writers are serialized through the GenServer (startup only)

  ### Performance Characteristics

  - Read: O(1) for direct key lookup
  - Read: O(n) for full table scans (via `:ets.tab2list/1`)
  - Memory: Data stored once, shared across all processes
  - No garbage collection pressure from read operations
  """

  use GenServer

  require Logger

  alias BezgelorData.{AddedCreations, Compiler, DataDir}

  @tables [
    :creatures,
    :creatures_full,
    :zones,
    :spells,
    :items,
    :item_types,
    :creation_armor_sets,
    :texts,
    # Housing (client tables, BezgelorData.Housing)
    :housing_decor_info,
    :housing_plot_info,
    :housing_plot_types,
    :housing_plug_items,
    :housing_property_info,
    :housing_residence_info,
    :housing_wallpaper_info,
    :housing_contribution_info,
    :housing_neighborhood_info,
    :housing_map_info,
    :housing_decor_limit_categories,
    :housing_decor_types,
    :housing_builds,
    :item_housing_decor,
    :character_titles,
    :character_title_categories,
    # Tradeskills, crafting and gathering (client tables, BezgelorData.Tradeskills)
    :tradeskills,
    :tradeskill_tiers,
    :tradeskill_schematics,
    :tradeskill_additives,
    :tradeskill_catalysts,
    :tradeskill_catalyst_orderings,
    :tradeskill_talent_tiers,
    :tradeskill_bonuses,
    :tradeskill_harvesting_infos,
    :tradeskill_materials,
    :tradeskill_material_categories,
    :tradeskill_proficiencies,
    :tradeskill_achievement_rewards,
    :item_tradeskill,
    :tradeskill_creatures,
    # Public events (client tables)
    :public_events,
    :public_event_objectives,
    :public_event_teams,
    :public_event_votes,
    :public_event_depots,
    :public_event_custom_stats,
    :public_event_bomb_deployments,
    :public_event_gather_resources,
    :public_event_virtual_item_depots,
    :virtual_items,
    :mythic_affixes,
    # PvP data
    :warplot_plugs,
    # The hoverboard speed pads and holorings, and the boost each casts (designed)
    :speed_pads,
    :kill_reputation_places,
    # The taxi vehicle a flight-path taxi seats the player in (designed)
    :taxi_vehicles,
    # The route each quest vehicle flies with its rider (derived, designed)
    :vehicle_routes,
    # The escort and tour objectives and the routes their units walk (derived, designed)
    :escort_routes,
    # Designed changes to single Spell4Effects rows (merged in get_spell4_effects/1)
    :spell_effect_overrides,
    # Spawn data
    :creature_spawns,
    # Quest data (extracted from client)
    :quests,
    :quest_objectives,
    :quest_rewards,
    :quest_categories,
    :quest_hubs,
    # Quest-gated items nothing supplies, by the quest that makes them usable
    :quest_activation_items,
    # The creature that drops a quest's starter item, by creature (designed)
    :quest_starter_drops,
    # The creatures that drop a CollectItem objective's item beyond its TargetGroup, by creature (designed)
    :collect_drops,
    # The items a creature drops that no table names, by creature (designed)
    :creature_item_drops,
    # What a housing decor chest gives when opened, by chest item (reference and derived)
    :decor_chests,
    # NPC/Vendor data
    :npc_vendors,
    :vendor_inventories,
    :creature_affiliations,
    # Dialogue data
    :gossip_entries,
    :gossip_sets,
    # Achievement data
    :achievements,
    :achievement_categories,
    :achievement_checklists,
    # Path data
    :path_missions,
    :path_episodes,
    :path_rewards,
    # Path levels and the targets of kill/activate path missions (client tables)
    :path_levels,
    :path_soldier_assassinates,
    :path_soldier_swats,
    :path_soldier_activates,
    :path_explorer_activates,
    # The other path mission tables (BezgelorData.Paths)
    :path_soldier_events,
    :path_soldier_event_waves,
    :path_soldier_tower_defenses,
    :path_explorer_areas,
    :path_explorer_nodes,
    :path_explorer_scavenger_hunts,
    :path_explorer_scavenger_clues,
    :path_explorer_power_maps,
    :path_explorer_doors,
    :path_explorer_door_entrances,
    :path_scientist_creature_infos,
    :path_scientist_scanbot_profiles,
    :path_scientist_datacube_discoveries,
    :path_scientist_field_studies,
    :path_scientist_specimen_surveys,
    :path_scientist_experimentations,
    :path_scientist_experimentation_patterns,
    :path_settler_hubs,
    :path_settler_improvement_groups,
    :path_settler_improvements,
    :path_settler_infrastructures,
    :path_settler_mayors,
    :path_settler_sheriffs,
    # Lore and exploration (client tables Datacube, DatacubeVolume, ZoneCompletion,
    # Archive*, Tutorial*, MapZone*; see BezgelorData.Lore)
    :datacubes,
    :datacube_volumes,
    :zone_completions,
    :creature_datacubes,
    :archive_articles,
    :archive_entries,
    :archive_unlock_rules,
    :archive_links,
    :archive_categories,
    :tutorials,
    :tutorial_pages,
    :zone_tutorials,
    :map_zones,
    :map_zone_world_joins,
    :map_zone_hex_groups,
    :map_zone_hex_group_entries,
    # Challenge data
    :challenges,
    :challenge_tiers,
    # World location data
    :world_locations,
    :bind_points,
    # Travel: destination worlds and Rapid Transport nodes (client World, TaxiNode)
    :worlds,
    :taxi_nodes,
    # Flight-path taxi hops (client TaxiRoute + matched Spline2)
    :taxi_routes,
    # Prerequisites
    :prerequisites,
    # Loot data
    # Character creation templates
    :character_creations,
    # Character customization (label/value -> slot/displayId mapping)
    :character_customizations,
    # The stylist's prices and label factions (CharacterCustomizationSelection, -Label)
    :customization_selections,
    :customization_labels,
    # Item display source entries (for level-scaled item visuals)
    :item_display_sources,
    # Patrol paths for creature movement
    :patrol_paths,
    # Spline data (from client Spline2.tbl and Spline2Node.tbl)
    :splines,
    :spline_nodes,
    # Entity spline mappings (from NexusForever.WorldDatabase)
    :entity_splines,
    # Class abilities (client Class, SpellLevel and Spell4Base tables)
    :classes,
    :spell_levels,
    :spell4_bases,
    # How a spell is aimed (Spell4TargetMechanics: targetType, flags), by Spell4Base spell4TargetMechanicId
    :spell4_target_mechanics,
    # A spell's client missiles and missile speeds (Spell4 spell4ClientMissileId00-05), by Spell4 id
    :spell4_missiles,
    # The missiles spells draw (Spell4ClientMissile: birth, speed), by id
    :spell4_client_missiles,
    # When a caster's animation reaches its Hit (ModelEvents.json, read from the models): the
    # models' event times, the Creature2DisplayInfo and Race models, the Spell4 animations and
    # their ModelSequenceByWeapon swaps
    :model_hits,
    :display_models,
    :race_models,
    :spell_sequences,
    :weapon_sequences,
    # The kind of weapon an ItemDisplay is (ModelEvents.json): what a creature holds
    :item_weapons,
    # A spell's AoE target constraints and AoE target prerequisites (Spell4
    # spell4AoeTargetConstraintsId, prerequisiteIdAoeTarget, prerequisiteIdAoePreferredTarget), by Spell4 id
    :spell4_aoe_targets,
    # The constraints (Spell4AoeTargetConstraints: angle, targetCount, minRange, maxRange), by id
    :spell4_aoe_target_constraints,
    # Positional cones (PositionalRequirement: angleCenter, angleRange, flags), by id
    :positional_requirements,
    # A crowd-control state's numbers (CCStateAdditionalData: the Tether's length), by id
    :cc_state_additional_data,
    # The bars ServerShowActionBar shows (ActionBarShortcutSet: shortcutTypeNN, objectIdNN), by id
    :action_bar_shortcut_sets,
    # Client-side interaction windows (ClientSideInteraction: type, time limit), by Spell4Base clientSideInteractionId
    :client_side_interactions,
    # Emotes (the words that play them, `universalCommand00/01`), by Emotes id (ClientEmote)
    :emotes,
    # Vehicles (UnitVehicle: pilot, passenger and gunner seats), by Creature2 unitVehicleId
    :unit_vehicles,
    :spell_cooldowns,
    # Spell effects and telegraphs (client Spell4Effects, Spell4Telegraph, TelegraphDamage)
    :spell4_effects,
    :spell4_telegraphs,
    :telegraph_damage,
    :spell4_thresholds,
    # Spell4Modification rows (what a ModifySpell effect changes)
    :spell4_modifications,
    # Spell4EffectModification rows (what a ModifySpellEffect changes), SpellEffectType rows (how
    # each effect type's dataBits are read) and Spell4EffectGroupList rows (an effect row's groups)
    :spell4_effect_modifications,
    :spell_effect_types,
    :spell4_effect_group_lists,
    # Spell4Prerequisites flags (the event kinds of spell prerequisite 92)
    :spell4_prerequisites,
    # Spell innate costs / flags (Spell4Casting.json) and multiphase phases (SpellPhase)
    :spell4_casting,
    :spell_phases,
    # Aura rules (Spell4Aura.json), stack groups and spell group lists
    :spell4_auras,
    :spell4_stack_groups,
    :spell4_group_lists,
    # Caster state and crowd-control rules a cast checks
    :spell4_conditions,
    :spell4_cc_conditions,
    # Damage formulas, unit property defaults, factions, model hit radii
    :game_formulas,
    :unit_properties,
    :factions2,
    :faction_relationships,
    :creature_model_infos,
    # Creature2DisplayInfo: hitRadius and scale of a display (a unit with no model info)
    :creature_display_infos,
    :creature_auto_attacks,
    # The same by Creature2DisplayInfo, for creatures with no model info
    :creature_display_attacks,
    # Creature2DisplayGroupEntry / Creature2OutfitGroupEntry, one record per group
    :creature_display_groups,
    :creature_outfit_groups,
    # Creature2OutfitInfo: the item visuals of an outfit (a DisguiseOutfit on a player)
    :creature_outfit_infos,
    # Creatures summoned by mount spells (display info, UnitVehicle)
    :mount_creatures,
    # Creature default properties (CreatureLevel x archetype/difficulty/tier multipliers)
    :creature_levels,
    :creature_archetypes,
    :creature_difficulties,
    :creature_tiers,
    # Per-creature property overrides (Creature2OverrideProperties)
    :creature_overrides,
    # Item property calculation (ItemInfo): families, categories, slots, budgets,
    # stat layouts and support power splits
    :item_families,
    # ItemSpecial rows and the items whose special casts a spell when used
    # (tools/tbl_extractor/item_special.py)
    :item_specials,
    :item_special_links,
    :item_categories,
    :item_slots,
    :item_budgets,
    :item_stats,
    :item_support_power,
    # Salvage, item qualities and rune sockets (BezgelorData.Tradeskills)
    :salvage,
    :salvage_exceptions,
    :item_qualities,
    :item_rune_instances,
    :item_rune_links,
    # Rune sets and their bonuses
    :item_sets,
    :item_imbuements,
    :item_imbuement_rewards,
    :item_imbuement_links,
    :item_set_bonuses,
    # Vendor prices (Item2 currency costs) and NexusForever world-DB vendors
    # (entity_vendor*, keyed by creature id)
    :item_vendor_prices,
    :entity_vendors,
    # Quests (NexusForever QuestInfo, XpManager, AssetManager target groups)
    :xp_per_level,
    # Limited Action Set progression: AMPs (Eldan augmentations) and their
    # categories, ability tier level requirements and per-tier costs, LAS slot
    # unlock prerequisites
    :eldan_augmentations,
    :eldan_categories,
    :spell_tier_requirements,
    :action_slot_prereqs,
    :ability_tiers,
    :quest2_difficulties,
    :target_groups,
    # Environmental hazards: a meter that fills while a player is exposed (Hazard.tbl)
    :hazards,
    :quest_directions,
    :quest_direction_entries,
    :communicator_messages,
    # Account layer (NexusForever Account/*): currencies, account items,
    # entitlements, generic unlocks (dyes), reward properties
    :account_currency_types,
    :account_items,
    :entitlements,
    :generic_unlock_entries,
    :generic_unlock_sets,
    :item_generic_unlocks,
    :item_quest_activations,
    :reward_properties,
    :reward_property_premium_modifiers,
    # Costumes, dyes and vanity pets (DyeColorRamp, ItemColorSet, ItemDisplay dye channels, PetFlair)
    :dye_color_ramps,
    :item_color_sets,
    :item_display_dyes,
    :pet_flairs,
    # Storefront, reward tracks and the daily login reward
    :store_display_infos,
    :store_links,
    :reward_tracks,
    :reward_track_rewards,
    :daily_login_rewards,
    :reward_rotation_essences,
    # Instance portals (InstancePortal.tbl, F4)
    :instance_portals,
    # Matching (group finder): MatchingGameMap / MatchingGameType / MatchingRandomReward
    :matching_game_maps,
    :matching_game_types,
    :matching_random_rewards,
    :vanity_pet_creatures,
    # Guilds (perks, rank permission bits, holomark parts)
    :guild_perks,
    :guild_permissions,
    :guild_standard_parts
  ]

  # Secondary index tables for efficient lookups by foreign key
  # Maps: foreign_key_value -> [primary_id, ...]
  @index_tables [
    :schematics_by_tradeskill,
    :public_events_by_world,
    :public_event_objectives_by_event,
    # Quest indexes
    :quests_by_zone,
    :quest_objectives_by_quest,
    :quest_rewards_by_quest,
    # NPC/Vendor indexes
    :vendors_by_creature,
    :vendors_by_type,
    # Dialogue indexes
    :gossip_entries_by_set,
    # Achievement indexes
    :achievements_by_category,
    :achievements_by_zone,
    # Path indexes
    :path_missions_by_episode,
    :path_missions_by_type,
    :path_episodes_by_zone,
    # Challenge indexes
    :challenges_by_zone,
    :challenge_tiers_by_challenge,
    # World location indexes
    :world_locations_by_world,
    :world_locations_by_zone,
    # Character customization indexes (race, sex) -> list of customization entries
    :customizations_by_race_sex,
    # Item display source entries indexed by source_id for efficient lookup
    :display_sources_by_source_id,
    # Spline nodes indexed by spline_id for efficient lookup
    :spline_nodes_by_spline,
    # Spell4 entries (tiers) by their Spell4Base id
    :spells_by_base,
    # Spell4Effects and Spell4Telegraph rows by Spell4 id
    :effects_by_spell,
    :telegraphs_by_spell,
    # Faction2 children by parent, Faction2Relationship rows by factionId0
    :factions_by_parent,
    :faction_relationships_by_faction,
    # WorldZone ids by their parent zone, Datacube ids by their zone
    :zones_by_parent,
    :datacubes_by_zone,
    # Spell4Thresholds rows by spell4IdParent
    :spell4_thresholds_by_parent,
    # Spell4Modification rows by spell4EffectsId
    :spell4_modifications_by_effect,
    # Spell4EffectModification rows by spell4EffectsId
    :spell4_effect_modifications_by_effect,
    # SpellPhase rows by spell4IdOwner
    :spell_phases_by_owner
  ]

  # Client API

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Get an item by ID from the specified table.
  """
  @spec get(atom(), non_neg_integer()) :: {:ok, map()} | :error
  def get(table, id) do
    case :ets.lookup(table_name(table), id) do
      [{^id, data}] -> {:ok, data}
      [] -> :error
    end
  end

  @doc """
  List all items from the specified table.

  Note: For large tables, consider using `list_paginated/2` instead to avoid
  loading 50,000+ items into memory at once.
  """
  @spec list(atom()) :: [map()]
  def list(table) do
    :ets.tab2list(table_name(table))
    |> Enum.map(fn {_id, data} -> data end)
  end

  @doc """
  The rows of `table` whose `field` is a number above 0 (a reference to another row; 0 is "none").

  The table picks the rows, so only those are copied to the caller. `list/1` copies every row first: for
  `:creatures_full` that is hundreds of megabytes, in each process that builds something from it at once.
  """
  @spec list_referencing(atom(), atom()) :: [map()]
  def list_referencing(table, field) do
    value = {:map_get, field, :"$1"}

    :ets.select(table_name(table), [
      {{:_, :"$1"}, [{:is_map_key, field, :"$1"}, {:is_number, value}, {:>, value, 0}], [:"$1"]}
    ])
  end

  @default_page_size 100

  @doc """
  List items with pagination.

  Returns `{items, continuation}` where continuation is nil when no more pages.
  Uses ETS match with continuation for memory-efficient iteration over large tables.

  ## Example

      {items, cont} = Store.list_paginated(:items, 50)
      {more_items, cont2} = Store.list_continue(cont)
  """
  @spec list_paginated(atom(), pos_integer()) :: {[map()], term() | nil}
  def list_paginated(table, limit \\ @default_page_size) do
    table_name = table_name(table)

    case :ets.match(table_name, {:"$1", :"$2"}, limit) do
      {matches, continuation} ->
        items = Enum.map(matches, fn [_id, data] -> data end)
        {items, continuation}

      :"$end_of_table" ->
        {[], nil}
    end
  end

  @doc """
  Continue paginated iteration from a previous call.

  Returns `{items, continuation}` where continuation is nil when no more pages.
  """
  @spec list_continue(term()) :: {[map()], term() | nil}
  def list_continue(nil), do: {[], nil}

  def list_continue(continuation) do
    case :ets.match(continuation) do
      {matches, new_continuation} ->
        items = Enum.map(matches, fn [_id, data] -> data end)
        {items, new_continuation}

      :"$end_of_table" ->
        {[], nil}
    end
  end

  @doc """
  List items matching a filter with pagination.

  Uses `:ets.select/3` for efficient server-side iteration with filtering
  applied in-memory. For simple equality filters on indexed fields,
  consider using a specific query function instead.
  """
  @spec list_filtered(atom(), (map() -> boolean()), pos_integer()) :: {[map()], term() | nil}
  def list_filtered(table, filter_fn, limit \\ @default_page_size) do
    table_name = table_name(table)

    # Use match_spec to retrieve all values, then filter in Elixir
    # This is still more efficient than tab2list as we process in batches
    match_spec = [
      {
        {:"$1", :"$2"},
        [],
        [:"$2"]
      }
    ]

    case :ets.select(table_name, match_spec, limit) do
      {items, continuation} ->
        filtered = Enum.filter(items, filter_fn)
        {filtered, {:filtered, continuation, filter_fn}}

      :"$end_of_table" ->
        {[], nil}
    end
  end

  @doc """
  Continue filtered pagination from a previous call.
  """
  @spec list_filtered_continue(term()) :: {[map()], term() | nil}
  def list_filtered_continue(nil), do: {[], nil}

  def list_filtered_continue({:filtered, continuation, filter_fn}) do
    case :ets.select(continuation) do
      {items, new_continuation} ->
        filtered = Enum.filter(items, filter_fn)
        {filtered, {:filtered, new_continuation, filter_fn}}

      :"$end_of_table" ->
        {[], nil}
    end
  end

  @doc """
  Collect all pages into a list (convenience function for small filtered results).

  Use with caution on large tables - this will load all matching items into memory.
  """
  @spec collect_all_pages({[map()], term() | nil}, (term() -> {[map()], term() | nil})) :: [map()]
  def collect_all_pages({items, nil}, _continue_fn), do: items

  def collect_all_pages({items, continuation}, continue_fn) do
    items ++ collect_all_pages(continue_fn.(continuation), continue_fn)
  end

  @doc """
  Get the count of items in a table.
  """
  @spec count(atom()) :: non_neg_integer()
  def count(table) do
    :ets.info(table_name(table), :size)
  end

  @doc """
  Reload data from files. Used for development/testing.
  """
  @spec reload() :: :ok
  def reload do
    GenServer.call(__MODULE__, :reload)
  end

  @doc "The TradeskillSchematic2 rows of a tradeskill (BezgelorData.Tradeskills)."
  @spec get_schematics_for_tradeskill(non_neg_integer()) :: [map()]
  def get_schematics_for_tradeskill(tradeskill_id),
    do:
      fetch_by_ids(:tradeskill_schematics, lookup_index(:schematics_by_tradeskill, tradeskill_id))

  # Public Events queries (client tables PublicEvent, PublicEventObjective, ...;
  # see BezgelorData.PublicEvents)

  @doc "A PublicEvent.tbl row by ID."
  @spec get_public_event(non_neg_integer()) :: {:ok, map()} | :error
  def get_public_event(id), do: get(:public_events, id)

  @doc "PublicEvent.tbl rows of a world (`worldId`)."
  @spec get_world_public_events(non_neg_integer()) :: [map()]
  def get_world_public_events(world_id) do
    ids = lookup_index(:public_events_by_world, world_id)
    fetch_by_ids(:public_events, ids)
  end

  @doc "A PublicEventObjective.tbl row by ID."
  @spec get_public_event_objective(non_neg_integer()) :: {:ok, map()} | :error
  def get_public_event_objective(id), do: get(:public_event_objectives, id)

  @doc "PublicEventObjective.tbl rows of an event."
  @spec get_public_event_objectives(non_neg_integer()) :: [map()]
  def get_public_event_objectives(event_id) do
    ids = lookup_index(:public_event_objectives_by_event, event_id)
    fetch_by_ids(:public_event_objectives, ids)
  end

  @doc """
  Get a mythic affix by ID.
  """
  @spec get_mythic_affix(non_neg_integer()) :: {:ok, map()} | :error
  def get_mythic_affix(id), do: get(:mythic_affixes, id)

  @doc """
  Get all mythic affixes.
  """
  @spec get_all_mythic_affixes() :: [map()]
  def get_all_mythic_affixes, do: list(:mythic_affixes)

  @doc """
  Get affixes available at a keystone level.
  """
  @spec get_affixes_for_level(non_neg_integer()) :: [map()]
  def get_affixes_for_level(keystone_level) do
    list(:mythic_affixes)
    |> Enum.filter(fn a -> a.min_level <= keystone_level end)
  end

  @doc """
  Get affixes by tier.
  """
  @spec get_affixes_by_tier(non_neg_integer()) :: [map()]
  def get_affixes_by_tier(tier) when tier in 1..4 do
    list(:mythic_affixes)
    |> Enum.filter(fn a -> a.tier == tier end)
  end

  @doc """
  Get the weekly affix rotation for a given week.
  Returns nil if week is out of range or data not loaded.
  """
  @spec get_weekly_affix_rotation(non_neg_integer()) :: [map()] | nil
  def get_weekly_affix_rotation(week) when week >= 1 and week <= 12 do
    # This uses a special metadata key to store rotation data
    case :ets.lookup(table_name(:mythic_affixes), :weekly_rotation) do
      [{:weekly_rotation, rotations}] ->
        rotation = Enum.find(rotations, fn r -> r.week == week end)

        if rotation do
          Enum.map(rotation.affixes, fn affix_id ->
            case get_mythic_affix(affix_id) do
              {:ok, affix} -> affix
              :error -> nil
            end
          end)
          |> Enum.reject(&is_nil/1)
        else
          nil
        end

      [] ->
        nil
    end
  end

  def get_weekly_affix_rotation(_week), do: nil

  # PvP queries

  @doc """
  Get a warplot plug definition by ID.
  """
  @spec get_warplot_plug(non_neg_integer()) :: {:ok, map()} | :error
  def get_warplot_plug(id), do: get(:warplot_plugs, id)

  @doc """
  Get all warplot plugs.
  """
  @spec get_all_warplot_plugs() :: [map()]
  def get_all_warplot_plugs, do: list(:warplot_plugs)

  @doc """
  The taxi vehicle record for flights within `world_id` (designed,
  `priv/data/taxi_vehicles.json`: `creature_id`, `passenger_spell4_id`): the
  world's own, else the default; `:error` when the file has neither.
  """
  @spec get_taxi_vehicle(non_neg_integer() | nil) :: {:ok, map()} | :error
  def get_taxi_vehicle(world_id) do
    case get(:taxi_vehicles, {:world, world_id}) do
      {:ok, record} -> {:ok, record}
      :error -> get(:taxi_vehicles, :default)
    end
  end

  @doc """
  The route a quest vehicle of Creature2 `creature_id` flies with its rider
  (`priv/data/vehicle_routes.json`, `tools/vehicle_routes/generate.py`;
  `BezgelorWorld.VehicleRoutes`), or `:error`.
  """
  @spec get_vehicle_route(non_neg_integer()) :: {:ok, map()} | :error
  def get_vehicle_route(creature_id), do: get(:vehicle_routes, creature_id)

  @doc """
  The escort or tour objective QuestObjective `objective_id` and its route
  (`priv/data/escort_routes.json`, `tools/escort_routes/generate.py`; `BezgelorWorld.Escorts`),
  or `:error`.
  """
  @spec get_escort_route(non_neg_integer()) :: {:ok, map()} | :error
  def get_escort_route(objective_id), do: get(:escort_routes, objective_id)

  @doc "Every escort and tour objective (`get_escort_route/1`'s records)."
  @spec escort_routes() :: [map()]
  def escort_routes, do: list(:escort_routes)

  # Speed pads and holorings (designed, `priv/data/speed_pads.json`; see
  # `BezgelorWorld.Zone.SpeedPads`)

  @doc "The boost record of speed-pad creature `creature_id`, or `:error`."
  @spec get_speed_pad(non_neg_integer()) :: {:ok, map()} | :error
  def get_speed_pad(creature_id), do: get(:speed_pads, creature_id)

  @doc "Every speed pad and holoring record."
  @spec list_speed_pads() :: [map()]
  def list_speed_pads, do: list(:speed_pads)

  @doc """
  The kill reputation of a world (`{:world, world_id}`) or a WorldZone (`{:zone, world_zone_id}`),
  as the record of `priv/data/kill_reputation_zones.json` that names it, or `:error`
  (`BezgelorWorld.Progress.KillZones` walks a zone's parents).
  """
  @spec get_kill_reputation_place({:world | :zone, non_neg_integer()}) :: {:ok, map()} | :error
  def get_kill_reputation_place(key), do: get(:kill_reputation_places, key)

  @doc "Every record of `priv/data/kill_reputation_zones.json`."
  @spec list_kill_reputation_places() :: [map()]
  def list_kill_reputation_places, do: :kill_reputation_places |> list() |> Enum.uniq()

  @doc """
  The quest starter items creature `creature_id` drops, as `[{quest_id, item_id}]`, sorted: the
  quests whose item starts them (`Quest.Info.starter_items/1`) and whose dropping creature this
  creature is. `[]` when it drops none. A designed set (`priv/data/quest_starter_drops.json`;
  docs/design/designed-values.md, "Quest starter drops").
  """
  @spec quest_starter_drops(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def quest_starter_drops(creature_id) do
    case get(:quest_starter_drops, creature_id) do
      {:ok, %{drops: drops}} -> drops
      _ -> []
    end
  end

  @doc """
  What housing decor chest `item_id` (Item2Type 451), or Expedition Supplies bag, gives when opened, or nil
  when it has no source:
  `%{open: :all | :one, picks: pos_integer(), contents: [{item_id, n}], account_items: [account_item_id]}`.
  With `open: :all` every item comes, `n` of each; with `:one` `picks` different items, `n` their weights.
  `priv/data/decor_chests.json`,
  `tools/housing/decor_chests.py`; docs/design/designed-values.md, "Decor chests".
  """
  @spec decor_chest(non_neg_integer()) :: map() | nil
  def decor_chest(item_id) do
    case get(:decor_chests, item_id) do
      {:ok, chest} -> chest
      # (the bags with recorded contents: decor_finds.json)
      _ -> BezgelorData.DecorSources.chest(item_id)
    end
  end

  @doc """
  The CollectItem objectives whose item creature `creature_id` drops besides their TargetGroup's members, as
  `[%{quest_id, objective_id, item_id}]`; `[]` when it drops none. A designed set
  (`priv/data/designed_collect_drops.json`, `tools/quest_collect_drops.py`; docs/design/designed-values.md,
  "Collect item drops").
  """
  @spec collect_drops(non_neg_integer()) :: [map()]
  def collect_drops(creature_id) do
    case get(:collect_drops, creature_id) do
      {:ok, %{drops: drops}} -> drops
      _ -> []
    end
  end

  @doc """
  The items creature `creature_id` drops that no table names, as `[%{item_id, chance}]`; `[]` when it drops none.
  A designed set (`priv/data/designed_item_drops.json`; docs/design/designed-values.md, "Creature item drops").
  """
  @spec creature_item_drops(non_neg_integer()) :: [%{item_id: non_neg_integer(), chance: float()}]
  def creature_item_drops(creature_id) do
    case get(:creature_item_drops, creature_id) do
      {:ok, %{drops: drops}} -> drops
      _ -> []
    end
  end

  @doc "The designed collect drops of quest `quest_id`, as `[%{objective_id, item_id, creature_ids}]` (`collect_drops/1`)."
  @spec collect_drops_of_quest(non_neg_integer()) :: [map()]
  def collect_drops_of_quest(quest_id) do
    for {creature_id, %{drops: drops}} <- :ets.tab2list(table_name(:collect_drops)),
        %{quest_id: ^quest_id} = d <- drops,
        reduce: %{} do
      acc ->
        Map.update(acc, {d.objective_id, d.item_id}, [creature_id], &[creature_id | &1])
    end
    |> Enum.map(fn {{objective_id, item_id}, ids} ->
      %{objective_id: objective_id, item_id: item_id, creature_ids: Enum.sort(ids)}
    end)
    |> Enum.sort_by(& &1.objective_id)
  end

  @doc """
  Get warplot plugs by category.
  """
  @spec get_warplot_plugs_by_category(String.t()) :: [map()]
  def get_warplot_plugs_by_category(category) do
    list(:warplot_plugs)
    |> Enum.filter(fn plug -> plug.category == category end)
  end

  @doc """
  Get warplot plug categories with descriptions.
  """
  @spec get_warplot_plug_categories() :: map() | nil
  def get_warplot_plug_categories do
    case :ets.lookup(table_name(:warplot_plugs), :categories) do
      [{:categories, categories}] -> categories
      [] -> nil
    end
  end

  @doc """
  Get warplot socket layout.
  """
  @spec get_warplot_socket_layout() :: map() | nil
  def get_warplot_socket_layout do
    case :ets.lookup(table_name(:warplot_plugs), :socket_layout) do
      [{:socket_layout, layout}] -> layout
      [] -> nil
    end
  end

  @doc """
  Get warplot settings.
  """
  @spec get_warplot_settings() :: map() | nil
  def get_warplot_settings do
    case :ets.lookup(table_name(:warplot_plugs), :warplot_settings) do
      [{:warplot_settings, settings}] -> settings
      [] -> nil
    end
  end

  # Creature Spawn queries

  @doc """
  Get creature spawns for a world/zone.
  Returns a map with creature_spawns, resource_spawns, and object_spawns.
  """
  @spec get_creature_spawns(non_neg_integer()) :: {:ok, map()} | :error
  def get_creature_spawns(world_id), do: get(:creature_spawns, world_id)

  @doc """
  Get all zone spawn data.
  """
  @spec get_all_spawn_zones() :: [map()]
  def get_all_spawn_zones, do: list(:creature_spawns)

  @doc """
  Get creature spawns for a specific area within a zone.
  """
  @spec get_spawns_in_area(non_neg_integer(), non_neg_integer()) :: [map()]
  def get_spawns_in_area(world_id, area_id) do
    case get_creature_spawns(world_id) do
      {:ok, zone_data} ->
        Enum.filter(zone_data.creature_spawns, fn spawn ->
          spawn.area_id == area_id
        end)

      :error ->
        []
    end
  end

  @doc """
  Get all spawns for a specific creature template ID across all zones.
  """
  @spec get_spawns_for_creature(non_neg_integer()) :: [map()]
  def get_spawns_for_creature(creature_id) do
    list(:creature_spawns)
    |> Enum.flat_map(fn zone_data ->
      Enum.filter(zone_data.creature_spawns, fn spawn ->
        spawn.creature_id == creature_id
      end)
    end)
  end

  @doc """
  Get resource spawns for a world/zone.
  """
  @spec get_resource_spawns(non_neg_integer()) :: [map()]
  def get_resource_spawns(world_id) do
    case get_creature_spawns(world_id) do
      {:ok, zone_data} -> zone_data.resource_spawns
      :error -> []
    end
  end

  @doc """
  Get object spawns for a world/zone.
  """
  @spec get_object_spawns(non_neg_integer()) :: [map()]
  def get_object_spawns(world_id) do
    case get_creature_spawns(world_id) do
      {:ok, zone_data} -> zone_data.object_spawns
      :error -> []
    end
  end

  @doc """
  Get spawn count for a world/zone.
  """
  @spec get_spawn_count(non_neg_integer()) :: non_neg_integer()
  def get_spawn_count(world_id) do
    case get_creature_spawns(world_id) do
      {:ok, zone_data} ->
        length(zone_data.creature_spawns) +
          length(zone_data.resource_spawns) +
          length(zone_data.object_spawns)

      :error ->
        0
    end
  end

  @doc """
  Get total spawn count across all zones.
  """
  @spec get_total_spawn_count() :: non_neg_integer()
  def get_total_spawn_count do
    list(:creature_spawns)
    |> Enum.reduce(0, fn zone_data, acc ->
      acc +
        length(zone_data.creature_spawns) +
        length(zone_data.resource_spawns) +
        length(zone_data.object_spawns)
    end)
  end

  # Patrol path queries

  @doc """
  Get a patrol path by name.
  Returns the path definition with waypoints, mode, speed etc.
  """
  @spec get_patrol_path(String.t()) :: {:ok, map()} | :error
  def get_patrol_path(path_name) do
    case :ets.lookup(table_name(:patrol_paths), path_name) do
      [{^path_name, data}] -> {:ok, data}
      [] -> :error
    end
  end

  @doc """
  Get all patrol paths.
  """
  @spec list_patrol_paths() :: [map()]
  def list_patrol_paths do
    table_name(:patrol_paths)
    |> :ets.tab2list()
    |> Enum.map(fn {_name, data} -> data end)
  end

  # Spline queries (from WildStar client Spline2.tbl / Spline2Node.tbl)

  @doc """
  Get a spline definition by ID.
  Returns the spline with its waypoints (nodes).
  """
  @spec get_spline(non_neg_integer()) :: {:ok, map()} | :error
  def get_spline(spline_id) do
    case get(:splines, spline_id) do
      {:ok, spline} ->
        nodes = get_spline_nodes(spline_id)
        {:ok, Map.put(spline, :nodes, nodes)}

      :error ->
        :error
    end
  end

  @doc """
  Get spline nodes for a spline ID.
  Returns the nodes in the order the client builds them: a stable sort by ordinal, so
  nodes with the same ordinal keep their table row order (`row`), not their ID order.
  The client reads the rows in table order, appends each to its spline's list and
  sorts the list with `std::list::sort` on ordinal alone (loader 0x140633380, sort
  0x140634490, comparator 0x140633370 `a.ordinal < b.ordinal`). 23 splines have tied
  ordinals; four have every ordinal 0 (7694, taxi route 72, is one).
  """
  @spec get_spline_nodes(non_neg_integer()) :: [map()]
  def get_spline_nodes(spline_id) do
    ids = lookup_index(:spline_nodes_by_spline, spline_id)

    fetch_by_ids(:spline_nodes, ids)
    |> Enum.sort_by(&{&1.ordinal, &1.row})
  end

  @doc """
  Get all splines for a world/zone.
  """
  @spec get_splines_for_world(non_neg_integer()) :: [map()]
  def get_splines_for_world(world_id) do
    list(:splines)
    |> Enum.filter(fn s -> s.world_id == world_id end)
  end

  @doc """
  Find the nearest spline to a position in a given world.
  Returns {:ok, spline_id, distance} if found within max_distance, :none otherwise.

  Options:
    - max_distance: maximum distance to search (default: 5.0 units)
  """
  @spec find_nearest_spline(non_neg_integer(), {float(), float(), float()}, keyword()) ::
          {:ok, non_neg_integer(), float()} | :none
  def find_nearest_spline(world_id, {px, py, pz} = _position, opts \\ []) do
    max_distance = Keyword.get(opts, :max_distance, 5.0)

    # Get all splines for this world with their first node position
    splines_with_start =
      get_splines_for_world(world_id)
      |> Enum.map(fn spline ->
        nodes = get_spline_nodes(spline.id)

        case nodes do
          [first | _] ->
            {spline.id, {first.position0, first.position1, first.position2}}

          [] ->
            nil
        end
      end)
      |> Enum.reject(&is_nil/1)

    # Find the closest spline by distance to first waypoint
    result =
      splines_with_start
      |> Enum.map(fn {spline_id, {sx, sy, sz}} ->
        distance =
          :math.sqrt(:math.pow(px - sx, 2) + :math.pow(py - sy, 2) + :math.pow(pz - sz, 2))

        {spline_id, distance}
      end)
      |> Enum.filter(fn {_id, dist} -> dist <= max_distance end)
      |> Enum.min_by(fn {_id, dist} -> dist end, fn -> nil end)

    case result do
      {spline_id, distance} -> {:ok, spline_id, distance}
      nil -> :none
    end
  end

  @doc """
  Build a spatial index of spline starting positions for efficient lookups.
  Returns a map of %{world_id => [{spline_id, {x, y, z}}]}.
  """
  @spec build_spline_spatial_index() :: map()
  def build_spline_spatial_index do
    list(:splines)
    |> Enum.reduce(%{}, fn spline, acc ->
      nodes = get_spline_nodes(spline.id)

      case nodes do
        [first | _] ->
          entry = {spline.id, {first.position0, first.position1, first.position2}}
          world_entries = Map.get(acc, spline.world_id, [])
          Map.put(acc, spline.world_id, [entry | world_entries])

        [] ->
          acc
      end
    end)
  end

  @doc """
  Find nearest spline using a pre-built spatial index (more efficient for batch lookups).
  """
  @spec find_nearest_spline_indexed(
          map(),
          non_neg_integer(),
          {float(), float(), float()},
          keyword()
        ) ::
          {:ok, non_neg_integer(), float()} | :none
  def find_nearest_spline_indexed(spatial_index, world_id, {px, py, pz}, opts \\ []) do
    max_distance = Keyword.get(opts, :max_distance, 5.0)

    case Map.get(spatial_index, world_id, []) do
      [] ->
        :none

      splines ->
        result =
          splines
          |> Enum.map(fn {spline_id, {sx, sy, sz}} ->
            distance =
              :math.sqrt(:math.pow(px - sx, 2) + :math.pow(py - sy, 2) + :math.pow(pz - sz, 2))

            {spline_id, distance}
          end)
          |> Enum.filter(fn {_id, dist} -> dist <= max_distance end)
          |> Enum.min_by(fn {_id, dist} -> dist end, fn -> nil end)

        case result do
          {spline_id, distance} -> {:ok, spline_id, distance}
          nil -> :none
        end
    end
  end

  @doc """
  Get spline as patrol path format (compatible with AI patrol system).
  Converts spline nodes to waypoints with position and pause_ms.
  """
  @spec get_spline_as_patrol(non_neg_integer()) :: {:ok, map()} | :error
  def get_spline_as_patrol(spline_id) do
    case get_spline(spline_id) do
      {:ok, spline} ->
        waypoints =
          Enum.map(spline.nodes, fn node ->
            %{
              position: {node.position0, node.position1, node.position2},
              pause_ms: trunc(node.delay * 1000)
            }
          end)

        patrol = %{
          name: "spline_#{spline_id}",
          display_name: "Spline #{spline_id}",
          world_id: spline.world_id,
          spline_type: spline.spline_type,
          waypoints: waypoints,
          mode: :cyclic,
          speed: 3.0
        }

        {:ok, patrol}

      :error ->
        :error
    end
  end

  @doc """
  Look up entity spline configuration by world_id, creature_id, and position.

  Returns {:ok, spline_config} if a matching entity spline is found, :none otherwise.
  Matches entities within 5 units of the given position (to handle minor coordinate differences).

  The spline_config contains:
  - spline_id: The spline path to follow
  - mode: SplineMode (0=OneShot, 1=BackAndForth, 2=Cyclic, etc.)
  - speed: Movement speed (units/second), -1 means use default
  - fx, fy, fz: Formation offsets from path
  """
  @spec find_entity_spline(non_neg_integer(), non_neg_integer(), {float(), float(), float()}) ::
          {:ok, map()} | :none
  def find_entity_spline(world_id, creature_id, {px, py, pz}) do
    table_name = table_name(:entity_splines)

    case :ets.lookup(table_name, world_id) do
      [{^world_id, entities}] ->
        # Find entity matching creature_id and position (within tolerance)
        match =
          Enum.find(entities, fn entity ->
            entity_creature_id = entity[:creature_id] || entity["creature_id"]
            position = entity[:position] || entity["position"]

            # Handle both list and tuple positions
            {ex, ey, ez} =
              case position do
                [x, y, z] -> {x, y, z}
                {x, y, z} -> {x, y, z}
                _ -> {0, 0, 0}
              end

            entity_creature_id == creature_id and
              position_match?({px, py, pz}, {ex, ey, ez}, 5.0)
          end)

        case match do
          nil ->
            :none

          entity ->
            spline = entity[:spline] || entity["spline"]
            {:ok, normalize_spline_config(spline)}
        end

      [] ->
        :none
    end
  end

  # Check if two positions are within distance of each other
  defp position_match?({x1, y1, z1}, {x2, y2, z2}, max_dist) do
    dx = x2 - x1
    dy = y2 - y1
    dz = z2 - z1
    :math.sqrt(dx * dx + dy * dy + dz * dz) <= max_dist
  end

  # Normalize spline config from JSON (handles both atom and string keys)
  defp normalize_spline_config(spline) do
    %{
      spline_id: spline[:spline_id] || spline["spline_id"],
      mode: spline[:mode] || spline["mode"],
      speed: spline[:speed] || spline["speed"],
      fx: spline[:fx] || spline["fx"] || 0,
      fy: spline[:fy] || spline["fy"] || 0,
      fz: spline[:fz] || spline["fz"] || 0
    }
  end

  # Quest queries

  @doc """
  Get a quest definition by ID.
  """
  @spec get_quest(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest(id), do: get(:quests, id)

  @doc """
  Get all quests for a zone.
  Uses secondary index for O(1) lookup.
  """
  @spec get_quests_for_zone(non_neg_integer()) :: [map()]
  def get_quests_for_zone(zone_id) do
    ids = lookup_index(:quests_by_zone, zone_id)
    fetch_by_ids(:quests, ids)
  end

  @doc """
  Get all quests of a specific type.
  """
  @spec get_quests_by_type(non_neg_integer()) :: [map()]
  def get_quests_by_type(type) do
    list(:quests)
    |> Enum.filter(fn q -> q.type == type end)
  end

  @doc """
  Get a quest objective by ID.
  """
  @spec get_quest_objective(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest_objective(id), do: get(:quest_objectives, id)

  @doc """
  Get quest rewards by quest ID.
  Uses secondary index for O(1) lookup.
  """
  @spec get_quest_rewards(non_neg_integer()) :: [map()]
  def get_quest_rewards(quest_id) do
    ids = lookup_index(:quest_rewards_by_quest, quest_id)
    fetch_by_ids(:quest_rewards, ids)
  end

  @doc """
  Get a quest category by ID.
  """
  @spec get_quest_category(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest_category(id), do: get(:quest_categories, id)

  @doc """
  Get a quest hub by ID.
  """
  @spec get_quest_hub(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest_hub(id), do: get(:quest_hubs, id)

  # Creature2's quest columns, questIdGiven00-24 and questIdReceive00-24.
  @quest_given_keys for i <- 0..24,
                        do: :"questIdGiven#{String.pad_leading(Integer.to_string(i), 2, "0")}"
  @quest_receive_keys for i <- 0..24,
                          do: :"questIdReceive#{String.pad_leading(Integer.to_string(i), 2, "0")}"

  @doc """
  Get quest IDs that a creature can give.
  Extracts non-zero questIdGiven00-24 fields from the full creature record.
  """
  @spec get_quests_for_creature_giver(non_neg_integer()) :: [non_neg_integer()]
  def get_quests_for_creature_giver(creature_id),
    do: creature_quests(creature_id, @quest_given_keys)

  @doc """
  Get quest IDs that a creature can receive turn-ins for.
  Extracts non-zero questIdReceive00-24 fields from the full creature record.
  """
  @spec get_quests_for_creature_receiver(non_neg_integer()) :: [non_neg_integer()]
  def get_quests_for_creature_receiver(creature_id),
    do: creature_quests(creature_id, @quest_receive_keys)

  defp creature_quests(creature_id, keys) do
    case get_creature_full(creature_id) do
      {:ok, creature} ->
        for key <- keys, (id = Map.get(creature, key)) not in [0, nil], do: id

      :error ->
        []
    end
  end

  @doc """
  Get quest definition with all objective definitions included.
  Joins the quest with its objectives based on objective0-5 fields.
  """
  @spec get_quest_with_objectives(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest_with_objectives(quest_id) do
    case get(:quests, quest_id) do
      {:ok, quest} ->
        objectives =
          0..5
          |> Enum.map(fn i ->
            key = String.to_atom("objective#{i}")
            Map.get(quest, key)
          end)
          |> Enum.reject(&(&1 == 0 or is_nil(&1)))
          |> Enum.map(&get(:quest_objectives, &1))
          |> Enum.filter(&match?({:ok, _}, &1))
          |> Enum.map(fn {:ok, obj} -> obj end)

        {:ok, Map.put(quest, :objectives, objectives)}

      :error ->
        :error
    end
  end

  @doc """
  Check if creature is a quest giver.
  """
  @spec creature_quest_giver?(non_neg_integer()) :: boolean()
  def creature_quest_giver?(creature_id) do
    get_quests_for_creature_giver(creature_id) != []
  end

  @doc """
  Check if creature is a quest receiver (turn-in NPC).
  """
  @spec creature_quest_receiver?(non_neg_integer()) :: boolean()
  def creature_quest_receiver?(creature_id) do
    get_quests_for_creature_receiver(creature_id) != []
  end

  # NPC/Vendor queries

  @doc """
  NexusForever world-database vendor for a creature (`entity_vendors.json`):
  price multipliers, categories and items (index, category_index, item_id,
  extra costs). Only real NexusForever vendor data; `:error` otherwise.
  """
  @spec get_entity_vendor(non_neg_integer()) :: {:ok, map()} | :error
  def get_entity_vendor(creature_id), do: get(:entity_vendors, creature_id)

  @doc """
  Get vendor data by vendor ID.
  """
  @spec get_vendor(non_neg_integer()) :: {:ok, map()} | :error
  def get_vendor(id), do: get(:npc_vendors, id)

  @doc """
  Get vendor by creature ID.
  Uses secondary index for O(1) lookup.
  """
  @spec get_vendor_by_creature(non_neg_integer()) :: {:ok, map()} | :error
  def get_vendor_by_creature(creature_id) do
    case lookup_index(:vendors_by_creature, creature_id) do
      [id | _] -> get(:npc_vendors, id)
      [] -> :error
    end
  end

  @doc """
  Get all vendors of a specific type.
  Uses secondary index for O(1) lookup.
  """
  @spec get_vendors_by_type(String.t()) :: [map()]
  def get_vendors_by_type(vendor_type) do
    ids = lookup_index(:vendors_by_type, vendor_type)
    fetch_by_ids(:npc_vendors, ids)
  end

  @doc """
  Get all vendors.
  """
  @spec get_all_vendors() :: [map()]
  def get_all_vendors, do: list(:npc_vendors)

  @doc """
  Get vendor inventory by vendor ID.
  """
  @spec get_vendor_inventory(non_neg_integer()) :: {:ok, map()} | :error
  def get_vendor_inventory(vendor_id), do: get(:vendor_inventories, vendor_id)

  @doc """
  The stock record of the vendor standing for a creature (`vendor_stock.json`): its items and the
  `provenance` / `basis` of the list (`reference`: an archived retail page; `guess`: chosen by vendor type).
  """
  @spec get_vendor_inventory_for_creature(non_neg_integer()) :: {:ok, map()} | :error
  def get_vendor_inventory_for_creature(creature_id) do
    case get_vendor_by_creature(creature_id) do
      {:ok, vendor} -> get_vendor_inventory(vendor.id)
      :error -> :error
    end
  end

  @doc """
  Get vendor inventory items for a creature.
  Returns the list of items the vendor sells, or empty list if not a vendor.
  """
  @spec get_vendor_items_for_creature(non_neg_integer()) :: [map()]
  def get_vendor_items_for_creature(creature_id) do
    case get_vendor_by_creature(creature_id) do
      {:ok, vendor} ->
        case get_vendor_inventory(vendor.id) do
          {:ok, inventory} -> inventory.items
          :error -> []
        end

      :error ->
        []
    end
  end

  @doc """
  Get creature affiliation by ID.
  """
  @spec get_creature_affiliation(non_neg_integer()) :: {:ok, map()} | :error
  def get_creature_affiliation(id), do: get(:creature_affiliations, id)

  @doc """
  Get full creature data by ID.
  Returns complete creature2 record with all 173 fields.
  """
  @spec get_creature_full(non_neg_integer()) :: {:ok, map()} | :error
  def get_creature_full(id), do: get(:creatures_full, id)

  # Gossip/Dialogue queries

  @doc """
  Get a gossip entry by ID.
  """
  @spec get_gossip_entry(non_neg_integer()) :: {:ok, map()} | :error
  def get_gossip_entry(id), do: get(:gossip_entries, id)

  @doc """
  Get gossip entries for a gossip set.
  Uses secondary index for O(1) lookup.
  """
  @spec get_gossip_entries_for_set(non_neg_integer()) :: [map()]
  def get_gossip_entries_for_set(set_id) do
    ids = lookup_index(:gossip_entries_by_set, set_id)
    fetch_by_ids(:gossip_entries, ids)
  end

  @doc """
  Get a gossip set by ID.
  """
  @spec get_gossip_set(non_neg_integer()) :: {:ok, map()} | :error
  def get_gossip_set(id), do: get(:gossip_sets, id)

  # Achievement queries

  @doc """
  Get an achievement by ID.
  """
  @spec get_achievement(non_neg_integer()) :: {:ok, map()} | :error
  def get_achievement(id), do: get(:achievements, id)

  @doc """
  Get achievements for a category.
  Uses secondary index for O(1) lookup.
  """
  @spec get_achievements_for_category(non_neg_integer()) :: [map()]
  def get_achievements_for_category(category_id) do
    ids = lookup_index(:achievements_by_category, category_id)
    fetch_by_ids(:achievements, ids)
  end

  @doc """
  Get achievements for a zone.
  Uses secondary index for O(1) lookup.
  """
  @spec get_achievements_for_zone(non_neg_integer()) :: [map()]
  def get_achievements_for_zone(zone_id) do
    ids = lookup_index(:achievements_by_zone, zone_id)
    fetch_by_ids(:achievements, ids)
  end

  @doc """
  Get an achievement category by ID.
  """
  @spec get_achievement_category(non_neg_integer()) :: {:ok, map()} | :error
  def get_achievement_category(id), do: get(:achievement_categories, id)

  @doc """
  Get achievement checklist items for an achievement.
  """
  @spec get_achievement_checklists(non_neg_integer()) :: [map()]
  def get_achievement_checklists(achievement_id) do
    list(:achievement_checklists)
    |> Enum.filter(fn c -> c.achievementId == achievement_id end)
    |> Enum.sort_by(fn c -> c.bit end)
  end

  # Path queries

  @doc """
  Get a path mission by ID.
  """
  @spec get_path_mission(non_neg_integer()) :: {:ok, map()} | :error
  def get_path_mission(id), do: get(:path_missions, id)

  @doc """
  Get path missions for an episode.
  Uses secondary index for O(1) lookup.
  """
  @spec get_path_missions_for_episode(non_neg_integer()) :: [map()]
  def get_path_missions_for_episode(episode_id) do
    ids = lookup_index(:path_missions_by_episode, episode_id)
    fetch_by_ids(:path_missions, ids)
  end

  @doc """
  Get path missions by path type (0=Soldier, 1=Settler, 2=Scientist, 3=Explorer).
  Uses secondary index for O(1) lookup.
  """
  @spec get_path_missions_by_type(non_neg_integer()) :: [map()]
  def get_path_missions_by_type(path_type) do
    ids = lookup_index(:path_missions_by_type, path_type)
    fetch_by_ids(:path_missions, ids)
  end

  @doc """
  Get a path episode by ID.
  """
  @spec get_path_episode(non_neg_integer()) :: {:ok, map()} | :error
  def get_path_episode(id), do: get(:path_episodes, id)

  @doc """
  Get a path reward by ID.
  """
  @spec get_path_reward(non_neg_integer()) :: {:ok, map()} | :error
  def get_path_reward(id), do: get(:path_rewards, id)

  @doc """
  Get path episodes for a zone.
  Uses composite index for O(1) lookup.
  """
  @spec get_path_episodes_for_zone(non_neg_integer(), non_neg_integer()) :: [map()]
  def get_path_episodes_for_zone(world_id, zone_id) do
    ids = lookup_index(:path_episodes_by_zone, {world_id, zone_id})
    fetch_by_ids(:path_episodes, ids)
  end

  @doc """
  Get path missions for a zone and path type.
  Returns all missions available in the zone for the specified path.
  """
  @spec get_zone_path_missions(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: [map()]
  def get_zone_path_missions(world_id, zone_id, path_type) do
    get_path_episodes_for_zone(world_id, zone_id)
    |> Enum.filter(fn ep -> ep["pathTypeEnum"] == path_type end)
    |> Enum.flat_map(fn ep -> get_path_missions_for_episode(ep["ID"]) end)
  end

  # Challenge queries

  @doc """
  Get a challenge by ID.
  """
  @spec get_challenge(non_neg_integer()) :: {:ok, map()} | :error
  def get_challenge(id), do: get(:challenges, id)

  @doc """
  Get challenges for a zone.
  Uses secondary index for O(1) lookup.
  """
  @spec get_challenges_for_zone(non_neg_integer()) :: [map()]
  def get_challenges_for_zone(zone_id) do
    ids = lookup_index(:challenges_by_zone, zone_id)
    fetch_by_ids(:challenges, ids)
  end

  @doc """
  Get a challenge tier by ID.
  """
  @spec get_challenge_tier(non_neg_integer()) :: {:ok, map()} | :error
  def get_challenge_tier(id), do: get(:challenge_tiers, id)

  # World Location queries

  @doc """
  Get a world location by ID.
  """
  @spec get_world_location(non_neg_integer()) :: {:ok, map()} | :error
  def get_world_location(id), do: get(:world_locations, id)

  @doc """
  Get world locations for a world.
  Uses secondary index for O(1) lookup.
  """
  @spec get_world_locations_for_world(non_neg_integer()) :: [map()]
  def get_world_locations_for_world(world_id) do
    ids = lookup_index(:world_locations_by_world, world_id)
    fetch_by_ids(:world_locations, ids)
  end

  @doc """
  Get world locations for a zone.
  Uses secondary index for O(1) lookup.
  """
  @spec get_world_locations_for_zone(non_neg_integer()) :: [map()]
  def get_world_locations_for_zone(zone_id) do
    ids = lookup_index(:world_locations_by_zone, zone_id)
    fetch_by_ids(:world_locations, ids)
  end

  @doc """
  Get a bind point by ID.
  """
  @spec get_bind_point(non_neg_integer()) :: {:ok, map()} | :error
  def get_bind_point(id), do: get(:bind_points, id)

  # Prerequisite queries

  @doc """
  Get a prerequisite by ID.
  """
  @spec get_prerequisite(non_neg_integer()) :: {:ok, map()} | :error
  def get_prerequisite(id), do: get(:prerequisites, id)

  # Character Creation API

  @doc """
  Get a character creation template by ID.

  The CharacterCreation table maps CharacterCreationId to race, class, sex, faction,
  and starting items. Used during character creation to resolve the template. The
  templates this server accepts beyond the table (`AddedCreations`) are found here
  alone, by id: `get_all_character_creations/0` does not list them.
  """
  @spec get_character_creation(non_neg_integer()) :: {:ok, map()} | :error
  def get_character_creation(id) do
    case AddedCreations.copy_of(id) do
      nil ->
        get(:character_creations, id)

      {template, _race} ->
        with {:ok, row} <- get(:character_creations, template),
          do: {:ok, AddedCreations.build(id, row)}
    end
  end

  @doc "Client Class table entry (innate, attack and resurrect spells per class)."
  @spec get_class(non_neg_integer()) :: {:ok, map()} | :error
  def get_class(class_id), do: get(:classes, class_id)

  @doc "SpellLevel entries for a class: which Spell4 ids unlock at which character level."
  @spec get_class_spell_levels(non_neg_integer()) :: [map()]
  def get_class_spell_levels(class_id) do
    :spell_levels
    |> list()
    |> Enum.filter(&(&1.classId == class_id))
    |> Enum.sort_by(&{&1.characterLevel, &1.id})
  end

  @doc "Client Spell4Base entry (ability identity: name, spell type, cast method, targeting)."
  @spec get_spell4_base(non_neg_integer()) :: {:ok, map()} | :error
  def get_spell4_base(id), do: get(:spell4_bases, id)

  @doc """
  The Spell4TargetMechanics `targetType` of a Spell4 row's base (Spell4Base
  `spell4TargetMechanicId`): how the client aims the spell. 4 is a point on the ground the player
  places (sent with ClientMoveToCast or ClientCastObjectiveAbility). `nil` when a table or row is
  missing.
  """
  @spec spell4_target_type(map()) :: non_neg_integer() | nil
  def spell4_target_type(%{base_spell_id: base}) do
    with {:ok, %{spell4TargetMechanicId: id}} <- get_spell4_base(base),
         {:ok, %{targetType: type}} <- get(:spell4_target_mechanics, id) do
      type
    else
      _ -> nil
    end
  end

  def spell4_target_type(_spell4), do: nil

  @doc """
  The invisible unit a ground-targeted Spell4 is aimed at: its base's (Spell4Base)
  `creature2IdPositionalAoe`, a Creature2 such as 4064 or 16623 ("Invisible Unit for Field Spell
  Visuals"). `nil` when the base names none or a table is missing.
  """
  @spec spell4_positional_unit(map()) :: pos_integer() | nil
  def spell4_positional_unit(%{base_spell_id: base}) do
    case get_spell4_base(base) do
      {:ok, %{creature2IdPositionalAoe: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  def spell4_positional_unit(_spell4), do: nil

  @doc """
  A PositionalRequirement row (the cone of prerequisite type 108): `angleCenter` and
  `angleRange` in degrees, `flags`. `nil` for an unknown id or when the table wasn't extracted.
  """
  @spec positional_requirement(non_neg_integer()) :: map() | nil
  def positional_requirement(id) do
    case get(:positional_requirements, id) do
      {:ok, row} -> row
      _ -> nil
    end
  end

  @doc """
  A Spell4's AoE target constraints (Spell4 `spell4AoeTargetConstraintsId`, a
  Spell4AoeTargetConstraints row): `angle` (degrees), `targetCount`, `minRange`, `maxRange`
  and `targetSelection`. `nil` when the spell names none or a table is missing.
  """
  @spec spell4_aoe_target_constraints(non_neg_integer()) :: map() | nil
  def spell4_aoe_target_constraints(spell4_id) do
    with {:ok, %{spell4AoeTargetConstraintsId: id}} when is_integer(id) and id > 0 <-
           get(:spell4_aoe_targets, spell4_id),
         {:ok, constraints} <- get(:spell4_aoe_target_constraints, id) do
      constraints
    else
      _ -> nil
    end
  end

  @doc """
  The prerequisite a Spell4's area takes its units first from (Spell4
  `prerequisiteIdAoePreferredTarget`, 73 rows: Mending Probes' 43686); `nil` when it names none.
  """
  @spec spell4_aoe_preferred_target(non_neg_integer()) :: pos_integer() | nil
  def spell4_aoe_preferred_target(spell4_id) do
    case get(:spell4_aoe_targets, spell4_id) do
      {:ok, %{prerequisiteIdAoePreferredTarget: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  @doc """
  The prerequisite every unit a Spell4's area takes must meet (Spell4 `prerequisiteIdAoeTarget`:
  Super-Invulnotron's Pillar - Damage 77139, players only); `nil` when it names none.
  """
  @spec spell4_aoe_target_prerequisite(non_neg_integer()) :: pos_integer() | nil
  def spell4_aoe_target_prerequisite(spell4_id) do
    case get(:spell4_aoe_targets, spell4_id) do
      {:ok, %{prerequisiteIdAoeTarget: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  @doc """
  A CCStateAdditionalData row (the id a CCStateSet effect names in `dataBits07`): `ccStatesId`,
  `dataInt00`..`dataInt04`, `dataFloat00`..`dataFloat04`. `nil` when there is none or the table
  is missing.
  """
  @spec cc_state_additional_data(non_neg_integer() | nil) :: map() | nil
  def cc_state_additional_data(id) when is_integer(id) and id > 0 do
    case get(:cc_state_additional_data, id) do
      {:ok, row} -> row
      _ -> nil
    end
  end

  def cc_state_additional_data(_id), do: nil

  @doc """
  Button `index` (0-11) of ActionBarShortcutSet `set_id`: `{shortcut_type, object_id}`
  (types 6, 7 and 10 name a Spell4: 7 is the rocket bike's set 320), or `nil` when the slot is empty or the table is missing.
  """
  @spec action_bar_shortcut(non_neg_integer(), non_neg_integer()) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def action_bar_shortcut(set_id, index) when is_integer(set_id) and index in 0..11 do
    n = index |> Integer.to_string() |> String.pad_leading(2, "0")

    with {:ok, row} <- get(:action_bar_shortcut_sets, set_id),
         type when is_integer(type) and type > 0 <-
           Map.get(row, String.to_atom("shortcutType" <> n)) do
      {type, Map.get(row, String.to_atom("objectId" <> n), 0)}
    else
      _ -> nil
    end
  end

  def action_bar_shortcut(_set_id, _index), do: nil

  @doc """
  The missile the client times a Spell4's hits by: its first client missile (Spell4
  `spell4ClientMissileId00`, a Spell4ClientMissile row: `castStage`, `clientDelay`,
  `birthDuration`, `speedMps`, `modelEventIdDelayedBy`, ...), with the Spell4's
  `minMissileSpeed` as `:extra_ms`. `nil` when the spell has none or a table is missing.
  """
  @spec spell4_timing_missile(non_neg_integer()) :: map() | nil
  def spell4_timing_missile(spell4_id) do
    with {:ok, %{spell4ClientMissileId00: id} = row} when is_integer(id) and id > 0 <-
           get(:spell4_missiles, spell4_id),
         {:ok, missile} <- get(:spell4_client_missiles, id) do
      Map.put(missile, :extra_ms, Map.get(row, :minMissileSpeed, 0) || 0)
    else
      _ -> nil
    end
  end

  @doc """
  The ModelSequence a Spell4's caster plays (its visual group's primary caster VisualEffect,
  0x140540c10), swapped for the caster's weapon (`weapon`, a ModelSequenceByWeapon index 1-10, 0
  for none). `nil` when the spell has none or ModelEvents.json is missing.
  """
  @spec spell_sequence(non_neg_integer(), non_neg_integer()) :: pos_integer() | nil
  def spell_sequence(spell4_id, weapon \\ 0) do
    case get(:spell_sequences, spell4_id) do
      {:ok, %{sequence: sequence}} when is_integer(sequence) and sequence > 0 ->
        with true <- weapon in 1..10,
             {:ok, %{weapons: weapons}} <- get(:weapon_sequences, sequence),
             swapped when is_integer(swapped) and swapped > 0 <- Enum.at(weapons, weapon - 1) do
          swapped
        else
          _ -> sequence
        end

      _ ->
        nil
    end
  end

  @doc """
  The model a Creature2DisplayInfo shows and the ModelSequenceByWeapon index of a weapon among its items, 0 in
  every row (what a creature holds is `held_weapon/1`): `{model, weapon}`, or `nil` when the model has no hit times.
  """
  @spec display_model(non_neg_integer() | nil) :: {pos_integer(), non_neg_integer()} | nil
  def display_model(display_info) when is_integer(display_info) and display_info > 0 do
    case get(:display_models, display_info) do
      {:ok, %{model: model} = row} -> {model, Map.get(row, :weapon, 0) || 0}
      _ -> nil
    end
  end

  def display_model(_display_info), do: nil

  @doc "The model of a Race (`sex` 0 male, 1 female), or `nil` when it has no hit times."
  @spec race_model(non_neg_integer() | nil, non_neg_integer() | nil) :: pos_integer() | nil
  def race_model(race, sex) when is_integer(race) do
    with {:ok, row} <- get(:race_models, race),
         model when is_integer(model) and model > 0 <-
           if(sex == 1, do: row.female, else: row.male) do
      model
    else
      _ -> nil
    end
  end

  def race_model(_race, _sex), do: nil

  @doc """
  How long into ModelSequence `sequence` a model's animation reaches ModelEvent `event` (ms; 2 is
  Hit), as the client reads it from the model (0x1402f6fd0); 0 when it doesn't.
  """
  @spec model_event_ms(pos_integer() | nil, pos_integer() | nil, pos_integer()) ::
          non_neg_integer()
  def model_event_ms(model, sequence, event) when is_integer(model) and is_integer(sequence) do
    case get(:model_hits, model) do
      {:ok, %{hits: hits}} ->
        Enum.find_value(hits, 0, fn
          [^sequence, ^event, ms] -> ms
          _ -> nil
        end)

      _ ->
        0
    end
  end

  def model_event_ms(_model, _sequence, _event), do: 0

  @model_event_hit 2

  @doc """
  Does a model have an animation for ModelSequence `sequence`, its own or one up the fallback chain? (A ModelEvents.json
  without `plays` does not say: one with a Hit, then.)
  """
  @spec model_plays?(pos_integer() | nil, pos_integer() | nil) :: boolean()
  def model_plays?(model, sequence) when is_integer(model) and is_integer(sequence) do
    case get(:model_hits, model) do
      {:ok, %{plays: plays}} -> sequence in plays
      _ -> model_event_ms(model, sequence, @model_event_hit) > 0
    end
  end

  def model_plays?(_model, _sequence), do: false

  @doc "The file name of a model (as `display_model/1` numbers it), in lower case; `nil` for an unknown one."
  @spec model_file(pos_integer() | nil) :: String.t() | nil
  def model_file(model) when is_integer(model) do
    with {:ok, %{path: path}} when is_binary(path) <- get(:model_hits, model), do: Path.basename(path), else: (_ -> nil)
  end

  def model_file(_model), do: nil

  @doc """
  The weapon a creature holds, `{item2_type, weapon}` (`weapon` a ModelSequenceByWeapon index, 1-10), or `nil`: the
  ItemDisplay its Creature2 row names in `itemIdDisplayItemRight`. No Creature2DisplayInfo has a weapon.
  """
  @spec held_weapon(non_neg_integer() | nil) :: {pos_integer(), 1..10} | nil
  def held_weapon(creature_id) when is_integer(creature_id) do
    with {:ok, %{itemIdDisplayItemRight: display}} when is_integer(display) and display > 0 <- get_creature_full(creature_id),
         {:ok, %{type: type, weapon: weapon}} <- get(:item_weapons, display) do
      {type, weapon}
    else
      _ -> nil
    end
  end

  def held_weapon(_creature_id), do: nil

  @doc """
  Client ClientSideInteraction row (the window of a castMethod 5 spell, named by its Spell4Base
  `clientSideInteractionId`): `interactionType`, `threshold`, `duration` (ms), `flags`, ...
  """
  @spec get_client_side_interaction(non_neg_integer()) :: {:ok, map()} | :error
  def get_client_side_interaction(id), do: get(:client_side_interactions, id)

  @doc """
  Client UnitVehicle row (a vehicle's seats, named by Creature2 `unitVehicleId`): `numberPilots`,
  `numberPassengers`, `numberGunners`, `vehicleTypeEnum`, `flags`.
  """
  @spec get_unit_vehicle(non_neg_integer()) :: {:ok, map()} | :error
  def get_unit_vehicle(id), do: get(:unit_vehicles, id)

  @doc "Spell4 ids for every rank of a base ability, without loading the spell records."
  @spec spell4_ids_for_base(non_neg_integer()) :: [non_neg_integer()]
  def spell4_ids_for_base(base_id), do: lookup_index(:spells_by_base, base_id)

  @doc "The Spell4 entry for a Spell4Base id at a tier (TierIndex), if any."
  @spec get_spell4_for_tier(non_neg_integer(), non_neg_integer()) :: {:ok, map()} | :error
  def get_spell4_for_tier(spell4_base_id, tier) do
    spell4_ids_for_base(spell4_base_id)
    |> then(&fetch_by_ids(:spells, &1))
    |> Enum.find(&(&1.tier_index == tier))
    |> case do
      nil -> :error
      spell4 -> {:ok, spell4}
    end
  end

  @doc """
  The ItemSpecial row (`prerequisiteIdGeneric00`, `spell4IdOnActivate`, ...) of an
  Item2 id whose special casts a spell when the item is used, else `nil`.
  """
  @spec get_item_special(non_neg_integer()) :: map() | nil
  def get_item_special(item_id) do
    with {:ok, %{itemSpecialId00: special_id}} <- get(:item_special_links, item_id),
         {:ok, special} <- get(:item_specials, special_id) do
      special
    else
      _ -> nil
    end
  end

  @doc "Cooldown time (ms) of a SpellCoolDown entry (e.g. a spell's global cooldown id)."
  @spec get_spell_cooldown_time(non_neg_integer()) :: non_neg_integer() | nil
  def get_spell_cooldown_time(id) do
    case get(:spell_cooldowns, id) do
      {:ok, %{cooldownTime: ms}} -> ms
      _ -> nil
    end
  end

  @doc """
  Spell4Effects rows for a Spell4 id, in execution order (orderIndex).

  Rows are stored sparse: zero-valued fields are absent, so read them with
  `Map.get(effect, field, 0)`.
  """
  @spec get_spell4_effects(non_neg_integer()) :: [map()]
  def get_spell4_effects(spell4_id) do
    :effects_by_spell
    |> lookup_index(spell4_id)
    |> then(&fetch_by_ids(:spell4_effects, &1))
    |> Enum.map(&override_effect/1)
    |> Enum.sort_by(&{Map.get(&1, :orderIndex, 0), &1.id})
  end

  # A designed change to the row (`priv/data/spell_effect_overrides.json`): its
  # fields replace the client's.
  defp override_effect(effect) do
    case get(:spell_effect_overrides, effect.id) do
      {:ok, %{fields: fields}} -> Map.merge(effect, fields)
      _ -> effect
    end
  end

  @doc "TelegraphDamage entries (shapes) a Spell4 uses."
  @spec get_spell4_telegraphs(non_neg_integer()) :: [map()]
  def get_spell4_telegraphs(spell4_id) do
    :telegraphs_by_spell
    |> lookup_index(spell4_id)
    |> then(&fetch_by_ids(:spell4_telegraphs, &1))
    |> Enum.flat_map(fn link ->
      case get(:telegraph_damage, link.telegraphDamageId) do
        {:ok, telegraph} -> [telegraph]
        :error -> []
      end
    end)
  end

  @doc """
  An AMP (client EldanAugmentation row): `classId` (0 = every class, 16 =
  the client's unused test rows), `powerCost`, `eldanAugmentationIdRequired`
  (the AMP that must be active first), `spell4IdAugment` (the passive spell it
  applies, 0 for none), `item2IdUnlock` (non-zero: an "inlaid" AMP that must be
  unlocked first), `eldanAugmentationCategoryId` and `categoryTier` (0-2).
  """
  @spec get_eldan_augmentation(non_neg_integer()) :: {:ok, map()} | :error
  def get_eldan_augmentation(id), do: get(:eldan_augmentations, id)

  @doc "The AMPs a class can take: its own and the shared (class 0) ones, by id."
  @spec eldan_augmentations_for_class(non_neg_integer()) :: [map()]
  def eldan_augmentations_for_class(class_id) do
    :eldan_augmentations
    |> list()
    |> Enum.filter(&(&1.classId in [0, class_id]))
    |> Enum.sort_by(& &1.id)
  end

  @doc "An AMP category (client EldanAugmentationCategory): tier 2 and 3 unlock costs."
  @spec get_eldan_category(non_neg_integer()) :: {:ok, map()} | :error
  def get_eldan_category(id), do: get(:eldan_categories, id)

  @doc "All AMP categories, by id."
  @spec eldan_categories() :: [map()]
  def eldan_categories do
    :eldan_categories |> list() |> Enum.sort_by(& &1.id)
  end

  @doc "Character level each ability tier index needs (Spell4TierRequirements): `%{tier_index => level}`."
  @spec spell_tier_levels() :: %{pos_integer() => non_neg_integer()}
  def spell_tier_levels do
    :spell_tier_requirements
    |> list()
    |> Map.new(&{&1.tierIndex, &1.levelRequirement})
  end

  @doc "ActionSlotPrereq rows: the prerequisite that unlocks each LAS slot index."
  @spec action_slot_prereqs() :: [map()]
  def action_slot_prereqs do
    :action_slot_prereqs |> list() |> Enum.sort_by(& &1.slotIndex)
  end

  @doc """
  An ability's tiers (`[[tier_index, spell4_id, ability_point_cost], ...]`),
  for a Spell4Base with more than one; `:error` for single-tier spells.
  """
  @spec get_ability_tiers(non_neg_integer()) :: {:ok, [[non_neg_integer()]]} | :error
  def get_ability_tiers(spell4_base_id) do
    case get(:ability_tiers, spell4_base_id) do
      {:ok, %{tiers: tiers}} -> {:ok, tiers}
      _ -> :error
    end
  end

  @doc "XpPerLevel entry (minXpForLevel, baseQuestXpPerLevel, ...) for a level."
  @spec get_xp_per_level(non_neg_integer()) :: {:ok, map()} | :error
  def get_xp_per_level(level), do: get(:xp_per_level, level)

  @doc "Quest2Difficulty entry (xpMultiplier, cashRewardMultiplier, ...) by id."
  @spec get_quest2_difficulty(non_neg_integer()) :: {:ok, map()} | :error
  def get_quest2_difficulty(id), do: get(:quest2_difficulties, id)

  @doc "CommunicatorMessages entry by id (sparse: absent columns are 0)."
  @spec get_communicator_message(non_neg_integer()) :: {:ok, map()} | :error
  def get_communicator_message(id), do: get(:communicator_messages, id)

  @doc "TargetGroup entry (type, data0..data6) by id."
  @spec get_target_group(non_neg_integer()) :: {:ok, map()} | :error
  def get_target_group(id), do: get(:target_groups, id)

  @doc """
  The WorldLocation2 ids a QuestObjective's `questDirectionId` leads through, in the table's order:
  one per QuestDirectionEntry (an entry names a WorldLocation2 and the WorldZone it is in), from the
  innermost zone out to the world. The first is where the objective is. `[]` for 0 or an unknown id.
  """
  @spec quest_direction_locations(non_neg_integer()) :: [non_neg_integer()]
  def quest_direction_locations(0), do: []

  def quest_direction_locations(direction_id) do
    case get(:quest_directions, direction_id) do
      {:ok, direction} ->
        for i <- 0..15,
            entry_id =
              Map.get(
                direction,
                String.to_atom(
                  "questDirectionEntryId" <> String.pad_leading(Integer.to_string(i), 2, "0")
                ),
                0
              ),
            entry_id != 0,
            {:ok, entry} <- [get(:quest_direction_entries, entry_id)],
            location = Map.get(entry, :worldLocation2Id, 0),
            location != 0,
            do: location

      :error ->
        []
    end
  end

  @doc """
  World entry (assetPath, type, flags, localizedTextIdName, item level range,
  primeLevelOffset/Max, veteranTierScalingType, rewardRotationContentId) by id.
  """
  @spec get_world(non_neg_integer()) :: {:ok, map()} | :error
  def get_world(id), do: get(:worlds, id)

  @doc "TaxiNode entry (worldLocation2Id, autoUnlockLevel, flags, ...) by id."
  @spec get_taxi_node(non_neg_integer()) :: {:ok, map()} | :error
  def get_taxi_node(id), do: get(:taxi_nodes, id)

  @doc """
  TaxiRoute entry (taxiNodeIdSource, taxiNodeIdDestination, price, spline2Id)
  by id. `spline2Id` is the Spline2 its flight follows (0: none), matched at
  extraction (tools/tbl_extractor/extract_game_data.py `transform_taxi_routes`).
  """
  @spec get_taxi_route(non_neg_integer()) :: {:ok, map()} | :error
  def get_taxi_route(id), do: get(:taxi_routes, id)

  @doc "GameFormula entry (dataint0..04, datafloat0..04) by id."
  @spec get_game_formula(non_neg_integer()) :: {:ok, map()} | :error
  def get_game_formula(id), do: get(:game_formulas, id)

  # -- Account layer, costumes, dyes, vanity pets (client tables) ---------------------

  @doc "AccountCurrencyType row (`localizedTextId`, `accountItemId`) by currency id."
  @spec get_account_currency_type(non_neg_integer()) :: {:ok, map()} | :error
  def get_account_currency_type(id), do: get(:account_currency_types, id)

  @doc "AccountItem row (item2Id, entitlement, currency, prerequisite, ...) by id."
  @spec get_account_item(non_neg_integer()) :: {:ok, map()} | :error
  def get_account_item(id), do: get(:account_items, id)

  @doc "Entitlement row (`maxCount`, `flags`: 1 character, 2 disabled) by entitlement id."
  @spec get_entitlement(non_neg_integer()) :: {:ok, map()} | :error
  def get_entitlement(id), do: get(:entitlements, id)

  @doc "GenericUnlockEntry row (`genericUnlockTypeEnum`, `unlockObject`) by id."
  @spec get_generic_unlock_entry(non_neg_integer()) :: {:ok, map()} | :error
  def get_generic_unlock_entry(id), do: get(:generic_unlock_entries, id)

  @doc "GenericUnlockSet row (`genericUnlockEntryId00..05`) by id."
  @spec get_generic_unlock_set(non_neg_integer()) :: {:ok, map()} | :error
  def get_generic_unlock_set(id), do: get(:generic_unlock_sets, id)

  @doc "The GenericUnlockSet id an item (a dye) unlocks, or 0."
  @spec item_generic_unlock_set(non_neg_integer()) :: non_neg_integer()
  def item_generic_unlock_set(item_id) do
    case get(:item_generic_unlocks, item_id) do
      {:ok, %{genericUnlockSetId: id}} -> id
      _ -> 0
    end
  end

  @doc """
  The quest `item_id` starts when used (Item2 `quest2IdActivation`; the client offers it
  as a quest giver, NexusForever `QuestManager.QuestAdd(questId, item)`); 0 when it starts none.
  """
  @spec item_quest_activation(non_neg_integer()) :: non_neg_integer()
  def item_quest_activation(item_id) do
    case get(:item_quest_activations, item_id) do
      {:ok, %{quest2IdActivation: id}} -> id
      _ -> 0
    end
  end

  @doc """
  The quest `item_id` needs to be Accepted for its use (Item2 `quest2IdActivationRequired`); 0 when
  it needs none.
  """
  @spec item_quest_activation_required(non_neg_integer()) :: non_neg_integer()
  def item_quest_activation_required(item_id) do
    case get(:item_quest_activations, item_id) do
      {:ok, %{quest2IdActivationRequired: id}} -> id
      _ -> 0
    end
  end

  @doc """
  Quest-gated items nothing else supplies, for the quest that makes them usable: the
  Item2 ids whose `quest2IdActivationRequired` is `quest_id`, whose ItemSpecial casts a
  spell when the item is used, and which no table gives the player some other way (no
  quest pushes or rewards it, and no CollectItem objective asks for it). Sorted, `[]`
  when the quest has none. Computed once at load (`load_quest_activation_items/0`), not
  per accept; the rule is a design (docs/design/designed-values.md, Quests).
  """
  @spec quest_activation_items(non_neg_integer()) :: [non_neg_integer()]
  def quest_activation_items(quest_id) do
    case get(:quest_activation_items, quest_id) do
      {:ok, %{item_ids: item_ids}} -> item_ids
      _ -> []
    end
  end

  @doc "DyeColorRamp row (`flags`, `rampIndex`, `costMultiplier`, `prerequisiteId`) by id."
  @spec get_dye_color_ramp(non_neg_integer()) :: {:ok, map()} | :error
  def get_dye_color_ramp(id), do: get(:dye_color_ramps, id)

  @doc """
  The ItemColorSet of an item, the default colours of its model: its own, else its ItemDisplay's
  (18 pieces of armour have only that one). 0 when it has none, and with tables extracted before
  the fields were kept.
  """
  @spec get_item_color_set_id(non_neg_integer()) :: non_neg_integer()
  def get_item_color_set_id(item_id) do
    own =
      case get(:items, item_id) do
        {:ok, item} -> get_item_field(item, :color_set_id) || 0
        :error -> 0
      end

    if own > 0, do: own, else: item_display_color_set_id(get_item_display_id(item_id))
  end

  # Kept for the displays that can be dyed; the client fills in an undyed one by itself.
  defp item_display_color_set_id(display_id) do
    case get(:item_display_dyes, display_id) do
      {:ok, display} -> Map.get(display, :itemColorSetId, 0)
      _ -> 0
    end
  end

  @doc "The `rampIndex` of an ItemColorSet's three dye channels; `[0, 0, 0]` for an unknown set."
  @spec get_color_set_ramps(non_neg_integer()) :: [non_neg_integer()]
  def get_color_set_ramps(set_id) do
    case get(:item_color_sets, set_id) do
      {:ok, set} ->
        for ramp_id <- [set.dyeColorRampId00, set.dyeColorRampId01, set.dyeColorRampId02] do
          case get_dye_color_ramp(ramp_id) do
            {:ok, %{rampIndex: index}} -> index
            _ -> 0
          end
        end

      :error ->
        [0, 0, 0]
    end
  end

  @doc "Dye channel bits (bit n set: channel n can be dyed) of an ItemDisplay; 0 when it has none."
  @spec item_display_dye_channels(non_neg_integer()) :: non_neg_integer()
  def item_display_dye_channels(display_id) do
    case get(:item_display_dyes, display_id) do
      {:ok, %{dyeChannelFlags: flags}} -> flags
      _ -> 0
    end
  end

  @doc "A vanity pet creature's `displayInfo` (Creature2DisplayInfo id; 0 when its group has no single entry)."
  @spec get_vanity_pet_creature(non_neg_integer()) :: {:ok, map()} | :error
  def get_vanity_pet_creature(creature_id), do: get(:vanity_pet_creatures, creature_id)

  @doc """
  InstancePortal row (`localizedTextIdName`, `minLevel`, `maxLevel`,
  `expectedCompletionTime`, `instancePortalTypeEnum`) by id.
  """
  @spec get_instance_portal(non_neg_integer()) :: {:ok, map()} | :error
  def get_instance_portal(id), do: get(:instance_portals, id)

  @doc """
  MatchingGameMap row (`matchingGameTypeId`, `worldId`, `prerequisiteId`,
  `localizedTextIdName`, ...) by id. The 99 maps the group finder offers.
  """
  @spec get_matching_game_map(non_neg_integer()) :: {:ok, map()} | :error
  def get_matching_game_map(id), do: get(:matching_game_maps, id)

  @doc """
  MatchingGameType row (`matchTypeEnum`, `teamSize`, `minLevel`, `maxLevel`,
  `preparationTimeMS`, `matchTimeMS`, `matchingGameTypeEnumFlags`, ...) by id.
  """
  @spec get_matching_game_type(non_neg_integer()) :: {:ok, map()} | :error
  def get_matching_game_type(id), do: get(:matching_game_types, id)

  @doc "PetFlair row (`unlockBitIndex00/01`, `type`, `spell4Id`, `prerequisiteId`) by id."
  @spec get_pet_flair(non_neg_integer()) :: {:ok, map()} | :error
  def get_pet_flair(id), do: get(:pet_flairs, id)

  # -- Storefront, reward tracks, daily login (client tables) -------------------------

  @doc "StoreDisplayInfo row (`displayType`, `displayValue`, `localizedTextIdName`) by id."
  @spec get_store_display_info(non_neg_integer()) :: {:ok, map()} | :error
  def get_store_display_info(id), do: get(:store_display_infos, id)

  @doc "RewardTrack row (type, prerequisite, `rewardPointCost00..09`, parent track, flags) by id."
  @spec get_reward_track(non_neg_integer()) :: {:ok, map()} | :error
  def get_reward_track(id), do: get(:reward_tracks, id)

  @doc "RewardTrackRewards row (track id, reward point flags, up to three choices) by id."
  @spec get_reward_track_reward(non_neg_integer()) :: {:ok, map()} | :error
  def get_reward_track_reward(id), do: get(:reward_track_rewards, id)

  @doc "DailyLoginReward row (`loginDay`, `rewardObjectValue` = AccountItem id, tier) by id."
  @spec get_daily_login_reward(non_neg_integer()) :: {:ok, map()} | :error
  def get_daily_login_reward(id), do: get(:daily_login_rewards, id)

  @doc """
  RewardRotationEssence row by id: an account currency (`accountCurrencyTypeId`, 15 to 18 the
  Primal Matrix essences) a reward rotation can pay, with the `minPlayerLevel` and
  `worldDifficultyFlags` (1 normal, 2 veteran) it applies to.
  """
  @spec get_reward_rotation_essence(non_neg_integer()) :: {:ok, map()} | :error
  def get_reward_rotation_essence(id), do: get(:reward_rotation_essences, id)

  @doc """
  GuildPerk row by id (`purchaseInfluenceCost`, `activateInfluenceCost`,
  `spell4IdActivate`, `guildPerkIdRequired00..02`, `achievementIdRequired`,
  `luaName`, text ids for title and description).
  """
  @spec get_guild_perk(non_neg_integer()) :: {:ok, map()} | :error
  def get_guild_perk(id), do: get(:guild_perks, id)

  @doc "All GuildPerk rows, by id."
  @spec guild_perks() :: [map()]
  def guild_perks, do: :guild_perks |> list() |> Enum.sort_by(& &1.id)

  @doc """
  All GuildPermission rows by id. The row id is the bit index of the rank
  permission mask (`luaVariable` names it for the Lua UI); `guildTypeEnumFlags`
  has bit `type` set for the guild types the permission applies to.
  """
  @spec guild_permissions() :: [map()]
  def guild_permissions, do: :guild_permissions |> list() |> Enum.sort_by(& &1.id)

  @doc "GuildStandardPart row (`guildStandardPartTypeEnum`, `itemDisplayIdStandard`) by id."
  @spec get_guild_standard_part(non_neg_integer()) :: {:ok, map()} | :error
  def get_guild_standard_part(id), do: get(:guild_standard_parts, id)

  @doc "UnitProperty2 default value for a property id (0.0 for unknown properties)."
  @spec unit_property_default(non_neg_integer()) :: float()
  def unit_property_default(property_id) do
    case get(:unit_properties, property_id) do
      {:ok, %{defaultValue: value}} -> value / 1
      _ -> 0.0
    end
  end

  @doc "Spell4Thresholds rows (further presses of a threshold spell) for a Spell4, by orderIndex."
  @spec get_spell4_thresholds(non_neg_integer()) :: [map()]
  def get_spell4_thresholds(spell4_id) do
    :spell4_thresholds_by_parent
    |> lookup_index(spell4_id)
    |> then(&fetch_by_ids(:spell4_thresholds, &1))
    |> Enum.sort_by(&Map.get(&1, :orderIndex, 0))
  end

  @doc """
  The Spell4Modification rows of a ModifySpell (55) effect row, in the client's order
  (0x1403fcb30): by parameter, then priority, a type 2 row after the others of its priority.
  """
  @spec get_spell4_modifications(non_neg_integer()) :: [map()]
  def get_spell4_modifications(effect_id) do
    :spell4_modifications_by_effect
    |> lookup_index(effect_id)
    |> then(&fetch_by_ids(:spell4_modifications, &1))
    |> Enum.sort_by(fn row ->
      {Map.get(row, :modificationParameterEnum, 0), Map.get(row, :priority, 0),
       Map.get(row, :modificationTypeEnum, 0) == 2, Map.get(row, :id, 0)}
    end)
  end

  @doc """
  The Spell4EffectModification rows of a ModifySpellEffect (56) effect row, in the client's order:
  by parameter, then priority, a type 2 row after the others of its priority.
  """
  @spec get_spell4_effect_modifications(non_neg_integer()) :: [map()]
  def get_spell4_effect_modifications(effect_id) do
    :spell4_effect_modifications_by_effect
    |> lookup_index(effect_id)
    |> then(&fetch_by_ids(:spell4_effect_modifications, &1))
    |> Enum.sort_by(fn row ->
      {Map.get(row, :modificationParameterEnum, 0), Map.get(row, :priority, 0),
       Map.get(row, :modificationTypeEnum, 0) == 2, Map.get(row, :id, 0)}
    end)
  end

  @doc "How an effect type's dataBits 0 to 9 are read (SpellEffectType dataType00-09: 0 or 3 a float, 1 signed, 2 unsigned)."
  @spec get_spell_effect_data_types(non_neg_integer()) :: [non_neg_integer()]
  def get_spell_effect_data_types(effect_type) do
    case get(:spell_effect_types, effect_type) do
      {:ok, row} -> for i <- 0..9, do: Map.get(row, :"dataType0#{i}", 2) || 2
      :error -> List.duplicate(2, 10)
    end
  end

  @doc "The effect groups of a Spell4EffectGroupList row (an effect row's spell4EffectGroupListId)."
  @spec get_spell4_effect_groups(non_neg_integer()) :: [non_neg_integer()]
  def get_spell4_effect_groups(list_id) do
    case get(:spell4_effect_group_lists, list_id) do
      {:ok, row} -> Map.get(row, :groups, [])
      :error -> []
    end
  end

  @doc """
  A Spell4's casting data from `Spell4Casting.json`, or `%{}`.

  Linked cast events retain their original slot, condition and target flags,
  including zero values for the condition or flags.
  """
  @spec get_spell4_casting(non_neg_integer()) :: map()
  def get_spell4_casting(spell4_id) do
    case get(:spell4_casting, spell4_id) do
      {:ok, row} -> row
      :error -> %{}
    end
  end

  @doc """
  A Spell4's aura rules (Spell4Aura.json): `spell4StackGroupId` (default 2),
  `stackPriority` (default 100), `spellCastStealthChange`,
  `spell4IdMechanicAlternateSpell`, `spell4IdPetSwitch`, `spell4GroupListId`,
  `prerequisiteIdCasterPersistence`, `prerequisiteIdTargetPersistence`,
  `uiFlags`, `sharedCooldownUsesReduction` (does cooldown reduction shorten the spell's
  personal and shared cooldowns? missing: an older export). Defaults are filled in.
  """
  @spec get_spell4_aura(non_neg_integer()) :: map()
  def get_spell4_aura(spell4_id) do
    row =
      case get(:spell4_auras, spell4_id) do
        {:ok, row} -> row
        :error -> %{}
      end

    Map.merge(%{spell4StackGroupId: 2, stackPriority: 100}, row)
  end

  @doc "Spell4StackGroup entry (stackCap, stackTypeEnum) by id."
  @spec get_spell4_stack_group(non_neg_integer()) :: {:ok, map()} | :error
  def get_spell4_stack_group(id), do: get(:spell4_stack_groups, id)

  @doc "Spell4Conditions entry (conditionMask, conditionValue) by id."
  @spec get_spell4_conditions(non_neg_integer()) :: {:ok, map()} | :error
  def get_spell4_conditions(id), do: get(:spell4_conditions, id)

  @doc "Spell4CCConditions entry (ccStateMask, ccStateFlagsRequired) by id."
  @spec get_spell4_cc_conditions(non_neg_integer()) :: {:ok, map()} | :error
  def get_spell4_cc_conditions(id), do: get(:spell4_cc_conditions, id)

  @doc "A Spell4's shared cooldown ids (Spell4 spellCoolDownId00-02, SpellCoolDown rows)."
  @spec get_spell4_cooldown_ids(non_neg_integer()) :: [pos_integer()]
  def get_spell4_cooldown_ids(spell4_id) do
    row = get_spell4_aura(spell4_id)

    for key <- [:spellCoolDownId00, :spellCoolDownId01, :spellCoolDownId02],
        id = Map.get(row, key),
        is_integer(id) and id > 0,
        do: id
  end

  @doc "The spell groups (Spell4GroupList) a Spell4 belongs to."
  @spec get_spell4_groups(non_neg_integer()) :: [non_neg_integer()]
  def get_spell4_groups(spell4_id) do
    with list_id when is_integer(list_id) and list_id > 0 <-
           Map.get(get_spell4_aura(spell4_id), :spell4GroupListId),
         {:ok, %{groups: groups}} <- get(:spell4_group_lists, list_id) do
      groups
    else
      _ -> []
    end
  end

  @doc "SpellPhase rows (phaseDelay, phaseFlags) of a multiphase Spell4, by orderIndex."
  @spec get_spell_phases(non_neg_integer()) :: [map()]
  def get_spell_phases(spell4_id) do
    :spell_phases_by_owner
    |> lookup_index(spell4_id)
    |> then(&fetch_by_ids(:spell_phases, &1))
    |> Enum.sort_by(&Map.get(&1, :orderIndex, 0))
  end

  @doc "The ids of the WorldZones whose parent is `zone_id`."
  @spec get_subzone_ids(non_neg_integer()) :: [non_neg_integer()]
  def get_subzone_ids(zone_id), do: lookup_index(:zones_by_parent, zone_id)

  @doc "The Datacube rows of a WorldZone."
  @spec get_zone_datacubes(non_neg_integer()) :: [map()]
  def get_zone_datacubes(zone_id),
    do: fetch_by_ids(:datacubes, lookup_index(:datacubes_by_zone, zone_id))

  @doc "Faction2 entry by id."
  @spec get_faction2(non_neg_integer()) :: {:ok, map()} | :error
  def get_faction2(id), do: get(:factions2, id)

  @doc "Faction2 entries whose parent is `faction_id`."
  @spec get_faction2_children(non_neg_integer()) :: [map()]
  def get_faction2_children(faction_id) do
    :factions_by_parent
    |> lookup_index(faction_id)
    |> then(&fetch_by_ids(:factions2, &1))
  end

  @doc "All Faction2 entries."
  @spec list_factions2() :: [map()]
  def list_factions2, do: list(:factions2)

  @doc "All Faction2Relationship rows."
  @spec list_faction_relationships() :: [map()]
  def list_faction_relationships, do: list(:faction_relationships)

  @doc "CharacterTitle entry (category, name and title text ids, activation spell, lifetime) by id."
  @spec get_character_title(non_neg_integer()) :: {:ok, map()} | :error
  def get_character_title(id), do: get(:character_titles, id)

  @doc "All CharacterTitle entries."
  @spec list_character_titles() :: [map()]
  def list_character_titles, do: list(:character_titles)

  @doc "CharacterTitleCategory entry by id."
  @spec get_character_title_category(non_neg_integer()) :: {:ok, map()} | :error
  def get_character_title_category(id), do: get(:character_title_categories, id)

  @doc "Faction2Relationship rows from `faction_id` (factionId0), in table order."
  @spec get_faction2_relationships(non_neg_integer()) :: [map()]
  def get_faction2_relationships(faction_id) do
    :faction_relationships_by_faction
    |> lookup_index(faction_id)
    |> then(&fetch_by_ids(:faction_relationships, &1))
    |> Enum.sort_by(& &1.id)
  end

  @doc """
  A Creature2DisplayInfo id of a Creature2 display group (Creature2.creature2DisplayGroupId),
  what ServerEntityCreate's DisplayInfo carries; 0 for group 0 or an unknown group. With
  several entries one is picked by weight using `pick` (a float in [0, 1); 0.0, the
  default, takes the first entry). NexusForever's PetEntity does the same lookup.

  An entry whose Creature2DisplayInfo row the client does not have is left out
  (`display_info_or_none/1`), so a group with no other entry gives 0.
  """
  @spec display_info_for_group(non_neg_integer(), float()) :: non_neg_integer()
  def display_info_for_group(group_id, pick \\ 0.0),
    do: pick_group_entry(:creature_display_groups, group_id, pick, &display_info?/1)

  @doc """
  Whether the client has a Creature2DisplayInfo row `display_info_id`. True for any id when that table is not
  loaded, as in a clone without client tables: then there is nothing to check against.
  """
  @spec display_info?(non_neg_integer()) :: boolean()
  def display_info?(display_info_id) do
    table = table_name(:creature_display_infos)
    :ets.member(table, display_info_id) or :ets.info(table, :size) == 0
  end

  @doc """
  `display_info_id` as it can be sent: 0, "no display", in place of one the client does not have.

  The client looks the display of a unit up as it makes the unit or changes its look (0x14047c210). For an id that is
  not in its table it writes an error report with a memory dump, and sends it, before it draws the next frame: the
  game stood still for 0.9 s in a recording. It does so up to three times a session. It looks nothing up for 0. Some of
  the client's own Creature2DisplayGroupEntry rows name displays that its Creature2DisplayInfo does not have.
  """
  @spec display_info_or_none(non_neg_integer()) :: non_neg_integer()
  def display_info_or_none(display_info_id),
    do: if(display_info?(display_info_id), do: display_info_id, else: 0)

  @doc "A Creature2OutfitInfo id of a Creature2 outfit group (like `display_info_for_group/2`)."
  @spec outfit_info_for_group(non_neg_integer(), float()) :: non_neg_integer()
  def outfit_info_for_group(group_id, pick \\ 0.0),
    do: pick_group_entry(:creature_outfit_groups, group_id, pick, fn _outfit_info -> true end)

  @doc """
  The item visuals of a Creature2OutfitInfo as `{item_slot_id, item_display_id, item_color_set_id}` (the slot from the display's
  Item2Type); `[]` for an unknown outfit. A DisguiseOutfit (Spell4 effect 112) names one in dataBits00.
  """
  @spec outfit_visuals(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer(), non_neg_integer()}]
  def outfit_visuals(outfit_info_id) when is_integer(outfit_info_id) and outfit_info_id > 0 do
    case get(:creature_outfit_infos, outfit_info_id) do
      {:ok, %{visuals: visuals}} when is_list(visuals) -> for [slot, display, colour] <- visuals, do: {slot, display, colour}
      _ -> []
    end
  end

  def outfit_visuals(_outfit_info_id), do: []

  defp pick_group_entry(_table, group_id, _pick, _usable?) when not is_integer(group_id) or group_id <= 0,
    do: 0

  defp pick_group_entry(table, group_id, pick, usable?) do
    entries =
      case get(table, group_id) do
        {:ok, %{entries: entries}} -> Enum.filter(entries, fn [info, _weight] -> usable?.(info) end)
        _ -> []
      end

    case entries do
      [_ | _] ->
        total = entries |> Enum.map(fn [_, w] -> max(w, 0) end) |> Enum.sum()
        target = pick * total

        Enum.reduce_while(entries, 0, fn [info, w], acc ->
          if acc + max(w, 0) > target, do: {:halt, {:found, info}}, else: {:cont, acc + max(w, 0)}
        end)
        |> case do
          {:found, info} -> info
          _ -> entries |> List.first() |> hd()
        end

      _ ->
        0
    end
  end

  @doc "Creature2ModelInfo hit radius (nil when the model is unknown)."
  @spec get_model_hit_radius(non_neg_integer()) :: float() | nil
  def get_model_hit_radius(model_info_id) do
    case get(:creature_model_infos, model_info_id) do
      {:ok, info} -> Map.get(info, :hitRadius, 0) / 1
      :error -> nil
    end
  end

  @doc "Creature2DisplayInfo `{hit_radius, scale}` (nil when the display is unknown)."
  @spec get_display_hit_radius(non_neg_integer()) :: {float(), float()} | nil
  def get_display_hit_radius(display_info_id) do
    case get(:creature_display_infos, display_info_id) do
      {:ok, info} -> {Map.get(info, :hitRadius, 0) / 1, (Map.get(info, :scale) || 1.0) / 1}
      :error -> nil
    end
  end

  @doc "Creature2ModelInfo land run speed (units/s; nil when the model is unknown)."
  @spec get_model_run_speed(non_neg_integer()) :: float() | nil
  def get_model_run_speed(model_info_id) do
    case get(:creature_model_infos, model_info_id) do
      {:ok, %{runLand: speed}} when is_number(speed) and speed > 0 -> speed / 1
      _ -> nil
    end
  end

  @doc "A creature model's walking speed on land (Creature2ModelInfo walkLand), or nil."
  @spec get_model_walk_speed(non_neg_integer()) :: float() | nil
  def get_model_walk_speed(model_info_id) do
    case get(:creature_model_infos, model_info_id) do
      {:ok, %{walkLand: speed}} when is_number(speed) and speed > 0 -> speed / 1
      _ -> nil
    end
  end

  @doc """
  The auto-attack Spell4 of a creature model (Creature2ModelInfo id), derived
  at extraction from the model's family (tools/tbl_extractor
  transform_creature_auto_attacks). nil when the model has no entry.
  """
  @spec get_creature_auto_attack(non_neg_integer()) :: non_neg_integer() | nil
  def get_creature_auto_attack(model_info_id) do
    case get(:creature_auto_attacks, model_info_id) do
      {:ok, %{spell4Id: id}} -> id
      :error -> nil
    end
  end

  @doc """
  The auto-attack Spell4 of the model a Creature2DisplayInfo draws (tools/tbl_extractor
  transform_creature_display_attacks). 0 for an object; nil when the display has no
  entry.
  """
  @spec get_display_auto_attack(non_neg_integer() | nil) :: non_neg_integer() | nil
  def get_display_auto_attack(display_info_id) when is_integer(display_info_id) do
    case get(:creature_display_attacks, display_info_id) do
      {:ok, %{spell4Id: id}} -> id
      :error -> nil
    end
  end

  def get_display_auto_attack(_display_info_id), do: nil

  @doc """
  A creature a mount spell summons: `%{id, displayInfo, unitVehicleId}`
  (tools/tbl_extractor transform_mount_creatures).

  The table is generated from the client and may lack the creature (a table made before a
  SummonVehicle effect named it). Then the row is derived the way the table derives it: the
  display info is the single entry of the creature's display group, else 0 (Storm the Gates'
  Rocket Bike, 22404, on group 27649 with the entry 25062). Its unitVehicleId is 0; a
  SummonVehicle names its vehicle in the effect.
  """
  @spec get_mount_creature(non_neg_integer()) :: {:ok, map()} | :error
  def get_mount_creature(creature_id) do
    case get(:mount_creatures, creature_id) do
      {:ok, _} = found -> found
      :error -> derive_mount_creature(creature_id)
    end
  end

  defp derive_mount_creature(creature_id) do
    with {:ok, %{display_group_id: group}} <- get(:creatures, creature_id) do
      display_info =
        case get(:creature_display_groups, group) do
          {:ok, %{entries: [[info, _weight]]}} -> info
          _ -> 0
        end

      {:ok, %{id: creature_id, displayInfo: display_info, unitVehicleId: 0}}
    end
  end

  @doc "Load the client's character creation templates (at start-up and in tests; safe to call again)."
  @spec reload_character_creations() :: :ok
  def reload_character_creations do
    load_client_table(
      :character_creations,
      "CharacterCreation.json",
      "charactercreation",
      &AddedCreations.client_rows/1
    )

    :ok
  end

  @doc "List all character creation templates of the client's table."
  @spec get_all_character_creations() :: [map()]
  def get_all_character_creations, do: list(:character_creations)

  @doc """
  The CharacterCustomization rows of a race and sex (race 0: the rows every race shares),
  in table order. `BezgelorProtocol.Customization` reads what can be picked and what a look
  looks like from them.
  """
  @spec customization_rows(non_neg_integer(), non_neg_integer()) :: [map()]
  def customization_rows(race, sex), do: get_customizations_for_race_sex(race, sex)

  @doc """
  The price row of a customization label and value (CharacterCustomizationSelection):
  `{:ok, %{cost: credits, ...}}`, or `:error` when the pair has none. Row 1 is left out,
  as the client leaves it out.
  """
  @spec customization_selection(non_neg_integer(), non_neg_integer()) :: {:ok, map()} | :error
  def customization_selection(label, value) do
    Enum.find_value(list(:customization_selections), :error, fn
      %{id: 1} -> nil
      %{characterCustomizationLabelId: ^label, value: ^value} = row -> {:ok, row}
      _ -> nil
    end)
  end

  @doc "The Faction2 id a customization label belongs to (0: every faction; CharacterCustomizationLabel)."
  @spec customization_label_faction(non_neg_integer()) :: non_neg_integer()
  def customization_label_faction(label) do
    case get(:customization_labels, label) do
      {:ok, %{faction2Id: faction}} when is_integer(faction) -> faction
      _ -> 0
    end
  end

  # Get customizations indexed by race/sex
  defp get_customizations_for_race_sex(race, sex) do
    case :ets.lookup(index_table_name(:customizations_by_race_sex), {race, sex}) do
      [{{^race, ^sex}, entries}] -> entries
      [] -> []
    end
  end

  @doc """
  Get the equipment slot for an item.

  Uses the item's type_id to look up the slot from Item2Type table.

  ## Parameters

  - `item_id` - The item ID

  ## Returns

  The ItemSlot ID (e.g., 1=ArmorChest, 20=WeaponPrimary) or nil if not found.
  """
  @spec get_item_slot(non_neg_integer()) :: non_neg_integer() | nil
  def get_item_slot(item_id) do
    with {:ok, item} <- get(:items, item_id),
         type_id when type_id > 0 <- get_item_type_id(item),
         {:ok, item_type} <- get(:item_types, type_id) do
      # item_type has itemSlotId field
      get_slot_id(item_type)
    else
      _ -> nil
    end
  end

  defp get_item_type_id(item) do
    Map.get(item, "type_id") || Map.get(item, :type_id) || 0
  end

  defp get_slot_id(item_type) do
    Map.get(item_type, "itemSlotId") || Map.get(item_type, :itemSlotId) || 0
  end

  @doc """
  Get default gear visuals for a character class.

  Uses CharacterCreationArmorSet to get display IDs for starting gear.
  Returns visuals for the Arkship creation type (gear set 0).

  ## Parameters

  - `class_id` - The class ID (1=Warrior, 2=Esper, etc.)

  ## Returns

  List of `%{slot: slot_id, display_id: display_id}` maps.
  """
  @spec get_class_gear_visuals(non_neg_integer()) :: [map()]
  def get_class_gear_visuals(class_id) do
    # Find armor set for this class with creationGearSetEnum = 0 (Arkship)
    armor_sets = list(:creation_armor_sets)

    armor_set =
      Enum.find(armor_sets, fn set ->
        set_class = Map.get(set, "classId") || Map.get(set, :classId) || 0
        gear_set = Map.get(set, "creationGearSetEnum") || Map.get(set, :creationGearSetEnum) || 0
        set_class == class_id && gear_set == 0
      end)

    if armor_set do
      # Map display IDs to slots
      # ItemDisplayId00 = WeaponPrimary (slot 20)
      # ItemDisplayId01 = ArmorChest (slot 1)
      # ItemDisplayId02 = ArmorLegs (slot 2)
      # ItemDisplayId03 = ArmorHead (slot 3)
      # ItemDisplayId04 = ArmorShoulder (slot 4)
      # ItemDisplayId05 = ArmorFeet (slot 5)
      # ItemDisplayId06 = ArmorHands (slot 6)
      slot_mapping = [
        # WeaponPrimary
        {"itemDisplayId00", 20},
        # ArmorChest
        {"itemDisplayId01", 1},
        # ArmorLegs
        {"itemDisplayId02", 2},
        # ArmorHead
        {"itemDisplayId03", 3},
        # ArmorShoulder
        {"itemDisplayId04", 4},
        # ArmorFeet
        {"itemDisplayId05", 5},
        # ArmorHands
        {"itemDisplayId06", 6}
      ]

      slot_mapping
      |> Enum.map(fn {key, slot} ->
        display_id = Map.get(armor_set, key) || Map.get(armor_set, String.to_atom(key)) || 0
        if display_id > 0, do: %{slot: slot, display_id: display_id}, else: nil
      end)
      |> Enum.reject(&is_nil/1)
    else
      []
    end
  end

  @doc """
  Get the display ID for an item, resolving through ItemDisplaySource if needed.

  An item with a `display_id` of its own shows that one, also when it has an
  `item_source_id`. One without it uses the ItemDisplaySourceEntry table to
  look up level-scaled visuals, and so does one whose own display belongs to
  another slot or kind of weapon (`display_type_id`): Blighthaven Hand Wraps
  (47492) name a pair of boots, their source names gloves.

  ## Parameters

  - `item_id` - The item ID
  - `power_level` - Optional power level for level-based lookups (defaults to item's power_level)

  ## Returns

  The display ID for the item, or 0 if not found.

  ## Example

      # Item with direct display_id
      Store.get_item_display_id(81344) #=> 4160

      # Item with item_source_id (level-scaled)
      Store.get_item_display_id(28366, 50) #=> varies by level
  """
  @spec get_item_display_id(non_neg_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def get_item_display_id(item_id, power_level \\ nil) do
    case get(:items, item_id) do
      {:ok, item} ->
        item_source_id = get_item_field(item, :item_source_id) || 0
        display_id = get_item_field(item, :display_id) || 0
        item_power_level = power_level || get_item_field(item, :power_level) || 0
        type_id = get_item_field(item, :type_id) || 0

        # The item's own display wins, as in the client's previews (0x14044495c); its source is asked only
        # without one (0x140444130). The check for another slot is ours: the previews show that display too.
        if item_source_id > 0 and (display_id == 0 or foreign_display?(item, type_id)) do
          # Look up from ItemDisplaySourceEntry by source_id and level
          case resolve_display_from_source(item_source_id, type_id, item_power_level) do
            0 -> display_id
            source_display_id -> source_display_id
          end
        else
          # Use direct display_id
          display_id
        end

      :error ->
        0
    end
  end

  # ItemSlot WeaponPrimary: every kind of weapon goes there; Item2CategoryId tells them apart.
  @weapon_slot 20

  # The item's own display was made for another slot, or for another kind of weapon. `display_type_id` is
  # the display's item2TypeId; false with tables extracted before that field was kept.
  defp foreign_display?(item, type_id) do
    display_type_id = get_item_field(item, :display_type_id) || 0

    with true <- display_type_id not in [0, type_id],
         {:ok, %{itemSlotId: slot} = type} when slot > 0 <- get(:item_types, type_id),
         {:ok, display_type} <- get(:item_types, display_type_id) do
      display_type.itemSlotId != slot or
        (slot == @weapon_slot and
           Map.get(display_type, :Item2CategoryId) != Map.get(type, :Item2CategoryId))
    else
      _ -> false
    end
  end

  # The ItemDisplaySourceEntry row of a source for a type: its only one, whatever the level, or the first
  # whose range holds the level. 0 without one.
  defp resolve_display_from_source(source_id, type_id, power_level) do
    case display_entries(source_id, type_id) do
      [{_, _, display_id}] ->
        display_id || 0

      entries ->
        Enum.find_value(entries, 0, fn {low, high, display_id} ->
          if power_level >= low and power_level <= high, do: display_id || 0
        end)
    end
  end

  # Keep just the ranges for this type, in source order (the first match wins).
  # Items sharing them can have different explicit displays and power levels.
  defp display_entries(source_id, type_id) do
    key = {__MODULE__, :display_entries, source_id, type_id}

    BezgelorData.Derived.memo(key, __MODULE__.module_info(:md5), fn ->
      for entry <- get_display_source_entries(source_id),
          (source_entry_field(entry, :item2TypeId) || 0) == type_id do
        {source_entry_field(entry, :itemMinLevel) || 0,
         source_entry_field(entry, :itemMaxLevel) || 999,
         source_entry_field(entry, :itemDisplayId)}
      end
    end)
  end

  # ItemDisplaySourceEntry fields are camelCase in the extracted data
  # (item2TypeId, itemDisplayId, ...). The lookup used to read Item2TypeId,
  # never matched, and every level-dependent item resolved no display: the
  # starter gear showed only through the class fallback, and the first item
  # with its own display switched that off (issue #70).
  defp source_entry_field(entry, field) do
    capitalized =
      field
      |> Atom.to_string()
      |> then(&(String.upcase(String.first(&1)) <> String.slice(&1, 1..-1//1)))

    Map.get(entry, field) || Map.get(entry, Atom.to_string(field)) ||
      Map.get(entry, String.to_atom(capitalized)) || Map.get(entry, capitalized)
  end

  # Get display source entries for a source_id (uses index)
  defp get_display_source_entries(source_id) do
    case :ets.lookup(index_table_name(:display_sources_by_source_id), source_id) do
      [{^source_id, entries}] -> entries
      [] -> []
    end
  end

  # Helper to get item field with both atom and string key support
  defp get_item_field(item, field) when is_atom(field) do
    Map.get(item, field) || Map.get(item, Atom.to_string(field))
  end

  # Server callbacks

  @impl true
  def init(_opts) do
    # Create ETS tables
    for table <- @tables do
      :ets.new(table_name(table), [:set, :public, :named_table, read_concurrency: true])
    end

    # Create secondary index tables
    for table <- @index_tables do
      :ets.new(index_table_name(table), [:set, :public, :named_table, read_concurrency: true])
    end

    # Values worked out from the tables (BezgelorData.Derived).
    BezgelorData.Derived.new()

    # Load data
    load_data()

    {:ok, %{}}
  end

  @impl true
  def handle_call(:reload, _from, state) do
    load_data()
    {:reply, :ok, state}
  end

  # Private functions

  # The listed names are resolved at compile time: every read of a row asks for one. The last
  # clause of each keeps the answer for any other name.
  for table <- @tables do
    defp table_name(unquote(table)), do: unquote(:"bezgelor_data_#{table}")
  end

  defp table_name(table), do: :"bezgelor_data_#{table}"

  for table <- @index_tables do
    defp index_table_name(unquote(table)), do: unquote(:"bezgelor_index_#{table}")
  end

  defp index_table_name(table), do: :"bezgelor_index_#{table}"

  # Everything worked out from the old tables is dropped with them.
  defp load_data do
    BezgelorData.Derived.loading()

    try do
      load_all_data()
    after
      BezgelorData.Derived.loaded()
    end
  end

  defp load_all_data do
    start_time = System.monotonic_time(:millisecond)
    Logger.info("Loading game data...")

    if DataDir.available?(),
      do: DataDir.report_missing_required(),
      else: DataDir.report_missing()

    DataDir.report_outdated_extracted()

    # The compiled tables must be current (BezgelorData.Compiler): built into the release, or
    # compiled here when the directory is writable. Raises, and the start fails, otherwise.
    compile_start = System.monotonic_time(:millisecond)
    Compiler.ensure!()

    compile_time = System.monotonic_time(:millisecond) - compile_start
    Logger.info("Compile check: #{compile_time}ms")

    # Load creatures first (creatures_full depends on it)
    creatures_start = System.monotonic_time(:millisecond)
    load_table(:creatures, "creatures.json", "creatures")
    load_creatures_full()
    creatures_time = System.monotonic_time(:millisecond) - creatures_start
    Logger.info("Loaded creatures in #{creatures_time}ms")

    # Load all other tables
    tables_start = System.monotonic_time(:millisecond)

    table_loaders = [
      # Core data
      fn -> load_table(:zones, "zones.json", "zones") end,
      fn -> load_table(:spells, "spells.json", "spells") end,
      fn -> load_table(:items, "items.json", "items") end,
      fn -> load_client_table(:item_types, "Item2Type.json", "item2type") end,
      fn ->
        load_client_table(
          :creation_armor_sets,
          "CharacterCreationArmorSet.json",
          "charactercreationarmorset"
        )
      end,
      fn -> load_table(:texts, "texts.json", "texts") end,
      # Housing (BezgelorData.Housing)
      fn ->
        load_client_table(:housing_decor_info, "HousingDecorInfo.json", "housingdecorinfo")
      end,
      fn -> load_client_table(:housing_plot_info, "HousingPlotInfo.json", "housingplotinfo") end,
      fn -> load_client_table(:housing_plot_types, "HousingPlotType.json", "housingplottype") end,
      fn -> load_client_table(:housing_plug_items, "HousingPlugItem.json", "housingplugitem") end,
      fn ->
        load_client_table(
          :housing_property_info,
          "HousingPropertyInfo.json",
          "housingpropertyinfo"
        )
      end,
      fn ->
        load_client_table(
          :housing_residence_info,
          "HousingResidenceInfo.json",
          "housingresidenceinfo"
        )
      end,
      fn ->
        load_client_table(
          :housing_wallpaper_info,
          "HousingWallpaperInfo.json",
          "housingwallpaperinfo"
        )
      end,
      fn ->
        load_client_table(
          :housing_contribution_info,
          "HousingContributionInfo.json",
          "housingcontributioninfo"
        )
      end,
      fn ->
        load_client_table(
          :housing_neighborhood_info,
          "HousingNeighborhoodInfo.json",
          "housingneighborhoodinfo"
        )
      end,
      fn -> load_client_table(:housing_map_info, "HousingMapInfo.json", "housingmapinfo") end,
      fn ->
        load_client_table(
          :housing_decor_limit_categories,
          "HousingDecorLimitCategory.json",
          "housingdecorlimitcategory"
        )
      end,
      fn ->
        load_client_table(:housing_decor_types, "HousingDecorType.json", "housingdecortype")
      end,
      fn -> load_client_table(:housing_builds, "HousingBuild.json", "housingbuild") end,
      fn ->
        load_client_table(:item_housing_decor, "Item2HousingDecor.json", "item2housingdecor")
      end,
      fn -> load_client_table(:character_titles, "CharacterTitle.json", "charactertitle") end,
      fn ->
        load_client_table(
          :character_title_categories,
          "CharacterTitleCategory.json",
          "charactertitlecategory"
        )
      end,
      # Tradeskill data
      fn -> load_client_table(:tradeskills, "Tradeskill.json", "tradeskill") end,
      fn -> load_client_table(:tradeskill_tiers, "TradeskillTier.json", "tradeskilltier") end,
      fn ->
        load_client_table(
          :tradeskill_schematics,
          "TradeskillSchematic2.json",
          "tradeskillschematic2"
        )
      end,
      fn ->
        load_client_table(:tradeskill_additives, "TradeskillAdditive.json", "tradeskilladditive")
      end,
      fn ->
        load_client_table(:tradeskill_catalysts, "TradeskillCatalyst.json", "tradeskillcatalyst")
      end,
      fn ->
        load_client_table(
          :tradeskill_catalyst_orderings,
          "TradeskillCatalystOrdering.json",
          "tradeskillcatalystordering"
        )
      end,
      fn ->
        load_client_table(
          :tradeskill_talent_tiers,
          "TradeskillTalentTier.json",
          "tradeskilltalenttier"
        )
      end,
      fn -> load_client_table(:tradeskill_bonuses, "TradeskillBonus.json", "tradeskillbonus") end,
      fn ->
        load_client_table(
          :tradeskill_harvesting_infos,
          "TradeskillHarvestingInfo.json",
          "tradeskillharvestinginfo"
        )
      end,
      fn ->
        load_client_table(:tradeskill_materials, "TradeskillMaterial.json", "tradeskillmaterial")
      end,
      fn ->
        load_client_table(
          :tradeskill_material_categories,
          "TradeskillMaterialCategory.json",
          "tradeskillmaterialcategory"
        )
      end,
      fn ->
        load_client_table(
          :tradeskill_proficiencies,
          "TradeskillProficiency.json",
          "tradeskillproficiency"
        )
      end,
      fn -> load_client_table(:item_tradeskill, "Item2Tradeskill.json", "item2tradeskill") end,
      fn ->
        load_client_table(
          :tradeskill_achievement_rewards,
          "TradeskillAchievementReward.json",
          "tradeskillachievementreward"
        )
      end,
      fn ->
        load_client_table(
          :tradeskill_creatures,
          "TradeskillCreatures.json",
          "tradeskillcreatures"
        )
      end,
      # Public events data (client tables)
      fn -> load_client_table(:public_events, "public_events.json", "publicevent") end,
      fn ->
        load_client_table(
          :public_event_objectives,
          "public_event_objectives.json",
          "publiceventobjective"
        )
      end,
      fn ->
        load_client_table(:public_event_teams, "public_event_teams.json", "publiceventteam")
      end,
      fn ->
        load_client_table(:public_event_votes, "public_event_votes.json", "publiceventvote")
      end,
      fn ->
        load_client_table(:public_event_depots, "public_event_depots.json", "publiceventdepot")
      end,
      fn ->
        load_client_table(
          :public_event_custom_stats,
          "public_event_custom_stats.json",
          "publiceventcustomstat"
        )
      end,
      fn ->
        load_client_table(
          :public_event_bomb_deployments,
          "public_event_bomb_deployments.json",
          "publiceventobjectivebombdeployment"
        )
      end,
      fn ->
        load_client_table(
          :public_event_gather_resources,
          "public_event_gather_resources.json",
          "publiceventobjectivegatherresource"
        )
      end,
      fn ->
        load_client_table(
          :public_event_virtual_item_depots,
          "public_event_virtual_item_depots.json",
          "publiceventvirtualitemdepot"
        )
      end,
      fn -> load_client_table(:virtual_items, "virtual_items.json", "virtualitem") end,
      # Instance/dungeon data
      fn -> load_mythic_affixes() end,
      # PvP data
      fn -> load_warplot_plugs() end,
      # Hoverboard speed pads and holorings (designed, BezgelorWorld.Zone.SpeedPads)
      fn -> load_speed_pads() end,
      fn -> load_kill_reputation_places() end,
      # The taxi vehicle of a flight (designed, BezgelorWorld.Taxi.vehicle/1)
      fn -> load_taxi_vehicles() end,
      # The quest vehicles' routes (BezgelorWorld.VehicleRoutes)
      fn -> load_vehicle_routes() end,
      # The escort and tour objectives' routes (BezgelorWorld.Escorts)
      fn -> load_escort_routes() end,
      fn -> load_spell_effect_overrides() end,
      # The creature that drops a quest's starter item (designed)
      fn -> load_quest_starter_drops() end,
      # The creatures that drop a CollectItem objective's item (designed)
      fn -> load_collect_drops() end,
      # The items a creature drops that no table names (designed)
      fn -> load_creature_item_drops() end,
      # What a housing decor chest gives (reference and derived)
      fn -> load_decor_chests() end,
      # Spawn data
      fn -> load_creature_spawns() end,
      # Quest data
      fn -> load_client_table(:quests, "quests.json", "quest2") end,
      fn -> load_client_table(:quest_objectives, "quest_objectives.json", "questobjective") end,
      fn ->
        load_client_table_with_fk(:quest_rewards, "quest_rewards.json", "quest2reward", :quest2Id)
      end,
      fn -> load_client_table(:quest_categories, "quest_categories.json", "questcategory") end,
      fn -> load_client_table(:quest_hubs, "quest_hubs.json", "questhub") end,
      # NPC/Vendor data
      fn ->
        load_table(:npc_vendors, "npc_vendors.json", "npc_vendors")
        rows = BezgelorData.DecorSources.vendor_rows()
        :ets.insert(table_name(:npc_vendors), Enum.map(rows, &{&1.id, &1}))
      end,
      fn -> load_vendor_inventories() end,
      fn ->
        load_client_table(
          :creature_affiliations,
          "creature_affiliations.json",
          "creature2affiliation"
        )
      end,
      # Dialogue data
      fn -> load_client_table(:gossip_entries, "gossip_entries.json", "gossipentry") end,
      fn -> load_client_table(:gossip_sets, "gossip_sets.json", "gossipset") end,
      # Achievement data
      fn -> load_client_table(:achievements, "achievements.json", "achievement") end,
      fn ->
        load_client_table(
          :achievement_categories,
          "achievement_categories.json",
          "achievementcategory"
        )
      end,
      fn ->
        load_client_table(
          :achievement_checklists,
          "achievement_checklists.json",
          "achievementchecklist"
        )
      end,
      # Path data
      fn -> load_client_table(:path_missions, "path_missions.json", "pathmission") end,
      fn -> load_client_table(:path_episodes, "path_episodes.json", "pathepisode") end,
      fn -> load_client_table(:path_rewards, "path_rewards.json", "pathreward") end,
      fn -> load_client_table(:path_levels, "PathLevel.json", "pathlevel") end,
      fn ->
        load_client_table(
          :path_soldier_assassinates,
          "PathSoldierAssassinate.json",
          "pathsoldierassassinate"
        )
      end,
      fn -> load_client_table(:path_soldier_swats, "PathSoldierSWAT.json", "pathsoldierswat") end,
      fn ->
        load_client_table(
          :path_soldier_activates,
          "PathSoldierActivate.json",
          "pathsoldieractivate"
        )
      end,
      fn ->
        load_client_table(
          :path_explorer_activates,
          "PathExplorerActivate.json",
          "pathexploreractivate"
        )
      end,
      fn ->
        load_client_table(:path_soldier_events, "PathSoldierEvent.json", "pathsoldierevent")
      end,
      fn ->
        load_client_table(
          :path_soldier_event_waves,
          "PathSoldierEventWave.json",
          "pathsoldiereventwave"
        )
      end,
      fn ->
        load_client_table(
          :path_soldier_tower_defenses,
          "PathSoldierTowerDefense.json",
          "pathsoldiertowerdefense"
        )
      end,
      fn ->
        load_client_table(:path_explorer_areas, "PathExplorerArea.json", "pathexplorerarea")
      end,
      fn ->
        load_client_table(:path_explorer_nodes, "PathExplorerNode.json", "pathexplorernode")
      end,
      fn ->
        load_client_table(
          :path_explorer_scavenger_hunts,
          "PathExplorerScavengerHunt.json",
          "pathexplorerscavengerhunt"
        )
      end,
      fn ->
        load_client_table(
          :path_explorer_scavenger_clues,
          "PathExplorerScavengerClue.json",
          "pathexplorerscavengerclue"
        )
      end,
      fn ->
        load_client_table(
          :path_explorer_power_maps,
          "PathExplorerPowerMap.json",
          "pathexplorerpowermap"
        )
      end,
      fn ->
        load_client_table(:path_explorer_doors, "PathExplorerDoor.json", "pathexplorerdoor")
      end,
      fn ->
        load_client_table(
          :path_explorer_door_entrances,
          "PathExplorerDoorEntrance.json",
          "pathexplorerdoorentrance"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_creature_infos,
          "PathScientistCreatureInfo.json",
          "pathscientistcreatureinfo"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_scanbot_profiles,
          "PathScientistScanBotProfile.json",
          "pathscientistscanbotprofile"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_datacube_discoveries,
          "PathScientistDatacubeDiscovery.json",
          "pathscientistdatacubediscovery"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_field_studies,
          "PathScientistFieldStudy.json",
          "pathscientistfieldstudy"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_specimen_surveys,
          "PathScientistSpecimenSurvey.json",
          "pathscientistspecimensurvey"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_experimentations,
          "PathScientistExperimentation.json",
          "pathscientistexperimentation"
        )
      end,
      fn ->
        load_client_table(
          :path_scientist_experimentation_patterns,
          "PathScientistExperimentationPattern.json",
          "pathscientistexperimentationpattern"
        )
      end,
      fn -> load_client_table(:path_settler_hubs, "PathSettlerHub.json", "pathsettlerhub") end,
      fn ->
        load_client_table(
          :path_settler_improvement_groups,
          "PathSettlerImprovementGroup.json",
          "pathsettlerimprovementgroup"
        )
      end,
      fn ->
        load_client_table(
          :path_settler_improvements,
          "PathSettlerImprovement.json",
          "pathsettlerimprovement"
        )
      end,
      fn ->
        load_client_table(
          :path_settler_infrastructures,
          "PathSettlerInfrastructure.json",
          "pathsettlerinfrastructure"
        )
      end,
      fn ->
        load_client_table(:path_settler_mayors, "PathSettlerMayor.json", "pathsettlermayor")
      end,
      fn ->
        load_client_table(:path_settler_sheriffs, "PathSettlerSheriff.json", "pathsettlersheriff")
      end,
      # Lore and exploration
      fn -> load_client_table(:datacubes, "Datacube.json", "datacube") end,
      fn -> load_client_table(:datacube_volumes, "DatacubeVolume.json", "datacubevolume") end,
      fn -> load_client_table(:zone_completions, "ZoneCompletion.json", "zonecompletion") end,
      fn ->
        load_client_table(:creature_datacubes, "creature_datacubes.json", "creature_datacubes")
      end,
      fn -> load_client_table(:archive_articles, "ArchiveArticle.json", "archivearticle") end,
      fn -> load_client_table(:archive_entries, "ArchiveEntry.json", "archiveentry") end,
      fn ->
        load_client_table(
          :archive_unlock_rules,
          "ArchiveEntryUnlockRule.json",
          "archiveentryunlockrule"
        )
      end,
      fn -> load_client_table(:archive_links, "ArchiveLink.json", "archivelink") end,
      fn -> load_client_table(:archive_categories, "ArchiveCategory.json", "archivecategory") end,
      fn -> load_client_table(:tutorials, "Tutorial.json", "tutorial") end,
      fn -> load_client_table(:tutorial_pages, "TutorialPage.json", "tutorialpage") end,
      fn -> load_client_table(:zone_tutorials, "zone_tutorials.json", "zone_tutorials") end,
      fn -> load_client_table(:map_zones, "MapZone.json", "mapzone") end,
      fn ->
        load_client_table(:map_zone_world_joins, "MapZoneWorldJoin.json", "mapzoneworldjoin")
      end,
      fn ->
        load_client_table(:map_zone_hex_groups, "MapZoneHexGroup.json", "mapzonehexgroup")
      end,
      fn ->
        load_client_table(
          :map_zone_hex_group_entries,
          "MapZoneHexGroupEntry.json",
          "mapzonehexgroupentry"
        )
      end,
      # Challenge data
      fn -> load_client_table(:challenges, "challenges.json", "challenge") end,
      fn -> load_client_table(:challenge_tiers, "challenge_tiers.json", "challengetier") end,
      # World location data
      fn -> load_client_table(:world_locations, "world_locations.json", "worldlocation2") end,
      fn -> load_client_table(:bind_points, "bind_points.json", "bindpoint") end,
      fn -> load_client_table(:worlds, "World.json", "world") end,
      fn -> load_client_table(:taxi_nodes, "TaxiNode.json", "taxinode") end,
      fn -> load_client_table(:taxi_routes, "TaxiRoute.json", "taxiroute") end,
      # Prerequisites
      fn -> load_client_table(:prerequisites, "prerequisites.json", "prerequisite") end,
      # Harvest node loot
      # Character creation templates
      fn -> reload_character_creations() end,
      fn -> load_client_table(:classes, "Class.json", "class") end,
      fn -> load_client_table(:spell_levels, "SpellLevel.json", "spelllevel") end,
      fn -> load_client_table(:spell4_bases, "Spell4Base.json", "spell4base") end,
      fn ->
        load_client_table(
          :spell4_target_mechanics,
          "Spell4TargetMechanics.json",
          "spell4targetmechanics"
        )
      end,
      fn -> load_client_table(:spell4_missiles, "Spell4Missile.json", "spell4missile") end,
      fn ->
        load_client_table(
          :spell4_client_missiles,
          "Spell4ClientMissile.json",
          "spell4clientmissile"
        )
      end,
      fn -> load_client_table(:model_hits, "ModelEvents.json", "modelhits") end,
      fn -> load_client_table(:display_models, "ModelEvents.json", "displaymodels") end,
      fn -> load_client_table(:race_models, "ModelEvents.json", "racemodels") end,
      fn -> load_client_table(:spell_sequences, "ModelEvents.json", "spellsequences") end,
      fn -> load_client_table(:weapon_sequences, "ModelEvents.json", "weaponsequences") end,
      fn -> load_client_table(:item_weapons, "ModelEvents.json", "itemweapons") end,
      fn -> load_client_table(:spell4_aoe_targets, "Spell4AoeTarget.json", "spell4aoetarget") end,
      fn ->
        load_client_table(
          :spell4_aoe_target_constraints,
          "Spell4AoeTargetConstraints.json",
          "spell4aoetargetconstraints"
        )
      end,
      fn ->
        load_client_table(
          :positional_requirements,
          "PositionalRequirement.json",
          "positionalrequirement"
        )
      end,
      fn ->
        load_client_table(
          :action_bar_shortcut_sets,
          "ActionBarShortcutSet.json",
          "actionbarshortcutset"
        )
      end,
      fn ->
        load_client_table(
          :cc_state_additional_data,
          "CCStateAdditionalData.json",
          "ccstateadditionaldata"
        )
      end,
      fn ->
        load_client_table(
          :client_side_interactions,
          "ClientSideInteraction.json",
          "clientsideinteraction"
        )
      end,
      fn -> load_client_table(:emotes, "Emotes.json", "emotes") end,
      fn -> load_client_table(:unit_vehicles, "UnitVehicle.json", "unitvehicle") end,
      fn -> load_client_table(:spell_cooldowns, "SpellCoolDown.json", "spellcooldown") end,
      fn -> load_client_table(:spell4_effects, "Spell4Effects.json", "spell4effects") end,
      fn -> load_client_table(:spell4_telegraphs, "Spell4Telegraph.json", "spell4telegraph") end,
      fn -> load_client_table(:telegraph_damage, "TelegraphDamage.json", "telegraphdamage") end,
      fn ->
        load_client_table(:spell4_thresholds, "Spell4Thresholds.json", "spell4thresholds")
      end,
      fn ->
        load_client_table(:spell4_modifications, "Spell4Modification.json", "spell4modification")
      end,
      fn ->
        load_client_table(
          :spell4_effect_modifications,
          "Spell4EffectModification.json",
          "spell4effectmodification"
        )
      end,
      fn -> load_client_table(:spell_effect_types, "SpellEffectType.json", "spelleffecttype") end,
      fn ->
        load_client_table(
          :spell4_effect_group_lists,
          "Spell4EffectGroupList.json",
          "spell4effectgrouplist"
        )
      end,
      fn -> load_client_table(:spell4_casting, "Spell4Casting.json", "spell4casting") end,
      fn ->
        load_client_table(:spell4_prerequisites, "Spell4Prerequisites.json", "spell4prerequisites")
      end,
      fn -> load_client_table(:spell_phases, "SpellPhase.json", "spellphase") end,
      fn -> load_client_table(:spell4_auras, "Spell4Aura.json", "spell4aura") end,
      fn ->
        load_client_table(:spell4_stack_groups, "Spell4StackGroup.json", "spell4stackgroup")
      end,
      fn -> load_client_table(:spell4_group_lists, "Spell4GroupList.json", "spell4grouplist") end,
      fn -> load_client_table(:spell4_conditions, "Spell4Conditions.json", "spell4conditions") end,
      fn ->
        load_client_table(:spell4_cc_conditions, "Spell4CCConditions.json", "spell4ccconditions")
      end,
      fn -> load_client_table(:game_formulas, "GameFormula.json", "gameformula") end,
      fn ->
        load_client_table(
          :customization_selections,
          "CharacterCustomizationSelection.json",
          "charactercustomizationselection"
        )
      end,
      fn ->
        load_client_table(:customization_labels, "CharacterCustomizationLabel.json", "charactercustomizationlabel")
      end,
      fn -> load_client_table(:unit_properties, "UnitProperty2.json", "unitproperty2") end,
      fn -> load_client_table(:factions2, "Faction2.json", "faction2") end,
      fn ->
        load_client_table(
          :faction_relationships,
          "Faction2Relationship.json",
          "faction2relationship"
        )
      end,
      fn ->
        load_client_table(:creature_model_infos, "Creature2ModelInfo.json", "creature2modelinfo")
      end,
      fn ->
        load_client_table(
          :creature_display_infos,
          "Creature2DisplayInfo.json",
          "creature2displayinfo"
        )
      end,
      fn ->
        load_client_table(
          :creature_display_groups,
          "Creature2DisplayGroupEntry.json",
          "creature2displaygroupentry"
        )
      end,
      fn ->
        load_client_table(
          :creature_outfit_groups,
          "Creature2OutfitGroupEntry.json",
          "creature2outfitgroupentry"
        )
      end,
      fn ->
        load_client_table(:creature_outfit_infos, "Creature2OutfitInfo.json", "creature2outfitinfo")
      end,
      fn ->
        load_client_table(
          :creature_auto_attacks,
          "creature_auto_attacks.json",
          "creature_auto_attacks"
        )
      end,
      fn ->
        load_client_table(
          :creature_display_attacks,
          "creature_display_attacks.json",
          "creature_display_attacks"
        )
      end,
      fn -> load_client_table(:mount_creatures, "mount_creatures.json", "mount_creatures") end,
      fn -> load_client_table(:creature_levels, "CreatureLevel.json", "creaturelevel") end,
      fn ->
        load_client_table(:creature_archetypes, "Creature2ArcheType.json", "creature2archetype")
      end,
      fn ->
        load_client_table(
          :creature_difficulties,
          "Creature2Difficulty.json",
          "creature2difficulty"
        )
      end,
      fn -> load_client_table(:creature_tiers, "Creature2Tier.json", "creature2tier") end,
      fn ->
        load_client_table(
          :creature_overrides,
          "Creature2OverrideProperties.json",
          "creature2overrideproperties"
        )
      end,
      fn -> load_client_table(:item_families, "Item2Family.json", "item2family") end,
      fn -> load_client_table(:item_specials, "ItemSpecial.json", "itemspecial") end,
      fn -> load_client_table(:item_special_links, "item_specials.json", "itemspecials") end,
      fn -> load_client_table(:item_categories, "Item2Category.json", "item2category") end,
      fn -> load_client_table(:item_slots, "ItemSlot.json", "itemslot") end,
      fn -> load_client_table(:item_budgets, "ItemBudget.json", "itembudget") end,
      fn -> load_client_table(:item_stats, "ItemStat.json", "itemstat") end,
      fn ->
        load_client_table(:item_support_power, "Item2SupportPower.json", "item2supportpower")
      end,
      fn -> load_client_table(:salvage, "Salvage.json", "salvage") end,
      fn ->
        load_client_table(:salvage_exceptions, "SalvageException.json", "salvageexception")
      end,
      fn -> load_client_table(:item_qualities, "ItemQuality.json", "itemquality") end,
      fn ->
        load_client_table(:item_rune_instances, "ItemRuneInstance.json", "itemruneinstance")
      end,
      fn ->
        load_client_table(:item_rune_links, "Item2RuneInstance.json", "item2runeinstance")
      end,
      fn -> load_client_table(:item_sets, "ItemSet.json", "itemset") end,
      fn -> load_client_table(:item_imbuements, "ItemImbuement.json", "itemimbuement") end,
      fn ->
        load_client_table(:item_imbuement_rewards, "ItemImbuementReward.json", "itemimbuementreward")
      end,
      fn -> load_client_table(:item_imbuement_links, "Item2Imbuement.json", "item2imbuement") end,
      fn -> load_client_table(:item_set_bonuses, "ItemSetBonus.json", "itemsetbonus") end,
      fn ->
        load_client_table(:item_vendor_prices, "Item2VendorPrice.json", "item2vendorprice")
      end,
      fn -> load_client_table(:entity_vendors, "entity_vendors.json", "entity_vendors") end,
      fn ->
        load_client_table(
          :account_currency_types,
          "AccountCurrencyType.json",
          "accountcurrencytype"
        )
      end,
      fn -> load_client_table(:account_items, "AccountItem.json", "accountitem") end,
      fn -> load_client_table(:entitlements, "Entitlement.json", "entitlement") end,
      fn ->
        load_client_table(
          :generic_unlock_entries,
          "GenericUnlockEntry.json",
          "genericunlockentry"
        )
      end,
      fn ->
        load_client_table(:generic_unlock_sets, "GenericUnlockSet.json", "genericunlockset")
      end,
      fn ->
        load_client_table(:item_generic_unlocks, "Item2GenericUnlock.json", "item2genericunlock")
      end,
      fn ->
        load_client_table(
          :item_quest_activations,
          "Item2QuestActivation.json",
          "item2questactivation"
        )
      end,
      fn -> load_client_table(:reward_properties, "RewardProperty.json", "rewardproperty") end,
      fn ->
        load_client_table(
          :reward_property_premium_modifiers,
          "RewardPropertyPremiumModifier.json",
          "rewardpropertypremiummodifier"
        )
      end,
      fn -> load_client_table(:dye_color_ramps, "DyeColorRamp.json", "dyecolorramp") end,
      fn -> load_client_table(:item_color_sets, "ItemColorSet.json", "itemcolorset") end,
      fn -> load_client_table(:item_display_dyes, "ItemDisplayDye.json", "itemdisplaydye") end,
      fn -> load_client_table(:pet_flairs, "PetFlair.json", "petflair") end,
      fn ->
        load_client_table(:store_display_infos, "StoreDisplayInfo.json", "storedisplayinfo")
      end,
      fn -> load_client_table(:store_links, "StoreLink.json", "storelink") end,
      fn -> load_client_table(:reward_tracks, "RewardTrack.json", "rewardtrack") end,
      fn ->
        load_client_table(:reward_track_rewards, "RewardTrackRewards.json", "rewardtrackrewards")
      end,
      fn ->
        load_client_table(:daily_login_rewards, "DailyLoginReward.json", "dailyloginreward")
      end,
      fn ->
        load_client_table(
          :reward_rotation_essences,
          "RewardRotationEssence.json",
          "rewardrotationessence"
        )
      end,
      fn -> load_client_table(:instance_portals, "InstancePortal.json", "instanceportal") end,
      fn -> load_client_table(:matching_game_maps, "MatchingGameMap.json", "matchinggamemap") end,
      fn ->
        load_client_table(:matching_game_types, "MatchingGameType.json", "matchinggametype")
      end,
      fn ->
        load_client_table(
          :matching_random_rewards,
          "MatchingRandomReward.json",
          "matchingrandomreward"
        )
      end,
      fn -> load_client_table(:guild_perks, "GuildPerk.json", "guildperk") end,
      fn -> load_client_table(:guild_permissions, "GuildPermission.json", "guildpermission") end,
      fn ->
        load_client_table(:guild_standard_parts, "GuildStandardPart.json", "guildstandardpart")
      end,
      fn ->
        load_client_table(
          :vanity_pet_creatures,
          "vanity_pet_creatures.json",
          "vanity_pet_creatures"
        )
      end,
      fn -> load_client_table(:xp_per_level, "XpPerLevel.json", "xpperlevel") end,
      fn ->
        load_client_table(:eldan_augmentations, "EldanAugmentation.json", "eldanaugmentation")
      end,
      fn ->
        load_client_table(
          :eldan_categories,
          "EldanAugmentationCategory.json",
          "eldanaugmentationcategory"
        )
      end,
      fn ->
        load_client_table(
          :spell_tier_requirements,
          "Spell4TierRequirements.json",
          "spell4tierrequirements"
        )
      end,
      fn ->
        load_client_table(:action_slot_prereqs, "ActionSlotPrereq.json", "actionslotprereq")
      end,
      fn -> load_client_table(:ability_tiers, "AbilityTiers.json", "abilitytiers") end,
      fn ->
        load_client_table(:quest2_difficulties, "Quest2Difficulty.json", "quest2difficulty")
      end,
      fn -> load_client_table(:target_groups, "TargetGroup.json", "targetgroup") end,
      fn -> load_client_table(:hazards, "Hazard.json", "hazard") end,
      fn -> load_client_table(:quest_directions, "QuestDirection.json", "questdirection") end,
      fn ->
        load_client_table(
          :quest_direction_entries,
          "QuestDirectionEntry.json",
          "questdirectionentry"
        )
      end,
      fn ->
        load_client_table(
          :communicator_messages,
          "CommunicatorMessages.json",
          "communicatormessages"
        )
      end,
      # Character customization
      fn -> load_character_customizations() end,
      # Item display source entries
      fn -> load_item_display_sources() end,
      # Patrol paths
      fn -> load_patrol_paths() end,
      # Spline data
      fn -> load_splines() end,
      # Entity spline mappings (from NexusForever database)
      fn -> load_entity_splines() end
    ]

    Enum.each(table_loaders, fn loader -> loader.() end)

    tables_time = System.monotonic_time(:millisecond) - tables_start
    Logger.info("Loaded #{length(table_loaders)} tables in #{tables_time}ms")

    # Validate loot data (requires loot tables loaded)
    validate_start = System.monotonic_time(:millisecond)
    validate_time = System.monotonic_time(:millisecond) - validate_start
    Logger.info("Loot validation: #{validate_time}ms")

    # Build secondary indexes
    # This MUST happen before enrichment because get_spline_nodes uses the spline_nodes_by_spline index
    index_start = System.monotonic_time(:millisecond)
    build_all_indexes()
    index_time = System.monotonic_time(:millisecond) - index_start
    Logger.info("Built indexes in #{index_time}ms")

    # Quest-gated items nothing else supplies, for the quest that makes them usable
    load_quest_activation_items()

    # Enrich creature spawns with pre-computed spline data
    # This must happen AFTER indexes are built because get_spline_nodes requires spline_nodes_by_spline index
    enrich_start = System.monotonic_time(:millisecond)
    enrich_creature_spawns_with_splines()
    enrich_time = System.monotonic_time(:millisecond) - enrich_start
    Logger.info("Spawn enrichment: #{enrich_time}ms")

    # Build achievement event index for O(1) lookup
    ach_start = System.monotonic_time(:millisecond)
    BezgelorData.AchievementIndex.build_index()
    ach_time = System.monotonic_time(:millisecond) - ach_start
    Logger.info("Achievement index: #{ach_time}ms")

    total_time = System.monotonic_time(:millisecond) - start_time
    report_unarmed()
    Logger.info("Game data loaded in #{total_time}ms: #{inspect(stats())}")
  end

  @doc """
  Recompute `quest_activation_items/1` from the loaded tables. Used at start-up; the
  tests that check the rule with made-up rows call it too. Safe to call again.
  """
  @spec reload_quest_activation_items() :: :ok
  def reload_quest_activation_items do
    load_quest_activation_items()
    :ok
  end

  # Quest-gated items nothing else supplies (a design, see `quest_activation_items/1`):
  # an item whose Item2 `quest2IdActivationRequired` names a quest, whose ItemSpecial
  # casts a spell when it is used, and which no table gives the player any other way.
  # The "supplied" set is computed once here from the quests, their rewards and their
  # CollectItem objectives, and the rest is stored by quest.
  defp load_quest_activation_items do
    table = table_name(:quest_activation_items)
    :ets.delete_all_objects(table)

    supplied =
      MapSet.new(pushed_item_ids() ++ reward_item_ids() ++ collect_item_ids())

    by_quest =
      for {item_id, activation} <- :ets.tab2list(table_name(:item_quest_activations)),
          quest_id = Map.get(activation, :quest2IdActivationRequired, 0),
          quest_id != 0,
          not MapSet.member?(supplied, item_id),
          used_special?(item_id),
          reduce: %{} do
        acc -> Map.update(acc, quest_id, [item_id], &[item_id | &1])
      end

    tuples =
      for {quest_id, item_ids} <- by_quest, do: {quest_id, %{item_ids: Enum.sort(item_ids)}}

    :ets.insert(table, tuples)
    Logger.debug("Quest activation items for #{length(tuples)} quests")
  end

  # Items a quest pushes into the bags on accept (Quest2 pushed_itemId0..05).
  defp pushed_item_ids do
    for {_id, quest} <- :ets.tab2list(table_name(:quests)),
        key <-
          ~w(pushed_itemId0 pushed_itemId01 pushed_itemId02 pushed_itemId03 pushed_itemId04 pushed_itemId05)a,
        item_id = Map.get(quest, key, 0),
        item_id != 0,
        do: item_id
  end

  # Items a Quest2Reward of type Item (1) pays out.
  defp reward_item_ids do
    for {_id, reward} <- :ets.tab2list(table_name(:quest_rewards)),
        Map.get(reward, :quest2RewardTypeId) == 1,
        item_id = Map.get(reward, :objectId, 0),
        item_id != 0,
        do: item_id
  end

  # Items a CollectItem (QuestObjectiveType 4) objective asks the player to hold.
  defp collect_item_ids do
    for {_id, objective} <- :ets.tab2list(table_name(:quest_objectives)),
        Map.get(objective, :type) == 4,
        item_id = Map.get(objective, :data, 0),
        item_id != 0,
        do: item_id
  end

  # Whether using the item casts a spell (its ItemSpecial's spell4IdOnActivate).
  defp used_special?(item_id) do
    case get_item_special(item_id) do
      %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 -> true
      _ -> false
    end
  end

  defp load_table(table, json_file, key) do
    table_name = table_name(table)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    case Compiler.load_data(json_file, key) do
      {:ok, items} when is_list(items) ->
        # Bulk insert is much faster than individual inserts
        tuples = Enum.map(items, fn item -> {item.id, item} end)
        :ets.insert(table_name, tuples)
        Logger.debug("Loaded #{length(items)} #{key}")

      {:ok, items} when is_map(items) ->
        # Texts table is a map of id -> string - bulk convert and insert
        tuples =
          Enum.map(items, fn {id, text} ->
            int_id =
              cond do
                is_integer(id) -> id
                is_binary(id) -> String.to_integer(id)
                is_atom(id) -> id |> Atom.to_string() |> String.to_integer()
              end

            {int_id, text}
          end)

        :ets.insert(table_name, tuples)
        Logger.debug("Loaded #{map_size(items)} #{key}")

      {:error, reason} ->
        Logger.warning("Failed to load #{key}: #{inspect(reason)}")
    end
  end

  # Load tables from WildStar client data (uses uppercase ID field). `pick` gets the rows to
  # store, read from the JSON or its cache, and returns those that are stored.
  defp load_client_table(table, json_file, key, pick \\ &Function.identity/1) do
    table_name = table_name(table)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve(json_file)

    case load_json_raw(json_path) do
      {:ok, data} ->
        items = Map.get(data, String.to_atom(key), [])

        # Bulk insert with ID normalization
        tuples =
          items
          |> Enum.filter(fn item -> Map.has_key?(item, :ID) end)
          |> Enum.map(fn item -> item |> Map.put(:id, item[:ID]) |> Map.delete(:ID) end)
          |> pick.()
          |> Enum.map(&{&1.id, &1})

        :ets.insert(table_name, tuples)
        Logger.debug("Loaded #{length(tuples)} #{key}")

      {:error, reason} ->
        Logger.warning("Failed to load #{key} from #{json_file}: #{inspect(reason)}")
    end
  end

  # Armed creatures fight with what they hold only when ModelEvents.json says what that is: an older extraction lacks it.
  defp report_unarmed do
    if list(:model_hits) != [] and list(:item_weapons) == [] do
      Logger.error(
        "ModelEvents.json has no itemweapons: every armed creature strikes as if it held nothing. Extract it again: " <>
          "python3 -I tools/extract/extract_all.py --client-dir <install>/Patch --out <data dir>"
      )
    end
  end

  # Load client table that needs a foreign key index (e.g., quest_rewards by quest_id)
  defp load_client_table_with_fk(table, json_file, key, _fk_field) do
    table_name = table_name(table)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve(json_file)

    case load_json_raw(json_path) do
      {:ok, data} ->
        items = Map.get(data, String.to_atom(key), [])

        # Bulk insert with ID normalization
        tuples =
          items
          |> Enum.filter(fn item -> Map.has_key?(item, :ID) end)
          |> Enum.map(fn item ->
            id = Map.get(item, :ID)
            normalized = item |> Map.put(:id, id) |> Map.delete(:ID)
            {id, normalized}
          end)

        :ets.insert(table_name, tuples)
        Logger.debug("Loaded #{length(tuples)} #{key}")

      {:error, reason} ->
        Logger.warning("Failed to load #{key} from #{json_file}: #{inspect(reason)}")
    end
  end

  defp load_vendor_inventories do
    table_name = table_name(:vendor_inventories)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    case vendor_inventory_source() do
      :none ->
        Logger.warning("No vendor stock file (vendor_stock.json): no vendor sells anything")

      {:ok, json_path} ->
        case read_vendor_inventories(json_path) do
          {:ok, inventories} ->
            inventories =
              inventories |> add_designed_stock() |> BezgelorData.DecorSources.add_stock()

            # Bulk insert indexed by vendor_id
            tuples = Enum.map(inventories, fn inv -> {inv.vendor_id, inv} end)
            :ets.insert(table_name, tuples)

            total_items = Enum.reduce(inventories, 0, fn inv, acc -> acc + length(inv.items) end)

            Logger.info(
              "Loaded #{length(inventories)} vendor inventories (#{total_items} total items) from " <>
                Path.basename(json_path)
            )

          {:error, reason} ->
            Logger.warning(
              "Failed to load vendor inventories from #{json_path}: #{inspect(reason)}"
            )
        end
    end
  end

  # `designed_vendor_stock.json`: items we add to a vendor on top of its list in vendor_stock.json
  # (kept apart so the generated file can be rebuilt or replaced without losing them). Appended
  # after the vendor's own items, in file order (a creature may have several entries, each with its
  # own basis); an item it already sells is not added again. An entry may name a `group`, the
  # LocalizedText id of the heading its items are listed under in the vendor window.
  defp add_designed_stock(inventories) do
    path = Path.join(DataDir.designed(), "designed_vendor_stock.json")

    additions =
      with true <- File.exists?(path),
           {:ok, data} <- load_json_raw(path) do
        (Map.get(data, :additions) || [])
        |> Enum.group_by(& &1.creature_id, fn entry -> Enum.map(entry.item_ids, &{&1, entry[:group]}) end)
        |> Map.new(fn {creature_id, lists} ->
          {creature_id, lists |> Enum.concat() |> Enum.uniq_by(&elem(&1, 0))}
        end)
      else
        false -> %{}
        {:error, reason} ->
          Logger.warning("Failed to load vendor additions from #{path}: #{inspect(reason)}")
          %{}
      end

    Enum.map(inventories, fn inv ->
      have = MapSet.new(inv.items, & &1.item_id)

      added =
        for {item_id, group} <- Map.get(additions, inv.creature_id, []), not MapSet.member?(have, item_id) do
          item = %{item_id: item_id, quantity: -1, price_multiplier: 1.0}
          if group, do: Map.put(item, :group, group), else: item
        end

      %{inv | items: inv.items ++ added}
    end)
  end

  @doc """
  Our own buy price of a good the client gives no price (`designed_vendor_stock.json`, "prices"):
  `{:ok, {currency_type_id, amount}}`, or `:error` when the file names none. The client's own price
  (Item2VendorPrice) always wins; this is read only where the client's row names no currency or asks 0 of it.
  """
  @spec designed_vendor_price(non_neg_integer()) :: {:ok, {non_neg_integer(), pos_integer()}} | :error
  def designed_vendor_price(item_id) do
    key = {__MODULE__, :designed_vendor_prices}

    prices =
      case :persistent_term.get(key, nil) do
        nil ->
          loaded = Map.merge(BezgelorData.DecorSources.prices(), load_designed_vendor_prices())
          :persistent_term.put(key, loaded)
          loaded

        loaded ->
          loaded
      end

    case Map.fetch(prices, item_id) do
      {:ok, price} -> {:ok, price}
      :error -> :error
    end
  end

  defp load_designed_vendor_prices do
    path = Path.join(DataDir.designed(), "designed_vendor_stock.json")

    with true <- File.exists?(path),
         {:ok, data} <- load_json_raw(path) do
      for %{item_id: item_id, currency_type_id: type, amount: amount} <- Map.get(data, :prices) || [],
          amount > 0,
          into: %{},
          do: {item_id, {type, amount}}
    else
      false ->
        %{}

      {:error, reason} ->
        Logger.warning("Failed to load vendor prices from #{path}: #{inspect(reason)}")
        %{}
    end
  end

  @doc """
  Load the vendor stock table from the file `vendor_inventory_source/0` names. Used at start-up and by
  the tests that point the Store elsewhere; the table is cleared first, so it is safe to call again.
  """
  @spec reload_vendor_inventories() :: :ok
  def reload_vendor_inventories do
    load_vendor_inventories()
  end

  @doc """
  The vendor stock file the Store reads, `vendor_stock.json` in the designed directory (never the
  extracted one). `:none` when it is not there.
  """
  @spec vendor_inventory_source() :: {:ok, String.t()} | :none
  def vendor_inventory_source do
    path = Path.join(DataDir.designed(), "vendor_stock.json")
    if File.exists?(path), do: {:ok, path}, else: :none
  end

  @doc "The stock records of a stock file."
  @spec read_vendor_inventories(String.t()) :: {:ok, [map()]} | {:error, term()}
  def read_vendor_inventories(path) do
    with {:ok, data} <- load_json_raw(path) do
      {:ok, Map.get(data, :vendor_stock) || []}
    end
  end

  defp load_mythic_affixes do
    table_name = table_name(:mythic_affixes)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve("mythic_affixes.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        # Load individual affixes
        affixes = Map.get(data, :mythic_affixes, [])

        for affix <- affixes do
          :ets.insert(table_name, {affix.id, affix})
        end

        # Store weekly rotation as metadata
        if rotation_data = Map.get(data, :weekly_rotation) do
          rotations = Map.get(rotation_data, :rotations, [])
          :ets.insert(table_name, {:weekly_rotation, rotations})
        end

        Logger.debug("Loaded #{length(affixes)} mythic affixes")

      {:error, reason} ->
        Logger.warning("Failed to load mythic affixes: #{inspect(reason)}")
    end
  end

  # Load JSON with ETF caching for faster subsequent loads
  defp load_json_raw(path) do
    etf_path = etf_cache_path(path)

    # Try loading from ETF cache first
    case load_etf_cache(path, etf_path) do
      {:ok, data} ->
        {:ok, data}

      :stale ->
        # Parse JSON and cache to ETF
        with {:ok, content} <- File.read(path),
             {:ok, data} <- Jason.decode(content, keys: :atoms) do
          cache_to_etf(etf_path, data)
          {:ok, data}
        end
    end
  end

  # Get the compiled/cached ETF directory path
  defp compiled_directory do
    DataDir.cache_dir()
  end

  # Generate ETF cache path for a JSON file
  defp etf_cache_path(json_path) do
    compiled_dir = compiled_directory()
    basename = Path.basename(json_path, ".json") <> ".etf"
    Path.join(compiled_dir, basename)
  end

  # Load from ETF cache if fresh, returns :stale if cache is missing or outdated
  defp load_etf_cache(json_path, etf_path) do
    with {:ok, json_stat} <- File.stat(json_path),
         {:ok, etf_stat} <- File.stat(etf_path),
         true <- etf_stat.mtime >= json_stat.mtime,
         {:ok, content} <- File.read(etf_path) do
      try do
        {:ok, :erlang.binary_to_term(content)}
      rescue
        _ -> :stale
      end
    else
      _ -> :stale
    end
  end

  # Cache parsed data to ETF file
  defp cache_to_etf(etf_path, data) do
    compiled_dir = Path.dirname(etf_path)
    File.mkdir_p!(compiled_dir)
    etf_content = :erlang.term_to_binary(data, [:deterministic, :compressed])
    File.write(etf_path, etf_content)
  rescue
    # Silently ignore cache write failures
    _ -> :ok
  end

  defp load_warplot_plugs do
    table_name = table_name(:warplot_plugs)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve("warplot_plugs.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        # Load plug definitions
        plugs = Map.get(data, :plugs, [])

        for plug <- plugs do
          :ets.insert(table_name, {plug.id, plug})
        end

        # Store categories as metadata
        if categories = Map.get(data, :categories) do
          :ets.insert(table_name, {:categories, categories})
        end

        # Store socket layout as metadata
        if socket_layout = Map.get(data, :socket_layout) do
          :ets.insert(table_name, {:socket_layout, socket_layout})
        end

        # Store warplot settings as metadata
        if warplot_settings = Map.get(data, :warplot_settings) do
          :ets.insert(table_name, {:warplot_settings, warplot_settings})
        end

        Logger.debug("Loaded #{length(plugs)} warplot plugs")

      {:error, reason} ->
        Logger.warning("Failed to load warplot plugs: #{inspect(reason)}")
    end
  end

  # The speed pads and holorings (designed): creature id -> pad record.
  # Designed changes to single Spell4Effects rows: effect id -> override record.
  defp load_spell_effect_overrides do
    table_name = table_name(:spell_effect_overrides)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("spell_effect_overrides.json")) do
      {:ok, data} ->
        overrides = Map.get(data, :overrides, [])
        :ets.insert(table_name, Enum.map(overrides, &{Map.get(&1, :effect_id), &1}))

      {:error, reason} ->
        Logger.warning("Failed to load spell effect overrides: #{inspect(reason)}")
    end
  end

  # Keyed :default, or {:world, world_id}.
  defp load_taxi_vehicles do
    table_name = table_name(:taxi_vehicles)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("taxi_vehicles.json")) do
      {:ok, data} ->
        records = Map.get(data, :taxi_vehicles, [])

        rows =
          for record <- records do
            case Map.get(record, :key) do
              "world" -> {{:world, Map.get(record, :world_id)}, record}
              _ -> {:default, record}
            end
          end

        :ets.insert(table_name, rows)
        Logger.debug("Loaded #{length(rows)} taxi vehicles")

      {:error, reason} ->
        Logger.warning("Failed to load taxi vehicles: #{inspect(reason)}")
    end
  end

  defp load_vehicle_routes do
    table_name = table_name(:vehicle_routes)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("vehicle_routes.json")) do
      {:ok, data} ->
        routes = Map.get(data, :vehicle_routes, [])
        :ets.insert(table_name, Enum.map(routes, &{Map.get(&1, :creature_id), &1}))
        Logger.debug("Loaded #{length(routes)} vehicle routes")

      {:error, reason} ->
        Logger.warning("Failed to load vehicle routes: #{inspect(reason)}")
    end
  end

  defp load_escort_routes do
    table_name = table_name(:escort_routes)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("escort_routes.json")) do
      {:ok, data} ->
        routes = Map.get(data, :escort_routes, [])
        :ets.insert(table_name, Enum.map(routes, &{Map.get(&1, :objective_id), &1}))
        Logger.debug("Loaded #{length(routes)} escort routes")

      {:error, reason} ->
        Logger.warning("Failed to load escort routes: #{inspect(reason)}")
    end
  end

  defp load_speed_pads do
    table_name = table_name(:speed_pads)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("speed_pads.json")) do
      {:ok, data} ->
        pads = Map.get(data, :speed_pads, [])
        :ets.insert(table_name, Enum.map(pads, &{Map.get(&1, :creature_id), &1}))
        Logger.debug("Loaded #{length(pads)} speed pads")

      {:error, reason} ->
        Logger.warning("Failed to load speed pads: #{inspect(reason)}")
    end
  end

  # Kill reputation by place: one row per world and per WorldZone a record names.
  defp load_kill_reputation_places do
    table_name = table_name(:kill_reputation_places)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("kill_reputation_zones.json")) do
      {:ok, data} ->
        places = Map.get(data, :places, [])

        rows =
          for place <- places,
              key <-
                Enum.map(place.world_ids, &{:world, &1}) ++
                  Enum.map(place.world_zone_ids, &{:zone, &1}),
              do: {key, place}

        :ets.insert(table_name, rows)
        Logger.debug("Loaded #{length(places)} kill reputation places")

      {:error, reason} ->
        Logger.warning("Failed to load kill reputation places: #{inspect(reason)}")
    end
  end

  # Quest starter drops (designed): creature id -> [{quest_id, item_id}]. One creature can drop the
  # starter item of several quests, so the table is keyed by the creature and holds the list.
  defp load_quest_starter_drops do
    table_name = table_name(:quest_starter_drops)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("quest_starter_drops.json")) do
      {:ok, data} ->
        drops =
          for entry <- Map.get(data, :drops, []),
              creature_id <- Map.get(entry, :creature_ids, []),
              quest_id = Map.get(entry, :quest_id),
              item_id = Map.get(entry, :item_id),
              reduce: %{} do
            acc ->
              Map.update(acc, creature_id, [{quest_id, item_id}], &[{quest_id, item_id} | &1])
          end

        tuples = for {creature_id, list} <- drops, do: {creature_id, %{drops: Enum.sort(list)}}
        :ets.insert(table_name, tuples)
        Logger.debug("Loaded quest starter drops for #{length(tuples)} creatures")

      {:error, reason} ->
        Logger.warning("Failed to load quest starter drops: #{inspect(reason)}")
    end
  end

  # Decor chests (reference and derived): chest item id -> %{open, contents, account_items}.
  defp load_decor_chests do
    table_name = table_name(:decor_chests)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("decor_chests.json")) do
      {:ok, data} ->
        tuples =
          for chest <- Map.get(data, :chests, []) do
            contents =
              for c <- Map.get(chest, :contents, []),
                  do: {c.item_id, Map.get(c, :count) || Map.get(c, :weight)}

            {chest.item_id,
             %{
               open: if(chest.open == "one", do: :one, else: :all),
               picks: Map.get(chest, :picks, 1),
               contents: contents,
               account_items: Map.get(chest, :account_items, [])
             }}
          end

        :ets.insert(table_name, tuples)
        Logger.debug("Loaded #{length(tuples)} decor chests")

      {:error, reason} ->
        Logger.warning("Failed to load decor chests: #{inspect(reason)}")
    end
  end

  # Collect item drops (designed): creature id -> [%{quest_id, objective_id, item_id}].
  defp load_collect_drops do
    table_name = table_name(:collect_drops)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("designed_collect_drops.json")) do
      {:ok, data} ->
        drops =
          for entry <- Map.get(data, :drops, []),
              creature_id <- Map.get(entry, :creature_ids, []),
              drop = %{
                quest_id: entry.quest_id,
                objective_id: entry.objective_id,
                item_id: entry.item_id
              },
              reduce: %{} do
            acc -> Map.update(acc, creature_id, [drop], &[drop | &1])
          end

        tuples = for {creature_id, list} <- drops, do: {creature_id, %{drops: Enum.sort(list)}}
        :ets.insert(table_name, tuples)
        Logger.debug("Loaded collect item drops for #{length(tuples)} creatures")

      {:error, reason} ->
        Logger.warning("Failed to load collect item drops: #{inspect(reason)}")
    end
  end

  # Creature item drops (designed): creature id -> [%{item_id, chance}].
  defp load_creature_item_drops do
    table_name = table_name(:creature_item_drops)
    :ets.delete_all_objects(table_name)

    case load_json_raw(DataDir.resolve("designed_item_drops.json")) do
      {:ok, data} ->
        drops =
          for entry <- Map.get(data, :drops, []), reduce: %{} do
            acc ->
              drop = %{item_id: entry.item_id, chance: entry.chance}
              Map.update(acc, entry.creature_id, [drop], &[drop | &1])
          end

        tuples = for {creature_id, list} <- drops, do: {creature_id, %{drops: Enum.sort(list)}}
        :ets.insert(table_name, tuples)
        Logger.debug("Loaded creature item drops for #{length(tuples)} creatures")

      {:error, reason} ->
        Logger.warning("Failed to load creature item drops: #{inspect(reason)}")
    end
  end

  defp load_creatures_full do
    table_name = table_name(:creatures_full)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    # Load from split part files (each under 100MB for GitHub) - in parallel
    part_files = [
      "creatures_part1.json",
      "creatures_part2.json",
      "creatures_part3.json",
      "creatures_part4.json"
    ]

    # Load all parts in parallel, then insert
    results =
      part_files
      |> Task.async_stream(
        fn filename ->
          json_path = DataDir.resolve(filename)

          case load_json_raw(json_path) do
            {:ok, data} ->
              creatures = Map.get(data, :creature2, [])
              tuples = Enum.map(creatures, fn creature -> {Map.get(creature, :ID), creature} end)
              {:ok, tuples}

            {:error, reason} ->
              Logger.warning("Failed to load #{filename}: #{inspect(reason)}")
              {:ok, []}
          end
        end,
        max_concurrency: 4,
        timeout: 60_000
      )
      |> Enum.reduce([], fn {:ok, {:ok, tuples}}, acc -> acc ++ tuples end)

    # Bulk insert all at once
    :ets.insert(table_name, results)

    Logger.debug(
      "Loaded #{length(results)} full creature records from #{length(part_files)} parts (parallel)"
    )
  end

  defp load_character_customizations do
    table_name = table_name(:character_customizations)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve("CharacterCustomization.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        items = Map.get(data, :charactercustomization, [])

        # Bulk insert with ID normalization
        tuples =
          items
          |> Enum.filter(fn item -> Map.has_key?(item, :ID) end)
          |> Enum.map(fn item ->
            id = Map.get(item, :ID)
            normalized = Map.put(item, :id, id)
            {id, normalized}
          end)

        :ets.insert(table_name, tuples)

        # Build the race/sex index
        build_customizations_index(items)

        Logger.debug("Loaded #{length(tuples)} character customizations")

      {:error, reason} ->
        Logger.warning("Failed to load character customizations: #{inspect(reason)}")
    end
  end

  # Build the customizations_by_race_sex index for efficient lookup
  defp build_customizations_index(items) do
    index_name = index_table_name(:customizations_by_race_sex)

    # Clear existing index
    :ets.delete_all_objects(index_name)

    # Group by {raceId, gender} and bulk insert
    tuples =
      items
      |> Enum.group_by(fn item ->
        {Map.get(item, :raceId, 0), Map.get(item, :gender, 0)}
      end)
      |> Enum.map(fn {{race, sex}, entries} -> {{race, sex}, entries} end)

    :ets.insert(index_name, tuples)
  end

  # Load ItemDisplaySourceEntry data for level-scaled item visuals
  # File structure: { "itemdisplaysourceentry": [ {ID, ItemSourceId, Item2TypeId, ItemMinLevel, ItemMaxLevel, ItemDisplayId, Icon}, ...] }
  defp load_item_display_sources do
    table_name = table_name(:item_display_sources)
    index_name = index_table_name(:display_sources_by_source_id)

    # Clear existing data
    :ets.delete_all_objects(table_name)
    :ets.delete_all_objects(index_name)

    json_path = DataDir.resolve("ItemDisplaySourceEntry.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        items = Map.get(data, :itemdisplaysourceentry, [])

        # Bulk insert with ID normalization
        tuples =
          items
          |> Enum.filter(fn item -> Map.has_key?(item, :ID) end)
          |> Enum.map(fn item ->
            id = Map.get(item, :ID)
            normalized = Map.put(item, :id, id)
            {id, normalized}
          end)

        :ets.insert(table_name, tuples)

        # Build the source_id index for efficient lookup
        build_display_source_index(items)

        Logger.debug("Loaded #{length(tuples)} item display source entries")

      {:error, _reason} ->
        # ItemDisplaySourceEntry.json is optional - many items don't use it
        Logger.debug(
          "ItemDisplaySourceEntry.json not found (optional - items will use direct display_id)"
        )
    end
  end

  # Build the display_sources_by_source_id index for efficient lookup
  defp build_display_source_index(items) do
    index_name = index_table_name(:display_sources_by_source_id)

    # Group by ItemSourceId and bulk insert
    tuples =
      items
      |> Enum.group_by(fn item ->
        source_entry_field(item, :itemSourceId) || 0
      end)
      |> Enum.filter(fn {source_id, _} -> source_id > 0 end)
      |> Enum.map(fn {source_id, entries} -> {source_id, entries} end)

    :ets.insert(index_name, tuples)
  end

  defp load_creature_spawns do
    table_name = table_name(:creature_spawns)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    # Try loading from pre-enriched ETF cache first
    enriched_etf_path = Path.join(compiled_directory(), "creature_spawns_enriched.etf")

    Logger.info(
      "Creature spawns: checking ETF at #{enriched_etf_path}, exists? #{File.exists?(enriched_etf_path)}"
    )

    is_fresh = enriched_etf_cache_fresh?(enriched_etf_path)
    Logger.info("Creature spawns: enriched ETF fresh? #{is_fresh}")

    if is_fresh do
      result = load_creature_spawns_from_etf(enriched_etf_path, table_name)
      Logger.info("Loaded creature spawns from enriched ETF cache: #{result}")
      result
    else
      Logger.info("Enriched ETF not fresh, loading from JSON and will re-enrich")
      load_creature_spawns_from_json(table_name)
    end
  end

  # Check if enriched ETF cache is newer than all source files
  # Must check ALL files that contribute to enriched data:
  # - creature_spawns.json and creature_spawns_jabbithole.json (spawn positions)
  # - entity_splines.json (creature->spline mappings)
  # - Spline2.json (spline definitions)
  # - Spline2Node_part1..4.json (spline waypoints)
  defp enriched_etf_cache_fresh?(etf_path) do
    Logger.debug("Checking enriched ETF cache freshness")
    Logger.debug("  ETF path: #{etf_path}")

    json_path = DataDir.resolve("creature_spawns.json")
    jabbithole_path = DataDir.resolve("creature_spawns_jabbithole.json")
    entity_splines_path = DataDir.resolve("entity_splines.json")
    spline2_path = DataDir.resolve("Spline2.json")

    spline2_nodes_paths =
      for part <- 1..4, do: DataDir.resolve("Spline2Node_part#{part}.json")

    result =
      with {:ok, etf_stat} <- File.stat(etf_path),
           {:ok, json_stat} <- File.stat(json_path),
           true <- etf_stat.mtime >= json_stat.mtime,
           # Check all optional source files
           true <- file_not_newer?(jabbithole_path, etf_stat.mtime),
           true <- file_not_newer?(entity_splines_path, etf_stat.mtime),
           true <- file_not_newer?(spline2_path, etf_stat.mtime),
           true <- Enum.all?(spline2_nodes_paths, &file_not_newer?(&1, etf_stat.mtime)) do
        true
      else
        {:error, :enoent} ->
          Logger.debug("Enriched ETF cache check: file not found (#{etf_path})")
          false

        {:error, reason} ->
          Logger.debug("Enriched ETF cache check failed: #{inspect(reason)}")
          false

        false ->
          Logger.debug("Enriched ETF cache check: source file newer than ETF")
          false

        other ->
          Logger.debug("Enriched ETF cache check failed: #{inspect(other)}")
          false
      end

    Logger.debug("Enriched ETF cache fresh? #{result}")
    result
  end

  # Returns true if file doesn't exist or is not newer than reference mtime
  defp file_not_newer?(path, reference_mtime) do
    case File.stat(path) do
      {:ok, stat} -> stat.mtime <= reference_mtime
      {:error, :enoent} -> true
      _ -> false
    end
  end

  # Load pre-enriched creature spawns directly from ETF cache
  defp load_creature_spawns_from_etf(etf_path, table_name) do
    case File.read(etf_path) do
      {:ok, content} ->
        try do
          zone_data_list = :erlang.binary_to_term(content)

          for {world_id, zone_data} <- zone_data_list do
            :ets.insert(table_name, {world_id, zone_data})
          end

          total_creatures =
            Enum.reduce(zone_data_list, 0, fn {_wid, z}, acc ->
              acc + length(z.creature_spawns)
            end)

          total_resources =
            Enum.reduce(zone_data_list, 0, fn {_wid, z}, acc ->
              acc + length(z.resource_spawns)
            end)

          total_objects =
            Enum.reduce(zone_data_list, 0, fn {_wid, z}, acc -> acc + length(z.object_spawns) end)

          # Count enriched spawns for debugging
          total_enriched =
            Enum.reduce(zone_data_list, 0, fn {_wid, z}, acc ->
              acc + Enum.count(z.creature_spawns, &Map.has_key?(&1, :patrol_waypoints))
            end)

          Logger.info(
            "Loaded #{length(zone_data_list)} zones from enriched cache " <>
              "(#{total_creatures} creatures, #{total_enriched} enriched with patrol, #{total_resources} resources, #{total_objects} objects)"
          )

          :from_cache
        rescue
          e ->
            Logger.warning("Failed to parse enriched ETF cache: #{inspect(e)}, loading from JSON")
            load_creature_spawns_from_json(table_name)
        end

      {:error, reason} ->
        Logger.warning("Failed to read enriched ETF cache: #{inspect(reason)}, loading from JSON")
        load_creature_spawns_from_json(table_name)
    end
  end

  # Load creature spawns from JSON (non-enriched)
  defp load_creature_spawns_from_json(table_name) do
    json_path = DataDir.resolve("creature_spawns.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        # Load zone spawn data, keyed by world_id
        zone_spawns = Map.get(data, :zone_spawns, [])

        # Worlds the capture has none of, placed from the Jabbithole archive's sightings
        # (tools/spawn_importer/jabbithole_spawns.py); a world the capture holds stays as captured.
        zone_spawns = zone_spawns ++ jabbithole_zone_spawns(zone_spawns)

        for zone_data <- zone_spawns do
          # Gathering nodes are HarvestUnit (5) object spawns (BezgelorWorld.Zone.Harvest).
          :ets.insert(
            table_name,
            {zone_data.world_id, Map.put_new(zone_data, :resource_spawns, [])}
          )
        end

        total_creatures =
          Enum.reduce(zone_spawns, 0, fn z, acc -> acc + length(z.creature_spawns) end)

        total_objects =
          Enum.reduce(zone_spawns, 0, fn z, acc -> acc + length(z.object_spawns) end)

        Logger.debug(
          "Loaded #{length(zone_spawns)} zone spawn data (#{total_creatures} creatures, #{total_objects} objects)"
        )

        :from_json

      {:error, reason} ->
        Logger.warning("Failed to load creature spawns: #{inspect(reason)}")
        :error
    end
  end

  defp jabbithole_zone_spawns(captured) do
    held = MapSet.new(captured, & &1.world_id)

    case load_json_raw(DataDir.resolve("creature_spawns_jabbithole.json")) do
      {:ok, data} -> data |> Map.get(:zone_spawns, []) |> Enum.reject(&(&1.world_id in held))
      {:error, _} -> []
    end
  end

  # Enrich creature spawns with pre-computed spline data from entity_splines
  # This runs once at data load time, not per-creature at spawn time
  # Results are cached to ETF for fast subsequent loads
  defp enrich_creature_spawns_with_splines do
    enriched_etf_path = Path.join(compiled_directory(), "creature_spawns_enriched.etf")

    # Skip if ETF cache is fresh (data was already loaded enriched)
    is_fresh = enriched_etf_cache_fresh?(enriched_etf_path)
    Logger.info("Spawn enrichment: ETF fresh? #{is_fresh}")

    if is_fresh do
      Logger.info("Spawn enrichment: skipping (using cached data)")
      :skipped
    else
      Logger.info("Spawn enrichment: running enrichment process")
      do_enrich_creature_spawns_with_splines(enriched_etf_path)
    end
  end

  defp do_enrich_creature_spawns_with_splines(etf_path) do
    creature_table = table_name(:creature_spawns)
    spline_table = table_name(:entity_splines)

    # Get all zone spawn data
    zones = :ets.tab2list(creature_table)

    enriched_zones =
      Enum.map(zones, fn {world_id, zone_data} ->
        # Get entity_splines for this world
        entity_splines =
          case :ets.lookup(spline_table, world_id) do
            [{^world_id, entities}] -> entities
            [] -> []
          end

        if entity_splines == [] do
          {world_id, zone_data, 0}
        else
          # Build a lookup map for faster matching: {creature_id, position} -> spline_config
          spline_lookup = build_spline_lookup(entity_splines)

          # Enrich each creature spawn with spline data if it matches
          {enriched_spawns, count} =
            Enum.map_reduce(zone_data.creature_spawns, 0, fn spawn, acc ->
              [x, y, z] = spawn.position
              pos = {x, y, z}

              case find_matching_spline(spline_lookup, spawn.creature_id, pos) do
                nil ->
                  {spawn, acc}

                spline_config ->
                  # Pre-fetch the actual patrol waypoints
                  enriched =
                    case get_spline_as_patrol(spline_config.spline_id) do
                      {:ok, patrol_data} ->
                        Map.merge(spawn, %{
                          spline_config: spline_config,
                          patrol_waypoints: patrol_data.waypoints,
                          patrol_speed:
                            if(spline_config.speed < 0, do: 3.0, else: spline_config.speed),
                          patrol_mode: spline_mode_to_atom(spline_config.mode)
                        })

                      :error ->
                        spawn
                    end

                  {enriched, acc + 1}
              end
            end)

          updated_zone = %{zone_data | creature_spawns: enriched_spawns}
          {world_id, updated_zone, count}
        end
      end)

    # Update ETS with enriched data
    total_enriched =
      Enum.reduce(enriched_zones, 0, fn {world_id, zone_data, count}, acc ->
        :ets.insert(creature_table, {world_id, zone_data})
        acc + count
      end)

    # Save enriched data to ETF cache for fast subsequent loads
    save_enriched_spawns_to_etf(etf_path, enriched_zones)

    Logger.info("Enriched #{total_enriched} creature spawns with patrol paths (cached)")
  end

  # Save enriched creature spawn data to ETF cache
  defp save_enriched_spawns_to_etf(etf_path, enriched_zones) do
    # Convert to list of {world_id, zone_data} tuples (without count)
    zone_data_list =
      Enum.map(enriched_zones, fn {world_id, zone_data, _count} ->
        {world_id, zone_data}
      end)

    # A release has no writable compiled directory: the enrichment is then recomputed at each start
    compiled_dir = Path.dirname(etf_path)

    if Compiler.writable?(compiled_dir) do
      etf_content = :erlang.term_to_binary(zone_data_list, [:deterministic, :compressed])
      File.write!(etf_path, etf_content)
    else
      Logger.debug("Not caching enriched creature spawns: #{compiled_dir} is not writable")
    end
  rescue
    error ->
      Logger.warning("Failed to save enriched spawn cache: #{inspect(error)}")
  end

  # Build a lookup structure for efficient spline matching
  defp build_spline_lookup(entity_splines) do
    Enum.reduce(entity_splines, %{}, fn entity, acc ->
      creature_id = entity[:creature_id] || entity["creature_id"]
      position = entity[:position] || entity["position"]
      spline = entity[:spline] || entity["spline"]

      {x, y, z} =
        case position do
          [px, py, pz] -> {px, py, pz}
          {px, py, pz} -> {px, py, pz}
          _ -> {0, 0, 0}
        end

      # Use rounded position as key for faster lookup
      key = {creature_id, round(x), round(y), round(z)}
      Map.put(acc, key, {position, normalize_spline_config(spline)})
    end)
  end

  # Find matching spline using lookup map
  defp find_matching_spline(lookup, creature_id, {px, py, pz}) do
    # Try exact rounded position first
    key = {creature_id, round(px), round(py), round(pz)}

    case Map.get(lookup, key) do
      {_pos, spline_config} ->
        spline_config

      nil ->
        # Fall back to nearby positions (within 5 units)
        find_nearby_spline(lookup, creature_id, {px, py, pz}, 5.0)
    end
  end

  defp find_nearby_spline(lookup, creature_id, {px, py, pz}, tolerance) do
    # Search nearby rounded positions
    Enum.find_value(-1..1, fn dx ->
      Enum.find_value(-1..1, fn dy ->
        Enum.find_value(-1..1, fn dz ->
          key = {creature_id, round(px) + dx, round(py) + dy, round(pz) + dz}

          case Map.get(lookup, key) do
            {[ex, ey, ez], spline_config} ->
              dist = :math.sqrt((px - ex) ** 2 + (py - ey) ** 2 + (pz - ez) ** 2)
              if dist <= tolerance, do: spline_config, else: nil

            _ ->
              nil
          end
        end)
      end)
    end)
  end

  # Convert spline mode integer to atom (duplicated from CreatureManager for data loading)
  defp spline_mode_to_atom(0), do: :one_shot
  defp spline_mode_to_atom(1), do: :back_and_forth
  defp spline_mode_to_atom(2), do: :cyclic
  defp spline_mode_to_atom(3), do: :one_shot_reverse
  defp spline_mode_to_atom(4), do: :back_and_forth_reverse
  defp spline_mode_to_atom(5), do: :cyclic_reverse
  defp spline_mode_to_atom(8), do: :cyclic
  defp spline_mode_to_atom(_), do: :cyclic

  # Load patrol paths for creature movement (uses string keys like "entrance_patrol_1")
  defp load_patrol_paths do
    table_name = table_name(:patrol_paths)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve("patrol_paths.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        patrol_paths = Map.get(data, :patrol_paths, %{})

        for {path_name, path_data} <- patrol_paths do
          # Convert atom key to string if needed
          name_str =
            if is_atom(path_name), do: Atom.to_string(path_name), else: path_name

          # Convert waypoint positions from lists to tuples for Vector3 compatibility
          waypoints =
            Enum.map(path_data.waypoints, fn wp ->
              [x, y, z] = wp.position
              %{position: {x, y, z}, pause_ms: wp.pause_ms}
            end)

          # Store with normalized data
          normalized = %{
            name: name_str,
            display_name: Map.get(path_data, :name, name_str),
            instance_id: Map.get(path_data, :instance_id),
            waypoints: waypoints,
            mode: String.to_atom(path_data.mode),
            speed: path_data.speed
          }

          :ets.insert(table_name, {name_str, normalized})
        end

        Logger.debug("Loaded #{map_size(patrol_paths)} patrol paths")

      {:error, reason} ->
        Logger.warning("Failed to load patrol paths: #{inspect(reason)}")
    end
  end

  # Load splines from client-extracted data (Spline2.tbl and Spline2Node.tbl)
  defp load_splines do
    splines_table = table_name(:splines)
    nodes_table = table_name(:spline_nodes)

    # Clear existing data
    :ets.delete_all_objects(splines_table)
    :ets.delete_all_objects(nodes_table)

    # Load Spline2 (spline definitions)
    splines_path = DataDir.resolve("Spline2.json")

    spline_count =
      case load_json_raw(splines_path) do
        {:ok, data} ->
          splines = Map.get(data, :spline2, [])

          for spline <- splines do
            normalized = %{
              id: spline[:ID],
              world_id: spline[:worldId],
              spline_type: spline[:splineType]
            }

            :ets.insert(splines_table, {spline[:ID], normalized})
          end

          length(splines)

        {:error, _reason} ->
          0
      end

    # Load Spline2Node (spline waypoints) - split across multiple files
    # Each node keeps its `row`, its position in the table (the parts in order): the
    # client breaks ordinal ties by it (see get_spline_nodes/1).
    {node_count, _rows} =
      Enum.reduce(1..4, {0, 0}, fn part, {count, first_row} ->
        nodes_path = DataDir.resolve("Spline2Node_part#{part}.json")

        case load_json_raw(nodes_path) do
          {:ok, data} ->
            nodes = Map.get(data, :spline2node, [])

            for {node, index} <- Enum.with_index(nodes, first_row) do
              normalized = %{
                id: node[:ID],
                row: index,
                spline_id: node[:splineId],
                ordinal: node[:ordinal],
                position0: node[:position0],
                position1: node[:position1],
                position2: node[:position2],
                facing0: node[:facing0],
                facing1: node[:facing1],
                facing2: node[:facing2],
                facing3: node[:facing3],
                delay: node[:delay],
                event_id: node[:eventId],
                frame_time: node[:frameTime]
              }

              :ets.insert(nodes_table, {node[:ID], normalized})
            end

            {count + length(nodes), first_row + length(nodes)}

          {:error, _reason} ->
            {count, first_row}
        end
      end)

    if spline_count > 0 do
      Logger.debug("Loaded #{spline_count} splines with #{node_count} waypoints")
    end
  end

  # Load entity spline mappings from NexusForever.WorldDatabase
  # This tells us which creatures should follow which patrol paths
  defp load_entity_splines do
    table_name = table_name(:entity_splines)

    # Clear existing data
    :ets.delete_all_objects(table_name)

    json_path = DataDir.resolve("entity_splines.json")

    case load_json_raw(json_path) do
      {:ok, data} ->
        by_world = Map.get(data, :by_world, %{})

        # Store keyed by world_id (integer) for efficient lookup
        # JSON keys become atoms like :"1387" with keys: :atoms, so convert to integer
        for {world_id_key, entities} <- by_world do
          world_id =
            cond do
              is_integer(world_id_key) -> world_id_key
              is_binary(world_id_key) -> String.to_integer(world_id_key)
              is_atom(world_id_key) -> world_id_key |> Atom.to_string() |> String.to_integer()
            end

          :ets.insert(table_name, {world_id, entities})
        end

        total = Map.get(data, :total_count, 0)
        worlds = map_size(by_world)
        Logger.info("Loaded #{total} entity spline mappings across #{worlds} worlds")

      {:error, reason} ->
        Logger.warning("No entity spline data found: #{inspect(reason)}")
    end
  end

  # Secondary index building

  # Build all secondary indexes
  defp build_all_indexes do
    Logger.debug("Building secondary indexes...")

    # Clear all index tables EXCEPT the ones built while loading their table:
    # customizations_by_race_sex (load_character_customizations) and
    # display_sources_by_source_id (load_item_display_sources). Clearing the
    # latter left every level-dependent item without a display (issue #70).
    for table <- @index_tables,
        table not in [:customizations_by_race_sex, :display_sources_by_source_id] do
      :ets.delete_all_objects(index_table_name(table))
    end

    # All index builds are independent - run them in parallel
    index_builders = [
      # Profession-based indexes
      fn -> build_index(:tradeskill_schematics, :schematics_by_tradeskill, :tradeSkillId) end,
      # Public event indexes
      fn -> build_index(:public_events, :public_events_by_world, :worldId) end,
      fn ->
        build_index(:public_event_objectives, :public_event_objectives_by_event, :publicEventId)
      end,
      # Instance indexes
      # Quest indexes
      fn -> build_index(:quests, :quests_by_zone, :worldZoneId) end,
      fn -> build_index(:quest_rewards, :quest_rewards_by_quest, :quest2Id) end,
      # Vendor indexes
      fn -> build_index(:npc_vendors, :vendors_by_creature, :creature_id) end,
      fn -> build_index_string(:npc_vendors, :vendors_by_type, :vendor_type) end,
      # Gossip indexes
      fn -> build_index(:gossip_entries, :gossip_entries_by_set, :gossipSetId) end,
      # Achievement indexes
      fn -> build_index(:achievements, :achievements_by_category, :achievementCategoryId) end,
      fn -> build_index(:achievements, :achievements_by_zone, :worldZoneId) end,
      # Path indexes
      fn -> build_index(:path_missions, :path_missions_by_episode, :pathEpisodeId) end,
      fn -> build_index(:path_missions, :path_missions_by_type, :pathTypeEnum) end,
      fn ->
        build_composite_index(:path_episodes, :path_episodes_by_zone, [:worldId, :worldZoneId])
      end,
      # Challenge indexes
      fn -> build_index(:challenges, :challenges_by_zone, :worldZoneId) end,
      # World location indexes
      fn -> build_index(:world_locations, :world_locations_by_world, :worldId) end,
      fn -> build_index(:world_locations, :world_locations_by_zone, :worldZoneId) end,
      # Spline node index
      fn -> build_index(:spline_nodes, :spline_nodes_by_spline, :spline_id) end,
      # Spell4 tiers by Spell4Base
      fn -> build_index(:spells, :spells_by_base, :base_spell_id) end,
      fn -> build_index(:spell4_effects, :effects_by_spell, :spellId) end,
      fn -> build_index(:spell4_telegraphs, :telegraphs_by_spell, :spell4Id) end,
      fn -> build_index(:factions2, :factions_by_parent, :faction2IdParent) end,
      fn -> build_index(:zones, :zones_by_parent, :parent_zone_id) end,
      fn -> build_index(:datacubes, :datacubes_by_zone, :worldZoneId) end,
      fn ->
        build_index(:faction_relationships, :faction_relationships_by_faction, :factionId0)
      end,
      fn -> build_index(:spell4_thresholds, :spell4_thresholds_by_parent, :spell4IdParent) end,
      fn ->
        build_index(:spell4_modifications, :spell4_modifications_by_effect, :spell4EffectsId)
      end,
      fn ->
        build_index(
          :spell4_effect_modifications,
          :spell4_effect_modifications_by_effect,
          :spell4EffectsId
        )
      end,
      fn -> build_index(:spell_phases, :spell_phases_by_owner, :spell4IdOwner) end
    ]

    Enum.each(index_builders, fn builder -> builder.() end)

    Logger.debug("Built #{length(index_builders)} secondary indexes")
  end

  # Build an index from a source table to an index table using an integer key field
  defp build_index(source_table, index_table, key_field) do
    source_name = table_name(source_table)
    index_name = index_table_name(index_table)

    # Group items by the key field and bulk insert
    tuples =
      :ets.tab2list(source_name)
      |> Enum.group_by(fn {_id, data} -> Map.get(data, key_field) end, fn {id, _data} -> id end)
      |> Enum.filter(fn {key, _ids} -> not is_nil(key) end)
      |> Enum.map(fn {key, ids} -> {key, ids} end)

    :ets.insert(index_name, tuples)
  end

  # Build an index using a string key field (converted to atom for storage)
  defp build_index_string(source_table, index_table, key_field) do
    source_name = table_name(source_table)
    index_name = index_table_name(index_table)

    # Group items by the key field (string keys) and bulk insert
    tuples =
      :ets.tab2list(source_name)
      |> Enum.group_by(fn {_id, data} -> Map.get(data, key_field) end, fn {id, _data} -> id end)
      |> Enum.filter(fn {key, _ids} -> not is_nil(key) end)
      |> Enum.map(fn {key, ids} -> {key, ids} end)

    :ets.insert(index_name, tuples)
  end

  # Build a composite index using multiple key fields as a tuple key
  defp build_composite_index(source_table, index_table, key_fields) do
    source_name = table_name(source_table)
    index_name = index_table_name(index_table)

    # Group items by a tuple of the key field values and bulk insert
    tuples =
      :ets.tab2list(source_name)
      |> Enum.group_by(
        fn {_id, data} ->
          Enum.map(key_fields, &Map.get(data, &1)) |> List.to_tuple()
        end,
        fn {id, _data} -> id end
      )
      |> Enum.filter(fn {key, _ids} -> not Enum.any?(Tuple.to_list(key), &is_nil/1) end)
      |> Enum.map(fn {key, ids} -> {key, ids} end)

    :ets.insert(index_name, tuples)
  end

  # Lookup IDs from an index, returns empty list if key not found
  defp lookup_index(index_table, key) do
    case :ets.lookup(index_table_name(index_table), key) do
      [{^key, ids}] -> ids
      [] -> []
    end
  end

  # Fetch full records from a table for a list of IDs
  defp fetch_by_ids(table, ids) do
    table_name = table_name(table)

    ids
    |> Enum.map(fn id ->
      case :ets.lookup(table_name, id) do
        [{^id, data}] -> data
        [] -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
  end

  defp stats do
    for table <- @tables, into: %{} do
      {table, count(table)}
    end
  end
end
