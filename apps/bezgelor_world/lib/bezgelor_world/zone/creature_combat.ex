defmodule BezgelorWorld.Zone.CreatureCombat do
  @moduledoc """
  Creatures fighting back: aggro, chase, attack, leash and evade.

  NexusForever has the threat list and the combat-state packets, but its
  creature combat AI is a TODO (`CombatAI.Update`), so the behaviour here is
  designed, using NexusForever's packets and semantics where they exist:

    * **Combat state** follows the threat list (NexusForever `InCombat`): a
      creature enters combat when it gains threat (damage, or aggro) and leaves
      it when its threat list empties. ServerUnitEnteredCombat goes to its
      viewers on each change, with NexusForever's combat stance
      (`UnitEntity.UpdateCombatState`): StandState Stand (the combat pose) and
      weapons out in combat, StandState State0 and sheathed out of it.
    * **Target**: the top of the threat list (NexusForever `CombatAI`). A new
      target is announced with ServerEntityTargetUnit to the viewers and
      ServerEntityAggroSwitch to the targeted player (`CreatureEntity.SetTarget`).
    * **Threat list**: its top five go to the players who target the creature
      (ServerEntityThreatListUpdate), after a combat tick that changed them, and
      empty once it evades, gives up or dies.
    * **Aggro**: an idle creature whose faction is hostile to a live player
      within #{15.0} units (plus both hit radii) attacks it. Neutral creatures
      only fight back, unless a script makes them `aggressive` (`aggro_target/3`).
      A stealthed player is not seen, and one with an AggroImmune aura (a holoring boost, a
      cinematic, Void Slip's Void) is left alone. Those two keep a
      fight from starting only: one already under way goes on with a player who stealths or holds
      AggroImmune, and its holder can still start one by attacking. Where a spell is meant to shed
      a fight it carries a ThreatModification row of its own (Tactical Retreat's 34298, "Clear
      Aggro" 75992, 75768), as Void Slip's plane change does.
    * **Sight**: a creature only fights a player whose client is shown it and
      that it has a line of sight to (`BezgelorWorld.Sight`): it doesn't aggro on
      a player beyond the view range, kept from the creature (a visibility gate)
      or behind a ridge, drops one that goes out of view, and doesn't swing
      through the terrain (it closes in; a stationary one gives up).
    * **Chase**: out of reach, the creature runs (Creature2ModelInfo runLand)
      to within reach of its target, re-pathing as the target moves. In reach
      it stops and faces the target (SetRotationFaceUnit). It stands while its
      target is in reach and never backs away from it: a player walking at a
      creature does not move it (`chase/7`).
    * **Attack**: its model's auto-attack spell (`Store.get_creature_auto_attack/1`;
      one the model it is drawn with has no animation for can give way to one that
      model can show, `shown_attack/3`; a shared humanoid one can give way to the one
      that goes with what it holds, `playable_attack/3`)
      through the same spell pipeline as players, at the spell's global
      cooldown (1.5 s for the standard creature attacks). A creature whose
      Creature2 row names no model info takes the attack of the model its
      appearance draws (`Store.get_display_auto_attack/1`), if it can be fought
      (`fightable?/1`).
    * **Still units**: objects, the units on the designed passive list and the
      corpses a quest uses never aggro, chase or swing (`combatant?/1`).
    * **Abilities**: an unscripted creature with known abilities
      (`BezgelorData.CreatureAbilities`) casts one in place of a swing when
      one is due (`BezgelorWorld.Zone.CreatureAbilityRotation`), standing still
      for its cast bar. Scripted creatures keep their scripts' rotations. Those of a kit
      (`creature_ability_kits.json`) take turns within a pack (`t:pack/0`).
    * **Leash and evade**: farther than #{40.0} units from where combat started
      (NexusForever `LeashPosition`), or with no one left on its threat list,
      it drops all threat, runs back there and heals to full, then resumes its
      patrol.

  Reach is the attack spell's range plus half of both hit radii (the share of them the
  telegraph hit test counts, `bodies/2`), the spell being the
  one it attacks with now (a script's own attacks in place of its model's, `attack_range/2`):
  a creature with a ranged attack stands off (an unscripted one no farther than its shortest-ranged
  ability reaches, and a scripted one that swings its model's attack no farther than the
  shortest-ranged ability its encounter casts at its target, unless it is held in place) and one
  with a swing closes in, as near as the cones it strikes with are drawn (`within_cones/7`). A swing (an
  attack of #{8.0} m or less) also needs the attacker level with its target, within
  #{3.0} m up or down (`level?/3`), and a flying creature closing in for one comes down to
  the target's height beside it instead of stopping on the 3-D line to it
  (`level_toward/3`): a Mossbeak coming off a patrol 25 m up stopped 6 m straight above the
  player it fought and hit it from there (player report 62, bez-qycr).

  Functions take a creature's state (as kept by `BezgelorWorld.Zone.Creatures`)
  and the zone's players as `%{guid => %{position, hit_radius, faction,
  alive?, connection}}`, send their packets to the creature's viewers, and
  return the casts for the zone to run as `{creature_guid, request}`.
  """

  alias BezgelorCore.{AI, FloorPlan}
  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorProtocol.{Connection, CreatureMovement, PacketWriter, ShownHealth, Teleport}
  alias BezgelorData.Tradeskills
  alias BezgelorWorld.{Bank, BindPoint, CreatureViewers, Faction, Planes, Sight, Taxi}
  alias BezgelorWorld.Loot.Profile
  alias BezgelorWorld.Progress.ReputationOverrides
  alias BezgelorWorld.Spell.{AuraPackets, TelegraphRows, Tether, Unit}
  alias BezgelorWorld.Zone.{ChaseTerrain, CorpseFall, CreatureAbilityRotation, CreatureShield, CreatureTurn}
  alias BezgelorWorld.Zone.{PlayerResources, SceneProps}

  alias BezgelorProtocol.Packets.World.{
    ServerEntityAggroSwitch,
    ServerEntityCreate,
    ServerEntityHealthUpdate,
    ServerEntityStandState,
    ServerEntityStatUpdateInteger,
    ServerEntityTargetUnit,
    ServerEntityThreatListUpdate,
    ServerEntityThreatUpdate,
    ServerSpellStart,
    ServerUnitEnteredCombat
  }

  @leash_range 40.0
  # A tethered creature's leg shorter than this (m) is not taken (Spell.Tether).
  @tether_min_leg 0.1
  @aggro_range 15.0
  # A player is noticed at about this distance, centre to centre (retail captures,
  # quanticascience). A creature too big to be reached that close notices on contact.
  # `@aggro_range` stays the least reach of a standing creature that is already fighting.
  @notice_range 12.0
  # Re-path a chase when its destination would move this far.
  @repath_distance 1.5
  # Stop this far inside reach, so small target moves don't restart the chase.
  @reach_margin 0.75
  # In reach with the terrain in the way, it runs this close (BezgelorWorld.Sight).
  @los_close_in 1.0
  # Chase toward where a moving target will be this far ahead, renewing the
  # path when it would be off by @repath_moving; a target is "still" after
  # @still_ms without a position change.
  @lead_ms 500
  @repath_moving 0.5
  @still_ms 400
  # How far ahead on its way a walking creature's direction is read (`facing_its_way/2`).
  @a_step_ms 50
  # A target moving faster than this (units/s, horizontally) is "moving".
  @moving_speed 1.0
  # A target in mid-air (a jump, a double jump) is chased at its footing, not where it hangs
  # (`track_footing/4`). A step that rises more than @footing_slope m for each metre along the
  # ground, and @footing_step more, leaves the ground; the footing stays at the height it left
  # until the target comes back down to it, stands level (two steps of less than @footing_level
  # up or down) or has been off the ground for @footing_ms. Designed
  # (docs/design/designed-values.md, Combat: creatures).
  @footing_slope 0.5
  @footing_step 0.25
  @footing_level 0.1
  @footing_ms 1_500
  @default_run_speed 7.0
  # An attack of this range or less is a swing: it needs the attacker beside the target, not
  # above or below it (`level?/3`), whatever the 3-D distance says (designed).
  @melee_range 8.0
  @swing_band 3.0
  @default_attack_interval 2_000
  # A swing every 1.5 s (the auto-attack's global cooldown) started each new
  # cast before the last swing animation finished, so swings went missing in
  # the client (2026-10-10 test). Creatures attack no faster than this.
  @min_attack_interval 2_500

  @type players :: %{non_neg_integer() => map()}
  @type cast :: {non_neg_integer(), map()}
  @typedoc """
  What a creature is told of the others that fight the same player: how many creatures fight each player
  (`fighters`), and the last ability of a kit cast at it (`kit_casts`).
  """
  @type pack :: %{
          fighters: %{non_neg_integer() => pos_integer()},
          kit_casts: CreatureAbilityRotation.kit_casts()
        }
  @alone %{fighters: %{}, kit_casts: %{}}

  # -- entering combat --------------------------------------------------------------

  @doc """
  A creature just entered combat (its AI state is already :combat): remember
  where (the leash point) and tell its viewers.
  """
  @spec entered_combat(map(), {float(), float(), float()}) :: map()
  def entered_combat(creature_state, position) do
    send_to_viewers(creature_state, %ServerUnitEnteredCombat{
      unit_id: guid(creature_state),
      in_combat: true
    })

    combat_stance(creature_state, true)
    pre_fight_look(creature_state, false)

    creature_state
    |> Map.put(:leash_position, position)
    |> Map.put(:progress_mark, position)
    |> Map.put(:announced_target, nil)
    # (a staged fighter's bout is over: leaving combat puts its weapons away)
    |> BezgelorWorld.Zone.Sparring.end_bout()
    |> Map.put(:profile, with_abilities(profile(creature_state), creature_state))
  end

  @doc "A script's `{:show_fight, who, fighting?}`: its viewers see it enter a fight, or leave one; its AI is not told."
  @spec show_fight(map(), boolean()) :: map()
  def show_fight(c, fighting?) do
    send_to_viewers(c, %ServerUnitEnteredCombat{unit_id: guid(c), in_combat: fighting?})
    combat_stance(c, fighting?)
    # The stance replaces a held work pose for later viewers too.
    Map.delete(c, :held_stand)
  end

  @doc """
  Does this creature fight on its own? Objects spawned as creatures (props,
  effects, a "creature" that is an avalanche) have no attack and never enter
  combat or aggro. Nor does a unit that stays still, nor a player's pet or
  companion, which fights through `pet_tick/5` (`still?/1`), nor one its script
  flags `never_fights` (`{:set_flags, ...}`), nor the unit a ground cast placed
  at its point (`Spell.FieldUnit`). A hit can still take health from a unit that
  is no combatant.
  """
  @spec combatant?(map()) :: boolean()
  def combatant?(%{script_flags: %{never_fights: true}}), do: false
  def combatant?(%{spawn_def: %{field_unit: owner}}) when owner != nil, do: false
  def combatant?(creature_state), do: not (still?(creature_state) or profile(creature_state).object?)

  # A unit on the designed passive list (Zone.SceneProps.passive?/1) or a corpse a quest uses
  # (Zone.SceneProps `:corpse`): it neither starts a fight nor gets up when hit. A scripted
  # unit is its script's business.
  defp still?(c) do
    # A pet or a companion fights through `pet_tick/5`, never as a creature of its own.
    match?(%{pet: %{}}, Map.get(c, :spawn_def)) or
      (not Map.has_key?(c, :script_flags) and not training_dummy?(c) and
         (match?(%{corpse: true}, Map.get(c, :spawn_def)) or
            SceneProps.passive?(get_in(c, [Access.key(:entity), Access.key(:creature_id)]))))
  end

  @doc """
  Is this unit a training dummy (its spawn says `training_dummy: true`: a home's Target Dummy and its
  Holo-Targets)? It takes hits and its attacker is in combat with it, but it never starts a fight, swings,
  casts, moves or turns. The threat timeout ends the fight like any other's, and the dummy is at full
  health again. It gives no loot and no experience (`Zone.Loot`). Designed
  (docs/design/designed-values.md, Combat: creatures).
  """
  @spec training_dummy?(map()) :: boolean()
  def training_dummy?(c), do: match?(%{spawn_def: %{training_dummy: true}}, c)

  @doc """
  The live player an idle creature aggroes on, or nil: the nearest player
  hostile to it within aggro range.

  A script's `aggressive` flag (an encounter's `"aggressive": true`) widens
  "hostile" to every player who sees the creature as fair game (the player's
  own view of its faction is not friendly, `Faction.client_disposition/3`): a
  creature whose own faction is at peace with everyone still opens fire. The
  New Player Experience's Sim-Turrets are Friendly To All (219) so that they
  can be fought, yet their Charging is cast at the player ("While the turret
  charges, use an interrupt ability on it!"). Designed: which units start the
  fight is not in the client's data.
  """
  @spec aggro_target(map(), players(), {float(), float(), float()}) :: non_neg_integer() | nil
  def aggro_target(creature_state, players, position),
    do: creature_state |> aggro_scan_target(players, position) |> elem(0)

  @doc """
  `aggro_target/3`, and the creature with what the scan learned of it kept (`with_aggro_scan/1`), for the idle
  tick to store. A creature that already has its facts makes the cheap exclusions (script passive flag, scene unit,
  still unit, no attack, holds its fire) before it looks at the players; one without works them out only when a
  player is close enough to be a candidate, as the scan always did, so a creature no player comes near costs
  nothing more than the look at the players.
  """
  @spec aggro_scan_target(map(), players(), {float(), float(), float()}) :: {non_neg_integer() | nil, map()}
  def aggro_scan_target(creature_state, players, position) do
    flags = Map.get(creature_state, :script_flags, %{})
    key = aggro_scan_key(creature_state)

    case Map.get(creature_state, :aggro_scan) do
      %{key: ^key} = facts ->
        if excluded?(creature_state, flags, facts),
          do: {nil, creature_state},
          else: {aggro_pick(creature_state, players, position, flags, facts), creature_state}

      _ ->
        case aggro_candidates(creature_state, players, position, flags) do
          [] ->
            {nil, creature_state}

          candidates ->
            facts = aggro_scan_facts(creature_state, key)
            creature_state = Map.put(creature_state, :aggro_scan, facts)

            if excluded?(creature_state, flags, facts),
              do: {nil, creature_state},
              else: {aggro_choose(creature_state, candidates, position, flags, facts), creature_state}
        end
    end
  end

  @doc """
  The player that a unit which does not fight itself would start a fight with if it did, or nil: the players'
  half of `aggro_target/3` (alive, not stealthed, past the loading screen, no AggroImmune aura, in sight, hostile,
  and near enough for the level difference), without the unit's own (an attack, no scene). For a script that acts
  on being noticed (`BezgelorWorld.Scripts.CreepingSpawner`).
  """
  @spec notice_target(map(), players(), {float(), float(), float()}) :: non_neg_integer() | nil
  def notice_target(creature_state, players, position),
    do: aggro_pick(creature_state, players, position, %{}, aggro_scan_facts(creature_state, nil))

  # A script's passive flag: it only fights back. It fights if it has an attack spell, or a script gives it
  # attacks or abilities.
  defp excluded?(creature_state, flags, facts) do
    attacks? =
      facts.attacks? or is_list(Map.get(creature_state, :auto_attack)) or Map.has_key?(creature_state, :script_flags)

    Map.get(flags, :passive, false) or facts.scene? or facts.still? or not attacks? or facts.holds_fire?
  end

  defp aggro_pick(creature_state, players, position, flags, facts) do
    case aggro_candidates(creature_state, players, position, flags) do
      [] -> nil
      candidates -> aggro_choose(creature_state, candidates, position, flags, facts)
    end
  end

  defp within_aggro_height?(creature_state, {_, y, _}, {_, py, _}) do
    case Map.get(Map.get(creature_state, :spawn_def) || %{}, :aggro_height) do
      h when is_number(h) -> abs(py - y) <= h
      _ -> true
    end
  end

  defp within_aggro_height?(_creature_state, _position, _player_position), do: true

  defp aggro_candidates(creature_state, players, position, flags) do
    # A script's own range keeps its meaning (plus both hit radii); the default is centre to centre.
    aggro_range = Map.get(flags, :aggro_range) || @notice_range

    for {guid, player} <- players,
        player.alive?,
        # Stealthed players aren't seen (designed; see Spell.AuraEffects Stealth).
        not Map.get(player, :stealthed?, false),
        # Still behind its loading screen (Zone.Arrival).
        not Map.get(player, :arriving?, false),
        # Nor are those an AggroImmune aura covers (Spell.AuraEffects): no new fight with them,
        # but one under way goes on (`live_players/3` keeps them), as the spells that mean to
        # end a fight say so with a ThreatModification row of their own.
        not Map.get(player, :aggro_immune?, false),
        d = distance(position, player.position),
        d <= max(aggro_range, @aggro_range) + player.hit_radius + 2.0,
        # A spawn's `aggro_height` (opt-in): no notice through a deck above or below (a ship's walkway over its bay,
        # where the server has no line of sight to ask).
        within_aggro_height?(creature_state, position, player.position),
        # Nor those a ReputationModify aura makes friendly or neutral with its faction
        # ("Settler Buff - Auroria Tract 1 - Canimid No Aggro", "q2164 - Friendly To Garr").
        # Asked after the range: it reads faction data.
        not at_peace_by_override?(creature_state, player),
        # Its client must be shown the creature (BezgelorWorld.Sight).
        Sight.in_view?(player, guid(creature_state), position),
        do: {d, guid, player}
  end

  defp aggro_choose(creature_state, candidates, position, flags, facts) do
    scripted_range = Map.get(flags, :aggro_range)
    aggro_range = scripted_range || @notice_range

    if candidates == [] do
      nil
    else
      unit = Unit.aggro_fields(creature_state, facts.hit_radius)

      # A corpse (Zone.SceneProps) never starts a fight.
      if Unit.attackable?(unit) and unit.alive? and not Map.get(unit, :corpse?, false) do
        candidates
        |> Enum.sort()
        |> Enum.find_value(fn {d, guid, player} ->
          factor = level_factor(unit.level, Map.get(player, :level))
          contact = unit.hit_radius + player.hit_radius

          reach =
            cond do
              scripted_range -> scripted_range * factor + contact
              factor > 0.0 -> max(aggro_range * factor, contact)
              true -> 0.0
            end

          # A flyer's height doesn't hide a player under it: its range is measured along the ground
          # (the 3-D prefilter above still bounds the height).
          measured = if facts.flyer?, do: ground_distance(position, player.position), else: d

          # A standing named in `Progress.ReputationOverrides` (the Coldburrow Skeech's, the Wilderrun Torine's)
          # keeps the unit from starting the fight.
          if measured <= reach and
               not ReputationOverrides.peaceful?(Map.get(player, :reputation), unit.faction) and
               (Faction.disposition(unit.faction, player.faction) == :hostile or
                  (Map.get(flags, :aggressive, false) and
                     Faction.client_disposition(player.faction, unit.faction, Map.get(player, :reputation) || %{}) != :friendly)) and
               Sight.clear?(Map.get(player, :world_id), position, player.position),
             do: guid
        end)
      end
    end
  end

  # The player's ReputationModify overrides name the creature's faction (or an ancestor) and leave
  # its view of it not hostile: the creature does not start a fight with it. Designed: the client
  # shows the creature as the override makes it; what the creature does is not in its data.
  defp at_peace_by_override?(creature_state, player) do
    case Map.get(player, :reputation_overrides) || %{} do
      overrides when map_size(overrides) == 0 ->
        false

      overrides ->
        # The faction its unit would have (`Unit.from_creature/1`), without building the unit.
        {creature, _} = ServerEntityCreate.creature_factions(creature_state)
        own = player.faction

        Faction.client_level(own, creature, overrides) != Faction.client_level(own, creature, %{}) and
          Faction.client_disposition(own, creature, overrides) != :hostile
    end
  end

  @doc """
  The creature with what the aggro scan learns of it kept (`:aggro_scan`): whether it has an attack of its
  own (`profile/1`), is a quest scene's unit (`scene_creature?/1`), stays still (`still?/1`) or holds its fire
  (`holds_fire?/1`), and its hit radius. These depend only on the creature's Creature2 row, appearance,
  factions, spawn, script and pet attack, which stand in the fact's key: when one of them changes, the next
  scan works the facts out again, so a decision never rests on a stale fact. `aggro_target/3` gives the same
  answer with or without them; with them, a creature near a player no longer looks its attack, quests and
  properties up again every second (zone 51/1, 2026-12-07).
  """
  @spec with_aggro_scan(map()) :: map()
  def with_aggro_scan(creature_state) do
    key = aggro_scan_key(creature_state)

    case Map.get(creature_state, :aggro_scan) do
      %{key: ^key} -> creature_state
      _ -> Map.put(creature_state, :aggro_scan, aggro_scan_facts(creature_state, key))
    end
  end

  # Everything the kept facts are worked out from. A combat profile kept since the creature's first fight
  # (`entered_combat/2`) is part of it, as `profile/1` reads it.
  defp aggro_scan_key(%{entity: entity} = c) do
    {entity.creature_id, Map.get(entity, :display_info), entity.faction, Map.get(c, :spawn_def),
     Map.get(c, :pet_attack), Map.has_key?(c, :script_flags), Map.get(c, :profile)}
  end

  defp aggro_scan_facts(c, key) do
    %{
      key: key,
      attacks?: profile(c).spell4_id != nil,
      scene?: scene_creature?(c),
      still?: still?(c),
      holds_fire?: holds_fire?(c),
      flyer?: flyer?(c),
      hit_radius: Unit.hit_radius(c.entity.creature_id)
    }
  end

  @doc """
  Is this creature part of a quest scene? Creature2 `prerequisiteIdVisibility`
  names a prerequisite (usually a quest's state) the client checks to show or
  hide the creature: it belongs to a scene that only some players see (a
  captive, a wounded trooper, or a Stormwing Striker beside the XAS Researcher
  in Skywatch, visible while "Skywatch Must Hold" is not taken). The server
  doesn't run those scenes, and a standing scene creature that attacks every
  passer-by is not what the captures show, so it does not start fights; it still
  fights back, and a quest can still ask for it to be killed. Designed
  (docs/design/designed-values.md, Combat: creatures). A scripted unit (one with
  script flags) is its script's business and keeps the plain rules.
  """
  @spec scene_creature?(map()) :: boolean()
  def scene_creature?(creature_state) do
    with false <- Map.has_key?(creature_state, :script_flags),
         id when is_integer(id) <- get_in(creature_state, [:entity, Access.key(:creature_id)]),
         {:ok, %{prerequisiteIdVisibility: visibility}} when is_integer(visibility) <- Store.get_creature_full(id) do
      visibility != 0
    else
      _ -> false
    end
  end

  @doc """
  Does this creature hold its fire until it is hit? Three kinds of unit, two of them units that stand where players
  gather and that the captures do not show attacking them (designed, docs/design/designed-values.md,
  Combat: creatures; reports 609 and 628). Each still fights back, and a quest can still ask for it.

    * A designed stand-in for a kill target (`DesignedSpawns`, an entry of role "kill" placed by a
      guess because its objective has no marker: beside the quest giver, or in place of a ship the
      world data lacks). Captain Thokov (13147) stood in the Tremor Ridge settlement in place of the
      Skull's Eye, where "Finish Him!" (3770) sends the player, and attacked everyone passing.
    * A service NPC (`Faction.service_npc?/1`: it gives or receives quests, or sells). No quest NPC
      is hostile to both factions; the ones hostile to one are the other side's own (factions 170
      and 171) where both sides share a place: Krag Studrok (24654, Exile) and Huntress Kezzia
      (25026, Dominion) stand 5 m apart in Whitevale, and each attacked the other faction on sight.
    * A unit of one side at which the client lets nobody aim a cast (`out_of_reach?/1`): the Exile Captives of
      "Due Process" (5386, GitHub #4525) attacked the Dominion player who came to fit their shock collars, and the
      player could not hit back.

  A scripted unit (one with script flags) is its script's business and keeps the plain rules.
  """
  @spec holds_fire?(map()) :: boolean()
  def holds_fire?(creature_state) do
    spawn_def = Map.get(creature_state, :spawn_def) || %{}

    not Map.has_key?(creature_state, :script_flags) and
      (spawn_def[:stand_in] == true or
         Faction.service_npc?(%{
           vendor?: spawn_def[:vendor] == true,
           creature_id: get_in(creature_state, [:entity, Access.key(:creature_id)])
         }) or out_of_reach?(creature_state))
  end

  # The two player factions (Exile, Dominion).
  @player_factions [167, 166]
  # Creature2 `flags` bit 0: the client refuses every cast at the unit whose target group does not hold it
  # (Spell4CastResult 89, `BezgelorData.UnitFlags`).
  @no_cast_target 1

  # A unit of one side with that flag is a citizen, a vendor, or a captive, nobody the other side fights. One of any
  # other faction keeps the plain rules (many are hazards), and so does a guard (issue 1015).
  defp out_of_reach?(%{entity: %{creature_id: id, faction: _}} = creature_state) when is_integer(id) do
    with {flags, _ui_flags} <- BezgelorData.UnitFlags.shown(id),
         true <- Bitwise.band(flags, @no_cast_target) != 0,
         {faction, _} when is_integer(faction) <- ServerEntityCreate.creature_factions(creature_state) do
      one_side?(faction) and not guard_of_one_side?(creature_state, faction)
    else
      _ -> false
    end
  end

  defp out_of_reach?(_creature_state), do: false

  defp one_side?(faction),
    do: Enum.count(@player_factions, &(Faction.disposition(faction, &1) == :friendly)) == 1

  @doc """
  How much of its aggro range a creature of `creature_level` uses against a
  player of `player_level`: all of it against equal or higher players; less
  for each level the player is above it (80%, 60%, 40%); none once it is
  trivial to the player (4+ levels below, the client's grey con, "No XP").
  Retail: "Creatures will now aggro less often if you are of a much higher
  level than the creature" (Closed Beta 3); "you can run through lvl 10 mobs
  on your level 50 and they will not aggro" (player, 2017). The steps are
  designed (docs/research/2026-10-11-combat-audit.md).
  """
  @spec level_factor(integer() | nil, integer() | nil) :: float()
  def level_factor(creature_level, player_level)
      when is_integer(creature_level) and is_integer(player_level) do
    case player_level - creature_level do
      gap when gap >= 4 -> 0.0
      gap when gap > 0 -> 1.0 - 0.2 * gap
      _ -> 1.0
    end
  end

  def level_factor(_creature_level, _player_level), do: 1.0

  # -- the combat tick --------------------------------------------------------------

  # CCState values that stop a creature acting (Stun, Sleep, Polymorph, Fear,
  # Hold, Knockdown, Vulnerability (a Moment of Opportunity: "the NPC is dazed
  # and doesn't cast"), Disable, Subdue), that stop it moving (Root) and that
  # stop it attacking (Disarm, Silence).
  @cc_incapacitate [0, 1, 5, 6, 7, 8, 9, 12, 24]
  @cc_root [2]
  @cc_no_attack [3, 4]

  @doc """
  Is the creature under crowd control that stops it acting (Stun, Sleep,
  Polymorph, Fear, Hold, Knockdown, Vulnerability, Disable, Subdue)? A
  script's timed casts wait for it to end (`Script.Encounter`).
  """
  @spec incapacitated?(map(), integer()) :: boolean()
  def incapacitated?(c, now), do: under?(cc_states(c, now), @cc_incapacitate)

  @doc "Is the creature under crowd control that stops it moving, but not acting (Root)?"
  @spec rooted?(map(), integer()) :: boolean()
  def rooted?(c, now), do: under?(cc_states(c, now), @cc_root)

  @doc "The crowd-control states a creature is under now."
  @spec cc_states(map(), integer()) :: MapSet.t(non_neg_integer())
  def cc_states(c, now) do
    for {_id, %{cc_state: cc} = aura} <- Map.get(c, :auras, %{}),
        cc != nil and not BezgelorWorld.Spell.Auras.expired?(aura, now),
        into: MapSet.new(),
        do: cc
  end

  # CCState Taunt: the creature attacks the taunter (the aura's caster) while
  # it lasts, whatever the threat list says (designed: the client's CCState
  # enum names Taunt; NexusForever has no taunt).
  @cc_taunt 13

  defp taunter(c, live, now) do
    Map.get(c, :auras, %{})
    |> Map.values()
    |> Enum.filter(&(&1[:cc_state] == @cc_taunt and not BezgelorWorld.Spell.Auras.expired?(&1, now)))
    |> Enum.max_by(&(&1[:applied_at] || 0), fn -> nil end)
    |> case do
      %{caster_guid: guid} -> if MapSet.member?(live, guid), do: guid
      nil -> nil
    end
  end

  defp under?(states, list), do: Enum.any?(list, &MapSet.member?(states, &1))

  @doc """
  Crowd control landed (or a knockback moved it): a moving creature stops where it is. One that
  the crowd control incapacitates (`incapacitated?/2`, with its auras as they now are) also stops
  turning: it was told to face its target (SetRotationFaceUnit), and the client keeps turning it
  to that unit by itself until a SetRotation ends it, so a stunned creature went on turning to
  the player who walked round it (player report, Discord, the Northern Wilds yetis). It is sent
  one SetRotation at the heading it had, toward where its target last stood, and faces its
  target again on its first tick after the state ends (`resume_facing/2`). Designed
  (docs/design/designed-values.md, Combat: creatures). A root stops it moving, not turning.
  """
  @spec held(map(), integer()) :: map()
  def held(c, now) do
    position = current_position(c, now)
    c = if Map.get(c, :move), do: facing_its_way(c, now), else: c

    {c, stop} =
      case Map.get(c, :move) do
        nil ->
          {c, []}

        _ ->
          {c |> Map.put(:move, nil) |> then(&%{&1 | entity: %{&1.entity | position: position}}),
           CreatureMovement.stop_commands(position, ServerEntityCreate.walk_mode(c, [position]))}
      end

    {c, turn} = hold_heading(c, position, now)
    send_commands(c, stop ++ turn)
    c
  end

  # A unit whose script says how it turns is left to it: `turns_while_held` (keeps turning to its target under a
  # crowd control, PR 883) or `fixed_facing` (never turns at all, PR 864; `unturned/2` drops its turn commands, and
  # the server's own rotation must not move either, since its casts aim from it).
  defp keeps_turning?(c), do: match?(%{turns_while_held: true}, Map.get(c, :script_flags)) or fixed_facing?(c)

  # Incapacitated while facing a target: hold the heading (`:cc_facing`). A creature already
  # holding a cast's facing keeps it (it was sent a SetRotation for it); `release_facing/3` lets
  # that one go.
  defp hold_heading(c, position, now) do
    cond do
      Map.has_key?(c, :cc_facing) or Map.get(c, :announced_target) == nil or keeps_turning?(c) or
          not incapacitated?(c, now) ->
        {c, []}

      Map.has_key?(c, :facing_held) ->
        {Map.put(c, :cc_facing, c.facing_held), []}

      true ->
        yaw = heading(c, position)

        {c |> put_in([:entity, Access.key(:rotation)], {yaw, 0.0, 0.0}) |> Map.put(:cc_facing, yaw),
         CreatureMovement.face_commands({yaw, 0.0, 0.0}, false)}
    end
  end

  @doc """
  The rotation a creature has as it dies at `position`: the one it last had alive, as its client drew it. A held
  facing (a cast's, a crowd control's) is that rotation; a creature that faced its target (SetRotationFaceUnit, the
  client turning it) faced where the target last stood; otherwise the rotation it was last given. Pitch and roll
  are kept.
  """
  @spec death_rotation(map(), {number(), number(), number()}) :: {float(), number(), number()}
  def death_rotation(c, position) do
    {_, pitch, roll} =
      case get_in(c, [:entity, Access.key(:rotation)]) do
        {_, _, _} = rotation -> rotation
        _ -> {0.0, 0.0, 0.0}
      end

    yaw =
      case {Map.get(c, :facing_held), Map.get(c, :cc_facing)} do
        {yaw, _} when is_number(yaw) -> yaw / 1
        {_, yaw} when is_number(yaw) -> yaw / 1
        _ -> if fixed_facing?(c), do: own_yaw(c), else: heading(c, position)
      end

    {yaw, pitch, roll}
  end

  defp own_yaw(c) do
    case get_in(c, [:entity, Access.key(:rotation)]) do
      {yaw, _, _} when is_number(yaw) -> yaw / 1
      _ -> 0.0
    end
  end

  # The way the client has been turning the creature: toward where its target last stood
  # (`track_target/4`), else the rotation it was last given.
  defp heading(c, position) do
    target = Map.get(c, :announced_target)

    case {Map.get(c, :target_seen), get_in(c, [:entity, Access.key(:rotation)])} do
      {{^target, {_, _, _} = at, _, _}, _} -> BezgelorCore.Telegraph.angle_to(position, at)
      {_, {yaw, _, _}} when is_number(yaw) -> yaw / 1
      _ -> 0.0
    end
  end

  @doc """
  `c` with the rotation its clients draw it with on its way at `now` (a wander, a patrol, a walk of a script), for one
  that is stopped or dies there. A creature on a path carries the rotation of the path's end (`Zone.Creatures`,
  `path_end/2`). One that stands, or was told to face a unit, stays as it is.
  """
  @spec facing_its_way(map(), integer()) :: map()
  def facing_its_way(c, now) do
    with nil <- Map.get(c, :announced_target),
         false <- keeps_turning?(c) or posed?(c, now),
         {x, _, z} <- current_position(c, now),
         {tx, _, tz} when abs(tx - x) > 0.001 or abs(tz - z) > 0.001 <-
           current_position(c, now + @a_step_ms) do
      yaw = :math.atan2(-(tx - x), -(tz - z))

      update_in(c, [:entity, Access.key(:rotation)], fn
        {_, pitch, roll} -> {yaw, pitch, roll}
        _ -> {yaw, 0.0, 0.0}
      end)
    else
      _ -> c
    end
  end

  # The first tick after an incapacitating crowd control: face the target again (unless a cast's
  # held facing is still to be let go, or it has a new target, which `retarget/3` faces).
  defp resume_facing(c, target_guid) do
    if Map.has_key?(c, :cc_facing) do
      c = Map.delete(c, :cc_facing)

      if Map.get(c, :announced_target) == target_guid and not Map.has_key?(c, :facing_held),
        do: send_commands(c, turn_commands(c, target_guid))

      c
    else
      c
    end
  end

  @doc "One combat or evade tick. Returns the new state and the casts to run."
  @spec tick(map(), players(), integer(), pack()) :: {map(), [cast()]}
  def tick(c, players, now, pack \\ @alone)

  def tick(%{ai: %{state: :combat}} = c, players, now, pack) do
    {c, casts} =
      if under?(cc_states(c, now), @cc_incapacitate),
        do: c |> stop_held(now) |> freeze_facing(players, now) |> held_tick(players, now),
        else: fight(c, players, now, pack)

    {c |> sync_threat_list(players) |> sync_hostility(), casts}
  end

  def tick(%{ai: %{state: :evade}} = c, players, now, _pack),
    do: {c |> evade(now) |> sync_threat_list(players) |> sync_hostility(), []}
  def tick(c, _players, _now, _pack), do: {c, []}

  @doc "The player this creature cast an ability of a kit at in its tick at `now`, or nil."
  @spec kit_cast_at(map(), integer()) :: non_neg_integer() | nil
  def kit_cast_at(%{ability_last_at: now, profile: %{kit: _}, announced_target: target}, now), do: target
  def kit_cast_at(_c, _now), do: nil

  # -- the threat list ----------------------------------------------------------------

  # ServerEntityThreatListUpdate goes only to the players whose target is the creature: the
  # client keeps the list for the player's current target and drops it for any other unit
  # (docs/design/designed-values.md, Combat: creatures).

  @doc """
  A player with `connection` selected creature `c`: send it the creature's current threat list,
  if there is one (a creature that is fighting).
  """
  @spec show_threat_list(map(), pid()) :: :ok
  def show_threat_list(%{ai: %{state: :combat}} = c, connection) do
    case top_threat(c) do
      [] -> :ok
      top -> send_to(connection, threat_list(guid(c), top))
    end
  end

  def show_threat_list(_c, _connection), do: :ok

  @doc """
  Creature `unit_id` left its fight without another tick (it died or gave up): send an empty threat list to
  the players of `players` who target it.
  """
  @spec clear_threat_list(non_neg_integer(), players()) :: :ok
  def clear_threat_list(unit_id, players), do: send_to_targeting(players, threat_list(unit_id, []))

  # After a combat or evade tick: the list again when it, or the unit the creature targets (the
  # client puts that unit first), differs from the last one; empty once it is out of the fight.
  defp sync_threat_list(c, players) do
    top = top_threat(c)
    sent = {c.ai.target_guid, top}

    if Map.get(c, :threat_sent) == sent do
      c
    else
      send_to_targeting(players, threat_list(guid(c), top))
      Map.put(c, :threat_sent, sent)
    end
  end

  # The client shows a creature as hostile to a player while the creature's own threat map holds
  # that player with a non-zero value (`Unit::GetDispositionTo`, WildStar64.exe 0x14045a950), and
  # only ServerEntityTargetUnit and ServerEntityThreatUpdate write that map (0x14045bdc0; 0
  # erases). So a neutral creature that fights back looks hostile only to the players it was told
  # to hold threat against. After each combat or evade tick the map follows the threat list's
  # members: each player who joined it gets a 0x090A with its threat, each who left it (all of them
  # at an evade) one with 0. The values themselves are not kept current: the client only asks
  # whether there is one (designed, docs/design/designed-values.md, Combat: creatures).
  defp sync_hostility(c) do
    shown = Map.get(c, :threat_shown) || MapSet.new()
    table = c.ai.threat_table
    members = table |> Map.keys() |> MapSet.new()

    Enum.each(MapSet.difference(members, shown), &send_threat(c, &1, shown_threat(table, &1)))
    Enum.each(MapSet.difference(shown, members), &send_threat(c, &1, 0))

    Map.put(c, :threat_shown, members)
  end

  @doc """
  What a player whose client is given creature `c` back (out of the Void, GitHub #1039) has to be told after its
  create, `[{opcode, data}]`: of a creature that is fighting that it is, whom it targets and holds threat against,
  and whom it faces (`turn_commands/2`). The others were told of each as it happened, and
  `retarget/3` is silent while the target stays.
  """
  @spec catch_up(map(), integer()) :: [{atom(), binary()}]
  def catch_up(%{ai: %{state: :combat}} = c, now), do: fight_packets(c) ++ facing(c, now)
  def catch_up(_c, _now), do: []

  @doc """
  What that player is told of `c` once they have every unit that comes back with it, and those units' lasting effects
  (`Spell.AuraPackets.running/3`): its control states, and the casts under way (`starts`,
  `Spell.Caster.running_starts/1`).
  """
  @spec catch_up_after(map(), [binary()], integer()) :: [{atom(), binary()}]
  def catch_up_after(%{ai: %{state: :dead}}, _starts, _now), do: []

  def catch_up_after(c, starts, now) do
    AuraPackets.control_states(guid(c), Map.get(c, :auras) || %{}, now) ++
      for data <- starts, do: {ServerSpellStart.opcode(), data}
  end

  defp fight_packets(c) do
    table = c.ai.threat_table
    target = Map.get(c, :announced_target)

    targeting =
      if target,
        do: [
          %ServerEntityTargetUnit{
            unit_id: guid(c),
            new_target_id: target,
            threat_level: shown_threat(table, target)
          }
        ],
        else: []

    threat =
      for member <- Map.get(c, :threat_shown) || [], member != target do
        %ServerEntityThreatUpdate{
          unit_id: guid(c),
          target_id: member,
          threat_level: shown_threat(table, member)
        }
      end

    for packet <-
          [%ServerUnitEnteredCombat{unit_id: guid(c), in_combat: true} | stance(c, true)] ++
            targeting ++ threat,
        do: {packet.__struct__.opcode(), encode(packet)}
  end

  # Its turn to its target when it stands. (One on its way is sent the rest of it with its create,
  # `BezgelorProtocol.CreatureView`.)
  defp facing(c, now) do
    on_its_way? = match?(%{move: %{arrives_at: arrives}} when arrives > now, c)
    target = Map.get(c, :announced_target)

    case if(target && not on_its_way?, do: unturned(c, turn_commands(c, target)), else: []) do
      [] -> []
      commands -> [{:server_entity_command, CreatureMovement.encode(guid(c), commands)}]
    end
  end

  @doc """
  Creature `c` died or gave up: its viewers' clients forget every player it held threat against (a 0x090A
  with 0 for each, NexusForever `ThreatManager.ClearThreatList` on death), so this threat no longer
  makes it hostile to them, while it leaves or when it comes back to life (a respawn reuses the client's unit).
  """
  @spec clear_hostility(map()) :: map()
  def clear_hostility(c) do
    Enum.each(Map.get(c, :threat_shown) || MapSet.new(), &send_threat(c, &1, 0))
    Map.delete(c, :threat_shown)
  end

  # A threat value for the client: never 0 for a unit on the list (0 erases its entry), and within
  # the message's 32 bits.
  defp shown_threat(table, guid), do: table |> Map.get(guid, 0) |> trunc() |> max(1) |> min(0xFFFFFFFF)

  defp send_threat(c, target_guid, threat),
    do: send_to_viewers(c, %ServerEntityThreatUpdate{unit_id: guid(c), target_id: target_guid, threat_level: threat})

  defp top_threat(c) do
    c.ai.threat_table
    |> Enum.sort_by(fn {guid, threat} -> {-threat, guid} end)
    |> Enum.take(ServerEntityThreatListUpdate.places())
  end

  defp threat_list(unit_id, entries), do: %ServerEntityThreatListUpdate{unit_id: unit_id, entries: entries}

  defp send_to_targeting(players, %{unit_id: unit} = packet) do
    Enum.each(players, fn
      {_player, %{target: ^unit, connection: connection}} -> send_to(connection, packet)
      _ -> :ok
    end)
  end

  # Threat timeout (designed, docs/design/designed-values.md, Combat: creatures). Retail creatures
  # also gave up a fight that went nowhere: the client's UnitEvaded event names the reasons Timeout
  # (2) and FailedToPath (5) beside the stealth timeout, with the "Evade" floater. Here a creature
  # forgets a player it has exchanged nothing with for this long, unless it is getting somewhere:
  # no swing or cast of its own at them, no damage, heal threat or threat from them, and, for its
  # target, no running after them (`progress/4`). With no one left it evades. Without it a
  # creature that could not reach its target (a player on a ledge above it, a creature with no
  # attack, one held where it stood) kept the player in combat, with no out-of-combat
  # regeneration, for as long as the player stayed within the 200 m view range, and so did a
  # player who once tagged a creature that went on fighting someone else (bot rests of 90 s that
  # gained nothing, levelling lanes of 2026-10-24). A creature chasing its target is not stuck:
  # it keeps the target until the leash ends the chase, as retail creatures did; with the
  # exchanges alone, a player who ran from a creature that had not yet swung shook it off after
  # 10 s.
  @threat_timeout_ms 10_000
  # A creature that has run this far (m) toward its target since the last time it did is making
  # progress: an exchange with the target for the threat timeout (designed).
  @progress_step 1.0

  @doc "How long a creature keeps a player it exchanges nothing with on its threat list (ms)."
  @spec threat_timeout_ms() :: pos_integer()
  def threat_timeout_ms, do: @threat_timeout_ms

  @doc """
  Note an exchange between creature `c` and the player `guid` at `now` (a hit, threat, a swing
  or cast at them): it keeps `guid` on the creature's threat list for another
  `threat_timeout_ms/0` (`:threat_seen`, guid => last exchange).
  """
  @spec touch(map(), non_neg_integer() | nil, integer()) :: map()
  def touch(c, nil, _now), do: c
  def touch(c, guid, now), do: Map.update(c, :threat_seen, %{guid => now}, &Map.put(&1, guid, now))

  @doc """
  Note that `guid` hit creature `c` at `now` (`:hit_at`, guid => last hit). A stationary creature
  does not give up a player who has hit it within `threat_timeout_ms/0`, however far away
  (`in_cast_range/6`): it is being fought, not fighting.
  """
  @spec hit(map(), non_neg_integer() | nil, integer()) :: map()
  def hit(c, nil, _now), do: c
  def hit(c, guid, now), do: Map.update(c, :hit_at, %{guid => now}, &Map.put(&1, guid, now))

  @doc """
  Note that `guid` healed or shielded somebody else whom creature `c` fights (`:helped`, a `MapSet` of guids):
  it took part in the kill, though it is not a combat participant (`HealThreat`).
  """
  @spec helped(map(), non_neg_integer() | nil) :: map()
  def helped(c, nil), do: c

  def helped(c, guid),
    do: Map.update(c, :helped, MapSet.new([guid]), &MapSet.put(&1, guid))

  @doc """
  Note that `guid` fought a creature that creature `c` called into its fight (`:fought_adds`, a `MapSet` of guids):
  for a world boss's reward and a dungeon boss's own item it took part in the kill. For everything else
  (`took_part?/2`) it did not.
  """
  @spec fought_adds(map(), non_neg_integer()) :: map()
  def fought_adds(c, guid),
    do: Map.update(c, :fought_adds, MapSet.new([guid]), &MapSet.put(&1, guid))

  @doc """
  Note that `guid`'s Taunt landed on creature `c` in this fight (`:taunted_by`, a `MapSet` of guids): a part in the kill
  for a dungeon boss's own item (`shared_fight?/2`), and for nothing else.
  """
  @spec taunted(map(), non_neg_integer()) :: map()
  def taunted(c, guid),
    do: Map.update(c, :taunted_by, MapSet.new([guid]), &MapSet.put(&1, guid))

  @doc """
  Did `guid` do anything in the fight with creature `c`: a blow at it or at what it called, a heal or a shield for
  somebody it fought, or a Taunt? Having its attention is nothing done.
  """
  @spec shared_fight?(map() | nil, non_neg_integer()) :: boolean()
  def shared_fight?(nil, _guid), do: false

  def shared_fight?(c, guid),
    do: took_part_with_adds?(c, guid) or MapSet.member?(Map.get(c, :taunted_by, MapSet.new()), guid)

  @doc "Did `guid` take part in fighting creature `c` or those it called (`fought_adds/2`)?"
  @spec took_part_with_adds?(map() | nil, non_neg_integer() | nil) :: boolean()
  def took_part_with_adds?(nil, _guid), do: false

  def took_part_with_adds?(c, guid),
    do: took_part?(c, guid) or MapSet.member?(Map.get(c, :fought_adds, MapSet.new()), guid)

  @doc "Did `guid` take part in fighting creature `c`: it hit `c`, or healed or shielded somebody `c` fights?"
  @spec took_part?(map() | nil, non_neg_integer() | nil) :: boolean()
  def took_part?(nil, _guid), do: false

  def took_part?(c, guid),
    do:
      is_map_key(Map.get(c, :hit_at, %{}), guid) or
        MapSet.member?(Map.get(c, :helped, MapSet.new()), guid)

  # Progress toward the target: once the creature stands `@progress_step` or more from where it
  # last made progress (`:progress_mark`, set on entering combat), and got there moving toward its
  # target, that counts as an exchange with the target; the mark moves to where it is. A creature
  # running after a fleeing player, round a kiting one, or into reach, keeps its target; one that
  # stands on the spot (below a player on a ledge, rooted, tethered, out of line of sight at its
  # closest, with no attack beside its target, held) does not, and its clock runs from the last
  # progress. Only its target: players who tagged it while it chases someone else still drop off.
  defp progress(c, position, players, now) do
    case Map.get(c, :progress_mark) do
      nil ->
        Map.put(c, :progress_mark, position)

      mark ->
        if distance(position, mark) >= @progress_step do
          target = c.ai.target_guid
          c = Map.put(c, :progress_mark, position)

          case Map.get(players, target) do
            %{position: at} -> if toward?(mark, position, at), do: touch(c, target, now), else: c
            _ -> c
          end
        else
          c
        end
    end
  end

  # Did a move from `from` to `to` go toward `at` (any part of it)?
  defp toward?({fx, fy, fz}, {tx, ty, tz}, {ax, ay, az}),
    do: (tx - fx) * (ax - fx) + (ty - fy) * (ay - fy) + (tz - fz) * (az - fz) > 0

  # Crowd-controlled (stunned, asleep, held): it doesn't act, but its threat list is kept as in a
  # fight: players gone, dead or out of view drop off, and with no one left it evades. A timed
  # crowd control stops the threat clock (a Moment of Opportunity's 15 s Disable is the players'
  # window, not a fight that went nowhere); under one that never ends (no expiry) the threat
  # timeout runs. Before, a creature under crowd control kept every player it ever had on its
  # list, even through their death (a dead player dropped off only in `fight/3`), so a permanent
  # one kept them in combat for good.
  defp held_tick(c, players, now) do
    position = current_position(c, now)
    live = live_players(c, players, position)
    threat = Map.filter(c.ai.threat_table, fn {guid, _} -> MapSet.member?(live, guid) end)

    c =
      if timeless?(c) or not held_for_good?(c, now),
        do: threat |> Map.keys() |> Enum.reduce(put_in(c.ai.threat_table, threat), &touch(&2, &1, now)),
        else: fresh_threat(c, threat, [], now)

    if c.ai.threat_table == %{},
      do: {start_evade(c, position, now), [cancel_casts(c)]},
      else: {c, []}
  end

  # A creature that cannot act does not move: a move under way when the crowd control landed stops where it has got to.
  # Without this the client went on walking it (Wrathbone, 2026-12-10: his Ground and Pound interrupted, he began to
  # chase in the moment before his Moment of Opportunity held him, and walked in place through it). A script's motion
  # (`script_pose/4`: a leap, a knockback) is left to end.
  # Its own spell's move (`carried/4`: a charge) stops with it.
  defp stop_held(c, now) do
    if Map.get(c, :move) && (not posed?(c, now) or match?(%{carried: true}, c.move)),
      do: hold(c, current_position(c, now)),
      else: c
  end

  # A creature that cannot act does not turn (designed: one rule for every incapacitating crowd control, a Moment of
  # Opportunity among them). Its viewers' clients keep turning it to the unit it was told to face
  # (SetRotationFaceUnit), so a stunned creature followed a player walking round it. On its first tick under such a
  # crowd control it is sent the facing it has now (a SetRotation ends the client's turning): the facing of a cast
  # it held, else toward the unit it was told to face, else its own. It faces its target again on its first tick free
  # (`resume_facing/2`). A unit whose script says `turns_while_held` is left alone.
  defp freeze_facing(c, players, now) do
    cond do
      Map.has_key?(c, :cc_facing) ->
        c

      keeps_turning?(c) ->
        c

      true ->
        yaw = held_yaw(c, players, now)
        send_commands(c, CreatureMovement.face_commands({yaw, 0.0, 0.0}, false))
        c |> put_in([:entity, Access.key(:rotation)], {yaw, 0.0, 0.0}) |> Map.put(:cc_facing, yaw)
    end
  end

  # The heading its viewers' clients show: a held cast's facing, else toward the unit it was told to face, where that
  # one stands now, else the rotation it was last given. Not toward the target of a fight that began with the crowd
  # control: it had not turned to that one yet, and a creature stunned from behind flipped round at that moment
  # (GitHub #1502). It turns when it is free (`retarget/3`).
  defp held_yaw(c, players, now) do
    {x, _, z} = position = current_position(c, now)

    case {Map.get(c, :facing_held), Map.get(players, Map.get(c, :announced_target))} do
      {yaw, _} when is_number(yaw) -> yaw / 1
      {_, %{position: {tx, _, tz}}} when abs(tx - x) > 0.001 or abs(tz - z) > 0.001 -> :math.atan2(-(tx - x), -(tz - z))
      _ -> heading(c, position)
    end
  end

  # Under an incapacitating crowd control with no expiry.
  defp held_for_good?(c, now) do
    Enum.any?(Map.get(c, :auras, %{}), fn {_, a} ->
      a[:cc_state] in @cc_incapacitate and a[:expires_at] == nil and not BezgelorWorld.Spell.Auras.expired?(a, now)
    end)
  end

  # A scripted unit (an encounter, a scripted turret or add) has no threat timeout: its script runs
  # the fight, interludes included (a boss gone for a 14 s phase change, invulnerable), and resets it.
  defp timeless?(c), do: Map.has_key?(c, :script_flags)

  # The players a creature can fight: alive, and shown it. Stealth does not
  # take a player out of a fight under way (GitHub #2509): the Stalker's Nano Skin is used in a
  # fight, and every stance reads "Exiting Stealth in combat grants ...", so a stealthed Stalker is
  # still in it. The innate's own text (760695, 760696) reads "No cooldown while out of combat",
  # which is what 63366's reset on leaving combat is for. Stealth keeps a player out of a fight
  # starting only (`aggro_candidates/4`). A spell that means to shed a fight says so: Tactical
  # Retreat and "Clear Aggro" drop threat with a ThreatModification row, "Gadget - Vanish" 52608
  # drops combat, and Void Slip's plane change drops the threat as it lands (`Spell.AuraEffects`).
  # (A script that hides a creature it keeps in the fight sets its `vanished` flag: Drokk gone through his gate in
  # the Ruins of Kel Voreth. Its players stay live while they no longer see it.)
  defp live_players(c, players, position) do
    vanished? = Map.get(Map.get(c, :script_flags, %{}), :vanished, false) == true
    planes = Planes.own(c)

    for {guid, %{alive?: true} = p} <- players,
        # (nor one in the Void, unless the creature is there too)
        Planes.sees?(planes, Map.get(p, :planes) || Planes.world()),
        # (a unit that is there for one player alone fights nobody else, however they came on its list; a pet, in the same
        # map, goes by its owner)
        vanished? or
          (Sight.in_view?(p, guid(c), position) and
             BezgelorProtocol.CreatureView.shown_to?(c, Map.get(p, :owner, guid))),
        into: MapSet.new(),
        do: guid
  end

  # Keep the threat entries with an exchange within the threat timeout (and those in `keep`, a
  # taunter or a scripted fixate); an entry with no exchange noted yet (threat put on the list
  # by other means) starts its clock now.
  defp fresh_threat(c, threat, keep, now) do
    seen = Map.get(c, :threat_seen, %{})
    seen = Map.new(threat, fn {guid, _} -> {guid, Map.get(seen, guid, now)} end)

    threat =
      Map.filter(threat, fn {guid, _} -> guid in keep or now - Map.fetch!(seen, guid) <= @threat_timeout_ms end)

    c
    |> put_in([Access.key(:ai), Access.key(:threat_table)], threat)
    |> Map.put(:threat_seen, Map.take(seen, Map.keys(threat)))
  end

  defp fight(c, players, now, pack) do
    position = current_position(c, now)
    # A player whose client is no longer shown the creature drops off (BezgelorWorld.Sight): out of
    # view range, or kept from them; so does one in a plane it does not see. A stealthed player does
    # not: the creature goes on fighting them and swings at them, and the hit breaks their stealth
    # unless its row holds through damage (Spell.AuraEffects, Stealth).
    # Tactical Retreat, "Clear Aggro" and "Gadget - Vanish" drop threat or combat of their own.
    live = live_players(c, players, position)

    flags = Map.get(c, :script_flags, %{})
    # An AI turret (EntityType 13) is fixed where it stands (designed).
    flags = if get_in(c, [Access.key(:spawn_def, %{}), :entity_type]) == 13, do: Map.put(flags, :stationary, true), else: flags
    # So is an ore wurm (Zone.OreWurms): it fights from the hole it came up from (a community tester).
    flags = if Map.has_key?(Map.get(c, :spawn_def) || %{}, :ore_wurm), do: Map.put(flags, :stationary, true), else: flags

    threat = Map.filter(c.ai.threat_table, fn {guid, _} -> MapSet.member?(live, guid) end)
    # A creature that never moves gives up a target beyond what it can cast at.
    threat = if Map.get(flags, :stationary, false), do: in_cast_range(threat, players, position, c, flags, now), else: threat
    # And every creature but a scripted one gives up a player it has exchanged nothing with, and
    # made no progress toward, for the threat timeout.
    keep = if timeless?(c), do: Map.keys(threat), else: [taunter(c, live, now), fixated(c, live, now)]
    c = c |> progress(position, players, now) |> fresh_threat(threat, keep, now)
    threat = c.ai.threat_table
    leash = Map.get(c, :leash_position) || position

    cond do
      threat == %{} ->
        {start_evade(c, position, now), [cancel_casts(c)]}

      past_leash?(c, position, leash) ->
        {start_evade(c, position, now), [cancel_casts(c)]}

      true ->
        target_guid = taunter(c, live, now) || fixated(c, live, now) || AI.highest_threat_target(c.ai)
        target = Map.fetch!(players, target_guid)
        c = c |> resume_facing(target_guid) |> retarget(target_guid, target) |> release_facing(target_guid, now)
        # (its reach is that of the attacks it swings with now: `attack_range/2`)
        profile = profile(c)
        profile = %{profile | range: attack_range(c, profile)}
        # A script's `attack_range` caps the swings' reach (Gromka, PR 891).
        profile = %{profile | range: capped_range(c, profile)}
        cc = cc_states(c, now)
        reach = (standoff(c, profile, cc, flags, now) + bodies(profile, target)) |> within_cones(c, profile, target, cc, flags, now)

        {c, velocity} = track_target(c, target_guid, target.position, now)
        in_reach? = distance(position, target.position) <= reach and level?(profile, position, target.position)

        cond do
          # A script carries it through a motion (`script_pose/4`: Wrathbone's leap home), or its own spell
          # does (`carried/4`): nothing of its own, no stop, no swing, no chase, until it arrives.
          posed?(c, now) ->
            {touch(c, target_guid, now), []}

          # A script's cast in progress (a boss ability): stand, face the
          # target, no swings, no chase (NF: NPCs stand still to cast).
          # And a moment after it, holding the cast's facing (`cast_done/2`).
          # A script's own move within the cast goes on (`script_moving?/2`); once it has arrived it is let go
          # without a stop (a stop turns the unit to its target, which cut the next scripted turn short: the
          # Cyclopean Parasite's spins, a client test).
          casting?(c, now) or Map.has_key?(c, :facing_held) ->
            cond do
              script_moving?(c, now) -> {touch(c, target_guid, now), []}
              script_moved?(c) -> {c |> arrived(position) |> touch(target_guid, now), []}
              true -> {c |> stop(position, target_guid) |> touch(target_guid, now), []}
            end

          # Nothing to hit with (no swing, no ability, no script): it stands where it is rather
          # than run after its target (`no_attack?/2`).
          no_attack?(c, profile) ->
            {stop(c, position, target_guid), []}

          # An ore wurm stands where it came up, but reaches a player beyond its Slam with an
          # ability that does (Undermine, 50 m: it burrows to them; Zone.OreWurms).
          not in_reach? and ore_wurm?(c) and not under?(cc, @cc_no_attack) and
              Sight.clear?(Map.get(target, :world_id), position, target.position) ->
            c = stop(c, position, target_guid)
            edge = distance(position, target.position) - bodies(profile, target)

            case use_ability(c, target_guid, target, edge, profile, now, pack) do
              {c, []} -> {c, []}
              cast -> cast
            end

          not in_reach? ->
            if under?(cc, @cc_root) or Map.get(flags, :stationary, false),
              do: {stop(c, position, target_guid), []},
              else: {chase(c, position, target, velocity, reach - @reach_margin, profile, now), []}

          # In reach, but the terrain is between them (BezgelorWorld.Sight): no swing; it
          # closes in, round the ridge's edge as the straight line allows.
          not Sight.clear?(Map.get(target, :world_id), position, target.position) ->
            if under?(cc, @cc_root) or Map.get(flags, :stationary, false),
              do: {stop(c, position, target_guid), []},
              else: {chase(c, position, target, velocity, @los_close_in, profile, now), []}

          under?(cc, @cc_no_attack) ->
            {stop(c, position, target_guid), []}

          # In reach but the next swing isn't due and the target is moving:
          # keep pace instead of stopping, or the creature stops at the edge of
          # reach, the target steps out, and it starts again (move, stop, move,
          # stop; 2026-10-11 client test).
          # (Only while it moves away: one closing in would drag the creature
          # backwards along its own path; seen with the encounter simulator.
          # And only from the edge of reach: a player well inside it who runs through
          # or past the creature is "moving away" from the moment they pass its centre,
          # and it ran along on top of them, at no distance at all, for as long as they
          # ran; playtest, Protogames Academy. One that stands does so until they near the
          # edge; one already running after them goes on, or a chase that ended a little
          # inside the edge would stop there and start again.)
          not attack_ready?(c, now) and moving_away?(velocity, position, target.position) and
            (Map.get(c, :move) != nil or
               distance(position, target.position) >= reach - @reach_margin) and
            not under?(cc, @cc_root) and
              not Map.get(flags, :stationary, false) ->
            {keep_pace(c, position, velocity, over(target, profile), profile, now), []}

          true ->
            c = stop(c, position, target_guid)
            edge = distance(position, target.position) - bodies(profile, target)

            case use_ability(c, target_guid, target, edge, profile, now, pack) do
              # (A wurm still under the ground swings at nobody: it comes up with its Undermine.)
              {c, []} -> if ore_wurm?(c) and BezgelorWorld.Zone.OreWurms.burrowed?(c), do: {c, []}, else: attack(c, target_guid, profile, now)
              cast -> cast
            end
        end
    end
  end

  # An unscripted creature's ability (Zone.CreatureAbilityRotation) in place of the
  # swing that is due, if one has come up and reaches the target. Its first ones come
  # up a few seconds after it first reaches its target; an evade or a respawn starts
  # them again (`start_evade/3`, `Zone.Creatures.respawn/2`), so a fight's timers are
  # kept when another player joins it.
  defp use_ability(c, target_guid, target, edge, profile, now, pack) do
    abilities = Map.get(profile, :abilities, [])

    if abilities != [] and unscripted?(c) and attack_ready?(c, now) do
      alone? = Map.get(pack.fighters, target_guid, 1) <= 1
      %{ability_ready: ready} = c = first_uses(c, abilities, alone?, now)
      clock = ability_clock(profile, target_guid, pack, now)

      due =
        clock &&
          CreatureAbilityRotation.pick(
            abilities,
            ready,
            Map.get(c, :ability_last_at),
            edge,
            clock
          )

      case if(due && not crossed?(profile, c, target_guid, target, pack, now), do: due) do
        nil ->
          {c, []}

        ability ->
          # Cast standing still, facing the target, as NPCs cast (`casting?/2`);
          # the next swing waits for the cast bar.
          c =
            c
            |> Map.put(:ability_ready, CreatureAbilityRotation.used(ready, ability, now, long_cooldown?(c, target)))
            |> Map.put(:ability_last_at, now)
            |> Map.put(:next_attack_at, now + max(profile.interval, ability.stand_ms))
            |> then(
              &if(ability.stand_ms > 0,
                do: Map.put(&1, :casting_until, now + ability.stand_ms),
                else: &1
              )
            )
            |> touch(target_guid, now)
            |> stand_facing(ability, target, now)

          # The target's position: telegraphs that land on the target are placed there. A spell the client aims at
          # its caster, without telegraph or damage, is cast at the creature itself.
          request = %{
            spell4_id: ability.spell4_id,
            target_id: if(Map.get(ability, :at_self, false), do: guid(c), else: target_guid),
            target_position: target.position,
            user_initiated: false
          }

          # A Tether that names its anchor unit has it placed where it lands (Zone.TetherAnchors).
          request =
            if CreatureAbilityRotation.places_anchor?(ability),
              do: Map.put(request, :place_tether_anchor, true),
              else: request

          # The field it lays hurts who stands in it (`Spell.Caster`, `stand_field/10`): at every level, in every world.
          request = if is_nil(Map.get(target, :world_id)), do: request, else: Map.put(request, :own_ability, true)

          {c, [{guid(c), request}]}
      end
    else
      {c, []}
    end
  end

  # The creature with the times its abilities first come up at, sooner when it fights its target `alone?`, is above
  # @beginner_level and no recording shows what it begins with (`opener/3`: those keep the recorded time). A pack that
  # attacks together looks alone in its first tick (the zone counts by the last one): a creature that is joined before
  # its first cast goes by the times of a pack, from the same start.
  @beginner_level 6
  defp first_uses(c, abilities, alone?, now) do
    since = Map.get(c, :alone_since)

    cond do
      Map.get(c, :ability_ready) == nil -> first_uses_from(c, abilities, alone?, now)
      since != nil and not alone? and Map.get(c, :ability_last_at) == nil -> first_uses_from(c, abilities, false, since)
      true -> c
    end
  end

  defp first_uses_from(c, abilities, alone?, from) do
    alone? =
      alone? and (c.entity.level || 1) > @beginner_level and
        BezgelorData.CreatureAbilities.opens(c.entity.creature_id) == nil

    ready = opener(c, CreatureAbilityRotation.start(abilities, from, alone?), from)
    c |> Map.put(:ability_ready, ready) |> Map.put(:alone_since, if(alone?, do: from))
  end

  # Whose abilities stay at the longer cooldown (`CreatureAbilityRotation.used/4`): a creature a new player meets, one
  # in an instance, and one made for a group: by its rank, or by the client's own description, as most bosses of the open
  # world have a rank below those ("[BAM] Wildclaw Mauler"). What is not known counts as one of these: a target without a
  # world, a creature without a row. Designed (docs/design/designed-values.md, Combat: creatures).
  @group_boss ~r/\[BAM\]|Group Boss|Duo Boss|Group Quest/i
  @last_solo_rank 6
  defp long_cooldown?(c, target),
    do: fights_as_before?(c, target) or for_a_group?(Store.get_creature_full(c.entity.creature_id))

  # Does the creature stand where fights stay as they are: a new player meets it, or it is in an instance (or nobody
  # knows where)?
  defp fights_as_before?(c, target) do
    world_id = Map.get(target, :world_id)

    (c.entity.level || 1) <= @beginner_level or is_nil(world_id) or BezgelorWorld.Instances.Rules.instanced?(world_id)
  end

  defp for_a_group?({:ok, row}) do
    rank = Map.get(row, :creature2DifficultyId) || 0
    rank > @last_solo_rank or Regex.match?(@group_boss, Map.get(row, :description) || "")
  end

  defp for_a_group?(_), do: true

  # A kit's abilities leave room for the others on the same player (`CreatureAbilityRotation.kit_clock/4`).
  defp ability_clock(%{kit: more}, target_guid, pack, now) do
    others = max(Map.get(pack.fighters, target_guid, 1) - 1, 0)
    last_at = with {at, _caster, _place} <- Map.get(pack.kit_casts, target_guid), do: at
    CreatureAbilityRotation.kit_clock(others, more, last_at, now)
  end

  defp ability_clock(_profile, _target_guid, _pack, now), do: now

  # Asked only once an ability is due.
  defp crossed?(%{kit: _}, c, target_guid, target, pack, now),
    do:
      CreatureAbilityRotation.crossed?(pack.kit_casts, guid(c), target_guid, target.position, now)

  defp crossed?(_profile, _c, _target_guid, _target, _pack, _now), do: false

  # An ability with a cast bar is cast facing the target, held for the bar (`hold_facing/2`),
  # telegraph or not: a cast with no telegraph (the Landing Site yeti's Freeze Breath, 47146, a
  # 3 s bar) left the client turning the creature to the player who walked round it (player
  # report, Discord). It is let go as the bar ends (no telegraph to settle); a telegraphed cast's
  # own hold (`Spell.Caster`'s `{:hold_facing, yaw}`) replaces it and waits for the cast to go
  # off. Designed (docs/design/designed-values.md, Combat: creatures).
  defp stand_facing(c, %{stand_ms: ms}, target, now) when ms > 0 do
    yaw = BezgelorCore.Telegraph.angle_to(current_position(c, now), target.position)
    c |> hold_facing(yaw) |> Map.put(:facing_release_at, now + ms)
  end

  defp stand_facing(c, _ability, _target, _now), do: c

  # How far from its target a creature fights: its attack's range, but one that shoots comes within the range of its
  # shortest-ranged ability: an unscripted one by its abilities, or it would never cast them
  # (`CreatureAbilityRotation.pick/5`), and a scripted one that swings its model's attack by those its encounter casts
  # at its target (the script flag `standoff_range`, `EncounterSpec.standoff_range/1`), whose casts can miss beyond
  # their range (`Spell.Caster`). Not one that is held in place: a root or its post keeps it where it is, and a tether
  # lets it go only so far. (`level?/3` and the flyers go by the attack's own range.)
  # Designed (docs/design/designed-values.md, Combat: creatures).
  defp standoff(_c, %{range: range}, _cc, _flags, _now) when range <= @melee_range, do: range

  defp standoff(c, %{range: range} = profile, cc, flags, now) do
    cond do
      held?(c, cc, flags, now) ->
        range

      unscripted?(c) ->
        for(%{range: r} when r > 0 <- Map.get(profile, :abilities, []), do: r) |> Enum.min(fn -> range end) |> min(range)

      is_number(scripted = Map.get(flags, :standoff_range)) ->
        min(range, scripted)

      true ->
        range
    end
  end

  defp held?(c, cc, flags, now),
    do: under?(cc, @cc_root) or Map.get(flags, :stationary, false) or Tether.active(Map.get(c, :auras), now) != nil

  # A creature that swings comes as near as its cones need: one takes nobody past where the client draws it
  # (`BezgelorCore.Telegraph`), while the reach of a swing counts half of the creature's own body, so a large one stopped where
  # a player who stood still was never hit. Its cones are its swings and, for an unscripted one, its abilities. Not one that
  # is held in place, which would no longer swing at all.
  # Designed (docs/design/designed-values.md, "A creature comes as near as its cones need").
  defp within_cones(reach, c, %{range: range} = profile, target, cc, flags, now) when range <= @melee_range do
    cones = if held?(c, cc, flags, now), do: nil, else: TelegraphRows.cones_reach(cone_ends(c, profile), Map.get(target, :hit_radius) || 1.0)
    if cones, do: min(reach, max(cones, bodies(profile, target) + @reach_margin)), else: reach
  end

  defp within_cones(reach, _c, _profile, _target, _cc, _flags, _now), do: reach

  defp cone_ends(c, profile) do
    {swings, abilities} = Map.get(profile, :cones, {[], []})

    cond do
      id = Map.get(c, :attack_override) -> TelegraphRows.cone_ends([id])
      is_list(Map.get(c, :auto_attack)) -> TelegraphRows.cone_ends(Map.get(c, :auto_attack))
      Map.get(c, :auto_attack, true) == false -> []
      # (a class pet's cones are its player's, wider than drawn)
      Map.has_key?(c, :pet_attack) -> []
      unscripted?(c) -> swings ++ abilities
      true -> swings
    end
  end

  # A unit of one side in a fight with nothing to hit with: no swing (`profile.attacks`), no ability
  # (`with_abilities/2`), no script, GM or pet attack (`unscripted?/1`), not summoned, and friendly to
  # one player faction (`fightable?/1` false: townspeople, janitors, shoppers). Hit by a player of the
  # other side, such a unit gets no attack (`appearance_attack/1`) and stays passive (owner decision,
  # 2026-12-05), but it ran after that player and never swung (reports 913, 1238). Summons and units
  # hostile to both factions keep the chase: whether retail moved them is not known. Designed
  # (docs/design/designed-values.md, Combat: creatures).
  defp no_attack?(c, profile) do
    training_dummy?(c) or no_attack_of_one_side?(c, profile)
  end

  defp no_attack_of_one_side?(c, profile) do
    unscripted?(c) and
      profile.attacks == [] and Map.get(profile, :abilities, []) == [] and
      not Map.has_key?(Map.get(c, :spawn_def) || %{}, :summon) and not fightable?(c)
  end

  # A creature no script, GM or pet owner has taken charge of: scripts set flags and
  # auto-attacks (`Script.Encounter`), a GM overrides the attack (`/c creature attack`;
  # nil when cleared), a pet has its own.
  # A script's `own_abilities` flag keeps a unit whose flags it set on its listed abilities (Exo-Lab 14's
  # Purifiers, which a script walks out and turns hostile).
  defp unscripted?(c) do
    own = get_in(c, [Access.key(:script_flags, %{}), :own_abilities]) == true

    not ((Map.has_key?(c, :script_flags) and not own) or Map.has_key?(c, :auto_attack) or
           Map.get(c, :attack_override) != nil or Map.has_key?(c, :pet_attack))
  end

  # Disengage beyond max cast range (designed, docs/design/designed-values.md): a
  # stationary creature (one with no leash path: it never chases) drops the targets
  # farther than the most its abilities reach (the script's `cast_range` flag, from
  # the abilities' Spell4 ranges and telegraphs), or than it aggroes at, whichever is
  # more, measured as the aggro test does (hit radii included), and those it has no
  # line of sight to. With none left it leaves combat where it stands. Without a
  # `cast_range` flag nothing changes. A player who has hit it within the threat timeout
  # (`hit/3`) is kept wherever they stand: before, a stationary unit hit from beyond its
  # reach (a ranged player at 25 m on Super-Invulnotron's Energized Generator, whose reach
  # is 15 m) dropped the player on the next tick, evaded and came back at full health
  # (production 2026-12-07). Players cannot hurt that generator at all (its faction is
  # friendly to theirs: protogames_academy_test); the rule holds for any stationary unit.
  defp in_cast_range(threat, players, position, c, flags, now) do
    case Map.get(flags, :cast_range) do
      cast_range when is_number(cast_range) and cast_range > 0 ->
        reach = max(cast_range, Map.get(flags, :aggro_range) || @aggro_range) + profile(c).hit_radius
        hit_at = Map.get(c, :hit_at, %{})

        # (Line of sight: BezgelorWorld.Sight.)
        Map.filter(threat, fn {guid, _} ->
          case Map.get(players, guid) do
            %{position: at, hit_radius: radius} = p ->
              now - Map.get(hit_at, guid, now - @threat_timeout_ms - 1) <= @threat_timeout_ms or
                (distance(position, at) <= reach + radius and Sight.clear?(Map.get(p, :world_id), position, at))

            _ ->
              false
          end
        end)

      _ ->
        threat
    end
  end

  # Its casts in progress are called off when it leaves combat (`Zone.Instance`).
  defp cancel_casts(c), do: {guid(c), %{cancel_casts: true}}

  # A pet follows its owner from farther than this (m), and stops half as far away.
  @pet_follow_distance 5.0

  @doc """
  One tick of a class pet (`BezgelorWorld.Zone.Pets`), designed (NexusForever
  has no pet AI): with a `target` (`%{guid, position, hit_radius}`, the
  owner's hostile target) it runs into its auto-attack's reach, faces the
  target and attacks on the attack's own pace, as a creature does, its first
  swing after its share of a swing (`Zone.Pets.swing_phase/2`, `:swing_phase`);
  a pet with a rotation (`Zone.Pets.pet_rotation/1`, `:pet_rotation`) casts its
  spells at their own times instead, and leaps at a target out of reach;
  without one it follows the owner (`owner_position`). With `catch_up`
  (`{owner_position, distance}`, report 1344) a pet without a target that is
  more than `distance` m from its owner is placed at `owner_position` at once
  (a `set_position`, as the vanity pets are placed), not walked. It sets out
  for `owner_position` from more than `near` m away (5 m) and stops half as far
  from it. Returns the new state and the casts to run.
  """
  @spec pet_tick(
          map(),
          {float(), float(), float()},
          map() | nil,
          integer(),
          {{float(), float(), float()}, number()} | nil,
          float() | nil
        ) :: {map(), [cast()]}
  def pet_tick(c, owner_position, target, now, catch_up \\ nil, near \\ nil) do
    near = near || @pet_follow_distance
    position = current_position(c, now)
    profile = profile(c)
    cc = cc_states(c, now)

    cond do
      under?(cc, @cc_incapacitate) ->
        {c, []}

      is_map(target) ->
        reach = profile.range + bodies(profile, target)
        {c, velocity} = track_target(c, target.guid, target.position, now)

        cond do
          distance(position, target.position) > reach ->
            cond do
              under?(cc, @cc_root) ->
                {c, []}

              pounce_ready?(c, distance(position, target.position), now) and
                  not under?(cc, @cc_no_attack) ->
                pounce(c, target.guid, now)

              true ->
                {chase(Map.delete(c, :faced), position, target, velocity, reach - @reach_margin, profile, now), []}
            end

          under?(cc, @cc_no_attack) or profile.spell4_id == nil ->
            {stop(c, position, target.guid), []}

          Map.has_key?(c, :pet_rotation) ->
            c
            |> face_target(position, target.guid)
            |> first_swing(%{profile | interval: c.pet_rotation.slash_ms}, now)
            |> rotate(target.guid, now)

          true ->
            c
            |> face_target(position, target.guid)
            |> first_swing(profile, now)
            |> attack(target.guid, profile, now)
        end

      caught_behind?(catch_up, position, owner_position) ->
        {teleport(c, owner_position), []}

      distance(position, owner_position) > near and not under?(cc, @cc_root) ->
        {c, velocity} = track_target(c, :owner, owner_position, now)
        c = Map.delete(c, :faced)
        {chase(c, position, %{position: owner_position}, velocity, near / 2, profile, now), []}

      true ->
        {c, []}
    end
  end

  @doc "Is `target` (`%{position, hit_radius}`) in reach of the pet's attack when it stands at `from`?"
  @spec pet_reaches?(map(), {float(), float(), float()}, map()) :: boolean()
  def pet_reaches?(c, from, target) do
    profile = profile(c)
    distance(from, target.position) <= profile.range + bodies(profile, target)
  end

  # The catch-up test of a pet with no target (report 1344): the pet is more than the catch-up distance from
  # its owner, and more than a pet's follow distance from the point it should be at (`spot`), so a pet already
  # beside its point is left alone.
  defp caught_behind?({owner_position, distance}, position, spot),
    do: distance(position, owner_position) > distance and distance(position, spot) > @pet_follow_distance

  defp caught_behind?(nil, _position, _spot), do: false

  # Placed beside the owner at once, as Zone.VanityPets places a pet too far to walk: the leg is dropped,
  # the position is the new one, and the viewers get the move that puts it there.
  defp teleport(c, position) do
    send_commands(c, [%{type: :set_position, position: position, blend: false}])

    c
    |> Map.put(:move, nil)
    |> drop_ai_path()
    |> then(&%{&1 | entity: %{&1.entity | position: position}})
  end

  # `AI.current_position/2` reads a wander path or a spline before the entity's position, so a path left on the
  # creature would put the placed pet back where the path was. Pets are spawned without wandering, so this is a guard.
  defp drop_ai_path(%{ai: %AI{} = ai} = c) do
    state = if ai.state in [:wandering, :patrol], do: :idle, else: ai.state

    %{
      c
      | ai: %{
          ai
          | state: state,
            movement_path: [],
            movement_start_time: nil,
            movement_duration: 0,
            patrol_spline: nil,
            patrol_spline_elapsed: 0.0,
            patrol_spline_done: false
        }
    }
  end

  defp drop_ai_path(c), do: c

  # A pet in reach of its target faces it, as a creature faces the target it fights: once
  # per target (`:faced`), by the stop's turn when it was moving, else by a turn of its own.
  # A pet standing where it was summoned never moved, so it never turned: the pets of one
  # cast all kept their spawn heading, whatever they attacked.
  defp face_target(c, position, target_guid) do
    cond do
      Map.get(c, :move) != nil ->
        c |> stop(position, target_guid) |> Map.put(:faced, target_guid)

      Map.get(c, :faced) == target_guid ->
        c

      true ->
        send_commands(c, turn_commands(c, target_guid))
        Map.put(c, :faced, target_guid)
    end
  end

  # A pet's first swing waits its share of a swing (`Zone.Pets.swing_phase/2`): the pets of
  # one cast, summoned on one tick, would otherwise swing on the same ticks, with the same
  # animation, for as long as they live.
  defp first_swing(c, profile, now) do
    case {Map.get(c, :next_attack_at), Map.get(c, :swing_phase, 0)} do
      {nil, phase} when phase > 0 -> Map.put(c, :next_attack_at, now + round(phase * profile.interval))
      _ -> c
    end
  end

  # A pet with a rotation (`Zone.Pets.pet_rotation/1`) leaps at a target out of its reach, once in the
  # leap's cooldown; otherwise it runs there.
  defp pounce_ready?(%{pet_rotation: rotation} = c, distance, now),
    do: distance <= rotation.pounce_range and now >= (Map.get(c, :next_pounce_at) || now)

  defp pounce_ready?(_c, _distance, _now), do: false

  # The spell's own ForcedMove row moves it (Spell.SupportEffects).
  defp pounce(%{pet_rotation: rotation} = c, target_guid, now) do
    c =
      c
      |> Map.delete(:faced)
      |> Map.put(:next_pounce_at, now + rotation.pounce_ms)
      |> touch(target_guid, now)

    {c, [rotation_cast(c, rotation.pounce, target_guid)]}
  end

  # One tick of a rotation in reach: the strike when it is due, else the slash. The strike takes a slash's place: the next
  # slash is a beat after it (designed; on the retail servers it came about 1.5 s after, WildStar Logs). Its hit lands
  # 400 ms into its animation, and a slash right behind it cut both short on the client.
  defp rotate(%{pet_rotation: rotation} = c, target_guid, now) do
    cond do
      now >= (Map.get(c, :next_strike_at) || now) ->
        c =
          c
          |> Map.update(:next_attack_at, now + rotation.slash_ms, &max(&1 || now, now + rotation.slash_ms))
          |> Map.put(
            :next_strike_at,
            next_due(Map.get(c, :next_strike_at), rotation.strike_ms, now)
          )

        {touch(c, target_guid, now), [rotation_cast(c, rotation.strike, target_guid)]}

      attack_ready?(c, now) ->
        c =
          Map.put(
            c,
            :next_attack_at,
            next_due(Map.get(c, :next_attack_at), rotation.slash_ms, now)
          )

        {touch(c, target_guid, now), [rotation_cast(c, rotation.slash, target_guid)]}

      true ->
        {c, []}
    end
  end

  # An attack a moment late (a tick, or the strike before it) keeps its beat: its next one is counted from when
  # it was due. One long overdue (the pet was running) starts a new beat.
  @beat_slack_ms 500

  defp next_due(due, interval, now) when is_integer(due) and now - due <= @beat_slack_ms,
    do: due + interval

  defp next_due(_due, interval, now), do: now + interval

  # `track`: its telegraphs follow its target and it holds no facing for them. `single_press`: each slash is
  # the whole chain, not the second press of a multi-tap spell (Spell.Caster).
  defp rotation_cast(c, spell4_id, target_guid),
    do:
      {guid(c),
       %{
         spell4_id: spell4_id,
         target_id: target_guid,
         user_initiated: false,
         track: true,
         single_press: true
       }}

  defp retarget(c, target_guid, target) do
    if Map.get(c, :announced_target) == target_guid,
      do: c,
      else: announce_target(c, target_guid, target)
  end

  defp announce_target(c, target_guid, target) do
    threat = shown_threat(c.ai.threat_table, target_guid)

    send_to_viewers(c, %ServerEntityTargetUnit{unit_id: guid(c), new_target_id: target_guid, threat_level: threat})
    send_threat(c, target_guid, threat)

    send_to(target.connection, %ServerEntityAggroSwitch{unit_id: guid(c), target_id: target_guid})

    c =
      %{c | ai: %{c.ai | target_guid: target_guid}}
      |> Map.put(:announced_target, target_guid)
      |> Map.update(:threat_shown, MapSet.new([target_guid]), &MapSet.put(&1, target_guid))

    # Already in reach (not moving): turn to the new target, unless it holds a cast's facing
    # (`hold_facing/2`; it turns when the cast is done).
    if Map.get(c, :move) == nil and not Map.has_key?(c, :facing_held),
      do: send_commands(c, turn_commands(c, target_guid))

    c
  end

  # Turn to `target_guid` and keep facing it (the client turns the creature to the unit each frame).
  # The blend bit is `CreatureTurn.blend?/0`: clear, the client snaps the turn in one frame; set, it
  # sweeps it through the headings between over 0.5 s. One bit; nothing else is sent.
  defp face_unit(target_guid),
    do: %{type: :set_rotation_face_unit, unit_id: target_guid, blend: CreatureTurn.blend?()}

  # Run to `distance` from where the target is heading. A moving target is
  # led by @lead_ms, and the path is renewed once it would be off by
  # @repath_moving, so the creature's leg never ends before the next tick's
  # correction (a leg that ends is a creature standing still: move, stop,
  # move, stop). A still target gets the plain path and the coarser
  # @repath_distance.
  #
  # Only a target moving away is led. One coming closer, or crossing, is chased to where it is:
  # led, its aim came toward the creature, and the point `stop_distance` short of that aim lay
  # behind the creature, which ran backwards for as long as the player walked at it (a player
  # walking at a creature pushed it across the room, never in its reach; playtest, Protogames
  # Academy). And it never takes a leg away from its target: with the aim already within
  # `stop_distance` it stands where it is.
  defp chase(c, position, target, velocity, stop_distance, profile, now) do
    target = Map.put(target, :position, footing(c, target.position))

    chase_reach(c, position, target, velocity, stop_distance, profile, now)
  end

  defp chase_reach(c, position, target, velocity, stop_distance, profile, now) do
    aim =
      if moving_away?(velocity, position, target.position),
        do: lead(target.position, velocity, @lead_ms / 1000),
        else: target.position

    threshold = if moving?(velocity), do: @repath_moving, else: @repath_distance
    stop_distance = max(stop_distance, 0.5)
    # Near enough and still told to chase, it is not level with its target (`level?/3`): on stairs it goes on to it.
    near? = distance(position, aim) <= stop_distance
    stop_distance = if near? and floor_plan(c) != nil, do: @los_close_in, else: stop_distance
    leveller? = profile.flyer? and profile.range <= @melee_range

    # A snared creature runs at its snared pace (`run_speed/3`), on the chase and the keep-pace alike.
    speed = run_speed(c, profile, now)

    cond do
      # A flyer comes down beside its target, wherever that is from it.
      leveller? ->
        run(c, position, level_toward(aim, position, stop_distance), threshold, speed, now)

      way = way_round(c, position, aim, stop_distance) ->
        run(c, position, List.last(way), threshold, speed, now, {:points, way})

      distance(position, aim) <= stop_distance ->
        hold(c, position)

      true ->
        run(c, position, toward(aim, position, stop_distance), threshold, speed, now, over(target, profile))
    end
  end

  # The points of the way over the floors to a target on another deck, ending `short` of it, for a creature with a
  # `floor_plan`; nil, the straight line, for every other one.
  defp way_round(c, from, to, short \\ 0.0) do
    with [_ | _] = plan <- floor_plan(c),
         [_ | _] = path <- FloorPlan.path(plan, from, to),
         [_, _ | _] = points <- FloorPlan.short_of(path, short),
         do: points,
         else: (_ -> nil)
  end

  # The floors of its place, for a spawn whose script gave them (`floor_plan:`), else nil.
  defp floor_plan(c), do: Map.get(Map.get(c, :spawn_def) || %{}, :floor_plan)

  # How far from where its fight began it follows: its spawn's own (`leash:`), else its encounter's, which sets it again at
  # every reset, else the default.
  defp leash_range(c) do
    own = Map.get(Map.get(c, :spawn_def) || %{}, :leash)
    own || Map.get(c, :leash_range) || @leash_range
  end

  # Keep the leg it is on when that still ends near enough to `destination`, else a new one.
  defp run(c, position, destination, threshold, speed, now, over \\ nil) do
    {c, threshold} = pace(c, speed, threshold)

    case Map.get(c, :move) do
      %{to: to, arrives_at: arrives_at} = leg when is_tuple(to) ->
        if off(leg, destination) < threshold and arrives_at > now,
          do: c,
          else: move(c, position, destination, speed, now, over)

      _ ->
        move(c, position, destination, speed, now, over)
    end
  end

  # How far a leg's end is from the one now wanted. A leg lifted onto the ground is compared along
  # the ground, from the end asked for: the creature is off the straight line then, so the height of
  # a point on its line to the target moves without the target moving.
  defp off(%{aim: aim}, destination), do: ground_distance(aim, destination)
  defp off(%{to: to}, destination), do: distance(to, destination)

  # What a chase leg may follow the ground by (Zone.ChaseTerrain): the world and where the target
  # is. Nil, the straight line, for a flyer or a target with no world. (`{:points, points}`: the way itself, `way_round/4`.)
  defp over(%{position: at} = target, profile) do
    world_id = Map.get(target, :world_id)

    if not profile.flyer? and is_integer(world_id), do: {world_id, at}
  end

  # A leg is planned at the pace it was planned at. When the pace changes (a Snare landed or ran out),
  # the leg is planned again at once, whatever its end: a leg kept from the old pace would outlast the
  # Snare with a still target (the chase keeps a leg while its end stays near; review-14, c5).
  defp pace(c, speed, threshold) do
    threshold = if Map.get(c, :chase_pace, speed) != speed, do: -1.0, else: threshold
    {Map.put(c, :chase_pace, speed), threshold}
  end

  # The speed a creature chases at: its run speed less the strongest Snare on it (the aura's
  # `:snare`, `Spell.AuraEffects`; designed: Snares do not add up). Never under half a metre a
  # second, so a leg always ends.
  @slowest_chase 0.5
  defp run_speed(c, profile, now) do
    share =
      for {_id, %{snare: share} = aura} <- Map.get(c, :auras, %{}),
          not BezgelorWorld.Spell.Auras.expired?(aura, now),
          reduce: 0.0 do
        strongest -> max(strongest, share)
      end

    speed = base_run_speed(c, profile)

    if share > 0,
      do: max(speed * (1.0 - share), @slowest_chase),
      else: speed
  end

  @doc "The pace a creature runs at now, less the strongest Snare on it (m/s)."
  @spec running_pace(map(), integer()) :: float()
  def running_pace(c, now), do: run_speed(c, profile(c), now)

  # Its own pace: a script's (`{:set_run_speed, ...}`, an encounter's `run_speed`), else its model's.
  defp base_run_speed(c, profile), do: Map.get(c, :run_speed) || profile.run_speed

  # In reach of a moving target with no swing due: move with it, at its
  # velocity, renewing the leg each tick. At the creature's own run speed
  # (often faster than a player) each short leg would end long before the
  # next tick and it would stand still in between.
  #
  # On a tick that saw no new position of the target (an update that came late, or a target
  # that has stopped: the two look alike for @still_ms) it goes on at half the pace. A target
  # that stopped is then closed in on by three quarters of what it was, and one that had not
  # is caught up with by the chase.
  defp keep_pace(c, position, velocity, over, profile, now) do
    share = if fresh?(c, now), do: 1.0, else: 0.5
    destination = lead(position, velocity, @lead_ms / 1000 * share)
    # Capped at the snared pace (`run_speed/3`): a snare on a creature that keeps pace stays on it.
    speed = min(max(speed(velocity) * share, 1.0), run_speed(c, profile, now))
    # The pace a leg is keyed to is the snared cap, not the target's speed (which changes every tick).
    {c, threshold} = pace(c, run_speed(c, profile, now), @repath_moving)

    case Map.get(c, :move) do
      %{to: to, arrives_at: arrives_at} = leg when is_tuple(to) ->
        if off(leg, destination) < threshold and arrives_at > now,
          do: c,
          else: move(c, position, destination, speed, now, over)

      _ ->
        move(c, position, destination, speed, now, over)
    end
  end

  # How much of the two hit radii lies between an attacker's centre and its target's when they
  # are in contact: half of each, as the telegraph hit test counts them (NexusForever
  # `Telegraph`: `Caster.HitRadius * 0.5f`, `hitRadius *= 0.5f`; `BezgelorCore.Telegraph`).
  # Counted whole, a creature stopped where a player's 5 m swing, drawn and tested with the
  # halves, fell short of it by half its radius, and its own telegraphed abilities short of the
  # player (playtest: "too far away for a warrior to attack", "too far away to attack back").
  @radius_share 0.5

  defp bodies(profile, target),
    do: (profile.hit_radius + (Map.get(target, :hit_radius) || 1.0)) * @radius_share

  defp attack_ready?(c, now), do: now >= (Map.get(c, :next_attack_at) || now)

  # In the middle of a script's motion (`script_pose/4`) or of its own spell's (`carried/4`).
  defp posed?(c, now), do: match?(%{posed: true, arrives_at: at} when at > now, Map.get(c, :move))

  defp carried?(c, now), do: posed?(c, now) and match?(%{carried: true}, c.move)

  # Busy with a scripted cast (or held by a script) until `casting_until`.
  defp casting?(c, now) do
    case Map.get(c, :casting_until) do
      until when is_integer(until) -> until > now
      _ -> false
    end
  end

  # A script's fixate (`{guid, until}`) on a live player, else nil.
  defp fixated(c, live, now) do
    case Map.get(c, :fixate) do
      {guid, until} when is_integer(until) and until > now ->
        if MapSet.member?(live, guid), do: guid

      _ ->
        nil
    end
  end


  # The target's velocity (units/s), measured between position *changes*: a
  # player's position arrives about every 250 ms, as do creature ticks, so
  # some ticks see no change. The last velocity is kept until the position
  # has been still for @still_ms.
  defp track_target(c, target_guid, position, now) do
    {velocity, changed_at, last} =
      case Map.get(c, :target_seen) do
        {^target_guid, ^position, changed_at, velocity} ->
          if now - changed_at > @still_ms,
            do: {{0.0, 0.0, 0.0}, changed_at, position},
            else: {velocity, changed_at, position}

        {^target_guid, {px, py, pz}, changed_at, _velocity} when now > changed_at ->
          {x, y, z} = position
          dt = (now - changed_at) / 1000
          {{(x - px) / dt, (y - py) / dt, (z - pz) / dt}, now, position}

        _ ->
          {{0.0, 0.0, 0.0}, now, position}
      end

    c |> Map.put(:target_seen, {target_guid, last, changed_at, velocity}) |> track_footing(target_guid, position, velocity, now)
  end

  # The height the target stands at, and its velocity with the vertical speed of that height for
  # its own: a chase and a keep-pace lead it up and down a slope, and not up and down a jump.
  # Before, the jump's own rise (and fall), led by @lead_ms, put the end of a creature's leg
  # metres above (and under) the ground, and creatures rose and sank after a player who kited
  # away jumping. The footing's speed is no more than a walkable slope's (@footing_slope), so a
  # landing on a ledge is not led into the air either.
  defp track_footing(c, target_guid, {_, y, _} = position, {vx, _vy, vz} = velocity, now) do
    footing =
      case Map.get(c, :target_footing) do
        %{guid: ^target_guid, last: last, at: at} = f when position != last and now > at -> step_footing(f, position, now)
        %{guid: ^target_guid} = f -> f
        _ -> %{guid: target_guid, y: y, last: position, at: now, rise: 0.0, airborne: nil, vy: 0.0}
      end

    vy = if velocity == {0.0, 0.0, 0.0}, do: 0.0, else: footing.vy
    {Map.put(c, :target_footing, footing), {vx, vy, vz}}
  end

  defp step_footing(f, {_, y, _} = position, now) do
    {_, last_y, _} = f.last
    rise = y - last_y
    along = ground_distance(f.last, position)

    airborne =
      cond do
        f.airborne == nil and rise > @footing_slope * along + @footing_step -> now
        f.airborne == nil -> nil
        y <= f.y + @footing_step -> nil
        abs(rise) < @footing_level and abs(f.rise) < @footing_level -> nil
        now - f.airborne > @footing_ms -> nil
        true -> f.airborne
      end

    footing_y = if airborne, do: min(f.y, y), else: y
    dt = (now - f.at) / 1000
    cap = @footing_slope * along / dt
    vy = ((footing_y - f.y) / dt) |> min(cap) |> max(-cap)
    %{f | y: footing_y, last: position, at: now, rise: rise, airborne: airborne, vy: vy}
  end

  # Where the target stands (`track_footing/4`): its position at its footing's height.
  defp footing(c, {x, y, z}) do
    case Map.get(c, :target_footing) do
      %{y: footing_y} -> {x, min(y, footing_y), z}
      _ -> {x, y, z}
    end
  end

  # Did this tick see the target somewhere new (`track_target/4`)?
  defp fresh?(c, now), do: match?({_guid, _position, ^now, _velocity}, Map.get(c, :target_seen))

  defp speed({vx, _vy, vz}), do: :math.sqrt(vx * vx + vz * vz)

  defp moving?({vx, _vy, vz}), do: vx * vx + vz * vz > @moving_speed * @moving_speed

  defp moving_away?({vx, _, vz} = v, {fx, _, fz}, {tx, _, tz}), do: moving?(v) and vx * (tx - fx) + vz * (tz - fz) > 0

  defp lead({x, y, z}, {vx, vy, vz}, s), do: {x + vx * s, y + vy * s, z + vz * s}

  defp stop(c, position, target_guid) do
    case Map.get(c, :move) do
      nil ->
        c

      _move ->
        send_commands(
          c,
          CreatureMovement.stop_commands(position, ServerEntityCreate.walk_mode(c, [position])) ++
            turn_commands(c, target_guid)
        )

        c |> Map.put(:move, nil) |> then(&%{&1 | entity: %{&1.entity | position: position}})
    end
  end

  # Face the target (the client keeps turning it to the unit), or, during a telegraphed cast, the
  # facing the cast's telegraphs were placed with (`hold_facing/2`). A creature whose script fixed
  # its facing (`fixed_facing`, a boss that faces one way the whole fight) never turns.
  defp turn_commands(c, target_guid) do
    if fixed_facing?(c), do: [], else: target_turn_commands(c, target_guid)
  end

  defp fixed_facing?(c), do: match?(%{fixed_facing: true}, Map.get(c, :script_flags)) or training_dummy?(c)

  defp target_turn_commands(c, target_guid) do
    case Map.get(c, :facing_held) do
      nil -> [face_unit(target_guid)]
      yaw -> CreatureMovement.face_commands({yaw, 0.0, 0.0}, false)
    end
  end

  @doc """
  A creature starts a telegraphed cast (`Spell.Caster`'s `{:hold_facing, yaw}`): it turns to
  `yaw`, the facing its telegraphs were placed with, and holds it until the cast is done, so its
  model, the telegraph its viewers' clients draw from it and the server's hit test agree for the
  whole cast. The SetRotation also ends the client's turning to the unit it faces
  (SetRotationFaceUnit). Designed (NexusForever: "non-player entities will be stood still to
  cast", its telegraphs placed once at the start): the creature does not turn after its target
  during the wind-up; it faces the target again once the cast has gone off and settled
  (`cast_done/2`, `release_facing/3`).
  """
  @spec hold_facing(map(), float()) :: map()
  # (a creature whose script fixed its facing keeps it: the server's rotation stays where the client draws it)
  def hold_facing(c, yaw) do
    if fixed_facing?(c), do: c, else: held_facing(c, yaw)
  end

  defp held_facing(c, yaw) do
    yaw = yaw / 1
    send_commands(c, CreatureMovement.face_commands({yaw, 0.0, 0.0}, false))

    c
    |> put_in([:entity, Access.key(:rotation)], {yaw, 0.0, 0.0})
    |> Map.put(:facing_held, yaw)
    |> Map.delete(:facing_release_at)
  end

  # When a creature lets go of a held facing (designed). Its client draws the telegraph on its
  # heading each frame, so a turn as the cast bar ends swung the line onto the player who had left
  # it, right as it fired (playtest, Dominion lane turrets). So it holds the facing until its cast
  # has gone off and finished (ServerSpellFinish) and `@facing_settle_ms` more, but not longer than
  # `@facing_cap_ms` after it went off (a cast whose finish waits for a long aura); and past its
  # cast bar it waits `@facing_fallback_ms` for a cast that never reports going off (dropped).
  @facing_settle_ms 250
  @facing_cap_ms 2_500
  @facing_fallback_ms 3_000

  @doc """
  A creature's cast went off (its last execution ran, `{:spell_completed, ...}`): a facing it
  holds for a cast it stood for (a cast bar) is let go when the cast finishes (`cast_finished/2`)
  or #{@facing_cap_ms} ms from now, whichever is first (`release_facing/3`), not as its cast bar
  ends; it stands meanwhile. An instant cast's is let go at once.
  """
  @spec cast_done(map(), integer()) :: map()
  def cast_done(c, now) do
    cond do
      not Map.has_key?(c, :facing_held) -> c
      stood_for_cast?(c, now) -> Map.put(c, :facing_release_at, now + @facing_cap_ms)
      true -> Map.put(c, :facing_release_at, now)
    end
  end

  @doc "A creature's cast finished (its ServerSpellFinish went out): a held facing goes shortly after."
  @spec cast_finished(map(), integer()) :: map()
  def cast_finished(c, now) do
    case Map.get(c, :facing_release_at) do
      at when is_integer(at) -> Map.put(c, :facing_release_at, min(at, now + @facing_settle_ms))
      _ -> c
    end
  end

  @doc """
  A creature's casts were stopped by an interrupt: it is no longer casting, and a facing it
  held for one is let go on its next free tick (`release_facing/3`). A stopped cast never
  reports going off, so nothing else would let it go, and a creature that holds a facing
  neither swings nor chases (report 1941).
  """
  @spec cast_interrupted(map(), integer()) :: map()
  def cast_interrupted(c, now) do
    c = Map.put(c, :casting_until, nil)
    if Map.has_key?(c, :facing_held), do: Map.put(c, :facing_release_at, now), else: c
  end

  # Its cast bar ran until now or a moment ago (the execution follows the bar, plus the spell's
  # effect delay).
  defp stood_for_cast?(c, now) do
    case Map.get(c, :casting_until) do
      until when is_integer(until) -> until >= now - 1_000
      _ -> false
    end
  end

  # The cast has gone off and settled (or was interrupted or cancelled: no cast bar left, or one
  # long over): face the target again. Not on its way in a charge (`carried/4`): Spastic Sinew 61207 runs 500 ms,
  # and the settle time is over in half of it.
  defp release_facing(c, target_guid, now) do
    if Map.has_key?(c, :facing_held) and not casting?(c, now) and facing_settled?(c, now) and
         not carried?(c, now) do
      c = c |> Map.delete(:facing_held) |> Map.delete(:facing_release_at)
      send_commands(c, turn_commands(c, target_guid))
      c
    else
      c
    end
  end

  defp facing_settled?(c, now) do
    case {Map.get(c, :facing_release_at), Map.get(c, :casting_until)} do
      {at, _} when is_integer(at) -> now >= at
      {_, until} when is_integer(until) -> now >= until + @facing_fallback_ms
      # (no cast bar left: its cast was taken from it, and nothing will report going off)
      _ -> true
    end
  end

  # Alternates the family's Auto-Attack #1 and #2 when it has both (two swing
  # animations).
  defp attack(c, target_guid, profile, now) do
    # A GM override (/c creature attack) replaces the attacks; a script may
    # replace them (a boss's own auto-attack) or turn them off.
    attacks =
      cond do
        id = Map.get(c, :attack_override) -> [id]
        Map.get(c, :auto_attack, true) == false -> []
        is_list(Map.get(c, :auto_attack)) -> Map.get(c, :auto_attack)
        true -> profile.attacks
      end

    if now >= (Map.get(c, :next_attack_at) || now) and attacks != [] do
      swing = Map.get(c, :swing, 0)
      spell4_id = Enum.at(attacks, rem(swing, length(attacks)))

      # An attack with a cast time (a GM's or a script's) is cast standing
      # still, facing the target, as NPCs cast (NexusForever: "non-player
      # entities will be stood still to cast"): no chase until it's done.
      c =
        case cast_time(spell4_id) do
          ms when ms > 0 -> Map.put(c, :casting_until, now + ms)
          _ -> c
        end

      # A swing at the target is an exchange with it (the threat timeout). A Repair Bot's swing
      # also restores its owner's shield (Zone.Pets.pet_owner_heal/1).
      owner_heal =
        case Map.get(c, :pet_owner_heal) do
          {heal, owner} -> [{guid(c), %{spell4_id: heal, target_id: owner, user_initiated: false}}]
          _ -> []
        end

      {c
       |> Map.put(:next_attack_at, now + max(profile.interval, cast_time(spell4_id)))
       |> Map.put(:swing, swing + 1)
       |> touch(target_guid, now),
       [{guid(c), %{spell4_id: spell4_id, target_id: target_guid, user_initiated: false}}] ++ owner_heal}
    else
      {c, []}
    end
  end

  # The range (m) of the attacks a creature swings with now, capped by its script's `attack_range` flag: a boss
  # whose swing's Spell4 reaches 200 m, a nominal range, swung across her room at players she does not chase
  # (Gromka, a tester on the client, 2026-12-07).
  defp capped_range(c, profile) do
    case get_in(c, [Access.key(:script_flags, %{}), :attack_range]) do
      cap when is_number(cap) -> min(profile.range, cap / 1)
      _ -> profile.range
    end
  end

  # The range (m) of the attacks a creature swings with now: a GM's override or a script's own
  # attacks (the least of their Spell4 ranges, so that each one reaches) in place of its model's.
  # Without this a boss given a ranged attack by its script was run into its model's melee reach
  # before it attacked: Iruki Boldbeard (auto-attack 76263, 200 m) ran at the player he was meant
  # to shoot from where he stood. (Gromka's swings stop at 5 m by her own script's choice: `capped_range/2`.)
  # A creature whose script turned its swings off fights with the abilities it casts at its
  # target, and comes as close as the shortest of them needs (the script's `engage_range` flag,
  # `Script.EncounterSpec.engage_range/1`): the Melee Mech, Botherbot and Flameling stood at their
  # models' unused 15 m attack, out of their own reach and a melee player's.
  defp attack_range(c, profile) do
    attacks =
      cond do
        id = Map.get(c, :attack_override) -> [id]
        is_list(Map.get(c, :auto_attack)) -> Map.get(c, :auto_attack)
        true -> []
      end

    ranges =
      for id <- attacks,
          {:ok, %{max_range: range}} when is_number(range) and range > 0 <- [Store.get(:spells, id)],
          do: range / 1

    engage = get_in(c, [Access.key(:script_flags, %{}), :engage_range])

    cond do
      ranges != [] -> Enum.min(ranges)
      Map.get(c, :auto_attack, true) == false and is_number(engage) -> engage / 1
      true -> profile.range
    end
  end

  defp cast_time(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{cast_time: ms}} when is_integer(ms) -> ms
      _ -> 0
    end
  end

  @doc """
  NexusForever `UnitEntity.UpdateCombatState`'s stance for a unit entering or
  leaving combat: StandState (Stand in combat, State0 out of it) and Stat
  Sheathed (weapons out in combat), to the unit's viewers. A training dummy has none: State0 of
  its model (PRP_TargetDummy_Generic_000, AP_State0_Idle) is the broken dummy, so it looked
  destroyed once its attacker had left.
  """
  @spec combat_stance(map(), boolean()) :: :ok
  def combat_stance(c, in_combat), do: Enum.each(stance(c, in_combat), &send_to_viewers(c, &1))

  defp stance(%{spawn_def: %{training_dummy: true}}, _in_combat), do: []

  defp stance(c, in_combat) do
    [
      %ServerEntityStandState{
        unit_id: guid(c),
        stand_state:
          if(in_combat, do: ServerEntityStandState.stand(), else: ServerEntityStandState.state0())
      },
      %ServerEntityStatUpdateInteger{
        unit_id: guid(c),
        stat: ServerEntityStatUpdateInteger.stat_sheathed(),
        value: if(in_combat, do: 0, else: 1)
      }
    ]
  end

  # A unit whose lasting effects are its look before a fight (BezgelorData.CreatureVisualEffects.until_combat?/1) loses them as
  # it enters combat and gets them back as it leaves (evades); the Life-Overseer of Fragment Zero stands in his green
  # barrier until the fight.
  defp pre_fight_look(c, on?) do
    creature_id = get_in(c, [Access.key(:entity), Access.key(:creature_id)])

    if BezgelorData.CreatureVisualEffects.until_combat?(creature_id) do
      packets =
        if on?,
          do: BezgelorProtocol.CreatureView.visual_effects_packet(guid(c), creature_id),
          else: BezgelorProtocol.CreatureView.visual_effects_remove_packet(guid(c), creature_id)

      for {opcode, data} <- packets, pid <- CreatureViewers.viewers(guid(c)), do: Connection.send_packet(pid, opcode, data)
    end

    :ok
  end

  # -- evade ------------------------------------------------------------------------

  defp start_evade(c, position, now) do
    c = c |> end_fight() |> Map.update!(:ai, &AI.start_evade/1)
    home = Map.get(c, :leash_position) || c.spawn_position
    way = way_round(c, position, home)

    if distance(position, home) < 0.5,
      do: arrive(c, home),
      else: move(c, position, home, base_run_speed(c, profile(c)), now, way && {:points, way})
  end

  @doc """
  It gives up (`Zone.Creatures.damage/5` with a spawn's `yields_at`): out of the fight where it stands, and from now
  on nobody can hurt it and it starts no fight. What it does next is its script's business (`on_unit_yield`).
  """
  @spec yield(map(), integer()) :: map()
  def yield(c, now) do
    flags = %{yielded: true, invulnerable: true, passive: true}

    c
    |> end_fight()
    |> clear_hostility()
    |> Map.update!(:ai, &AI.exit_combat/1)
    |> Map.put(:leash_position, nil)
    |> Map.update(:script_flags, flags, &Map.merge(&1, flags))
    |> script_stop(now)
  end

  @doc """
  Its foes are none any more (`Zone.CreatureFactions`): out of the fight where it stands. It keeps its leash
  point, to which `go_home/2` sends it when its side changes back.
  """
  @spec stand_down(map(), integer()) :: map()
  def stand_down(c, now) do
    c
    |> end_fight()
    |> clear_hostility()
    |> Map.update!(:ai, &AI.exit_combat/1)
    |> script_stop(now)
  end

  @doc "An idle creature that stood down (`stand_down/2`) goes back as one that evades does, healing to full."
  @spec go_home(map(), integer()) :: map()
  def go_home(%{ai: %{state: :idle}, leash_position: {_, _, _}} = c, now), do: start_evade(c, c.entity.position, now)
  def go_home(c, _now), do: c

  # Out of combat, for its viewers and for itself; where it goes is the caller's.
  defp end_fight(c) do
    send_to_viewers(c, %ServerEntityTargetUnit{unit_id: guid(c), new_target_id: 0})
    send_threat(c, 0, 0)
    send_to_viewers(c, %ServerUnitEnteredCombat{unit_id: guid(c), in_combat: false})
    combat_stance(c, false)
    pre_fight_look(c, true)

    %{c | ai: %{c.ai | threat_table: %{}, combat_participants: MapSet.new()}}
    |> Map.put(:announced_target, nil)
    |> Map.put(:next_attack_at, nil)
    # "All cooldowns on NPC's should now be properly being cleared on evasion" (PN-09/29/2015).
    |> Map.delete(:ability_ready)
    |> Map.delete(:ability_last_at)
    |> Map.put(:casting_until, nil)
    |> Map.delete(:facing_held)
    |> Map.delete(:cc_facing)
    |> Map.delete(:threat_seen)
    |> Map.delete(:hit_at)
    |> Map.delete(:helped)
    |> Map.delete(:fought_adds)
    |> Map.delete(:taunted_by)
    |> Map.delete(:progress_mark)
  end

  defp evade(c, now) do
    case Map.get(c, :move) do
      %{arrives_at: arrives_at} when arrives_at > now -> c
      %{to: to} -> arrive(c, to)
      nil -> arrive(c, Map.get(c, :leash_position) || c.spawn_position)
    end
  end

  # Home: full health, out of combat, patrol resumes on the next idle tick.
  defp arrive(c, home) do
    # (A unit there to be healed comes home wounded: Zone.WoundedUnits. One a script spawned with `keeps_wounds: true` comes home as it is.)
    kept = if match?(%{spawn_def: %{keeps_wounds: true}}, c), do: c.entity.health
    health = kept || Map.get(c, :wounded_health) || c.entity.max_health || c.entity.health

    # (A training dummy never left its place nor turned, and stays at the height it was put at.)
    stop = CreatureMovement.stop_commands(home, ServerEntityCreate.idle_mode(c, home))
    if not training_dummy?(c), do: send_commands(c, stop ++ facing_commands(c))

    send_to_viewers(c, %ServerEntityHealthUpdate{
      unit_id: guid(c),
      health: ShownHealth.of(health, c.entity.max_health)
    })

    {shield, max_shield} = CreatureShield.values(c)

    if shield < max_shield do
      {opcode, data} = PlayerResources.shield_packet(guid(c), max_shield)
      c |> guid() |> CreatureViewers.viewers() |> Enum.each(&Connection.send_packet(&1, opcode, data))
    end

    %{c | ai: AI.complete_evade(c.ai), entity: %{c.entity | position: home, health: health}}
    |> Map.put(:move, nil)
    |> Map.put(:leash_position, nil)
    |> CreatureShield.reset()
  end

  @doc """
  The commands that turn a creature back to the direction it was spawned
  facing, for a creature that stands where it was put (after a fight: the
  client keeps it facing the last unit it turned to; after a respawn). A
  patroller or wanderer faces where it walks, so gets none.
  """
  @spec facing_commands(map(), boolean()) :: [map()]
  def facing_commands(creature_state, blend \\ true)

  def facing_commands(%{ai: ai, entity: %{rotation: {_, _, _} = rotation}}, blend) do
    if ai.wander_enabled or ai.patrol_spline != nil or length(ai.patrol_waypoints) > 1,
      do: [],
      else: CreatureMovement.face_commands(rotation, blend)
  end

  def facing_commands(_creature_state, _blend), do: []

  # -- movement ---------------------------------------------------------------------

  @doc """
  A scripted move (`{:move_to, ...}`): walk or run from where it is now to
  `to` at `speed` (default its run speed), told to its viewers.
  """
  @spec script_move(map(), {float(), float(), float()}, number() | nil, integer()) :: map()
  def script_move(c, to, speed, now) do
    from = current_position(c, now)
    speed = (speed || base_run_speed(c, profile(c))) / 1

    c = move(c, from, to, speed, now)

    c
    |> Map.put(:script_move_until, now + round(distance(from, to) / max(speed, 0.1) * 1000))
    |> Map.put(:script_move, Map.get(c, :move))
  end

  # A script's move still under way: a cast in progress does not stop it (the Cyclopean Parasite steps within
  # its Splattering Slime, Scripts.InfestationCyclopean).
  defp script_moving?(c, now), do: (Map.get(c, :script_move_until) || 0) > now and script_moved?(c)

  # (the move under way is the one the script began, not a chase begun since)
  defp script_moved?(c), do: Map.get(c, :move) != nil and Map.get(c, :move) == Map.get(c, :script_move)

  defp arrived(c, position),
    do: c |> Map.put(:move, nil) |> Map.put(:script_move_until, nil) |> Map.put(:script_move, nil) |> then(&%{&1 | entity: %{&1.entity | position: position}})

  @doc "A script's `{:move_path, who, points, speed}`: along `points` from where it stands, at `speed` (m/s)."
  @spec script_path(map(), [{float(), float(), float()}], number() | nil, integer()) :: map()
  def script_path(c, points, speed, now) do
    # (a tethered creature goes no farther than its tether, `move/6`)
    if Tether.active(Map.get(c, :auras), now),
      do: script_move(c, hd(points), speed, now),
      else: walk_path(c, points, speed, now)
  end

  defp walk_path(c, points, speed, now) do
    from = current_position(c, now)
    speed = (speed || base_run_speed(c, profile(c))) / 1
    path = [from | points]
    finish = List.last(points)
    mode = ServerEntityCreate.walk_mode(c, path)
    send_commands(c, CreatureMovement.path_commands(path, speed, mode))

    duration = trunc(path_length(path) / speed * 1000)

    move = %{
      from: from,
      to: finish,
      started_at: now,
      arrives_at: now + duration,
      mode: mode,
      points: path,
      aim: finish
    }

    c |> Map.put(:move, move) |> then(&%{&1 | entity: %{&1.entity | position: finish}})
  end

  # Movement mode Free (ServerEntityCommand SetMode: 0 Walk, 1 Swim, 2 Slide, 3 Free).
  @mode_free 3

  @doc """
  Turn a creature where it stands to look at a point (a script's `{:face, who, position}`): a SetRotation
  that the client blends to. A unit's forward is -Z at yaw 0, so the yaw to a point is `atan2(-dx, -dz)`;
  the pitch is the angle of the line to the point above (positive) or below the horizontal (guess: the
  sign; a hovering camera is the first unit we tilt). A unit in the Walk movement mode stays upright
  whatever pitch it is sent (a tester saw the yaw alone applied), so a tilted unit is put in the Free
  mode (3) first (guess: that the mode is what holds it upright).

  With `ms` the turn takes that long: rotation keys every 100 ms on the entity clock, the shorter way
  round, as the keyed rotation of NexusForever's forced movement (`BezgelorProtocol.Teleport`). Without
  it the client blends to the rotation at its own rate.
  """
  @spec script_face(map(), {float(), float(), float()}, integer(), non_neg_integer() | nil) :: map()
  def script_face(c, {tx, ty, tz}, now, ms \\ nil) do
    {x, y, z} = current_position(c, now)

    if x == tx and z == tz do
      c
    else
      yaw = :math.atan2(-(tx - x), -(tz - z))
      pitch = :math.atan2(ty - y, :math.sqrt((tx - x) * (tx - x) + (tz - z) * (tz - z)))
      mode = if abs(pitch) > 0.01, do: [%{type: :set_mode, mode: @mode_free}], else: []

      turn =
        if is_integer(ms) and ms > 0 do
          {yaw0, pitch0, _} = c.entity.rotation || {0.0, 0.0, 0.0}
          # (the shorter way round: the difference of the yaws within half a turn)
          dyaw = :math.atan2(:math.sin(yaw - yaw0), :math.cos(yaw - yaw0))
          rotation_keys({yaw0, pitch0}, {dyaw, pitch - pitch0}, ms)
        else
          %{type: :set_rotation, rotation: {yaw, pitch, 0.0}, blend: true}
        end

      send_commands(c, mode ++ [turn])
      put_in(c.entity.rotation, {yaw, pitch, 0.0})
    end
  end

  @doc """
  Turn a creature where it stands by `radians` of yaw over `ms` (a script's `{:turn, who, radians, ms}`):
  positive turns it left (anticlockwise seen from above), negative right, and a turn may be more than half
  a turn. Rotation keys every 100 ms on the entity clock, as `script_face/4` with a time. A unit turned
  again before the last turn ends starts the new one from where the last was to end, so a script that
  turns it a step at a time keeps it turning without a stop.
  """
  @spec script_turn(map(), number(), pos_integer()) :: map()
  def script_turn(c, radians, ms) when is_integer(ms) and ms > 0 do
    {yaw0, pitch, roll} = c.entity.rotation || {0.0, 0.0, 0.0}
    send_commands(c, [rotation_keys({yaw0, pitch}, {radians / 1, 0.0}, ms)])
    yaw = :math.atan2(:math.sin(yaw0 + radians), :math.cos(yaw0 + radians))
    put_in(c.entity.rotation, {yaw, pitch, roll})
  end

  # Rotation keys every 100 ms from `{yaw, pitch}` by `{dyaw, dpitch}` over `ms`.
  defp rotation_keys({yaw0, pitch0}, {dyaw, dpitch}, ms) do
    clock = BezgelorCore.EntityClock.now()
    steps = max(ceil(ms / 100), 1)

    keys =
      for i <- 0..steps do
        f = i / steps
        {rem(clock + round(f * ms), 0x1_0000_0000), {yaw0 + dyaw * f, pitch0 + dpitch * f, 0.0}}
      end

    %{type: :set_rotation_keys, keys: keys, blend: false}
  end

  @doc """
  Put a creature through the poses of a scene's track (a script's `{:pose, who, samples}`,
  `BezgelorWorld.Script.Scene.samples/4`): `[{ms_from_now, position, look_point}]`, the first at 0. One
  sample puts it there at once. Several are one motion: a path through the positions at the speed that
  takes the time of the last sample, and rotation keys (entity clock) that keep it looking at each
  sample's point on the way, so it moves and turns together. A unit that tilts is in the Free movement mode
  (hovering units: nothing holds it upright).
  """
  @spec script_pose(map(), [{non_neg_integer(), {float(), float(), float()}, {float(), float(), float()}}], integer()) :: map()
  def script_pose(c, samples, now), do: script_pose(c, samples, now, [])

  @doc """
  Put a creature at `position` with the whole `rotation` (`{yaw, pitch, roll}`) at once (`/c place`). A unit
  tipped over (pitch or roll) is put in the Free movement mode first: in the Walk mode the client applies the
  yaw alone.
  """
  @spec place(map(), {float(), float(), float()}, {float(), float(), float()}) :: map()
  def place(c, position, {_yaw, pitch, roll} = rotation) do
    free = if abs(pitch) > 0.001 or abs(roll) > 0.001, do: [%{type: :set_mode, mode: @mode_free}], else: []

    send_commands(c, free ++ [
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: false},
      %{type: :set_rotation, rotation: rotation, blend: false}
    ])

    c |> Map.put(:move, nil) |> then(&%{&1 | entity: %{&1.entity | position: position, rotation: rotation}})
  end

  @doc """
  `script_pose/3`; with `still: true` the unit is carried through the motion: its state is set to none, so it makes no
  movement of its own. With `off_ground: true` it runs through it at the heights given: Move without the ground bit, where
  the client otherwise draws a runner on the ground under it (a leap from a peak).
  """
  def script_pose(c, [{_, position, look}], _now, opts) do
    rotation = look_rotation(position, look, c.entity.rotation)

    # (a carried unit has no state from the first: the same before a motion as after it)
    send_commands(c, free(c, [rotation]) ++ if(opts[:still], do: [%{type: :set_state, state: 0}], else: []) ++ [
      %{type: :set_move_defaults, blend: false},
      %{type: :set_position, position: position, blend: false},
      %{type: :set_rotation, rotation: rotation, blend: false}
    ])

    c |> Map.put(:move, nil) |> carried_mark(opts) |> then(&%{&1 | entity: %{&1.entity | position: position, rotation: rotation}})
  end

  def script_pose(c, [{_, from, _} | _] = samples, now, opts) do
    {ms, to, _} = List.last(samples)
    path = samples |> Enum.map(&elem(&1, 1)) |> Enum.dedup()
    length = path |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> distance(a, b) end) |> Enum.sum()
    clock = BezgelorCore.EntityClock.now()

    {rotations, _} =
      Enum.map_reduce(samples, c.entity.rotation, fn {at, position, look}, last ->
        rotation = look_rotation(position, look, last)
        {{rem(clock + at, 0x1_0000_0000), rotation}, rotation}
      end)

    {_, final} = List.last(rotations)

    travel =
      if length > 0.01 and ms > 0 do
        # (no state flag: not Move, so no run; the client draws it where its path is)
        path_state(opts) ++
          [
            %{type: :set_move_defaults, blend: false},
            %{type: :set_position_path, positions: path, speed: length / (ms / 1000), spline_type: :linear, spline_mode: :one_shot, offset: 0, blend: true}
          ]
      else
        []
      end

    turn =
      if rotations |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() > 1,
        do: [%{type: :set_rotation_keys, keys: rotations, blend: false}],
        else: [%{type: :set_rotation, rotation: final, blend: false}]

    send_commands(c, free(c, Enum.map(rotations, &elem(&1, 1))) ++ travel ++ turn)

    move = %{from: from, to: to, started_at: now, arrives_at: now + ms, posed: true}

    # A motion through more than two points keeps them: on its way the unit is on its path, not on the line from its
    # first point to its last (`current_position/2`; a Steamglider's lap round the Anti-Air Defense Tower).
    move = if length(path) > 2, do: Map.put(move, :points, path), else: move

    c
    |> carried_mark(opts)
    # (`posed`: a creature in combat is not stopped on its way, `posed?/2`)
    |> Map.put(:move, if(travel == [], do: nil, else: move))
    |> then(&%{&1 | entity: %{&1.entity | position: to, rotation: final}})
  end

  @doc """
  Throw a creature to `to` along an arc `flight.height` metres high in `flight.ms`, falling, as NexusForever's forced
  movement throws a unit (`BezgelorProtocol.Teleport.flight_commands/3`; a script's `{:push, who, to, flight: flight}`).
  """
  @spec script_flight(map(), {float(), float(), float()}, map(), integer()) :: map()
  def script_flight(c, to, %{ms: ms} = flight, now) do
    from = current_position(c, now)
    send_commands(c, Teleport.flight_commands(from, to, Map.put(flight, :clock, BezgelorCore.EntityClock.now())))

    c
    |> Map.put(:move, %{from: from, to: to, started_at: now, arrives_at: now + ms, posed: true})
    |> then(&%{&1 | entity: %{&1.entity | position: to}})
  end

  defp path_state(still: true), do: [%{type: :set_state, state: 0}]
  defp path_state(off_ground: true), do: [%{type: :set_state, state: 0x0002}]
  defp path_state(_opts), do: []

  # (a carried unit is marked: who sees it later is told that it is held where it is, `CreatureView.packets_for/1`)
  defp carried_mark(c, opts), do: if(opts[:still], do: Map.put(c, :still, true), else: c)

  # A unit that tilts (or has, in this scene) is in the Free mode; one that stays upright keeps its own (a walker
  # standing on the floor).
  defp free(c, rotations) do
    tilted? = Enum.any?(rotations ++ [c.entity.rotation || {0.0, 0.0, 0.0}], fn {_, pitch, _} -> abs(pitch) > 0.01 end)
    if tilted?, do: [%{type: :set_mode, mode: @mode_free}], else: []
  end

  # The rotation that looks from a position at a point: forward is -Z at yaw 0, the pitch is the angle above
  # the horizontal; straight above or below, the yaw it had.
  defp look_rotation({x, y, z}, {tx, ty, tz}, last) do
    flat = :math.sqrt((tx - x) * (tx - x) + (tz - z) * (tz - z))
    yaw = if flat < 0.001, do: elem(last || {0.0, 0.0, 0.0}, 0), else: :math.atan2(-(tx - x), -(tz - z))
    {yaw, :math.atan2(ty - y, max(flat, 0.001)), 0.0}
  end

  @doc """
  A creature a script moved about is an ordinary one again where it is (a script's `{:settle, who}`): its state the
  client's default (on the ground), nothing holding it, and that place its home.
  """
  @spec script_settle(map(), integer()) :: map()
  def script_settle(c, _now) do
    # (where its last motion ends: a motion that has a moment left to run is not cut short of its end)
    position = c.entity.position

    send_commands(
      c,
      CreatureMovement.stop_commands(position, ServerEntityCreate.walk_mode(c, [position]))
    )

    c
    |> Map.put(:move, nil)
    |> Map.delete(:still)
    |> Map.delete(:leash_position)
    |> Map.put(:spawn_position, position)
    |> then(&%{&1 | entity: %{&1.entity | position: position}})
  end

  # A shorter move than this (metres) is made at once: a row of a few centimetres over seconds (Aerial
  # Bombardment 47858: 0.1 m in 3750 ms) holds the creature nowhere.
  @carried_at_least 0.5

  @doc """
  Its own spell moves the creature to `to` in `ms` milliseconds (a ForcedMove row with a time, dataBits03:
  Resounding Charge 53416, 30 m in 2 s): along the line, at an even pace, facing as it does. Until it arrives
  it does nothing of its own (`posed?/2`); a crowd control that holds it stops it on the way (`stop_held/2`).
  `:at_once` when it is there already, or as good as.
  """
  @spec carried(map(), {number(), number(), number()}, pos_integer(), integer()) ::
          map() | :at_once
  def carried(c, to, ms, now) do
    if distance(current_position(c, now), to) < @carried_at_least do
      :at_once
    else
      c = held(c, now)
      from = current_position(c, now)
      mode = ServerEntityCreate.walk_mode(c, [from, to])
      send_commands(c, CreatureMovement.carry_commands(from, to, ms, mode))

      move = %{
        from: from,
        to: to,
        started_at: now,
        arrives_at: now + ms,
        posed: true,
        carried: true
      }

      # Like a chase leg's, the entity's position is where the move ends.
      c |> Map.put(:move, move) |> then(&%{&1 | entity: %{&1.entity | position: to}})
    end
  end

  @doc "Stop a moving creature where it is now (a script's `{:stop, who}`)."
  @spec script_stop(map(), integer()) :: map()
  def script_stop(c, now), do: held(c, now)

  @doc "Stand still for `ms` on its patrol, then walk on (a script's `{:pause_patrol, who, ms}`)."
  @spec script_pause_patrol(map(), integer(), non_neg_integer()) :: map()
  def script_pause_patrol(%{ai: %{state: state, patrol_enabled: true}} = c, now, ms) when state in [:idle, :patrol] do
    position = current_position(c, now)

    send_commands(
      c,
      CreatureMovement.stop_commands(position, ServerEntityCreate.walk_mode(c, [position]))
    )

    entity = %{c.entity | position: position, rotation: way_ahead(c, position, now)}
    %{Map.put(c, :move, nil) | ai: AI.pause_patrol(c.ai, now, ms), entity: entity}
  end

  def script_pause_patrol(c, _now, _ms), do: c

  # The way it walks at `now`, for who comes into view while it stands: the clients that saw it walk keep that facing by
  # themselves, and a patrol leaves the entity's rotation as it was spawned.
  defp way_ahead(c, {x, _, z}, now) do
    {ax, _, az} = current_position(c, now + 100)

    if abs(ax - x) > 0.001 or abs(az - z) > 0.001,
      do: {:math.atan2(-(ax - x), -(az - z)), 0.0, 0.0},
      else: c.entity.rotation
  end

  # A tethered creature (CCState 20, Spell.Tether) goes no farther than its tether's length from
  # the anchor: the leg ends at the circle, and a leg that would not move it is no leg.
  defp move(c, from, to, speed, now, over \\ nil) do
    case Tether.active(Map.get(c, :auras), now) do
      nil ->
        leg(c, from, to, speed, now, over)

      tether ->
        to = Tether.clamp(to, tether)

        if distance(from, to) < @tether_min_leg,
          do: hold(c, from),
          else: leg(c, from, to, speed, now)
    end
  end

  defp hold(c, position) do
    case Map.get(c, :move) do
      nil ->
        c

      _ ->
        send_commands(
          c,
          CreatureMovement.stop_commands(position, ServerEntityCreate.walk_mode(c, [position]))
        )

        c |> Map.put(:move, nil) |> then(&%{&1 | entity: %{&1.entity | position: position}})
    end
  end

  defp leg(c, from, to, speed, now, over \\ nil) do
    path =
      case over do
        {:points, points} -> points
        {world_id, target} -> ChaseTerrain.path(world_id, from, to, target)
        nil -> [from, to]
      end

    # (The way home ends on the prop of one that walks there: with the ground bit it would go through the prop and come up at the end.)
    # (One that swims goes home as the way is: in the water, or over land.)
    points = if c.ai.state == :evade and not ServerEntityCreate.swims?(c), do: nil, else: path

    mode = ServerEntityCreate.walk_mode(c, points)
    send_commands(c, CreatureMovement.path_commands(path, speed, mode))

    finish = List.last(path)
    duration = trunc(path_length(path) / speed * 1000)
    # (the mode it was sent in goes to who comes into view on the way: `BezgelorProtocol.CreatureView`)
    move = %{from: from, to: finish, started_at: now, arrives_at: now + duration, mode: mode}
    # A lifted leg, and a way round, keep their points (`current_position/2`) and the end asked for (`off/2`).
    move = if path == [from, to], do: move, else: Map.merge(move, %{points: path, aim: to})

    c
    |> Map.put(:move, move)
    # Like patrols, the entity's position is where the leg ends.
    |> then(&%{&1 | entity: %{&1.entity | position: finish}})
  end

  defp path_length([a, b | rest]), do: distance(a, b) + path_length([b | rest])
  defp path_length(_), do: 0.0

  # The point `left` metres along a path.
  defp along([a, b | rest], left) do
    length = distance(a, b)

    cond do
      left > length -> along([b | rest], left - length)
      length < 0.001 -> b
      true -> lerp(a, b, left / length)
    end
  end

  defp along([last], _left), do: last

  @doc """
  Where a creature is now: along its combat movement, else its patrol or
  wander, else its entity position.
  """
  @spec current_position(map(), integer()) :: {float(), float(), float()}
  def current_position(c, now) do
    case Map.get(c, :move) do
      %{from: from, to: to, started_at: started, arrives_at: arrives} = leg ->
        cond do
          now >= arrives or arrives <= started -> to
          points = Map.get(leg, :points) -> along(points, path_length(points) * (now - started) / (arrives - started))
          true -> lerp(from, to, (now - started) / (arrives - started))
        end

      nil ->
        AI.current_position(c.ai, now) || c.entity.position
    end
  end

  # -- the creature's combat profile ------------------------------------------------

  # Auto-attack spell, its reach and pace, run speed and hit radius; cached.
  defp ore_wurm?(c), do: Map.has_key?(Map.get(c, :spawn_def) || %{}, :ore_wurm)

  # An ore wurm opens its fight with its opener (Zone.OreWurms.opener/1: Undermine, Epicenter for the
  # Iron Wurm), ready #{@opener_ms} ms after it came up: cast at once, 0.2 s after it spawned, the
  # player's client had not shown the wurm yet and saw no Undermine (a community tester,
  # 2026-12-15). Its other abilities keep their first wait.
  @opener_ms 1_500
  defp opener(c, ready, now) do
    with true <- ore_wurm?(c),
         id when is_integer(id) <- BezgelorWorld.Zone.OreWurms.opener(c.entity.creature_id),
         true <- Map.has_key?(ready, id) do
      Map.put(ready, id, now + @opener_ms)
    else
      # (Any other creature: the ability recordings show it begin with, if its record names one.)
      _ -> CreatureAbilityRotation.opening(ready, BezgelorData.CreatureAbilities.opens(c.entity.creature_id), now)
    end
  end

  defp ore_wurm_range(c, range) do
    if ore_wurm?(c),
      do: max(range - Unit.hit_radius(c.entity.creature_id) - 1.0, 5.0),
      else: range
  end

  defp profile(%{profile: profile}), do: profile

  defp profile(c) do
    model_info = model_info_id(c.entity.creature_id)

    # 0: an object, which never fights. An Engineer bot has its own attack
    # (Zone.Pets.pet_attack/1). A training dummy has none, and is no object: a hit starts its fight.
    auto_attack =
      cond do
        training_dummy?(c) ->
          nil

        pet_attack = Map.get(c, :pet_attack) ->
          pet_attack

        model_info ->
          model_info_attack(model_info, c.entity.creature_id, Map.get(c.entity, :display_info))

        true ->
          appearance_attack(c)
      end

    spell4_id = if is_integer(auto_attack) and auto_attack > 0, do: auto_attack

    {range, interval} =
      case spell4_id && Store.get(:spells, spell4_id) do
        {:ok, spell} ->
          {(spell.max_range || 5.0) / 1,
           case Store.get_spell_cooldown_time(spell.global_cooldown_id) do
             ms when is_integer(ms) and ms > 0 -> ms
             _ -> @default_attack_interval
           end}

        _ ->
          {5.0, @default_attack_interval}
      end

    %{
      spell4_id: spell4_id,
      attacks: attacks(spell4_id),
      object?: auto_attack == 0,
      flyer?: CorpseFall.flyer?(c.entity.creature_id),
      # An ore wurm's Slam (30015) reaches 35 m in the client's tables: 35 m from where it stands to the
      # player, its own body and theirs included, not 35 m from the edge of its body (Zone.OreWurms; a
      # community tester saw it hit from 60 m, and ranged players must still be hit).
      range: ore_wurm_range(c, range),
      # A pet whose tooltip says its pace keeps it (Zone.Pets.attack_interval/1, summon_interval/1).
      interval: Map.get(c, :pet_attack_interval) || max(interval, @min_attack_interval),
      run_speed: (model_info && Store.get_model_run_speed(model_info)) || @default_run_speed,
      # What Unit.from_creature/1 gives it, without building the whole unit.
      hit_radius: Unit.hit_radius(c.entity.creature_id)
    }
  end

  # The attack of a creature whose Creature2 row names no model info (creature2ModelInfoId 0,
  # 19,182 rows): that of the model its appearance draws, the Creature2DisplayInfo it was
  # spawned with, else the first of its display group. An object's model gives 0. A creature
  # that can't be fought gets none (nil). nil too without a row or the extracted table.
  defp appearance_attack(c) do
    attack = drawn_attack(c.entity.creature_id, Map.get(c.entity, :display_info))

    cond do
      # A summoned unit drawn as an object (a fetish) still joins its summoner's fight and
      # casts: it gets no swing, and is not made an object.
      attack == 0 and Map.has_key?(Map.get(c, :spawn_def) || %{}, :summon) -> nil
      attack in [0, nil] or fightable?(c) -> attack
      true -> nil
    end
  end

  # The attack of the model a creature with no model info is drawn with: 0 for an object's, nil when there is none to know.
  defp drawn_attack(id, display_info) do
    with true <- is_integer(id),
         {:ok, %{model_info_id: 0} = row} <- Store.get(:creatures, id),
         display = appearance(display_info, row),
         attack when is_integer(attack) <- Store.get_display_auto_attack(display) do
      if attack == 0, do: 0, else: playable_attack(attack, id, display)
    else
      _ -> nil
    end
  end

  defp appearance(display, _row) when is_integer(display) and display > 0, do: display
  defp appearance(_display, row), do: Store.display_info_for_group(Map.get(row, :display_group_id) || 0)

  # Friendly to neither player faction (hostile or neutral to both), or a unit some content
  # asks to be killed. A unit of one side (townspeople, janitors, shoppers, wounded and caged
  # characters: friendly to its own side's players, hostile to the other's) gets no swing, nor
  # does a unit friendly to both (a hazard, an ally), unless it is a guard (`guard_of_one_side?/2`).
  defp fightable?(creature_state) do
    {faction, _} = ServerEntityCreate.creature_factions(creature_state)

    Enum.all?(@player_factions, &(Faction.disposition(faction, &1) != :friendly)) or
      Faction.kill_target?(creature_state.entity.creature_id) or
      guard_of_one_side?(creature_state, faction)
  end

  # A guard of one side: holds a weapon (Creature2.itemIdDisplayItemRight), is of grunt rank or above
  # (Creature2Difficulty) and has no service role. It attacks the other side's players on sight (owner
  # decision, issue 1015). Armed fodder and minions are mostly civilians, and unarmed elites mostly
  # holograms, registrars and story characters, so neither is enough (docs/design/designed-values.md,
  # "Creatures with no model info"). The few armed civilians left are on `SceneProps.passive?/1`.
  @guard_ranks [:grunt, :challenger, :superior, :prime]

  defp guard_of_one_side?(creature_state, faction) do
    id = creature_state.entity.creature_id

    is_integer(id) and one_side?(faction) and armed?(id) and guard_rank?(id) and not service_role?(id)
  end

  defp armed?(id) do
    case Store.get_creature_full(id) do
      {:ok, %{itemIdDisplayItemRight: item}} when is_integer(item) -> item > 0
      _ -> false
    end
  end

  defp guard_rank?(id) do
    case Store.get(:creatures, id) do
      {:ok, %{difficulty_id: difficulty}} ->
        elem(Profile.rank_group(difficulty), 0) in @guard_ranks

      _ ->
        false
    end
  end

  defp service_role?(id) do
    Faction.service_npc?(%{creature_id: id}) or Taxi.vendor_node(id) != nil or
      BindPoint.for_creature(id) != nil or Tradeskills.trainer?(id) or Bank.banker?(id)
  end

  # Its abilities (Zone.CreatureAbilityRotation), looked up once, when it first fights
  # (`entered_combat/2` caches the profile); [] for an object or a pet. A kit's abilities, which
  # others like it are known to cast, only come on top of a swing: a unit with nothing to hit with
  # stays passive (`no_attack?/2`, owner decision, 2026-12-05).
  defp with_abilities(profile, c) do
    source = CreatureAbilities.source(c.entity.creature_id)

    profile =
      Map.put_new_lazy(profile, :abilities, fn ->
        if profile.object? or Map.has_key?(c, :pet_attack) or (profile.attacks == [] and source == :kit),
          do: [],
          else: CreatureAbilityRotation.for_creature(c.entity.creature_id, profile.attacks)
      end)
      |> then(&Map.put(&1, :cones, {TelegraphRows.cone_ends(&1.attacks), TelegraphRows.cone_ends(for(a <- &1.abilities, do: a.spell4_id))}))

    if source in [:kit, :page],
      do: Map.put(profile, :kit, if(prime?(c.entity.creature_id), do: 1, else: 0)),
      else: profile
  end

  defp prime?(id) do
    case Store.get(:creatures, id) do
      {:ok, %{difficulty_id: difficulty}} -> elem(Profile.rank_group(difficulty), 0) == :prime
      _ -> false
    end
  end

  @doc """
  The spells a Creature2 with a model info swings with when it isn't a pet: its model's
  auto-attack (`model_attack/2`), or in its place one the model it is drawn with can show (`shown_attack/3`) or one
  picked by what it holds or by its empty hands (`playable_attack/3`), and that attack's "#2", if there is one; [] for
  an object or a creature with no model info (whose attack depends on the spawn's appearance, `appearance_attack/1`).
  """
  @spec auto_attacks(non_neg_integer(), non_neg_integer() | nil) :: [non_neg_integer()]
  def auto_attacks(creature_id, display_info \\ nil) do
    case model_info_id(creature_id) do
      nil ->
        []

      model_info ->
        model_info
        |> model_info_attack(creature_id, display_info)
        |> attacks()
    end
  end

  @doc """
  `auto_attacks/2`, and for a creature with no model info those of the model it is drawn with, as it fights with them
  (`appearance_attack/1`). Whether such a creature fights at all is not asked here.
  """
  @spec swings(non_neg_integer(), non_neg_integer() | nil) :: [non_neg_integer()]
  def swings(creature_id, display_info) do
    if model_info_id(creature_id),
      do: auto_attacks(creature_id, display_info),
      else: creature_id |> drawn_attack(display_info) |> attacks()
  end

  # The auto-attack of a creature's model (`Store.get_creature_auto_attack/1`). A model the
  # extracted table makes an object (0: a prop, an effect, a structure) gives way to the
  # auto-attack the creature's own reference ability list names (`BezgelorData.CreatureAbilities`:
  # retail captures or its archived Jabbithole page), if it names one: turrets are drawn with
  # prop models and fire. The Levian Bay Exile Turret (25993, model 5207 in Art\Prop) lists
  # "Turret - Auto-Attack - Tier 1" (23121) and never fought (issue 1065). Not the invisible
  # model's units (a spell's or a facility's unit): their lists name their boss's attacks.
  # Designed (docs/design/designed-values.md, Combat: creatures).
  @invisible_family "invisible"
  defp model_attack(model_info, creature_id) do
    case Store.get(:creature_auto_attacks, model_info) do
      {:ok, %{spell4Id: 0} = row} ->
        if Map.get(row, :family) == @invisible_family,
          do: 0,
          else: listed_auto_attack(creature_id) || 0

      {:ok, %{spell4Id: id}} ->
        id

      :error ->
        nil
    end
  end

  # The first auto-attack in a creature's reference ability list, or nil.
  defp listed_auto_attack(creature_id) do
    creature_id
    |> BezgelorData.CreatureAbilities.spell_ids()
    |> Enum.find(fn id ->
      case Store.get(:spells, id) do
        {:ok, %{description: d}} when is_binary(d) -> d =~ ~r/auto.?attack/i
        _ -> false
      end
    end)
  end

  # The shared humanoid attacks (tools/tbl_extractor SHARED_WEAPON_AUTO_ATTACKS): what the extraction gives a
  # humanoid model, whatever its creature holds.
  @one_handed 5960
  @two_handed 32_867
  @pistols 27_545
  @rifle 2764
  @unarmed 5649
  @claws 2605
  @shared_humanoid_attacks [@one_handed, @two_handed, @pistols, @rifle, @unarmed, @claws]
  @osun_hammer 28_998
  @staff 34_062
  @melee_staff 30_756
  @shock_paddles 33_432
  # "Osun Male/Ikthian Triton Guard 2H Polearm", and the models it is made for. A polearm and a staff are one kind of item
  # (50): on other models `held_attack/3` gives a holder of one the ranged staff attack, or the melee one when its own list
  # names that and not the ranged one; a model that cannot play it takes a swing (`ways/1`).
  @polearm 35_385
  @polearm_models ["osun_m.m3", "ikthian_tritonguard.m3"]
  # The attack of each kind of weapon (Item2Type) a creature can hold: the one the archived ability lists of the
  # creatures with such a weapon have (`BezgelorData.CreatureAbilities`; docs/design/designed-values.md). No list names a
  # shared attack for 47, which takes that of 59: the client gives both the same animations.
  @held_attacks %{
    47 => @one_handed,
    59 => @one_handed,
    # greatswords and hammers; the hammers of the Osun and the Triton Guards
    51 => @two_handed,
    52 => @osun_hammer,
    # scythes (staves and polearms, 50: `held_attack/3`)
    78 => @staff,
    # rifles, heavy guns
    49 => @rifle,
    204 => @rifle,
    45 => @pistols,
    48 => @claws,
    348 => @claws,
    79 => @shock_paddles
  }
  # What a model that has no animation for its weapon's attack does with it instead, the nearest first.
  @other_gun [@rifle, @pistols]
  @other_swing [@two_handed, @one_handed, @unarmed]

  # A shared humanoid attack gives way to the one that goes with what the creature holds (`Store.held_weapon/1`), its
  # fists when that is nothing: the first its model has an animation for. (The 1H Sword attack on the Crash Survivors
  # and the Granok Mercenaries never showed although their hits landed, player report 2026-12-02; a 2H swing on empty
  # hands showed a sword that wasn't there, report of the same day; a punch from somebody armed takes the weapon out of
  # their hand.) A model with none, and a family's own attack, are left as they are. Designed.
  defp playable_attack(spell4_id, creature_id, display_info) when spell4_id in @shared_humanoid_attacks do
    {type, weapon} = Store.held_weapon(creature_id) || {nil, 0}

    case Store.display_model(display_info) do
      {model, _} ->
        Enum.find(
          type |> held_attack(creature_id, model) |> ways(),
          spell4_id,
          &Store.model_plays?(model, Store.spell_sequence(&1, weapon))
        )

      # (an appearance we do not know)
      nil ->
        held_attack(type, creature_id, nil) || spell4_id
    end
  end

  defp playable_attack(spell4_id, _creature_id, _display_info), do: spell4_id

  defp held_attack(50, creature_id, model) do
    cond do
      Store.model_file(model) in @polearm_models -> @polearm
      melee_staff?(BezgelorData.CreatureAbilities.spell_ids(creature_id)) -> @melee_staff
      true -> @staff
    end
  end

  defp held_attack(type, _creature_id, _model), do: Map.get(@held_attacks, type)

  defp melee_staff?(listed), do: @melee_staff in listed and @staff not in listed

  defp ways(nil), do: [@unarmed | @shared_humanoid_attacks]
  defp ways(gun) when gun in @other_gun, do: [gun | @other_gun] ++ @other_swing
  defp ways(held), do: [held | @other_swing]

  defp attacks(spell4_id) when is_integer(spell4_id) and spell4_id > 0,
    do: [spell4_id | List.wrap(second_attack(spell4_id))]

  defp attacks(_spell4_id), do: []

  # Creature2 id => the attack it keeps whatever its model and its drawn model have. The Coldburrow Xenobreeder (the
  # Skug's) and the Mindbreak Spotter (the humanoids' claws) would come to the Skeech's 3824 and the Probebot's 65736,
  # which hit 1.8 times as hard, and the Spotter's from 15 m. Held until a recording shows how they fight.
  # Designed (docs/design/designed-values.md, Combat: creatures).
  @kept_attacks %{36_884 => 33_249, 41_503 => 2605}

  # The attack of a creature with a model info, drawn with `display_info`: its model's (`model_attack/2`), or one
  # the drawn model shows in its place (`shown_attack/3`); a shared humanoid attack can then give way to the one for
  # what the creature holds (`playable_attack/3`). The one choice the fight (`profile/1`) and `auto_attacks/2` both make.
  defp model_info_attack(_model_info, creature_id, _display_info) when is_map_key(@kept_attacks, creature_id),
    do: @kept_attacks[creature_id]

  defp model_info_attack(model_info, creature_id, display_info) do
    model_info
    |> model_attack(creature_id)
    |> shown_attack(creature_id, display_info)
    |> playable_attack(creature_id, display_info)
  end

  # A creature can be drawn with another model than its model info names: the Levian Longsnout has a Jelibolli's model
  # info and is drawn as a Longsnout, the Exile Shatterbot an Aggressor's and is drawn as a mining bot. An attack the
  # drawn model has no animation for gives way to the one of that model's own family, else to a humanoid's it can play,
  # the one for what the creature holds first (`playable_attack/3`); with neither, and on a model we know nothing of, it
  # stays. An attack that is the drawn model's own is left as it is.
  # Designed (docs/design/designed-values.md, Combat: creatures).
  defp shown_attack(spell4_id, creature_id, display_info) when is_integer(spell4_id) and spell4_id > 0 do
    {_type, weapon} = Store.held_weapon(creature_id) || {nil, 0}
    plays? = &Store.model_plays?(&1, Store.spell_sequence(&2, weapon))

    with {model, _} <- Store.display_model(display_info),
         own when own != spell4_id <- Store.get_display_auto_attack(display_info),
         false <- plays?.(model, spell4_id) do
      Enum.find(
        [own, playable_attack(@unarmed, creature_id, display_info)],
        spell4_id,
        &(is_integer(&1) and &1 > 0 and plays?.(model, &1))
      )
    else
      _ -> spell4_id
    end
  end

  defp shown_attack(spell4_id, _creature_id, _display_info), do: spell4_id

  # "... Auto-Attack #2 ..." for an "... Auto-Attack #1 ..." spell, if it exists.
  defp second_attack(spell4_id) do
    with {:ok, %{description: description}} when is_binary(description) <- Store.get(:spells, spell4_id),
         true <- String.contains?(description, "#1") do
      wanted = String.replace(description, "#1", "#2")

      Enum.find_value(spells_by_description(), fn {d, id} -> if d == wanted, do: id end)
    else
      _ -> nil
    end
  end

  @doc "Read the Spell4 table's auto-attack descriptions now, not at the first creature that swings twice."
  @spec warm() :: :ok
  def warm do
    spells_by_description()
    :ok
  end

  defp spells_by_description do
    case :persistent_term.get({__MODULE__, :auto_attack_descriptions}, nil) do
      nil ->
        index =
          for spell <- Store.list(:spells),
              is_binary(Map.get(spell, :description)),
              String.contains?(spell.description, "Auto-Attack #2"),
              do: {spell.description, spell.id}

        :persistent_term.put({__MODULE__, :auto_attack_descriptions}, index)
        index

      index ->
        index
    end
  end

  defp model_info_id(nil), do: nil

  defp model_info_id(creature_id) do
    case Store.get(:creatures, creature_id) do
      {:ok, %{model_info_id: id}} when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  # -- helpers ----------------------------------------------------------------------

  defp guid(c), do: c.entity.guid

  defp send_to_viewers(c, %module{} = packet) do
    data = encode(packet)
    Enum.each(CreatureViewers.viewers(guid(c)), &Connection.send_packet(&1, module.opcode(), data))
  end

  defp send_to(nil, _packet), do: :ok
  defp send_to(connection, %module{} = packet),
    do: Connection.send_packet(connection, module.opcode(), encode(packet))

  defp send_commands(c, commands) do
    case {CreatureViewers.viewers(guid(c)), unturned(c, commands)} do
      {[], _} ->
        :ok

      {_, []} ->
        :ok

      {viewers, commands} ->
        data = CreatureMovement.encode(guid(c), commands)
        Enum.each(viewers, &Connection.send_packet(&1, :server_entity_command, data))
    end
  end

  # A turret (EntityType 13) is never sent a turn. The client aims a turret itself: a unit of
  # entity type 13 (unit +0x80 == 0xd, with its model's aim feature: 0x140467f50 sets +0x135c)
  # keeps an aim vector (+0x1360) at its target unit (+0x108), held while it has a telegraph up
  # (0x14045ae10) or is held by crowd control (0x14045e6d0), and draws its telegraphs along that
  # aim (0x14054b1b0 -> 0x1405b42d0: atan2(-aim.x, -aim.z), clamped round the body's heading by its
  # aim yaw constraint). Once the body has turned away from the facing the aim started from, the
  # aim is reset to the body's +Z row (+0x1140), which points behind it, and stays there
  # (0x14046cdc0, the +0x1354 branch). The SetRotationFaceUnit sent when it took a player on, and
  # the SetRotation of a held cast, did exactly that: the Sim-Turrets drew their line straight away
  # from the player they were firing at.
  @entity_type_turret 13

  # Aboard a platform a unit is moved and turned by it alone (`Zone.Platforms.board/5`): its places are relative to it, a
  # command here would be the world's.
  defp unturned(%{aboard: _}, _commands), do: []

  # A creature whose script fixed its facing (`fixed_facing`) is not turned either, by any path.
  defp unturned(c, commands) do
    if get_in(c, [Access.key(:spawn_def, %{}), :entity_type]) == @entity_type_turret or fixed_facing?(c),
      do: Enum.reject(commands, &(&1.type in [:set_rotation, :set_rotation_face_unit])),
      else: commands
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # A flyer's leash is measured over the ground, as its aggro is (`aggro_choose/5`): it fights at its target's height, and
  # the way down from where it flew is not a chase (Shadowfall, 51503, flies up to 59 m up; GitHub #1222).
  defp past_leash?(c, position, leash) do
    range = leash_range(c)

    distance(position, leash) > range and
      (not flyer?(c) or ground_distance(position, leash) > range)
  end

  defp ground_distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))

  defp flyer?(%{entity: %{creature_id: id}}) when is_integer(id), do: BezgelorWorld.Zone.CorpseFall.flyer?(id)
  defp flyer?(_creature_state), do: false

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end

  # Is a swing's attacker level with its target? Only attacks of #{8.0} m or less are swings; a
  # ranged attack is held to its 3-D reach alone.
  defp level?(%{range: range}, {_, y1, _}, {_, y2, _}) when range <= @melee_range, do: abs(y1 - y2) <= @swing_band
  defp level?(_profile, _from, _to), do: true

  # The point `d` from `from` along the ground toward `to`, at `from`'s height: where a flyer
  # stands to swing at a target (`from`), beside it and not above it.
  defp level_toward({fx, fy, fz}, {tx, _ty, tz}, d) do
    h = :math.sqrt((tx - fx) * (tx - fx) + (tz - fz) * (tz - fz))

    if h < 0.001,
      do: {fx + d, fy, fz},
      else: {fx + (tx - fx) / h * d, fy, fz + (tz - fz) / h * d}
  end

  # The point `d` from `from` toward `to` (or `from` itself if they coincide).
  defp toward({fx, fy, fz} = from, {tx, ty, tz} = to, d) do
    length = distance(from, to)

    if length < 0.001,
      do: from,
      else: {fx + (tx - fx) / length * d, fy + (ty - fy) / length * d, fz + (tz - fz) / length * d}
  end

  defp lerp({x1, y1, z1}, {x2, y2, z2}, t),
    do: {x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, z1 + (z2 - z1) * t}
end
