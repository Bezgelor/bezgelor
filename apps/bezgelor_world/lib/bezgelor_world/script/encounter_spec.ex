defmodule BezgelorWorld.Script.EncounterSpec do
  @moduledoc """
  The encounter data format: timed ability rotations and health phases written
  as data, in the instance JSON next to the research that backs them, run by
  `BezgelorWorld.Script.Encounter`.

  A `script` block sits on an encounter of the instance data
  (`BezgelorData.Instances`, format `bezgelor.instance.v2`): a world boss's
  (`world-bosses.json`, `instances[].encounters[0].script`) or a dungeon/raid
  encounter's (`<instance>.json`, `encounters[].script`). Every block carries a `provenance`
  (derived / reference / guess) and a `basis`, like the rest of the research.

      "script": {
        "provenance": "guess",
        "basis": "why these timings",
        "encounter": {
          "creature_id": 26732,
          "leash_range": 60.0,             // reset when farther than this from the pull spot
          "run_speed": 10.0,               // m/s it chases at, in place of its model's (none: the model's)
          "despawn_on_reset": true,        // a wipe despawns it (its map script brings it back)
          "auto_attack": true,             // or false, or [spell4 ids] replacing its swings
          "stationary": false,             // never chases (casts at range)
          "helpers_inherit": false,        // the units it spawns take its difficulty and offensive stats
          "fixed_facing": false,           // never turns to its target (faces one way all fight)
          "aggressive": false,             // opens fire on players its faction is at peace with
          "passives": [spell4 ids],        // cast on itself on spawn and after each reset
          "interrupt_armor": 2,
          "on_aggro": [actions], "on_reset": [actions], "on_death": [actions],
          "abilities": [                   // in every phase unless "phases" lists some
            {"name": "Pulverize", "spell4_id": 64925, "first_ms": 8000, "every_ms": 20000,
             "jitter_ms": 2000, "target": "target", "phases": [1, 2], "provenance": "guess"}
            // "veteran_spell4_id": the veteran row of a spell that has one
            // (Thunder Cross 38786 normal, 63231 veteran)
          ],
          "phases": [                      // entered when health drops to health_below percent
            {"id": 1, "health_below": 100},
            {"id": 2, "health_below": 75, "on_enter": [{"cast": 83056, "target": "self"}]}
          ],
          "enrage": {"after_ms": 480000, "actions": [{"cast": 12345, "target": "self"}]}
        },
        "world_boss": { "natural_respawn_hours": [24, 48], "arrival_countdown_ms": 120000 }
      }

  Targets: `target` (its current target), `self`, `random_player` (a live
  player within 40 units), `random_other` (one that isn't its target, when
  there is one), `nearest`, `farthest`, `wounded_ally` (Ruins of Kel Voreth: the most
  wounded live creature of its own faction within range, itself included; itself when
  no one is hurt: an Augmentor's Rejuvenate on its pack).

  Dungeon encounters also take (`stormtalons-lair.json` is the example):

    * `"module"` on the `script` block: the module (under
      `BezgelorWorld.Scripts`) that runs the encounter instead of the generic
      runner, for bespoke mechanics; it `use`s `BezgelorWorld.Script.Encounter`
      and gets the parsed spec as its args;
    * `"tuning"`: per difficulty, `health` (maximum health) and `damage_scale`
      (its damage multiplier), applied when it spawns; the loaders multiply them by the
      health and the damage value of its place (`Script.PlaceHealth`, `Script.HeldHazards`);
    * `"interrupt_armor": -1`: it can't be interrupted (outside the windows
      its module opens).

  The encounter binds every difficulty's creature (`creature_id` normal and
  veteran).

  `creature_id` may be one id or a map by difficulty (`{"normal": 71287,
  "veteran": 71288}`): the script binds to each id.

  An ability with a `hazard` is not cast by the boss itself: the telegraph of
  a spell is placed where its caster stands, and the retail hazards (the
  exploding portals of Evil from the Ether) explode where the player was. So a
  `hazard` creature is spawned on the chosen player's position, casts the
  spell on itself and is despawned `linger_ms` later (the spell's cast time
  plus a little). It hits with the boss's strength; only a unit the client gives
  a rank of its own (Mordechai's Kinetic Orb) hits with its own:

      {"name": "Etheric Burst", "spell4_id": 81986, "target": "random_player",
       "hazard": {"creature": 71132, "linger_ms": 3300}, "every_ms": 12000, ...}

  `"own_reach": true` in a `hazard`: the ability still counts for how far the boss reaches (`cast_range/1`).
  `"leaves": {"spell4_id": 82114, "after_ms": 3000, "every_ms": 1000}` in a `hazard`: a spell without an end that the attack
  leaves lying (the fire of Demon's Step). Its unit casts it `after_ms` after the throw and holds it on until it goes:
  it strikes whoever stands in it every `every_ms`.

  Text (`say`, `yell`) is a string, a text id (the client's own localized text,
  an integer) or a list of either, of which one is picked each time.

  JSON actions (each an object with one verb key):

    * `{"cast": id, "target": t}`
    * `{"say": text}`, `{"yell": text}`, `{"emote": emote_id}`
    * `{"story_panel": text_id, "ms": 5000, "type": "urgent"}`: a LocalizedText line in a story panel to every
      player in the zone (ServerStoryPanelCustomShow; by default the Urgent window, a boss's centre-screen
      warning, for 5 s)
    * `{"spawn": creature_id, "count": n, "radius": r, "tag": "adds", "attack": true, "faction": f, "level": l}`
      (a spawned creature has no faction of its own: name the Creature2 row's, or it is neutral; an add drops no
      loot unless the spawn says `"loot": true` or the instance names its creature a boss; a boss's add gives no
      experience either, but with `"experience": n` the first n of its creature do in one run: for a fight that brings
      a fixed number, n is what one try of it brings)
    * `{"despawn": "adds"}` (a tag) or `{"despawn": "self"}`
    * `{"signal": "map", "name": "boss_reset"}` (to the zone's map scripts)
    * `{"flags": {"invulnerable": true, "passive": false, "stationary": true}}`
    * `{"interrupt_armor": n}`, `{"threat_reset": true}`, `{"damage_scale": x}` (its damage
      multiplier, absolute: a soft enrage; it ends with the fight)
    * `{"public_event": "advance", "event": id, "objective": id, "amount": 1}`,
      `{"public_event": "complete", "event": id, "result": "success"}`

  An instance's `units` (Genetic Archives: the Phageborn Convergence's bosses,
  the Phagetech Prototypes) are scripted units of an encounter that are not an
  encounter of their own: their `script` blocks bind like the encounters' (no
  lockout or saved progress of their own; `events: false` keeps the encounter
  events to the encounter).

  Dungeon encounters (Ruins of Kel Voreth) added, all optional:

    * `difficulty`: a spec is parsed for the difficulty of the creature it binds
      to (`"normal"`, `"veteran"`; `load_instance_encounters/1` sets it from the
      key of the `creature_id` map). A value that is an object with `normal` /
      `veteran` keys is resolved to that difficulty: an ability's `spell4_id`,
      `first_ms`, `every_ms`, a phase's `health_below`, `interrupt_armor` and
      `moo_spell`. An ability or a phase with `"difficulty": "veteran"` (or a
      list) exists only there.
    * `moo_spell`: the Spell4 the boss casts on itself when an interrupt gets
      through its armor (a Moment of Opportunity); the zone's `MoO - 4s` otherwise.
    * ability `actions`: JSON actions run when the ability fires, with the cast
      (adds that come with it, a yell); ability `burst` (`{"count": 5, "every_ms":
      2000}`): the ability repeats that many times, that far apart, each time
      aimed again; target `all_players` (hazards only): one hazard on each player
      within range.
    * ability `at_most`: how many of each creature its `actions` spawn may stand at once (the dead don't count, nor what
      another boss called). A call that would make it more does not come, cast and all, and the next one is due at its
      usual time. Not for an ability with a `burst`.
    * actions: `{"fixate": "<tag>", "target": "ability_target" | "random_player",
      "ms": 15000}` (the spawned creatures of the tag attack that player),
      `{"hurt": "players", "amount": n}`, `{"push": "players", "to": [x, y, z]}`
      and `spawn` options `at` (a position, or a list of positions: one creature
      on each), `angle` (degrees: where on the ring of `radius` round the boss it
      stands, for spawns of one creature each) and `cast` (a Spell4 it casts on itself when it appears).
    * `ability_gap_ms` (Protogames Academy): its timed abilities do not run into each other. After one, the next waits
      until the first has played out (its cast bar, or the last of its telegraphs when one runs past the bar: Flame
      Breath's cones) and then this many ms more; a cast cut short (an interrupt) counts from when it stopped.
      Without it the next ability waits only for the cast bar.
    * `"abilities_on_swing": true` (Protogames Academy): a timed ability that is ready waits for the boss's next
      auto-attack and takes its place (the swing is held), so no ability cuts a swing short (Wrathbone, a tester,
      2026-12-11). With no swing due it goes off at once.
    * ability `resume_ms` (Protogames Academy): its first delay when it comes back in a later phase after a phase
      without it (Wrathbone's transitions); `first_ms` otherwise.
    * ability `while_casting` (Protogames Academy): the ability fires even while the boss is in the middle of a
      cast (the meteors that fall during Wrathbone's 30 s Meteor Storm); without it a busy boss waits.
    * ability `"target_range": "spell"` (Protogames Academy): a random (or nearest, farthest) player is picked
      within the ability's own Spell4 maxRange instead of the default 40 m (a number sets it
      outright): Seek-N-Slaughter's Homing Missile reaches anyone in his room.
    * ability `"draw_telegraphs": false` (Protogames Academy): the cast names no TelegraphPositions, so the client
      draws none of its rows that it places only there (telegraphDamageFlags 0x4000); its cast bar shows and its
      telegraphs still select whom it hits (a Bomb-O-Tron's Explosion: players run to the bomb to kill it).
    * ability `tracks_target` (Protogames Academy): the boss keeps turning to its target through the cast and the
      spell's telegraphs are placed again when it goes off, toward where the target then stands (the cast's `track`:
      Wrathbone's Flame Breath follows the tank); without it a telegraphed cast holds the facing it began with.
    * ability `stands_through_phases` (Protogames Academy): the boss stands until the spell's last SpellPhase, when its
      phases outlast its cast bar (the cast's `stand: :phases`: Wrathbone's Flame Breath goes on 1.1 s past its bar);
      without it he moves again when the bar ends.
    * ability `around_m` (Protogames Academy): a spell with no telegraph hits every foe within that many metres of the boss,
      from centre to centre (the cast's `around`; the spell's own AoE constraints are not read): Wrathbone's Ground and Pound
      hurts the party, Thundering Slam (39909, Malgrave Trail) who stands next to the enemy.
    * `"cc_immune": true` (Protogames Academy, Wrathbone): crowd control from others does not land on the boss. An
      interrupting one that gets past his interrupt armor still interrupts his cast, and that earns his Moment of
      Opportunity; the state itself (a Kick's Knockdown, a Grapple's Root and Pull) and forced moves do not (the
      script flag `cc_immune`, `Spell.AuraEffects`). A Taunt and a Detaunt still land, so a tank can hold him.
    * `"combat_prerequisites": true` (Ruins of Kel Voreth, Trogun): the InCombat prerequisite (type 28) of the boss's
      spells reads whether he fights (his AI is in combat). Without it a creature never counts as in combat, so a row
      that needs its caster in combat never lands: Trogun's Essence of Primal Fire (60501 / 73000, caster persistence
      17090), the mark his Surge of Primal Fire (58767) needs, never took on him. Opt-in: some 60 creature spells name
      the prerequisite, and turning it on for all would change fights elsewhere.
    * `"interrupt_armor_recharge": false` (Protogames Academy): armor that an interrupt took does not come back
      on the timer or when a crowd control ends; it stays taken until the script sets the armor again or the boss
      resets. The script flag `armor_recharge` (`{"flags": {"armor_recharge": false}}`) does the same for the
      length of one mechanic.
    * ability `"hold_facing": true` (Ruins of Kel Voreth): the boss keeps the facing it has for the whole cast,
      also of a spell with no telegraph of its own, and neither turns to nor chases its target until the cast is
      done (the cast's `hold_facing:`): Grond's Scratch Itch and Thrash.
    * ability `"field": true` (Ruins of Kel Voreth): the spell is a field that stays on the ground for its duration
      and strikes whoever stands in it at each tick (the cast's `field:`, `Spell.Caster`), not an aura that the units
      in it at the cast keep wherever they go: Darkwitch Gurka's Afflicted Soil (upstream #2456).
    * ability `"anchor": true` (Datascape): the unit the spell's Tether names is placed where it lands, and the player is
      held to it and can be freed by breaking it (`Zone.TetherAnchors`), as for an unscripted creature's; without it they
      are held to the boss: the Deep Freeze Survival Process's Ice.
    * ability `"after_cast": {"after_ms": 10134, "actions": [...]}` (Ruins of Kel Voreth): those actions run that
      long after the ability fires, when its cast is done (the adds that come out of it), if the fight still goes
      on; the ability's own `actions` run with the cast as ever: Grond's fleas come after Scratch Itch.
    * ability `"stand_ms": 8000` (Ruins of Kel Voreth): the boss stands that long from the start of the cast
      (the cast's `stand_ms:`), also for a Multiphase spell without a cast time, which it would otherwise walk
      through (`CastMethod.stand_ms/1` gives those 0): Grond's Thrash, the 8 s of its phases.
    * ability `"turn": {"after_ms": 2000, "turns": 1.0, "steps": 11, "every_ms": 500}` (Ruins of Kel Voreth):
      from `after_ms` after the cast the boss turns where it stands, `turns` whole turns (positive left,
      anticlockwise seen from above) in `steps` equal steps `every_ms` apart: Grond turns once round during
      Thrash, a step per kick.
    * `hazard.faction`: the hazard creature's faction, a Faction2 id or `"owner"` (the boss's: it spares the
      boss and its adds)
    * `hazard.damage_scale` (Skullcano): the damage scale of the hazard creature, so
      that the boss's attack from a unit on the player is tuned like the boss's own.
    * `hazard.cast_at: "player"` (Protogames Academy): the hazard casts at the player it was aimed at, not at
      itself, so a telegraph the client places on the cast's primary target is drawn on the player and goes where
      they go (Seek-N-Slaughter's Homing Missile). One target only: the first the ability picks.
    * `hazard.at: "self"` (Datascape): the hazard stands where the boss does and faces as he does, for a spell that draws
      ahead of its caster and lies longer than his cast (Gloomclaw's Blinding Fear). He may turn; it stays.
    * `hazard.moves: {"spell4_id": 73191, "metres": 250, "ms": 30000, "behind_m": 40}` with `at: "self"`: the hazard goes
      straight ahead, from `behind_m` behind the boss (Pyrobane's Inferno Wave). `spell4_id` is the spell whose
      ForcedMove row says how far; the script moves the unit in its place.

  `parse_encounter/1` turns a JSON block (string keys) into the spec map the
  runner uses; it also accepts the same shape with atom keys, so an encounter
  can be written as Elixir data.
  """

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.{HeldHazards, PlaceHealth}

  require Logger

  @default_leash 60.0
  @random_player_range 40.0

  @doc "The `random_player` search range (units)."
  def random_player_range, do: @random_player_range

  @doc """
  The farthest its own abilities reach (units): for each ability the greater of
  its Spell4's `max_range` and its telegraphs' reach (`Telegraph.reach/1`), the
  most of those. 0.0 for an encounter whose abilities name neither (melee, or
  spells on itself). A stationary creature gives up a target beyond this
  (`Zone.CreatureCombat`; designed, docs/design/designed-values.md).
  Abilities cast by a hazard creature, not by the encounter's own, don't count, unless the hazard says it stands in for
  his own cast (`"own_reach": true`: Invulnotron's Disintegrate).
  """
  @spec cast_range(map()) :: float()
  def cast_range(%{abilities: abilities}) do
    abilities
    |> Enum.reject(&(&1.spell4_id == nil or (&1.hazard != nil and not Map.get(&1.hazard, :own_reach, false))))
    |> Enum.map(&spell_reach(&1.spell4_id))
    |> Enum.max(fn -> 0.0 end)
  end

  @doc """
  How close (units) a creature whose swings are turned off (`auto_attack: false`) comes to
  fight: the least Spell4 `max_range` of the abilities it casts at its current target
  (`target: :target`), the ones that stand in for its swings. nil when it swings, or casts
  none at its target with a range. Without this it closed only to its model's unused attack:
  the Melee Mech (Zap 77292, 4 m) stood at its Probebot attack's 15 m, where neither it nor a
  player in melee reached the other (`Zone.CreatureCombat`; designed,
  docs/design/designed-values.md).
  """
  @spec engage_range(map()) :: float() | nil
  def engage_range(%{auto_attack: false, abilities: abilities}), do: least_target_range(abilities)
  def engage_range(_spec), do: nil

  @doc """
  How close (units) a creature that swings its model's attack (`auto_attack: true`) comes when that attack shoots
  farther: the least Spell4 `max_range` of the abilities it casts at its current target, as `engage_range/1`. Its
  script casts them on their timers with no test of range, and a cast beyond it can miss (`Spell.Caster`): Stew-Shaman
  Tugga's staff shoots from 25 m and his Fire Bolt reaches 12. nil when it casts none at its target with a range, or
  names its own attacks (`Zone.CreatureCombat` `standoff/5`; designed, docs/design/designed-values.md).
  """
  @spec standoff_range(map()) :: float() | nil
  def standoff_range(%{auto_attack: true, abilities: abilities}), do: least_target_range(abilities)
  def standoff_range(_spec), do: nil

  @effect_despawn_unit 0x61
  @target_caster 0x01
  @target_primary 0x02

  @doc """
  Does it cast an ability on itself whose DespawnUnit rows are for the unit the spell was cast at (targetFlags
  without the caster's bit)? In the client's data that unit is another one (the piece of meat of Tugga's Devour
  Flesh 41010); our data aims the spell at the boss, and the row took the boss out of the zone in mid-fight, with no
  death, loot or credit (GitHub #1598). A spell meant to end its caster has a row with the caster's bit, and a
  helper unit that nobody fights (`on_spawn` makes it passive: Thunderfoot's Spore Cloud) goes with its spell.
  Only `abilities` are read, not the casts of `on_aggro`, `on_enter` or `passives`.
  """
  @spec outlives_own_spell?(map()) :: boolean()
  def outlives_own_spell?(%{abilities: abilities, on_spawn: on_spawn}) do
    not Enum.any?(on_spawn, &match?({:set_flags, :self, %{passive: true}}, &1)) and
      Enum.any?(abilities, fn ability ->
        ability.target == :self and ability.hazard == nil and
          Enum.any?([ability.spell4_id, ability[:veteran_spell4_id]], &sends_target_away?/1)
      end)
  end

  defp sends_target_away?(nil), do: false

  defp sends_target_away?(spell4_id) do
    flags =
      for %{effectType: @effect_despawn_unit} = row <- BezgelorData.Store.get_spell4_effects(spell4_id),
          do: Map.get(row, :targetFlags, 0)

    Enum.any?(flags, &(Bitwise.band(&1, @target_primary) != 0)) and
      Enum.all?(flags, &(Bitwise.band(&1, @target_caster) == 0))
  end

  # The least Spell4 max_range of the abilities cast at the current target, nil for none.
  defp least_target_range(abilities) do
    ranges =
      for %{target: :target, hazard: nil, spell4_id: id} when is_integer(id) <- abilities,
          {:ok, %{max_range: range}} when is_number(range) and range > 0 <- [BezgelorData.Store.get(:spells, id)],
          do: range / 1

    if ranges != [], do: Enum.min(ranges)
  end

  defp spell_reach(spell4_id) do
    max_range =
      case BezgelorData.Store.get(:spells, spell4_id) do
        {:ok, %{max_range: range}} when is_number(range) -> range / 1
        _ -> 0.0
      end

    spell4_id
    |> BezgelorData.Store.get_spell4_telegraphs()
    |> Enum.map(&BezgelorCore.Telegraph.reach/1)
    |> Enum.max(fn -> 0.0 end)
    |> max(max_range)
  end

  # -- loading -------------------------------------------------------------------------

  @doc """
  World bosses with a `script` block (`world-bosses.json`, the world boss
  entries of `BezgelorData.Instances`, `encounters[0].script`), by slug: the
  boss, where it spawns, its public event, Data Cache and the parsed encounter.
  `held` are the damage values of the places and bosses (`Script.HeldHazards`; another list in tests).
  """
  @spec load_world_bosses(map()) :: %{String.t() => map()}
  def load_world_bosses(held \\ HeldHazards.all()) do
    for %{"encounters" => [%{"script" => %{} = script} = encounter | _]} = boss <-
          BezgelorData.Instances.world_bosses(),
        into: %{} do
      {boss["slug"], world_boss(boss, encounter, script, held)}
    end
  rescue
    error ->
      Logger.warning("[Script] world boss script blocks invalid: #{Exception.message(error)}")
      %{}
  end

  defp world_boss(boss, encounter, script, held) do
    lifecycle = Map.get(script, "world_boss", %{})
    location = encounter["location"] || %{}
    [x, y, z] = location["position"]
    objectives = boss["objectives"] || []
    creature_id = encounter_creature(encounter)

    # (type 0 "Defeat ..."; Renhakul's is type 1, "Kill ...")
    kill = Enum.find(objectives, &(&1["type"] == 0)) || Enum.find(objectives, &(&1["type"] == 1))
    # The arrival countdown: the timer objective that is not the Data Cache's hour (3,600,000 ms).
    # (Scorchwing's and Dreamspore's have a count of 0 in the table, Kraggar's 1.)
    countdown = Enum.find(objectives, &(&1["type"] == 13 and is_integer(&1["timer_ms"]) and &1["timer_ms"] < 3_600_000))

    {min_h, max_h} =
      case lifecycle["natural_respawn_hours"] do
        [a, b] -> {a, b}
        _ -> {24, 48}
      end

    spec =
      script
      |> Map.fetch!("encounter")
      |> Map.put_new("creature_id", creature_id)
      |> Map.put_new("name", boss["name"])
      |> Map.put_new("module", script["module"])
      |> parse_encounter()
      |> HeldHazards.hold(boss["world_id"], held)

    %{
      slug: boss["slug"],
      name: boss["name"],
      world_id: boss["world_id"],
      public_event_id: get_in(boss, ["public_event", "public_event_id"]),
      creature_id: creature_id,
      position: {x / 1, y / 1, z / 1},
      yaw: (lifecycle["yaw"] || 0.0) / 1,
      # Scripted spawns have no captured Level stat: the boss must say it (the template placeholder is level 11).
      level: creature_level(encounter, creature_id),
      kill_objective_id: kill && kill["objective_id"],
      countdown_objective_id: countdown && countdown["objective_id"],
      arrival_ms: lifecycle["arrival_countdown_ms"] || boss["arrival_countdown_ms"] || 120_000,
      respawn_hours: {min_h, max_h},
      # The boss of its world that answers a signal naming no boss (the world is shared by several).
      default: lifecycle["default_in_world"] == true,
      plates: plates(lifecycle["plates"]),
      data_cache: boss["data_cache"] && get_in(boss, ["data_cache", "creature_id"]),
      label: script["provenance"],
      encounter: spec
    }
  end

  @doc """
  `{source, spec}` for every `encounters[].script.encounter` block of the
  instances (not world bosses) in `BezgelorData.Instances`; `source` is
  `"<file>#<encounter id>"`. An encounter with several creature ids (normal
  and veteran) gives one entry per id. One that names a normal creature only gives a second entry for the same
  creature when its script has something written for veteran (`for_run/2`): the server spawns the normal row there
  (`BezgelorData.Instances`). `held` as in `load_world_bosses/1`; `health` are the health values of the places
  (`Script.PlaceHealth`; another list in tests).
  """
  @spec load_instance_encounters(map(), map()) :: [{String.t(), map()}]
  def load_instance_encounters(held \\ HeldHazards.all(), health \\ PlaceHealth.all()) do
    for %{"kind" => kind} = instance <- BezgelorData.Instances.all(),
        kind != "world_boss",
        %{"script" => %{"encounter" => %{} = enc} = script} = encounter <-
          List.wrap(instance["encounters"]) ++ List.wrap(instance["trash"]) ++ List.wrap(instance["units"]),
        {difficulty, creature_id} <- encounter_creature_list(encounter) ++ veteran_of_normal(encounter, enc),
        is_integer(creature_id),
        spec =
          enc
          |> Map.put("creature_id", creature_id)
          |> Map.put("difficulty", difficulty)
          |> Map.put_new("creature_ids", encounter_creatures(encounter))
          |> Map.put_new("name", encounter["name"])
          |> Map.put_new("module", script["module"])
          |> Map.put_new("encounter_id", encounter["id"]) do
      file = BezgelorData.Instances.source_file(instance["slug"]) || "#{instance["slug"]}.json"
      {"#{file}##{encounter["id"] || encounter["name"]}", spec |> parse_encounter() |> HeldHazards.hold(instance["world_id"], held) |> PlaceHealth.put(instance["world_id"], health)}
    end
  rescue
    error ->
      Logger.warning("[Script] instance encounter scripts not loaded: #{Exception.message(error)}")
      []
  end

  # A script objective the arrival waits on, which players skip by standing on plates (Mechathorn).
  defp plates(%{"objective_id" => objective, "positions" => positions} = plates) when is_list(positions) do
    %{
      objective_id: objective,
      radius: (plates["radius"] || 2.5) / 1,
      positions: for([x, y, z] <- positions, do: {x / 1, y / 1, z / 1})
    }
  end

  defp plates(_plates), do: nil

  # The boss's level from its `creatures` row (`level: [min, max]`, derived).
  defp creature_level(encounter, creature_id) do
    encounter
    |> Map.get("creatures", [])
    |> Enum.find_value(fn
      %{"creature_id" => ^creature_id, "level" => [level | _]} when is_integer(level) -> level
      _ -> nil
    end)
  end

  defp encounter_creature(%{"creature_id" => %{"normal" => id}}), do: id
  defp encounter_creature(%{"creature_id" => id}) when is_integer(id), do: id
  defp encounter_creature(_), do: nil

  # `{difficulty, Creature2 id}` of an encounter (normal first, then veteran): the same
  # script binds to each.
  defp encounter_creature_list(%{"creature_id" => %{} = ids}),
    do: Enum.sort_by(ids, fn {difficulty, _} -> if difficulty == "normal", do: 0, else: 1 end)

  defp encounter_creature_list(encounter),
    do: for(id <- List.wrap(encounter_creature(encounter)), do: {"normal", id})

  # `[{"veteran", id}]` of an encounter whose normal creature is met on veteran too (it names no veteran one) and
  # whose script differs there: an ability, a phase or a value of its own.
  defp veteran_of_normal(%{"creature_id" => %{"normal" => id} = ids}, enc) when is_integer(id) and not is_map_key(ids, "veteran"),
    do: if(differs?(enc), do: [{"veteran", id}], else: [])

  defp veteran_of_normal(_encounter, _enc), do: []

  defp differs?(enc) do
    [normal, veteran] = for difficulty <- ["normal", "veteran"], do: enc |> Map.put("difficulty", difficulty) |> parse_encounter()
    Map.delete(normal, :difficulty) != Map.delete(veteran, :difficulty)
  end

  @doc """
  The script arguments for a run at `difficulty` (`"normal"`, `"veteran"`): a spec that carries another for that
  difficulty (`:by_difficulty`, `BezgelorWorld.Script.Registry`) gives that one, everything else itself.
  """
  @spec for_run(term(), String.t()) :: term()
  def for_run(%{by_difficulty: %{} = specs} = spec, difficulty), do: Map.get(specs, difficulty) || spec
  def for_run(args, _difficulty), do: args

  # Every Creature2 id of an encounter (normal first, then veteran).
  defp encounter_creatures(encounter), do: encounter |> encounter_creature_list() |> Enum.map(&elem(&1, 1))


  # -- parsing --------------------------------------------------------------------------

  @doc "A spec map from a JSON encounter block (string keys) or Elixir data (atom keys)."
  @spec parse_encounter(map()) :: map()
  def parse_encounter(enc) do
    difficulty = to_string(get(enc, :difficulty, "normal") || "normal")
    # (`tuning` is already keyed by difficulty and is read as it is)
    tuning_raw = get(enc, :tuning)
    enc = enc |> Map.drop([:tuning, "tuning"]) |> resolve(difficulty) |> Map.put(:tuning, tuning_raw)

    phases =
      enc
      |> get(:phases, [])
      |> Enum.filter(&for_difficulty?(&1, difficulty))
      |> Enum.map(fn p ->
        %{
          id: get(p, :id),
          health_below: get(p, :health_below, 100) / 1,
          on_enter: actions(get(p, :on_enter, []))
        }
      end)
      |> Enum.sort_by(& &1.health_below, :desc)

    phases = if phases == [], do: [%{id: 1, health_below: 100.0, on_enter: []}], else: phases

    %{
      name: get(enc, :name, "Encounter"),
      creature_id: get(enc, :creature_id),
      difficulty: difficulty,
      leash_range: (get(enc, :leash_range, @default_leash) || @default_leash) / 1,
      run_speed: run_speed(get(enc, :run_speed)),
      aggro_range: get(enc, :aggro_range),
      aggressive: get(enc, :aggressive, false) == true,
      passives: List.wrap(get(enc, :passives, [])),
      despawn_on_reset: get(enc, :despawn_on_reset, false),
      auto_attack: get(enc, :auto_attack, true),
      stationary: get(enc, :stationary, false),
      helpers_inherit: get(enc, :helpers_inherit, false) == true,
      fixed_facing: get(enc, :fixed_facing, false) == true,
      interrupt_armor: get(enc, :interrupt_armor),
      interrupt_armor_recharge: get(enc, :interrupt_armor_recharge, true) != false,
      cc_immune: get(enc, :cc_immune, false) == true,
      combat_prerequisites: get(enc, :combat_prerequisites, false) == true,
      ability_gap_ms: get(enc, :ability_gap_ms),
      abilities_on_swing: get(enc, :abilities_on_swing, false) == true,
      moo_spell: get(enc, :moo_spell),
      events: get(enc, :events, true) != false,
      on_spawn: actions(get(enc, :on_spawn, [])),
      on_aggro: actions(get(enc, :on_aggro, [])),
      on_reset: actions(get(enc, :on_reset, [])),
      on_death: actions(get(enc, :on_death, [])),
      phases: phases,
      abilities:
        enc
        |> get(:abilities, [])
        |> Enum.filter(&for_difficulty?(&1, difficulty))
        |> Enum.with_index()
        |> Enum.map(&ability/1),
      enrage: enrage(get(enc, :enrage)),
      label: get(enc, :provenance),
      creature_ids: Enum.uniq(List.wrap(get(enc, :creature_ids, [])) ++ List.wrap(get(enc, :creature_id))),
      encounter_id: get(enc, :encounter_id),
      module: module(get(enc, :module)),
      tuning: tuning(get(enc, :tuning)),
      extra: get(enc, :extra, %{})
    }
  end

  # `script.module`: the module that runs the encounter instead of the generic
  # `Script.Encounter` (a boss with bespoke mechanics), under BezgelorWorld.Scripts.
  defp module(nil), do: nil
  defp module(m) when is_atom(m), do: m
  defp module(name) when is_binary(name), do: Module.concat(BezgelorWorld.Scripts, name)

  # `tuning`: per difficulty ("normal", "veteran"), `health` (maximum health)
  # and `damage_scale` (multiplies its damage).
  defp tuning(nil), do: %{}

  defp tuning(t) do
    Map.new(t, fn {difficulty, v} ->
      {to_string(difficulty), %{health: get(v, :health), damage_scale: get(v, :damage_scale)}}
    end)
  end

  # Every object whose keys are only "normal" / "veteran" is a value that differs by
  # difficulty: replaced by the one for this difficulty (anywhere in the block: spell ids,
  # times, thresholds, creature ids and levels of adds, interrupt armor).
  defp resolve(%{} = map, difficulty) when not is_struct(map) do
    keys = map |> Map.keys() |> Enum.map(&to_string/1)

    if keys != [] and Enum.all?(keys, &(&1 in ["normal", "veteran"])) do
      value =
        Enum.find_value([difficulty, "normal"], fn d ->
          Enum.find_value(map, fn {k, v} -> if to_string(k) == d, do: {:ok, v} end)
        end)

      case value do
        {:ok, v} -> resolve(v, difficulty)
        nil -> nil
      end
    else
      Map.new(map, fn {k, v} -> {k, resolve(v, difficulty)} end)
    end
  end

  defp resolve(list, difficulty) when is_list(list), do: Enum.map(list, &resolve(&1, difficulty))
  defp resolve(value, _difficulty), do: value

  defp for_difficulty?(item, difficulty) do
    case get(item, :difficulty) do
      nil -> true
      d when is_list(d) -> difficulty in Enum.map(d, &to_string/1)
      d -> to_string(d) == difficulty
    end
  end

  defp ability({a, index}) do
    %{
      index: index,
      name: get(a, :name, "ability #{index}"),
      spell4_id: get(a, :spell4_id),
      veteran_spell4_id: get(a, :veteran_spell4_id),
      first_ms: get(a, :first_ms, get(a, :every_ms, 10_000)),
      every_ms: get(a, :every_ms),
      resume_ms: get(a, :resume_ms),
      jitter_ms: get(a, :jitter_ms, 0),
      target: target(get(a, :target, "target")),
      phases: get(a, :phases),
      hazard: hazard(get(a, :hazard)),
      burst: burst(get(a, :burst)),
      while_casting: get(a, :while_casting, false) == true,
      draw_telegraphs: get(a, :draw_telegraphs, true) != false,
      hold_facing: get(a, :hold_facing, false) == true,
      stand_ms: get(a, :stand_ms),
      field: get(a, :field, false) == true,
      anchor: get(a, :anchor, false) == true,
      turn: turn(get(a, :turn)),
      target_range: target_range(get(a, :target_range)),
      tracks_target: get(a, :tracks_target, false) == true,
      stands_through_phases: get(a, :stands_through_phases, false) == true,
      around_m: get(a, :around_m),
      actions: actions(get(a, :actions, [])),
      at_most: get(a, :at_most),
      after_cast: after_cast(get(a, :after_cast)),
      label: get(a, :provenance)
    }
  end

  defp after_cast(nil), do: nil
  defp after_cast(a), do: %{after_ms: get(a, :after_ms), actions: actions(get(a, :actions, []))}

  defp turn(nil), do: nil

  defp turn(t) do
    steps = max(get(t, :steps, 1), 1)

    %{
      after_ms: get(t, :after_ms, 0),
      steps: steps,
      every_ms: get(t, :every_ms, 500),
      step_radians: get(t, :turns, 1.0) * 2 * :math.pi() / steps
    }
  end

  defp target_range("spell"), do: :spell
  defp target_range(r) when is_number(r), do: r / 1
  defp target_range(_), do: nil

  defp burst(nil), do: nil
  defp burst(b), do: %{count: get(b, :count, 1), every_ms: get(b, :every_ms, 1_000)}

  defp hazard(nil), do: nil

  defp hazard(h) do
    %{
      creature: get(h, :creature),
      linger_ms: get(h, :linger_ms, 3_000),
      own_reach: get(h, :own_reach, false) == true,
      leaves: leaves(get(h, :leaves)),
      level: get(h, :level),
      faction: get(h, :faction),
      damage_scale: get(h, :damage_scale),
      cast_at: if(to_string(get(h, :cast_at, "")) == "player", do: :player, else: :self),
      at: if(to_string(get(h, :at, "")) == "self", do: :self, else: :target),
      moves: moves(get(h, :moves))
    }
  end

  defp moves(nil), do: nil
  defp moves(m), do: %{spell4_id: get(m, :spell4_id), metres: get(m, :metres), ms: get(m, :ms), behind_m: get(m, :behind_m, 0)}

  defp leaves(nil), do: nil
  defp leaves(l), do: %{spell4_id: get(l, :spell4_id), after_ms: get(l, :after_ms, 0), every_ms: get(l, :every_ms, 1_000)}

  defp enrage(nil), do: nil
  defp enrage(e), do: %{after_ms: get(e, :after_ms), actions: actions(get(e, :actions, []))}

  @doc "JSON actions (see the moduledoc) to action tuples; Elixir tuples pass through."
  def actions(list), do: list |> List.wrap() |> Enum.reject(&is_nil/1) |> Enum.flat_map(&action/1)

  defp action(tuple) when is_tuple(tuple), do: [tuple]

  defp action(%{} = a) do
    a = Map.new(a, fn {k, v} -> {to_string(k), v} end)

    cond do
      Map.has_key?(a, "cast") -> [{:cast, :self, a["cast"], target(a["target"] || "target")}]
      Map.has_key?(a, "say") -> [{:say, :self, text(a["say"])}]
      Map.has_key?(a, "yell") -> [{:yell, :self, text(a["yell"])}]
      Map.has_key?(a, "emote") -> [{:emote, :self, a["emote"]}]
      Map.has_key?(a, "story_panel") -> [story_panel(a)]
      Map.has_key?(a, "spawn") -> [spawn_action(a)]
      Map.has_key?(a, "despawn") -> [{:despawn, despawn_target(a["despawn"])}]
      Map.has_key?(a, "signal") and is_integer(a["signal"]) ->
        [{:signal, {:creature_id, a["signal"]}, a["name"], Map.get(a, "data", %{})}]

      Map.has_key?(a, "signal") -> [{:signal, String.to_atom(a["signal"]), a["name"], Map.get(a, "data", %{})}]
      Map.has_key?(a, "set_phase_after") -> [{:timer, {:enter_phase, a["phase"]}, a["set_phase_after"]}]
      Map.has_key?(a, "flags") -> [{:set_flags, :self, Map.new(a["flags"], fn {k, v} -> {String.to_atom(k), v} end)}]
      Map.has_key?(a, "interrupt_armor") -> [{:set_interrupt_armor, :self, a["interrupt_armor"]}]
      Map.has_key?(a, "threat_reset") -> [{:threat_reset, :self}]
      Map.has_key?(a, "damage_scale") -> [{:set_damage_scale, :self, a["damage_scale"] / 1}]
      Map.has_key?(a, "public_event") -> [public_event_action(a)]
      # (the target is resolved by the encounter when the ability fires)
      Map.has_key?(a, "fixate") ->
        [{:fixate, {:spawned, String.to_atom(a["fixate"])}, fixate_target(a["target"]), a["ms"] || 15_000}]

      Map.has_key?(a, "hurt") -> [{:hurt, players_ref(a["hurt"]), a["amount"], nil}]
      Map.has_key?(a, "push") -> [{:push, players_ref(a["push"]), List.to_tuple(a["to"])}]
      true -> raise ArgumentError, "unknown encounter action #{inspect(a)}"
    end
  end

  defp story_panel(a) do
    type =
      case a["type"] || "urgent" do
        t when is_integer(t) ->
          t

        t ->
          Enum.find_value(ServerStoryPanelCustomShow.types(), fn {name, n} -> if Atom.to_string(name) == t, do: n end) ||
            raise ArgumentError, "unknown story panel type #{inspect(t)} in #{inspect(a)}"
      end

    {:packet, :players, ServerStoryPanelCustomShow.new(type, a["story_panel"], duration_ms: a["ms"] || 5_000)}
  end

  defp text(id) when is_integer(id), do: {:text_id, id}
  defp text(list) when is_list(list), do: Enum.map(list, &text/1)
  defp text(string) when is_binary(string), do: string

  defp spawn_action(a) do
    opts =
      [
        tag: a["tag"],
        count: a["count"] || 1,
        aggro: a["attack"] == true,
        faction: a["faction"],
        level: a["level"],
        loot: if(a["loot"] == true, do: true),
        experience: a["experience"]
      ]
      |> Enum.reject(fn {_, v} -> is_nil(v) end)

    where =
      case {a["at"], a["angle"]} do
        # (`angle`, degrees, opt-in: where on the ring it stands, for one-by-one spawns that would else share a point)
        {nil, angle} when is_number(angle) ->
          {:around, :self, (a["radius"] || 5.0) / 1, angle * :math.pi() / 180}

        {nil, _} ->
          {:around, :self, (a["radius"] || 5.0) / 1}

        {[x, _, _] = point, _} when is_number(x) ->
          List.to_tuple(point)

        {points, _} when is_list(points) ->
          Enum.map(points, &List.to_tuple/1)
      end

    {:spawn, a["spawn"], where, opts}
  end

  defp fixate_target("random_player"), do: :random_player
  defp fixate_target(_), do: :ability_target

  defp players_ref("players"), do: :players
  defp players_ref("target"), do: :target

  defp despawn_target("self"), do: :self
  defp despawn_target(tag), do: {:spawned, tag}

  defp public_event_action(%{"public_event" => "advance"} = a),
    do: {:public_event, :advance, a["event"], a["objective"], a["amount"] || 1}

  defp public_event_action(%{"public_event" => "complete"} = a),
    do: {:public_event, :complete, a["event"], String.to_atom(a["result"] || "success")}

  defp public_event_action(%{"public_event" => "start"} = a), do: {:public_event, :start, a["event"]}

  defp target(t) when t in [:target, :self, :random_player, :random_other, :nearest, :farthest, :all_players, :wounded_ally], do: t
  defp target("wounded_ally"), do: :wounded_ally
  defp target("random_other"), do: :random_other
  defp target("all_players"), do: :all_players
  defp target("target"), do: :target
  defp target("self"), do: :self
  defp target("random_player"), do: :random_player
  defp target("nearest"), do: :nearest
  defp target("farthest"), do: :farthest
  defp target(other), do: raise(ArgumentError, "unknown target #{inspect(other)}")

  defp run_speed(speed) when is_number(speed) and speed > 0, do: speed / 1
  defp run_speed(_speed), do: nil

  defp get(map, key, default \\ nil) do
    case Map.fetch(map, key) do
      {:ok, v} -> v
      :error -> Map.get(map, Atom.to_string(key), default)
    end
  end
end
