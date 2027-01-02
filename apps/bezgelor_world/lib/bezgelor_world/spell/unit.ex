defmodule BezgelorWorld.Spell.Unit do
  @moduledoc """
  Snapshot of a unit as the spell pipeline sees it: identity, placement, faction,
  vitals and properties. Built from a player entity or a CreatureManager creature.

      %{guid, type: :player | :creature, entity_type, position, rotation, hit_radius,
        faction, level, health, max_health, shield, max_shield, properties, alive?,
        abilities, action_set, vitals, auras, aura_stacks, aura_casters, class}

  `abilities` (known) and `action_set` (Limited Action Set) are Spell4Base ids,
  and `amps` the augment Spell4 ids of the AMPs taken, for prerequisites
  (`BezgelorWorld.Spell.Prerequisite`); empty for creatures.
  `vitals` are class resources (`BezgelorWorld.Spell.Vital`), `auras` the
  Spell4 ids the unit is under, `aura_stacks` the stack count of each
  (`%{spell4_id => stacks}`, from the aura container; SpellStack
  prerequisites), `aura_casters` each aura's Spell4 and caster (`{spell4_id,
  caster_guid}`; Spell130 prerequisites), `class` a player's class
  id (nil for creatures; resolves class-specific vitals).

  `entity_type` is NexusForever's EntityType (0 NonPlayer, 20 Player, ...).

  The unit also carries every player field `BezgelorWorld.Spell.Prerequisite`'s
  clauses read: `:race`, `:path` (the character's active path), `:quests` (the
  quest log), `:achievements` and `:titles` (from `Progress.PlayerCache`),
  `:tradeskills`, `:world_id` and `:world_zone_id`. Callers that know more
  (a zone's public events, combat state, auras) pass `extra` (or merge it) so a
  check never falls through to `:unhandled` for want of data.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureView
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.HeldHazards
  alias BezgelorWorld.Spell.{Auras, Blind, CooldownModifier, DiminishingReturns, ForcedAction, PlayerProperties, ThreatControl}
  alias BezgelorWorld.Zone.CreatureShield

  @entity_type_non_player 0
  @entity_type_destructible 2
  @entity_type_ai_turret 13
  @entity_type_harvest 5
  @entity_type_player 20

  # NexusForever UnitEntity.HitRadius default.
  @default_hit_radius 1.0

  @doc """
  A player's unit from its zone entity and character record. `properties`
  defaults to the base properties for the character's class and level (the
  zone passes `PlayerProperties.for_character/1`, which adds equipment).
  `spells` may give the player's `:abilities` and `:action_set`, `vitals` its
  class resources. `extra` holds the fields only a caller knows (the zone's
  `:quests`, its `:in_combat?`, the public events it is in, ...); it is merged
  last, so it can also override a character-derived field.
  """
  @spec from_player(map(), map() | nil, map() | nil, map(), map(), map()) :: map()
  def from_player(
        entity,
        character,
        properties \\ nil,
        spells \\ %{},
        vitals \\ %{},
        extra \\ %{}
      ) do
    character = character || %{}
    level = entity.level || Map.get(character, :level) || 1

    properties =
      (properties || PlayerProperties.base(Map.get(character, :class), level))
      |> Map.merge(Map.get(entity, :properties) || %{})

    %{
      guid: entity.guid,
      type: :player,
      entity_type: @entity_type_player,
      position: entity.position,
      rotation: entity.rotation,
      hit_radius: @default_hit_radius,
      # With the race, the model that times the player's swings (Spell.HitTiming).
      sex: Map.get(character, :sex),
      faction: Map.get(character, :faction_id) || 166,
      # Faction2 id -> reputation amount (the client asks it before the faction rows).
      reputation: BezgelorWorld.Progress.ReputationCache.get(Map.get(character, :id)),
      level: level,
      health: entity.health || 0,
      max_health: entity.max_health || entity.health || 0,
      shield: 0,
      max_shield: 0,
      properties: properties,
      alive?: (entity.health || 0) > 0,
      abilities: Map.get(spells, :abilities, []),
      action_set: Map.get(spells, :action_set, []),
      # The augment spells of the AMPs taken (Prerequisite "Unknown50" AMP gates)
      amps: Map.get(spells, :amps, []),
      # The ids of those AMPs (EldanAugmentation227 gates)
      amp_ids: Map.get(spells, :amp_ids, []),
      # The AMPs unlocked (UnlockedAmp, prerequisite 231).
      unlocked_amp_ids: Map.get(spells, :unlocked_amp_ids, []),
      vitals: vitals,
      auras: [],
      aura_stacks: %{},
      aura_casters: [],
      # Players have no Creature2Difficulty (179): present but nil, as for creatures.
      creature_difficulty: nil,
      # A unit the zone hasn't told otherwise is not in combat and not stealthed.
      in_combat?: false,
      stealthed?: false,
      public_events: [],
      public_event_objectives: %{},
      public_event_teams: %{}
    }
    # Every player field Prerequisite's clauses read (race, path, quest log,
    # achievements, titles, tradeskills, world, ...). The entity's level and the
    # default faction win over the character record's.
    |> Map.merge(
      player_facts(character, %{level: level, faction: Map.get(character, :faction_id) || 166})
    )
    |> Map.merge(extra)
  end

  @doc """
  Every player field `BezgelorWorld.Spell.Prerequisite`'s clauses read, from a
  character record and the online caches: `:level, :race, :class, :faction, :base_faction,
  :path` (the active path), `:quests` (empty; a zone's log goes in `extra`),
  `:achievements` and `:titles` (`Progress.PlayerCache`), `:tradeskills`,
  `:world_id, :world_zone_id` and `:character_id` (for ItemOnCharacter).

  `extra` (a zone's log, state and public-event views) is merged last. This is
  the one place the player side of the unit is built, so a clause can't fall
  through to `:unhandled` for want of a key; `from_player/6` layers the entity
  fields on top and callers without an entity (account items, guild
  achievements, a character's progression) merge it over their own map.
  """
  @spec player_facts(map() | nil, map()) :: map()
  def player_facts(character, extra \\ %{}) do
    character = character || %{}
    facts = PlayerCache.get(Map.get(character, :id))

    %{
      level: Map.get(character, :level) || 1,
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      faction: Map.get(character, :faction_id),
      base_faction: Map.get(character, :faction_id),
      path: Map.get(character, :active_path) || 0,
      quests: QuestLog.new(),
      achievements: facts.achievements,
      achievement_data: Map.get(facts, :achievement_data, %{}),
      titles: facts.titles,
      tradeskills: Map.get(character, :tradeskills) || facts.tradeskills,
      world_id: Map.get(character, :world_id),
      world_zone_id: Map.get(character, :world_zone_id),
      character_id: Map.get(character, :id),
      # The account's dyes and costumes (prerequisites 245, 275).
      account_id: Map.get(character, :account_id)
    }
    |> Map.merge(extra)
  end

  @doc """
  The fields of a creature's unit (`from_creature/1`) that an idle creature's aggro scan reads
  (`Zone.CreatureCombat.aggro_target/3`), with the same values, and none of the rest: building the
  whole unit works out every property of the creature's level (`CreatureProperties.properties/2`), a few
  hundred microseconds, once per creature near a player on every idle tick. `hit_radius` is the
  creature's `hit_radius/1` when the caller already knows it. A spawn that gives its own (`:hit_radius` in
  its spawn def, a designed spawn's) keeps it, as in `from_creature/1`.
  """
  @spec aggro_fields(map(), float() | nil) :: map()
  def aggro_fields(%{entity: entity} = creature_state, hit_radius \\ nil) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}
    {faction, _} = ServerEntityCreate.creature_factions(creature_state)
    ai = Map.get(creature_state, :ai)

    %{
      entity_type: spawn_def[:entity_type] || @entity_type_non_player,
      hit_radius: spawn_def[:hit_radius] || hit_radius || hit_radius(entity.creature_id),
      scene_prop?: spawn_def[:scene_prop] == true,
      corpse?: spawn_def[:corpse] == true,
      faction: faction,
      level: entity.level || 1,
      alive?: (entity.health || 0) > 0 and not (ai && ai.state == :dead)
    }
  end

  @doc """
  The fields of a player's unit that say whether another player or its pet can attack it (`Spell.Caster.damageable?/2`):
  `target_fields/1` for a player, with the opponent of its duel and its side in a match. `entity` and `info` are the
  zone's. For a class pet's search, which builds no whole unit.
  """
  @spec player_target_fields(map(), map()) :: map()
  def player_target_fields(entity, info) do
    Map.merge(
      %{
        guid: entity.guid,
        type: :player,
        entity_type: @entity_type_player,
        health: entity.health || 0,
        alive?: (entity.health || 0) > 0,
        duel_opponent: info[:duel_opponent]
      },
      BezgelorWorld.Zone.PvpHooks.unit_fields_of(info)
    )
  end

  @doc """
  The fields of a creature's unit (`from_creature/1`) that say whether a player or its pet can attack it
  (`Spell.Caster.damageable?/2`, `Faction.units_hostile?/2`), with the same values and none of the rest: for a
  class pet's search, which builds no whole unit. A field those rules come to read belongs here too. What a
  pet has of its owner's duel and match the zone adds to either (`Zone.Pets.with_owner_side/2`).
  """
  @spec target_fields(map()) :: map()
  def target_fields(%{entity: entity} = creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}
    {faction, _} = ServerEntityCreate.creature_factions(creature_state)
    ai = Map.get(creature_state, :ai)

    %{
      guid: entity.guid,
      type: :creature,
      entity_type: spawn_def[:entity_type] || @entity_type_non_player,
      creature_id: entity.creature_id,
      vendor?: spawn_def[:vendor] == true,
      scene_prop?: spawn_def[:scene_prop] == true,
      faction: faction,
      health: entity.health || 0,
      alive?: (entity.health || 0) > 0 and not (ai && ai.state == :dead),
      evading?: (ai && ai.state == :evade) || false,
      hurtable_pet?: BezgelorWorld.Zone.Pets.hurtable?(spawn_def[:pet]),
      untargetable?: get_in(creature_state, [Access.key(:script_flags, %{}), :untargetable]) == true,
      owner_guid: owner_guid(spawn_def)
    }
  end

  # The player a creature stands for: a class pet's owner, or whose Tether a placed anchor holds
  # (Zone.TetherAnchors): between players the anchor is its caster's, so only their foes can break it.
  defp owner_guid(spawn_def), do: get_in(spawn_def, [:pet, :owner]) || spawn_def[:tether_owner]

  # Does no hit kill a creature of this spawn: one that gives up instead (`yields_at:`) or keeps its last point of health
  # (`undying:`)?
  defp outlives_hits?(spawn_def), do: is_number(spawn_def[:yields_at]) or spawn_def[:undying] == true

  @doc "A creature's current state needed to settle an already-rolled damage hit."
  @spec damage_impact_fields(map()) :: map()
  def damage_impact_fields(%{entity: entity} = creature_state) do
    auras = Map.get(creature_state, :auras, %{})
    {shield, _max} = CreatureShield.values(creature_state)

    %{
      guid: entity.guid,
      type: :creature,
      creature_id: entity.creature_id,
      yields?: outlives_hits?(Map.get(creature_state, :spawn_def) || %{}),
      health: entity.health || 0,
      shield: shield,
      cc_states: Auras.cc_states(auras, System.monotonic_time(:millisecond)),
      personal_mods: Auras.personal_mods(auras),
      personal_damage_modifiers: Auras.personal_damage_modifiers(auras)
    }
    |> Map.merge(shield_fields(creature_state, shield, auras))
  end

  # The share of a hit the shield takes (ShieldMitigationMax, DamageCalculator.apply_shield/2) is a property.
  defp shield_fields(_creature_state, 0, _auras), do: %{}

  defp shield_fields(creature_state, _shield, auras),
    do: %{shield_overloaded?: shield_overloaded?(auras), properties: effective_properties(creature_state)}

  @doc "A creature's unit from its CreatureManager state."
  @spec from_creature(map()) :: map()
  def from_creature(%{entity: entity} = creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}
    {faction, _} = ServerEntityCreate.creature_factions(creature_state)
    ai = Map.get(creature_state, :ai)

    caster_stacks = Auras.caster_stacks(Map.get(creature_state, :auras, %{}))
    properties = effective_properties(creature_state)
    {shield, max_shield} = CreatureShield.values(creature_state)

    %{
      guid: entity.guid,
      type: :creature,
      entity_type: spawn_def[:entity_type] || @entity_type_non_player,
      position: entity.position,
      rotation: entity.rotation,
      hit_radius: spawn_def[:hit_radius] || hit_radius(entity.creature_id),
      creature_id: entity.creature_id,
      # Keep the parts CreatureView.shown_to?/2, Sight.reaches/4 and Faction.target_dummy?/1 read, separate from a
      # pet's owner_guid.
      spawn_def: Map.take(spawn_def, [:only_for, :far_view, :training_dummy]),
      # The Creature2DisplayInfo it shows: its model times its swings (Spell.HitTiming).
      display_info: Map.get(entity, :display_info),
      # (or its owner's, when it wears their look: `Zone.Pets.mimic/2`)
      mimic: Map.get(creature_state, :mimic),
      # A vendor spawn (the designed service-NPC protection, Faction.units_hostile?/2).
      vendor?: spawn_def[:vendor] == true,
      # Its QuestChecklistIdx: its bit in a checklist objective (prerequisite 94).
      quest_checklist_idx: spawn_def[:quest_checklist_idx],
      # A quest scene's prop (a projection, the dead): never attackable (Zone.SceneProps).
      scene_prop?: spawn_def[:scene_prop] == true,
      # A corpse a quest uses: it never starts a fight (Zone.SceneProps, Zone.CreatureCombat).
      corpse?: spawn_def[:corpse] == true,
      # A ground cast's invisible unit at its point (Spell.FieldUnit): never a telegraph's target.
      field_unit?: spawn_def[:field_unit] != nil,
      # A dug-in node that dug itself out and ran (Zone.Creatures.maybe_scurry/3): it dies as a crab.
      scurried?: Map.get(creature_state, :scurried) == true,
      # One that gives up instead of dying (a script's `yields_at:`), or never dies (`undying:`): no hit kills it.
      yields?: outlives_hits?(spawn_def),
      faction: faction,
      level: entity.level || 1,
      health: entity.health || 0,
      max_health: entity.max_health || entity.health || 0,
      shield: shield,
      max_shield: max_shield,
      shield_overloaded?: shield_overloaded?(Map.get(creature_state, :auras, %{})),
      properties: properties,
      creature_difficulty: creature_field(entity.creature_id, :difficulty_id),
      # Its UnitRace (Creature2 unitRaceId; prerequisite 196).
      unit_race: creature_field(entity.creature_id, :race_id),
      alive?: (entity.health || 0) > 0 and not (ai && ai.state == :dead),
      # Leashed and running home: immune to everything (Spell.Caster).
      evading?: (ai && ai.state == :evade) || false,
      abilities: [],
      action_set: [],
      vitals: %{},
      cooldown_modifier_auras:
        creature_state |> Map.get(:auras, %{}) |> Map.values() |> CooldownModifier.auras(),
      # Spell4 ids of the lasting effects on it (UnderSpell prerequisites).
      auras: creature_state |> Map.get(:auras, %{}) |> Map.values() |> Enum.map(& &1.spell4_id),
      # Stack counts per Spell4 (SpellStack prerequisites, Prerequisite type 59).
      aura_stacks: Auras.stack_totals(caster_stacks),
      # Each aura's Spell4 and caster (Spell130 prerequisites: an area's preferred targets).
      aura_casters: Auras.casters(Map.get(creature_state, :auras, %{})),
      # PersonalDmgHealMod auras: damage and healing between it and their casters (DamageCalculator).
      personal_mods: Auras.personal_mods(Map.get(creature_state, :auras, %{})),
      aura_caster_stacks: caster_stacks,
      # A creature script's opt-in: the Proxy rows that would cast these spells cast nothing, the script
      # casts them itself where and when they land (Spell.Caster; the Cyclopean Parasite's Splattering Slime,
      # Wrathbone's shard circles).
      scripted_proxies:
        get_in(creature_state, [Access.key(:script_flags, %{}), :scripted_proxies]) || [],
      # A creature script's opt-in: these spells' ForcedMove rows on the creature itself move nothing on the
      # server, the script moves it (Spell.SupportEffects; the Cyclopean Parasite's Splattering Slime).
      scripted_moves:
        get_in(creature_state, [Access.key(:script_flags, %{}), :scripted_moves]) || [],
      # Its own ForcedMove rows take their time (Spell.SupportEffects `timed/3`): an ordinary creature's. A scripted
      # fight's, a pet's and an ore wurm's (it moves under the ground) are made at once, as before.
      timed_moves:
        not is_map_key(creature_state, :script_flags) and
          not Enum.any?(
            [:pet, :ore_wurm],
            &is_map_key(Map.get(creature_state, :spawn_def) || %{}, &1)
          ),
      # An ore wurm's ProxyLinearAE points are cast by helper units at the points (Spell.Caster,
      # Zone.OreWurms.spew_helper/3).
      proxy_helpers: Map.has_key?(Map.get(creature_state, :spawn_def) || %{}, :ore_wurm),
      # And its target rows follow its target to the moment they go off (Spell.Caster `follow_point/3`).
      follows_target: Map.has_key?(Map.get(creature_state, :spawn_def) || %{}, :ore_wurm),
      # The difficulty of the encounter it belongs to (0 normal, 1 veteran; nil outside one): Prerequisite type 143.
      # A unit a script spawned carries its spawner's (`Zone.ScriptHooks`).
      difficulty: difficulty(creature_state),
      # Spell4 id of the damage row => the share of its damage it keeps, or nil (`Script.HeldHazards`).
      held_attacks: HeldHazards.attacks(entity.creature_id, difficulty(creature_state)),
      # Counters an encounter script keeps on it (`{:set_flags, who, %{counters: %{id => n}}}`),
      # read by Prerequisite type 76.
      script_counters: get_in(creature_state, [Access.key(:script_flags, %{}), :counters]) || %{},
      # A script's `combat_prerequisites` flag (Script.EncounterSpec): InCombat (Prerequisite type 28) reads whether it
      # fights. Without the flag a creature never counts as in combat, as before (Trogun's 60501 needs it, Kel Voreth).
      in_combat?:
        get_in(creature_state, [Access.key(:script_flags, %{}), :combat_prerequisites]) == true and
          BezgelorCore.AI.in_combat?(ai),
      # Whether it fights, whatever its script says: not for Prerequisite 28 (Spell.AuraEffects `used_unit_cc?/4`).
      fighting?: BezgelorCore.AI.in_combat?(ai),
      # A script's `invulnerable` flag: spells still take it (an interrupt lands), but their damage is dropped
      # before it is shown (Spell.Caster `damage_target/6`).
      invulnerable?: get_in(creature_state, [Access.key(:script_flags, %{}), :invulnerable]) == true,
      # A script's `untargetable` flag: no spell takes it as a target (`attackable?/1`).
      untargetable?: get_in(creature_state, [Access.key(:script_flags, %{}), :untargetable]) == true,
      # An Engineer's bot (`Zone.Pets`).
      bot?: BezgelorWorld.Zone.Pets.bot?(spawn_def[:pet]),
      # A class pet that can be hurt: a bot or the Esper's Geist (`Zone.Pets.hurtable?/1`).
      hurtable_pet?: BezgelorWorld.Zone.Pets.hurtable?(spawn_def[:pet]),
      # A script's `cc_immune` flag: crowd control from others does not land, but an interrupting one still interrupts
      # (Spell.AuraEffects; Script.EncounterSpec `cc_immune`).
      cc_immune?: get_in(creature_state, [Access.key(:script_flags, %{}), :cc_immune]) == true,
      # The share of its time the next Taunt and Detaunt on it keep (`cc_next/1`).
      cc_next: cc_next(creature_state),
      # A script's `teleport_to` (Spell4 id => :location or position): the Teleports that move it (Spell.Caster).
      teleport_to: get_in(creature_state, [Access.key(:script_flags, %{}), :teleport_to]),
      # Crowd-control states it is under now (Vulnerability: DamageCalculator): one that has run out no longer counts,
      # whether the zone's sweep has taken it off or not.
      cc_states: creature_state |> Map.get(:auras, %{}) |> Auras.cc_states(System.monotonic_time(:millisecond)),
      cc_ending: creature_state |> Map.get(:auras, %{}) |> Auras.cc_ending(System.monotonic_time(:millisecond)),
      threat_control: ThreatControl.damage_auras(Map.get(creature_state, :auras, %{})),
      deflected_chance: ForcedAction.deflected_chance(Map.get(creature_state, :auras, %{})),
      # The Blinds that lower its Hit Chance (DamageCalculator).
      blinds: Blind.auras(Map.get(creature_state, :auras, %{})),
      personal_damage_modifiers:
        Auras.personal_damage_modifiers(Map.get(creature_state, :auras, %{})),
      # SpellEffectTypes it is immune to (SpellEffectImmunity auras: Spell.Caster).
      effect_immunities:
        creature_state |> Map.get(:auras, %{}) |> BezgelorWorld.Spell.Auras.effect_immunities(),
      # Spells it is immune to (SpellImmunity auras: Spell.Caster).
      spell_immunities:
        creature_state |> Map.get(:auras, %{}) |> BezgelorWorld.Spell.Auras.spell_immunities(),
      # The planes it is seen in and sees (BezgelorWorld.Planes).
      planes: BezgelorWorld.Planes.of_creature(creature_state),
      # A class pet's owner (Zone.Pets; Zone.Duels counts pets for their owners). What the owner's duel and match
      # say of the pet the zone adds, which knows the owner (`Zone.Pets.with_owner_side/2`).
      # So does a player's Tether anchor (`owner_guid/1`).
      owner_guid: owner_guid(spawn_def),
      # The residence a housing plug or house belongs to (prerequisites 182, 186, 260).
      residence_id: get_in(spawn_def, [:housing, :residence_id]),
      # Base interrupt armor (spawn stat 21, see Zone.Creatures) plus auras'.
      interrupt_armor:
        BezgelorWorld.Spell.InterruptArmor.with_auras(
          Map.get(creature_state, :interrupt_armor) || spawn_stat(spawn_def, 21),
          Map.get(creature_state, :auras, %{})
        ),
      class: nil
    }
  end

  # As `Zone.Creatures.apply_aura/5` will treat them: a script's `taunt_immune` creature refuses every Taunt.
  @cc_taunt 13
  defp cc_next(creature_state) do
    next =
      DiminishingReturns.next(Map.get(creature_state, :cc_dr, %{}), System.monotonic_time(:millisecond))

    if get_in(creature_state, [Access.key(:script_flags, %{}), :taunt_immune]) == true,
      do: Map.put(next, @cc_taunt, :refused),
      else: next
  end

  defp spawn_stat(spawn_def, stat) do
    Enum.find_value(spawn_def[:stat_overrides] || [], 0, fn
      %{stat_id: ^stat, value: v} when is_number(v) and v != 0 -> trunc(v)
      _ -> nil
    end)
  end

  @doc """
  NexusForever `IsValidAttackTarget`: players and non-player creatures, and
  (beyond NexusForever, whose AiTurretEntity is not a unit) AI turrets: Quest2
  kill objectives name Creature2 rows of CreationTypeEnum 13 (the New Player
  Experience's Sim-Turrets 73494/74862, objectives 21288/21316 "Interrupt the
  Sim-Turret ... then destroy it"), and the Sim-Turret casts an interruptible
  spell (85469 "Charging - Dominion Turret"). Quest kill objectives also name
  harvest nodes the quest wants destroyed (A Fiery Escape's Fallen Trees
  30799/30798/30796, GatherResource type 21: retail's patch note tells players
  to attack the Fallen Trees, and Creature2OverrideProperties gives them 200
  health), so a HarvestUnit is attackable too. So is a Destructible, which is there to be destroyed (the Broken
  Fuselages of "Edge of Twilight", `Zone.Creatures`). Doors and the like can't be
  attacked, nor can a quest scene's props (designed,
  `BezgelorWorld.Zone.SceneProps`: the Skywatch hologram, the dead of a scene), nor a unit a
  script made `untargetable` (Gromka's Fire Totems: a cast meant for her is not spent on them), nor the unit a
  ground cast placed at its point (`BezgelorWorld.Spell.FieldUnit`).
  Of the class pets, an Engineer's bots and the Esper's Geist can be attacked (`Zone.Pets.hurtable?/1`).
  """
  @spec attackable?(map()) :: boolean()
  def attackable?(%{scene_prop?: true}), do: false
  def attackable?(%{untargetable?: true}), do: false
  def attackable?(%{field_unit?: true}), do: false
  def attackable?(%{hurtable_pet?: true}), do: true

  def attackable?(%{entity_type: type}),
    do:
      type in [
        @entity_type_non_player,
        @entity_type_destructible,
        @entity_type_ai_turret,
        @entity_type_harvest,
        @entity_type_player
      ]

  @doc """
  Is the candidate a player in the caster's party or raid, or on their team in a match? The zone supplies
  membership at execution (`world.same_group?`).
  """
  @spec party_member?(map(), map(), map()) :: boolean()
  def party_member?(%{type: :player, guid: guid}, caster, %{same_group?: same_group?}),
    do: same_group?.(caster.guid, guid)

  def party_member?(_unit, _caster, _world), do: false

  @doc """
  May an area or a trap of `caster` take `unit`? Not one that is there for another player alone (`only_for` in its spawn
  definition, `CreatureView.shown_to?/2`): a player is not sent it, and it would fight them unseen. A player's own units (a
  pet) go by their owner. The damage of such a unit asks the same the other way round, `unit` the one who strikes. True for
  every other unit, in one pattern match: a light unit has a `spawn_def` only for this.
  """
  @spec shown_to_caster?(map(), map()) :: boolean()
  def shown_to_caster?(%{spawn_def: %{only_for: _}} = unit, caster) do
    case caster do
      %{type: :player, guid: guid} -> CreatureView.shown_to?(unit, guid)
      %{owner_guid: owner} when owner != nil -> CreatureView.shown_to?(unit, owner)
      _ -> true
    end
  end

  def shown_to_caster?(_unit, _caster), do: true

  @doc """
  The unit as an aura stores it, or as a delayed shield heal carries it: without `:creature_near?`, the zone's
  creature lookup. The zone gives an aura's caster a current lookup for each tick; a shield heal reads none.
  """
  @spec storable(map()) :: map()
  def storable(unit), do: Map.delete(unit, :creature_near?)

  @doc "The difficulty of the encounter a creature's state belongs to: 0 normal, 1 veteran, nil outside one."
  @spec difficulty(map()) :: integer() | nil
  def difficulty(creature_state) do
    get_in(creature_state, [Access.key(:script_flags, %{}), :difficulty]) ||
      get_in(creature_state, [Access.key(:spawn_def, %{}), :difficulty])
  end

  # Client-side defaults for the creature's level (CreatureLevel x multipliers).
  @doc """
  The few fields of `from_creature/1` a hit test reads (`guid`, `position`, `hit_radius`,
  `field_unit?`, and `spawn_def` for a unit that is there for one player alone, `shown_to_caster?/2`), equal to those of the whole unit, without its properties: for picking the
  creatures a telegraph covers before building the whole unit of each. `hit_radius` is
  `hit_radius(creature_id)`, passed in so a caller can keep it per Creature2 id; a spawn that gives
  its own (`:hit_radius` in its spawn def, a designed spawn's) keeps it.
  """
  @spec light_from_creature(map(), float()) :: map()
  def light_from_creature(%{entity: entity} = creature_state, hit_radius) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    light = %{
      guid: entity.guid,
      position: entity.position,
      hit_radius: spawn_def[:hit_radius] || hit_radius,
      field_unit?: spawn_def[:field_unit] != nil
    }

    # (this runs for each creature near every cast: nothing is built for an ordinary one)
    case spawn_def do
      %{only_for: player} when player != nil -> Map.put(light, :spawn_def, %{only_for: player})
      _ -> light
    end
  end

  @doc """
  The same hit-test fields of a player's unit (`from_player/6`): its `guid`, `position` and
  `hit_radius`, equal to those of the whole unit, which has no `field_unit?` (a player is never
  one). For picking the players a telegraph covers before building the whole unit of each.
  """
  @spec light_from_player(map()) :: map()
  def light_from_player(entity) do
    %{guid: entity.guid, position: entity.position, hit_radius: @default_hit_radius}
  end

  # A creature's properties with its auras' modifiers.
  defp effective_properties(%{entity: entity} = creature_state) do
    entity
    |> creature_properties()
    |> BezgelorWorld.Spell.PropertyModifiers.apply(
      creature_state |> Map.get(:auras, %{}) |> Map.values(),
      entity.level || 1,
      &Store.unit_property_default/1
    )
  end

  # A shield disabled for a time (effect 0x40) takes no part of a hit, as a player's.
  defp shield_overloaded?(auras), do: Enum.any?(auras, &match?({_id, %{type: 0x40}}, &1))

  defp creature_properties(%{creature_id: id, level: level} = entity) when is_integer(id) do
    id
    |> BezgelorWorld.CreatureProperties.properties(level || 1)
    |> Map.merge(Map.get(entity, :properties) || %{})
  end

  defp creature_properties(entity), do: Map.get(entity, :properties) || %{}

  defp creature_field(nil, _field), do: nil

  defp creature_field(creature_id, field) do
    case Store.get(:creatures, creature_id) do
      {:ok, creature} -> Map.get(creature, field)
      :error -> nil
    end
  end

  # NexusForever InitialiseHitRadius: Creature2ModelInfo.hitRadius x Creature2.modelScale. A
  # creature with no model info (creature2ModelInfoId 0) takes its display's hitRadius x the
  # display's scale x modelScale, the display of its group's first entry (the one a spawn
  # takes at weight 0). Otherwise 1.0.
  @doc "The hit radius of Creature2 `creature_id` (units; see the rule above)."
  @spec hit_radius(non_neg_integer() | nil) :: float()
  def hit_radius(nil), do: @default_hit_radius

  def hit_radius(creature_id) do
    with {:ok, creature} <- Store.get(:creatures, creature_id),
         radius when is_float(radius) <- base_hit_radius(creature) do
      radius * ((Map.get(creature, :model_scale) || 1.0) / 1)
    else
      _ -> @default_hit_radius
    end
  end

  # The model's hitRadius when the creature has a model row (0 included: a point, an invisible
  # caster); else its display's hitRadius x scale; nil when neither row exists (1.0).
  defp base_hit_radius(creature) do
    case Map.get(creature, :model_info_id) do
      model_info when is_integer(model_info) and model_info > 0 ->
        Store.get_model_hit_radius(model_info) || display_hit_radius(creature)

      _ ->
        display_hit_radius(creature)
    end
  end

  defp display_hit_radius(creature) do
    case Store.display_info_for_group(Map.get(creature, :display_group_id) || 0) do
      display when is_integer(display) and display > 0 ->
        case Store.get_display_hit_radius(display) do
          {radius, display_scale} -> radius * display_scale
          nil -> nil
        end

      _ ->
        nil
    end
  end
end
