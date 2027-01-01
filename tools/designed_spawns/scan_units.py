"""Scan targets of Scientist missions the world capture lacks, where the Jabbithole archive saw them (generate.py).

Some are shown to Scientists only (Creature2 prerequisiteIdVisibility 2966, 19584, 23245). Each group is (creature, how
the archive is cited, provenance, places); a place is
(position, facing, prop, checklist index, area id). With a prop the unit is that prop of the client's map, in or beside the square
metre of the sighting: the place, the facing and the id (ActivePropId) are the prop's. Without one, x and z are the marker of the
client or a point in the archive's square metre and y the client's own floor, and the facing is not known (0); where
that is inside a rock or a prop, the unit takes the nearest free spot (tools/placement_check), at most 2 m away. The valves
of 1693 sit above the floor, on the sides of their pipes, and have a facing.
"""

SCAN_UNITS = {
    # "ARCHAEOLOGY: Eldan Enigma" (Levian Bay; GitHub #3807) counts six Eldan Signal Relays; the capture has two, both on
    # relays of the client's map (prp_playerpaths_scientist_commstation_000). The archive saw twelve more: eight on other
    # relays of the map, and four in Security Hub Sigma, in pairs to the left and right of its axis, on a bare floor.
    1365: (1387, [
        (26756, 'Datacube creature 4142', 'reference', [  # Security Hub Sigma
            ((-1645.097, -1060.464, -5880.327), -0.816, 4011500607252, None, 1310),
            ((-1566.163, -1060.464, -5956.192), 2.4274, 4032975443732, None, 1310),
            ((-1841.500, -1045.190, -5836.500), 0.0, None, None, 1310),
            ((-1693.500, -1045.190, -5837.500), 0.0, None, None, 1310),
            ((-1809.500, -1053.490, -6068.500), 0.0, None, None, 1310),
            ((-1723.500, -1053.490, -6068.500), 0.0, None, None, 1310),
        ]),
        (26756, 'Datacube creature 9915', 'reference', [  # Theta
            ((-1833.365, -954.818, -6270.076), -2.7748, 18159122880277, None, 1346),
            ((-1859.905, -953.763, -6182.466), -2.7748, 18189187651349, None, 1346),
            ((-1921.953, -967.339, -6287.692), -2.4216, 18193482618645, None, 1346),
        ]),
        (26756, 'Datacube creatures 4152 and 23782', 'reference', [  # the Elder Vault
            ((-2759.146, -1324.567, -5920.069), -1.4959, 3783867314128, None, 1306),
            ((-2756.755, -1324.567, -5988.350), -1.4959, 4054450253776, None, 1306),
            ((-2667.145, -1324.567, -5987.408), 1.6362, 4067335155664, None, 1306),
        ]),
    ]),
    # "ARCHAEOLOGY: Forgotten Filtration" (Ellevar): the Rusty Valves; the capture has the frame. The archive's square
    # metres lie on the sides of three pipes, and a recording (youtube.com/watch?v=gfuqSdXShMw, 2014) shows the valves
    # there, 0:48 to 2:00, with the frame at 2:28 as the fourth and last target of the finished mission.
    1693: (22, [
        (31370, 'Datacube creature 12008', 'reference', [
            ((-2836.460, -889.000, -3266.260), -2.8368, None, None, 77),
            ((-2684.580, -895.400, -3252.420), 2.4016, None, None, 77),
            ((-2697.530, -858.300, -3127.600), -2.9569, None, None, 77),
        ]),
    ]),
    # "ANALYSIS: Ikthian Technology" (Ellevar): eight scans, three captured. The archive's place (-542, -3519) is left out: it
    # has a cave floor and a walkway above it, and the archive's copy has no height.
    1738: (22, [
        (33895, 'Datacube creatures 11874 and 29327', 'reference', [
            ((-595.500, -643.367, -3425.500), 0.0, None, None, 37),
            ((-660.500, -640.378, -3449.500), 0.0, None, None, 37),
            ((-648.500, -641.213, -3391.500), 0.0, None, None, 37),
            ((-743.500, -640.300, -3390.500), 0.0, None, None, 37),
            ((-751.500, -640.779, -3428.500), 0.0, None, None, 37),
            ((-742.500, -639.404, -3506.500), 0.0, None, None, 37),
            ((-619.500, -659.329, -3579.500), 0.0, None, None, 37),
            ((-723.500, -659.346, -3615.500), 0.0, None, None, 37),
            ((-708.500, -660.173, -3576.500), 0.0, None, None, 37),
            ((-708.500, -640.564, -3477.500), 0.0, None, None, 37),
            ((-601.500, -641.462, -3502.500), 0.0, None, None, 37),
            ((-600.500, -658.391, -3636.500), 0.0, None, None, 37),
        ]),
    ]),
    # "ANALYSIS: Eldan Communications" (Celestion): the second station, on the mission's own location WorldLocation2 25959.
    1854: (51, [
        (33654, 'Datacube creatures 5110 and 29236', 'reference', [
            ((2633.334, -1495.078, -1261.931), 0.0, None, 1, 301),
        ]),
    ]),
    # "ARCHAEOLOGY: Eldan Circuitry" (Ellevar): the fourth generator, on the map's own (prop 6259271; the captured three are bound
    # to 6259270, 6259272 and 6259273). The archive saw an Energy Switch (31382, which is not placed) at this place, and
    # has no generator.
    2007: (22, [
        (47674, 'Datacube creature 11884', 'derived', [
            ((-1367.373, -765.868, -3499.737), -2.9363, 6259271, None, 82),
        ]),
    ]),
    # "SPECIMEN SURVEY: Malgrave Anthropology": the statue and the megadroid ("the Ancient Annihilator").
    2085: (1061, [
        (37056, 'Datacube creature 15009', 'reference', [
            ((2057.500, -675.970, 3284.500), 0.0, None, None, 1936),
        ]),
        (37057, 'Datacube creature 13933', 'reference', [
            ((2996.500, -842.625, 3679.500), 0.0, None, None, 1946),
        ]),
    ]),
    # "SPECIMEN SURVEY: Torine Culture" (Wilderrun). Left out: the shrine at (1160, -2768), in a rock with the ground below it
    # and a surface above.
    2341: (22, [
        (39794, 'Datacube creature 10132', 'reference', [
            ((1888.500, -765.719, -4422.500), 0.0, None, None, 2074),
        ]),
        (39796, 'Datacube creature 12670', 'reference', [
            ((1563.507, -773.202, -2572.754), -0.4104, 1127297, None, 1408),
            ((1089.364, -631.393, -4433.304), -3.1416, 2226680, None, 2075),
            ((1606.611, -759.096, -4148.889), -1.1256, 2239570, None, 2074),
        ]),
        (39797, 'Datacube creature 10147', 'reference', [
            ((2099.500, -739.531, -4597.500), 0.0, None, None, 2073),
        ]),
        (50188, 'Datacube creature 12987', 'reference', [
            ((1670.972, -780.849, -2458.648), 2.3718, 2714781, None, 1441),
            ((1660.095, -780.700, -2447.940), -0.7698, 2714780, None, 1441),
            ((1273.629, -787.394, -2721.469), -0.6741, 2714453, None, 1402),
            ((1861.377, -781.133, -2444.066), 2.1517, 2714908, None, 1441),
            ((2188.939, -724.960, -3206.622), -1.9639, 2714883, None, 1443),
            ((647.161, -551.982, -3749.728), -0.0847, 2798117, None, 2818),
            ((1686.157, -756.878, -4326.389), -0.6404, 2234664, None, 2074),
            ((2432.586, -734.254, -3443.499), 1.6371, 2714952, None, 1444),
            ((2414.591, -734.254, -3444.681), -1.5046, 2714944, None, 1444),
            ((2224.316, -724.960, -3168.633), 0.5478, 2714886, None, 1443),
            ((1848.423, -780.984, -2435.991), -0.9899, 2714900, None, 1441),
            ((1282.633, -788.422, -2751.126), -2.7605, 2714452, None, 1494),
            ((1694.951, -756.870, -4339.006), 2.5012, 2234665, None, 2074),
        ]),
        (50189, 'Datacube creature 10259', 'reference', [
            ((1725.235, -756.618, -4207.268), 2.3137, 2273473, None, 2074),
            ((1004.816, -579.247, -3946.487), -0.7368, 2273451, None, 2075),
            ((1077.802, -577.907, -4017.937), 2.2804, 2273466, None, 2075),
            ((1941.513, -784.182, -2421.361), 2.4736, 2714921, None, 1441),
            ((1958.831, -760.385, -4197.119), 0.8268, 2273490, None, 2074),
            ((1069.394, -580.051, -3952.830), 0.7807, 2273469, None, 2075),
            ((1734.767, -756.369, -4214.979), -0.84, 2273476, None, 2074),
            ((809.511, -587.327, -4023.061), -0.6465, 2273447, None, 2075),
            ((779.500, -588.281, -4210.500), 0.0, None, None, 2075),
        ]),
    ]),
    # "SPECIMEN SURVEY: Spider Sampling" (Ellevar): the cocoons hanging in the Queen's Lair, each on one of the map.
    3071: (22, [
        (47898, 'Datacube creatures 6089 and 29539', 'reference', [
            ((-2450.121, -669.610, -2501.675), -2.6827, 1967096296842, None, 37),
            ((-2496.796, -680.221, -2552.223), -2.6827, 1670743553418, None, 37),
            ((-2494.737, -671.635, -2549.275), -2.6827, 1666448586122, None, 37),
            ((-2481.175, -675.286, -2487.862), -2.6827, 1546189501834, None, 37),
            ((-2420.747, -671.647, -2474.212), -2.6827, 2838974657930, None, 37),
            ((-2447.873, -674.386, -2467.908), -2.6827, 2911989101962, None, 37),
            ((-2476.955, -665.458, -2554.549), -2.6827, 2400887993738, None, 1773),
            ((-2484.619, -673.626, -2544.135), -2.6827, 1679333488010, None, 37),
            ((-2450.352, -672.335, -2527.508), -2.6827, 1971391264138, None, 37),
            ((-2384.456, -675.388, -2517.187), -2.6827, 2534031979914, None, 37),
            ((-2392.718, -670.245, -2507.342), -2.6827, 2529737012618, None, 37),
            ((-2464.748, -674.358, -2521.792), -2.6827, 1962801329546, None, 37),
            ((-2528.980, -660.642, -2520.007), 1.5695, 974958851466, None, 37),
            ((-2383.451, -665.190, -2489.899), -2.6827, 2538326947210, None, 37),
            ((-2507.006, -660.098, -2509.403), -2.6827, 1129577674122, None, 37),
            ((-2530.535, -662.920, -2515.380), -2.6827, 970663884170, None, 37),
            ((-2479.931, -672.921, -2575.217), -2.6827, 472447677834, None, 1773),
        ]),
    ]),
    # "DIAGNOSTICS: Power Outage" (Galeras, Exile): the eight entries of QuestDirection 876, each a wire the archive saw. The
    # index is the entry's number: the client takes a marker away by its bit.
    3156: (51, [
        (53027, 'Datacube creatures 5641 and 28991', 'reference', [
            ((4671.820, -783.670, -2740.700), 0.0, None, 0, 1002),
            ((4688.820, -766.340, -2765.190), 0.0, None, 1, 1020),
            ((4706.310, -755.390, -2812.410), 0.0, None, 2, 1020),
            ((4711.630, -753.010, -2830.820), 0.0, None, 3, 1020),
            ((4715.100, -750.680, -2845.290), 0.0, None, 4, 1020),
            ((4683.180, -739.290, -2828.700), 0.0, None, 5, 1020),
            ((4688.000, -746.850, -2815.370), 0.0, None, 6, 1020),
            ((4646.150, -793.510, -2688.370), 0.0, None, 7, 1002),
        ]),
    ]),
    # "CHEMISTRY: Exanite Extraction" (the Ethereal Caverns, Exile): twelve scans. The archive has thirty places in each of the
    # two caverns, which are copies of each other: fifteen are the same in both, fifteen differ a little. The client has three
    # creatures of the name: the unit to scan (53417, an invisible box), the visual (53406, an effect in the ground) and a
    # "Sanctuary Scan" (56226), which is not placed. Datacube creature 20462, of both missions, has a place within 1.5 m of
    # each unit placed as 53417 and of five of the thirty placed as 53406. The first fifteen
    # lie in or beside the crystal walls, the others on open ground: the first are taken for the scan units, a guess.
    3178: (1061, [
        (53417, 'Datacube creatures 20462 and 27669', 'guess', [
            ((1203.500, -1293.835, -4845.500), 0.0, None, None, 2869),
            ((1293.500, -1308.720, -4809.500), 0.0, None, None, 2869),
            ((1197.500, -1308.920, -4829.000), 0.0, None, None, 2869),
            ((1364.500, -1292.719, -4838.500), 0.0, None, None, 2869),
            ((1344.500, -1298.027, -4811.500), 0.0, None, None, 2869),
            ((1206.500, -1311.660, -4807.000), 0.0, None, None, 2869),
            ((1311.500, -1301.498, -4833.500), 0.0, None, None, 2869),
            ((1198.500, -1301.761, -4792.500), 0.0, None, None, 2869),
            ((1334.000, -1300.760, -4813.500), 0.0, None, None, 2869),
            ((1251.500, -1309.780, -4830.000), 0.0, None, None, 2869),
            ((1349.000, -1281.990, -4878.500), 0.0, None, None, 2869),
            ((1253.500, -1304.520, -4789.500), 0.0, None, None, 2869),
            ((1366.500, -1279.421, -4911.500), 0.0, None, None, 2869),
            ((1353.500, -1269.859, -4933.500), 0.0, None, None, 2869),
            ((1345.500, -1277.405, -4927.500), 0.0, None, None, 2869),
        ]),
        (53406, 'Datacube creature 27669', 'guess', [
            ((1193.500, -1302.656, -4786.500), 0.0, None, None, 2869),
            ((1252.500, -1309.043, -4795.500), 0.0, None, None, 2869),
            ((1251.500, -1310.529, -4826.500), 0.0, None, None, 2869),
            ((1299.500, -1308.633, -4809.500), 0.0, None, None, 2869),
            ((1197.500, -1316.081, -4817.500), 0.0, None, None, 2869),
            ((1203.500, -1293.739, -4848.500), 0.0, None, None, 2869),
            ((1346.500, -1277.931, -4920.500), 0.0, None, None, 2869),
            ((1331.500, -1300.961, -4816.500), 0.0, None, None, 2869),
            ((1216.500, -1314.001, -4808.500), 0.0, None, None, 2869),
            ((1314.500, -1304.679, -4825.500), 0.0, None, None, 2869),
            ((1362.500, -1293.725, -4837.500), 0.0, None, None, 2869),
            ((1344.500, -1298.045, -4812.500), 0.0, None, None, 2869),
            ((1361.500, -1283.535, -4883.500), 0.0, None, None, 2869),
            ((1365.500, -1279.576, -4911.500), 0.0, None, None, 2869),
            ((1376.500, -1275.833, -4917.500), 0.0, None, None, 2869),
        ]),
    ]),
    # "ANALYSIS: Hoogle Stones" (Thayd, Exile): five scans. Every sighting is the square metre of one Hoogle statue of the
    # client's map; the creature is "Large_GrayDark" or "Mid_GrayDark" as the statue's model is. The Transmorphing Speed Hoogle
    # Totem (52408) of the capture is no stone of the mission: the archive lists it apart.
    3184: (51, [
        (54358, 'Datacube creature 6363', 'reference', [
            ((3524.877, -834.302, -1948.443), 1.4884, 3642154, None, 2545),
            ((3550.560, -836.317, -1981.498), 0.7726, 3641971, None, 2545),
            ((3572.462, -834.579, -2022.828), 2.7258, 2937589, None, 2545),
            ((3464.240, -828.481, -1790.387), -0.9015, 2850432, None, 2545),
            ((3762.589, -844.757, -2040.909), -3.0129, 3646292, None, 122),
            ((3541.701, -843.104, -1861.895), 2.6557, 3704606, None, 2545),
            ((3474.448, -850.582, -1834.619), -1.9656, 2850435, None, 2545),
            ((3736.853, -843.325, -1928.335), -0.5204, 3646315, None, 2545),
        ]),
        (54359, 'Datacube creature 6363', 'reference', [
            ((3508.252, -842.555, -1950.332), 1.7076, 3642650, None, 2545),
            ((3675.082, -839.401, -2001.657), -2.911, 3646284, None, 2545),
            ((3612.993, -840.850, -1840.220), -3.1285, 3704517, None, 2545),
            ((3528.331, -831.640, -1933.031), 0.9733, 3642648, None, 2545),
            ((3508.667, -853.805, -1777.314), -0.9879, 3704524, None, 2545),
            ((3606.188, -846.135, -1778.624), 0.4905, 2966660, None, 2545),
            ((3468.448, -847.424, -1893.655), -1.3808, 2937570, None, 2545),
            ((3639.447, -844.678, -2004.741), -2.1296, 2935162, None, 2545),
            ((3636.327, -844.437, -1781.795), -0.3155, 3641986, None, 2545),
            ((3481.833, -848.034, -1886.778), -0.2545, 2937571, None, 2545),
        ]),
    ]),
    # "ANALYSIS: The X-Periment" (the Fist of Azrion, Dominion): the five entries of QuestDirection 2169, by number. The Medic
    # Scanner and the Cryo Pod are the map's own monitors beside their markers. The door controls stand where the archive
    # saw them, 5 m from their marker, on the edge of the gallery: the marker is 7 m over its floor, as the middle of the
    # machine is.
    3218: (1061, [
        (54491, 'Datacube creature 16256', 'reference', [
            ((1498.998, -1426.327, -4264.779), 0.0, None, 0, 2081),
        ]),
        (54492, 'Datacube creature 13145', 'reference', [
            ((1538.050, -1426.840, -4148.300), 0.0, None, 1, 2081),
        ]),
        (54494, 'Datacube creature 13143', 'reference', [
            ((1418.775, -1532.427, -4040.189), 0.4519, 24803438450313, 2, 2081),
        ]),
        (54495, 'Datacube creature 14018', 'reference', [
            ((1198.730, -1425.140, -4335.870), 0.0, None, 3, 2449),
        ]),
        (54497, 'Datacube creature 17419', 'reference', [
            ((1189.733, -1423.489, -4216.258), -2.5229, 31555127039625, 4, 2448),
        ]),
    ]),
    # "ANALYSIS: Big Baby" (the Widowmaker, Exile): the same five in the copy of the ship 500 m east (QuestDirection 2170).
    3225: (1061, [
        (54491, 'Datacube creature 16256', 'reference', [
            ((1997.642, -1426.442, -4266.248), 0.0, None, 0, 2309),
        ]),
        (54492, 'Datacube creature 13145', 'reference', [
            ((2038.050, -1426.860, -4148.300), 0.0, None, 1, 2309),
        ]),
        (54494, 'Datacube creature 13143', 'reference', [
            ((1918.745, -1532.427, -4040.314), 0.4519, 24803438533090, 2, 2309),
        ]),
        (54495, 'Datacube creature 14018', 'reference', [
            ((1698.730, -1425.140, -4336.370), 0.0, None, 3, 2514),
        ]),
        (54497, 'Datacube creature 17419', 'reference', [
            ((1689.704, -1423.489, -4216.383), -2.5229, 31555127122402, 4, 2513),
        ]),
    ]),
    # The same in the Empyreal Caverns (Dominion).
    3227: (1061, [
        (53417, 'Datacube creatures 20462 and 27711', 'guess', [
            ((1198.500, -1301.410, -5471.000), 0.0, None, None, 2874),
            ((1364.500, -1292.945, -5516.500), 0.0, None, None, 2874),
            ((1349.000, -1281.890, -5557.500), 0.0, None, None, 2874),
            ((1366.500, -1279.438, -5589.500), 0.0, None, None, 2874),
            ((1334.000, -1300.780, -5492.500), 0.0, None, None, 2874),
            ((1207.000, -1311.660, -5485.500), 0.0, None, None, 2874),
            ((1344.500, -1298.040, -5490.000), 0.0, None, None, 2874),
            ((1251.500, -1309.761, -5508.500), 0.0, None, None, 2874),
            ((1253.000, -1304.580, -5469.000), 0.0, None, None, 2874),
            ((1293.500, -1308.938, -5488.500), 0.0, None, None, 2874),
            ((1197.500, -1308.920, -5507.500), 0.0, None, None, 2874),
            ((1203.500, -1293.840, -5523.500), 0.0, None, None, 2874),
            ((1345.500, -1277.318, -5606.500), 0.0, None, None, 2874),
            ((1353.500, -1270.474, -5612.500), 0.0, None, None, 2874),
            ((1311.500, -1303.420, -5511.500), 0.0, None, None, 2874),
        ]),
        (53406, 'Datacube creature 27711', 'guess', [
            ((1362.500, -1296.301, -5509.500), 0.0, None, None, 2874),
            ((1192.500, -1302.597, -5466.500), 0.0, None, None, 2874),
            ((1215.500, -1313.661, -5486.500), 0.0, None, None, 2874),
            ((1332.500, -1300.909, -5494.500), 0.0, None, None, 2874),
            ((1344.500, -1298.176, -5491.500), 0.0, None, None, 2874),
            ((1358.500, -1284.002, -5559.500), 0.0, None, None, 2874),
            ((1201.500, -1293.796, -5526.500), 0.0, None, None, 2874),
            ((1314.500, -1304.342, -5506.500), 0.0, None, None, 2874),
            ((1197.500, -1316.031, -5496.500), 0.0, None, None, 2874),
            ((1300.500, -1308.516, -5488.500), 0.0, None, None, 2874),
            ((1251.500, -1310.488, -5505.500), 0.0, None, None, 2874),
            ((1252.500, -1307.654, -5471.500), 0.0, None, None, 2874),
            ((1346.500, -1277.493, -5606.500), 0.0, None, None, 2874),
            ((1363.500, -1279.574, -5592.500), 0.0, None, None, 2874),
            ((1348.500, -1278.284, -5598.500), 0.0, None, None, 2874),
        ]),
    ]),
}

# An Exanite Eruption to scan (53417) is an invisible box, its visual (53406) an effect in the ground: either may stand
# within a metre of another unit, as seven do of the exanite-crusted flowers (52571) of the capture.
UNBODIED_SCAN_UNITS = (53406, 53417)
