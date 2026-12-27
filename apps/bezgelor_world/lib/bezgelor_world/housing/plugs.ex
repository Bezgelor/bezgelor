defmodule BezgelorWorld.Housing.Plugs do
  @moduledoc """
  What a plug is, beyond its HousingPlugItem row (pure; the zone side is
  `BezgelorWorld.Zone.HousingPlugs`, the payment `Housing.PlugPayment`).

  ## Harvest plugs

  Four plug lines are gathering nodes on the plot: Mineral Deposit (Mining),
  Relic Excavation (Relic Hunter), Thicket (Survivalist) and Garden (Farmer),
  each in tiers 1-4 and an Elite (tier 5) version. The client's plug worlds
  (`worldIdPlug00..03`) hold their nodes, and no server-side table has those
  positions, so the node set is **designed**: a ring of harvest nodes of the
  tier's gathering creature around the plot's anchor (`anchor/3`), with the
  creature and display info per tier in `@nodes`. The nodes are ordinary
  HarvestUnit entities: the harvest flow, yields and tradeskill XP are
  `BezgelorWorld.Zone.Harvest`'s.

  ## Units on the cell's props

  Some plugs draw a prop in their plug world's cell that the player uses, and
  the client looks for a unit there. A finished plug of these stands that unit
  on the prop (`prop_units/2`, `prop_unit_spawns/6`), drawn with a display of
  its own, as the cell already draws the prop:

    * **Crafting stations.** The Crafting Kiosk (92) and the BBQ Pit (93, and
      its internal Tier One, 5) draw a crafting table and a grill. The client
      opens its crafting windows near a unit whose Creature2
      `tradeSkillIdStation` serves one of the player's tradeskills
      (`CraftingLib.IsAtCraftingStation`), and the server's craft check wants
      that unit too (`BezgelorWorld.Crafting`): the Crafting Station 23172 (any
      tradeskill) on the kiosk's table, the Cooking Grill 6999 (Cooking) on the
      pit's grill, both Simple objects (entity type 10, as the cities' stations
      are) drawn as the invisible man.
    * **The Crafting Kiosk's vending machine** (92): the U-Craft Ultimate Vendbot
      67549 in front of the machine, a vendor of crafting supplies with its own
      stock (`vendor_stock.json`).
    * **The Wishing Well** (213) draws a fountain 17 m across in its cell, with
      a column 15 m high in its middle. The Wishing Well unit 39042, a
      NonPlayer unit whose use shows the wish bar
      (`BezgelorWorld.Scripts.Housing.WishingWell`), stands at eight places
      around the inside of the rim, over the water, drawn as the invisible man,
      so that wherever the player stands at the rim one is a few metres away
      with nothing between them, within the use's 5 m (Spell4 116) (designed).
      A single unit in the middle was used from part of the rim only in the
      client.
    * **The Vending Machine** (206): the Snack-O-Matic 3000 39021 in front of
      the machine, a vendor with its own stock (`vendor_stock.json`).
    * **The Storage Unit** (351): the Private Storage 42328 beside the
      vault's door, a banker (`BezgelorWorld.Bank.banker?/1`), and the Antsy
      Insecurity Turret 42351 on the tripod gun beside it, whose lines are its
      Creature2 gossip set.
    * **The Training Grounds** (91): the Target Dummy 50715, drawn with its own
      model, on the boards behind the sandbags. It is a training dummy
      (`Zone.CreatureCombat.training_dummy?/1`) of the home owner's level
      (designed).
    * **The Firework Launcher** (159): The Launcher 56345 at the lever and its
      five Launchers on the cell's flares
      (`BezgelorWorld.Scripts.Housing.FireworkLauncher`).
    * **The Large Training Grounds** (272): the Super Duper Computer 39214, the
      SDC-AI 39274 and the Workbench 46239
      (`BezgelorWorld.Scripts.Housing.TrainingGrounds`).
    * **The Dominion and the Exile Hologram** (314, 392): a Hologram Projector
      and a Hologram on the stand (`BezgelorWorld.Scripts.Housing.Hologram`).
    * **The Tiki Lounge** (377): the Service Bell 45840, the Lounge Events
      board 45957 and the drinks; the bell and the board bring the rest
      (`BezgelorWorld.Scripts.Housing.TikiLounge`).
    * **The Ferris Wheel** (312): the turning wheel 62394
      (`BezgelorWorld.Scripts.Housing.FerrisWheel`) and its twelve cars 41286
      (`Zone.Platforms`).
    * **The Rocket Platform** (548): its elevator 72936 (`Zone.Lifts`).
    * **The Arcterra Far-Trader** (550): Far-Trader Nanami 72975 on her
      counter, a vendor with her own stock (`vendor_stock.json`), and
      Nanami's Kurg 72976 beside the cave.
    * **The Datascape Raid Portal** (118): the portal 51185 on the middle of
      the teleporter's platform. It is walked into (`Zone.PortalPads`) and
      leads into the raid as the portal in Western Grimvault does
      (`instances/datascape.json`).
    * **The Containment Unit** (525): the unit 66057, its Trapped Spirits 66058
      and the four captured spirits
      (`BezgelorWorld.Scripts.Housing.ContainmentUnit`).
    * **The Corrupted Laboratory** (516): the Control Panel 63077 and the rest of its
      quest's units (`BezgelorWorld.Scripts.Housing.CorruptedLaboratory`), and
      its four platforms (`Zone.Lifts`).
    * **The Hobo Train** (304): its nine hobos, the Opened Containers 48777 and
      the Dusty Belongings 48854
      (`BezgelorWorld.Scripts.Housing.HoboTrain`).
    * **The Biome plugs** (17 of them: Ellevar 354 to Arcterra 546): the portal to the place the plot is
      made after, one unit for each faction where the place has two. The client offers its click and the
      server takes the player there (`BezgelorWorld.TransportShips.biome_portal/1`).
    * **The Eldan Statue** (90) and **the Warhorn** (210): one blessing at a time
      (`BezgelorWorld.Scripts.Housing.Blessings`).
    * **The Lopp Party** (344): its 34 guests, beside its challenge
      (`BezgelorWorld.Scripts.Housing.LoppParty`).
    * **The Marauder Cove** (536): the journal, the drinks and the turrets, and
      through the journal its crew (`BezgelorWorld.Scripts.Housing.MarauderCove`).
    * **The Autumn Park** (565): the seats of its two benches, and through them
      its animals (`BezgelorWorld.Scripts.Housing.AutumnPark`).
    * **The Boxing Gym** (521): the Punching Bag, a training dummy, and the
      Speed Bag (`BezgelorWorld.Scripts.Housing.BoxingGym`), beside its challenge; and two seats.
    * **The Customization Station** (522): a Runecrafting Station and the
      Protostar Appearance Modificator, a stylist.
    * **Festival Tier 1** (152): the Food Table
      (`BezgelorWorld.Scripts.Housing.Festival`).
    * **The Low-Grav Pad** (102): its four pads
      (`BezgelorWorld.Scripts.Housing.LowGravPad`).
    * **The Outhouse** (184): its door and its seat
      (`BezgelorWorld.Scripts.Housing.Outhouse`).
    * **The Granok Trailer** (164): its door knocker
      (`BezgelorWorld.Scripts.Housing.GranokTrailer`).
    * **The Darkspur Floor Piano** (352): its keys, levers and panels
      (`BezgelorWorld.Scripts.Housing.FloorPiano`).
    * **The Pumera Matriarch Den** (538): the journal, and through it the
      matriarch and her cubs (`BezgelorWorld.Scripts.Housing.PumeraDen`).
    * **The Bot Workshop** (266): the workbench and the Construct AI Station
      (`BezgelorWorld.Scripts.Housing.BotWorkshop`).
    * **The Science Lab** (192): two Bubbling Liquids
      (`BezgelorWorld.Scripts.Housing.ScienceLab`).
    * **The Arborian Festival** (549): the Arborian Vittles Cart and the light in the frame of its portal
      (`BezgelorWorld.Scripts.Housing.ArborianFestival`, which brings the festival's Aurin).
    * **The Arcterra Refugee Camp** (552): Survivor Elby 73041, who gives "Snowbound Survivors" (quest 10484), its
      Buried Survivors and Intact Power Cells, and four refugees by the fire
      (`BezgelorWorld.Scripts.Housing.RefugeeCamp`).
    * **The Dueling Arena** (356): its two gates and the unseen units before and behind them
      (`BezgelorWorld.Scripts.Housing.DuelingArena`).
    * **The expeditions** (503 and the others of `BezgelorWorld.Housing.Expeditions`): the portal into the
      plot's small dungeon.
    * **The Lopp Treasure Paradise** (535): the Wheelbarrow and the Shiny Leaf Hookah, and through them its Lopps
      (`BezgelorWorld.Scripts.Housing.LoppTreasureParadise`).
    * **Snow Man's Land** (547): the Shovel, and through it the Lopp Vandals and the snowballs
      (`BezgelorWorld.Scripts.Housing.SnowMansLand`).

    * **The Geyser Gully** (537): an unseen unit in the vent of each of its three geysers
      (`BezgelorWorld.Scripts.Housing.GeyserGully`).
    * **The Hedge Maze** (98): three Gnawing Jabbits, and **the Zen Pond** (290): four fish
      (`BezgelorWorld.Scripts.Housing.PlugCritters`).
    * **The Retris Tower** (562): an unseen unit in its middle (`BezgelorWorld.Scripts.Housing.RetrisTower`).
    * **The Tiki Hangout** (575), **the Tournament Ground** (570) and **the Underground Casino** (561): a seat on each
      chair the cell draws.

  ## Rooms under a plot

  The Protostar Mini-House (545), the Arborian Festival (549), the Underground Casino (561), the Ominous
  Cellar (564) and Lazarin's Laboratory (577) have a room in their own cell, about 335 m under the plot, and a pair of units: a door, hatch or teleporter outside and one
  in the room. Using one takes the player to the other (`Zone.HousingRooms`). The arrivals are designed: beside
  the unit, looking away from it. When the plug goes, whoever is in the room is put out.

  The turret and the dummy stand where an archived fan database recorded them
  in the original game, to the metre. It recorded the vendor and the bank
  inside the machine and the vault, where the client does not see them; they
  stand in front instead (designed;
  `docs/research/2026-12-23-housing-useful-plugs.md`).

  ## Prices (HousingContributionInfo)

  A plug's cost is its `housingContributionInfoId00..04` rows: a **Money** row
  (type 1) is `contributionPointRequirement` copper credits, a **Renown** row
  (type 3) that much renown, an **Item** row (type 2) a requirement in points
  that the client's `ClientHousingPlugUpdate` pays with items of up to five
  tiers (`item2IdTier00..04`, each worth `contributionPointValueTier00..04`
  points; the message's five times five counts are the slot's tier counts),
  and a **War Coins** row (type 4) is only for warplot plugs. The upkeep cost
  of a plug that needs repair is its `housingContributionInfoIdUpkeepCost00..04`.

  ## Upkeep

  A plug with `housingUpkeepTypeEnum` 1 and an `upkeepTime` (days) decays that
  long after it was built or last repaired: its nodes stop spawning and the
  client shows it as needing repair until the upkeep cost is paid.
  """

  import Bitwise

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties

  # plug id => {kind, tier}. HousingPlugItem names: "Mineral Deposit Tier 1..4",
  # "Elite Mineral Deposit", ... (checked against the table in the tests).
  @harvest %{
    25 => {:mining, 1},
    26 => {:mining, 2},
    27 => {:mining, 3},
    44 => {:mining, 4},
    517 => {:mining, 5},
    28 => {:relic, 1},
    66 => {:relic, 1},
    30 => {:relic, 2},
    31 => {:relic, 3},
    46 => {:relic, 4},
    518 => {:relic, 5},
    100 => {:survivalist, 1},
    121 => {:survivalist, 2},
    122 => {:survivalist, 3},
    123 => {:survivalist, 4},
    520 => {:survivalist, 5},
    8 => {:garden, 1},
    17 => {:garden, 2},
    41 => {:garden, 3},
    42 => {:garden, 4},
    519 => {:garden, 5}
  }

  # {Creature2 id, Creature2DisplayInfo id} of a tier's node (the first
  # Creature2DisplayGroupEntry of its display group); designed, see the moduledoc.
  @nodes %{
    mining: %{1 => {18_563, 27_356}, 2 => {20_408, 23_825}, 3 => {24_681, 27_366}, 4 => {32_041, 27_374}, 5 => {32_043, 27_352}},
    relic: %{1 => {26_369, 25_967}, 2 => {27_265, 26_948}, 3 => {27_267, 26_960}, 4 => {31_811, 26_971}, 5 => {31_816, 26_982}},
    survivalist: %{1 => {24_861, 24_914}, 2 => {27_281, 27_645}, 3 => {29_522, 27_661}, 4 => {29_518, 27_658}, 5 => {29_544, 27_673}}
  }

  # Garden plug: a 3 x 2 grid of plantable ground units, 5 m apart.
  @garden_ground 5_086
  @garden_ground_display 22_418
  @garden_ground_health 135
  @garden_ground_faction 994
  @garden_rows 2
  @garden_cols 3
  @garden_spacing 5.0

  @invisible_display 21_780
  # The invisible man at twice the size: a unit whose use has no range of its own is in reach within its size.
  @wide_invisible_display 21_526

  # The Wishing Well's places: eight around the fountain's centre (its prop's place in the cell), 5.5 m
  # out (inside the rim, which is 6.2 m out at its narrowest and 8.3 m at its widest; the column's foot
  # is 4.4 m out) and 1 m up (the water's level there), each facing out.
  @well_centre {-0.26, 0.05}
  @well_places (for i <- 0..7 do
                  {cx, cz} = @well_centre
                  a = i * :math.pi() / 4

                  {{Float.round(cx + 5.5 * :math.sin(a), 3), 1.0,
                    Float.round(cz + 5.5 * :math.cos(a), 3)}, Float.round(a, 3)}
                end)

  # The Floor Piano's keys, from the low C at one end to the high C at the other: {semitones over the low C, its prop,
  # white?, {x, z} of its middle}. The models' names say which is which (left, centre, right and end keys).
  @piano_keys [
    {0, 2_547_104, true, {-0.7, 9.9}},
    {1, 2_547_103, false, {-2.7, 8.5}},
    {2, 2_547_105, true, {-0.7, 7.0}},
    {3, 2_542_997, false, {-2.7, 5.6}},
    {4, 2_542_977, true, {-0.7, 4.2}},
    {5, 2_547_102, true, {-0.7, 1.3}},
    {6, 2_543_001, false, {-2.7, -0.1}},
    {7, 2_543_000, true, {-0.6, -1.5}},
    {8, 2_542_999, false, {-2.7, -3.0}},
    {9, 2_543_008, true, {-0.6, -4.4}},
    {10, 2_543_007, false, {-2.7, -5.8}},
    {11, 2_543_006, true, {-0.7, -7.2}},
    {12, 2_542_965, true, {-0.8, -10.1}}
  ]

  # A destroyed training dummy is back after this long (designed).
  @dummy_respawn_ms 10_000

  # Plug world (HousingPlugItem worldIdPlug00..03) => the units it stands on its cell's props, each: its
  # Creature2, its offset {dx, dy, dz} from the cell's centre and ground (its World `plugAverageHeight`) and its yaw (the prop's position
  # and yaw in the world's area props; the cell is not turned for the plug's facing, so the offset is
  # not either), or `places: [{offset, yaw}]` for a unit stood at several places, the EntityType it is
  # sent as (its Creature2 CreationTypeEnum) and the display it is drawn with (the cell already draws
  # the prop). `spawn` adds to its spawn definition (`prop_unit_spawns/6`), and `level: :owner` gives it
  # the home owner's level within its Creature2's range.
  @prop_units %{
    # Crafting Kiosk: "Crafting Station - Non-Hub - PHC" (tradeSkillIdStation any) on
    # PRP_Tradeskill_GenericTable_000 (prop 1222399); and "U-Craft Ultimate Vendbot - Tier 5 - Housing - MBC" 0.6 m in
    # front of prp_playerpaths_settler_vendingmachine_001 (prop 6133225, at 3.98, -0.09, -2.79, its front to the
    # plot's middle), which is the model of its own display. Recorded at 3..4, -3, the machine itself, where a client
    # would not offer it.
    1366 => [
      %{
        kind: :station,
        creature_id: 23_172,
        offset: {2.09, 0.0, 2.71},
        yaw: 0.491,
        entity_type: 10,
        display_info: @invisible_display
      },
      %{
        kind: :vendor,
        creature_id: 67_549,
        offset: {2.8, 0.0, -2.68},
        yaw: -1.482,
        entity_type: 0,
        display_info: @invisible_display
      }
    ],
    # BBQ Pit and BBQ Pit Tier One: the Cooking Grill, described "crafting hobby TSCooking Workbench
    # (Housing) BBQ Pit" (tradeSkillIdStation 2, Cooking), on PRP_Marauder_BBQ_000 (prop 1100826).
    589 => [
      %{
        kind: :station,
        creature_id: 6_999,
        offset: {0.89, 0.0, 2.73},
        yaw: 1.842,
        entity_type: 10,
        display_info: @invisible_display
      }
    ],
    # Wishing Well: "Housing - 1x1 Wishing Well - The Wishing Well - JAP" (Activate 116, 10 m) on
    # PRP_Well_WishingWell_000 (prop 2342389, at -0.26, 0, 0.05), at eight places inside its rim.
    1787 => [
      %{
        kind: :wishing_well,
        creature_id: 39_042,
        places: @well_places,
        entity_type: 0,
        display_info: @invisible_display
      }
    ],
    # Vending Machine: the Snack-O-Matic 3000 half a metre in front of prp_vending_granokbeer_000. Recorded at
    # 0..1, 4..5, inside the machine, where the client offered it only from low camera angles. Its own
    # display (21555) is the invisible man.
    1780 => [
      %{
        kind: :vendor,
        creature_id: 39_021,
        offset: {0.4, 0.2, 2.6},
        yaw: 0.0,
        entity_type: 0,
        display_info: 21_555
      }
    ],
    # Arcterra Far-Trader: Nanami behind the wares on her counter (prp_ice_chunk_whitevale_001, 1.89 m up there) and
    # her saddled Kurg on the snow by the cave, both where the client's own pictures of the plug show them
    # (Icon_Housing1x1_3443_Arcterra_FarTrader_03 and _01), placed by the props around them to about half a metre
    # and, for the Kurg, a metre. The pictures do not tell which way the Kurg faces: toward the stall (designed).
    3443 => [
      %{
        kind: :vendor,
        creature_id: 72_975,
        offset: {-4.7, 1.89, -5.4},
        yaw: 0.0,
        entity_type: 0,
        display_info: 21_811,
        spawn: %{keep_height: true}
      },
      %{
        kind: :far_trader_kurg,
        creature_id: 72_976,
        offset: {7.5, 0.5, -10.0},
        yaw: 1.9,
        entity_type: 10,
        display_info: 21_763
      }
    ],
    # Datascape Raid Portal: "Housing - Datascape - Entrance" on the middle of prp_floor_pod_teleport_002, 4.1 m up;
    # its rim is 2.4 m up, a jump. The cell draws the light. Its own display (24312) is the invisible man.
    1526 => [
      %{
        kind: :portal,
        creature_id: 51_185,
        offset: {-0.1, 4.1, 0.4},
        yaw: 0.0,
        entity_type: 14,
        display_info: 24_312,
        spawn: %{keep_height: true}
      }
    ],
    # Storage Unit: the Private Storage at the right edge of the closed round vault's door (recorded at
    # -5..-4, -1..0, the middle of the vault, where the client never offered it) and the Antsy Insecurity
    # Turret on prp_marauder_tripodgun_000 (recorded at 10..11, 1..2), 1 m up so that it shows over the gun's
    # foot. Both their own displays (21526, 21529) are the invisible man; the bank's is twice the size, which
    # hung its bank icon over the vault's roof, so it is sent the plain one.
    1975 => [
      %{
        kind: :bank,
        creature_id: 42_328,
        offset: {1.7, 0.3, 1.0},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      },
      %{
        kind: :turret,
        creature_id: 42_351,
        offset: {10.6, 1.0, 1.8},
        yaw: 0.0,
        entity_type: 0,
        display_info: 21_529
      }
    ],
    # Training Grounds: the Target Dummy (recorded at -7..-6, 6..7) on the boards, 0.81 m up, facing the
    # middle of the plot.
    1359 => [
      %{
        kind: :training_dummy,
        creature_id: 50_715,
        offset: {-6.5, 0.81, 6.5},
        yaw: -:math.pi() / 4,
        entity_type: 0,
        display_info: 23_017,
        level: :owner,
        spawn: %{plain: false, training_dummy: true, respawn_time_ms: @dummy_respawn_ms, keep_height: true}
      }
    ],
    # Firework Launcher: "The Launcher" (recorded at 5..6, -5..-4) before prp_controlpanel_shiphand_lever_000,
    # on the side of its walkway, and "Launcher" to "Launcher 5" on the cell's five groups of ground flares:
    # the walkway, the boards and the three cannon carriages. Which launcher stands on which is not recorded.
    1732 => [
      %{
        kind: :firework_lever,
        creature_id: 56_345,
        offset: {5.1, 2.0, -4.3},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      }
      | for {creature_id, offset} <- [
              {56_337, {5.1, 1.1, -0.6}},
              {56_338, {-3.5, 0.2, 9.6}},
              {56_339, {-8.8, 0.4, 6.2}},
              {56_340, {7.5, 0.5, 9.4}},
              {56_343, {-0.4, 1.3, 0.3}}
            ] do
          %{
            kind: :firework_launcher,
            creature_id: creature_id,
            offset: offset,
            yaw: 0.0,
            entity_type: 10,
            display_info: 27_818
          }
        end
    ],
    # Dominion Hologram: the Hologram Projector (its own display, 21526, is the invisible man at twice the size) at
    # the front edge of prp_decoration_imperium_002, and the Hologram on it, facing the ramp. Both recorded at
    # -6..-5, 0..1. A display of 0 is drawn from the Creature2's display group.
    1925 => [
      %{
        kind: :hologram_projector,
        creature_id: 40_227,
        offset: {-3.7, 3.6, 0.7},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      },
      %{
        kind: :hologram,
        creature_id: 40_229,
        offset: {-5.3, 3.3, 0.7},
        yaw: -:math.pi() / 2,
        entity_type: 0,
        display_info: 0,
        spawn: %{keep_height: true}
      }
    ],
    # Exile Hologram: the same on prp_machinery_generic_holostation_000, recorded at -3..-2, 0..1.
    2174 => [
      %{
        kind: :hologram_projector,
        creature_id: 50_333,
        offset: {-1.2, 2.9, 0.1},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      },
      %{
        kind: :hologram,
        creature_id: 59_933,
        offset: {-2.5, 3.05, 0.1},
        yaw: -:math.pi() / 2,
        entity_type: 0,
        display_info: 0,
        spawn: %{keep_height: true}
      }
    ],
    # Tiki Lounge: the Service Bell (recorded at 1..2, 0..1, on the counter of prp_table_tiki_bottom_000) and the
    # Lounge Events board (6..7, -5..-4, prp_blanksign_oldwooden_000), each on the ground a step in front of where it
    # was recorded, for a player to walk up to; and two of each drink on the counter and the tables, at places where
    # they were recorded. The bell and the board have their own display, the drinks their models.
    1959 => [
      %{
        kind: :tiki_bell,
        creature_id: 45_840,
        offset: {1.1, -0.1, 1.7},
        yaw: 0.0,
        entity_type: 10,
        display_info: @wide_invisible_display,
        spawn: %{keep_height: true}
      },
      %{
        kind: :tiki_board,
        creature_id: 45_957,
        offset: {6.8, -0.1, -3.2},
        yaw: 0.0,
        entity_type: 10,
        display_info: @wide_invisible_display,
        spawn: %{keep_height: true}
      }
      | for {creature_id, display, places} <- [
              {46_168, 29_060, [{-2.6, 1.03, 4.75}, {-4.7, 1.04, 1.3}]},
              {46_174, 28_163, [{0.45, 1.04, 5.6}, {-0.55, 1.33, 0.9}]},
              {46_177, 21_671, [{3.2, 0.98, 4.2}, {-4.2, 1.08, 3.65}]}
            ] do
          %{
            kind: :tiki_drink,
            creature_id: creature_id,
            places: for(place <- places, do: {place, 0.0}),
            entity_type: 10,
            display_info: display,
            spawn: %{keep_height: true}
          }
        end
    ],
    # Hobo Train: Hubcap Willie (recorded at -1..0, 8..9), Traintrack Tezza (-1..0, 2..3) and Rambler Rusty
    # (-1..0, 3..4) in the carriage, Itchy and Musty (both 1..2, -9..-8) on the engine by the bed, and the Dusty
    # Belongings (0..1, 17..18) on the open cardboard box; its own display (27818) is the invisible man. The four
    # that walk about beside the train, and Opened Containers (recorded all along the train) on the benches' side
    # and by the campfire.
    1837 =>
      for {creature_id, display, {offset, yaw}} <- [
            {48_764, 21_348, {{-0.5, 0.95, 8.5}, 2.6}},
            {48_770, 0, {{-1.5, 1.66, 1.7}, 3.0}},
            {48_781, 24_133, {{0.6, 1.4, 4.2}, 2.4}},
            {48_767, 21_808, {{0.9, 4.67, -9.1}, -1.9}},
            {48_769, 21_808, {{2.1, 4.46, -7.9}, 1.2}},
            {48_773, 22_591, {{10.5, 0.1, -9.0}, 0.0}},
            {48_774, 22_350, {{-10.5, 0.1, -8.0}, 0.0}},
            {48_775, 21_818, {{3.0, 0.1, -26.0}, 0.0}},
            {48_776, 21_841, {{12.5, 0.1, 12.0}, 0.0}}
          ] do
        %{
          kind: :hobo,
          creature_id: creature_id,
          offset: offset,
          yaw: yaw,
          entity_type: 0,
          display_info: display,
          spawn: %{keep_height: true}
        }
      end ++
        [
          %{
            kind: :hobo_container,
            creature_id: 48_777,
            places: [{{0.9, 0.2, 15.0}, 0.0}, {{10.6, 0.1, -6.0}, 0.0}],
            entity_type: 10,
            display_info: 21_671,
            spawn: %{keep_height: true}
          },
          %{
            kind: :hobo_belongings,
            creature_id: 48_854,
            offset: {0.6, 1.2, 17.6},
            yaw: 0.0,
            entity_type: 10,
            display_info: @invisible_display
          }
        ],
    # Ferris Wheel: the wheel, bound to the one the cell draws (prp_ferriswheel_000, prop 2368695), so that one turns
    # and no second is drawn, and its twelve cars,
    # one for each mount of the rim, a twelfth of the way round apart. They start at the lowest point of the client's
    # path for them (Spline2 12934, at -22804.6 -1015.9 -29952.4 in the plug's world, whose cell has its centre at
    # -22800 -29952 and its ground at -1024.125) and go round as the model's turn does, in 40 s.
    1918 =>
      [
        %{
          kind: :ferris_wheel,
          creature_id: 62_394,
          offset: {-4.617, 0.031, -0.357},
          yaw: 0.0,
          entity_type: 10,
          display_info: 34_998,
          spawn: %{keep_height: true, active_prop_id: 2_368_695}
        }
      ] ++
        for car <- 0..11 do
          %{
            kind: :ferris_wheel_car,
            creature_id: 41_286,
            offset: {-4.6, 8.225, -0.4},
            yaw: 0.0,
            entity_type: 11,
            display_info: 28_198,
            spawn: %{keep_height: true, platform_path: %{spline_id: 12_934, period_ms: 40_000, phase: car / 12}}
          }
        end,
    # Rocket Platform: its elevator at the foot of the client's path for it (Spline2 22719, at -21263.75 -1019.95
    # -21229.64 in the plug's world, whose cell has its centre at -21264 -21248 and its ground at -1024).
    3440 => [
      %{
        kind: :lift,
        creature_id: 72_936,
        offset: {0.25, 4.05, 18.36},
        yaw: 0.0,
        entity_type: 11,
        display_info: 30_243,
        spawn: %{
          keep_height: true,
          lift: %{
            "creature_id" => 72_936,
            "spline" => 22_719,
            "path_from_unit" => true,
            # The platform is 4.7 m wide; whoever stands by the shaft at the other end calls it.
            "reach" => 2.4,
            "call_reach" => 4.5
          }
        }
      }
    ],
    # Containment Unit: the unit on the ground before the front of prp_machinery_generic_holostation_000 (whose use has
    # no range of its own), Trapped Spirits on the holostation, and a captured spirit in each of the four
    # prp_container_specimen_001. No source records where any of them stood (designed).
    3113 =>
      [
        %{
          kind: :containment_unit,
          creature_id: 66_057,
          offset: {0.0, -0.1, 4.0},
          yaw: 0.0,
          entity_type: 0,
          display_info: @wide_invisible_display,
          spawn: %{keep_height: true}
        },
        %{
          kind: :trapped_spirits,
          creature_id: 66_058,
          offset: {0.3, 1.6, 1.9},
          yaw: 0.0,
          entity_type: 10,
          display_info: @invisible_display,
          spawn: %{keep_height: true}
        }
      ] ++
        for {creature_id, display, {x, _y, z} = offset} <- [
              {66_145, 21_471, {-5.6, 1.46, 3.3}},
              {66_146, 36_358, {6.4, 1.52, -5.8}},
              {66_147, 29_052, {6.0, 1.80, 6.8}},
              {66_148, 25_697, {-3.8, 2.21, -4.0}}
            ] do
          %{
            kind: :captured_spirit,
            creature_id: creature_id,
            offset: offset,
            # Facing the middle of the plot.
            yaw: :math.atan2(x, z),
            entity_type: 0,
            display_info: display,
            spawn: %{keep_height: true}
          }
        end,
    # Corrupted Laboratory: the units of "Batteries Not Included" (9585), each a step in front of the prop it was
    # recorded in (the client offers no use of a unit inside a prop): the Control Panel before
    # prp_controlpanel_eldan_towermonitor_technophage_000 (recorded at -4, 0), the three Tech Tubes (-6, 10 to 15) and the
    # three Bio Tubes (-6, -14 to -9) before their test tubes, each with its own bit of the step's checklist, and the
    # four Emergency Reset Controls before the four prp_datascape_button_technophage_000, in the order a player
    # recorded: upper right, lower left, lower right, upper left. The Visage of the Entity over the panel. Not recorded:
    # what shows in a filled tube, inside it, and the Grav Lift. The four platforms start where the client's paths for
    # them do (Spline2 20585 to 20588, in the plug's world, whose cell has its centre at -20752 -24320 and its ground at
    # -1024): round the right tower, up to its top.
    3039 =>
      [
        %{
          kind: :laboratory_panel,
          creature_id: 63_077,
          offset: {-2.2, -0.1, 0.9},
          yaw: -:math.pi() / 2,
          entity_type: 10,
          display_info: @wide_invisible_display,
          spawn: %{keep_height: true}
        },
        %{
          kind: :laboratory_visage,
          creature_id: 63_387,
          offset: {-3.6, 4.2, 0.9},
          yaw: -:math.pi() / 2,
          entity_type: 10,
          display_info: 29_742,
          spawn: %{keep_height: true}
        },
        %{
          kind: :laboratory_grav_lift,
          creature_id: 63_783,
          offset: {-1.0, 0.0, -6.5},
          yaw: 0.0,
          entity_type: 20,
          display_info: 32_903,
          spawn: %{keep_height: true}
        },
        %{
          kind: :laboratory_grav_lift,
          creature_id: 63_784,
          offset: {-1.0, 0.0, -6.5},
          yaw: 0.0,
          entity_type: 20,
          display_info: @invisible_display,
          spawn: %{keep_height: true}
        }
      ] ++
        for {tube, material, zs, gels} <- [
              {63_385, 63_081, [10.4, 12.7, 15.1], [{63_696, 29_583, 0.3}, {63_775, 29_583, 0.3}, {63_776, 29_583, 0.3}]},
              {63_384, 63_079, [-13.3, -11.0, -8.5], [{63_777, 28_663, 0.9}, {63_778, 28_002, 0.9}, {63_779, 27_977, 0.9}]}
            ],
            {{z, {gel, display, gel_y}}, bit} <- zs |> Enum.zip(gels) |> Enum.with_index(),
            {kind, creature_id, offset, display_info, extra} <- [
              {:laboratory_tube, tube, {-3.9, -0.1, z}, @invisible_display, %{quest_checklist_idx: bit}},
              {:laboratory_gel, material, {-5.0, 1.3, z}, @invisible_display, %{}},
              {:laboratory_gel, gel, {-5.0, gel_y, z}, display, %{}}
            ] do
          %{
            kind: kind,
            creature_id: creature_id,
            offset: offset,
            yaw: 0.0,
            entity_type: 10,
            display_info: display_info,
            spawn: Map.put(extra, :keep_height, true)
          }
        end ++
        for {creature_id, offset} <- [
              {63_434, {-8.5, 28.7, -21.9}},
              {63_436, {-4.0, -0.1, -1.5}},
              {63_437, {-2.6, -0.1, -21.2}},
              {63_443, {-7.8, 30.9, 1.8}}
            ] do
          %{
            kind: :laboratory_control,
            creature_id: creature_id,
            offset: offset,
            yaw: 0.0,
            entity_type: 10,
            display_info: @invisible_display,
            spawn: %{keep_height: true}
          }
        end ++
        for {creature_id, spline_id, offset} <- [
              {63_426, 20_585, {-3.0, 0.84, -15.0}},
              {63_426, 20_586, {-3.0, 0.84, -30.0}},
              {63_537, 20_587, {-13.0, 0.84, -30.0}},
              {63_537, 20_588, {-13.0, 7.14, -15.0}}
            ] do
          %{
            kind: :lift,
            creature_id: creature_id,
            offset: offset,
            yaw: 0.0,
            entity_type: 11,
            display_info: 25_552,
            spawn: %{
              keep_height: true,
              lift: %{
                "creature_id" => creature_id,
                "spline" => spline_id,
                "path_from_unit" => true,
                # A platform is 4 m wide.
                "reach" => 2.6,
                "call_reach" => 6.0
              }
            }
          }
        end,
    # Large Training Grounds: the Super Duper Computer before prp_geothermalmonitoringstation_grey_000 (recorded
    # at 0..1, -26..-25, inside it), the SDC-AI on the holostation by it (recorded at 8..9, -23..-22), looking at
    # the middle of the platform, and the Workbench over prp_table_maraudermetalrectangle_001 (recorded at 7..8,
    # 12..13; its own display is that table, which the cell draws). The computer's own display is the invisible
    # man at twice the size.
    1907 => [
      %{
        kind: :training_computer,
        creature_id: 39_214,
        offset: {0.6, 5.4, -23.7},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      },
      %{
        kind: :training_ai,
        creature_id: 39_274,
        offset: {8.8, 6.1, -22.1},
        yaw: 2.31,
        entity_type: 0,
        display_info: 21_338,
        spawn: %{keep_height: true}
      },
      %{
        kind: :training_workbench,
        creature_id: 46_239,
        offset: {7.5, 1.7, 12.6},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display
      }
    ],
    # Eldan Statue: the unit (recorded at -1..0, -1..0, in prp_statue_eldanrobedlady_000, whose robe is 1.5 m round) on
    # four sides of the statue, over its mound.
    1365 => [
      %{
        kind: :blessing,
        creature_id: 25_233,
        places: for({x, z} <- [{-0.3, 2.1}, {1.9, -0.1}, {-0.3, -2.3}, {-2.5, -0.1}], do: {{x, 2.3, z}, 0.0}),
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ],
    # Warhorn: the unit (recorded at 5..6, 9..10, in prp_horn_falkrinbighorn_001) on three sides of the horn.
    2185 => [
      %{
        kind: :blessing,
        creature_id: 56_144,
        places: for({x, z} <- [{5.4, 6.8}, {5.4, 13.4}, {1.7, 10.5}], do: {{x, 1.5, z}, 0.0}),
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ],
    # Low-Grav Pad: the Center Pad (recorded at -1..0, 0..1) and the three Edge Pads, bound to the pads the cell draws
    # (prp_quest_jumppad_001 and _002), whose animations they play.
    1476 =>
      for {kind, creature_id, display, prop, offset, yaw} <- [
            {:low_grav_center, 41_177, 26_896, 2_461_233, {-0.2, 1.0, 0.2}, 1.58},
            {:low_grav_edge, 41_178, 26_897, 2_458_489, {-0.1, 0.7, -4.3}, 3.15},
            {:low_grav_edge, 41_178, 26_897, 2_457_516, {-4.4, 0.7, 0.1}, -1.55},
            {:low_grav_edge, 41_178, 26_897, 2_458_485, {-0.1, 0.7, 4.4}, 0.01}
          ] do
        %{
          kind: kind,
          creature_id: creature_id,
          offset: offset,
          yaw: yaw,
          entity_type: 10,
          display_info: display,
          spawn: %{keep_height: true, active_prop_id: prop}
        }
      end,
    # Outhouse: the Musty Outhouse (recorded at 5..6, -7..-6) bound to the cell's prp_marauders_slavecage_000, whose door
    # it opens; a step before that door the client's "Door" for housing (70052), which a player uses, as the Musty
    # Outhouse has nothing to press. (Its seat comes with the open door: `Scripts.Housing.Outhouse`.)
    1758 => [
      %{
        kind: :outhouse_handle,
        creature_id: 70_052,
        offset: {3.3, 3.6, -5.1},
        yaw: -1.02,
        entity_type: 0,
        display_info: @wide_invisible_display,
        spawn: %{keep_height: true}
      },
      %{
        kind: :outhouse_door,
        creature_id: 50_397,
        offset: {5.6, 2.0, -6.5},
        yaw: -1.02,
        entity_type: 0,
        display_info: 21_397,
        spawn: %{keep_height: true, active_prop_id: 2_241_673}
      }
    ],
    # Granok Trailer: the Granok Door Knocker half a metre in front of prp_doorknocker_granok (recorded at -2..-1,
    # -3..-2).
    1737 => [
      %{
        kind: :door_knocker,
        creature_id: 56_188,
        offset: {-1.4, 3.4, -2.5},
        yaw: 2.28,
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ],
    # Darkspur Floor Piano: the 13 keys and the three octave lights, invisible units bound to the cell's props; the three
    # Octave levers (recorded at 5, -8, -1 and 7) and Clear, Record and Play (-8, 7, -1 and -8), each bound to its prop and
    # again over or before it, where a player sees it; and the speaker over the middle of the keyboard.
    1947 =>
      for {kind, creature_id, prop, offset, entity_type} <-
            for({_note, prop, _white?, {x, z}} <- @piano_keys, do: {:piano_key, 42_382, prop, {x, 1.0, z}, 0}) ++
              for({prop, z} <- [{2_543_011, 7.3}, {2_543_012, -0.1}, {2_543_013, -7.5}],
                do: {:piano_light, 42_398, prop, {5.6, 1.5, z}, 0}
              ) ++
              for({prop, z} <- [{2_543_018, 7.3}, {2_542_956, -0.1}, {2_543_017, -7.5}],
                do: {:piano_lever, 42_378, prop, {5.6, 1.7, z}, 10}
              ) ++
              [
                {:piano_panel, 42_379, 2_543_020, {-7.2, 1.3, 7.1}, 10},
                {:piano_panel, 42_380, 2_543_019, {-7.2, 1.3, -0.1}, 10},
                {:piano_panel, 42_381, 2_543_021, {-7.2, 1.3, -7.3}, 10}
              ] do
        %{
          kind: kind,
          creature_id: creature_id,
          offset: offset,
          yaw: :math.pi() / 2,
          entity_type: entity_type,
          display_info: @invisible_display,
          spawn: %{keep_height: true, active_prop_id: prop}
        }
      end ++
        for {kind, creature_id, offset} <-
              for(z <- [7.3, -0.1, -7.5], do: {:piano_lever, 42_378, {5.4, 3.9, z}}) ++
                [
                  {:piano_panel, 42_379, {-5.2, 3.0, 7.1}},
                  {:piano_panel, 42_380, {-5.2, 3.0, -0.1}},
                  {:piano_panel, 42_381, {-5.2, 3.0, -7.3}},
                  {:piano_speaker, 42_399, {-0.7, 2.5, -0.1}}
                ] do
          %{
            kind: kind,
            creature_id: creature_id,
            offset: offset,
            yaw: 0.0,
            entity_type: 10,
            display_info: @invisible_display,
            spawn: %{keep_height: true}
          }
        end,
    # Pumera Matriarch Den: the journal "Observations in Pumera Care" by the water trough. The rest of the den comes and
    # goes with how it is looked after (`BezgelorWorld.Scripts.Housing.PumeraDen`). No source records a place (designed).
    3412 => [
      %{
        kind: :pumera_journal,
        creature_id: 71_623,
        offset: {9.6, -0.1, 4.2},
        yaw: -:math.pi() / 2,
        entity_type: 10,
        display_info: 26_389,
        spawn: %{keep_height: true}
      }
    ],
    # Bot Workshop: the Scrapyard Workbench (recorded at 4..5, -9..-8) over the end of its table, before the monitor, and
    # the Construct AI Station over the edge of the table under the console on the other side (designed).
    1908 => [
      %{
        kind: :scrapyard_workbench,
        creature_id: 39_333,
        offset: {4.1, 3.1, -8.1},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      },
      %{
        kind: :construct_ai_station,
        creature_id: 45_512,
        offset: {-8.5, 2.4, 0.1},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ],
    # Science Lab: a Bubbling Liquid over each of the two large beakers (recorded at -1..0, -1..0 and 5..6, 3..4:
    # prp_tools_beaker_blue_000 and prp_tools_beaker_purple_000).
    1766 => [
      %{
        kind: :bubbling_liquid,
        creature_id: 56_332,
        places: [{{-0.9, 3.6, -0.5}, 0.0}, {{5.6, 3.5, 3.1}, 0.0}],
        entity_type: 10,
        display_info: 27_818,
        spawn: %{keep_height: true}
      }
    ]
  }

  # Plugs with a party, a park or a gym (docs/research/2026-12-25-housing-party-plugs.md). `place` and `yaw` as above; a
  # `display` of 0 is the creature's own, and `more` is added to the spawn.
  @party_units Map.new(
                 %{
                   # Lopp Party (facing 2, the only one with a cell). Where the archived records of a fan database have
                   # the guests (reference, to the metre); that males and females alternate, and that a guest looks at
                   # the next one, is ours. The chief is on the small platform in the middle, before its pole.
                   1961 => [
                     {:party_guest, 42_324, 0, 0,
                      [
                        {{-12.5, 0.0, -7.5}, -1.57},
                        {{-11.5, 0.0, 6.5}, -2.68},
                        {{-10.5, 0.0, 8.5}, 0.46},
                        {{-4.5, 0.6, -2.5}, -2.08},
                        {{-2.5, 0.0, -22.5}, -3.03},
                        {{-0.5, -0.1, 13.5}, -1.11},
                        {{0.5, 0.6, -4.5}, 3.03},
                        {{0.5, 0.4, 21.5}, 0.0},
                        {{1.5, -0.2, -12.5}, 0.0},
                        {{3.5, -0.2, -13.5}, 1.11},
                        {{3.5, 1.0, 21.5}, 1.57},
                        {{7.5, 0.0, -22.5}, -3.14},
                        {{8.5, -0.1, 19.5}, -3.14},
                        {{9.5, 0.0, -21.5}, 1.11},
                        {{10.5, 0.0, -5.5}, 0.46}
                      ], %{}},
                     {:party_guest, 42_325, 0, 0,
                      [
                        {{-11.5, 0.0, -5.5}, 0.46},
                        {{-10.5, 0.0, -7.5}, 1.57},
                        {{-7.5, 0.9, 16.5}, -0.43},
                        {{-4.5, 0.6, 2.5}, -1.06},
                        {{-0.5, 0.6, 4.5}, -0.11},
                        {{-0.5, 0.5, 22.5}, -0.79},
                        {{0.5, 0.4, 20.5}, -3.14},
                        {{1.5, -0.1, -14.5}, -3.14},
                        {{1.5, -0.1, 12.5}, 2.03},
                        {{3.5, 0.7, 2.5}, 0.95},
                        {{4.5, 0.6, -1.5}, 1.89},
                        {{7.5, 0.0, -20.5}, 0.0},
                        {{8.5, 0.0, 21.5}, 0.0},
                        {{9.5, 0.0, -7.5}, -2.68}
                      ], %{}},
                     {:party_guest, 42_329, 0, 0,
                      [{{-12.5, 0.0, 25.5}, -0.46}, {{4.5, 0.0, -28.5}, 2.98}], %{}},
                     {:party_guest, 42_354, 0, 0, [{{-8.5, 0.0, -18.5}, -0.79}], %{}},
                     {:party_guest, 42_355, 0, 0, [{{-7.5, 0.0, -19.5}, 2.36}], %{}},
                     {:party_guest, 42_373, 0, 0, [{{2.5, 2.29, 0.2}, -1.57}], %{}}
                   ],
                   # Autumn Park: a seat on each bench (prp_bench_sanccommonwooden_brown_000), bound to it and unseen, as
                   # the seats of decor are. The Jabbits and Rowsdowers come and burst
                   # (`BezgelorWorld.Scripts.Housing.AutumnPark`).
                   3523 => [
                     {:park_bench, 75_583, 10, @invisible_display,
                      [{{-0.07, 0.01, 10.33}, -0.048}], %{active_prop_id: 7_306_039}},
                     {:park_bench, 75_583, 10, @invisible_display,
                      [{{-1.23, 0.04, -9.08}, 3.141}], %{active_prop_id: 7_306_043}}
                   ],
                   # Boxing Gym: the Punching Bag is the target dummy the cell draws (recorded at 3..4, 27..28), and is there
                   # to be hit, as the Training Grounds' is. The Speed Bag (recorded at -2..-1, 27..28) is the red balloon that
                   # hangs head down from the gantry to 2.2 m (prp_balloon_generic_000); its unit stands under it, unseen.
                   3093 => [
                     {:punching_bag, 65_243, 0, 0, [{{3.15, -0.05, 27.41}, 0.0}],
                      %{
                        plain: false,
                        training_dummy: true,
                        respawn_time_ms: @dummy_respawn_ms,
                        active_prop_id: 6_101_808
                      }},
                     {:speed_bag, 65_247, 0, @invisible_display, [{{-1.82, 0.21, 27.28}, 0.0}],
                      %{}}
                   ],
                   # Customization Station: the Runecrafting Station of the capitals on the one the cell draws
                   # (prp_tradeskill_weaponsmith_craftingstation_000, prop 6105820; recorded at -5..-4, 9..10), and the
                   # Protostar Appearance Modificator on the tailor's stage (recorded at 6..7, -5..-4), looking off it.
                   3096 => [
                     {:station, 49_962, 10, @invisible_display, [{{-4.17, 0.0, 9.59}, -0.749}],
                      %{}},
                     {:stylist, 65_465, 0, 0, [{{6.5, 0.65, -4.5}, 1.571}], %{}}
                   ],
                   # Festival Tier 1: the Food Table over the picnic table the cell lays (prp_table_picnicboardsfold_brown_003,
                   # prop 2283477; recorded at -2..-1, 1..2). `BezgelorWorld.Scripts.Housing.Festival` has its user eat.
                   1886 => [
                     {:food_table, 39_909, 10, @invisible_display, [{{-1.26, 0.9, 1.98}, 1.046}],
                      %{}}
                   ],
                   # Marauder Cove: the journal on the coffee table, the drinks on the counter's end and on the table by
                   # the chairs, and a turret for each gun the cell draws, bound to it (prp_marauder_tripodgun_000), whose
                   # firing it plays. The crew comes and goes (`BezgelorWorld.Scripts.Housing.MarauderCove`). No source
                   # records a place (designed). The spells of the Tonic and the Vial take the bottle away: another
                   # stands there a minute later (designed).
                   3410 => [
                     {:cove_journal, 71_624, 10, 0, [{{-9.6, 0.9, -15.4}, -1.0}], %{}},
                     {:cove_drink, 71_524, 10, 0,
                      [{{0.6, 3.2, 13.7}, 0.0}, {{-0.5, 1.2, -23.7}, 0.0}], %{}},
                     {:cove_drink, 71_523, 10, 0,
                      [{{0.3, 3.1, 15.6}, 0.0}, {{-0.5, 1.2, -24.9}, 0.0}],
                      %{respawn_time_ms: 60_000}},
                     {:cove_drink, 71_525, 10, 0, [{{-1.9, 1.3, -24.7}, 0.0}],
                      %{respawn_time_ms: 60_000}},
                     {:cove_turret, 71_526, 10, 0, [{{12.45, 0.16, 25.67}, -1.266}],
                      %{active_prop_id: 7_030_677}},
                     {:cove_turret, 71_526, 10, 0, [{{-10.56, 0.16, -8.6}, 0.959}],
                      %{active_prop_id: 7_030_678}},
                     {:cove_turret, 71_526, 10, 0, [{{11.96, 0.25, -14.53}, -1.189}],
                      %{active_prop_id: 7_030_788}}
                   ]
                 },
                 fn {world, units} ->
                   {world,
                    for {kind, creature_id, entity_type, display, [{offset, yaw} | _] = places,
                         more} <- units do
                      %{
                        kind: kind,
                        creature_id: creature_id,
                        offset: offset,
                        yaw: yaw,
                        places: places,
                        entity_type: entity_type,
                        display_info: display,
                        spawn: Map.put(more, :keep_height, true)
                      }
                    end}
                 end
               )

  @prop_units Map.merge(@prop_units, @party_units)

  # Biome plugs: the plug's world, where its portal stands (offset as above) and the portal, one Creature2 for
  # each faction the place has one for (or one for both). Recorded in the original game to the metre
  # (docs/research/2026-12-24-housing-biome-portals-and-interiors.md) but where noted; the height is the
  # cell's floor, or the flat top of the rock there. Each faces the middle of the plot (designed). The portal
  # is not in the cell, so it is drawn with its Creature2's own display. (A yaw of 0 looks along -z.)
  @biome_portals [
    # Ellevar, Deradune, Galeras, Celestion, Auroria, Algoroc (on its rock)
    {1983, {-1.5, 0.4, 9.5}, [56_528]},
    {1989, {4.5, 1.6, 6.5}, [56_527]},
    {1990, {-2.5, -0.1, 18.5}, [56_530]},
    {1991, {11.5, -0.3, -13.5}, [56_526]},
    {1993, {-3.5, 0.5, 20.5}, [56_531]},
    {2172, {8.5, 4.4, 22.5}, [56_525]},
    # Whitevale, Farside, Wilderrun, Malgrave, Grimvault (the two factions' recorded 2 m apart: between them)
    {1992, {9.0, -0.2, -17.5}, [56_534, 56_624]},
    {2381, {6.5, 0.8, -6.0}, [56_536, 56_625]},
    {3007, {10.5, -0.2, -15.5}, [56_537, 56_626]},
    {2175, {9.5, 1.7, 27.5}, [56_535]},
    {2385, {7.5, -0.1, 9.5}, [56_539, 56_627]},
    # Northern Wilds (to the Northern Wastes), Crimson Isle (to the Crimson Badlands; on its rock)
    {2191, {10.5, -0.4, -15.5}, [56_516, 56_623]},
    {1994, {-0.5, 3.3, -13.5}, [56_500, 56_631]},
    # Levian Bay (to Star-Comm Basin)
    {2193, {0.5, 0.3, 9.5}, [68_017]},
    # No record: Everstar Grove, Halon Ring, Arcterra: on the open ground of the cell (designed).
    {2192, {-9.0, -0.4, 12.0}, [56_515]},
    {1988, {-11.0, -0.2, 16.0}, [73_407]},
    {3415, {10.5, -0.5, 8.0}, [72_070, 72_071]}
  ]

  # The Everstar Grove Portal is a Simple object; the others are InstancePortal ones (Creature2 CreationTypeEnum).
  @biome_portal_units Map.new(@biome_portals, fn {world, {dx, _, dz} = offset, creatures} ->
                        {world,
                         for id <- creatures do
                           %{
                             kind: :biome_portal,
                             creature_id: id,
                             offset: offset,
                             yaw: Float.round(:math.atan2(dx, dz), 3),
                             entity_type: if(id == 56_515, do: 10, else: 14),
                             display_info: 0,
                             spawn: %{keep_height: true}
                           }
                         end}
                      end)

  # Plugs with a room under the plot (see "Rooms under a plot" in the moduledoc): the plug's world, its unit
  # outside and its unit in the room, `{creature, offset, display}`, and where a player who uses the one arrives
  # by the other, `{offset, yaw}` (`{creature, [offset], display}`: at several places). The cell draws the door, the hatch or the teleporter, so each unit is the
  # invisible man, twice the size where its use has no range of its own, before the door or on the teleporter,
  # where a client sees it. `zone` is the room's WorldZone where it has one of its own, for the server: the client
  # does not tell it.
  @rooms %{
    # The Protostar Mini-House: the two sides of its door.
    3240 => %{
      door: {72_032, {5.0, -0.1, 0.2}, @wide_invisible_display},
      exit: {72_033, {-14.6, -336.1, -15.9}, @invisible_display},
      inside: {{-12.0, -336.0, -15.9}, -:math.pi() / 2},
      outside: {{7.4, 0.0, 0.2}, -:math.pi() / 2}
    },
    # The Arborian Festival: the hatch of leaves in the ground, and the portal in the hollow under it.
    3442 => %{
      door: {72_940, {9.2, 0.9, 25.8}, @invisible_display},
      exit: {72_941, {-4.0, -336.2, 11.9}, @invisible_display},
      inside: {{-1.3, -337.1, 13.0}, -1.972},
      outside: {{5.2, 0.0, 24.5}, :math.pi() / 2}
    },
    # The Ominous Cellar: its hatch, and the head of the cellar's stairs; the player arrives at their foot.
    3512 => %{
      door: {75_513, {-0.3, 1.2, 10.9}, @wide_invisible_display},
      exit: {75_514, {-3.0, -324.5, 14.6}, @invisible_display},
      inside: {{-3.0, -330.2, 4.5}, 0.0},
      outside: {{-1.8, 0.2, 13.2}, :math.pi()},
      zone: 6024
    },
    # The Underground Casino: the teleporter in the shed and the one in the casino.
    3516 => %{
      door: {75_294, {-6.2, 1.8, -3.8}, @invisible_display},
      exit: {75_295, {5.9, -334.3, 12.0}, @invisible_display},
      inside: {{2.6, -334.7, 12.0}, :math.pi() / 2},
      outside: {{-6.2, 1.4, -0.6}, :math.pi()},
      zone: 6015
    },
    # Lazarin's Laboratory: the upright pipe with a round door in it beside the platform, and the pipe in the wall of
    # the laboratory. The units' use has a range of 2 m, so the hatch has one in the pipe, for a player who drops in
    # from the platform, and one at its foot, for a player on the ground.
    3535 => %{
      door: {75_911, [{8.1, 0.8, 9.4}, {10.5, 1.2, 9.4}], @invisible_display},
      exit: {75_912, {5.9, -333.8, 12.0}, @invisible_display},
      inside: {{3.2, -334.8, 12.0}, :math.pi() / 2},
      outside: {{12.0, 0.2, 10.5}, -2.2}
    }
  }

  @room_units Map.new(@rooms, fn {world, room} ->
                {world,
                 for {kind, side} <- [room_door: :door, room_exit: :exit] do
                   {creature, offset, display} = Map.fetch!(room, side)

                   unit = %{
                     kind: kind,
                     creature_id: creature,
                     entity_type: 10,
                     display_info: display,
                     spawn: %{keep_height: true}
                   }

                   if is_list(offset),
                     do: Map.put(unit, :places, Enum.map(offset, &{&1, 0.0})),
                     else: Map.merge(unit, %{offset: offset, yaw: 0.0})
                 end}
              end)

  # The Arborian Festival, the Arcterra Refugee Camp and the Dueling Arena
  # (docs/research/2026-12-25-housing-festival-refugees-duel.md).
  @festival_units %{
    # Arborian Festival. The Vittles Cart: a unit before and one behind the cart that the cell draws. The Portal Visual:
    # the light in the frame of the portal, which the cell leaves empty.
    3442 => [
      %{
        kind: :vittles_cart,
        creature_id: 72_946,
        places: [{{-12.5, 1.2, 3.8}, 0.0}, {{-8.6, 1.2, 4.8}, 0.0}],
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      },
      %{
        kind: :portal_light,
        creature_id: 72_947,
        offset: {-5.9, -333.3, 11.1},
        yaw: -1.972,
        entity_type: 10,
        display_info: 0,
        spawn: %{keep_height: true}
      }
    ],
    # Arcterra Refugee Camp: Survivor Elby and the four in winter clothes about the campfire, the Buried Survivors in
    # the open snow around the wreck and the Intact Power Cells on the snow nearer to it. All designed.
    3447 =>
      for {kind, creature_id, entity_type, places} <- [
            {:survivor_elby, 73_041, 0, [{{5.2, -0.6, -21.6}, 3.1}]},
            {:refugee, 73_068, 0, [{{9.7, -0.6, -21.7}, 2.2}, {{1.0, -0.6, -21.2}, -2.5}]},
            {:refugee, 73_069, 0, [{{5.4, -0.6, -18.9}, -1.0}, {{9.9, -0.6, -18.3}, 0.9}]},
            {:buried_survivor, 73_042, 0,
             [
               {{-12.5, -0.5, -5.0}, 0.4},
               {{-12.0, -0.6, 3.0}, 2.9},
               {{-9.0, -0.2, 9.0}, 1.3},
               {{-11.5, -0.5, 16.0}, -2.0},
               {{12.0, -0.4, 3.0}, -0.7},
               {{13.0, 0.3, 9.0}, 2.1},
               {{13.0, 0.5, 14.0}, -1.5},
               {{7.0, -0.6, -6.0}, 0.0},
               {{2.5, -0.6, -11.5}, 1.8},
               {{-5.5, -0.9, -14.5}, -2.7}
             ]},
            {:power_cell, 73_072, 8,
             [
               {{6.0, 0.7, 4.0}, 0.5},
               {{4.0, 0.2, -2.0}, 2.0},
               {{-9.0, -0.2, 5.0}, -1.1},
               {{-10.0, 0.4, -3.5}, 2.8},
               {{-8.5, 0.5, 13.0}, 0.9},
               {{12.5, 0.1, 6.0}, -2.4},
               {{-9.0, -0.3, -15.0}, 1.6}
             ]}
          ] do
        %{
          kind: kind,
          creature_id: creature_id,
          places: places,
          entity_type: entity_type,
          display_info: 0,
          spawn: %{keep_height: true}
        }
      end,
    # Dueling Arena. The gates (A on the cell's -z side, B on the other: our choice), Door units bound to the gates that
    # the cell draws and spawned open; the unseen units, whose places are where a gate takes a player: designed, 4 m from
    # the gate on either side, clear of its doorway.
    1985 =>
      for {kind, creature_id, offset, yaw, prop} <- [
            {:pit_gate, 42_282, {0.5, 0.1, -18.4}, :math.pi(), 2_542_553},
            {:pit_gate, 42_359, {0.8, 0.1, 17.9}, 0.0, 2_542_552}
          ] do
        %{
          kind: kind,
          creature_id: creature_id,
          offset: offset,
          yaw: yaw,
          entity_type: 4,
          display_info: 27_700,
          spawn: %{keep_height: true, active_prop_id: prop, door_open: true}
        }
      end ++
        for {creature_id, z, yaw} <- [
              {42_313, -14.4, :math.pi()},
              {42_361, -22.9, 0.0},
              {42_362, 13.9, 0.0},
              {42_363, 22.4, :math.pi()}
            ] do
          %{
            kind: :pit_marker,
            creature_id: creature_id,
            offset: {0.8, 0.1, z},
            yaw: yaw,
            entity_type: 10,
            display_info: @invisible_display,
            spawn: %{keep_height: true}
          }
        end
  }

  # The Lopp Treasure Paradise and Snow Man's Land (docs/research/2026-12-25-housing-lopp-snow.md): the units that are
  # always there. The others come and go (`BezgelorWorld.Scripts.Housing.PlugCrew`).
  @lopp_units Map.new(
                %{
                  # The Wheelbarrow and the Hookah on those the cell draws, bound to them (reference: the props' places).
                  3409 => [
                    {:paradise_wheelbarrow, 71_410, {9.82, -0.06, 22.25}, -2.732,
                     %{active_prop_id: 7_030_118}},
                    {:paradise_hookah, 71_425, {-0.22, -0.38, 3.17}, -1.43,
                     %{active_prop_id: 7_030_055}}
                  ],
                  # The Shovel on the open ground between the two forts (designed).
                  3441 => [{:snow_shovel, 73_127, {0.0, -0.1, 1.0}, 0.6, %{}}]
                },
                fn {world, units} ->
                  {world,
                   for {kind, creature_id, offset, yaw, more} <- units do
                     %{
                       kind: kind,
                       creature_id: creature_id,
                       offset: offset,
                       yaw: yaw,
                       entity_type: 10,
                       display_info: 0,
                       spawn: Map.merge(%{keep_height: true}, more)
                     }
                   end}
                end
              )

  # Seats (docs/research/2026-12-25-housing-small-plugs.md), each bound to a chair that the cell draws, and unseen, as
  # the seats of decor are. The client has a chair to sit on for three 1x1 plugs by name: every upright chair of theirs has
  # one. plug world => [{Creature2, [{prop, offset, yaw}]}].
  @seats %{
    # Tiki Hangout: the Tiki Hangout Chair, on each prp_tiki_chair_000.
    3534 => [
      {75_863,
       [
         {7_316_301, {-8.19, 0.03, 3.41}, -1.21},
         {7_316_302, {-7.01, 0.03, 3.33}, -0.32},
         {7_316_303, {-8.29, 0.03, 0.14}, -3.14},
         {7_316_304, {-6.76, 0.03, 0.03}, 2.28},
         {7_316_307, {-8.29, 0.03, 7.78}, -3.14},
         {7_316_308, {-8.19, 0.03, 11.01}, -2.17},
         {7_316_309, {-6.85, 0.03, 10.95}, 0.94},
         {7_316_310, {-6.76, 0.03, 7.63}, -3.08},
         {7_316_311, {7.88, 0.03, 7.76}, 2.66},
         {7_316_312, {8.15, 0.03, 10.96}, 0.69},
         {7_316_313, {9.64, 0.03, 10.95}, 0.98},
         {7_316_314, {9.58, 0.03, 7.82}, -3.00},
         {7_316_315, {8.06, 0.03, 0.24}, -3.14},
         {7_316_316, {8.15, 0.03, 3.56}, 0.73},
         {7_316_317, {9.49, 0.03, 3.43}, 0.32},
         {7_316_318, {9.58, 0.03, 0.22}, -3.14},
         {7_316_226, {-3.11, 1.32, -8.68}, 2.44},
         {7_316_227, {-1.95, 1.32, -7.36}, 2.44},
         {7_316_228, {2.0, 1.32, -7.47}, 2.44},
         {7_316_229, {3.13, 1.32, -8.68}, 2.44},
         {7_316_287, {-5.11, 1.32, -9.15}, 2.44},
         {7_316_288, {-7.67, 1.32, -9.13}, 2.44},
         {7_316_289, {-12.56, 1.32, -9.15}, 2.44},
         {7_316_290, {-14.05, 1.32, -8.91}, 2.19},
         {7_316_291, {5.28, 1.32, -9.15}, 1.69},
         {7_316_293, {7.83, 1.32, -9.15}, 1.87},
         {7_316_294, {11.36, 1.32, -9.15}, 1.87},
         {7_316_295, {13.76, 1.32, -9.08}, 1.53}
       ]}
    ],
    # Tournament Ground: the Tournament Ground Chair, on the chairs of the two stands (prp_chair_defiance_000 and
    # prp_chair_heart_001).
    3528 => [
      {75_753,
       [
         {7_313_939, {14.76, 1.7, 0.62}, 1.57},
         {7_313_051, {-14.41, 1.7, -0.52}, -1.57},
         {7_313_130, {-14.41, 1.7, 1.1}, -1.57},
         {7_313_952, {14.76, 1.7, -2.92}, 1.81},
         {7_313_953, {14.92, 1.7, -4.67}, 1.45},
         {7_313_954, {15.1, 1.7, -6.46}, 1.57},
         {7_313_955, {15.1, 1.7, -8.13}, 1.63},
         {7_313_956, {15.1, 1.7, 2.53}, 1.57},
         {7_313_958, {15.1, 1.7, 5.99}, 1.57},
         {7_313_959, {15.1, 1.7, 7.74}, 1.57},
         {7_313_978, {14.76, 1.7, -1.01}, 1.57},
         {7_313_099, {-14.74, 1.7, 3.02}, -1.57},
         {7_313_100, {-14.57, 1.7, 4.77}, -1.44},
         {7_313_101, {-14.62, 1.7, 6.56}, -1.48},
         {7_313_102, {-14.74, 1.7, 8.23}, -1.57},
         {7_313_103, {-14.39, 1.7, -2.43}, -1.85},
         {7_313_104, {-14.74, 1.7, -4.1}, -1.57},
         {7_313_105, {-14.74, 1.7, -5.89}, -1.57},
         {7_313_106, {-14.74, 1.7, -7.64}, -1.57},
         {7_313_957, {14.82, 1.7, 4.2}, 1.25}
       ]}
    ],
    # Underground Casino: the Gambling Den Chair, on the chairs of the den (prp_chair_marauders_002 and
    # prp_chair_bigroundworn_red_000; another lies overturned).
    3516 => [
      {75_296,
       [
         {7_224_328, {-7.04, 1.18, 6.11}, -2.97},
         {7_224_329, {-14.38, 1.18, 6.11}, 2.91},
         {7_224_307, {0.83, 1.18, -2.07}, -0.77},
         {7_224_308, {13.77, 1.18, 6.28}, 2.71},
         {7_224_312, {2.54, 1.47, 7.87}, 0.32}
       ]}
    ],
    # Boxing Gym: a Stool (recorded at 10, 11) on the bar's chair there, and a Bench (recorded at 10, 22).
    3093 => [
      {57_205, [{6_101_968, {10.63, 0.75, 11.41}, 0.35}]},
      {56_822, [{6_103_113, {10.64, 0.04, 22.74}, 0.00}]}
    ]
  }

  @seat_units (for {world, kinds} <- @seats, into: %{} do
                 {world,
                  for {creature_id, seats} <- kinds, {prop, offset, yaw} <- seats do
                    %{
                      kind: :seat,
                      creature_id: creature_id,
                      offset: offset,
                      yaw: yaw,
                      entity_type: 10,
                      display_info: @invisible_display,
                      spawn: %{keep_height: true, active_prop_id: prop}
                    }
                  end}
               end)

  # The Geyser Gully, the Hedge Maze, the Zen Pond and the Retris Tower (the same note).
  @small_plug_units %{
    # Geyser Gully: a common unseen unit in the hollow of each geyser's vent, which the cell draws blowing.
    3411 => [
      %{
        kind: :geyser_jet,
        creature_id: 36_094,
        places: [{{-4.7, 2.1, -6.9}, 0.0}, {{2.3, 3.0, 8.7}, 0.0}, {{9.2, 3.6, 7.2}, 0.0}],
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ],
    # Hedge Maze: the Gnawing Jabbits, each at a stop of its run (`BezgelorWorld.Scripts.Housing.PlugCritters.stops/1`).
    1427 => [
      %{
        kind: :gnawing_jabbit,
        creature_id: 37_058,
        places: [{{-9.8, 0.0, -8.2}, 2.6}, {{6.4, 0.0, 0.0}, -1.2}, {{-2.4, 0.0, 9.0}, 0.4}],
        entity_type: 0,
        display_info: 0,
        spawn: %{
          keep_height: true,
          plain: false,
          respawn_time_ms: 60_000,
          no_loot: true,
          no_experience: true
        }
      }
    ],
    # Zen Pond: four fish at places they were recorded at, a hand under the water (the lily pads lie at -0.6; the pond is
    # some 2 m deep there).
    1796 => [
      %{
        kind: :pond_fish,
        creature_id: 40_249,
        places: [
          {{-4.0, -1.0, 2.0}, 0.0},
          {{-1.0, -1.0, 1.0}, 1.6},
          {{-2.0, -1.0, -3.0}, 3.1},
          {{-4.0, -1.0, -4.0}, -1.6}
        ],
        entity_type: 0,
        display_info: 0,
        spawn: %{keep_height: true}
      }
    ],
    # Retris Tower: a common unseen unit in the middle of the plot; the script knows the plot by it.
    3505 => [
      %{
        kind: :retris_tower,
        creature_id: 17_700,
        offset: {0.0, 0.0, 0.0},
        yaw: 0.0,
        entity_type: 10,
        display_info: @invisible_display,
        spawn: %{keep_height: true}
      }
    ]
  }

  @prop_units @prop_units
              |> Map.merge(@biome_portal_units)
              |> Map.merge(@festival_units)
              |> Map.merge(@lopp_units)
              # (the ways into the plots' expeditions)
              |> Map.merge(BezgelorWorld.Housing.Expeditions.plug_units())
              |> Map.merge(@small_plug_units)
              |> Map.merge(@seat_units, fn _world, units, seats -> units ++ seats end)
              |> Map.merge(@room_units, fn _world, units, room -> room ++ units end)

  @ring_radius 6.0
  @node_count 4
  # Where plot anchors sit around the residence entrance (designed).
  @anchor_radius 14.0
  @anchor_spread :math.pi() * 2 / 9

  @upkeep_decay 1
  @seconds_per_day 86_400

  @type kind :: :mining | :relic | :survivalist | :garden

  # -- harvest plugs --------------------------------------------------------------------

  @doc "`{kind, tier}` of a harvest plug (mining, relic, survivalist, garden), or nil."
  @spec harvest(non_neg_integer() | map()) :: {kind(), 1..5} | nil
  def harvest(%{id: id}), do: harvest(id)
  def harvest(plug_id) when is_integer(plug_id), do: Map.get(@harvest, plug_id)
  def harvest(_), do: nil

  @doc "The harvest plug ids."
  def harvest_plug_ids, do: Map.keys(@harvest)

  @doc """
  The nodes of a harvest plug as spawn definitions around `anchor` (the shape
  of `creature_spawns.json`, flagged `designed` and carrying `housing:
  %{residence_id, plot, plug_id, kind}`): HarvestUnits (entity type 5).
  """
  @spec node_spawns(non_neg_integer(), non_neg_integer(), non_neg_integer(), {number(), number(), number()}) :: [map()]
  def node_spawns(residence_id, plot_index, plug_id, anchor, socket_id \\ 0)

  def node_spawns(residence_id, plot_index, plug_id, {ax, ay, az}, socket_id) do
    case harvest(plug_id) do
      nil ->
        []

      {:garden, tier} ->
        housing = %{residence_id: residence_id, plot: plot_index, plug_id: plug_id, kind: :garden, tier: tier}

        # Each ground has its own slot: a sowing is stored under "plot:slot" (Zone.HousingPlugs).
        for row <- 0..(@garden_rows - 1), col <- 0..(@garden_cols - 1) do
          housing = Map.put(housing, :slot, row * @garden_cols + col)

          %{
            entity_type: 35,
            creature_id: @garden_ground,
            socket_id: socket_id,
            health: @garden_ground_health,
            quest_checklist_idx: 0,
            position: [ax + (col - 1) * @garden_spacing, ay * 1.0, az + (row - 0.5) * @garden_spacing],
            rotation: {0.0, 0.0, 0.0},
            area_id: 0,
            display_info: @garden_ground_display,
            outfit_info: 0,
            faction1: @garden_ground_faction,
            faction2: @garden_ground_faction,
            respawn_time_ms: 0,
            patrol_path_id: nil,
            designed: true,
            housing: housing
          }
        end

      {kind, tier} ->
        count = @node_count

        for i <- 0..(count - 1) do
          {creature_id, display_info} = node(kind, tier, i)
          angle = i * 2 * :math.pi() / count

          %{
            entity_type: 5,
            creature_id: creature_id,
            quest_checklist_idx: 0,
            position: [ax + :math.cos(angle) * @ring_radius, ay * 1.0, az + :math.sin(angle) * @ring_radius],
            rotation: {angle, 0.0, 0.0},
            area_id: 0,
            display_info: display_info,
            outfit_info: 0,
            # No faction of our own: the node has its Creature2 faction ("Mining Node" 876, "Tree Node"
            # 995, "Relic Node" 996), as a captured node does; the client accepts a gathering tool only
            # on a node of its tradeskill's faction.
            respawn_time_ms: 0,
            patrol_path_id: nil,
            designed: true,
            stat_overrides: node_stats(creature_id),
            housing: %{residence_id: residence_id, plot: plot_index, plug_id: plug_id, kind: kind, tier: tier}
          }
        end
    end
  end

  defp node(kind, tier, _i), do: @nodes |> Map.fetch!(kind) |> Map.fetch!(tier)

  # The Health (stat 0) and Level (stat 10) a gathering node is sent with, as every captured node has
  # them: a HarvestUnit without them is sent as a plain entity with no health
  # (`ServerEntityCreate.from_creature/1`), which the client draws dead, lying on the ground, and
  # plays no gathering animation on. The values are the creature's own: a level of its Creature2
  # minLevel..maxLevel and its BaseHealth there, what the zone computes for a node without them.
  defp node_stats(creature_id) do
    level = CreatureProperties.level(creature_id) || 1

    [
      %{stat_id: 0, value: CreatureProperties.max_health(creature_id, level) / 1},
      %{stat_id: 10, value: level / 1}
    ]
  end

  # -- units on the cell's props ------------------------------------------------------

  @doc """
  The units a plug at `facing` (0..3) stands on its cell's props, each `%{kind, creature_id, offset: {dx,
  dy, dz}, yaw, entity_type, display_info}` (or `places: [{offset, yaw}]` instead of `offset` and
  `yaw` for a unit stood at several places; optionally `level: :owner` and `spawn`, what it adds to its spawn
  definition). `[]` when the plug's world at that facing (`worldIdPlug00..03`) holds none.
  """
  @spec prop_units(map() | non_neg_integer() | nil, integer()) :: [map()]
  def prop_units(plug_id, facing) when is_integer(plug_id),
    do: prop_units(Data.plug(plug_id), facing)

  def prop_units(%{} = plug, facing) when facing in 0..3,
    do: Map.get(@prop_units, Map.get(plug, :"worldIdPlug0#{facing}"), [])

  def prop_units(_plug, _facing), do: []

  @doc "The Floor Piano's keys, low C first: `[{semitones over the low C, prop, white?, {x, z} in the cell}]`."
  @spec piano_keys() :: [{0..12, pos_integer(), boolean(), {float(), float()}}]
  def piano_keys, do: @piano_keys

  @doc "The plug worlds that hold a unit on a prop."
  def prop_unit_worlds, do: Map.keys(@prop_units)

  @doc """
  The room under the plot of plug `plug_id` at `facing`: where its door (`inside`) and its way out (`outside`)
  take a player, each `{offset from the plot's centre and ground, yaw}`, and its WorldZone (`zone`), when it has one.
  nil for a plug without a room.
  """
  @spec room(map() | non_neg_integer() | nil, integer()) :: map() | nil
  def room(plug_id, facing) when is_integer(plug_id), do: room(Data.plug(plug_id), facing)

  def room(%{} = plug, facing) when facing in 0..3 do
    with %{} = room <- Map.get(@rooms, Map.get(plug, :"worldIdPlug0#{facing}")),
         do: Map.take(room, [:inside, :outside, :zone])
  end

  def room(_plug, _facing), do: nil

  # How far under and over its floor a room goes: the casino's ceiling is 16 m up.
  @room_under 5.0
  @room_over 25.0

  @doc """
  Is `position` in the room (`room/2`) of a plug that stands at `anchor` (`anchor/3`), on a plot of the
  rectangle `area` (`PlugChallenges.area/1`; nil: anywhere)? The house's own interior is under its plot too,
  but not as far down.
  """
  @spec in_room?(map() | nil, tuple(), map() | nil, {number(), number(), number()}) :: boolean()
  def in_room?(%{inside: {{_, dy, _}, _}}, {_, ground, _}, area, {_, y, _} = position) do
    floor = ground + dy

    y > floor - @room_under and y < floor + @room_over and
      (area == nil or BezgelorWorld.Housing.PlugChallenges.inside?(area, position))
  end

  def in_room?(_room, _anchor, _area, _position), do: false

  @doc """
  The prop units of a plug on plot `plot_index` (`prop_units/2`) as spawn definitions, one for each of
  their places: at `anchor` (the plot's centre and ground, `anchor/3`) plus the place's offset, sent
  as its entity type and drawn with its display, with no AI (`plain`) unless its `spawn` says otherwise,
  carrying `housing: %{residence_id, plot, plug_id, kind}`. `owner_level` is the level of the home's owner,
  nil when there is none (a unit with `level: :owner` then has its Creature2's own). `[]` for a plug
  without one.
  """
  @spec prop_unit_spawns(
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          integer(),
          {number(), number(), number()},
          pos_integer() | nil
        ) :: [map()]
  def prop_unit_spawns(residence_id, plot_index, plug_id, facing, {ax, ay, az}, owner_level \\ nil) do
    for unit <- prop_units(plug_id, facing), {{dx, dy, dz}, yaw} <- places(unit) do
      %{
        entity_type: unit.entity_type,
        creature_id: unit.creature_id,
        quest_checklist_idx: 0,
        position: [ax + dx, ay + dy, az + dz],
        rotation: {yaw, 0.0, 0.0},
        area_id: 0,
        display_info: unit.display_info,
        outfit_info: 0,
        respawn_time_ms: 0,
        patrol_path_id: nil,
        designed: true,
        plain: true,
        housing: %{
          residence_id: residence_id,
          plot: plot_index,
          plug_id: plug_id,
          kind: unit.kind
        }
      }
      |> Map.merge(Map.get(unit, :spawn, %{}))
      |> Map.merge(unit_level(unit, owner_level))
    end
  end

  # `level: :owner`: the owner's level, within the levels the unit's Creature2 has.
  defp unit_level(%{level: :owner, creature_id: id}, level) when is_integer(level) do
    case Store.get_creature_full(id) do
      {:ok, %{minLevel: lo, maxLevel: hi}} when is_integer(lo) and is_integer(hi) and lo > 0 and hi >= lo ->
        %{stat_overrides: [%{stat_id: 10, value: level |> max(lo) |> min(hi) |> Kernel./(1)}]}

      _ ->
        %{}
    end
  end

  defp unit_level(_unit, _owner_level), do: %{}

  # Where a prop unit stands: its one place, or each of its places.
  defp places(%{places: places}), do: places
  defp places(%{offset: offset, yaw: yaw}), do: [{offset, yaw}]

  @doc """
  The anchor (world position) of plot `index` of property `property_id`: the
  centre its harvest ring is drawn around. First `config :bezgelor_world,
  :housing_plot_anchors, %{{property, index} => {x, y, z}}`; then the centre of
  the plot's WorldSocket rectangle (`BezgelorData.Housing.plot_socket/1`: the
  socket of the plot's HousingPlotInfo row, on the ground of the plot); a plot
  without a socket gets a **designed** place on an arc 14 m in front of the
  property's entrance, one every 40 degrees.
  """
  @spec anchor(non_neg_integer(), non_neg_integer(), map() | nil) :: {float(), float(), float()}
  def anchor(property_id, index, entrance \\ nil) do
    case Map.get(Application.get_env(:bezgelor_world, :housing_plot_anchors, %{}), {property_id, index}) do
      {_, _, _} = position -> position
      nil -> socket_anchor(property_id, index) || arc_anchor(property_id, index, entrance)
    end
  end

  # HousingPlantSeed (effect 135) plant id => {sprouting, adolescent, harvestable Creature2, growth minutes}.
  @plants %{
    1 => {28_683, 28_703, 19_814, 80},
    2 => {28_673, 28_693, 20_128, 25},
    3 => {28_679, 28_699, 5_096, 30},
    4 => {28_674, 28_694, 25_897, 30},
    5 => {28_678, 28_698, 25_898, 35},
    6 => {28_677, 28_697, 25_899, 60},
    7 => {28_676, 28_696, 25_901, 25},
    8 => {28_675, 28_695, 25_900, 20},
    9 => {28_680, 28_700, 27_930, 35},
    10 => {28_681, 28_701, 27_953, 60},
    11 => {28_682, 28_702, 27_961, 40},
    12 => {28_684, 28_704, 27_967, 40},
    13 => {28_686, 28_706, 27_975, 90},
    14 => {28_685, 28_705, 28_013, 65},
    15 => {28_688, 28_708, 28_015, 80},
    16 => {28_687, 28_707, 28_019, 60},
    17 => {28_690, 28_710, 28_022, 120},
    18 => {28_689, 28_709, 28_027, 90},
    19 => {28_691, 28_711, 28_031, 55},
    20 => {28_692, 28_712, 28_034, 105}
  }

  @doc "`{[sprouting, adolescent, harvestable], growth ms}` of a seed's plant id, or nil."
  @spec plant(non_neg_integer()) :: {[pos_integer()], pos_integer()} | nil
  def plant(id) do
    with {sprout, young, ripe, minutes} <- Map.get(@plants, id), do: {[sprout, young, ripe], minutes * 60_000}
  end

  @doc "The stage (0 sprouting, 1 adolescent, 2 harvestable) of a plant `elapsed` ms after sowing, and ms to the next."
  @spec stage(pos_integer(), non_neg_integer()) :: {0..2, non_neg_integer()}
  def stage(total, elapsed) when elapsed >= total, do: {2, 0}
  def stage(total, elapsed) when elapsed * 2 >= total, do: {1, total - elapsed}
  def stage(total, elapsed), do: {0, div(total + 1, 2) - elapsed}

  @doc "The plant at `stage` standing on a garden ground unit (its spawn): only the harvestable one (2) can be gathered, then it is gone."
  @spec grown_spawn(map(), pos_integer(), 0..2) :: map()
  def grown_spawn(ground, creature, stage \\ 2) do
    %{
      ground
      | entity_type: if(stage == 2, do: 5, else: 0),
        creature_id: creature,
        display_info: 0,
        housing: Map.merge(ground.housing, %{kind: if(stage == 2, do: :plant, else: :growing), ground: ground})
    }
    # Not the ground's faction: the plant has its Creature2 faction ("Farming Node" 994 when grown).
    |> Map.drop([:socket_id, :health, :faction1, :faction2])
    |> then(&if(stage == 2, do: Map.put(&1, :stat_overrides, node_stats(creature)), else: &1))
  end

  @doc "WorldSocket id of plot `index` of property `property_id`, or 0."
  @spec plot_socket_id(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def plot_socket_id(property_id, index) do
    case Enum.find(Data.plots_for_property(property_id), &(&1.housingPropertyPlotIndex == index)) do
      %{worldSocketId: id} -> id
      _ -> 0
    end
  end

  defp socket_anchor(property_id, index) do
    with %{worldSocketId: socket_id} <-
           Enum.find(Data.plots_for_property(property_id), &(&1.housingPropertyPlotIndex == index)),
         %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y} <- Data.plot_socket(socket_id) do
      {(x0 + x1) / 2, y, (z0 + z1) / 2}
    else
      _ -> nil
    end
  end

  defp arc_anchor(property_id, index, entrance) do
    %{position: {x, y, z}, rotation: {yaw, _, _}} =
      entrance || Data.entrance(property_id) || %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

    angle = yaw + (index - 3) * @anchor_spread
    {x + :math.sin(angle) * @anchor_radius, y, z + :math.cos(angle) * @anchor_radius}
  end

  # -- prices ---------------------------------------------------------------------------

  @typedoc """
  One cost slot: `%{slot, contribution_id, kind (:money | :item | :renown |
  :war_coins), requirement, items: [{item_id, points}] (by tier)}`.
  """
  @type slot :: %{slot: 0..4, contribution_id: pos_integer(), kind: atom(), requirement: non_neg_integer(), items: [{non_neg_integer(), non_neg_integer()}]}

  @doc "The cost slots of a plug (its placement cost)."
  @spec cost(map()) :: [slot()]
  def cost(plug), do: slots(plug, :housingContributionInfoId0)

  @doc "The cost slots of a plug's repair (its upkeep cost)."
  @spec upkeep_cost(map()) :: [slot()]
  def upkeep_cost(plug), do: slots(plug, :housingContributionInfoIdUpkeepCost0)

  defp slots(plug, prefix) do
    for i <- 0..4,
        id = Map.get(plug, :"#{prefix}#{i}", 0),
        is_integer(id) and id > 0,
        %{} = info <- [Data.contribution(id)] do
      %{
        slot: i,
        contribution_id: id,
        kind: kind(info.housingContributionTypeId),
        requirement: info.contributionPointRequirement,
        items:
          for(
            t <- 0..4,
            item = Map.get(info, :"item2IdTier0#{t}", 0),
            item > 0,
            do: {item, Map.get(info, :"contributionPointValueTier0#{t}", 0)}
          )
      }
    end
  end

  defp kind(1), do: :money
  defp kind(2), do: :item
  defp kind(3), do: :renown
  defp kind(4), do: :war_coins
  defp kind(_), do: :unknown

  @doc """
  What paying `slots` takes, from the client's `contributions` (five lists of
  five tier counts, slot by slot): `{:ok, %{money: %{currency_type => amount},
  items: %{item_id => count}}}`, or `{:error, :war_coins | :short}` when a
  slot can't be paid (an item slot's counts worth fewer points than required,
  or counting an item the slot doesn't accept).

  An item slot the client sent no counts for is paid with the slot's first
  tier (designed, for GM and scripted placement): enough of that item to
  reach the requirement.
  """
  @spec charges([slot()], [[non_neg_integer()]] | nil) :: {:ok, %{money: map(), items: map()}} | {:error, :war_coins | :short}
  def charges(slots, contributions) do
    Enum.reduce_while(slots, {:ok, %{money: %{}, items: %{}}}, fn slot, {:ok, acc} ->
      case charge(slot, tier_counts(contributions, slot.slot)) do
        {:ok, {:money, currency, amount}} ->
          {:cont, {:ok, update_in(acc.money, &Map.update(&1, currency, amount, fn a -> a + amount end))}}

        {:ok, {:items, items}} ->
          {:cont, {:ok, update_in(acc.items, fn m -> Enum.reduce(items, m, fn {i, n}, m -> Map.update(m, i, n, &(&1 + n)) end) end)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end

  defp tier_counts(contributions, slot) when is_list(contributions), do: contributions |> Enum.at(slot, []) |> List.wrap()
  defp tier_counts(_, _), do: []

  # Credits are CurrencyType 1, renown 2 (BezgelorDb.Inventory.currency_field/1).
  defp charge(%{kind: :money, requirement: amount}, _counts), do: {:ok, {:money, 1, amount}}
  defp charge(%{kind: :renown, requirement: amount}, _counts), do: {:ok, {:money, 2, amount}}
  defp charge(%{kind: :war_coins}, _counts), do: {:error, :war_coins}
  defp charge(%{kind: :unknown}, _counts), do: {:ok, {:items, []}}

  defp charge(%{kind: :item, requirement: need, items: items}, counts) do
    given = for {{item, points}, n} <- Enum.zip(items, Enum.map(counts, &max(&1, 0))), n > 0, do: {item, points, n}

    cond do
      Enum.any?(Enum.drop(counts, length(items)), &(&1 > 0)) ->
        {:error, :short}

      given == [] ->
        case items do
          [{item, points} | _] when points > 0 -> {:ok, {:items, [{item, div(need + points - 1, points)}]}}
          _ -> {:ok, {:items, []}}
        end

      Enum.sum(for {_, points, n} <- given, do: points * n) >= need ->
        {:ok, {:items, for({item, _, n} <- given, do: {item, n})}}

      true ->
        {:error, :short}
    end
  end

  @doc "The money of a plug's placement as `[{currency_type, amount}]` (items aside): what the vendor lists."
  @spec money(map()) :: [{pos_integer(), non_neg_integer()}]
  def money(plug) do
    for %{kind: kind, requirement: amount} <- cost(plug), kind in [:money, :renown], do: {if(kind == :money, do: 1, else: 2), amount}
  end

  @doc "The credits a plug costs, as the vendor list's single cost value (u32, capped)."
  @spec list_price(map()) :: non_neg_integer()
  def list_price(plug) do
    credits = for({1, amount} <- money(plug), do: amount) |> Enum.sum()
    min(credits, 0xFFFF_FFFF)
  end

  # -- upkeep ---------------------------------------------------------------------------

  @doc """
  The upkeep of a plug as `%{seconds: n}` when it decays (HousingUpkeepType 1,
  `upkeepTime` days), else nil. `config :bezgelor_world, :housing_upkeep_seconds`
  overrides the period (tests, a faster server).
  """
  @spec upkeep(map()) :: %{seconds: pos_integer()} | nil
  def upkeep(%{housingUpkeepTypeEnum: @upkeep_decay, upkeepTime: days}) when is_number(days) and days > 0 do
    seconds = Application.get_env(:bezgelor_world, :housing_upkeep_seconds) || trunc(days * @seconds_per_day)
    %{seconds: seconds}
  end

  def upkeep(_), do: nil

  @doc "Is the plug internal (HousingPlugItem flag 0x2: upgrades and defaults)?"
  def internal?(%{flags: flags}), do: (flags &&& 0x2) != 0
  def internal?(_), do: false

  # -- neighbour splits -----------------------------------------------------------------

  @doc """
  The owner's share (percent) of a neighbour's harvest for a residence's
  split setting (`HousingRemodel` dropdowns): 0 -> 100 (the owner keeps
  everything), 1 -> 75, 2 -> 50, 3 -> 25, 4 -> 0; garden only: 5 -> owner
  only (`:forbidden`, neighbours may not harvest).
  """
  @spec owner_share(:harvest | :garden, non_neg_integer()) :: 0..100 | :forbidden
  def owner_share(:garden, 5), do: :forbidden
  def owner_share(_, value) when value in 0..4, do: Enum.at([100, 75, 50, 25, 0], value)
  def owner_share(_, _), do: 100

  @doc """
  Split `drops` (`%{item_id, count, ...}`) between the owner and the harvester:
  `{for_harvester, for_owner}` where the owner's part is `[{item_id, count}]`.
  The owner gets the share rounded down per item (designed), so a neighbour
  never ends up with less than its share.
  """
  @spec split([map()], 0..100) :: {[map()], [{non_neg_integer(), pos_integer()}]}
  def split(drops, 0), do: {drops, []}

  def split(drops, percent) do
    {mine, owner} =
      Enum.reduce(drops, {[], []}, fn
        %{kind: :item, item_id: item, count: count} = drop, {mine, owner} ->
          to_owner = div(count * percent, 100)

          mine = if count - to_owner > 0, do: [%{drop | count: count - to_owner} | mine], else: mine
          owner = if to_owner > 0, do: [{item, to_owner} | owner], else: owner
          {mine, owner}

        drop, {mine, owner} ->
          {[drop | mine], owner}
      end)

    {Enum.reverse(mine), owner |> Enum.reverse() |> merge()}
  end

  defp merge(items) do
    items
    |> Enum.reduce(%{}, fn {i, n}, acc -> Map.update(acc, i, n, &(&1 + n)) end)
    |> Enum.sort()
  end
end
