defmodule BezgelorWorld.Housing.PlugChallenges do
  @moduledoc """
  The challenges of housing plugs (pure; the zone side is `BezgelorWorld.Zone.HousingPlugs`, the
  minigames are scripts under `BezgelorWorld.Scripts.Housing`).

  ## Which plug a challenge belongs to

  Thirty Challenge rows of WorldZone 1630 (Housing, the parent zone of every residence) belong
  to a plug, and the client tables say which (`plug/1`, `challenges/1`):

    * the plug's tooltip (HousingPlugItem `localizedTextIdTooltip`) quotes the challenge's name:
      Prospector Plot, "Place this plug to attempt the "Gold Grab" challenge.";
    * else the plug's name is the challenge's `localizedTextIdLocation` (the two Trench
      Battlefields: "Dominion Trench Battlefield", "Exile Trench Battlefield");
    * else its units' rows do: The Price of Clean Energy is the Power Generator's (`@by_units`).

  Their `worldZoneIdRestriction` is the Housing zone, and the `triggerVolume2IdRestriction` that held
  them to their plot is a server table the client does not have. Read as a zone, every residence
  unlocked all of them, plug or not. Designed (docs/design/designed-values.md, "Housing plug
  challenges"): a plug's challenge is unlocked, started and kept on the plot holding the plug and
  nowhere else, the plot's WorldSocket rectangle with a margin of `margin/0` m (`area/1`,
  `inside?/2`). A Housing challenge without a plug (Eviction Day, Exploding Jabbits) is unlocked
  nowhere: nothing in a residence could complete it.

  The Ice Pond's area is less than its plot (`area/2`): a recording shows the challenge's
  area warning ("Return to the Ice Pond to complete the challenge.") on a player a few metres off
  the ice, still on the plot. Its area is the ice (`ice/0`, discs that cover the ice layer of the
  cell's terrain) and the ground about its Anomaly Scanner (`ice_pond_scanner/0`), each with the
  same margin.

  So is the Protostar Hazard Training Course's: Evasive Maneuvers' row names the trigger volume of
  its Training Platform ("Return to the Training Platform to complete the challenge!"), so its area
  is the platform's floor, discs over the octagon and both end squares, and no lower than 2.2 m
  under that floor (`area/2`'s `floor:`): the ground under the platform, where its console stands,
  is not in it.

  ## Where their units stand

  A plug's scenery is a cell of the shared map `Map\\HousingPlugs00`: its World row's
  `chunkBounds` are the cell (32 m chunks from -32768) and `plugAverageHeight` its ground (eighths
  of a metre above -2048), the encoding the plot's WorldSocket uses for the plot. The client draws
  the cell in the plot's rectangle. The challenge units are not in the cell: retail's server spawned
  them, and no source we have records where. Their places here (`layout/1`) are **derived** from the
  cell's props, as offsets from the cell's centre and ground: the Prospector's Detonator by its
  mining tools and the pool under the waterfall, the Moonshiner's spigot on its grape vat and the
  still's units on the still's props, the Weather Control Station's container on the cell's prop
  that has its model, and its lightning on the platform the cell's collision meshes put around it.
  The Whirlwind's cell holds only grass and bushes, so its funnel and crystals stand by a rule of
  ours (a **guess**). The Cubig Feeder's cell holds only the feeder: the feeder unit, invisible,
  stands on the ground beside it (`feeder_spot/0`), and the Bigpig's spawn point and the Flying
  Cubigs over it by a rule of ours (a **guess**). The
  Ice Pond's Anomaly Scanner stands where a recording shows it, between a snow boulder of the
  cell and the ice. The Eldan Excavation's four units, invisible, stand on the props that draw
  their objects (a machine, a fallen panel, a pod in a crater, a statue's lap), and its Research
  Desk in front of the crates with books beside the machine, in reach from where the machine is
  used, as a recording shows the start (the spot: a **guess**), the Lopp Party's
  Celebratory Incense, invisible, beside the hookah where a recording shows it used
  (`incense_spot/0`), and the Bone Pit's Spirit Zapper by the pit's camp where a recording shows
  it; the Bone Pit's three Spirit Trappers stand around the pit by a rule of ours (a **guess**).
  The Medical Station's five Invisible Spawn Points lie on the mattresses of the cell's five beds,
  facing along them, and the Flying Saucer's Invisible Signal Point at the centre of the cell's pen.
  The Garbage Dump's six usable piles stand on its mound's surface and the Hazard Training Course's
  console and grav lift on the ground beside its platform, where the recordings show them about
  (a **guess**: no source gives their places). The Spooky Graveyard's crypt and gravestones,
  invisible, stand beside the cell's props that draw them (which prop is which gravestone: a
  **guess**); the Anti-Air Defense Tower's Rocket Launchers on the launcher props on the rim of its
  platform, its Teleporter in the middle of the tower's base and the Teleporter's destination in
  the middle of the platform; the Webbed Wood's spawn point, where Anachronondax waits, at the far
  end of its path by the webs and the pumpkins (a **guess**). Shardspire Canyon's Plushie stands at
  the foot of its rocks and its Vind Plushie on the cell's own plushie at the summit; the Magma Flow's
  Crazed Fire Elemental over the lava in the middle; the Strain Maw's Maw in the pit's mouth and its
  Box of Sweet Kicks outside the rim. The Osun Foundry's Book of Elements stands on its pedestal by the
  southern forge and its TD Endpoint on the top of the tower; the Protostar Snowfield's Translocator and
  Detonator beside a fir (a **guess**). The Blasted Landscape's two beacons stand at one spot by the north
  wall of its ruin, where two recordings show them; the Trench Battlefields' Start Control at the challenges'
  own start locations (the Dominion one in front of the cannon's base its location is inside), and their Turrets,
  invisible, on the cells' turret props. The Boxing Gym's P.A.P.P.I. stands by the bench at the ring's entrance, where a
  recording shows it; the Shade's Pyre's two invisible units on its first big ledge and by the skeleton at its top; the
  Zombie Playground's Shady Skull in the middle of the arena; Ice-Shaper on the open ground of his lair and his three
  cyclones each on the far side of a pinnacle's throw (**guesses** all three). The Power Generator's Controls,
  invisible, stand on the cell's console of their model.
  `place/2` puts an offset on a plot. A layout belongs to a plug world
  (`worldIdPlug00..03`, by the plug's facing): a facing whose world has none gets no units.
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store

  # WorldZone 1630 "Housing", the parent of Skymap (1136) and of every residence's zone.
  @housing_zone 1630

  @margin 2.0

  # The Whirlwind's Air-Infused Crystals (Creature2 37718): three rings of eight around the
  # funnel's axis, each crystal's model drawn 22, 31 and 40 m up (its unit 4.4 m lower: the model
  # floats above its origin, RiderOnTheStorm.crystal_height/0) and 6.5, 9 and 11.5 m out, each
  # ring turned half a step from the one below. Guess: the recording shows crystals around the
  # funnel's upper part (it is drawn 48.6 m high) and over the plot, and 18 of them to take in
  # 1:00; no source gives their places or number. All stand outside the 5 m circle of the
  # funnel's launch (Dust Devil Swoop's telegraph, TelegraphDamage 10838), whose targets they
  # would otherwise be.
  @crystals for ring <- 0..2,
                step <- 0..7,
                angle = (step + ring / 2) * :math.pi() / 4,
                radius = 6.5 + 2.5 * ring,
                do:
                  {37_718,
                   {Float.round(radius * :math.cos(angle), 2), 22.0 + 9.0 * ring - 4.4,
                    Float.round(radius * :math.sin(angle), 2)}, 0.0}

  # The Weather Control Station's Lightning Strike units (Creature2 42365): eight on a ring 5 m
  # around the container, each at the height of the platform's floor under it (the top of
  # PRP_Generator_ProtostarSolar_000's collision mesh, 44.5 to 45.1 m). Their number and ring are a
  # guess: the recording shows red telegraphs over wedges of the platform's floor.
  @strikes [
    {8.9, 44.6, 1.7},
    {7.4, 44.5, 5.2},
    {3.9, 45.1, 6.7},
    {0.4, 44.5, 5.2},
    {-1.1, 44.6, 1.7},
    {0.4, 44.5, -1.8},
    {3.9, 45.1, -3.3},
    {7.4, 44.5, -1.8}
  ]

  # The Cubig Feeder unit (Creature2 45419): on the ground 2.0 m west of the feeder's centre, where
  # a player beside the feeder's body stands (its tank, legs and plate keep a player 2.0 to 2.1 m
  # from its centre on that side), drawn as the invisible man (Creature2DisplayInfo 21780); the
  # cell's prop draws the feeder, as the map draws the house's exit pad (`BezgelorWorld.Housing.Exit`).
  # Standing on the prop's centre, its own model drawn over the prop's, the unit could not be used:
  # the client answered every press of F, from every side, with "Your target must be within line
  # of sight". Guess: no source gives its place; the west side is the Bigpig's, which a recording
  # shows beside the player who has just used the feeder.
  @feeder_spot {-1.0, 0.0, 0.0}
  @invisible_display 21_780

  # The Spirit Trappers' StandStates (`trapper_lit/0`, `trapper_dark/0`).
  @trapper_lit 5
  @trapper_dark 3

  # The Cubig Feeder's Bigpig Spawnpoint (Creature2 47863, invisible): the Bigpig the feeder
  # brings (45439, a Cubig drawn at modelScale 2.0, 4.4 m wide and 8.3 m long by its model's header
  # bounds) lies there, 7 m west of the feeder (whose model is 5.4 m wide), clear of it. Guess: a
  # recording shows a large dark body beside the feeder; no source gives its place.
  @bigpig_spot {-6.0, 0.0, 0.0}

  # The Flying Cubigs (47901) over the Bigpig: four tiers of four around its axis, 3 to 4.5 m out,
  # each tier turned half a step from the one below, their units 9, 17, 25 and 33 m up (a
  # Cubig's body is drawn 1.1 m above its unit, WhenCubigsFly.cubig_height/0); the Golden Cubig
  # (50295) on the axis above them, at 45 m. Guess, after a player's description ("There are four
  # tiers of Cubigs, with a Golden Cubig at the top", Jabbithole) and a recording that shows the
  # player bounce among them high over the feeder; no source gives their places or number. The
  # Bigpig's bounce throws a player about 41 m up (WhenCubigsFly.bounce_apex/0), past the
  # four tiers; the Golden Cubig is out of its reach, and in reach of a Cubig's own bounce.
  @cubigs for tier <- 0..3,
              step <- 0..3,
              {bx, _by, bz} = @bigpig_spot,
              angle = (step + tier / 2) * :math.pi() / 2,
              radius = 3.0 + 0.5 * tier,
              do:
                {47_901,
                 {Float.round(bx + radius * :math.cos(angle), 2), 9.0 + 8.0 * tier,
                  Float.round(bz + radius * :math.sin(angle), 2)}, 0.0}

  @golden_cubig {50_295, {elem(@bigpig_spot, 0), 45.0, elem(@bigpig_spot, 2)}, 0.0}

  # The Ice Pond's ice (world 1966): discs {dx, dz, radius} from the cell's centre that cover the
  # ice layer of the cell's terrain (WorldLayer 1234, HousingPlug_NorthernWilds_Ice_Aerated: its
  # weight in the blend map of the cell's two terrain chunks above half). Each disc is centred
  # where the ice is widest around it, its radius that width plus 0.75 m; the 22 discs cover 96%
  # of the ice's 551 m2 and 40 m2 beside it. Derived from the client's terrain by a rule of ours.
  @ice [
    {-4.2, -22.2, 2.6},
    {-1.2, -21.8, 3.7},
    {4.2, -18.2, 4.3},
    {5.2, -13.8, 4.2},
    {4.8, -9.2, 4.8},
    {3.2, -5.2, 4.8},
    {1.8, -1.8, 4.8},
    {6.8, 0.2, 1.8},
    {3.8, 0.8, 3.2},
    {-3.2, 2.2, 3.9},
    {2.2, 3.8, 1.9},
    {-0.8, 5.8, 2.6},
    {-5.2, 6.2, 4.4},
    {-6.2, 9.8, 4.1},
    {-6.8, 13.2, 3.8},
    {-6.2, 16.8, 3.8},
    {-5.2, 19.8, 3.9},
    {9.8, 20.8, 2.6},
    {8.8, 22.2, 2.9},
    {-0.8, 23.8, 3.2},
    {7.2, 23.8, 3.2},
    {3.8, 24.8, 3.2}
  ]

  # The Ice Pond's Anomaly Scanner (42370): on the grass of the west bank, between the snow
  # boulder PRP_Rock_RoundRock_Snow_Mid_002 (2.3 m west of it) and the ice (1.5 m east of it), where
  # a recording shows it (the boulder, a fence behind it, the ice running from it to the bench, the
  # snowman and the fir). Derived from the recording and the cell's props.
  @ice_pond_scanner {-9.6, 0.0, 1.4}

  # The Lopp Party's Celebratory Incense (Creature2 42280, its own model the Lopp carrot hookah): on
  # the ground 0.8 m south of the hookah that stands among the benches under the lanterns at the
  # plot's north end (PRP_Hookah_LoppCarrot_000, its collision mesh 5.3 m high, from 3.7 to 0.4 m
  # north of the unit), where a recording shows the incense used, drawn as the invisible man as the
  # Cubig Feeder is (`feeder_spot/0`): a unit inside the hookah's mesh could not be used. Derived
  # from the recording and the cell's props.
  @incense_spot {-6.2, 0.0, -19.3}

  # Plug world id => the discs {dx, dz, radius} that are its challenges' area, for a plug whose
  # area is less than its plot (`area/2`). The Ice Pond's: the ice, and the ground within 3 m of
  # its scanner (with the margin, the scanner's 5 m use reaches no farther).
  @shapes %{
    1966 => @ice ++ [{elem(@ice_pond_scanner, 0), elem(@ice_pond_scanner, 2), 3.0}],
    1970 => [
      {-1.25, -0.5, 12.5},
      {-1.25, -16.5, 7.5},
      {-1.25, -23.5, 7.5},
      {-1.25, 16.5, 7.5},
      {-1.25, 23.5, 7.5}
    ]
  }

  # Plug world id => the least height above the plot's ground of its challenges' area (`area/2`), for
  # a plug whose challenge is played up off the ground. The Protostar Hazard Training Course's: its
  # Training Platform, whose floor is 12.7 m up (the octagon and both end squares of
  # PRP_LargeProtostarPlatform_Floating_000, its discs in `@shapes`), from 2.2 m under it: Evasive
  # Maneuvers' row names the platform's trigger volume ("Return to the Training Platform to complete the
  # challenge!"), and a player on the ground under it is not on it.
  @floors %{1970 => 10.5}

  # Plug world id => units as {Creature2 id, {dx, dy, dz} from the cell's centre and ground, yaw}.
  # Derived from the props of the plug's cell in Map\HousingPlugs00 (see the moduledoc). East is +x
  # and north -z: the client's WorldZones named East, West, North and South lie that way (Thermock
  # Lake East and West, the Northern and Southern Orchards).
  @layouts %{
    # Prospector Plot (plug 283): world 1924, cell x -23328..-23296, z -29472..-29408, ground -1020.5.
    1924 => [
      # Detonator: between the mining tools (bucket, shovel, wheelbarrow, 7.4..9.9 east) and the
      # pool under the waterfall (1.5..2.9 east, 4.5..5.2 south).
      {45_594, {6.0, -1.2, 4.0}, 0.0},
      # Mine Spots: their explosion pattern (Spell4 44600) covers 30 m by 30 m around them; two
      # cover the 32 m by 64 m plot.
      {45_802, {0.0, -1.0, -16.0}, 0.0},
      {45_802, {0.0, -1.0, 16.0}, 0.0}
    ],
    # Moonshiner Cabin (plug 261, facing 2): world 1906, cell x -24352..-24320, z -29984..-29920,
    # ground -1023.875.
    1906 => [
      # Purple Effect: the vat of grapes (the tank of a water tower sunk to its rim, 5.3 east,
      # 3.6 north; its grapes are 2.4 m over the ground).
      {49_012, {5.3, 2.4, -3.6}, 0.0},
      # Spigot on the vat's south side, the Collection Bucket on the ground under it.
      {39_144, {5.3, 1.0, 2.2}, 0.0},
      {48_559, {5.3, -0.4, 3.0}, 0.0},
      # The still (its fireplace, 2.2 west and 16.4 north, its door 14.8 north, facing south) and
      # the two tanks beside it: seen from its door, as the retail recording shows them, the Oven
      # on the left (west, 4.6) and the Pressure Gauge on the right (east, 0.0). Each unit stands
      # on its prop at the deck's height (1.9): in the recording the selected Oven's ring lies at
      # its tank's foot on the deck. The Still's at its door: its use reaches 3 m (Spell4 41309).
      {39_158, {-2.0, 1.9, -14.6}, 0.0},
      {48_562, {-4.6, 1.9, -16.4}, 0.0},
      {48_563, {0.0, 1.9, -16.5}, 0.0}
    ],
    # Whirlwind (plug 212, every facing): world 1786, cell x -24864..-24832, z -25376..-25344,
    # ground -1024.75. Its props are grass and bushes, the nearest 3.6 m from the centre: the funnel
    # (Malgrave Dustwind, a dust devil drawn 48.6 m high at scale 2) stands on the clear centre.
    1786 => [{37_662, {0.0, 0.0, 0.0}, 0.0} | @crystals],
    # Weather Control Station (plug 349, every facing): world 1950, cell x -20768..-20736,
    # z -29984..-29952, ground -1024.125. The Electrostatic Container stands where the cell's prop
    # PRP_DefianceMilitary_PerimeterFence_000 (2542748), its own model, stands: 3.9 east, 46.0 up,
    # 1.7 south, at the middle of the platform on top of the station (its collision mesh runs from
    # the floor at 44.5 m to 58.9 m).
    1950 => [{42_307, {3.9, 46.0, 1.7}, 0.0} | Enum.map(@strikes, &{42_365, &1, 0.0})],
    # Cubig Feeder (plug 141, every facing): world 605, cell x -32032..-32000, z -29984..-29952,
    # ground -1024. The cell's one prop is the feeder (PRP_Feeder_ProtostarCubig_000, 1.0 east,
    # prop 1101344, not turned); the Cubig Feeder unit stands beside it (`@feeder_spot`).
    605 => [
      {45_419, @feeder_spot, 0.0, %{display_info: @invisible_display}},
      {47_863, @bigpig_spot, 0.0},
      @golden_cubig | @cubigs
    ],
    # Ice Pond (plug 366, facing 2): world 1966, cell x -19744..-19712, z -32032..-31968, ground
    # -1024.25. Its facings 0, 1 and 3 name worlds 1877 and 1700, whose cells hold only a build
    # animation or an under-construction sign. The Ice Anomalies are spawned on the ice
    # (`ice/0`) while a player runs the challenge.
    1966 => [{42_370, @ice_pond_scanner, 0.0}],
    # Eldan Excavation (plug 306, facing 2): world 1882, cell x -21280..-21248, z -32032..-31968,
    # ground -1025.125. Its four units and the Research Desk are drawn as the invisible man (their
    # Creature2 rows say so): the cell's props draw the objects, and each unit stands on the top of
    # its prop's collision mesh, where the client's sight test reaches it.
    1882 => [
      # Decryption Machine: the bot reprogrammer under the green powerfield sphere at the north end of
      # the deck (PRP_BotReprogrammer_Protostar_BrownGrey_000, its mesh 1.3 to 2.8 m).
      {37_741, {-4.8, 2.8, 8.1}, 0.0},
      # Eldan Fragments: the large Eldan panel lying at the deck's edge
      # (PRP_Ruins_EldanTowerPanel_Large_000, its mesh 1.4 to 2.1 m), 2.8 m east of the machine.
      {37_740, {-2.0, 2.1, 8.5}, 0.0},
      # Curious Power Module: the glowing pod at the bottom of the crater west of the deck
      # (PRP_Floor_Pod_EnergySwitch_000, its top at -0.3 m).
      {37_742, {-7.7, -0.3, 1.2}, 0.0},
      # Ancient Eldan Statue: the lap of the kneeling Eldan statue in the crater beside the Defiance
      # generator (PRP_Statue_KneelingFemaleEldan_000, 1.2 m there), reached from the grass west of it.
      {37_743, {8.0, 1.2, 19.0}, 0.0},
      # Research Desk, which starts the challenge: on the deck's floor in front of the crates with
      # books beside the machine (PRP_Crate_FramedWood_SilverBrown_000 and PRP_Books_Generic_005 at
      # -7.66, 11.68), 3.1 m from the machine. A recording shows the clock at its full 1:40 with the
      # machine's window already open, so the start was in reach from where the machine is used.
      {41_266, {-6.75, 1.5, 10.5}, 0.0}
    ],
    # Lopp Party (plug 344, facing 2): world 1961, cell x -20768..-20736, z -28960..-28896, ground
    # -1024.125. The Shiny Vind are spawned for a player who runs the challenge
    # (`BezgelorWorld.Scripts.Housing.ShinyVindChase`).
    1961 => [{42_280, @incense_spot, 0.0, %{display_info: @invisible_display}}],
    # The Bone Pit (plug 128, every facing): world 1701, cell x -29472..-29440, z
    # -26912..-26880, ground -1025.0. The pit is about 16 m across and 4 m deep, its centre near
    # the cell's. The Spirits of the Darned are spawned in it by the Spirit Zapper's script
    # (`BezgelorWorld.Scripts.Housing.ThatsTheSpirit`).
    1701 => [
      # Spirit Zapper: on the pit's west rim beside the camp's crates (PRP_Crate_SmugglerWeapon_Brown_000
      # 2.0 m west), where a recording shows it; the terrain's height there.
      {37_881, {-6.5, 1.0, 9.0}, 0.0},
      # Spirit Trappers: on the grass around the pit, 13 to 16 m from its centre, one south, one
      # north-west and one north-east. Guess: a recording shows dish-shaped pedestals around the pit
      # ("in front of the pit, far left, far right"); no source gives their places. One per
      # Creature2 row ("Ghost Trap 1", 2 and 3). Each comes lit, in its model's second state
      # (`trapper_lit/0`; the script darkens one that takes a spirit).
      {37_868, {4.5, 0.5, 13.5}, 0.0, %{stand_state: @trapper_lit}},
      {37_873, {-12.0, 0.5, -7.5}, 0.0, %{stand_state: @trapper_lit}},
      {37_874, {12.5, 0.5, -8.0}, 0.0, %{stand_state: @trapper_lit}}
    ],
    # Garbage Dump (plug 345, facing 2): world 1963, cell x -19744..-19712, z -32544..-32480, ground
    # -1016.625. Its mound fills the middle of the cell (its top about 16 to 20 m up, x -11..11,
    # z -14..18) with the chimney, a ship's engine (PRP_Ship_DefianceParts_TransportBackEngine_000),
    # standing on its north side to 27.5 m; the grass round it is 2.12 m under the cell's ground. The
    # client has seven piles ("The Pile!", Chua pipes): six that can be used and Med 1 (42374), whose
    # AnimState prerequisite (level under 1) never lets it be used. The six stand on the mound's
    # surface: Highest on the chimney's top, High 1 at the chimney's foot on the top, High 2 on the
    # upper slope above the red armchair, Med 2 on the middle of the west slope, Low by the pipes at
    # the east foot and Low 2 at the south-west foot. Guess, after the recordings (a pile at the
    # chimney's top, upper ones by the crates and above the armchair, low ones at the foot); no
    # source gives their places. Their dives: `BezgelorWorld.Scripts.Housing.DumpDiving`.
    1963 => [
      {42_372, {-0.5, 27.52, -12.0}, 0.0},
      {42_376, {2.0, 17.73, -4.5}, 0.0},
      {42_377, {-1.5, 14.99, 7.0}, 0.0},
      {42_375, {-9.0, 6.81, -2.0}, 0.0},
      {42_276, {9.5, 0.85, 6.5}, 0.0},
      {42_371, {-5.5, -0.19, 12.0}, 0.0}
    ],
    # Flying Saucer (plug 357, every facing): world 1951, cell x -22304..-22272, z -29472..-29440,
    # ground -1024.125. The pen is the trampled hay in the middle of the cell, inside its ring of six
    # rope fences about 12 m from the centre (PRP_Fence_RopePellWood_Brown_004), the shack, the bench
    # and the hay bales outside it. The client gives the plug one unit with no model of its own, the
    # Invisible Signal Point (51066): it stands at the pen's centre and runs the abductions
    # (`BezgelorWorld.Scripts.Housing.InterceptTheIkthians`), which bring the animals, the saucers
    # and their beams.
    1951 => [
      {51_066, {0.0, 0.0, 0.0}, 0.0}
    ],
    # Medical Station (plug 181, every facing): world 1755, cell x -25376..-25344, z -26912..-26880,
    # ground -1024.125. Its five beds are the cell's props: three PRP_Bed_CotMedicalIV_Grey_001 side
    # by side in the ward east of the centre (turned -90 degrees, their mattresses 1.2 to 1.35 m up),
    # the same bed alone in the west quadrant (turned 18.3 degrees, inclined, 1.3 to 1.45 m) and the
    # stretcher PRP_Bed_CotMedicalIV_Grey_000 south-east of the centre (turned -26.9 degrees, 1.7 to
    # 1.8 m). The client has five Invisible Spawn Points for the station (Creature2 56195 to 56199,
    # "Invisible Spawn Point 1" to "5"): one on each mattress, facing along its bed. The patients
    # lie there (`BezgelorWorld.Scripts.Housing.Medic`).
    1755 => [
      {56_195, {5.31, 1.25, 3.26}, -1.5708},
      {56_196, {5.79, 1.25, 6.07}, -1.5708},
      {56_197, {5.02, 1.25, 8.77}, -1.5708},
      {56_198, {-7.64, 1.4, -4.36}, 0.3194},
      {56_199, {3.7, 1.75, -3.18}, -0.4695}
    ],
    # Protostar Hazard Training Course (plug 375, every facing): world 1970, cell x -18720..-18688,
    # z -32032..-31968, ground -1024.125. Its Training Platform (PRP_LargeProtostarPlatform_Floating_000)
    # floats 12.7 m up on four arms: an octagon (x -13.5..11, z -13..12) with the raised round pad of
    # its emblem in the middle (12.9 m, about 5 m across, at x -1.2, z -1.1) and a square at each end
    # (x -8.5..6, z 12.5..26.5 and -13.5..-27). The recordings show the Training Console and the
    # Protostar Grav Lift beside each other on the ground under the platform's edge, the lift throwing
    # the player up onto it; they stand east of the octagon here, the console facing the lift (a
    # **guess**: no source gives their places). The hazards' casters: `EvasiveManeuvers`.
    1970 => [
      {47_070, {15.0, 0.0, 2.0}, 0.451},
      {46_991, {13.5, 0.0, -1.1}, 0.0}
    ],
    # Spooky Graveyard (plug 348, facing 2): world 1965, cell x -20256..-20224, z -32032..-31968,
    # ground -1024.375. Its graves are the cell's props: a hill of them at the north end (up to 2.2 m),
    # a row along the east edge and a hollow at the south end (to 1.2 m down) under the crypt, the
    # tall monument PRP_GraveStone_GenericCross_Grey_000 (5.12 east, 19.56 south, scale 0.59: 9.5 m
    # wide, 21 m high). The client's units are drawn as the invisible man (their display group says
    # so): the props draw what they stand for, and each unit stands on the ground beside its prop, on
    # the open side (inside a prop the client finds no line of sight to it). The crypt's Call to the
    # Spirits! in front of the crypt's north face; the four gravestones a player wakes, by four props
    # spread over the plot (which prop is which gravestone is a **guess**: the recordings show a
    # horned slab, a rounded one, a cross on a pole and a tilted plank). The spirits, the dig spots
    # and what is dug up: `BezgelorWorld.Scripts.Housing.HeartAndSouls`.
    1965 => [
      {46_384, {5.1, -0.93, 15.0}, 0.0},
      # Imposing Gravestone: the horned Drakken grave of the east row (PRP_Grave_Drakken_001).
      {46_503, {7.6, -0.06, -6.1}, 0.0},
      # Plain Gravestone: the rounded stone on the north hill (PRP_GraveStone_SanctuaryCommon_Grey_002).
      {46_501, {-0.2, 1.66, -16.2}, 0.0},
      # Opulent Gravestone: the tall stone in the south hollow (PRP_GraveStone_ImperuimMilitary_Grey_000).
      {46_361, {-4.74, -0.87, 15.4}, 0.0},
      # Grimy Gravestone: the small stone at the south of the east row (PRP_GraveStone_SanctuaryCommon_Grey_000).
      {46_349, {10.0, 0.0, 6.3}, 0.0}
    ],
    # Anti-Air Defense Tower (plug 193, every facing): world 1767, cell x -28448..-28416, z
    # -24864..-24832, ground -1024.375. The tower (PRP_Building_SniperTower_Generic_000, 0.79 east,
    # 0.35 north) stands in a hollow 3.1 m deep; its round platform's floor is 23.7 m up (the cell's
    # sandbags on it, PRP_SandbagWall_ImperiumMilitaryCurved_TanBrown_000 at 23.74 m) with the two
    # rocket launchers on its rim (WPN_Launcher_Generic_019 at 24.03 m). The Rocket Launcher units
    # (drawn as the invisible man) stand on those props; the Teleporter, a pad of its own model, on
    # the ground in the middle of the tower's base, and the Teleport Destination in the middle of the
    # platform, where the recordings show them. The Steamgliders: `BezgelorWorld.Scripts.Housing.SteamgliderFlurry`.
    1767 => [
      {49_724, {3.24, 24.03, 0.2}, 0.0},
      {49_724, {-1.96, 24.03, 0.21}, 0.0},
      {49_790, {0.79, -3.14, -0.35}, 0.0},
      {49_791, {0.79, 23.9, -0.35}, 0.0}
    ],
    # The Webbed Wood (plug 271, facing 2): world 1910, cell x -23328..-23296, z -29984..-29920,
    # ground -1024.25. A path runs the plot's length between twisted trees, from the lampposts and the
    # warning sign at its south end to the webs, the spider's nest eggs and the pumpkins at its north
    # end. The client's Invisible Spawn Point of the plug (49421) stands there, 4 m east and 18 m north,
    # between the pumpkins (PRP_Pumpkin_OrangePumpkin_Orange_000 and _002, 6.2 to 7.3 east, 19.4
    # north) and the nest's egg, facing down the path: Anachronondax waits there ("the far end of
    # the path by a web and pumpkins" in a recording; the spot is a **guess**).
    # `BezgelorWorld.Scripts.Housing.Eggbeater`.
    1910 => [
      {49_421, {4.0, -0.25, -18.0}, :math.pi()}
    ],
    # Shardspire Canyon (plug 353, facing 2): world 1969, cell x -19232..-19200, z -32032..-31968,
    # ground -1022.5. Rocks and floating loftite climb about 160 m to a summit at the north end. The
    # cell draws a vind plushie there (PRP_Plushie_Vind_000, 7.0 west, 15.0 north, its collision mesh
    # 158.8 to 160.7 m up): the Vind Plushie (42407) stands on the top of that mesh, where the client's
    # sight test reaches it, drawn as the invisible man, as the prop draws the plushie. The Plushie
    # (42406) that starts the climb stands on the grass at the foot, in front of the small slab at the
    # north end of the stepped rocks, where a recording shows it; derived from the recording and the
    # cell's props. `BezgelorWorld.Scripts.Housing.TopOfTheWorld`.
    1969 => [
      {42_406, {-4.0, -0.1, -22.0}, 0.0},
      {42_407, {-7.0, 160.2, -15.0}, 0.0, %{display_info: @invisible_display}}
    ],
    # Magma Flow (plug 379, every facing): world 1968, cell x -18720..-18688, z -32544..-32480,
    # ground -1024.0. A lava stream runs the plot's length, grass and ash beside it. The Crazed Fire
    # Elemental (49011) floats over the lava in the middle, where a recording shows it. Its fires
    # and the Primal Blazes: `BezgelorWorld.Scripts.Housing.StompingGrounds`.
    1968 => [
      {49_011, {1.0, 0.2, 2.0}, 0.0}
    ],
    # Strain Maw (plug 515, every facing): world 3036, cell x -21792..-21760, z -23840..-23808,
    # ground -1024.0. A pit about 10 m deep with a mouth at its bottom, its rim 7 to 9 m from its middle
    # (0.8 east, 1.6 south), flat grass round it. The Maw (62586, invisible) is in the mouth and runs
    # the challenge; the Box of Sweet Kicks (62670) stands on the grass 3 m outside the rim, as a
    # recording shows it (which side of the maw is a **guess**).
    # `BezgelorWorld.Scripts.Housing.GiveEmTheBoot`.
    3036 => [
      {62_586, {0.8, -6.0, 1.6}, 0.0},
      {62_670, {0.8, 0.2, 13.0}, 0.0}
    ],
    # Osun Foundry (plug 220, facing 2; the worlds of the other facings are placeholders): world 1909,
    # cell x -22816..-22784, z -30496..-30432, ground -1024.125. Ramps climb from the west side round to
    # the top of the tower (7 east, 15 north, 23.5 m up), where the TD Endpoint (46758, invisible) runs the
    # challenge. The Book of Elements (47716) stands on the round pedestal at the north-east corner of
    # the southern forge, on its ring's top, where a recording shows the book; derived from the
    # recording and the cell's collision meshes. The portals and the Osun:
    # `BezgelorWorld.Scripts.Housing.TowerDefender`.
    1909 => [
      {46_758, {7.0, 23.5, -15.0}, 0.0},
      {47_716, {4.0, 1.35, 5.1}, 0.0}
    ],
    # Protostar Snowfield (plug 529, every facing): world 3238, cell x -22304..-22272, z
    # -21792..-21760, ground -1023.25. Snow with rocks and firs. The Ice Crystal Translocator (68906) and
    # the Detonator (68837) stand on either side of the trunk of the fir at the south (0.7 east, 8.8 south),
    # where a recording shows them; the exact spots are a **guess**. The piles, the ball and the
    # Snowblowers: `BezgelorWorld.Scripts.Housing.MakingItSnow`.
    3238 => [
      {68_837, {2.2, -0.2, 7.2}, 0.0},
      {68_906, {-0.9, -0.2, 7.2}, 0.0}
    ],
    # Blasted Landscape (plug 313, facing 2; the worlds of the other facings are placeholders): world 1921,
    # cell x -24352..-24320, z -28960..-28896, ground -1025.625. A ruin on a cratered field. The Dominion
    # Beacon (40307) and the Exile one (40309), each shown to its own faction alone, stand at one spot at the
    # edge of the planks by the ruin's north wall; derived from two recordings, one of each faction, and the
    # cell's collision meshes. The invaders: `BezgelorWorld.Scripts.Housing.BlastedLandscape`.
    1921 => [
      {40_307, {0.0, 1.69, -5.5}, 0.0},
      {40_309, {0.0, 1.69, -5.5}, 0.0}
    ],
    # Dominion Trench Battlefield (plug 365, every facing): world 1973, cell x -20256..-20224, z
    # -31008..-30944, ground -1026.375. Open ground in the north, a trench with a big cannon in the south.
    # The Start Control (42357), a monitor without a stand, is up against the north side of the cannon's base, facing
    # north (ours): challenge 746's start location (WorldLocation2 34374), 2.4 m south, is inside the base. The Turrets
    # (46530), invisible, are on the tops of the cell's three turret props, which draw them, and an invisible unit
    # (48285) at the muzzle of each shoots (derived; the client's map props cannot turn). The invaders and the
    # explosives: `BezgelorWorld.Scripts.Housing.TrenchBattlefield`.
    1973 => [
      {42_357, {-11.7, 2.5, 20.3}, 0.0},
      {46_530, {-7.7, 2.39, 1.85}, 0.0, %{display_info: @invisible_display}},
      {46_530, {11.7, 2.78, 11.9}, 0.0, %{display_info: @invisible_display}},
      {46_530, {3.0, 3.44, 10.8}, 0.0, %{display_info: @invisible_display}},
      {48_285, {-7.93, 3.61, 0.54}, 0.0, %{display_info: @invisible_display}},
      {48_285, {10.99, 4.07, 11.06}, 0.0, %{display_info: @invisible_display}},
      {48_285, {2.16, 4.92, 9.26}, 0.0, %{display_info: @invisible_display}}
    ],
    # Exile Trench Battlefield (plug 371, every facing): world 1949, cell x -21280..-21248, z
    # -29984..-29920, ground -1026.375. As the Dominion one; the Start Control stands at
    # challenge 978's start location (WorldLocation2 38536), clear of the cannon's base.
    1949 => [
      {47_122, {-11.08, 1.93, 22.2}, -0.154},
      {47_124, {-7.4, 3.03, 1.6}, 0.0, %{display_info: @invisible_display}},
      {47_124, {11.5, 3.54, 13.35}, 0.0, %{display_info: @invisible_display}},
      {47_124, {3.0, 4.45, 10.4}, 0.0, %{display_info: @invisible_display}},
      {48_285, {-7.13, 3.04, -0.05}, 0.0, %{display_info: @invisible_display}},
      {48_285, {11.02, 3.07, 11.79}, 0.0, %{display_info: @invisible_display}},
      {48_285, {3.08, 4.87, 8.61}, 0.0, %{display_info: @invisible_display}}
    ],
    # Boxing Gym (plug 521, every facing): world 3093, 1x2. The ring, 22 m by 37 m, fills the north and the
    # middle of the plot, its floor 1.3 to 1.5 m up, with a ramp at its south side. P.A.P.P.I. (65096) stands by the bench
    # and the medical station right of the ramp, facing the way to it, where a recording of the gym shows it.
    # The opponents, the Center Ring and the Health Powerup: `BezgelorWorld.Scripts.Housing.SuperBrawl`.
    3093 => [
      {65_096, {9.3, 0.1, 15.8}, 1.93}
    ],
    # Shade's Pyre (plug 527, every facing): world 3177, 1x1. A stack of wood, furniture and straw climbs about 78 m, with
    # ledges 1 to 2.5 m apart all the way. Two of the client's Invisible Spawn Points: one on the first big ledge above
    # the base, one by the skeleton on the top (a **guess**: the client has no unit for either).
    # `BezgelorWorld.Scripts.Housing.ClimbingThePyre`.
    3177 => [
      {49_644, {3.2, 2.72, 6.2}, 0.0, %{display_info: @invisible_display}},
      {50_186, {5.1, 76.5, -2.6}, 0.0, %{display_info: @invisible_display}}
    ],
    # Ice-Shaper's Lair (plug 551, every facing): world 3445, 1x2. Three pinnacles of ice, 46 m high in the north, 37 m
    # in the south-west and 22 m in the south-east, and open ground between them. Ice-Shaper (73005) and the three
    # cyclones (73006) stand on that ground; a cyclone throws a player who comes to it on the side of its pinnacle onto
    # the pinnacle's top (the northern one, the south-western and the south-eastern, in this order). All **guesses**.
    # `BezgelorWorld.Scripts.Housing.IceShapersPrize`.
    3445 => [
      {73_005, {4.0, 0.0, 5.0}, :math.pi()},
      {73_006, {-1.0, 0.0, 4.0}, 0.0},
      {73_006, {-12.5, 0.0, -5.5}, 0.0},
      {73_006, {10.5, 0.0, -8.0}, 0.0}
    ],
    # Zombie Playground (plug 560, every facing): world 3502, 1x2. A fenced arena with a gate in the middle of each side
    # and an elemental station in each corner. The Shady Skull (75266) in its middle (a **guess**). The zombies, the
    # stations and the hazards: `BezgelorWorld.Scripts.Housing.SquirgRun`.
    3502 => [
      {75_266, {0.5, 0.1, 0.0}, :math.pi()}
    ],
    # Power Generator (plug 187, every facing): world 1920, 1x1. The generator with a roof 9.5 m up. The Temporal Waste
    # Disposal Controls (67783), invisible, at the end of the cell's console by the generator's east side, whose model is
    # theirs. The suit, the intake, the forks and the wasteoids: `BezgelorWorld.Scripts.Housing.PriceOfCleanEnergy`.
    1920 => [
      {67_783, {11.7, 1.5, 2.2}, 0.0, %{display_info: @invisible_display}}
    ]
  }

  # The Price of Clean Energy: no plug's text names it, but its units' Creature2 rows (67783 to 67795) say whose it is,
  # "Housing Plug Challenge - Power Generator".
  @by_units [{1114, 187}]

  @doc "WorldZone id of the Housing zone (1630)."
  def housing_zone, do: @housing_zone

  @doc """
  The StandState of a Spirit Trapper that takes spirits: State2 (5), whose idle its model
  (PRP_GeothermalMonitoringStation_Grey_003) has with the turns from and back to State0
  (AP_State0_State2, AP_State2_Idle, AP_State2_State0). Guess: that the second state is the lit
  dish the recording shows; State0 (3) is the dark one.
  """
  def trapper_lit, do: @trapper_lit

  @doc "The StandState of a Spirit Trapper that has just taken a spirit: State0 (3)."
  def trapper_dark, do: @trapper_dark

  @doc "The margin around a plot's rectangle that is still its challenge's area (m)."
  def margin, do: @margin

  @doc "The plug a challenge belongs to, or nil."
  @spec plug(non_neg_integer()) :: non_neg_integer() | nil
  def plug(challenge_id), do: Map.get(index().plug, challenge_id)

  @doc "Build the index now (it reads the plugs and the challenges whole), not in the first zone that asks."
  @spec warm() :: :ok
  def warm do
    _ = index()
    :ok
  end

  @doc "The challenges of a plug (ids, ascending)."
  @spec challenges(non_neg_integer()) :: [non_neg_integer()]
  def challenges(plug_id), do: Map.get(index().challenges, plug_id, [])

  @doc "Is this a challenge of the Housing zone (its area is a plot, never the zone)?"
  @spec housing?(map()) :: boolean()
  def housing?(%{worldZoneIdRestriction: @housing_zone}), do: true

  def housing?(%{worldZoneIdRestriction: r, worldZoneId: @housing_zone}) when r in [0, nil],
    do: true

  def housing?(_), do: false

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build_index()
        if map_size(index.plug) > 0, do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  defp build_index do
    plugs =
      for p <- Data.plugs(),
          do: {p.id, text(p.localizedTextIdName), text(p.localizedTextIdTooltip)}

    links =
      for c <- Store.list(:challenges),
          housing?(c),
          name = text(c.localizedTextIdName),
          name != nil,
          plug = owner(plugs, name, text(c.localizedTextIdLocation)),
          plug != nil,
          do: {c.id, plug}

    links = links ++ for({id, plug} <- @by_units, List.keymember?(plugs, plug, 0), do: {id, plug})

    %{
      plug: Map.new(links),
      challenges:
        links
        |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
        |> Map.new(fn {plug, ids} -> {plug, Enum.sort(ids)} end)
    }
  end

  defp owner(plugs, name, location) do
    quoted = "\"" <> name <> "\""

    case Enum.find(plugs, fn {_id, _name, tooltip} ->
           tooltip != nil and String.contains?(tooltip, quoted)
         end) do
      {id, _, _} ->
        id

      nil ->
        case location && Enum.find(plugs, fn {_id, plug_name, _} -> plug_name == location end) do
          {id, _, _} -> id
          _ -> nil
        end
    end
  end

  defp text(id) when is_integer(id) and id > 0 do
    case BezgelorData.get_text(id) do
      {:ok, ""} -> nil
      {:ok, text} -> text
      :error -> nil
    end
  end

  defp text(_), do: nil

  # -- the plot -------------------------------------------------------------------------

  @doc """
  The area of a plot's challenges: `%{x_min, z_min, x_max, z_max, y}` from its WorldSocket
  rectangle (`BezgelorData.Housing.plot_socket/1`, `y` its ground), or nil without one.
  """
  @spec area(non_neg_integer()) :: map() | nil
  def area(socket_id) when is_integer(socket_id) and socket_id > 0 do
    case Data.plot_socket(socket_id) do
      %{x_min: _, z_min: _, x_max: _, z_max: _, y: _} = socket ->
        Map.take(socket, [:x_min, :z_min, :x_max, :z_max, :y])

      _ ->
        nil
    end
  end

  def area(_), do: nil

  @doc """
  The area of the challenges of plug world `world` on a plot (`area/1`): for a plug whose area is
  less than its plot (the Ice Pond's ice and scanner, the Protostar Hazard Training Course's
  platform), with `discs: [{x, z, radius}]` placed on the plot, in which `inside?/2` also wants the
  position, and for one played up off the ground (the platform) a `floor:`, the least height above
  the plot's ground there.
  """
  @spec area(non_neg_integer(), non_neg_integer() | nil) :: map() | nil
  def area(socket_id, world) do
    case {area(socket_id), Map.get(@shapes, world)} do
      {%{} = area, [_ | _] = discs} ->
        area = Map.put(area, :discs, place_discs(discs, area))

        case Map.get(@floors, world) do
          nil -> area
          floor -> Map.put(area, :floor, floor)
        end

      {area, _} ->
        area
    end
  end

  @doc "Discs {dx, dz, radius} from a cell's centre, placed on a plot's area: [{x, z, radius}]."
  @spec place_discs([{number(), number(), number()}], map()) :: [{float(), float(), float()}]
  def place_discs(discs, area) do
    for {dx, dz, r} <- discs do
      {x, _y, z} = place({dx, 0.0, dz}, area)
      {x, z, r / 1}
    end
  end

  @doc """
  Is `position` in the area (`area/1`, `area/2`), its margin included? Height does not matter, but
  for an area with a `floor:` (no lower than that above its ground). An area with discs wants the
  position within one of them too, the margin added to its radius.
  """
  @spec inside?(map() | nil, {number(), number(), number()} | nil) :: boolean()
  def inside?(%{floor: floor, y: ground} = area, {_x, y, _z} = position),
    do: y >= ground + floor and inside?(Map.delete(area, :floor), position)

  def inside?(%{discs: discs} = area, {x, _y, z} = position) do
    inside?(Map.delete(area, :discs), position) and
      Enum.any?(discs, fn {cx, cz, r} -> (x - cx) ** 2 + (z - cz) ** 2 <= (r + @margin) ** 2 end)
  end

  def inside?(%{x_min: x0, z_min: z0, x_max: x1, z_max: z1}, {x, _y, z}),
    do: x >= x0 - @margin and x <= x1 + @margin and z >= z0 - @margin and z <= z1 + @margin

  def inside?(_area, _position), do: false

  @doc """
  The Ice Pond's ice: discs {dx, dz, radius} from its cell's centre (world 1966) that cover the
  ice layer of the cell's terrain (see the moduledoc). Their centres are on the ice, where it is
  widest.
  """
  @spec ice() :: [{float(), float(), float()}]
  def ice, do: @ice

  @doc "Where the Ice Pond's Anomaly Scanner stands: its offset from the cell's centre and ground."
  def ice_pond_scanner, do: @ice_pond_scanner

  @doc "Is `position` on the ice of an Ice Pond whose area is `area` (`ice/0`, no margin)?"
  @spec on_ice?(map() | nil, {number(), number(), number()} | nil) :: boolean()
  def on_ice?(%{x_min: _} = area, {x, _y, z}) do
    Enum.any?(place_discs(@ice, area), fn {cx, cz, r} ->
      (x - cx) ** 2 + (z - cz) ** 2 <= r * r
    end)
  end

  def on_ice?(_area, _position), do: false

  @doc """
  The challenge units of a plug world: `[%{creature_id, offset: {dx, dy, dz}, yaw, opts}]` (see
  the moduledoc; `opts` are spawn options of the unit's own, such as a `display_info`), `[]` for a
  world without a layout.
  """
  @spec layout(non_neg_integer()) :: [map()]
  def layout(world_id) do
    for unit <- Map.get(@layouts, world_id, []) do
      {creature_id, offset, yaw, opts} =
        case unit do
          {creature_id, offset, yaw} -> {creature_id, offset, yaw, %{}}
          {_creature_id, _offset, _yaw, _opts} = unit -> unit
        end

      %{creature_id: creature_id, offset: offset, yaw: yaw, opts: opts}
    end
  end

  @doc "Where the Cubig Feeder unit stands, as an offset from its cell's centre and ground."
  def feeder_spot, do: @feeder_spot

  @doc "The Creature2DisplayInfo of the invisible man, which the Cubig Feeder unit is drawn as."
  def invisible_display, do: @invisible_display

  @doc "Where the Lopp Party's Celebratory Incense stands, as an offset from its cell's centre and ground."
  def incense_spot, do: @incense_spot

  @doc "The plug worlds that have a layout."
  def layout_worlds, do: Map.keys(@layouts)

  @doc """
  An offset of a layout on a plot's area: the plot's centre and ground plus the offset. A plot's
  rectangle is as long as the cell along the same axis (the residence's 1x2 plots are 32 m by 64 m
  along z, as the cells are), so the offset is not turned.
  """
  @spec place({number(), number(), number()}, map()) :: {float(), float(), float()}
  def place({dx, dy, dz}, %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y}),
    do: {(x0 + x1) / 2 + dx, y + dy, (z0 + z1) / 2 + dz}

  @doc "Is a plot's rectangle laid out as the layouts are (longer along z, or square)?"
  @spec upright?(map()) :: boolean()
  def upright?(%{x_min: x0, z_min: z0, x_max: x1, z_max: z1}), do: x1 - x0 <= z1 - z0

  @doc "The plug world drawn for a plug at a facing (HousingPlugItem `worldIdPlug00..03`), or nil."
  @spec plug_world(map() | nil, integer()) :: non_neg_integer() | nil
  def plug_world(%{} = plug, facing) when facing in 0..3 do
    case Map.get(plug, :"worldIdPlug0#{facing}") do
      id when is_integer(id) and id > 0 -> id
      _ -> nil
    end
  end

  def plug_world(_plug, _facing), do: nil
end
