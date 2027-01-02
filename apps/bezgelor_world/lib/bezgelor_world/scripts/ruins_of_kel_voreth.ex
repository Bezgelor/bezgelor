defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth do
  @moduledoc """
  The Ruins of Kel Voreth (world 1336, a dungeon): what the bosses' encounter
  scripts (`ruins-of-kel-voreth.json`, `Script.Encounter`) do not do by
  themselves. Runs once per instance. Research and the label of every value:
  `docs/research/2026-10-12-kel-voreth.md`, `docs/dungeons/ruins-of-kel-voreth.md`.

    * starts public event 161 "Forging an Armageddon" and leaves its briefing
      (objective 1695) Active: the Comm Call is not played here, and the receiver's activation
      prerequisite 19203 holds while 1695 is Active (value 1, PublicEventStatus Active). Completing
      it on entry turned the hand-in off (designed-values.md, Ruins of Kel Voreth);
    * the hand-in of the Dominion quest [Dungeon] Into the Flames (9446): its receiver, the Toric Antevian
      hologram (Creature2 47082, `questIdReceive00` 9446), stands at the quest's receiver location
      (WorldLocation2 45073, in this world) and nowhere else: its activate and anim-state prerequisite 19203
      is this event's objective 1695 Active, so a copy at the alternate location in Auroria could not be
      used (GitHub #1948);
    * the doors (`doors` of the instance data): the Act 2 gate, bound to the
      map's door prop it stands for (`active_prop_id`), opens when Grond is
      down, the Drokk door closes behind the group while Drokk is engaged, the
      forcefield after Drokk opens when he is down;
    * Grond's **Bone Cages**: the cages stand in the Blood Pit from the start (a community tester's report
      of retail) and stay, at the retail places of the instance data (`bone_cages` of the
      `grond` encounter: the Jabbithole archive's sightings of Creature2 54294); a player or a flea within 2.5 m of a cage is clamped (Bone Clamp
      40784: stun 3.5 s) and the cage is spent for 25 s. A ready cage lies in the ground; it springs up
      when it clamps and stands until it is ready again. After the veteran
      enrage the cages stay spent until a reset. A player caught while Grond is engaged fails challenge 975;
    * the exo-lab **Phase Blast** (Eldan ruins): every 25 s, while the Eldan
      Phase Monitors are not all disabled (objective 459), a blast falls near a
      player near a blaster, or under it (each blaster on its own rhythm, players near or not: 20 s on, then 7 to 15 s
      off, following a player near it); being hit before the Exanite Forge's entrance fails challenge 847,
      reaching the entrance without a hit wins it;
    * the **challenges** of the event: a death fails 845, a Phase Blast that hit a
      player 847, a Homing Barrage hit while Drokk is engaged 976, a Sphere of Primal
      Fire reaching Trogun 977 (signal `trogun_stack`); each loss is an
      `encounter.mechanic` game event;
    * **Trogun's death** (signal `boss_down`) completes his objective, earns the
      timer bonus 3202 when within 40 minutes of the zone loading and completes the
      event; `instance.completed` is emitted per player when the event ends (medal
      by points, `Definitions`: event 161).
  """
  use BezgelorWorld.Script, map: 1336

  alias BezgelorWorld.Script.{Context, Encounter}
  alias BezgelorData.Instances
  alias BezgelorWorld.Scripts.Expedition
  alias BezgelorWorld.Zone.SpringTrap
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow

  require Logger

  @event 161
  @timer_bonus 3202
  @bonus_minutes 40

  @deathless 845
  @dodging 847
  @bone_dancing 975
  @sky_falling 976
  @trogun_man 977

  # Grond's arena (WorldLocation2 25145); the cages come from the instance data, the ring
  # is only the fallback for data without `bone_cages` (guess).
  @arena {195.41, -899.36, 225.65}
  @cage_radius 38.0
  @cage_count 8
  @world 1336
  @cage 54294
  @cage_reach 2.5
  @cage_poll_ms 500
  # (the cage's poses and times are the shared trap cycle, `Zone.SpringTrap`: in the ground, the
  # spring's 1.2 s animation and standing, and 25 s of rest before it is ready again)
  @bone_clamp 40_784
  @fleas [33_837, 56_485]
  # A flea is there to be led into a cage, so it follows as far as Grond does (his `leash_range`), not the 40 m of an
  # ordinary creature (designed).
  @flea_leash 90.0
  # The Blood Pit's ring (gladiators, necromancers, their slaves; normal and veteran ids). When objective 445 is
  # done (three of them down) the rest leave the arena and go (a community tester's report of retail); they walk to
  # the top of the stairs out of the pit (a tester's /loc), and are gone when they get there. They go over the
  # arena's floor to the foot of the stairs first (16 m short of the top towards the ring's middle, at the height of
  # the client's terrain there; guess): straight to the top, 11.6 m over the floor, they rose through the air (a
  # community tester, in game).
  @pit_ring [51_068, 51_069, 50_991, 50_992] ++ Enum.to_list(37_119..37_128)
  @pit_exit {264.21, -887.47, 292.66}
  @pit_stairs_foot {252.75, -897.75, 281.5}
  @pit_walk 7.0
  # Grond waits behind his gate (32778) from the start, passive and invulnerable (his spawn in the instance data: a
  # tester's /loc); when 445 is done the gate opens and he walks into the middle of the arena (WL25145), where he is
  # an ordinary boss again (a community tester's report of retail: in about 10 s).
  # The show fight of the ring (a community tester, retail): about every 30 s a gladiator swings Mighty Swing at his
  # slaves; they fly back, lose some health, have it back at once and come in again. The swing is the spell's
  # animation and telegraph only (the slaves are spared); the flight is the script's.
  @pit_gladiators [51_068, 51_069]
  @pit_slaves Enum.to_list(37_119..37_128)
  @pit_swing 49_913
  @pit_swing_ms 2_000
  @pit_swing_every 30_000
  @pit_knock 5.0
  @pit_knock_speed 15.0
  @pit_back_speed 3.0
  @grond [32_534, 32_535]
  @grond_gate 32_778
  @grond_walk_ms 10_000

  @blasters [33_090, 33_091]
  @blast_spell 36_864
  # A community tester (retail video https://youtu.be/VCM6cmoxlXg?t=435): the beams are on for 20 s (Phase Blast's
  # cast) with a pause of 7 to 15 s between. A community tester: a beam wanders at random up to 60 m (from its
  # blaster: @blast_range) and goes after a player who comes within 20 m of it (speed: guess).
  @blast_active_ms 20_000
  @blast_pause_ms {7_000, 15_000}
  @blast_follow_range 20.0
  @blast_follow_speed 3.0
  @blast_follow_ms 500
  @blast_range 60.0
  @blast_scatter 8.0
  @blast_poll_ms 1_000
  # (with no terrain file: the blasters hang about 10 m over their monitors, the instance data)
  @blast_drop 10.0
  # (a beam wanders no higher or lower than this from the ground under its blaster: guess)
  @blast_step 3.0
  # (the blasters hang 25 to 35 m over the ruins' ground: the client's terrain under the instance data's blasters)
  @blast_ground_below 50.0
  # (its pulses take only who is within this many metres of the circle's height, not a player high up in the beam:
  # a community tester, in game; the value a guess)
  @blast_height 5.0
  @hazard 56_572
  # The exo-lab puzzle (a community tester's account of retail): a Monitoring Station (33764) raises the Eldan
  # platforms by it, which lead up to a Phase Monitor (33768); using the monitor turns off the Phase Blaster that
  # hangs over it. The platforms are the map's props PRP_PlayerPaths_Explorer_EldanPlatform_004 (osundungeon's
  # area files: id, position, yaw; derived), each drawn through an Eldan Energy Platform (33763, a door unit with
  # no model, "e459" like the puzzle's other units). Shut (State0) the prop is drawn, open (State1) it is not (a
  # community tester in game: opening them at the station made them vanish), so they are opened (gone) at load
  # and shut (drawn) when their station is used.
  # Which station raises which platforms: the nearest (designed). The monitor by 559/406 has no platforms.
  @platform 33_763
  @station 33_764
  @monitor 33_768
  @monitor_reach 16.0
  @platforms [
    {{530.0, -873.5, 529.0},
     [
       {1_570_859, {529.05, -870.12, 524.10}, 167.7},
       {1_570_952, {522.49, -867.84, 525.69}, 281.0},
       {1_570_956, {517.09, -864.73, 529.34}, 255.6}
     ]},
    {{620.76, -863.07, 606.18},
     [
       {1_570_983, {633.57, -861.29, 606.16}, 132.9},
       {1_570_985, {626.49, -858.50, 608.36}, 155.7}
     ]},
    {{664.21, -859.39, 723.27},
     [
       {1_570_991, {662.35, -854.04, 705.07}, 117.1},
       {1_570_994, {655.23, -851.20, 701.28}, 83.0},
       {1_570_997, {647.09, -848.28, 701.86}, 64.5},
       {1_613_556, {667.81, -856.83, 712.75}, 153.7}
     ]},
    {{572.0, -873.5, 781.0},
     [
       {1_571_265, {572.82, -870.80, 786.92}, 113.8},
       {1_571_267, {578.10, -867.34, 780.63}, 95.1},
       {1_571_275, {579.09, -864.24, 772.82}, 72.4},
       {1_571_277, {576.84, -862.13, 766.36}, 112.5},
       {1_571_280, {570.30, -858.51, 765.96}, 87.3}
     ]}
  ]
  @hostile 691

  # The optional objectives open as the dungeon goes (a community tester's report of retail): after Grond the slaves
  # (450), the data storages (456), Gurka (453) and the exo-lab challenge "Dodging Defense" (847), on veteran also the
  # Mechano Slavers (448) and the Battlesworn and Darkwitches (447); after Drokk the war supplies (451) and the forges
  # (461); at the entrance of the forges the Osun elimination (846, 15 Osun in 10 minutes: the table's count and
  # failure time).
  @after_grond [450, 456, 453, 847]
  @after_grond_veteran [448, 447]
  @after_drokk [451, 461]
  @osun_elimination 846
  # (guess: the first group of the forges, the Voreth Gladiator and his slaves at a tester's /loc)
  @forge_entrance {457.15, -858.95, 815.21}
  @forge_entrance_range 30.0
  @forge_poll_ms 1_000

  # Patrols (a community tester's /loc in retail): {leader Creature2 ids, start, [points], mode}; the pack walks
  # together, each member keeping its place beside the leader. The speed is a guess.
  @patrols [
    {[37_110, 37_111], {465.62, -844.59, 423.31}, [{546.42, -861.61, 442.99}], :back_and_forth},
    {[37_113, 37_114], {575.70, -875.63, 528.74},
     [{616.91, -875.46, 555.60}, {643.66, -874.90, 514.49}, {604.38, -874.70, 485.36}], :cyclic},
    {[37_113, 37_114], {621.48, -872.84, 746.91}, [{622.04, -873.45, 826.86}], :back_and_forth},
    {[32_606, 32_607], {320.30, -814.95, 606.43}, [{224.09, -814.96, 683.79}], :back_and_forth},
    {[32_606, 32_607], {280.69, -814.95, 729.08}, [{290.85, -814.95, 786.79}], :back_and_forth},
    {[32_606, 32_607], {180.83, -787.20, 830.72}, [{223.85, -787.20, 862.11}], :back_and_forth}
  ]
  @patrol_speed 2.0
  @patrol_pack 12.0
  # (who walks with a leader: its drones, its Mechano Slaver, its hounds)
  @patrol_members [37_791, 37_792, 32_547, 32_549, 32_727, 32_726]
  @hounds [32_727, 32_726]
  @beastmasters [32_606, 32_607]
  # (a community tester, in game: the Beastmaster walks about 10 m ahead of his hounds; they kept 15 m of time behind
  # him on his path, so on a back-and-forth path they met him at each end and walked along with him)
  @hound_trail 10.0
  # (the hounds beside each other, either side of his track, about 5 m apart: a community tester, in game)
  @hound_side 2.5
  @hound_follow_ms 500
  # Both difficulties (the tester, retail): when the group draws near Drokk, a Protector with a drone at each side
  # comes out of his room for each of two places and walks there: the tester's in-game /loc of each Protector in
  # retail (x, y, z, yaw in degrees); its drones 2 m to its sides (guess). Out at 120 m, 8 m/s (the tester: sooner
  # than 80 m and twice 4 m/s; both still guesses). There they are ordinary creatures (the tester, retail: they
  # fight by the usual rules, when attacked or when a player comes in reach). The packs at the tester's /loc on the
  # way (kv-drokk-p1, kv-drokk-p2) stand.
  @drokk_at {596.36, -882.84, 976.53}
  @drokk_guard_range 120.0
  # ({protector place, yaw in degrees})
  @drokk_guards [
    {{573.55, -882.83, 929.48}, 3.01},
    {{618.63, -882.84, 933.54}, -1.73}
  ]
  # The walls round Drokk's floor (map props PRP_Walls_Generic_BossIndicator_Hexagon_001 of osundungeon's area files:
  # id, position, yaw; derived): a community tester saw them rise when Drokk is pulled (retail). Each is drawn through
  # a door unit bound to the prop (ActivePropId): open (down) until the pull, shut (up) while he fights. Unbound, the
  # client drew them standing all the time. The unit is the Drokk door's Creature2 (34155, a door with no model).
  # Trogun's arena has three of them (map props of osundungeon's area files; derived): bound the same way, down until
  # he is pulled and again when he is down or resets. Unbound, the client drew them standing for good: a community
  # tester could not get past the one at 41.22/932.72 (in game).
  @trogun_walls [
    {2_697_115, {37.76, -720.64, 931.9}, -156.3},
    {2_697_119, {-21.71, -721.72, 909.11}, -179.9},
    {2_697_123, {61.85, -721.53, 989.87}, -138.6}
  ]
  @drokk_walls [
    {2_697_142, {548.35, -868.42, 899.54}, 150.2},
    {2_697_141, {543.79, -869.96, 944.34}, 123.3},
    {2_697_132, {594.90, -869.26, 880.70}, 180.0},
    {2_697_136, {643.30, -869.37, 899.96}, 207.8},
    {2_697_135, {648.54, -871.40, 947.48}, 232.8}
  ]
  # (normal and veteran Creature2 ids: the packs stand on both difficulties, only their objective 448 is veteran's)
  # Linked pairs (a community tester, retail: "gelinkt"): an Enslaved Augmentor and the Mechano Slaver of its pack
  # pull together, as far apart as they stand. By the places they spawn at (the tester's /loc; the two patrolling
  # pairs too); each is the nearest of its kind within @link_reach of its place.
  @augmentors [37_113, 37_114]
  @slavers [32_547, 32_549]
  @links [
    {{647.55, -863.08, 612.79}, {609.72, -863.09, 611.53}},
    {{658.32, -873.59, 761.10}, {679.38, -873.50, 784.87}},
    {{575.70, -875.63, 528.74}, nil},
    {{621.48, -872.84, 746.91}, {631.98, -873.45, 742.76}}
  ]
  @link_reach 6.0
  @link_poll_ms 500
  # (a community tester, retail: a Beastmaster and his hounds, "the whole group", pull together) Each pack of the
  # instance data (its spawns with a `pack`) is linked the same way; the Blood Pit's show is not (its own script).
  @pack_reach 1.0
  # Darkwitch or Battlesworn (a community tester, retail): their places are always the same, which of the two stands
  # on one is chance; each place takes one of them by lot when the instance starts.
  @casters [{32_618, 32_555}, {32_619, 32_556}]
  # Drokk's stages on normal (a community tester's retail videos and report, 2026-12-19): at 80 % and at 50 % he walks
  # to his gate and is gone; the stage starts then. At 80 % Bombshells fly out of the gate, each to its place of a
  # grid that leaves no free spot once their 16 m telegraphs are out, cast Detonate there and blow up, each when its
  # own way is done; he comes back when the last is gone. At 50 % Destructo Constructs come out one by one, each
  # called on a player (the Tracking Beacon's warning) and chasing them. Below 50 % three Bombshells fly to players
  # each time. In phase 3 (and 5) the Suppression Waves go on while nobody hurts him, then every 25 s.
  @drokk_ids [32_536, 32_539]
  @drokk_gate {596.75, -882.83, 986.50}
  @drokk_walk 7.0
  # (longer than any stage: his return lets him go)
  @drokk_away_ms 120_000
  @bomb_ids %{0 => 35_538, 1 => 56_497}
  @construct_ids %{0 => 35_424, 1 => 56_496}
  @bomb_fly 12.0
  # (the grid: rows from the tester's first Bombshell, 596.40 / 973.97, 25 m apart as the three Bombshells the data
  # had stood (23.3 m and 27.2 m), staggered rows so the 16 m circles leave no gap; every place within 58 m of the
  # floor's middle, the walls' ring: no gap within 50 m of it)
  @bomb_first {596.40, -882.83, 973.97}
  @bomb_step 25.0
  @floor_middle {595.6, -882.83, 914.0}
  @bomb_reach 58.0
  @detonate_ms 6_000
  @constructs 10
  @construct_every_ms 5_000
  @tracking_beacon 63_237
  @beacon_warning 318_681
  @suppression_wave 59_041
  @wave_first_ms 13_000
  @wave_again_ms 3_500
  @wave_every_ms 25_000
  # (while he casts something else: looked at again this often)
  @wave_busy_ms 500
  # Enslave (a community tester's report of retail): every player is put out of the Suppression Wave's reach (its
  # rings go out to 45 m from him) yet inside the walls (49.6 m from the floor's middle to the nearest), each with an
  # Enslavement Unit of their own that holds them on its 9 m tether; never two players within 9 m of one unit.
  # The units stand at the five places the Jabbithole archive saw them at (its sightings of "Enslavement Unit",
  # whole metres; 39 to 46 m from where Drokk mostly stood, 15 to 18 m apart), the middle one first, then outward;
  # each player 3 m beyond their unit, away from Drokk (guess).
  @enslave_units [
    {597.0, -882.83, 911.0},
    {582.0, -882.83, 913.0},
    {614.0, -882.83, 917.0},
    {567.0, -882.83, 923.0},
    {627.0, -882.83, 927.0}
  ]
  @enslave_player_off 3.0
  # (Enslave's tether, the Enslavement Units' 39274; freed on a reset within Drokk's 200 m leash and some)
  @enslave_tether 39_274
  @drokk_free_range 250.0
  @enslave_ids %{0 => 35_418, 1 => 35_419}
  @protector %{0 => 37_110, 1 => 37_111}
  @probe %{0 => 37_791, 1 => 37_792}
  @guard_side 2.0
  @guard_speed 8.0

  @homing_barrage 39_342
  @phase_blast 36_864
  @trogun_objective 449
  @trogun [32_531, 32_533]
  @trogun_forge {-16.28, -737.08, 998.57}
  @trogun_forge_yaw 119.48
  @trogun_walk 10.0
  # The exit portal (Leave the Ruins of Kel Voreth, InstancePortal 42) comes when Trogun is down (a community tester,
  # retail): the map script spawns it on the place the instance data gives its exit (`spawned_by: script`).
  @exit_portal 40_771
  @exit_display 22_237
  @portal_entity 14
  # Trogun's floor (a community tester's report of retail after free-to-play, 2026-12-19; their in-game /loc, their
  # videos, and the Datacube's sightings of the Fissure, creature 7826, x and z: the places checked in game).
  # The opening's Exanite Weapon (17.6 s): three waves of Fissures (Creature2 51431, veteran 67360) break open, 3.0,
  # 7.4 and 11.5 s after it begins (green, red, yellow); each erupts (Inferno 51991: its 1.5 s cast, then the hit)
  # and from then throws a fireball about every second at a spot within 10 m (Fireball 51976, its 2 m telegraph,
  # then 53110). When the opening is over the four inner ones go; the other six stay until the next Exanite Weapon.
  @fissure_waves [
    [{-1.0, 921.0}, {-13.0, 972.0}, {49.0, 973.0}, {4.0, 990.0}],
    [{-22.0, 925.0}, {32.0, 1004.0}, {-6.0, 946.0}, {28.0, 981.0}],
    [{21.0, 953.0}, {33.0, 940.0}]
  ]
  @fissure_inner [{-6.0, 946.0}, {28.0, 981.0}, {21.0, 953.0}, {33.0, 940.0}]
  @fissure_wave_ms [3_000, 7_400, 11_500]
  # Exanite Weapon's Rock Show (proxy 52521 of 38802 at 700 ms: a 32.1 m circle, a knockback and a hit every 0.5 s
  # for 14 s, then 1.5 s safe from the next knockback); the engine does not cast a proxy of a cast still in its cast
  # bar, so an unseen unit at the forge casts it.
  @rock_show 52_521
  @exanite_weapon 38_802
  @rock_show_ms 700
  # Its knockback: row 124164 is a Knockback (CCState 16) whose CCStateAdditionalData 27 names Generic Knockback -
  # 20m (36217: a ForcedMove away from the caster, 20 m in 750 ms, 4 m high); with it the player takes a Fluff of
  # 1.5 s (124169) and is not knocked again while it lasts (prerequisite 22227). The engine moves no player for a
  # Knockback (Spell.AuraEffects cc_move/6: creatures only), so the script throws them (`{:push, ..., flight:}`), at
  # each of the circle's pulses (500 ms, 14 s) the players in it, from where the unseen unit stands (client tables).
  @rock_circle {-20.63, 1001.03}
  @rock_radius 32.1
  @rock_pulse_ms 500
  @rock_pulses 28
  # (20 m, the client's 36217; a community tester's retail /loc: thrown from -9.77/993.05 to 6.72/979.03, 21.6 m
  # straight away from the forge)
  @rock_knock_m 20.0
  @rock_knock_ms 750
  @rock_knock_height 4.0
  @rock_safe_ms 1_500
  # (no knockdown: the flight's own animation is the fall a community tester saw on retail)
  @fissure %{0 => 51_431, 1 => 67_360}
  @fissure_floor -741.5
  @inferno 51_991
  @inferno_cast_ms 1_500
  @inferno_channel 52_014
  @fireball 51_976
  @fireball_every_ms 1_000
  @fireball_reach 10.0
  # (the fireball's 0.5 s cast and its hit, then the throw is done: the base is a 120 s channel the client drew once)
  # (Fireball 51976 is a 0.5 s cast whose cast stays open until its missile (7147, 10 m/s) lands and its effect 97 takes
  # the mark away 1 s on: a launcher throwing every second found its last throw still open and the next did not start
  # (a community tester's server log: 350 throws, 11 landed). Stopping the throw at 0.85 s let them land, but cut the
  # missile off in the air: no fireball was seen flying. So each Fissure has two launchers that throw in turn, 2 s
  # apart each, and a throw is only stopped once it is surely over.)
  @fireball_launchers 2
  @fireball_done_ms 1_900
  @fireball_mark_ms 3_000
  # The two serpent heads breathe fire straight ahead through each Exanite Weapon (Molten Breath 53077: a 2 s cast,
  # then a 17.6 s channel, its 30 degree cone of 24 m from the caster): the tester's /loc of each head. Cast by a
  # Flame Monument (52572, veteran 67362: the encounter's adds), unseen, at each head.
  @serpent_heads [{{-27.87, -733.90, 974.85}, -8.06}, {{0.67, -734.36, 1005.78}, -91.30}]
  @monument %{0 => 52_572, 1 => 67_362}
  @molten_breath 53_077
  @exanite_weapon_ms 17_600
  # Exanite Shards in his second Exanite Weapon (a community tester's retail videos and notes, 2026-12-19): 31 waves of
  # 10 spinning blades, one wave every 0.45 s (the tester, timed in retail footage: a blade reaches where the one
  # ahead of it was in 0.45 s), from his forge out to the barriers in straight lanes; each blade hits a player once, 1.4k (Exanite Shards - Damage 51860: 1.3 x assault power,
  # normal). The blade is Creature2 51370 "Exanite Shard" (client). Spell 51859 starts them in retail only when a state
  # of the game's own script holds (prerequisite 22225, type 47), which we cannot read: the map script throws them.
  #   lanes: 10 over the half circle that faces the floor (the barriers lie between 96 and 184 degrees from the forge,
  #     the floor's farthest Fissures at 79 and 237; centred on the way to where he casts the Call), the lanes evenly
  #     spaced, the whole wave turned by a random amount of up to 9 degrees either way, half the lanes' gap (the tester: wave 1 at 180 and 185
  #     degrees, wave 2 at 181 and 186, wave 3 at 178 and 183; their numbers an example; fixed lanes left a lot of
  #     safe spots);
  #   origin: his place at the forge (derived). UNCLEAR: the one blade timed in retail footage flew a line passing 7 m
  #     from it (see speed), a shifted origin or the /loc's inaccuracy;
  #   reach: 85 m, the barriers 79, 86 and 90 m from the forge (derived from the map props);
  #   speed: 20.7 m/s: one blade timed in retail footage from -9.50/987.89 to 59.76/957.95 (the tester's /loc), 75.5 m
  #     in 3.65 s (measured); it passes its own width in 0.27 s, so a blade is some 5.6 m across (derived);
  #   size: the unit at 1.5 times (its saw is the spell's visual on it: in the footage about 5-6 m across beside a
  #     player, ours looked a little small, the tester; guess);
  #   sway: none, each flies a straight lane (retail videos of a community tester, stills: the rows stay in straight
  #     staggered lines; a sway of up to 5 m was too much, the tester);
  #   hit: 51860's 2 m
  #     ellipsoid on the blade (client), see ExaniteShard.
  @shard 51_370
  @shard_waves 31
  @shard_lanes 10
  @shard_every_ms 450
  @shard_reach 85.0
  @shard_speed 20.7
  @shard_scale 1.5
  @shard_heading 148.0
  @shard_fan 180.0
  @shard_sway 0.0
  # Volcanic Strike (51970, veteran 63106): its 5 m circle lies 7 m ahead of him (TelegraphDamage 7198, its z offset);
  # where it lands it leaves a Fissure, which burns where it lies (Inferno's channel 52014, ticks every 0.5 s) and throws
  # fireballs like the others.
  @volcanic_strikes [51_970, 63_106]
  @volcanic_ahead 7.0
  # Forgemaster's Call (52512): ten Spheres of Primal Fire at once, seven at the tester's places and one out of each of
  # the three Fissures farthest from him (each Fissure goes, a sphere takes its place).
  @sphere 53_854
  @sphere_spots [
    {-2.58, -741.57, 1022.10}, {54.36, -739.11, 1012.35}, {61.09, -741.45, 977.37}, {-7.53, -741.46, 909.39},
    {-38.24, -738.89, 918.66}, {-48.38, -741.58, 978.30}, {-26.76, -736.01, 1002.26}
  ]
  @spheres_from_fissures 3
  @challenges [845, 847, 975, 976, 977]

  # The Toric Antevian hologram (47082), receiver of [Dungeon] Into the Flames (9446), at its receiver
  # location (WorldLocation2 45073).
  @flames_receiver 47_082
  @flames_receiver_at {112.02, -873.84, 58.15}

  @doc "The dungeon's public event."
  def public_event, do: @event

  @doc "Where the receiver of [Dungeon] Into the Flames stands: `{creature_id, position}`."
  def flames_receiver, do: {@flames_receiver, @flames_receiver_at}

  @impl true
  def on_load(ctx) do
    instance = Context.instance(ctx)
    difficulty = (instance && instance[:difficulty]) || 0

    state = %{
      difficulty: difficulty,
      started_at: Context.now(ctx),
      lost: MapSet.new(),
      deaths: 0,
      complete: false,
      cages_up: true,
      grond: false,
      enraged: false,
      spent: MapSet.new(),
      drokk: false,
      defenses_down: false,
      # the blasters in their cycle (beam on, or the pause after it)
      blasting: MapSet.new()
    }

    # (the Blood Pit gate 32777 is not spawned: see the instance data)
    doors = for d <- doors(), d["creature_id"] != 32_777, do: door_spawn(d)
    # (Grond, the event's phase 1 spawn, waits behind his gate until the pit is cleared)
    grond =
      Expedition.phase_actions(1336, 1, if(difficulty == 1, do: :veteran, else: :normal)) ++
        [{:set_flags, {:spawned, :phase_1}, %{passive: true, invulnerable: true}}]

    start = [{:public_event, :start, @event} | normal_thresholds(difficulty)]

    {start ++
       [
         # (designed) the briefing objective (1695) stays Active: the receiver's activation needs it Active
         {:timer, :blast, @blast_poll_ms},
         # (the Bone Cages stand in the Blood Pit from the start: a community tester's report of retail)
         {:timer, :cage_poll, @cage_poll_ms},
         {:timer, :pit_show, 3_000},
         {:timer, :patrols, 2_000},
         {:timer, :drokk_poll, @forge_poll_ms},
         {:timer, :links, @link_poll_ms},
         {:timer, :casters_roll, 1_000},
         {:spawn, @flames_receiver, @flames_receiver_at, %{tag: :flames_receiver, faction: 170, yaw: :math.pi()}},
         {:log, :info, "Ruins of Kel Voreth started (difficulty #{difficulty}, #{inspect(instance && instance.owner)})"}
       ] ++ doors ++ [door(34_155, :open)] ++ drokk_walls() ++ platforms() ++ grond ++ cage_actions(), state}
  end

  # -- the exo-lab puzzle: a station raises its platforms, a monitor turns its blaster off ----------

  @impl true
  def on_activate(_player, %{creature_id: @station, position: at}, _kind, _ctx) do
    {n, _} = Enum.min_by(Enum.with_index(@platforms, &{&2, elem(&1, 0)}), fn {_, s} -> Context.distance(s, at) end)
    [{:door, {:spawned, {:platforms, n}}, :close}]
  end

  def on_activate(_player, %{creature_id: @monitor, position: at}, _kind, ctx) do
    for id <- @blasters,
        b <- Context.creatures(ctx, id),
        Context.distance(b.position, at) <= @monitor_reach,
        # (only while its beam is on: a community tester, retail)
        Enum.any?(Context.spawned(ctx, {:blast, b.guid}), &(Context.creature(ctx, &1) != nil)),
        action <- [{:despawn, b.guid}, {:despawn, {:spawned, {:blast, b.guid}}}],
        do: action
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc "The Eldan platforms of the exo-lab puzzle: `[{station position, [{prop, position, yaw}]}]`."
  def platform_groups, do: @platforms

  defp platforms do
    groups = Enum.with_index(@platforms)

    spawns =
      for {{_station, group}, n} <- groups, {prop, at, yaw} <- group do
        {:spawn, @platform, at, door: true, tag: {:platforms, n}, active_prop_id: prop, yaw: yaw * :math.pi() / 180}
      end

    spawns ++ for({_, n} <- groups, do: {:door, {:spawned, {:platforms, n}}, :open})
  end

  # -- Grond's fleas ---------------------------------------------------------------------------

  @impl true
  def on_add_to_map(%{type: :creature, creature_id: id, guid: guid}, _ctx) when id in @fleas,
    do: [{:set_leash, guid, @flea_leash}]

  def on_add_to_map(_entity, _ctx), do: :ok

  # -- signals from the encounters and the sub-scripts -----------------------------------------

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), boss(data), state(ctx), ctx)

  defp boss(%{"boss" => boss}), do: boss
  defp boss(%{boss: boss}), do: to_string(boss)
  defp boss(_), do: nil

  defp signal("boss_engaged", "grond", state, ctx) do
    mechanic(ctx, "bone_cages", "grond")
    {[], %{state | grond: true}}
  end

  # The cages stay in the pit; after a reset they are all ready again (also after the veteran enrage).
  defp signal("boss_reset", "grond", state, _ctx) do
    {Enum.map(state.spent, &bury/1),
     %{state | grond: false, enraged: false, spent: MapSet.new()}}
  end

  defp signal("boss_down", "grond", state, _ctx) do
    opened = @after_grond ++ if(state.difficulty == 1, do: @after_grond_veteran, else: [])
    {[door(32_779, :open)] ++ activate(opened), %{state | grond: false}}
  end

  defp signal("grond_enrage", _boss, state, _ctx), do: {[], %{state | enraged: true}}

  defp signal("boss_engaged", "drokk", state, ctx) do
    mechanic(ctx, "drokk_door_closed", "drokk")
    # (he walks to his gate and back, farther than his leash)
    leash = for id <- @drokk_ids, do: {:set_leash, {:creature_id, id}, 200.0}
    {[door(34_155, :close), walls(:close)] ++ leash, %{state | drokk: true}}
  end

  defp signal("boss_reset", "drokk", state, ctx),
    do: {[door(34_155, :open), walls(:open)] ++ drokk_clear(ctx), Map.merge(%{state | drokk: false}, %{drokk_stage: nil})}

  # (Drokk's encounter, normal: "bombs" at 80 %, "constructs" at 50 %)
  defp signal("drokk_away", stage, state, ctx) do
    case drokk(ctx) do
      nil ->
        {[], state}

      d ->
        ms = round(Context.distance(d.position, @drokk_gate) / @drokk_walk * 1000) + 300

        # (held, he makes no move of his own and swings at nobody; not stationary, so he keeps the players farther
        # than his reach; `vanished` keeps them while he is hidden at the gate)
        {[
           {:set_flags, d.guid, %{stationary: false, vanished: true}},
           {:hold, d.guid, @drokk_away_ms},
           {:move_to, d.guid, @drokk_gate, @drokk_walk},
           {:timer, {:drokk_gone, stage}, ms}
         ], Map.put(state, :drokk_stage, {:away, stage})}
    end
  end

  # (back for phase 3, "waves", or phase 5, "bombs")
  defp signal("drokk_back", stage, state, ctx) do
    show = for d <- List.wrap(drokk(ctx)), a <- back(d.guid), do: a
    # (after the constructs too, back for the last stage: the waves again, as in phase 3, a community tester; they
    # begin at once, the first 0.5 s in)
    waves =
      case stage do
        "waves" -> [{:timer, {:drokk_wave, 0}, @wave_first_ms}]
        "bombs" -> [{:timer, {:drokk_wave, 0}, 500}]
        _ -> []
      end
    {show ++ waves, Map.put(state, :drokk_stage, {:back, stage})}
  end

  # Below 50 %: three Bombshells fly out of the gate, each to a player, and blow up there.
  defp signal("drokk_bombs", _boss, state, ctx) do
    players = for p <- Context.players_in_range(ctx, @floor_middle, 80.0), p.alive?, do: p.position

    spots =
      case players do
        [] -> []
        ps -> for n <- 0..2, do: Enum.at(Enum.shuffle(ps), rem(n, length(ps)))
      end

    {Enum.map(spots, &bomb_out(state, drokk(ctx)[:guid], &1, false)), state}
  end

  # Enslave: each player to a place of their own, each with an Enslavement Unit that tethers them.
  defp signal("drokk_enslave", _boss, state, ctx) do
    {from, by} =
      case drokk(ctx) do
        %{position: at, guid: guid} -> {at, guid}
        _ -> {@drokk_gate, nil}
      end

    near = Context.players_in_range(ctx, @floor_middle, 80.0)
    players = for p <- Context.reached(ctx, near, by), p.alive?, do: p.guid

    actions =
      players
      |> Enum.zip(enslave_spots(from, length(players)))
      |> Enum.flat_map(fn {player, {unit, spot}} ->
        [
          {:push, player, spot},
          {:spawn, @enslave_ids[difficulty(state)], unit,
           %{tag: :enslave_units, faction: @hostile, level: if(difficulty(state) == 1, do: 50, else: 25),
             experience: false, fight_of: by, script_data: %{holds: player}}}
        ]
      end)

    {actions, state}
  end

  defp signal("boss_down", "drokk", state, ctx),
    do:
      {[door(34_155, :open), walls(:open), door(54_221, :open), {:timer, :forge_poll, @forge_poll_ms}] ++
         drokk_clear(ctx) ++ activate(@after_drokk), Map.merge(%{state | drokk: false}, %{drokk_stage: nil})}

  defp signal("pit_cleared", _boss, state, ctx) do
    leaving =
      for id <- @pit_ring, c <- Context.creatures(ctx, id), not c.in_combat?, do: c

    actions =
      Enum.flat_map(leaving, fn c ->
        way = Context.distance(c.position, @pit_stairs_foot) + Context.distance(@pit_stairs_foot, @pit_exit)
        ms = round(way / @pit_walk * 1000) + 1_000

        [
          {:set_flags, c.guid, %{passive: true}},
          {:move_path, c.guid, [@pit_stairs_foot, @pit_exit], @pit_walk},
          {:timer, {:pit_gone, c.guid}, ms}
        ]
      end)

    {[door(@grond_gate, :open)] ++ grond_enters(ctx) ++ actions,
     Map.put(state, :pit_cleared, true)}
  end

  # Trogun's forge stage: he walks back to the forge, where he stood for the opening (a community tester's /loc), and
  # only there casts his second Exanite Weapon (the tester, retail); phase 4 comes when it is done.
  defp signal("trogun_forge", _boss, state, ctx) do
    # (a stationary unit does not take a script's move: a community tester saw him cast where he stood; held, he
    # makes no move of his own and swings at nobody on the way, as Drokk to his gate)
    walk =
      for id <- @trogun, c <- Context.creatures(ctx, id), c.alive?,
          action <-
            [{:set_flags, c.guid, %{stationary: false}}, {:hold, c.guid, forge_ms(c) + 500}] ++
              to_forge(c) ++ [pull_timer({:trogun_at_forge, c.guid}, forge_ms(c) + 200, state)],
          do: action

    {walk, state}
  end

  # The opening: his first Exanite Weapon, the three waves.
  defp signal("trogun_opening", _boss, state, _ctx), do: trogun_weapon(state, 3)

  # Volcanic Strike begins: its circle lies @volcanic_ahead in front of him (telegraph 7198), where it lands when the
  # cast has run to its end (`on_creature_cast_completed/4`).
  defp signal("trogun_volcanic", _boss, state, ctx) do
    case trogun(ctx) do
      %{guid: guid, position: {x, y, z}, rotation: {yaw, _, _}} ->
        at = {x - @volcanic_ahead * :math.sin(yaw), y, z - @volcanic_ahead * :math.cos(yaw)}
        {[], Map.put(state, :volcanic, {guid, at})}

      nil ->
        :ok
    end
  end

  defp signal("trogun_call", _boss, state, ctx), do: trogun_call(state, ctx)

  defp signal("trogun_stack", _boss, state, ctx), do: fail(state, @trogun_man, "primal fire reached Trogun", ctx)

  defp signal("boss_engaged", "trogun", state, _ctx), do: {[trogun_walls(:close)], state}

  defp signal("boss_reset", "trogun", state, ctx) do
    {clear, state} = trogun_clear(state, ctx)
    {[trogun_walls(:open) | clear], state}
  end

  defp signal("boss_down", "trogun", state, ctx) do
    {clear, state} = trogun_clear(state, ctx)
    {actions, state} = finish(state, ctx)
    {[trogun_walls(:open) | clear] ++ actions, state}
  end

  defp signal("defenses_down", _boss, state, ctx), do: {despawn_beams(ctx), %{state | defenses_down: true}}
  defp signal(_name, _boss, _state, _ctx), do: :ok

  # -- timers --------------------------------------------------------------------------------

  @impl true
  def on_timer(:cage_poll, _data, ctx) do
    state = state(ctx)

    if state.cages_up do
      {actions, state} = cage_check(state, ctx)
      {actions ++ [{:timer, :cage_poll, @cage_poll_ms}], state}
    end
  end

  def on_timer({:cage_ready, guid}, _data, ctx) do
    state = state(ctx)
    if state.enraged,
      do: :ok,
      else: {[bury(guid)], %{state | spent: MapSet.delete(state.spent, guid)}}
  end

  # Sprung: it stands until it is ready again.
  def on_timer({:cage_up, guid}, _data, ctx) do
    if MapSet.member?(state(ctx).spent, guid), do: [posed(guid, SpringTrap.up())], else: :ok
  end

  # Each blaster keeps its own rhythm, players near or not (a community tester's retail video: 20 s on, 7 to 15 s
  # off; the tester: all of them active, each on its own): one first seen starts after a pause of its own, then it
  # fires whenever it is out of its cycle (the beam and the pause after it).
  def on_timer(:blast, _data, ctx) do
    state = state(ctx)

    if state.defenses_down do
      :ok
    else
      busy = Map.get(state, :blasting, MapSet.new())
      known = Map.get(state, :blasters, MapSet.new())
      live = for id <- @blasters, b <- Context.creatures(ctx, id), do: b.guid
      new = Enum.reject(live, &MapSet.member?(known, &1))
      first = for b <- new, do: {:timer, {:blast_ready, b}, blast_pause()}
      {actions, fired} = blast(ctx, MapSet.union(busy, MapSet.new(new)))

      {first ++ actions ++ [{:timer, :blast, @blast_poll_ms}],
       state
       |> Map.put(:blasting, busy |> MapSet.union(MapSet.new(new)) |> MapSet.union(fired))
       |> Map.put(:blasters, MapSet.union(known, MapSet.new(new)))}
    end
  end

  def on_timer({:blast_ready, blaster}, _data, ctx) do
    state = state(ctx)
    {[], Map.put(state, :blasting, MapSet.delete(Map.get(state, :blasting, MapSet.new()), blaster))}
  end

  # The nearest blaster casts Phase Blast at each beam: the telegraph (TelegraphDamage 1395, targetTypeFlags 0x2) lies
  # on the primary target, the beam on the ground, and the spell's visuals on the caster and the target (Spell4Visual
  # 13323/13324, group 10448) join the orb to it (a community tester: green beams from the orbs, as in Fragment Zero;
  # the beam the other way round put the telegraph up at the orb, where nobody saw it). Without a blaster the beam
  # casts it on itself.
  # Phase Blast's damage rows are gated by the caster's difficulty (Prerequisite 14409 / 14893, type 143), so the
  # caster carries the instance's (script flag `difficulty`); without it the telegraph showed and hit for nothing
  # (a community tester, in game).
  def on_timer({:blast_cast, blaster}, _data, ctx) do
    difficulty = %{difficulty: if(state(ctx).difficulty == 1, do: 1, else: 0)}
    caster = if Context.creature(ctx, blaster), do: blaster, else: nil

    for guid <- Context.spawned(ctx, {:blast, blaster}),
        Context.creature(ctx, guid) != nil,
        # (`follow_target`: its telegraph goes with the beam at each pulse, as the client draws it)
        action <- [{:set_flags, caster || guid, difficulty}, {:cast, caster || guid, @blast_spell, guid, follow_target: true, max_height: @blast_height}],
        do: action
  end

  # A beam goes after the nearest player within @blast_follow_range while it is on; with none, it wanders to random
  # points within @blast_range of its blaster (on the beam's own height), a new one when it got there.
  def on_timer(:blast_follow, _data, ctx) do
    state = state(ctx)
    goals = Map.get(state, :beam_goals, %{})

    {moves, goals} =
      for {{:blast, blaster}, guids} <- ctx.spawned,
          guid <- guids,
          b = Context.creature(ctx, guid),
          b != nil,
          reduce: {[], %{}} do
        {moves, kept} ->
          case closest_player(ctx, b.position, @blast_follow_range) do
            %{position: at} ->
              {[{:move_to, guid, at, @blast_follow_speed} | moves], kept}

            nil ->
              goal = Map.get(goals, guid)

              if goal != nil and Context.distance(b.position, goal) > 1.0 do
                {moves, Map.put(kept, guid, goal)}
              else
                goal = wander_point(ctx, Context.creature(ctx, blaster), b.position)
                {[{:move_to, guid, goal, @blast_follow_speed} | moves], Map.put(kept, guid, goal)}
              end
          end
      end

    state = Map.put(state, :beam_goals, goals)
    if goals == %{} and beams(ctx) == [], do: {[], state}, else: {moves ++ [{:timer, :blast_follow, @blast_follow_ms}], state}
  end

  # The packs that walk (the instance data stands them at their first point). A Beastmaster walks his way leg by leg
  # (`:hound_follow`): a straight move to each point in turn, so the client draws him where the server has him while
  # his hounds go after him (one long path command for the whole back-and-forth drew him behind his hounds in game).
  def on_timer(:patrols, _data, ctx) do
    walks =
      for {leaders, start, points, mode} <- @patrols,
          leader <- nearest(ctx, leaders, start, @patrol_pack),
          {member, n} <- Enum.with_index(pack_of(ctx, leader)) do
        offset = sub(member.position, leader.position)
        path = Enum.map([start | points], &add(&1, offset))

        cond do
          # (a Beastmaster's Warhounds follow him)
          member.creature_id in @hounds ->
            {:hound, member.guid, {leader.guid, if(rem(n, 2) == 1, do: @hound_side, else: -@hound_side)}}

          member.creature_id in @beastmasters ->
            {:master, member.guid, %{route: List.to_tuple(path), mode: mode, at: 1, step: 1}}

          true ->
            {:patrol, member.guid, path, speed: @patrol_speed, mode: mode}
        end
      end

    hounds = for {:hound, guid, follow} <- walks, into: %{}, do: {guid, follow}
    masters = for {:master, guid, way} <- walks, into: %{}, do: {guid, way}
    actions = for {:patrol, _, _, _} = a <- walks, do: a
    follow = if map_size(hounds) + map_size(masters) > 0, do: [{:timer, :hound_follow, @hound_follow_ms}], else: []
    {actions ++ follow, Map.merge(state(ctx), %{hounds: hounds, masters: masters})}
  end

  # Every @hound_follow_ms: each Beastmaster goes on to the point of his way he is after (the next one once there),
  # and his hounds keep @hound_trail behind him on the line he walks, @hound_side to either side of it; not while
  # either fights or goes home.
  def on_timer(:hound_follow, _data, ctx) do
    state = state(ctx)

    {master_moves, masters} =
      Enum.reduce(Map.get(state, :masters, %{}), {[], %{}}, fn {guid, way}, {acts, kept} ->
        case Context.creature(ctx, guid) do
          %{alive?: true, ai_state: s} = m when s in [:idle, :patrol, :wandering] ->
            way = if Context.distance(m.position, elem(way.route, way.at)) < 0.5, do: next_point(way), else: way
            # (again at each look, from where the server has him: the client draws the same short line)
            {[{:move_to, guid, elem(way.route, way.at), @patrol_speed} | acts], Map.put(kept, guid, way)}

          %{alive?: true} ->
            # (fighting or going home: on his way again after)
            {acts, Map.put(kept, guid, way)}

          _ ->
            {acts, kept}
        end
      end)

    hound_moves =
      for {guid, {leader, side}} <- Map.get(state, :hounds, %{}),
          %{alive?: true, ai_state: hs} = hound <- [Context.creature(ctx, guid)],
          hs in [:idle, :patrol, :wandering],
          %{alive?: true, ai_state: ls} = lead <- [Context.creature(ctx, leader)],
          ls in [:idle, :patrol, :wandering],
          {hx, hz} = master_heading(Map.get(masters, leader), lead.position),
          {lx, ly, lz} = lead.position,
          # (where its place will be at the next look: it walks there in that time, so it keeps up without stopping)
          back = @hound_trail - @patrol_speed * @hound_follow_ms / 1000,
          to = {lx - hx * back - hz * side, ly, lz - hz * back + hx * side},
          d = Context.distance(hound.position, to),
          d >= 0.3,
          do: {:move_to, guid, to, min(max(d / (@hound_follow_ms / 1000), 1.0), @patrol_speed * 2.5)}

    {master_moves ++ hound_moves ++ [{:timer, :hound_follow, @hound_follow_ms}], Map.put(state, :masters, masters)}
  end

  # Drokk is at his gate: he is gone, and the stage starts.
  def on_timer({:drokk_gone, stage}, _data, ctx) do
    state = state(ctx)

    case {Map.get(state, :drokk_stage), drokk(ctx)} do
      {{:away, ^stage}, %{guid: guid}} ->
        hide = {:hide_from, :players, guid}

        actions =
          case stage do
            "bombs" ->
              spots = bomb_spots()
              last = spots |> Enum.map(&bomb_ms/1) |> Enum.max()
              [hide | Enum.map(spots, &bomb_out(state, guid, &1, length(spots)))] ++ [{:timer, :drokk_bombs_done, last + 1_000}]

            "constructs" ->
              [hide | for(n <- 0..(@constructs - 1), do: {:timer, {:drokk_construct, n}, n * @construct_every_ms})]

            _ ->
              [hide]
          end

        # (once: gone)
        {actions, Map.put(state, :drokk_stage, {:gone, stage})}

      _ ->
        :ok
    end
  end

  # The last Bombshell of the stage is gone: Drokk comes back (phase 3).
  def on_timer(:drokk_bombs_done, _data, ctx) do
    case Map.get(state(ctx), :drokk_stage) do
      {:gone, "bombs"} -> for id <- @drokk_ids, do: {:signal, {:creature_id, id}, :phase, "3"}
      _ -> :ok
    end
  end

  # A Destructo Construct comes out of the gate, called on a player (Tracking Beacon), and goes after them.
  def on_timer({:drokk_construct, n}, _data, ctx) do
    state = state(ctx)
    players = for p <- Context.players_in_range(ctx, @floor_middle, 80.0), p.alive?, do: p

    case {Map.get(state, :drokk_stage), players} do
      {{:gone, "constructs"}, [_ | _]} ->
        target = Enum.random(players)
        tag = {:drokk_construct, n}
        level = if difficulty(state) == 1, do: 50, else: 25

        [
          {:spawn, @construct_ids[difficulty(state)], @drokk_gate, %{tag: tag, faction: @hostile, level: level, aggro: true, experience: @constructs, fight_of: drokk(ctx)[:guid]}},
          {:timer, {:drokk_construct_go, tag, target.guid}, 100}
        ]

      _ ->
        :ok
    end
  end

  def on_timer({:drokk_construct_go, tag, player}, _data, ctx),
    do:
      [
        # (a community tester: they went about 20 m after their player and back to the gate; the gate is far from the
        # floor, past a creature's leash)
        {:set_leash, {:spawned, tag}, 200.0},
        {:cast, {:spawned, tag}, @tracking_beacon, player},
        {:fixate, {:spawned, tag}, player, 120_000}
      ] ++ beacon_warning(ctx, player)

  # Phase 3's (and phase 5's) Suppression Waves (a community tester, retail; their two videos): the first is cast
  # through; after it he casts one after another until he takes damage (17:38 to 18:09, 25:27 to 25:49: until a
  # melee player was on him); from then on one every 25 s (18:36, 25:57; phase 5: 20:01, 20:25, 27:40, 28:04).
  # A wave he has begun he finishes, and none begins while he casts something else: a wave cast over his Enslave
  # cut it off (no chain thrown, the tester, in game).
  def on_timer({:drokk_wave, n}, _data, ctx) do
    state = state(ctx)

    case {Map.get(state, :drokk_stage), drokk(ctx)} do
      {{:back, stage}, %{guid: guid, health: health}} when stage in ["waves", "bombs"] ->
        cast = {:cast, guid, @suppression_wave, guid}
        hurt? = is_integer(health) and health < (Map.get(state, :wave_health) || health)
        chain? = n == 0 or Map.get(state, :wave_chain, false)

        cond do
          casting?(ctx, guid) ->
            {[{:timer, {:drokk_wave, n}, @wave_busy_ms}], state}

          n == 0 ->
            {[cast, {:timer, {:drokk_wave, 1}, @wave_again_ms}], Map.merge(state, %{wave_health: health, wave_chain: true})}

          chain? and not hurt? ->
            {[cast, {:timer, {:drokk_wave, 1}, @wave_again_ms}], Map.put(state, :wave_health, health)}

          chain? ->
            {[{:timer, {:drokk_wave, 1}, @wave_every_ms}], Map.put(state, :wave_chain, false)}

          true ->
            {[cast, {:timer, {:drokk_wave, 1}, @wave_every_ms}], state}
        end

      _ ->
        :ok
    end
  end

  # A linked pair pulls together: when one fights, the other, idle, takes on the same target (its tank, never a pet).
  def on_timer(:links, _data, ctx) do
    state = state(ctx)
    # (found once the instance's creatures stand)
    links = with([_ | _] = l <- Map.get(state, :links), do: l, else: (_ -> link_pairs(ctx)))

    engage =
      for group <- links,
          members = for(g <- group, c = Context.creature(ctx, g), c != nil and c.alive?, do: c),
          fighting = Enum.find(members, &(&1.in_combat? and is_integer(&1.target))),
          fighting != nil,
          tank = Context.tank(ctx, fighting.guid),
          idle <- members,
          not idle.in_combat?,
          do: {:engage, idle.guid, tank}

    {engage ++ [{:timer, :links, @link_poll_ms}], Map.put(state, :links, links)}
  end

  # Each Darkwitch or Battlesworn place takes one of the two by lot (once, when the instance's creatures stand).
  def on_timer(:casters_roll, _data, ctx) do
    for {darkwitch, battlesworn} <- @casters,
        id <- [darkwitch, battlesworn],
        c <- Context.creatures(ctx, id),
        not c.in_combat?,
        other = if(id == darkwitch, do: battlesworn, else: darkwitch),
        :rand.uniform(2) == 2,
        action <- [
          {:despawn, c.guid},
          {:spawn, other, c.spawn_position || c.position,
           %{faction: c.faction || @hostile, level: c.level, yaw: elem(c.rotation || {0.0, 0.0, 0.0}, 0)}}
        ],
        do: action
  end

  # Drokk's two Protector packs come out when a player draws near (once).
  def on_timer(:drokk_poll, _data, ctx) do
    difficulty = if state(ctx).difficulty == 1, do: 1, else: 0
    {protector, probe, level} = {@protector[difficulty], @probe[difficulty], if(difficulty == 1, do: 50, else: 25)}

    cond do
      Context.players_in_range(ctx, @drokk_at, @drokk_guard_range) == [] ->
        [{:timer, :drokk_poll, @forge_poll_ms}]

      true ->
        @drokk_guards
        |> Enum.with_index()
        |> Enum.flat_map(fn {{leader, yaw}, i} ->
          ms = round(Context.distance(@drokk_at, leader) / @guard_speed * 1000) + 500

          for {id, side, n} <- [{protector, 0.0, 0}, {probe, @guard_side, 1}, {probe, -@guard_side, 2}],
              tag = {:drokk_guard, i, n},
              place = beside(leader, yaw, side),
              action <- [
                {:spawn, id, beside(@drokk_at, yaw, side), %{tag: tag, faction: @hostile, level: level, yaw: yaw * :math.pi() / 180}},
                {:move_to, {:spawned, tag}, place, @guard_speed},
                {:timer, {:guard_in, tag, beside_forward(place, yaw, 5.0)}, ms}
              ],
              do: action
        end)
    end
  end

  # (at its place: an ordinary creature there, looking the tester's way)
  def on_timer({:guard_in, tag, ahead}, _data, _ctx),
    do: [
      {:settle, {:spawned, tag}, :idle},
      {:face, {:spawned, tag}, ahead}
    ]

  def on_timer({:face, guid, point}, _data, _ctx), do: [{:face, guid, point}]

  # The Osun elimination opens when a player reaches the forges' entrance (once). Dodging Defense (847) is won
  # there if no Phase Blast hit a player on the way (a community tester, retail: the hits count until the Exanite
  # Forge's entrance); a blast that hits later does not lose it.
  def on_timer(:forge_poll, _data, ctx) do
    state = state(ctx)

    if Context.players_in_range(ctx, @forge_entrance, @forge_entrance_range) != [] do
      dodged = if MapSet.member?(state.lost, @dodging), do: [], else: [{:public_event, :succeed, @event, @dodging}]
      {activate([@osun_elimination]) ++ dodged, Map.put(state, :dodged, true)}
    else
      [{:timer, :forge_poll, @forge_poll_ms}]
    end
  end

  def on_timer({:blast_gone, blaster}, _data, _ctx), do: [{:despawn, {:spawned, {:blast, blaster}}}]

  # The show fight starts: each gladiator's first swing at its own time within the first 30 s.
  def on_timer(:pit_show, _data, ctx) do
    for id <- @pit_gladiators,
        g <- Context.creatures(ctx, id),
        do: {:timer, {:pit_swing, g.guid}, Enum.random(0..(@pit_swing_every - 5_000))}
  end

  # A gladiator swings at his slaves (while the pit is not cleared and nobody fights him).
  def on_timer({:pit_swing, guid}, _data, ctx) do
    with false <- Map.get(state(ctx), :pit_cleared, false),
         %{alive?: true, in_combat?: false} <- Context.creature(ctx, guid) do
      again = {:timer, {:pit_swing, guid}, @pit_swing_every + Enum.random(-3_000..3_000)}

      case slaves_of(ctx, guid) do
        [] ->
          [again]

        slaves ->
          spared = Enum.map(slaves, & &1.guid)

          [
            {:cast, guid, @pit_swing, :self, hold_facing: true, spared: spared},
            {:timer, {:pit_knock, guid}, @pit_swing_ms},
            again
          ]
      end
    else
      _ -> :ok
    end
  end

  # The swing lands: the slaves fly back from him and lose some health.
  def on_timer({:pit_knock, guid}, _data, ctx) do
    with %{position: {gx, _, gz}} <- Context.creature(ctx, guid) do
      Enum.flat_map(slaves_of(ctx, guid), fn s ->
        {hx, hy, hz} = home = s.spawn_position || s.position
        {dx, dz} = {hx - gx, hz - gz}
        len = max(:math.sqrt(dx * dx + dz * dz), 0.1)
        to = {hx + dx / len * @pit_knock, hy, hz + dz / len * @pit_knock}
        back_ms = round(@pit_knock / @pit_knock_speed * 1000) + 700

        [
          {:move_to, s.guid, to, @pit_knock_speed},
          {:set_health, s.guid, {:pct, 80}},
          {:timer, {:pit_back, s.guid, guid, home}, back_ms}
        ]
      end)
    end
  end

  # Health back at once; the slave comes in again and faces his gladiator.
  def on_timer({:pit_back, slave, guid, home}, _data, ctx) do
    with %{alive?: true, in_combat?: false, position: at} <- Context.creature(ctx, slave),
         %{position: gladiator} <- Context.creature(ctx, guid) do
      ms = round(Context.distance(at, home) / @pit_back_speed * 1000) + 300

      [
        {:set_health, slave, {:pct, 100}},
        {:move_to, slave, home, @pit_back_speed},
        {:timer, {:pit_face, slave, gladiator}, ms}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:pit_face, slave, gladiator}, _data, ctx) do
    case Context.creature(ctx, slave) do
      %{alive?: true, in_combat?: false} -> [{:face, slave, gladiator}]
      _ -> :ok
    end
  end

  # Grond is in the arena: an ordinary boss there (it is his home now; he goes for the nearest player).
  def on_timer({:grond_in, guid}, _data, _ctx),
    do: [{:set_flags, guid, %{passive: false, invulnerable: false}}, {:settle, guid}]

  # A creature of the Blood Pit's ring that left the arena: gone (unless a player caught it on its way).
  def on_timer({:pit_gone, guid}, _data, ctx) do
    case Context.creature(ctx, guid) do
      %{in_combat?: false} -> [{:despawn, guid}]
      _ -> :ok
    end
  end

  # -- Trogun's floor -------------------------------------------------------------------------------

  # A wave of Fissures breaks open: each erupts (Inferno), and from then throws fireballs.
  def on_timer({:trogun_wave, w}, pull, ctx) do
    state = state(ctx)

    if this_pull?(state, pull) do
      level = trogun_level(state)
      d = difficulty(state)

      {actions, state} =
        @fissure_waves
        |> Enum.at(w - 1)
        |> Enum.reduce({[], state}, fn {x, z}, {acts, state} ->
          {key, state} = fissure_key(state)
          {spawn, state} = fissure_spawn(state, key, {x, z}, d, level, {x, z} in @fissure_inner)
          # (Inferno's lingering channel 52014 is its proxy, but the engine did not start it in game: no 52014 in the
          # server log of a community tester's pull, nothing hurt in the Fissure; so it is cast once the eruption is done)
          {acts ++ spawn ++ [{:timer, {:fissure_erupt, key}, 100}, {:timer, {:fissure_burn, key}, 100 + @inferno_cast_ms + 100}],
           state}
        end)

      {actions, state}
    else
      :ok
    end
  end

  # (its channel 52014 is left to the script, `skip_proxies`: Inferno's Proxy row cast it plainly on whoever stood in
  # the 5 m eruption, on top of the field the script lays 1.7 s on; that plain cast struck twice and stopped, and in an
  # upstream run the player on the Fissure took no more ticks after 1.8 s)
  def on_timer({:fissure_erupt, key}, _data, ctx) do
    if Map.has_key?(Map.get(state(ctx), :fissures, %{}), key),
      do: [{:cast, {:spawned, {:fissure, key}}, @inferno, :self, skip_proxies: [@inferno_channel]}],
      else: :ok
  end

  # The opening is over: the four inner Fissures go.
  def on_timer(:trogun_weapon_done, pull, ctx) do
    state = state(ctx)

    if this_pull?(state, pull) do
      inner = for {key, %{inner: true}} <- Map.get(state, :fissures, %{}), do: key
      {fissure_gone(inner) ++ heads_gone() ++ [{:despawn, {:spawned, :rock_show}}],
       Map.update(state, :fissures, %{}, &Map.drop(&1, inner))}
    else
      :ok
    end
  end

  # Each Fissure throws a fireball at a spot within @fireball_reach (its launcher, an unseen unit on it, casts at an
  # unseen mark there; the mark goes after the throw).
  # (the run is numbered: a reset and a fresh pull start a new run, and the old one's timer stops)
  def on_timer({:fissure_fire, run}, _data, ctx) do
    state = state(ctx)

    if Map.get(state, :trogun_on, false) and Map.get(state, :fire_run) == run do
      d = difficulty(state)
      n = Map.get(state, :fireball_n, 0)
      # (whose turn it is: the same for every Fissure in one round, the other launcher the next round. Before, the
      # launcher came from the mark's number, which stayed even for each Fissure, so one launcher threw every
      # second and the stop of its last throw cut the next fireball off in the air: none was seen at all.)
      turn = Map.get(state, :fireball_turn, 0)

      actions =
        for {{key, %{at: {x, y, z}, live: true}}, i} <- Enum.with_index(Map.get(state, :fissures, %{})),
            a = :rand.uniform() * 2 * :math.pi(),
            r = @fireball_reach * :math.sqrt(:rand.uniform()),
            mark = {:fireball, n + i},
            action <- [
              {:spawn, @hazard, {x + r * :math.cos(a), y, z + r * :math.sin(a)},
               %{tag: mark, faction: @hostile, level: trogun_level(state), ground: true}},
              {:timer, {:fireball_go, key, mark, d, turn}, 100}
            ],
            do: action

      {actions ++ [{:timer, {:fissure_fire, run}, @fireball_every_ms}],
       state |> Map.put(:fireball_n, n + length(actions)) |> Map.put(:fireball_turn, rem(turn + 1, @fireball_launchers))}
    else
      :ok
    end
  end

  def on_timer({:fireball_go, key, mark, d, turn}, _data, ctx) do
    launcher = {:spawned, {:fissure_launcher, key, turn}}

    if Map.has_key?(Map.get(state(ctx), :fissures, %{}), key) do
      [
        # (Fireball's DespawnUnit row takes the mark 1 s on, while the fireball still flies to it: a community tester
        # saw every fireball vanish at the top of its arc. The mark goes on @fireball_mark_ms instead.)
        {:set_flags, {:spawned, mark}, %{passive: true, invulnerable: true, untargetable: true, no_despawn_unit: true}},
        {:set_flags, launcher, %{difficulty: d}},
        {:cast, launcher, @fireball, {:spawned, mark}},
        {:timer, {:fireball_done, launcher}, @fireball_done_ms},
        {:timer, {:fireball_mark, mark}, @fireball_mark_ms}
      ]
    else
      [{:despawn, {:spawned, mark}}]
    end
  end

  def on_timer({:fireball_done, launcher}, _data, _ctx), do: [{:stop_casting, launcher}]
  def on_timer({:fireball_mark, mark}, _data, _ctx), do: [{:despawn, {:spawned, mark}}]

  def on_timer({:fissure_burn, key}, _data, ctx) do
    if Map.has_key?(Map.get(state(ctx), :fissures, %{}), key),
      do: [{:cast, {:spawned, {:fissure, key}}, @inferno_channel, :self, field: true}],
      else: :ok
  end

  def on_timer(:rock_show, pull, ctx) do
    state = state(ctx)

    if this_pull?(state, pull),
      do: [{:cast, {:spawned, :rock_show}, @rock_show, :self}, pull_timer({:rock_knock, 0}, 0, state)],
      else: :ok
  end

  # A pulse of the Rock Show: the players in its circle not still safe from the last knockback are thrown 20 m away.
  def on_timer({:rock_knock, n}, pull, ctx) do
    state = state(ctx)

    if this_pull?(state, pull) and n < @rock_pulses do
      now = Context.now(ctx)
      knocked = Map.get(state, :rock_knocked, %{})
      {cx, cz} = @rock_circle
      {fx, _, fz} = @trogun_forge
      near = Context.players_in_range(ctx, {cx, @fissure_floor, cz}, @rock_radius + 20.0)

      thrown =
        for p <- Context.reached(ctx, near, List.first(Context.spawned(ctx, :rock_show))),
            {px, py, pz} = p.position,
            :math.sqrt((px - cx) ** 2 + (pz - cz) ** 2) <= @rock_radius,
            # (the clock is monotonic and may be negative: a player never knocked has no entry)
            not Map.has_key?(knocked, p.guid) or now - knocked[p.guid] >= @rock_safe_ms,
            do: {p.guid, rock_landing({px, py, pz}, {fx, fz})}

      pushes =
        for {guid, to} <- thrown,
            do: {:push, guid, to, flight: %{ms: @rock_knock_ms, height: @rock_knock_height}}

      knocked = Enum.reduce(thrown, knocked, fn {guid, _}, k -> Map.put(k, guid, now) end)
      {pushes ++ [pull_timer({:rock_knock, n + 1}, @rock_pulse_ms, state)], Map.put(state, :rock_knocked, knocked)}
    else
      :ok
    end
  end

  # At the forge: his second Exanite Weapon. Every Fissure goes, then only the first wave breaks open again, once the
  # weapon is over (the tester, retail).
  # (only in the pull that sent him there: a wipe on his way ends it, `trogun_clear/2`, and he cast it 2.5 s after the
  # reset, upstream review)
  def on_timer({:trogun_at_forge, guid}, pull, ctx) do
    state = state(ctx)

    case {this_pull?(state, pull), Context.creature(ctx, guid)} do
      {true, %{alive?: true, creature_id: id}} ->
        {actions, state} = trogun_weapon(state, 1, @exanite_weapon_ms)

        shards = for w <- 0..(@shard_waves - 1), do: pull_timer({:shard_wave, w}, 300 + w * @shard_every_ms, state)

        {[{:set_flags, guid, %{stationary: true}}, {:cast, guid, @exanite_weapon, :self},
          pull_timer({:trogun_forge_done, id}, @exanite_weapon_ms, state)] ++ shards ++ actions,
         state}

      _ ->
        :ok
    end
  end

  # A wave of Exanite Shards from the forge: each blade flies its lane out to the barriers, swaying (see @shard).
  def on_timer({:shard_wave, w}, pull, ctx) do
    state = state(ctx)

    if this_pull?(state, pull) do
      d = difficulty(state)
      {fx, _fy, fz} = @trogun_forge
      step = @shard_fan / @shard_lanes
      # (the whole wave turned by one random amount, up to half a lane gap either way: 9 degrees; its lanes evenly
      # spaced as ever)
      shift = :rand.uniform() - 0.5
      # (they hit with his numbers: 51860's 1.3 x assault power is his, 1.4k on normal, the tester's retail log)
      stats = case trogun(ctx), do: (%{guid: g} -> %{stats_of: g}; _ -> %{})

      for i <- 0..(@shard_lanes - 1),
          heading = (@shard_heading - @shard_fan / 2 + step * (i + 0.5 + shift)) * :math.pi() / 180,
          tag = {:shard, w, i},
          action <- [
            {:spawn, @shard, @trogun_forge,
             Map.merge(%{tag: tag, faction: @hostile, level: trogun_level(state), ground: true, yaw: heading, scale: @shard_scale}, stats)},
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, untargetable: true, difficulty: d}},
            {:auto_attack, {:spawned, tag}, false},
            {:move_path, {:spawned, tag}, shard_path({fx, @fissure_floor, fz}, heading, step, w + i), @shard_speed},
            {:timer, {:shard_gone, tag}, round(@shard_reach / @shard_speed * 1000) + 300}
          ],
          do: action
    else
      :ok
    end
  end

  def on_timer({:shard_gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:trogun_forge_done, id}, pull, ctx) do
    if this_pull?(state(ctx), pull), do: [{:signal, {:creature_id, id}, :phase, 4}], else: :ok
  end

  def on_timer({:serpent_breath, n}, pull, ctx) do
    if this_pull?(state(ctx), pull),
      do: [{:cast, {:spawned, {:serpent_head, n}}, @molten_breath, :self}],
      else: :ok
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (a cast of his own in its cast bar or channel, or held for one; not a cast whose cast is over and whose effects
  # still run: a wave's rings go on landing after its 3 s, and `Caster.casting?/1` counts those too, so the chain
  # never went on)
  defp casting?(ctx, guid) do
    now = Context.now(ctx)
    pending = with(%{pending: p} <- Map.get(ctx.z.creature_casters, guid), do: Map.values(p), else: (_ -> []))
    c = Map.get(ctx.z.zone_creatures.creatures, guid) || %{}

    Enum.any?(pending, fn cast ->
      cast.kind == :channel or now - Map.get(cast, :started_at, now) < cast.spell4.cast_time
    end) or (Map.get(c, :casting_until) || now) > now
  end

  # -- challenges ----------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :player}, killer, ctx) do
    state = %{state(ctx) | deaths: state(ctx).deaths + 1}
    {actions, state} = fail(state, @deathless, "a player died", ctx)
    {actions ++ kill_line(killer, ctx), state}
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # Trogun's lines when he kills a player (Creature2ActionText 737: one of four, 70 % of the time; derived). The
  # encounter's yells cover his pull and his death only.
  @trogun_kill_lines [441_341, 560_682, 560_683, 560_684]
  @trogun_kill_chance 0.7

  defp kill_line(killer, ctx) when is_integer(killer) do
    case Context.creature(ctx, killer) do
      %{creature_id: id} when id in @trogun ->
        if :rand.uniform() <= @trogun_kill_chance,
          do: [{:yell, killer, {:text_id, Enum.random(@trogun_kill_lines)}}],
          else: []

      _ ->
        []
    end
  end

  defp kill_line(_killer, _ctx), do: []

  # Challenges from the spells creatures cast (the zone's `on_creature_spell`): a Homing
  # Barrage that hit a player while Drokk is engaged, a Phase Blast that hit one.
  @impl true
  def on_creature_spell(_caster, spell4_id, hit, ctx) do
    state = state(ctx)
    players = Enum.filter(hit, &(Context.player(ctx, &1) != nil))

    cond do
      players == [] ->
        :ok

      spell4_id == @phase_blast and not Map.get(state, :dodged, false) ->
        fail(state, @dodging, "hit by the exo-lab defenses", ctx)

      spell4_id == @homing_barrage and state.drokk ->
        fail(state, @sky_falling, "hit by Homing Barrage", ctx)

      true ->
        :ok
    end
  end

  # Volcanic Strike lands: a Fissure where its circle lay (fixed when the cast began), burning there. An interrupted
  # strike never comes here and leaves nothing (GitHub #3124): the signals retail's script heard (51970's RavelSignal
  # rows 17803 and 17855) are of the spell's last phase, the one that hurts.
  @impl true
  def on_creature_cast_completed(%{guid: guid}, spell4_id, _hit, ctx)
      when spell4_id in @volcanic_strikes do
    state = state(ctx)

    case state do
      %{volcanic: {^guid, {x, y, z}}, trogun_on: true} ->
        {key, state} = fissure_key(Map.delete(state, :volcanic))

        {spawn, state} =
          fissure_spawn(state, key, {x, z}, difficulty(state), trogun_level(state), false, y)

        {spawn ++ [{:timer, {:fissure_burn, key}, 100}], state}

      _ ->
        :ok
    end
  end

  def on_creature_cast_completed(_caster, _spell4_id, _hit, _ctx), do: :ok

  # -- the end: Trogun down ------------------------------------------------------------------------

  defp finish(state, ctx) do
    elapsed = now(ctx) - state.started_at
    in_time? = elapsed <= @bonus_minutes * 60_000

    Logger.info(
      "[Dungeon] Ruins of Kel Voreth cleared in #{div(elapsed, 1000)} s (timer bonus #{in_time?}, #{state.deaths} deaths)",
      zone_id: elem(Context.zone(ctx), 0)
    )

    # (the timer bonus first: with the other bosses down, Trogun's objective is the last required one and ends the event by
    # itself, after which nothing can be advanced; found by the five-character run, `e2e/kel_voreth_group_session_test.exs`)
    actions =
      if(in_time?, do: [{:public_event, :advance, @event, @timer_bonus, 1}], else: []) ++
        ensure(ctx, @trogun_objective) ++
        [{:public_event, :complete, @event, :success}, {:cancel_timers}, exit_portal()]

    {actions, %{state | complete: true}}
  end

  defp exit_portal do
    e = Enum.find((Instances.for_world(@world) || %{})["entrances"] || [], &(&1["kind"] == "exit_portal"))
    [x, y, z] = e["position"]

    {:spawn, @exit_portal, {x / 1, y / 1, z / 1},
     %{tag: :exit, entity_type: @portal_entity, display_info: @exit_display, faction: 219, keep_height: true,
       yaw: (e["yaw"] || 0) * :math.pi() / 180}}
  end

  # A main objective done whatever the order the group took: activated if it wasn't, then completed.
  defp ensure(ctx, objective) do
    case objective_status(ctx, objective) do
      :succeeded -> []
      :active -> [{:public_event, :advance, @event, objective, 1}]
      _ -> [{:public_event, :activate, @event, objective}, {:public_event, :advance, @event, objective, 1}]
    end
  end

  defp objective_status(ctx, objective) do
    with %{} = event <- BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event],
         %{status: status} <- event.objectives[objective],
         do: status,
         else: (_ -> nil)
  end

  @impl true
  def on_public_event_finish(@event, result, ctx) do
    s = state(ctx)
    {world, _} = Context.zone(ctx)
    event = BezgelorWorld.Zone.PublicEvents.get(ctx.z).events[@event]
    points = if event, do: BezgelorWorld.PublicEvent.medal_points(event), else: 0
    medal = if event && result == :success, do: BezgelorWorld.PublicEvent.medal_tier(event, 0), else: 0
    won = MapSet.difference(MapSet.new(@challenges), s.lost) |> MapSet.size()

    for p <- Context.players(ctx) do
      Bezgelor.Events.emit(:instance_completed, %{
        character_id: p.character_id,
        world_id: world,
        difficulty: Encounter.difficulty(ctx),
        duration_s: div(now(ctx) - s.started_at, 1000),
        medal: medal,
        medal_points: points,
        deaths: s.deaths,
        challenges: won,
        outcome: to_string(result)
      })
    end

    Logger.info("[Dungeon] Ruins of Kel Voreth event finished: #{result}, medal #{medal} (#{points} points), #{s.deaths} deaths", zone_id: world)

    # A run that came in by the group finder is over: MatchFinished to the members (a no-op for a run by command).
    [{:match, :finish, if(result == :success, do: :success, else: :failure)}, {:cancel_timers}]
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # A medal objective lost (once): the event fails the objective, the stream hears of it.
  defp fail(state, objective, reason, ctx) do
    if MapSet.member?(state.lost, objective) or state.complete do
      {[], state}
    else
      {world, _} = Context.zone(ctx)
      Logger.info("[Dungeon] Ruins of Kel Voreth: challenge #{objective} lost: #{reason}", zone_id: world)

      Bezgelor.Events.emit(:encounter_mechanic, %{
        character_id: nil,
        name: "Ruins of Kel Voreth",
        mechanic: "challenge #{objective}",
        outcome: "failed"
      })

      {[{:public_event, :fail, @event, objective}], %{state | lost: MapSet.put(state.lost, objective)}}
    end
  end

  @doc "Drokk's Protector packs: the places they walk to and their facing (degrees)."
  def drokk_guards, do: @drokk_guards

  # The guids of the linked pairs (`@links`): an Augmentor and a Slaver spawned at each pair's places. A pair whose
  # Slaver has no place of its own (kv-drokk-1: the tester placed it beside its Augmentor) takes the nearest Slaver
  # within the pack's reach.
  defp link_pairs(ctx) do
    spawned = fn ids, at, reach ->
      ids
      |> Enum.flat_map(&Context.creatures(ctx, &1))
      |> Enum.map(&{&1, Context.distance(&1.spawn_position || &1.position, at)})
      |> Enum.filter(fn {_, d} -> d <= reach end)
      |> Enum.min_by(fn {_, d} -> d end, fn -> nil end)
    end

    pairs =
      for {augmentor_at, slaver_at} <- @links,
          {augmentor, _} <- [spawned.(@augmentors, augmentor_at, @link_reach)],
          {slaver, _} <- [spawned.(@slavers, slaver_at || augmentor_at, if(slaver_at, do: @link_reach, else: @patrol_pack))],
          do: [augmentor.guid, slaver.guid]

    pairs ++ pack_groups(ctx)
  end

  # The packs of the instance data: the guids of the creatures standing at each pack's places (two or more).
  defp pack_groups(ctx) do
    spawns = (Instances.for_world(@world) || %{})["spawns"] || []

    for {pack, members} <- Enum.group_by(Enum.filter(spawns, &is_binary(&1["pack"])), & &1["pack"]),
        not String.starts_with?(pack, "kv-pit"),
        guids = Enum.flat_map(members, &pack_member(ctx, &1)),
        length(guids) > 1,
        do: guids
  end

  defp pack_member(ctx, %{"creature_id" => ids, "position" => [x, y, z]}) do
    ids
    |> List.wrap()
    |> Enum.flat_map(fn
      %{} = m -> Map.values(m)
      id -> [id]
    end)
    |> Enum.filter(&is_integer/1)
    |> Enum.flat_map(&Context.creatures(ctx, &1))
    |> Enum.filter(&(Context.distance(&1.spawn_position || &1.position, {x / 1, y / 1, z / 1}) <= @pack_reach))
    |> Enum.map(& &1.guid)
    |> Enum.take(1)
  end

  defp difficulty(state), do: if(state.difficulty == 1, do: 1, else: 0)

  defp drokk(ctx), do: ctx |> nearest(@drokk_ids, @drokk_gate, 400.0) |> List.first()

  @doc """
  Enslave's places for `n` players, Drokk standing at `from`: `[{unit place, player place}]`, a unit of the archive's
  places each (again from the first past five), the player 3 m beyond it, away from him.
  """
  def enslave_spots(from, n) do
    for k <- 0..(n - 1)//1 do
      unit = Enum.at(@enslave_units, rem(k, length(@enslave_units)))
      {unit, away(unit, from, @enslave_player_off)}
    end
  end

  # `metres` from `at`, away from `from` (on the ground).
  defp away({x, y, z} = at, {fx, _, fz}, metres) do
    d = :math.sqrt((x - fx) ** 2 + (z - fz) ** 2)

    if d == 0,
      do: at,
      else: {Float.round(x + (x - fx) / d * metres, 2), y, Float.round(z + (z - fz) / d * metres, 2)}
  end

  @doc "The places of Drokk's 80 % Bombshells (a grid over his floor, from the tester's first one)."
  def bomb_spots do
    {ax, y, az} = @bomb_first
    row = @bomb_step * :math.sqrt(3) / 2

    for j <- -1..9,
        i <- -6..6,
        x = ax + i * @bomb_step + rem(abs(j), 2) * @bomb_step / 2,
        z = az - j * row,
        # (the first row: the tester's first one and one each side of it, the tester)
        (j == 0 and abs(i) <= 1) or Context.distance({x, y, z}, @floor_middle) <= @bomb_reach,
        do: {Float.round(x, 2), y, Float.round(z, 2)}
  end

  # How long a Bombshell takes from the gate to `to` and through its cast.
  defp bomb_ms(to), do: round(Context.distance(@drokk_gate, to) / @bomb_fly * 1000) + @detonate_ms + 500

  # (`experience`: the grid's Bombshells give theirs, once in a run; those of the last stage come as long as it lasts and give none)
  defp bomb_out(state, drokk, to, experience) do
    level = if difficulty(state) == 1, do: 50, else: 25

    {:spawn, @bomb_ids[difficulty(state)], @drokk_gate,
     %{tag: :drokk_bombs, faction: @hostile, level: level, experience: experience, fight_of: drokk, script_data: %{to: to, speed: @bomb_fly}}}
  end

  # The warning in the middle of the screen as a construct is called on a player (retail screenshot, a community
  # tester: "A tracking beacon has been attached to <name>!", LocalizedText 318681, the urgent panel; to everyone,
  # 5 s: guesses). No client table names the text; the name goes as the player actor of its token, Beacon_Target.
  defp beacon_warning(ctx, player) do
    case Context.player(ctx, player) do
      %{} = p ->
        panel = ServerStoryPanelCustomShow.new(:urgent, @beacon_warning, actors: [ServerStoryPanelCustomShow.player_actor(p, "Beacon_Target")])
        [{:packet, :players, panel}]

      _ ->
        []
    end
  end

  # Drokk in view and in the fight again.
  defp back(guid), do: [{:show_to, :players, guid}, {:set_flags, guid, %{vanished: false}}, {:hold, guid, 0}]

  # Drokk's stage things gone, and him in view again (a reset or his death). The Enslavement Units go, and so do their
  # tethers: a despawned unit does not die, so its `on_death` never freed its player, who stayed held for the rest of
  # the tether's own 45 s (upstream review).
  defp drokk_clear(ctx) do
    show = for d <- List.wrap(drokk(ctx)), a <- back(d.guid), do: a
    constructs = for n <- 0..(@constructs - 1), do: {:despawn, {:spawned, {:drokk_construct, n}}}

    freed =
      for p <- Context.players_in_range(ctx, @floor_middle, @drokk_free_range),
          Context.has_aura?(ctx, p.guid, @enslave_tether),
          do: {:remove_aura, p.guid, @enslave_tether}

    show ++ freed ++ [{:despawn, {:spawned, :drokk_bombs}}, {:despawn, {:spawned, :enslave_units}} | constructs]
  end

  defp nearest(ctx, ids, at, range) do
    ids
    |> Enum.flat_map(&Context.creatures(ctx, &1))
    |> Enum.filter(&(Context.distance(&1.position, at) <= range))
    |> Enum.sort_by(&Context.distance(&1.position, at))
    |> Enum.take(1)
  end

  # The leader and the members of its pack (the creatures of the same pack in the instance data, by place).
  defp pack_of(ctx, leader) do
    members =
      for c <- Context.creatures_in_range(ctx, leader.position, @patrol_pack),
          c.creature_id in @patrol_members and c.alive?,
          do: c

    [leader | members]
  end

  defp sub({x1, y1, z1}, {x2, y2, z2}), do: {x1 - x2, y1 - y2, z1 - z2}

  # The point after the one reached: back and forth, or round.
  defp next_point(%{route: route, mode: :back_and_forth, at: at, step: step} = way) do
    last = tuple_size(route) - 1
    step = if at + step > last or at + step < 0, do: -step, else: step
    %{way | at: at + step, step: step}
  end

  defp next_point(%{route: route, at: at} = way), do: %{way | at: rem(at + 1, tuple_size(route))}

  # The way a Beastmaster walks (on the ground, unit length): toward the point he is after; straight on where he
  # stands on it.
  defp master_heading(nil, _at), do: {0.0, 1.0}

  defp master_heading(%{route: route, at: at} = way, {x, _, z}) do
    case ground_dir({x, 0.0, z}, elem(route, at)) do
      nil -> ground_dir(elem(route, at), elem(route, next_point(way).at)) || {0.0, 1.0}
      dir -> dir
    end
  end

  defp ground_dir({x, _, z}, {px, _, pz}) do
    {dx, dz} = {px - x, pz - z}
    len = :math.sqrt(dx * dx + dz * dz)
    if len > 0.5, do: {dx / len, dz / len}
  end
  defp add({x1, y1, z1}, {x2, y2, z2}), do: {x1 + x2, y1 + y2, z1 + z2}

  # `metres` to the left of a unit at `at` facing `yaw` degrees (forward = -sin, -cos).
  defp beside({x, y, z}, yaw, metres) do
    a = yaw * :math.pi() / 180
    {x - metres * :math.cos(a), y, z + metres * :math.sin(a)}
  end

  # Gold can always be had (a community tester, retail): on normal, where 447 and 448 (2 x 375 points) do not open,
  # each threshold is the event's less those 750 points (`Definitions`, event 161).
  @veteran_only_points 750
  defp normal_thresholds(1), do: []

  defp normal_thresholds(_) do
    case BezgelorWorld.PublicEvent.Definitions.get(@event) do
      %{thresholds: [_, _, _] = t} -> [{:public_event, :thresholds, @event, Enum.map(t, &(&1 - @veteran_only_points))}]
      _ -> []
    end
  end

  defp trogun(ctx), do: Enum.find_value(@trogun, &List.first(Context.creatures(ctx, &1)))

  defp trogun_level(state), do: if(difficulty(state) == 1, do: 50, else: 25)

  # An Exanite Weapon: the Fissures there go, `waves` waves break open (from `after_ms` on: the opening's during it, the
  # forge's when it is over), the serpent heads breathe through it.
  defp trogun_weapon(state, waves, after_ms \\ 0) do
    started? = Map.get(state, :trogun_on, false)
    old = Map.keys(Map.get(state, :fissures, %{}))
    d = difficulty(state)

    heads =
      for {{at, yaw}, n} <- Enum.with_index(@serpent_heads),
          tag = {:serpent_head, n},
          action <- [
            {:spawn, @monument[d], at,
             %{tag: tag, faction: @hostile, level: trogun_level(state), keep_height: true, yaw: yaw * :math.pi() / 180}},
            {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, untargetable: true, stationary: true, difficulty: d}},
            {:auto_attack, {:spawned, tag}, false},
            pull_timer({:serpent_breath, n}, 300, state)
          ],
          do: action

    waves =
      if after_ms > 0,
        do: for(w <- 1..waves, do: pull_timer({:trogun_wave, w}, after_ms + 100 * (w - 1), state)),
        else: for(w <- 1..waves, do: pull_timer({:trogun_wave, w}, Enum.at(@fissure_wave_ms, w - 1) - @inferno_cast_ms, state))
    run = if started?, do: Map.get(state, :fire_run), else: Map.get(state, :fire_run, 0) + 1
    fire = if started?, do: [], else: [{:timer, {:fissure_fire, run}, @fireball_every_ms}]

    rock = [
      {:despawn, {:spawned, :rock_show}},
      # (facing as he does at the forge: the circle lies 5 m ahead of its caster, telegraph 7448; a community tester's
      # retail /loc of its edge, 1.62/975.87, is 33.6 m from there, its 32.1 m radius and a player's reach)
      {:spawn, @hazard, @trogun_forge,
       %{tag: :rock_show, faction: @hostile, level: trogun_level(state), keep_height: true, stats_of: @trogun,
         yaw: @trogun_forge_yaw * :math.pi() / 180}},
      {:set_flags, {:spawned, :rock_show}, %{passive: true, invulnerable: true, untargetable: true, stationary: true, difficulty: d}},
      {:auto_attack, {:spawned, :rock_show}, false},
      pull_timer(:rock_show, @rock_show_ms, state)
    ]

    {fissure_gone(old) ++ heads_gone() ++ heads ++ rock ++ waves ++ fire ++
       [pull_timer(:trogun_weapon_done, @exanite_weapon_ms, state)],
     Map.merge(state, %{trogun_on: true, fissures: %{}, fire_run: run})}
  end

  # Where a player at `position` lands, thrown `@rock_knock_m` straight away from the unit at the forge (`{fx, fz}`).
  defp rock_landing({px, py, pz}, {fx, fz}) do
    {dx, dz} = {px - fx, pz - fz}
    len = :math.sqrt(dx * dx + dz * dz)

    {ux, uz} =
      if len < 0.01,
        do: {-:math.sin(@trogun_forge_yaw * :math.pi() / 180), -:math.cos(@trogun_forge_yaw * :math.pi() / 180)},
        else: {dx / len, dz / len}

    # (the way he faces at the forge: its circle lies 5 m that way, telegraph 7448)
    {px + ux * @rock_knock_m, py, pz + uz * @rock_knock_m}
  end

  # A blade's way out (x grows with sin of the heading, z with its cos: the bearings of the map props above): every 5 m
  # a point on its lane, pushed aside by a sway of up to `@shard_sway`.
  defp shard_path({fx, fy, fz}, heading, _step_deg, seed) do
    phase = seed * 1.7

    for k <- 1..round(@shard_reach / 5.0) do
      r = k * 5.0
      side = @shard_sway * :math.sin(phase + r / 6.0)
      {fx + r * :math.sin(heading) + side * :math.cos(heading), fy, fz + r * :math.cos(heading) - side * :math.sin(heading)}
    end
  end

  defp fissure_key(state), do: {Map.get(state, :fissure_n, 0), Map.update(state, :fissure_n, 1, &(&1 + 1))}

  defp heads_gone, do: for(n <- 0..(length(@serpent_heads) - 1), do: {:despawn, {:spawned, {:serpent_head, n}}})

  defp fissure_spawn(state, key, {x, z}, d, level, inner?, y \\ @fissure_floor) do
    tag = {:fissure, key}

    launchers =
      for n <- 0..(@fireball_launchers - 1),
          launcher = {:fissure_launcher, key, n},
          action <- [
            {:spawn, @hazard, {x, y, z}, %{tag: launcher, faction: @hostile, level: level, ground: true, stats_of: @trogun}},
            {:set_flags, {:spawned, launcher},
             %{passive: true, invulnerable: true, untargetable: true, stationary: true, difficulty: d}},
            {:auto_attack, {:spawned, launcher}, false}
          ],
          do: action

    actions = [
      {:spawn, @fissure[d], {x, y, z}, %{tag: tag, faction: @hostile, level: level, ground: true}},
      {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true, untargetable: true, stationary: true, difficulty: d}},
      {:auto_attack, {:spawned, tag}, false}
      | launchers
    ]

    fissures = Map.put(Map.get(state, :fissures, %{}), key, %{at: {x, y, z}, inner: inner?, live: true})
    {actions, Map.put(state, :fissures, fissures)}
  end

  defp fissure_gone(keys),
    do:
      for(
        key <- keys,
        tag <- [{:fissure, key} | for(n <- 0..(@fireball_launchers - 1), do: {:fissure_launcher, key, n})],
        do: {:despawn, {:spawned, tag}}
      )

  # Forgemaster's Call: seven spheres at their places, three out of the farthest Fissures.
  defp trogun_call(state, ctx) do
    case trogun(ctx) do
      %{position: at, guid: trogun} ->
        fissures = Map.get(state, :fissures, %{})

        far =
          fissures
          |> Enum.sort_by(fn {_, %{at: p}} -> -Context.distance(p, at) end)
          |> Enum.take(@spheres_from_fissures)

        spots = @sphere_spots ++ for({_, %{at: p}} <- far, do: p)
        keys = for {key, _} <- far, do: key

        spheres =
          for p <- spots,
              do: {:spawn, @sphere, p, %{tag: :spheres, faction: @hostile, level: trogun_level(state), ground: true, fight_of: trogun}}

        {fissure_gone(keys) ++ spheres, Map.put(state, :fissures, Map.drop(fissures, keys))}

      nil ->
        :ok
    end
  end

  # A reset or his death ends the pull: every timer the pull started (`pull_timer/3`) does nothing when it comes, and
  # a fresh pull starts its own. (Before, a wipe on his way to the forge still had him cast Exanite Weapon there 2.5 s
  # after the reset, and a quick second pull took the old pull's waves, blades and phase 4: upstream review.)
  defp trogun_clear(state, _ctx) do
    keys = Map.keys(Map.get(state, :fissures, %{}))

    {fissure_gone(keys) ++
       heads_gone() ++ [{:despawn, {:spawned, :spheres}}, {:despawn, {:spawned, :rock_show}}],
     Map.merge(state, %{
       trogun_on: false,
       fissures: %{},
       volcanic: nil,
       trogun_pull: trogun_pull(state) + 1
     })}
  end

  defp trogun_pull(state), do: Map.get(state, :trogun_pull, 0)

  # A timer of this pull of Trogun's fight: its data names the pull (`trogun_clear/2` starts the next).
  defp pull_timer(name, ms, state), do: {:timer, name, ms, {:trogun_pull, trogun_pull(state)}}

  defp this_pull?(state, pull), do: Map.get(state, :trogun_on, false) and pull == {:trogun_pull, trogun_pull(state)}

  defp forge_ms(c), do: round(Context.distance(c.position, @trogun_forge) / @trogun_walk * 1000)

  defp to_forge(c) do
    ms = forge_ms(c)
    ahead = beside_forward(@trogun_forge, @trogun_forge_yaw, 10.0)
    [{:move_to, c.guid, @trogun_forge, @trogun_walk}, {:timer, {:face, c.guid, ahead}, ms + 100}]
  end

  # `metres` ahead of a unit at `at` facing `yaw` degrees (forward = -sin, -cos).
  defp beside_forward({x, y, z}, yaw, metres) do
    a = yaw * :math.pi() / 180
    {x - metres * :math.sin(a), y, z - metres * :math.cos(a)}
  end

  defp activate(objectives), do: for(o <- objectives, do: {:public_event, :activate, @event, o})

  defp mechanic(ctx, mechanic, boss) do
    Bezgelor.Events.emit(:encounter_mechanic, %{character_id: nil, name: boss, mechanic: mechanic, outcome: "fired"})
    ctx
  end

  # -- Grond's Bone Cages ----------------------------------------------------------------------

  defp cage_actions do
    [
      {:spawn, @cage, cage_points(), tag: :cages, faction: @hostile},
      # (untargetable: a player's attacks pass it by; a community tester saw player damage spring the traps)
      {:set_flags, {:spawned, :cages},
       %{passive: true, stationary: true, invulnerable: true, untargetable: true}},
      {:auto_attack, {:spawned, :cages}, false},
      posed({:spawned, :cages}, SpringTrap.buried())
    ]
  end

  defp bury(cage), do: posed(cage, SpringTrap.buried())

  # A pose of the shared trap cycle: the unit holds it, also for a player who comes into view later.
  defp posed(who, {stand_state, emote}), do: {:stand_state, who, stand_state, emote, :held}

  @doc """
  The cage positions: `bone_cages.positions` of the `grond` encounter in the instance data
  (retail sightings), else a ring of eight in the arena (guess).
  """
  def cage_points do
    case data_cage_points() do
      [_ | _] = points -> points
      _ -> ring_points()
    end
  end

  defp data_cage_points do
    encounters = (Instances.for_world(@world) || %{})["encounters"] || []

    with %{"bone_cages" => %{"positions" => positions}} <- Enum.find(encounters, &(&1["id"] == "grond")) do
      for [x, y, z] <- positions, do: {x * 1.0, y * 1.0, z * 1.0}
    else
      _ -> []
    end
  end

  defp ring_points do
    {cx, cy, cz} = @arena

    for i <- 0..(@cage_count - 1) do
      angle = :math.pi() / 8 + 2 * :math.pi() * i / @cage_count
      {cx + @cage_radius * :math.cos(angle), cy, cz + @cage_radius * :math.sin(angle)}
    end
  end

  defp cage_check(state, ctx) do
    cages =
      for guid <- Context.spawned(ctx, :cages),
          not MapSet.member?(state.spent, guid),
          %{position: position} <- [Context.creature(ctx, guid)],
          do: {guid, position}

    caught = for {cage, position} <- cages, victim <- victims(ctx, position), do: {cage, victim}
    caught = Enum.uniq_by(caught, fn {cage, _} -> cage end)

    Enum.reduce(caught, {[], state}, fn {cage, {kind, guid}}, {actions, state} ->
      mechanic(ctx, "bone_cage_" <> Atom.to_string(kind), "grond")
      state = %{state | spent: MapSet.put(state.spent, cage)}
      respawn = if state.enraged, do: [], else: [{:timer, {:cage_ready, cage}, SpringTrap.rest_ms()}]
      clamp = [
        {:apply_aura, guid, @bone_clamp, cage},
        posed(cage, SpringTrap.spring()),
        {:timer, {:cage_up, cage}, SpringTrap.spring_ms()}
      ]

      # (the challenge belongs to Grond's fight: a cage stepped into before or after it clamps, nothing more)
      engaged? = state.grond

      case kind do
        :player when engaged? ->
          {lost, state} = fail(state, @bone_dancing, "a player was trapped in a bone cage", ctx)
          {actions ++ clamp ++ lost ++ respawn, state}

        :player ->
          {actions ++ clamp ++ respawn, state}

        :flea ->
          {actions ++ clamp ++ respawn, state}
      end
    end)
  end

  defp victims(ctx, position) do
    players = for p <- Context.players_in_range(ctx, position, @cage_reach), do: {:player, p.guid}

    fleas =
      for id <- @fleas, c <- Context.creatures(ctx, id), Context.distance(c.position, position) <= @cage_reach, do: {:flea, c.guid}

    Enum.take(players ++ fleas, 1)
  end

  # -- the exo-lab defenses ----------------------------------------------------------------------

  defp blast_pause do
    {low, high} = @blast_pause_ms
    low + :rand.uniform(high - low + 1) - 1
  end

  defp closest_player(ctx, at, range) do
    ctx
    |> Context.players_in_range(at, range)
    |> Enum.filter(& &1.alive?)
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  # Each blaster out of its cycle fires a beam: near one of the players within @blast_range, or with none near
  # under it (on its monitor's floor, @blast_drop below it): `{actions, blasters that fired}`.
  defp blast(ctx, busy) do
    players = for p <- Context.players(ctx), p.alive?, do: p
    level = (Context.instance(ctx) || %{})[:difficulty] |> then(&if(&1 == 1, do: 50, else: 25))

    fired =
      for id <- @blasters,
          b <- Context.creatures(ctx, id),
          not MapSet.member?(busy, b.guid),
          near = Enum.filter(players, &(Context.distance(b.position, &1.position) <= @blast_range)),
          do: {b.guid, if(near == [], do: on_floor(ctx, scatter(below(b.position)), b), else: scatter(Enum.random(near).position))}

    actions =
      Enum.flat_map(fired, fn {b, spot} ->
        tag = {:blast, b}

        [
          {:spawn, @hazard, spot, tag: tag, level: level, faction: @hostile},
          {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
          {:auto_attack, {:spawned, tag}, false},
          # (the blaster over it casts at it, so the client draws the green beam between them; a tick later,
          # when the beam is spawned)
          {:timer, {:blast_cast, b}, 100},
          # (Phase Blast: a 20 s cast)
          {:timer, {:blast_gone, b}, @blast_active_ms + 500},
          {:timer, {:blast_ready, b}, @blast_active_ms + 500 + blast_pause()}
        ]
      end)

    follow = if fired != [] and beams(ctx) == [], do: [{:timer, :blast_follow, @blast_follow_ms}], else: []
    {actions ++ follow, MapSet.new(fired, &elem(&1, 0))}
  end

  defp below({x, y, z}), do: {x, y - @blast_drop, z}

  # The beams that are on, of every blaster.
  defp beams(%Context{spawned: spawned} = ctx) do
    for {{:blast, _}, guids} <- spawned, guid <- guids, Context.creature(ctx, guid) != nil, do: guid
  end

  defp despawn_beams(%Context{spawned: spawned}) do
    for {{:blast, _} = tag, _} <- spawned, do: {:despawn, {:spawned, tag}}
  end

  # (not always on the player: a community tester, retail; somewhere within @blast_scatter of one, guess)
  defp scatter({x, y, z}) do
    angle = :rand.uniform() * 2 * :math.pi()
    r = @blast_scatter * :math.sqrt(:rand.uniform())
    {x + r * :math.cos(angle), y, z + r * :math.sin(angle)}
  end

  # A gladiator's slaves: the ring's slaves within 4 m of where he stands, alive and not fighting.
  defp slaves_of(ctx, guid) do
    case Context.creature(ctx, guid) do
      %{position: at} = g ->
        home = g.spawn_position || at

        for id <- @pit_slaves,
            s <- Context.creatures(ctx, id),
            not s.in_combat?,
            Context.distance(s.spawn_position || s.position, home) <= 4.0,
            do: s

      _ ->
        []
    end
  end

  defp grond_enters(ctx) do
    Enum.flat_map(for(id <- @grond, c <- Context.creatures(ctx, id), do: c), fn c ->
      speed = max(Context.distance(c.position, @arena) / (@grond_walk_ms / 1000), 1.0)
      [{:move_to, c.guid, @arena, speed}, {:timer, {:grond_in, c.guid}, @grond_walk_ms + 500}]
    end)
  end

  # A random point within @blast_range of the blaster (around the beam when the blaster is gone), on its floor: not
  # one where the ground is more than @blast_step above or below the floor under the blaster (a wall of the ruins,
  # a cliff, a pit: a community tester saw beams go up the walls, in game). Without terrain heights any point.
  defp wander_point(ctx, blaster, beam_at) do
    {cx, _, cz} = if blaster, do: blaster.position, else: beam_at
    floor = floor_height(ctx, blaster)

    candidates =
      for _ <- 1..12 do
        angle = :rand.uniform() * 2 * :math.pi()
        r = @blast_range * :math.sqrt(:rand.uniform())
        on_floor(ctx, {cx + r * :math.cos(angle), elem(beam_at, 1), cz + r * :math.sin(angle)}, blaster)
      end

    Enum.find(candidates, beam_at, fn {_, y, _} = at -> floor == nil or terrain(ctx, at, blaster) == nil or abs(y - floor) <= @blast_step end)
  end

  # A beam after a player is at the player's own height (where the player stands is the floor; the terrain is not
  # the floor on a platform: a beam went into it, a community tester's screenshot, in game). Wandering, a beam is on
  # the ground: the height of the client's terrain at its point (`BezgelorData.Terrain`, the map's own
  # heightmap; it matched a community tester's /locs on the ruins' floor within 0.3 m). The blasters hang 25 to 35 m
  # over it: at @blast_drop under the blaster, the instance data's guess, a beam ended in the air and its pulses (no
  # higher than @blast_height over the circle) missed the players under it (a community tester, in game). Without a
  # terrain file, @blast_drop under the blaster.
  # (terrain more than @blast_ground_below under the blaster, or over it, is not its floor: a level the instance has
  # nothing on, or a blaster placed elsewhere, as in a test)
  defp on_floor(ctx, {x, _, z} = at, blaster) do
    case terrain(ctx, at, blaster) do
      h when is_number(h) -> {x, h, z}
      nil -> drop(at, blaster)
    end
  end

  defp drop({x, _, z}, %{position: {_, by, _}}), do: {x, by - @blast_drop, z}
  defp drop(at, _blaster), do: at

  defp floor_height(ctx, %{position: at} = blaster), do: terrain(ctx, at, blaster)
  defp floor_height(_ctx, _blaster), do: nil

  defp terrain(ctx, {x, _, z}, blaster) do
    with h when is_number(h) <- BezgelorData.Terrain.height_at(ctx.world_id, x, z),
         true <- under?(h, blaster) do
      h / 1
    else
      _ -> nil
    end
  end

  defp under?(h, %{position: {_, by, _}}), do: h <= by and h >= by - @blast_ground_below
  defp under?(_h, _blaster), do: true

  # -- the doors ---------------------------------------------------------------------------------

  defp doors do
    case Instances.for_world(1336) do
      %{"doors" => doors} -> doors
      _ -> []
    end
  end

  defp door(id, state), do: {:door, {:spawned, {:door, id}}, state}

  defp walls(state), do: {:door, {:spawned, :drokk_walls}, state}
  defp trogun_walls(state), do: {:door, {:spawned, :trogun_walls}, state}

  defp drokk_walls do
    spawns =
      for {prop, at, yaw} <- @drokk_walls,
          do: {:spawn, 34_155, at, door: true, tag: :drokk_walls, active_prop_id: prop, far_view: true, yaw: yaw * :math.pi() / 180}

    trogun =
      for {prop, at, yaw} <- @trogun_walls,
          do: {:spawn, 34_155, at, door: true, tag: :trogun_walls, active_prop_id: prop, far_view: true, yaw: yaw * :math.pi() / 180}

    spawns ++ [walls(:open)] ++ trogun ++ [trogun_walls(:open)]
  end

  # The Drokk door stands open until the fight; the others are closed. A door unit with no model stands in for a
  # door the client draws itself (`active_prop_id`, the map prop): unbound, that prop stays shut whatever the unit says.
  defp door_spawn(%{"creature_id" => id, "position" => [x, y, z]} = d) do
    prop = if is_integer(d["active_prop_id"]), do: [active_prop_id: d["active_prop_id"]], else: []
    {:spawn, id, {x / 1, y / 1, z / 1}, [door: true, tag: {:door, id}, far_view: true, yaw: (d["yaw"] || 0) / 1 * :math.pi() / 180] ++ prop}
  end
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.Event do
  @moduledoc """
  Public event 161 of the Ruins of Kel Voreth: when three of the Blood Pit's
  gladiators and necromancers are down (phase 1) Grond's gate opens and he walks
  in from behind it, and the rest leave the arena (the map script's
  `pit_cleared`); the exo-lab defenses stop when the five Eldan Phase Monitors
  are disabled.
  """
  use BezgelorWorld.Script, public_event: 161

  @impl true
  def on_public_event_phase(1, _ctx) do
    # (Grond, spawned behind his gate at load, comes in; the rest of the Blood Pit's ring leaves the arena)
    [{:signal, :map, :pit_cleared, nil}]
  end

  def on_public_event_phase(_phase, _ctx), do: :ok

  @impl true
  def on_objective_status(459, 5, _ctx), do: [{:signal, :map, :defenses_down, nil}]
  def on_objective_status(_objective, _count, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.BombshellConstruct do
  @moduledoc """
  Drokk's Bombshell Constructs (35538, veteran 56497): detonate (Spell4 39303: 16 m, 6 s cast). One the map script
  sends out of Drokk's gate (`script_data` `to`, `speed`) flies to its place and casts when it is there (a community
  tester's report of retail); one an encounter places casts after 6 s on normal, 2 s on veteran (guess).
  """
  use BezgelorWorld.Script, creature: [35_538, 56_497]

  alias BezgelorWorld.Script.Context

  @detonate 39_303
  @normal 35_538

  @impl true
  def on_add_to_map(ctx) do
    case flight(ctx) do
      # (Drokk's map script sends it out of his gate to a place: it flies there, then casts; a community tester)
      %{to: {_, _, _} = to, speed: speed} ->
        %{position: from} = Context.owner(ctx)
        ms = round(Context.distance(from, to) / speed * 1000)
        [{:set_flags, :self, %{passive: true}}, {:move_to, :self, to, speed}, {:timer, :boom, ms + 200}]

      _ ->
        wait = if match?(%{creature_id: @normal}, Context.owner(ctx)), do: 6_000, else: 2_000
        [{:timer, :boom, wait}]
    end
  end

  defp flight(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{spawn_def: %{script_data: %{} = data}} -> data
      _ -> nil
    end
  end

  @impl true
  def on_timer(:boom, _data, _ctx), do: [{:cast, :self, @detonate, :self}, {:timer, :gone, 6_800}]
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.DestructoConstruct do
  @moduledoc """
  Drokk's Destructo Constructs (35424, veteran 56496): chase their fixated player and Self-Destruct (Spell4 39202) when
  that player (no other: a community tester, retail) is inside its circle (TelegraphDamage 2096: 7 m). They swing at no one on the way (a community tester, in game:
  one ran to its player, hit once and went back), and die of it (the tester: one stood on after its Self-Destruct): the
  spell's caster row hurts the construct itself, which the server does not take as a kill, so the script kills it.
  """
  use BezgelorWorld.Script, creature: [35_424, 56_496]

  alias BezgelorWorld.Script.Context

  @self_destruct 39_202
  # (the Self-Destruct's circle, TelegraphDamage 2096)
  @reach 7.0
  @poll_ms 400
  # (its 0.1 s cast and the 0.25 s its circle shows; designed)
  @dies_ms 700

  @impl true
  def on_add_to_map(_ctx), do: [{:auto_attack, :self, false}, {:timer, :poll, @poll_ms}]

  @impl true
  def on_timer(:poll, _data, ctx) do
    case Context.owner(ctx) do
      %{position: position, alive?: true} ->
        # (only its own target: the player its Tracking Beacon called it on, a community tester, retail)
        target = target(ctx)

        if target != nil and Enum.any?(Context.players_in_range(ctx, position, @reach), &(&1.guid == target)),
          do: [{:set_flags, :self, %{no_loot: true}}, {:cast, :self, @self_destruct, :self}, {:timer, :gone, @dies_ms}],
          else: [{:timer, :poll, @poll_ms}]

      _ ->
        :ok
    end
  end

  def on_timer(:gone, _data, _ctx), do: [{:kill, :self}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The player it is fixated on (the map script's or the encounter's `fixate`), else the one it fights.
  defp target(ctx) do
    c = ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner]
    now = Context.now(ctx)

    case c do
      %{fixate: {guid, until}} when until > now -> guid
      %{ai: %{target_guid: guid}} when is_integer(guid) -> guid
      _ -> nil
    end
  end
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.EnslavementUnit do
  @moduledoc """
  Drokk's Enslavement Units (35418, 35419, 35535, 35536). Enslave puts each player at a place of their own with a
  unit of their own (the map script, `script_data` `holds`), and the unit tethers that player (Enslave's proxy 39274:
  its Tether rows name CCStateAdditionalData 86 / 87, whose `dataInt00` is the normal / veteran unit, 35418 / 35419,
  and a 9 m length), anchored on the unit, its caster. The tether holds as long as the unit lives (a community
  tester's report of retail): the tether's own 45 s is renewed while it does (every 40 s, designed), and killing the
  unit frees its player. A unit placed without a player of its own tethers the players nearest to it.
  """
  use BezgelorWorld.Script, creature: [35_418, 35_419]

  alias BezgelorWorld.Script.Context

  @tether 39_274
  @tether_units [35_418, 35_419]
  @drokk [32_536, 32_539]
  # (a tick after the spawn, when the push has landed)
  @tether_after_ms 300
  # (before the tether's own 45 s run out)
  @renew_ms 40_000
  # (a tick after the invisible caster is spawned)
  @bind_after_ms 200

  @impl true
  def on_add_to_map(ctx) do
    case Context.owner(ctx) do
      # (it stands where it was placed: the tether's anchor followed the player it held, who could drag it along and
      # through the floor; a community tester, in game)
      %{creature_id: id} when id in @tether_units ->
        [{:set_flags, :self, %{stationary: true, passive: true}}, {:auto_attack, :self, false}, {:timer, :tether, @tether_after_ms}]

      _ ->
        :ok
    end
  end

  # The tether comes from an Enslave Invis Unit (35535, veteran 35536): Proxy 39274's last phase despawns its caster
  # (DespawnUnit 0x61 on the caster, row 158467), so a unit that cast it itself was gone 2 s later and left its player
  # tethered (a community tester, in game). This unit places one, which casts the tether anchored here. It is placed
  # where Drokk stands, as he casts Enslave (its base 39201 is his PBAE, 39274 its proxy on each player): 39274's
  # missile (Spell4ClientMissile 5229, a harpoon trailing the blue chain Chain_Nuke_01_BLU) then flies from him to the
  # player, the chain a community tester missed (retail video). Without him, at the unit.
  # A renewal holds only the players still tethered: one who broke free (a CC break) stays free (designed).
  @impl true
  def on_timer(:tether, _data, ctx) do
    with %{guid: me, creature_id: id, position: at} <- Context.owner(ctx),
         [_ | _] = held <- held(ctx, me) do
      veteran? = id == 35_419

      from =
        case for(d <- @drokk, c <- Context.creatures(ctx, d), c.alive?, do: c) do
          [drokk | _] -> drokk.position
          [] -> at
        end

      # (the unit remembers whom it holds: its death frees only them)
      {[
         {:spawn, if(veteran?, do: 35_536, else: 35_535), from,
          tag: {:enslaver, me}, faction: 691, level: if(veteran?, do: 50, else: 25)},
         {:timer, :bind, @bind_after_ms}
       ], held}
    else
      _ -> :ok
    end
  end

  def on_timer(:bind, _data, ctx) do
    with %{guid: me} <- Context.owner(ctx),
         held when is_list(held) and held != [] <- Context.state(ctx) do
      caster = {:spawned, {:enslaver, me}}
      for(guid <- held, do: {:apply_aura, guid, @tether, caster, origin: :self}) ++ [{:timer, :tether, @renew_ms}]
    else
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (first the player the map script placed here, else the nearest; later those it still holds)
  defp held(ctx, me) do
    case {Context.state(ctx), holds(ctx)} do
      {held, _} when is_list(held) -> Enum.filter(held, &Context.has_aura?(ctx, &1, @tether))
      {_, player} when is_integer(player) -> [player]
      _ -> nearest_players(ctx, me)
    end
  end

  # Killing a unit frees only the players it holds (a community tester, retail: "you free only yourself").
  @impl true
  def on_death(_killer, ctx) do
    freed =
      case Context.state(ctx) do
        held when is_list(held) -> for guid <- held, do: {:remove_aura, guid, @tether}
        _ -> []
      end

    # (it is gone once destroyed, no body left: a community tester, in game)
    freed ++ [{:despawn, :self}]
  end

  defp holds(ctx) do
    case ctx.owner && ctx.z.zone_creatures.creatures[ctx.owner] do
      %{spawn_def: %{script_data: %{holds: player}}} -> player
      _ -> nil
    end
  end

  defp nearest_players(ctx, me) do
    units = for id <- @tether_units, c <- Context.creatures(ctx, id), c.alive?, do: c

    for p <- Context.players(ctx),
        p.alive?,
        %{guid: ^me} <- [Enum.min_by(units, &Context.distance(&1.position, p.position), fn -> nil end)],
        do: p.guid
  end
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.SphereOfPrimalFire do
  @moduledoc """
  Trogun's Spheres of Primal Fire (Creature2 53854), summoned by Forgemaster's
  Call: they roll to Trogun. A player within 2.5 m over the ground catches one and gets
  Essence of Primal Fire (58770: +5% assault and support), the nearest one when there are
  several; so does a player who stands on the last of its way, beside or behind him, before
  it is spent on him. A sphere that
  reaches Trogun stacks his own buff on him (challenge 977 "Trogun Man!" is lost
  through the map script's `trogun_stack` signal). The player's 58770 has every row
  behind IsPlayer (prerequisite 1050), so it never took on him; his is 60501 (normal)
  / 73000 (veteran), each behind its Difficulty prerequisite (14409 / 14893): both are
  cast and the one of his difficulty takes.
  """
  use BezgelorWorld.Script, creature: 53_854

  alias BezgelorWorld.Script.{Context, Encounter}
  require Logger

  @essence 58_770
  @boss_essence [60_501, 73_000]
  # Its green 2 m circle (a community tester's retail screenshot): Flame Sphere Aura 58764 on itself (telegraph 8773,
  # subtype 1, beneficial). A player in it makes it cast Generic Kill Self 60387 (its proxy, players only: prerequisite
  # 1050), so it may die before the poll sees the catch: its death gives the essence too.
  @aura 58_764
  @trogun [32_531, 32_533]
  @catch_reach 2.5
  # The reach is measured over the ground, with this much height either way. A sphere goes in a straight line from its
  # place to Trogun, and his room is not flat: the floor lies at -741.5 and the forge at -737.1 (WorldLocation2 of the
  # room). A sphere on its way up to him at the forge is some 3 m over the floor 27 m out, so a player who stood on its
  # way there was farther from it than 2.5 m and never caught it. (6 m: more than the 5.6 m between the lowest and the
  # highest place a sphere starts from; designed.)
  @catch_height 6.0
  # A sphere this near Trogun is spent on him. A player on the 3 m that are left of its way still comes first
  # (`catchers/4`): one who stood on the far side of him never had a sphere within the catch reach (GitHub #3147).
  # The client's data has no such reach: both are ours.
  @hit_reach 3.0
  @speed 7.0
  @poll_ms 300

  @impl true
  def on_add_to_map(ctx) do
    case trogun(ctx) do
      %{position: position} ->
        [{:set_flags, :self, %{passive: true}}, {:cast, :self, @aura, :self}, {:move_to, :self, position, @speed},
         {:timer, :poll, @poll_ms}]

      nil -> [{:despawn, :self}]
    end
  end

  @impl true
  def on_timer(:poll, _data, ctx) do
    with %{position: position} <- Context.owner(ctx) do
      trogun = trogun(ctx)
      arrives? = trogun != nil and Context.distance(position, trogun.position) <= @hit_reach
      way_end = if arrives?, do: trogun.position, else: position

      case {catchers(ctx, position, way_end, @catch_reach), trogun} do
        {[player | _], _} ->
          [{:apply_aura, player.guid, @essence}, {:despawn, :self}]

        {[], %{guid: boss, position: boss_position} = trogun} ->
          if arrives?,
            do:
              tap(
                for(id <- @boss_essence, do: {:apply_aura, boss, id}) ++ [{:signal, :map, :trogun_stack, nil}, {:despawn, :self}],
                fn _ -> Logger.info("[Script] a Sphere of Primal Fire reached Trogun (#{trogun.ai_state})") end
              ),
            else: [{:move_to, :self, boss_position, @speed}, {:timer, :poll, @poll_ms}]

        _ ->
          [{:despawn, :self}]
      end
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_death(_killer, ctx) do
    with %{position: position} <- Context.owner(ctx),
         [player | _] <- catchers(ctx, position, position, @catch_reach + 1.0) do
      [{:apply_aura, player.guid, @essence}]
    else
      _ -> :ok
    end
  end

  # The live players on the sphere's way between `from` (where it is) and `to`, the nearest to the way first:
  # within `reach` of it over the ground (see @catch_height).
  defp catchers(ctx, {_, y, _} = from, to, reach) do
    range = Context.distance(from, to) + reach + @catch_height

    near =
      for %{position: {_, py, _} = at} = player <- Context.players_in_range(ctx, from, range),
          abs(py - y) <= @catch_height,
          off = off_way(at, from, to),
          off <= reach,
          do: {off, player}

    for {_off, player} <- Enum.sort_by(near, &elem(&1, 0)), do: player
  end

  # How far `at` is from the line between two points, over the ground.
  defp off_way({x, _, z}, {ax, _, az}, {bx, _, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    long = dx * dx + dz * dz
    t = if long > 0, do: ((x - ax) * dx + (z - az) * dz) / long, else: 0.0
    t = t |> max(0.0) |> min(1.0)
    :math.sqrt((x - ax - t * dx) ** 2 + (z - az - t * dz) ** 2)
  end

  defp trogun(ctx), do: Enum.find_value(@trogun, &List.first(Context.creatures(ctx, &1)))
end

defmodule BezgelorWorld.Scripts.RuinsOfKelVoreth.ExaniteShard do
  @moduledoc """
  Trogun's Exanite Shards (Creature2 51370), the blades of his second Exanite Weapon: the map script throws them from
  the forge along their lanes. The unit itself is invisible (its model is InvisibleMan_Cinematics); the blade is
  Exanite Shards - Damage (51860) on it: its visual 24982 puts the saw Saw_TreeCutter_02_OGE on the unit the spell
  is aimed at, and its four decals (7096/7203/7204/7205, an eight-pointed star 2.5 m out) and its one hit area
  (7403, an ellipsoid 2 m across, `BezgelorCore.Telegraph`) sit on that unit too (targetTypeFlags 0x2). So the blade
  casts it at itself and holds it on at the spell's pulse (channelPulseTime 250 ms; `repeat_ms`), and each
  execution strikes the players then within 2 m of where it is on its way (client tables; derived). A player it
  struck carries the spell's 300 ms Fluff (row 220235), and the spell takes no one under itself (AoE prerequisite
  39532), so a passing blade strikes once or twice (a community tester, retail: once).

  Its model's run speed is 10 m/s (Creature2DisplayInfo 27557 runLand 10), but retail footage shows them faster: the map
  script moves them at its own speed.
  """
  use BezgelorWorld.Script, creature: 51_370

  @damage 51_860
  # (every 100 ms, not the spell's 250: at 20.7 m/s a blade moves 5 m in 250 ms, more than its 4 m circle, and passed
  # over players between two looks, a tester: "I can get quite close without being hit"; designed)
  @pulse_ms 100

  # (a moment after it appears, once the map script has given it its faction and difficulty: 51860's damage rows ask
  # the caster's difficulty, prerequisites 14409/14893)
  @impl true
  def on_add_to_map(_ctx), do: [{:auto_attack, :self, false}, {:timer, :blade, 50}]

  @impl true
  def on_timer(:blade, _data, _ctx),
    do: [{:cast, :self, @damage, :self, [repeat_ms: @pulse_ms, quiet_repeats: true]}]

  def on_timer(_name, _data, _ctx), do: :ok
end
