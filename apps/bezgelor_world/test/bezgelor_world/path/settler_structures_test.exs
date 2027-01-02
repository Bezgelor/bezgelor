defmodule BezgelorWorld.Path.SettlerStructuresTest do
  @moduledoc """
  What a Settler improvement puts up beside its depot (`BezgelorWorld.Path.SettlerStructures`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, Store, Terrain}
  alias BezgelorWorld.Path.SettlerStructures

  defp group(id), do: Paths.row(:improvement_group, id)

  # Every group that has a depot in the world: `{group, the depot's groups, world_id, depot position}`.
  defp groups_at_depots do
    by_depot = Enum.group_by(Store.list(:path_settler_improvement_groups), & &1.creature2IdDepot)

    for zone <- Store.get_all_spawn_zones(),
        spawn <- zone.creature_spawns,
        groups = Map.get(by_depot, spawn.creature_id, []),
        [x, y, z] = spawn.position,
        group <- groups,
        do: {group, groups, zone.world_id, {x, y, z}}
  end

  defp apart({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "the creature whose activation spell is the tier's display spell, the tier's own first" do
    # Attribute Boost Selector (Everstar Grove): "Basic Attribute Enhancement Station".
    assert [{25_697, 0, 0}] = SettlerStructures.units(group(732), 0)
    # Maximum Health Booster: "Basic Max Health Station", not the Northern Wilds' Medical Station.
    assert [{25_864, 0, 0}] = SettlerStructures.units(group(733), 0)
    # Shield Charging Booster (Settler's Reach).
    assert [{25_873, 0, 0}] = SettlerStructures.units(group(12), 0)
  end

  test "the builder's side picks the side's creature, also where the designers wrote \"Dom\"" do
    # Harvest Guide (Wilderrun, Rotwood): "... Tier1 Exile ..." 21114 and "... Tier1 Dom ..." 23081.
    assert [{21_114, 0, 0}] = SettlerStructures.units(group(2282), 0, 167)
    assert [{23_081, 0, 0}] = SettlerStructures.units(group(2282), 0, 166)
    assert [{25_852, 0, 0}] = SettlerStructures.units(group(2282), 1, 166)
    assert [{25_854, 0, 0}] = SettlerStructures.units(group(2282), 2, 166)
  end

  test "the groups the client names no creature for come from the data file" do
    assert [{18_838, 0, 0}] = SettlerStructures.units(group(2619), 0)

    assert [{18_714, 0, 0}, {18_810, 2.5, 0}, {18_813, -2.5, 0}] =
             SettlerStructures.units(group(10), 0)

    assert length(SettlerStructures.units(group(1453), 0)) == 6
    # Savage Coast's Support Drone Station: the Support Drone Container of Crimson Isle.
    assert [{24_925, 0, 0}] = SettlerStructures.units(group(450), 0)
  end

  test "every bank improvement puts up the bank box, for both factions, and it is a banker" do
    # Spell4 40755 "Bank Box - Settler Improvement", the display spell of the bank improvements.
    banks =
      for g <- BezgelorData.Store.list(:path_settler_improvement_groups),
          i = Paths.row(:improvement, g.pathSettlerImprovementIdTier00),
          i != nil and i.spell4IdDisplay == 40_755,
          do: g

    assert length(banks) > 40

    for g <- banks, faction <- [167, 166, nil] do
      assert SettlerStructures.units(g, 0, faction) == [{18_838, 0, 0}], "group #{g.id}"
    end

    assert BezgelorWorld.Bank.banker?(18_838)
  end

  test "the two Grimvault stations written without a dash stand too" do
    # "Settler Template Improvement- Activate -BAzooka- rvn", and the Corruptive Aura's.
    assert SettlerStructures.units(group(2134), 0) == [{47_490, 0, 0}]
    assert SettlerStructures.units(group(2135), 0) == [{47_566, 0, 0}]
  end

  test "a tier whose station has its spell as activation spell is cast by using the station only (report 3305)" do
    # Attribute Boost Selector of Everstar Grove, and the Grimvault's Bazooka Dispenser.
    assert SettlerStructures.cast_by_use?(group(732), 0)
    assert SettlerStructures.cast_by_use?(group(2134), 0)
    # So are the plain buffs of a station: Maximum Health Booster, Shield Charging Booster.
    assert SettlerStructures.cast_by_use?(group(733), 0)
    assert SettlerStructures.cast_by_use?(group(12), 0)

    # An aura has no station and reaches everyone near the depot: "HP Regen Aura Buff" (27380), "Sanctuary Aura Buff".
    refute SettlerStructures.cast_by_use?(group(1432), 0)
    refute SettlerStructures.cast_by_use?(group(696), 0)
    # Divine Blessings puts up a bar too, but has no station to use.
    assert SettlerStructures.units(group(2165), 0) == []
    refute SettlerStructures.cast_by_use?(group(2165), 0)
    # A tier the group does not have.
    refute SettlerStructures.cast_by_use?(group(732), 3)
  end

  test "the Grimvault's dispenser and its Pell stand, and give the display spell as the button of a bar" do
    # Bomber Probe Dispenser (2308, 2336), and the Pell of the Life Drain (2357, 2391): one for each faction.
    for {id, creature, spell} <- [
          {2308, 50_453, 48_041},
          {2336, 50_453, 48_041},
          {2357, 51_983, 53_503},
          {2391, 51_983, 53_503}
        ] do
      assert Paths.row(:improvement, group(id).pathSettlerImprovementIdTier00).spell4IdDisplay ==
               spell

      for faction <- [167, 166, nil],
          do: assert(SettlerStructures.units(group(id), 0, faction) == [{creature, 0, 0}])

      assert SettlerStructures.cast_by_use?(group(id), 0), "group #{id}"
    end
  end

  test "no other display spell that its unit does not cast itself is taken for a button" do
    buttons =
      for g <- BezgelorData.Store.list(:path_settler_improvement_groups),
          tier <- 0..3,
          i = Paths.row(:improvement, Map.get(g, :"pathSettlerImprovementIdTier0#{tier}")),
          i != nil,
          SettlerStructures.cast_by_use?(g, tier),
          [{creature, _, _} | _] = SettlerStructures.units(g, tier),
          {:ok, unit} = BezgelorData.Store.get(:creatures_full, creature),
          i.spell4IdDisplay not in [unit.spell4IdActivate00, unit[:spell4IdActivate01]],
          uniq: true,
          do: g.id

    assert Enum.sort(buttons) == [2308, 2336, 2357, 2391]
  end

  test "every mailbox improvement puts up the mailbox, for both factions" do
    # Spell4 40752 "Mailbox - Settler Improvemnt".
    mailboxes =
      for g <- BezgelorData.Store.list(:path_settler_improvement_groups),
          i = Paths.row(:improvement, g.pathSettlerImprovementIdTier00),
          i != nil and i.spell4IdDisplay == 40_752,
          do: g

    assert length(mailboxes) > 35

    for g <- mailboxes, faction <- [167, 166, nil] do
      assert SettlerStructures.units(g, 0, faction) == [{18_829, 0, 0}], "group #{g.id}"
    end
  end

  test "on a ring round the depot, each group of the depot at its own angle" do
    g = group(11)
    groups = Paths.improvement_groups_for_depot(g.creature2IdDepot)
    # Settler's Reach's depot, where its groups' display point (WorldLocation2 17552) is.
    depot = {4253.0, -742.0, -5661.0}

    places = for g <- groups, do: SettlerStructures.place(g, groups, depot, 426)
    assert length(Enum.uniq(places)) == length(groups)

    for {x, _y, z} <- places do
      assert_in_delta :math.sqrt((x - 4253.0) ** 2 + (z + 5661.0) ** 2),
                      SettlerStructures.radius(),
                      0.01
    end
  end

  # The Pikefall Expedition depot in Algoroc (world 51), as captured.
  @pikefall {2947.594, -971.8744, -3853.08}

  test "a tier the client names nothing for stands where Jabbithole's users saw it" do
    # Quartermaster (group 1425): its display spell 40746 "Merchant - Settler Improvemnt - JGP -
    # Tier 1" has no effect and no creature names it. Quartermaster Dorne was seen 10 units away.
    assert [{35_745, {x, _y, z}}] = SettlerStructures.sighted(1425, 0, 51, @pikefall)
    assert_in_delta x, 2957.0, 0.5
    assert_in_delta z, -3856.0, 0.5

    # The second tier is Dorne's "Tier 2" row.
    assert [{52_446, _}] = SettlerStructures.sighted(1425, 1, 51, @pikefall)

    # Only beside that depot, in that world.
    assert SettlerStructures.sighted(1425, 0, 51, {0.0, 0.0, 0.0}) == []
    assert SettlerStructures.sighted(1425, 0, 22, @pikefall) == []
  end

  test "a sighted unit is put up at its sighting, facing the depot" do
    assert [{35_745, {x, _y, z}, yaw}] =
             SettlerStructures.stand(%{id: 1425}, 0, 167, [], @pikefall, 51)

    assert_in_delta x, 2957.0, 0.5
    assert_in_delta z, -3856.0, 0.5
    {dx, _, dz} = @pikefall
    assert_in_delta yaw, :math.atan2(dx - x, dz - z), 1.0e-6
  end

  test "a bank no one saw beside its depot gets the box every sighted bank was" do
    # Digitally Linked Banking Box at Zin's Landing (Auroria, depot 26351): no sighting there, but all
    # 41 sighted tiers of its display spell (40755, "Bank Box - Settler Improvement") were box 18838.
    zins_landing = {-3482.01, -977.092, -6071.55}
    assert [] = SettlerStructures.sighted(2620, 0, 1387, zins_landing)
    assert [{18_838, 0, 0}] = SettlerStructures.units(group(2620), 0)

    groups = Paths.improvement_groups_for_depot(26_351)

    assert [{18_838, {_, _, _}, _yaw}] =
             SettlerStructures.stand(group(2620), 0, 167, groups, zins_landing, 1387)

    # The Royal Collegium Camp beside it has neither a creature nor an agreed unit: nothing goes up.
    assert [] = SettlerStructures.units(group(468), 0)
  end

  test "a station beside a depot in an interior stands on its floor, not on the terrain above" do
    # Star-Comm Station (Levian Bay, depot 26502) is in the Elder Vault, under the hill: its three
    # stations (Attribute 482, Healing 483, Experience 484) went up on the hilltop's terrain, out of
    # sight of the players at the depot.
    star_comm = {-2678.272, -1326.34, -5912.436}
    groups = Paths.improvement_groups_for_depot(26_502)

    for id <- [482, 483, 484] do
      assert [{_creature, {x, y, z}, _yaw}] =
               SettlerStructures.stand(group(id), 0, 166, groups, star_comm, 1387)

      assert_in_delta y, -1326.34, 6.0
      assert :math.sqrt((x + 2678.272) ** 2 + (z + 5912.436) ** 2) < 8.0
    end
  end

  test "a station beside a depot on a floor above the terrain stands on that floor" do
    # Fort Vigilance (Wilderrun, world 22): its structures stood in the ground (playtest).
    fort = {1248.222, -717.2263, -1967.276}
    groups = Paths.improvement_groups_for_depot(48_020)

    for id <- [2146, 2147, 2148, 2149] do
      for {_creature, {_x, y, _z}, _yaw} <-
            SettlerStructures.stand(group(id), 0, 166, groups, fort, 22) do
        assert y > -717.2263 - 2.0
      end
    end
  end

  test "a place a tester chose beside a depot puts the structure there" do
    fort = {1248.222, -717.2263, -1967.276}
    groups = Paths.improvement_groups_for_depot(48_020)

    assert [{23_081, {x, y, z}, _yaw}] =
             SettlerStructures.stand(group(2147), 0, 166, groups, fort, 22)

    assert {x, y, z} == {1242.24, -717.26, -1966.66}

    assert [{_booster, {1245.29, -717.23, -1970.2}, _}] =
             SettlerStructures.stand(group(2149), 0, 166, groups, fort, 22)
  end

  test "the Aurin War Council stands on the floor under its display point" do
    # The point (WorldLocation2 38902) hangs 12.6 m above the only floor there (#4366).
    depot = {-69.6, -926.6, -3452.1}

    units =
      SettlerStructures.stand(
        group(1453),
        0,
        167,
        Paths.improvement_groups_for_depot(28_512),
        depot,
        990
      )

    assert length(units) == 6

    for {creature, {x, y, z}, _yaw} <- units do
      assert_in_delta y, -921.78, 0.01, "unit #{creature}"
      assert apart({x, y, z}, {-104.77, 0.0, -3533.38}) < 10.0
    end
  end

  test "no structure goes up beside another depot than the one it is built at" do
    # Some groups' display point is another depot's: those of 56601 and 56602 (Grimvault, 165 units, the other
    # side's depot), Wilderrun's 29761 (391) and 52347 (904), and Farside's depots with two places. A
    # station's buff goes to who uses it, so its builder has to find it.
    all = groups_at_depots()
    depots = Enum.uniq(for {_, _, world, depot} <- all, do: {world, depot})
    assert length(depots) > 250

    astray =
      for {g, groups, world, depot} <- all,
          place = SettlerStructures.place(g, groups, depot, world),
          away = apart(place, depot),
          # On the ring it is beside its depot whatever else is near.
          away > 3 * SettlerStructures.radius(),
          Enum.any?(depots, fn {w, other} ->
            w == world and apart(other, depot) > 5.0 and apart(other, place) < away
          end),
          do: {g.id, g.creature2IdDepot, world, round(away)}

    assert astray == [],
           "structures beside another depot {group, depot, world, units}: #{inspect(astray)}"
  end

  test "groups whose display point is another depot's stand where players saw them: beside their own" do
    # The mailbox of 1045 (Wilderrun, depot 31775) was seen 6 units from its depot, the unit of 2465 (Grimvault,
    # 56594) 33 units from it; the client's points are 167 and 207 units away, beside 31777 and 56593.
    for id <- [1045, 2465] do
      [{g, groups, world, depot} | _] =
        for {%{id: ^id}, _, _, _} = at <- groups_at_depots(), do: at

      {:ok, point} = Store.get_world_location(g.worldLocation2IdDisplayPoint)
      assert apart({point.position0, point.position1, point.position2}, depot) > 160.0

      assert_in_delta apart(SettlerStructures.place(g, groups, depot, world), depot),
                      SettlerStructures.radius(),
                      0.01
    end
  end

  test "a display point far from the depot is the place while no other depot is nearer to it" do
    # 72 to 192 units from their depot, 200 and more from any other: sprinklers, healing fields, the Sanctuary, the
    # bank box of 1460 and the Aurin War Council (1453).
    for id <- [2516, 2519, 2556, 2366, 2367, 1042, 1460, 1453] do
      [{g, groups, world, depot} | _] =
        for {%{id: ^id}, _, _, _} = at <- groups_at_depots(), do: at

      {:ok, point} = Store.get_world_location(g.worldLocation2IdDisplayPoint)
      place = SettlerStructures.place(g, groups, depot, world)

      assert apart(place, {point.position0, point.position1, point.position2}) < 0.01,
             "group #{id}"

      assert apart(place, depot) > 50.0
    end
  end

  test "a sighted platform hangs at its own height, and who was seen on its deck stands on the deck" do
    seen = %{
      # the taxis of Bio-Mech and Webwood (Wilderrun): deck 4.9 over the platform
      2144 => {34_500, -757.0, 47_788, -752.1},
      2145 => {34_500, -735.0, 47_790, -730.1},
      # Star-Comm Basin: the same platform at three quarters of its size
      2423 => {53_626, -878.0, 53_628, -874.33},
      2512 => {56_413, -952.0, 40_348, -948.33}
    }

    for {id, {platform, origin, on_it, deck}} <- seen do
      [{g, groups, world, depot} | _] = for {%{id: ^id}, _, _, _} = at <- groups_at_depots(), do: at
      units = SettlerStructures.stand(g, 0, 166, groups, depot, world)

      assert {_, {_, height, _}, _} = unit = List.keyfind(units, platform, 0), "group #{id}"
      assert_in_delta height, origin, 0.01, "the platform of group #{id}"
      refute SettlerStructures.on_deck?(unit, units)

      assert {_, {_, height, _}, _} = unit = List.keyfind(units, on_it, 0), "group #{id}"
      assert_in_delta height, deck, 0.01, "who stands on the platform of group #{id}"
      assert SettlerStructures.on_deck?(unit, units)
    end
  end

  test "a display point beside the depot is still the place" do
    # The sprinklers of 2522 (depot 34776, 39 units) and 26 (20491, 19 units) were seen within a unit of it.
    for id <- [2522, 26] do
      g = group(id)

      [{_, groups, world, depot} | _] =
        for {%{id: ^id}, _, _, _} = at <- groups_at_depots(), do: at

      {:ok, point} = Store.get_world_location(g.worldLocation2IdDisplayPoint)

      assert SettlerStructures.place(g, groups, depot, world) ==
               {point.position0 * 1.0, point.position1 * 1.0, point.position2 * 1.0}

      assert apart(SettlerStructures.place(g, groups, depot, world), depot) > 15.0
    end
  end

  test "groups of one depot that share a display point stand apart round it" do
    # Depot 56593 (Grimvault): all its groups name WorldLocation2 43718, 13 units from it, among them the
    # stations of 2466 and 2468.
    at = for {%{creature2IdDepot: 56_593}, _, _, _} = at <- groups_at_depots(), do: at

    places =
      for {g, groups, world, depot} <- at,
          do: {g.id, SettlerStructures.place(g, groups, depot, world)}

    assert length(places) == 8

    for {a, pa} <- places, {b, pb} <- places, a < b do
      assert apart(pa, pb) > 3.0, "groups #{a} and #{b} stand #{apart(pa, pb)} units apart"
    end
  end

  @tag :terrain
  test "a station beside a depot on a slope stands on the ground" do
    # 2.0 to 2.3 units over it before: 1208 (depot 34544), 1269 (18803) and 1278 (24808).
    floating =
      for {g, groups, world, {x, y, z} = depot} <- groups_at_depots(),
          ground = Terrain.height_at(world, x, z),
          is_number(ground) and abs(y - ground) <= 0.7,
          # Those on the ring round the depot; a display point has its own height.
          apart(SettlerStructures.place(g, groups, depot, world), depot) <
            SettlerStructures.radius() + 0.1,
          {_creature, {sx, sy, sz}, _yaw} <-
            SettlerStructures.placed(g, groups, depot, world, [{1, 0, 0}]),
          under = Terrain.height_at(world, sx, sz),
          is_number(under) and sy - under > 0.9,
          do: {g.id, g.creature2IdDepot, Float.round(sy - under, 1)}

    assert floating == [], "stations over the ground {group, depot, units}: #{inspect(floating)}"
  end
end
