"""Where Rage Logic's creatures stood: spots picked from the Jabbithole sightings of the normal mission.

The Jabbithole archive (its 2014-2017 data, sightings not marked veteran) keeps every place where a player's addon saw a
creature, in whole metres with the height. A creature that walks was seen all along its way, so a sighting is not a spawn point:
the sightings of a creature on one level of the map are gathered into clusters of 8 m, the densest first, a cluster seen only once
is dropped (Enforcers of the factory and Infectors of the corridor: seen fewer than three times; Enforcers of the corridor: fewer
than four), and each spot below is a sighting near the middle of its cluster, at least 2.5 m from every other spot. How many
units a cluster holds is a guess: one, or for the packs (Swarmers, the tunnel's pack, the Infectors) up to two, three or four by how often
the place was seen. The ten Freebots the most seen. The tunnel's, the mine's and the factory's lists hold fewer
units than spots, those farthest from each other: with a unit on every one (92) a tester found far too many enemies there. Their numbers
follow a retail video of the normal mission, https://www.youtube.com/watch?v=FTnnJb4gIVo&t=375s: its tracker counts 15 Ragebots from
the tunnel's mouth to the end of the bridge (6:15 to 8:12), and about 26 are in view in the factory after that (8:23 to 10:33).

The height is the sighting's where that is on the ground. Twenty sightings hang 1 to 5.5 m over it (GitHub #3997): those have a height with
decimals, the first floor straight below the sighting in the client's collision (terrain, walkway or rock, tools/placement_check); x and z
are the sighting's. Two of them have a second floor further down. The Defender at (-107, -172) stands on the walkway, 1.7 m under its
sighting, not on the ground 4.2 m under the walkway; the Scrapper at (72, 167) on the rock, 1.1 m under its sighting as the other four of
the factory and the tunnel are, not on the factory's floor 2 m under the rock's top.
"""
EXTERMINATORS = [
    (-224, -709, -16), (-221, -709, -110), (-167, -697, 62), (-166, -708, -61), (-130, -707, -125),
    (-127, -696, 67), (-96, -718.62, -52), (-81, -701, -169), (-42, -692, 128), (-28, -725, -34),
    (-11, -710, 10), (-6, -705, 26), (4, -694, 41), (19, -694, 52), (30, -695, 61),
    (49, -706, -111), (61, -718, -66), (101, -693, 103), (103, -689, 127), (133, -696.44, -91),
    (138, -698, 59), (289, -748, -66), (308, -747, -62), (325, -744, -36),
]
DEFENDERS = [
    (-168, -710.38, -149), (-167, -708.31, -53), (-148, -699, 36), (-139, -693, 108), (-107, -699.69, -172),
    (-84, -674, 56), (-83, -708, -101), (-64, -720, -5), (-44, -704.5, -146), (-20, -715.38, -1),
    (-11, -707.44, -70), (2, -690.38, 137), (23, -695, 72), (28, -706, -90), (103, -702.69, -93),
    (118, -700, -81), (134, -688, 87), (159, -703.75, 39), (315, -747, -95), (329, -744.88, -41),
]
FREEBOTS = [
    (-151, -707, -61), (-126, -694, 118), (-31, -725, -34), (-7, -706, -88), (21, -706, -92),
    (71, -715, -28), (77, -684, 36), (80, -693, 88), (87, -691, 110), (163, -723, -31),
]
SWARMERS = [
    (-257, -709, -93), (-254, -709, -94), (-197, -712, -18), (-195, -712, -16), (-193, -713, -26),
    (-189, -707, 25), (-186, -709, 15), (-184, -709, 18), (-179, -714, -24), (-178, -703, 40),
    (-177, -704.56, 38), (-173, -709, -77), (-171, -709, -79), (-167, -709, -68), (-145, -696, 84),
    (-143, -694, 97), (-137, -707, -149), (-134, -706, -156), (-131, -706, -151), (-127, -706, -152),
    (-119, -720, -18), (-115, -720, -22), (-107, -691, 113), (-101, -725, -21), (-100, -688, 107),
    (-98, -725, -20), (-83, -706, -147), (-79, -707, -125), (-78, -724.5, -8), (-78, -707, -140),
    (-77, -724, -10), (-77, -707, -123), (-76, -707, -137), (-74, -707, -135), (-72, -723, -10),
    (-71, -723, -20), (-70, -723, -14), (-67, -689, 104), (-58, -720, -8), (-56, -719, -3),
    (-55, -719, 0), (-54, -701, -103), (-48, -707, -94), (-40, -718, -9), (-40, -708, -100),
    (-39, -723, -23), (-39, -718, -6), (-39, -707, -104), (-39, -680, 74), (-37, -719, -8),
    (-36, -721, -19), (-36, -681, 74), (-34, -685, 89), (-17, -713, 3), (-10, -716, -5),
    (-2, -703, -132), (0, -707.56, 21), (1, -704, -130), (2, -707, 19), (4, -707, -121),
    (14, -690, 119), (16, -690, 122), (18, -691, 105), (20, -691, 103), (22, -720, -47),
    (22, -691, 106), (26, -689, 125), (30, -691, 101), (38, -718, -52), (38, -691, 104),
    (39, -690, 108), (40, -718, -54), (43, -683, 20), (53, -686, 27), (79, -718, -35),
    (80, -720, -50), (81, -718, -32), (82, -720, -48), (89, -720, -42), (89, -720, -38),
    (90, -719, -52), (92, -719, -50), (93, -720, -43), (94, -719, -53), (117, -700, -85),
    (119, -699, -87), (161, -721, -39), (212, -734, -49), (215, -735, -46), (217, -737, -43),
]
TUNNEL_SCRAPPERS = [
    (172, -764, -95), (181, -763, -97), (208, -761.03, -103),
]
TUNNEL_PICKERS = [
    (174, -763, -98), (186, -763, -104), (194, -763, -101),
]
MINE_DRILLERS = [
    (45, -780, -12), (114, -780, -81), (121, -780, -55),
]
MINE_ENFORCERS = [
    (45, -780, 5), (82, -778, -32),
]
MINE_SCRAPPERS = [
    (35, -780, -23), (115, -780, -59), (147, -775, -76),
]
MINE_PICKERS = [
    (106, -780, -73),
]
FACTORY_ENFORCERS = [
    (-57, -815, -173), (-22, -816, -52), (-16, -816.02, -78), (-1, -817, -19), (2, -815, 20),
    (12, -815, 77), (20, -816, 40), (40, -816, -64), (92, -815, -86),
]
FACTORY_DRILLERS = [
    (-85, -816, -131), (-28, -816, -57), (-16, -815.06, 2), (32, -814, -1), (41, -809, 141),
]
FACTORY_SCRAPPERS = [
    (-78, -816, -142), (-62, -816, -125), (-5, -816, -9), (17, -816, -30), (52, -808, 140),
    (72, -815.12, 167), (86, -815, -91),
]
FACTORY_PICKERS = [
    (-88, -816.18, -139), (-18, -817, -16), (21, -815, -31), (46, -811, 53), (69, -817, 160),
    (86, -815, -86),
]
CORRIDOR_INFECTORS = [
    (-349, -831, -75), (-336, -834, -83), (-336, -834, -48), (-334, -834, -81), (-333, -834, -48),
    (-316, -834, -81), (-314, -837, -61), (-301, -834, -85), (-298, -834, -89), (-297, -837, -64),
    (-297, -834, -93), (-295, -837, -74), (-293, -834, -37), (-293, -834, -34), (-292, -837, -73),
    (-292, -835, -50), (-286, -837, -64), (-283, -837, -64),
]
CORRIDOR_ENFORCERS = [
    (-335, -834, -43), (-330, -834, -83), (-294, -837, -77), (-293, -834, -92), (-293, -834, -47),
    (-288, -834, -35), (-287, -837, -67), (-249, -837, -63),
]
