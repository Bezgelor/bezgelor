defmodule BezgelorWorld.Script.Actions do
  @moduledoc """
  The action vocabulary: what a script hook can ask its zone to do. The zone
  carries actions out in order (`BezgelorWorld.Zone.ScriptHooks`), after the
  hook returns; actions that cause hooks (a spawn loads the new creature's
  scripts, a despawn unloads them, a signal calls another script) run those
  hooks in turn, up to a nesting depth of #{8}.

  ## Who

  Actions that act on units take a reference:

    * `:self` - the script's owner creature
    * a unit id (integer)
    * `:target` - the owner's current target
    * `{:spawned, tag}` - every creature this script spawned with that tag
    * `{:creature_id, id}` - every live creature of a Creature2 id in the zone
    * `{:alive, ref}` - the units of `ref` that are not dead (a corpse is left to decay: a creature killed by the hit that ended the
      script's work has not run its death hooks yet, and a `:despawn` would lose them)
    * `:players` - every player in the zone; `{:players_in_range, r}` - live
      players within `r` of the owner

  Text is a string or `{:text_id, id}` (a localized text from the client's
  tables, English), or a list of those (one is picked at random each time).
  `:say` and `:yell` also take `{:line, id}`: the client looks the text up itself
  (ServerStoryTextUnit), in its own language, with the line's voice-over and the
  visual a `$(self.visual=...)` token names. `:say` and `:yell` do not reach a player the
  unit is kept from: another player when it was spawned for one (`only_for`), or a player whose
  client is not sent it (a visibility gate, a unit used up or held back by the zone, a script's
  `:hide_from`). Who says either can be a player: every player in range hears it. A string or a
  `{:text_id, id}` is sent with the player's own name.

  ## Talk

    * `{:say, who, text}` - NPCSay (ChatChannelType 20) to players within 155
      units (NF `WorldEntity.NpcSay`)
    * `{:yell, who, text}` - NPCYell (21) to players within 310 units (NF `NpcYell`)
    * `{:whisper, who, player, text}` - NPCWhisper (22) to one player
    * `{:emote, who, emote_id}` - an animated emote (ServerEmote, Emotes.tbl id)
    * `{:emote, who, emote_id, :silent}` - the same animation without the emote's line in the chat

  ## Creatures

    * `{:spawn, creature_id, where, opts}` - `where` is `{x, y, z}`, `:self`
      (the owner's position) or `{:around, who, radius}` (spread on a circle;
      `{:around, who, radius, angle}` turns the circle by `angle` radians);
      opts: `tag:` (for `{:spawned, tag}`), `count:`, `yaw:`, `faction:`,
      `level:`, `aggro: true` (attacks the owner's target or the nearest
      player), `door: true` (spawned as a Door entity, closed), `entity_type:`,
      `display_info:`, `outfit_info:` (as a world capture has them),
      `corpse_ms:` (how long its body lies there, where that is not the usual time),
      `active_prop_id:` (the prop of the client's map the unit stands for: a
      door's gate), `socket_id:` (the plot of a residence it belongs to, a plug unit's own
      `Context` view has it: some units are offered to the residence's owner only), `stand_state:` (the pose sent whenever the unit comes into view),
      `wears: outfit_id` (it comes in with that Creature2OutfitInfo over its own look, until it dies: the squirg on a
      soldier's head), `keep_height: true` (keep the supplied height on creation instead of settling
      onto terrain), `floor:` (the height of the floor it is spawned
      on, for the fall of a flyer's corpse, `Zone.CorpseFall`), `floor_plan:` (the floors and stairs of its place, `BezgelorCore.FloorPlan`:
      it runs over them, not through a deck, after a target and home again, and walks a `:patrol` over them), `leash:` (it gives up that far from where the
      fight began, whatever its encounter's `leash_range`), `yields_at: pct` (it never dies: the hit that leaves it below that share of its health, or
      would kill it, ends its fight where it stands, nobody can hurt it any more, and the map's scripts hear
      `on_unit_yield`), `loot: true` (a creature script's spawn is its owner's add
      and drops no loot without it; a map script's drops, unless it says `loot: false`),
      `experience: false` (its kill gives no experience; quests, challenges and
      achievements still count it), `credit: false` (its kill counts for nothing: no loot, no experience,
      no quest, challenge, path or achievement), `experience: n` (the first n of its creature give theirs in one run of the
      instance, though they are a boss's adds: `BezgelorWorld.Zone.Loot.add_experience/2`), `gated: true` (a player whose
      quest log does not meet its creature's gate, `Zone.VisibilityGates.gate/1`, is not sent it; without such a gate everybody is),
      `fight_of: guid` (who fights it takes part in that creature's fight, as with an add it called itself; also a flag
      for `:set_flags`, for a unit that stood there before: `BezgelorWorld.Zone.Creatures.part_in_callers_fight/3`),
      `training_dummy: true` (it is only hit: it never fights back, turns or gives
      anything, `BezgelorWorld.Zone.CreatureCombat.training_dummy?/1`),
      `keeps_wounds: true` (it runs home from a fight without being healed there),
      `undying: true` (it takes hits as any other unit and keeps the last point of its health: the ship of
      `BezgelorWorld.Scripts.LightTheSky`),
      `rail: spline_id` (with `entity_type: 11`: a platform that runs that spline of the client's once and stands at its
      end; `rail: {spline_id, :back_and_forth}`: to its end and back, on and on), `aboard: who` (rides on such a platform; `where` and `yaw:` are then relative to it). The
      creature's own scripts load. `stats_of:` a unit id, or a list of Creature2 ids (the first that stands
      in the zone): it casts with that creature's offensive stats (a boss's blades a map script throws). `inherit_stats:
      true`: with those of the creature whose script spawns it, unless the client gives the unit a rank of its own.
    * `{:halt_platform, who}` - a platform spawned with `rail:` stops where it is (`Zone.Platforms`)
    * `{:plug, %{socket_id: s, plug_id: p, flags: f, area: {x0, z0, x1, z1}}}` - a plug (a rectangle of props and ground the
      client keeps outside the map, World type 4) is laid on a WorldSocket of the zone for every player near, in
      place of one a script laid there before; `{:unplug, socket_id}` takes it away (`Zone.LiveEventPlugs`)
    * `{:despawn, who}` - removed for everyone (ServerEntityDestroy); its
      scripts unload
    * `{:clear_corpse, who}` - a dead creature's body leaves at once, for everyone; its respawn stays as it
      was (a killed Cankertail, whose body another unit takes the place of:
      `BezgelorWorld.Scripts.RiggedCankertails`); nothing for a living one
    * `{:cast, who, spell4_id, target}` - the creature casts a spell through
      the spell pipeline (`target`: a unit id, `:target`, `:self`, or a
      reference); it faces the target, and stands still for the cast time and
      channel (no auto-attack, no chase). `{:cast, who, spell4_id, target, opts}` with `spared:` (unit ids
      its telegraphs do not take), `strikes:` (Creature2 ids: its telegraphs take those creatures and no one else,
      looked at when each execution lands; its proxies are not told) and `flat: true` (its telegraphs
      measure only the ground they cover, not height)
      and `repeat_ms:` (its last execution runs again every `repeat_ms` until the unit goes: one cast held on;
      with `quiet_repeats: true` a repeat that strikes nobody sends no ServerSpellGo)
      and `every_area: true` (each of its hit areas takes the units inside it, also areas of identical geometry)
      and `hold_facing: true` (it keeps the facing it has until the cast is done, as for a telegraphed cast) or
      `hold_facing: {x, y, z}` (it turns to look at the point and holds that) and `target_visuals: false` (its Go leaves
      0x4 off the other units' TargetInfos, so the client plays no hit reaction or impact of it on them: a marker cast
      at a player, Iruki's Meteor Fire circle) and `draw_telegraphs: false` (its Start and Go name no
      TelegraphPositions, so the client draws none of the rows it places only there; they still select its targets:
      a Bomb-O-Tron's Explosion) and `visual_only: true` (its bar and visuals play and none of its effect rows runs:
      the script applies the effect itself, the System Daemons' System Restore; with `visual_target: true` its Go
      names its target, without which the client draws no beam to it and no impact on it: Trench Battlefield's
      turrets) and `keep_aura_open: true` (an
      Aura-method spell it casts or proxies stays open for its duration, its telegraphs drawn,
      even when its aura takes nobody: Icebox Mk. 2's Frost Blast Aura),
      `track: true` (it does not hold its facing: it keeps turning to its
      target, and its telegraphs are placed again at execution toward where the target then stands, Wrathbone's Flame
      Breath), `follow_target: true` (its telegraphs that sit on its target, TelegraphDamage targetTypeFlags 0x2, are
      placed again at each execution where the target then stands: a channel at a unit that moves),
      `max_height: metres` (only units within that height of a telegraph are its targets: the Ruins of Kel Voreth's
      Phase Blast spares a player high up in its beam),
      `instant: true` (it goes off at once, without its cast time: the Battlebot Flamethrowers of Bringing Back the
      Bounty),
      `turning: true` (its telegraphs are placed again at each execution from the facing its caster then has:
      a script that turns it between executions with `{:turn, ...}` sweeps them round, the Protostar Hazard Training
      Course's crosses),
      `around: radius` (a cast with no telegraph takes every foe within the radius of its caster as its
      area's targets: Wrathbone's Ground and Pound), `telegraphs_from: {{x, y, z}, yaw}` (its telegraphs lie there and
      look that way, not at its caster: the fire of a pipe's mouth above the floor, Rage Logic),
      `finish_ms: ms` (its Finish comes that long after its last execution, whatever its rows still wait for),
      `keep_rotation: true` (it does not turn to its target at all, a thing that stands fixed: the stations of
      `BezgelorWorld.Scripts.BugZapper`),
      `place_tether_anchor: true` (the unit its Tether names is placed where it lands and holds the target:
      `BezgelorWorld.Zone.TetherAnchors`)
    * `{:apply_aura, who, spell4_id}` - `who` (creature or player) casts the
      spell on itself: its lasting effects (CCStateSet, UnitPropertyModifier,
      Fluff) apply. `{:apply_aura, who, spell4_id, caster}` has another
      creature cast it at `who`; `{:apply_aura, who, spell4_id, caster, opts}` with
      `parent:` a spell the caster is casting (the cast is sent as that spell's proxy,
      its root and parent), `origin:` a unit the cast comes from (a Tether it lands
      is anchored on that unit, `BezgelorWorld.Spell.Tether`), `subdue_at:` the point
      where a Subdue it lands drops the player's weapon (`BezgelorWorld.Zone.SubdueHooks`)
      and `keep_cast: true` (a cast the caster has under way that lasts longer goes on, and it
      keeps its facing until that one ends)
    * `{:move_to, who, {x, y, z}}`, `{:move_to, who, position, speed}` - walk
      or run there (ServerEntityCommand path)
    * `{:face, who, {x, y, z}}` - turn where it stands to look at the point (yaw and pitch);
      `{:face, who, {x, y, z}, ms}` takes `ms` over the turn
    * `{:put, who, {x, y, z}}` - creatures stand at the point at once, without a walk (a thing the Grapply Hook has
      brought goes back to its place: `BezgelorWorld.Scripts.AllBrokeUp`)
    * `{:turn, who, radians, ms}` - turn where it stands by `radians` of yaw over `ms` (positive left,
      negative right; more than half a turn goes the long way round): a sweeping cone turns a step at a time
    * `{:patrol, who, [positions], opts}` - patrol the points (`speed:`,
      `mode: :cyclic | :back_and_forth`, `pause_ms:` at each point, and `ground: true` to walk on the terrain
      of the map under every point of every leg, at the point's own height where the map has none: for
      units that walk outdoors; indoors the terrain is not the floor)
    * `{:follow_spline, who, spline_id, speed}` - along that spline of the client's once, at `speed` (m/s), from its point
      nearest to where the creature stands, and it stays at the end (the hologram of `BezgelorWorld.Scripts.RoseForgotten`)
    * `{:pose, who, samples, :off_ground}` - the track of `{:pose, who, samples}` below, run at the heights given, over a
      drop too; it stays so at the end (`:settle` puts the unit on the ground again)
    * `{:pose, who, [{ms, position, look}]}` - a scene's track (`BezgelorWorld.Script.Scene`): one
      sample puts it at the position looking at the point; several are one motion through them;
      `{:pose, who, samples, :still}` carries it (no movement animation of its own)
    * `{:leave, who}` - gone for everyone, as with `:despawn`, but a unit of the world is back at its place, as a new one, after the
      respawn time of its rank, as when a spell's DespawnUnit effect takes it (`BezgelorWorld.Spell.UnitEffects`)
    * `{:stop, who}`
    * `{:pause_patrol, who, ms}` - stand still for `ms`, then walk on along the patrol
    * `{:stop_casting, who}` - the casts it has under way stop (ServerSpellFinish to its viewers, nothing more lands); a
      player's end as a move ends them
    * `{:hold, who, ms}` - stand still, no swings, for `ms`
    * `{:settle, who}` - a unit a script has moved about (`:pose`) is an ordinary creature again where it is: on the
      ground, that place its home (where it resets to), and it attacks its target or the nearest living player
    * `{:settle, who, :idle}` - the same, but it attacks no one: it starts a fight only by the usual rules (a player
      within its notice range, or one who hits it)
    * `{:set_faction, who, faction_id}` - ServerEntityFaction (NF `SetFaction`)
    * `{:turn_foes, who, player}` - quest foes turn on the player as `BezgelorWorld.Zone.QuestFoes` turns them for a
      kill step: Faction2 218 "Hates Player" and, within 30 m, the fight. They take their own faction back at their
      respawn, or with `{:turn_back, who}`. The script names them in its binding (`turns:`)
    * `{:set_flags, who, %{...}}` - server-side behaviour flags, merged:
      `invulnerable` (damage refused), `passive` (never aggroes),
      `never_fights` (`true`: a hit does not put it in combat either, so it goes on with what its script has it do: an
      Osun of Tower Defender on its way), `no_loot` and `no_experience` (`true`: its death gives none),
      `stationary` (never chases), `aggro_range` (units), `attack_range` (units: the most its swings reach,
      whatever their spells' range), `armor_recharge`
      (`false`: interrupt armor that was taken does not come back),
      `ambient_emotes` (`true`: it plays its ambient emotes and rests, as no other unit with flags does,
      `Zone.Creatures.may_emote?/2`),
      `fixed_facing` (`true`: never turns to its target, keeps the facing it has), `turns_while_held` (`true`: keeps
      turning to its target under a crowd control that stops it acting; every other creature
      holds its facing then, a Moment of Opportunity included),
      `shared_kill` (`true`, with `never_fights`: everyone who hit it has a share in its kill, as with a creature that
      fights; without it the last hit alone),
      `untargetable` (`true`: no spell takes it as a target, `Spell.Unit.attackable?/1`),
      `teleport_to` (`%{spell4_id => :location | {x, y, z}}`: a Teleport of that spell moves it, to the
      spell's WorldLocation or to the point; no other Teleport moves a creature),
      `scripted_proxies` (`[spell4_id]`: spells the script casts itself, on units of its own; a Proxy row of the
      unit's spells does not cast them as well, `Spell.Caster`),
      `own_abilities` (`true`: it keeps casting its listed abilities, `Zone.CreatureAbilityRotation`, which a
      creature whose script set any flag otherwise gives up: a unit a script only walks out and turns hostile)
      `vanished` (`true`: it keeps the players it fights while hidden from them, `{:hide_from, ...}`; without it a
      creature its players no longer see drops them and resets, `Zone.CreatureCombat`)
    * `{:clear_flags, who, [name]}` - take flags of `:set_flags` off again; a unit left with none is an ordinary
      creature once more (one with any flag, even a `false` one, has no threat timeout and is ticked with nobody near)
    * `{:set_leash, who, range}` - reset when farther than `range` from where
      combat started
    * `{:set_floor_plan, who, plan}` - the floors and stairs of its place, as `floor_plan:` of a `:spawn`, for a
      creature the script did not spawn (one of the instance's own data)
    * `{:set_run_speed, who, metres_per_second}` - the pace it chases and runs home at, in place of its
      model's (`Zone.CreatureCombat`); a Snare still slows it
    * `{:auto_attack, who, true | false | [spell4_id]}` - keep, disable or
      replace its auto-attacks
    * `{:set_interrupt_armor, who, value}` - Stat InterruptArmour (21) to
      viewers; kept on the creature for the interrupt effects (F2)
    * `{:fixate, who, target, ms}` - attack `target` regardless of threat
    * `{:engage, who, target}` - an idle live creature enters combat with `target` (a pack whose members pull
      together: the Ruins of Kel Voreth's Augmentors and their Slavers); one already fighting is left as it is
    * `{:engage, who, players}` - those of `who` that are idle attack the nearest of `players` (unit ids): one who is
      alive, past the loading screen, not stealthed and not immune to aggro (an AggroImmune aura, as for the zone's own
      aggro); nothing for a unit that fights or runs home
    * `{:threat_reset, who}` - every threat value back to 0 (it stays in combat)
    * `{:evade, who}` - drop all threat: it resets
    * `{:set_health, who, value | {:pct, p}}`, `{:kill, who}` (the kill path:
      credit to whoever is on its threat list)
    * `{:set_max_health, who, n}` - maximum health (at full health): BaseHealth
      in ServerEntityPropertiesUpdate and ServerEntityHealthUpdate to viewers
      (an encounter's `tuning`)
    * `{:set_damage_scale, who, x}` - its damage-dealt multipliers (properties
      141-143) times `x` (an encounter's `tuning`). Set by the creature's own script while it fights (an enrage),
      it lasts until `{:set_damage_scale, who, :at_rest}`, which every encounter does at a wipe and a death; set out
      of combat or by another script, it stays
    * `{:hurt, who, amount, source}` - damage a creature or a player directly
      (`source`: the attacker's unit id or nil; a hazard, or a battleground's
      scripted kill)
    * `{:door, who, :open | :close}` - a door's StandState (State1 open, State0
      closed; NF `DoorEntity`)
    * `{:stand_state, who, state, emote_id}` - a StandState with the Emotes row whose animation it holds
    * `{:stand_state, who, state, emote_id, :held}` - the same, and the unit keeps it: a player who
      comes into view later is sent it too (a trap that lies in the ground until it springs)
    * `{:stand_state, who, state}` - any StandState to those who see the unit now
      (ServerEntityStandState; an animated prop plays its state's look, WildStar64
      0x14046e720): the Landing Site drop pods go 3 (State0) then 0 (Stand, open). Not
      remembered: a player who comes into view later sees the unit as created
    * `{:show_fight, who, true | false}` - what those who see a creature see as it enters a fight or leaves one: the
      client's own cry of it (Creature2ActionText), its stance and its weapon in hand or away. Its AI is not told (a unit a
      script has fight another creature: `BezgelorWorld.Scripts.PathHoldout`)
    * `{:keep_stand_state, who, state}` - the same as `stand_state`, and a creature is created in it from now on for who comes
      into view later (the screen of an Exo-Lab console, `BezgelorWorld.Scripts.QuestHoldouts`)
    * `{:keep_scale, who, scale}` - a creature is created in this size from now on for who comes into view later,
      whose client has none of the spells that gave it (a ball of snow the player's casts have made larger,
      `BezgelorWorld.Scripts.FrostyRequest`); nothing is sent to those who see it now
    * `{:keep_display, who, creature_id}` - a creature looks like that Creature2 from now on, for those who see it and
      for who comes into view later (a Disguise spell on a creature sends no model by itself:
      `BezgelorWorld.Scripts.ModelSkyplot`)

  ## Players and quests

    * `{:advance_objective, player, objective_id, amount}` - QuestObjective
      progress (like the QuestAdvanceObjective spell effect)
    * `{:reset_objective, player, quest_id, index}` - objective `index` (0-based) of an Accepted quest back to 0,
      its used units forgotten (`QuestLog.objective_reset/3`): a step a failed event undoes
    * `{:fail_quest, player, quest_id}` - an Accepted quest fails (its time is up): Botched, to be taken again
      (`QuestLog.fail/2`)
    * `{:quest_objective, player, objective_type, data, amount}` - progress
      objectives by QuestObjectiveType and data (like NF's `quest objective`)
    * `{:touch, player, who}` - the player touched the units of `who` (caught a challenge NPC):
      the challenges whose NPCs they are count it (`Challenge.touch_creatures/1`), and so do the
      scripted counters it steps (`Progress.ScriptedAwards.for_touch/1`)
    * `{:challenge, player, op, challenge_id}` - the player's challenge: `:start` starts it as the
      challenge log's Activate would (in its area, off cooldown; a housing plug's is unlocked on its
      plot first), `:offer` does so unless another challenge of its type runs, `:give` unlocks and starts one the player
      does not know yet, `{:advance, n}` adds `n` to it while it runs, `:restart` begins its row again at 0 (a medal won
      stays), `:fail` ends it with no cooldown
      (`Zone.PlayerChallenges.scripted/5`; a housing plug's minigame, `BezgelorWorld.Scripts.Housing`)
    * `{:give_item, player, item_id, count}` - the items go into the player's bags (as a
      GiveItemToPlayer spell effect: a collect step counts them)
    * `{:leave_loot, player, who, drops}` - `who` leaves loot where it stands, for the player alone, to be picked up as a
      kill's is: `drops` is a list of `{:item, item_id, count}` and `{:credits, copper}`
    * `{:take_item, player, item_id, count}` - `count` of the item leave the player's bags, none when they hold fewer or
      when the player's connection changed the stack meanwhile (an event's own item at its end:
      `BezgelorWorld.Scripts.AssaultOnKelVoreth`)
    * `{:give_credits, player, amount}` - credits (copper), as a public event's reward pays them
    * `{:mail, player, opts}` - a system mail to the player's character, with the options of
      `BezgelorWorld.Mail.send_system/2` (`sender: {:creature, id}`, `subject_text_id:`,
      `message_text_id:`, `credits:`, ...)
    * `{:use_unit, player, unit}` - the player used the unit as an activation of it
      would: the objectives that count its activation count it, once per unit (a quest's
      zone ability: `BezgelorWorld.Scripts.CallOfTheGuardian` uses the Flingatron its
      guardian smashed)
    * `{:spent, player, unit}` - the unit can go from the player's view, by the rule of a use: they used it, that use
      still counts and it has nothing left for them (a step done since then can have been the last)
    * `{:spent, player, unit, :dies}` - as `{:spent, player, unit}`, for a unit that dies of its use: the player alone
      sees it die, with no experience and no loot, and its body stays as long as any other's
    * `{:thaw, who}` - the spell the units of `who` were created in (`BezgelorProtocol.StandingSpells`: the ice of a
      frozen animal) ends for everybody until their next life, and who had used one up sees it again: for one that is
      about to fight. For the player who used it alone, `{:spent, ...}` ends it
    * `{:hide_from, player, who}`, `{:show_to, player, who}` - the units of `who` leave the
      player's view, for them alone, and come back (an escort's unit while its walking copy
      stands in for it: `BezgelorWorld.Scripts.Escorts`)
    * `{:bring_in, who}` - the units of `who` are sent to the players in view range (for one with `far_view`, its own range) who do not have
      them yet. A player's view is otherwise looked at as they move, so one who stands still is not sent a unit that comes
      by on its way (the attackships of `BezgelorWorld.Scripts.AntiAirSupport`)
    * `{:keep_used, player, who}` - the units of `who` stay before the player when they are used up, and are only
      not sent again once out of range (an opened cage: `BezgelorWorld.Scripts.ReleaseTheHounds`), until
      `{:show_to, player, who}` or the player's leaving the zone. A creature kept so fights the player as any other
      (`BezgelorWorld.Scripts.RoanTipping`). Sent from
      `on_activate`. It can come too late for a unit with no activate spell, or with one that advances a quest
      itself: those can be taken from view before the scripts run
    * `{:companion, player, creature_id, {x, y, z}}` - a creature that comes in at the point, goes along with the
      player and attacks what fights them, until `{:dismiss_companion, player, creature_id}` sends it away, it
      falls, or the player dies or leaves the zone
      (`BezgelorWorld.Zone.Pets.companion/4`; `Context.companion?/3` tells whether they have one)
    * `{:mount, player, creature_id}`, `{:dismount, player}` - the player rides a mount of that
      vehicle Creature2, out of any world vehicle it sits in (nothing for one who is dead or
      mounted already); the player gets off its mount or world vehicle.
      `{:mount, player, creature_id, returns: true}` puts them back where they were when they get off it, or are taken
      off it alive and stay in the zone, but for a taxi or a seat in a world vehicle (a remote-controlled probe,
      `Quest.RemoteProbes`); `at: {x, y, z}` starts the ride there. `{:dismount, player, wreck: true}` leaves the vehicle behind as it dies, with its model's
      death, and takes the wreck away some seconds later (a Flank Tank that blows up, `Zone.Mounts.dismount/2`).
      Rage Logic's speeders: `BezgelorWorld.Scripts.RageLogicSpeeders`
    * `{:ride_route, player, creature_id}` - a vehicle takes the player in the air and flies its route with them
      (`BezgelorWorld.VehicleRoutes.taken_in_air/2`, a `taken_in_air` record of `vehicle_routes.json`); off a mount
      first. Nothing for one who is dead, flying or in a vehicle already
    * `{:quest_push, player, quest_id}` - start a quest for the player with no
      quest giver (its prerequisites are checked): tutorial steps
    * `{:quest_finish, player, quest_id}` - complete an Achieved quest with its
      rewards and no receiver
    * `{:tutorial, player, tutorial_id}` - show a Tutorial.tbl popup
      (ServerTutorial, recorded by the progress tracker)
    * `{:leave_instance, player}` - out of the instance, to where the player came in from
    * `{:teleport, player, location}` - `%{world_id, position, rotation}` or
      `{:world_location, id}` (WorldLocation2)
    * `{:objective_teleport, player, objective_id}` - the move of a quest step
      (`BezgelorWorld.ObjectiveTeleports`) that `on_objective_teleport` kept back
    * `{:cinematic, player, module}` - play a `BezgelorWorld.Cinematic`,
      queued per player (NF `CinematicManager.QueueCinematic`)
    * `{:ride_from, who, unit}` - players ride the vehicle the unit stands for, along its route
      (`BezgelorWorld.VehicleRoutes.boarded_from/3`: the Kurg Caravan Dealer's yes), while the route's step is open for
      them, or at any time when the route is no quest's
    * `{:leave_vehicle, who}` - players get out of the world vehicle they sit in, where it
      stands, and have their movement back (`Zone.VehicleSeats.leave/4`): Dump Diving's garbage
      piles throw their diver out
    * `{:ride, who, creature_id}` - players get on a mount of their own that is that creature
      (`Zone.Mounts.summon/3`), off the one they ride and out of a world vehicle first: the equivar
      Lucy
    * `{:end_ride, who, creature_id}` - players who ride that creature get off; anyone else stays
      as they are

    * `{:residence_keeps, key, value}` - the residence the zone is keeps `value` (numbers, strings and lists of them) under
      the string `key`, also when the zone closes (nil: no longer); `Context.kept/2` reads it. Keys start with the plot
      they are for, "3:pumera" (`BezgelorWorld.Scripts.Housing.PumeraDen`)

  ## Public events and phases

    * `{:public_event, :start, event_id}` (or `{:public_event, :start, event_id, :stays}`: it does not
      end by itself when nobody is in it, so the script has to end it; or `{:public_event, :start, event_id,
      {:by, player}}`: the player began it, who counts as present in an event with `takes_part`),
      `{:public_event, :took_part, event_id, player_guid}` (a deed for such an event: that player is paid at the end),
      `{:public_event, :advance, event_id, objective_id, amount}` (or `{:public_event, :advance,
      event_id, {objective_id, amount, player}}`: the player's contribution),
      `{:public_event, :activate, event_id, objective_id}` (or `{objective_id, max}`),
      `{:public_event, :phase, event_id, phase}`,
      `{:public_event, :start_over, event_id}` (a fight was lost: nothing anybody earned so far counts),
      `{:public_event, :members, event_id, [player]}` (who takes part in an event of `scope` "script"),
      `{:public_event, :set, event_id, {objective_id, count}}` (a count set, not added:
      a battleground's victory points), `{:public_event, :drain, event_id,
      {objective_id, amount}}` (points off a ResourcePool (type 21) objective,
      with an optional attacker credited for them: `{objective_id, amount, attacker}`),
      `{:public_event, :raise, event_id, {objective_id, amount}}` (a running
      ResourcePool grows, what is left of it by the same amount),
      `{:public_event, :owner, event_id,
      {objective_id, team}}` (the owning team, 6 Red, 7 Blue: a round's winner),
      `{:public_event, :vote, event_id, {vote_id, default_choice}}`,
      `{:public_event, :rewarded, event_id, %{character_id => unit_id}}` (who is rewarded when it is won,
      instead of every member: `BezgelorWorld.PublicEvent`),
      `{:public_event, :complete, event_id, :success | :failure}` - the zone's
      public events (`BezgelorWorld.Zone.PublicEvents`): members in the
      event's area get the tracker packets, objectives progress, rewards at
      the end; the event's scripts hear the hooks and map scripts
      `on_public_event_finish`. `{:public_event, :stop, event_id, :reset}` ends it quietly instead:
      no result, no reward (the run's players are gone).
    * `{:set_phase, phase}` - the script's own encounter phase (its
      `on_signal(:phase, phase, ctx)`); world phasing (who sees what) comes
      later and is refused with a warning (`{:world_phase, ...}`)

  ## Timers and signals

    * `{:timer, name, ms}`, `{:timer, name, ms, data}` - `on_timer(name, data,
      ctx)` after `ms` (a new timer with the same name replaces the old one)
    * `{:cancel_timer, name}`, `{:cancel_timers}`
    * `{:signal, to, name, data}` - `on_signal(name, data, ctx)` of `:map` (the
      zone's map scripts), `:self`, `{:creature, guid}`, `{:creature_id, id}`,
      `{:public_event, id}` or `{:spell, module}` (a spell script of several spells runs once for each:
      all of them)
    * `{:start_script, key, module, args}` - load a script on demand under `key` until it does
      `{:finish}` or the scripts are reloaded; nothing when one runs under that key (a quest step's
      holdout: `BezgelorWorld.Scripts.QuestHoldouts`). It hears deaths, players leaving and signals
      as a map script does, not uses of units and quest changes

  ## The group finder

    * `{:match, :finish, :success | :failure}` - the instance's match is over
      (an expedition's map script, on its public event finishing): members get
      MatchFinished, the instance closes after the close timer
      (`BezgelorWorld.Matching.Match.finished/4`)
    * `{:match, :finish, {:pvp, winner, reason}}` - a battleground's end: `winner`
      0 Red, 1 Blue or `:draw`; `reason` `:completed`, `:time_expired`, `:forfeit`
      or `:cancelled` (`BezgelorWorld.Matching.Pvp.finish/5`)

  ## Battlegrounds

    * `{:lua_event, who, event_id, args}` - a LuaEvent for the client's UI
      (`LuaEvent.tbl`; `ServerQuestLuaEvent`); `args` is a list of ints, bools or
      `{type, value}`
    * `{:remove_aura, who, spell4_id}` - take an aura off a player, or off the script's own
      creature (`:self`); `{:remove_aura, who, spell4_id, :any}` takes it off the creatures of
      `who` too (a pose a script put on the people of a scene with `:apply_aura`)
    * `{:reset_cooldowns, who}` - end every running spell cooldown of players
    * `{:award, player, achievement_id}` - award a scripted achievement (Achievement type 12,
      which nothing in the event stream completes) to the players of `player`; one already
      completed is left as it is; `{:award, player, achievement_id, bit}` sets one row (`bit`, 0-31)
      of a scripted checklist achievement, which completes when its rows are all set
    * `{:award_step, player, achievement_id}` - one more on a scripted achievement that counts (type 12 with a `value`)
    * `{:keep_visual_effects, who, [visual_effect_id]}` - the VisualEffects that last on a unit from now on, in place of
      those its creature is created with, also for a player who comes into view later (`[]`: none)
    * `{:keep_in_use, who, true | false}` - the client offers no key and no mark on the unit for now (ServerUnitInUse),
      also for a player who comes into view later; the server refuses no use by it (a map script's `refuses_unit?/3` does)
    * `{:visual_effect, who, visual_effect_id}` - play a VisualEffect row on units or players with no
      spell (a creature's own materialise or dissolve visual); everybody in the zone is sent it, with
      `{:visual_effect, who, visual_effect_id, range}` the players within `range` of the creature
    * `{:fade, who}` - a player's screen fades to black, over the UI too, and stays black until
      `{:fade_end, who}`
    * `{:screen_effect, who, full_screen_effect_id}` - a FullScreenEffect row over a player's screen (2 the
      black shutter, 19 the black vignette, 7 the white shutter; the UI stays), until
      `{:screen_effect_end, who, id}`
    * `{:visual_effect_end, who, visual_effect_id}` - end one that lasts until it is ended (a sky)
    * `{:creation_effects_end, who}` - end the lasting effects a creature is created with
      (`BezgelorData.CreatureVisualEffects`: it lies, cowers, has hearts over it), for those who see it now; a
      player who comes into view later sees it as created
    * `{:visual, who, spell4_id}` - players cast the spell on themselves for its visuals alone
      (no effect of it runs: a staged scene's dissolve); `{:visual, who, spell4_id, as_target: true}`
      also lists each player as the cast's target, with no effect, so the spell's target visuals (a
      buff's glow and sound) play on them; `as_target: ms` has it last that long on them, its icon counting down
      (a delayed signal of a server script: Living Grounds, `BezgelorWorld.Scripts.TerrainTremors`)
    * `{:player_cast, who, spell4_id, target}` - players cast the spell at the unit `target` names,
      as if they had pressed it (a channel's beam and pulses: the Bone Pit's Spirit Zapper)
      `{:player_cast, who, spell4_id, target, pressed: true}` also starts the spell's global cooldown and has the
      caster-state and prerequisite checks of a pressed ability; a spell of globalCooldownEnum 0 or 2 waits for a
      cooldown that runs. The range is not checked as the cast starts: the script does that
    * `{:pvp, :stat, who, stat, amount}` - add to a scoreboard stat (`:objectives`,
      or a stat of `PublicEventData`)
    * `{:pvp, :objective, who, kind, team, score}` - an objective event for the
      event stream (`pvp.objective`)
    * `{:pvp, :truce, on?}` - nobody can be hurt while a truce lasts (between rounds)
    * `{:pvp, :start, team, %{position, yaw}}` - move a team's start (respawn waves
      use it); `{:pvp, :regroup}` - everybody goes to their start, the dead come back
    * `{:push, who, {x, y, z}}` - put players at a position in the zone without a
      world change (an ejector panel's blast, a launcher's flight): the player's own
      client is moved with its control taken and given back, the others see a
      SetPosition; `{:push, who, position, loading_screen: true}` shows the client's
      loading screen on the way (a far push, where the surroundings have to load);
      `flight: %{ms: ms, height: metres}` flies the player there along an arc first
      (a launcher's throw), for everybody to see; its landing does no fall damage
      unless the flight says `fall_damage: true`. A creature is only moved with a `flight:` (a spell's ForcedMove row
      on it, which the client leaves to the server); `ground: true` lands it on the terrain there
    * `{:launch_platform, who}` - send a parked platform (`"platform": {"parked": true, "spline": id}` in the
      instance's spawns, `Zone.Platforms`) off along its spline; `who` may be `{:creature_id, id}`
    * `{:teleport, who, {:on_platform, platform, world_location_id}}` - a WorldLocation2 on a parked platform's deck,
      wherever that platform has since flown (`Zone.Platforms.carried/3`)

  ## Flavour

    * `{:talking_head, who, spec}` - a communicator pop-up (portrait and text) to
      players: a CommunicatorMessages id or `{:message, id}`, `{:text, text_id,
      creature_id}` (any LocalizedText line with that creature's portrait;
      ServerStoryTextCommunicator), `{:random, [spec]}` (one line of a bank) or a
      list (`BezgelorWorld.TalkingHeads`); faction lines go to their faction only

  ## Other

    * `{:packet, who, struct}` - send a server packet to players
    * `{:log, level, message}`
  """

  @verbs ~w(give_reputation award_step keep_visual_effects keep_in_use
            say yell whisper emote spawn despawn leave cast apply_aura move_to put patrol pause_patrol stop stop_casting hold
            set_faction set_flags clear_flags set_leash set_floor_plan set_run_speed auto_attack set_interrupt_armor fixate engage show_fight threat_reset
            evade set_health kill door ride_route advance_objective reset_objective fail_quest quest_objective teleport objective_teleport cinematic
            public_event set_phase world_phase timer cancel_timer cancel_timers signal packet log
            path_mission finish keep_used companion dismiss_companion start_script quest_push quest_finish tutorial match lua_event remove_aura visual visual_effect creation_effects_end fade fade_end leave_instance screen_effect screen_effect_end visual_effect_end pvp hurt push
            set_max_health set_damage_scale talking_head use_unit spent give_item leave_loot take_item give_credits mail stand_state
            keep_stand_state keep_scale keep_display plug unplug
            bring_in award touch settle pose face turn mount dismount halt_platform launch_platform residence_keeps)a

  @doc "Every action verb."
  def verbs, do: @verbs

  @doc "An action's verb (its first element), or nil when it isn't an action."
  def verb(action) when is_tuple(action) and tuple_size(action) > 0 do
    verb = elem(action, 0)
    if verb in @verbs, do: verb
  end

  def verb(_), do: nil

  @doc "A short description for logs and the portal."
  def describe(action),
    do: action |> inspect(limit: 6, printable_limit: 60) |> String.slice(0, 160)
end
