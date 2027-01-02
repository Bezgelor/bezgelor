defmodule BezgelorWorld.TransportShipsTest do
  @moduledoc """
  Transport ships (`transport_ships.json`): Illium's Ship to Whitevale (Creature2 67494) is an
  InstancePortal unit of type 1 whose row names no map and whose activate spells are Activate
  only. Its click was refused with InstanceNotFound;
  it now leads to Palerock Post (WorldLocation2 32543).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{Instances, ObjectiveTeleports, TransportShips}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Creatures, PortalPads, VisibilityGates}

  @ship 67_494

  test "the Illium ship to Whitevale arrives at Palerock Post" do
    assert %{creature: @ship, to: to} = TransportShips.get(@ship)
    assert to.world_id == 51
    assert to.zone_id == 1151
    assert {x, y, z} = to.position
    assert_in_delta x, 1779.948, 0.01
    assert_in_delta y, -998.343, 0.01
    assert_in_delta z, -734.381, 0.01
  end

  test "the ship is a clickable portal that travels to its destination" do
    assert PortalPads.clickable_portal?(@ship)
    refute PortalPads.walk_in?(@ship)

    assert {:ok, %{direction: :travel, creature_id: @ship, type: 1, to: %{world_id: 51}}} =
             Instances.portal(@ship)
  end

  test "a ship without an entry stays refused" do
    # Illium's Ship to Halon Ring (Creature2 46182): the same kind of unit, no destination yet.
    assert TransportShips.get(46_182) == nil
    assert {:error, :unknown_destination} = Instances.portal(46_182)
  end

  test "every ship in the table is a clickable portal with a destination in a world that exists" do
    ships = TransportShips.all()
    assert map_size(ships) == 47

    for {creature_id, %{to: to}} <- ships do
      assert PortalPads.clickable_portal?(creature_id), "#{creature_id} is not a clickable portal"
      assert {:ok, %{direction: :travel}} = Instances.portal(creature_id)
      assert BezgelorProtocol.Teleport.valid_world?(to.world_id)
      assert BezgelorProtocol.Teleport.valid_position?(to.position)
    end
  end

  # Northern Wastes (world 1658), Crimson Badlands (world 2997) and Arcterra (world 3335) are reached
  # one way only: the ship has no return, and the player leaves by recall to a bind point.
  test "the ships to Northern Wastes, Crimson Badlands and Arcterra go one way, into their worlds" do
    for {ship, world} <- [{67_501, 1658}, {67_489, 1658}, {67_491, 2997}, {67_480, 2997}, {70_783, 3335}, {70_782, 3335}] do
      assert %{to: %{world_id: ^world}} = TransportShips.get(ship)
      assert {:ok, %{direction: :travel}} = Instances.portal(ship)
    end
  end

  # The capitals' transports to Star-Comm Basin (world 2979), Illium's and Thayd's (#3408): refused with InstanceNotFound
  # until 2026-12-31. Both land where the housing portal to the basin does.
  test "the capitals' transports to Star-Comm Basin land on the camp's platform" do
    %{to: portal} = TransportShips.biome_portal(68_017)

    for transport <- [70_678, 70_681] do
      assert {:ok, %{direction: :travel, to: to}} = Instances.portal(transport)
      assert to.world_id == 2979
      assert to.position == portal.position
    end
  end

  # The default way back of each one-way ship (tools/transport_returns/generate.py, derived from the departure
  # unit's captured position): the return unit stands 3 m from the ship's arrival and takes the player 3 m from
  # the departure unit. {return unit, departure ship, the departure's world}.
  test "each generated return stands at its one-way arrival and leads 3 m from the departure unit" do
    returns = [
      {46_185, 67_490, 51},
      {46_184, 67_501, 22},
      {50_776, 67_489, 51},
      {50_789, 67_491, 22},
      {70_780, 67_480, 51},
      {70_781, 70_783, 22},
      {44_777, 70_782, 51},
      {44_777, 70_681, 51},
      {44_779, 70_678, 22}
    ]

    for {ret, ship, dep_world} <- returns do
      %{to: to} = TransportShips.get(ret)
      assert to.world_id == dep_world
      assert {:ok, %{direction: :travel}} = Instances.portal(ret)

      # The departure unit's captured spot; the return lands 3 m from it. Farside's Ship to Thayd (44777) and Ship to
      # Illium (44779) are returns too, and keep their own entries: the capital's spaceport, within 200 m of the departure.
      dep = spawn_position(dep_world, ship)
      assert dep, "departure #{ship} has no captured spawn in world #{dep_world}"

      if ret in [44_777, 44_779],
        do: assert(distance(pos(to.position), dep) <= 200.0),
        else: assert_in_delta(distance(pos(to.position), dep), 3.0, 0.05)

      # The return unit stands within 4 m of the ship's arrival, in the arrival's world.
      %{to: arrival} = TransportShips.get(ship)

      assert Enum.any?(
               BezgelorWorld.DesignedSpawns.for_world(arrival.world_id),
               &(&1.creature_id == ret and distance(pos(&1.position), pos(arrival.position)) <= 4.0)
             ),
             "no return unit #{ret} within 4 m of the arrival of #{ship}"
    end
  end

  # A ship entry is keyed by creature, so a return unit that stands anywhere else becomes a transport
  # there too (Creature2 13306 is the escape pod of quest 3770 in Tremor Ridge). The two exceptions are Farside's Ship
  # to Thayd (44777) and Ship to Illium (44779), which go to the same spaceport from wherever they stand.
  test "a return unit is used for nothing else" do
    spawns = for {world, list} <- BezgelorWorld.DesignedSpawns.all(), spawn <- list, do: {world, spawn}

    for ret <- return_ids() do
      # (Farside's two stand there too)
      uses =
        for {world, s} <- spawns,
            s.creature_id == ret,
            not (ret in [44_777, 44_779] and world == 1421),
            do: {world, String.starts_with?(s.label, "Default way back")}

      expected =
        case ret do
          44_777 -> [{2979, true}, {3335, true}]
          44_779 -> [{2979, true}]
          _ -> [{arrival_world(ret), true}]
        end

      assert Enum.sort(uses) == expected, "return unit #{ret} stands elsewhere too"
    end
  end

  # Two ships can arrive on one spot (both factions' Arcterra ships do): their returns must stand apart,
  # or a click lands on either and can send the player to the other capital.
  test "no two return units stand on top of each other" do
    units =
      for {world, list} <- BezgelorWorld.DesignedSpawns.all(),
          spawn <- list,
          spawn.creature_id in return_ids(),
          String.starts_with?(spawn.label, "Default way back"),
          do: {world, spawn.creature_id, pos(spawn.position)}

    assert length(units) == 9

    for {w1, c1, p1} <- units, {w2, c2, p2} <- units, w1 == w2, c1 < c2 do
      assert distance(p1, p2) >= 2.0, "return units #{c1} and #{c2} stand #{distance(p1, p2)} m apart"
    end
  end

  # A return is for the faction that made the trip (test sheet A24): Illium's departures are Dominion (166),
  # Thayd's are Exile (167). The other faction's click does nothing.
  test "each return is limited to the faction of its departure capital" do
    for {ret, faction} <- [
          {46_185, 167},
          {46_184, 166},
          {50_776, 167},
          {50_789, 166},
          {70_780, 167},
          {70_781, 166},
          {44_777, 167},
          {44_779, 166}
        ] do
      assert %{faction: ^faction, to: %{world_id: world}} = TransportShips.get(ret)
      assert world == if(faction == 166, do: 22, else: 51)
      assert {:ok, %{direction: :travel, faction: ^faction} = portal} = Instances.portal(ret)

      other = if faction == 166, do: 167, else: 166
      assert TransportShips.allowed?(portal, faction)
      refute TransportShips.allowed?(portal, other)
      refute TransportShips.allowed?(portal, nil)
    end
  end

  # The faction a return lets through must see it and be able to click it (2026-12-06: the Exile return at
  # Northern Wastes was Creature2 46184, whose client row is drawn for Dominion only (visibility prerequisite
  # 18), and the Dominion return at Crimson Badlands was 46185, drawn for Exile only (19)). The client's own
  # visibility, anim-state and activate prerequisites must hold for that faction from the departure ship's level
  # gate (the client offers the ship from that level) to 50. {departure ship, faction, the ship's level gate}.
  test "every return is drawn and clickable for the faction allowed to use it, from the ship's level gate" do
    for {ship, faction, gate} <- [
          {67_490, 167, 22},
          {67_501, 166, 50},
          {67_489, 167, 50},
          {67_491, 166, 49},
          {67_480, 167, 49},
          {70_783, 166, 48},
          {70_782, 167, 48},
          {70_678, 166, 50},
          {70_681, 167, 50}
        ] do
      %{to: arrival} = TransportShips.get(ship)

      [ret] =
        for spawn <- BezgelorWorld.DesignedSpawns.for_world(arrival.world_id),
            String.starts_with?(spawn.label || "", "Default way back"),
            distance(pos(spawn.position), pos(arrival.position)) <= 4.0,
            %{faction: ^faction} <- [TransportShips.get(spawn.creature_id)],
            do: spawn.creature_id

      {:ok, row} = BezgelorData.Store.get_creature_full(ret)

      for level <- [gate, 50] do
        player = %{faction: faction, level: level}
        where = "return #{ret} of ship #{ship} for faction #{faction} at level #{level}"

        assert Prerequisite.met?(Map.get(row, :prerequisiteIdVisibility, 0), player),
               "#{where}: not drawn (visibility prerequisite #{row[:prerequisiteIdVisibility]})"

        assert Prerequisite.met?(Map.get(row, :prerequisiteIdAnimState, 0), player),
               "#{where}: drawn inactive (anim-state prerequisite #{row[:prerequisiteIdAnimState]})"

        assert Enum.any?(0..3, fn i ->
                 (Map.get(row, :"spell4IdActivate0#{i}") || 0) != 0 and
                   Prerequisite.met?(Map.get(row, :"prerequisiteIdActivateSpell0#{i}", 0), player)
               end),
               "#{where}: no activate spell offered"
      end
    end
  end

  # The zone spawns what `Zone.Creatures.world_spawn_defs/1` gives for its world, not the designed file as such:
  # Arcterra (3335), the Northern Wastes (1658) and the Crimson Badlands (2997) have no captured units, and a
  # world without them got no spawns at all, so six of the seven returns were in the data and never in the
  # world (client test of 2026-12-06: no terminal at the Arcterra arrival, for either faction).
  test "every return is spawned in its arrival's world, within 4 m of the arrival, drawn for its faction" do
    for {ship, faction} <- [
          {67_490, 167},
          {67_501, 166},
          {67_489, 167},
          {67_491, 166},
          {67_480, 167},
          {70_783, 166},
          {70_782, 167},
          {70_678, 166},
          {70_681, 167}
        ] do
      %{to: arrival} = TransportShips.get(ship)
      where = "ship #{ship} (faction #{faction}) to world #{arrival.world_id}"

      spawned = Creatures.world_spawn_defs(arrival.world_id)
      assert match?({:ok, _, _}, spawned), "#{where}: the world spawns nothing"
      {:ok, defs, _designed} = spawned

      returns =
        for spawn <- defs,
            distance(pos(spawn.position), pos(arrival.position)) <= 4.0,
            %{faction: ^faction} = entry <- [TransportShips.get(spawn.creature_id)],
            TransportShips.allowed?(entry, faction),
            {:ok, row} <- [BezgelorData.Store.get_creature_full(spawn.creature_id)],
            Prerequisite.met?(Map.get(row, :prerequisiteIdVisibility, 0), %{faction: faction, level: 50}),
            do: spawn.creature_id

      assert [_] = returns, "#{where}: no spawned return within 4 m of the arrival: #{inspect(returns)}"
    end
  end

  # The other faction must neither see a return nor use it (owner, client test of 2026-12-06 on Arcterra: a
  # Dominion character saw and could start the Exile return 44777, whose client row has no prerequisite at all,
  # and saw the Dominion one 70781 drawn dim as an Exile). No client row of the seven says a return is shared:
  # 70780 and 70781 are drawn for both but active for one faction only (anim-state prerequisite 19 / 18), and the
  # rest are drawn for their own faction only or for everyone with no faction in the row. So the zone keeps
  # each return out of the other faction's view (`Zone.VisibilityGates.faction_hidden/2`) and the server refuses
  # that faction's click (`TransportShips.allowed?/2`).
  test "the other faction neither sees nor can use any return" do
    for {ship, faction} <- [
          {67_490, 167},
          {67_501, 166},
          {67_489, 167},
          {67_491, 166},
          {67_480, 167},
          {70_783, 166},
          {70_782, 167},
          {70_678, 166},
          {70_681, 167}
        ] do
      other = if faction == 166, do: 167, else: 166
      %{to: arrival} = TransportShips.get(ship)
      where = "ship #{ship} (faction #{faction}) to world #{arrival.world_id}"

      {:ok, defs, _designed} = Creatures.world_spawn_defs(arrival.world_id)

      # The zone's units of the arrival world, one per spawn, as the zone holds them.
      zone = %{
        creatures:
          for({spawn, i} <- Enum.with_index(defs, 1), into: %{}, do: {i, %{entity: %{creature_id: spawn.creature_id}}})
      }

      returns =
        for {unit_id, %{entity: %{creature_id: id}}} <- zone.creatures,
            %{faction: ^faction} = entry <- [TransportShips.get(id)],
            do: {unit_id, id, entry}

      assert returns != [], "#{where}: no return in the world"

      limited = VisibilityGates.faction_limited(zone)
      hidden_from_other = VisibilityGates.faction_hidden(limited, other)
      hidden_from_own = VisibilityGates.faction_hidden(limited, faction)

      for {unit_id, id, entry} <- returns do
        assert MapSet.member?(hidden_from_other, unit_id), "#{where}: return #{id} is shown to faction #{other}"
        refute MapSet.member?(hidden_from_own, unit_id), "#{where}: return #{id} is hidden from its own faction"
        refute TransportShips.allowed?(entry, other), "#{where}: return #{id} is usable by faction #{other}"
      end
    end
  end

  # Palaver Point (world 3519, GitHub #2961): both factions' transits go there and nothing brought a player back.
  # The client has a return unit for each faction, "Mordechai Returns - Transit to Deradune" (75406, drawn for the
  # Dominion) and "... Transit to Algoroc" (75407, for the Exiles). {return, faction, outbound transit, its world}.
  test "Palaver Point has a way back for each faction, beside the arrival, to the transit it came by" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(3519)
    {:ok, arrival} = BezgelorData.Store.get_world_location(53_094)
    zone = %{creatures: for({s, i} <- Enum.with_index(defs, 1), into: %{}, do: {i, %{entity: s}})}
    limited = VisibilityGates.faction_limited(zone)

    units =
      for {ret, faction, transit, world} <- [{75_406, 166, 75_404, 22}, {75_407, 167, 75_392, 51}] do
        other = if faction == 166, do: 167, else: 166

        assert [{guid, %{entity: unit}}] =
                 Enum.filter(zone.creatures, fn {_, c} -> c.entity.creature_id == ret end)

        d = distance(pos(unit.position), marker_at(arrival))
        assert d > 2.0 and d < 5.0, "return #{ret} stands #{d} m from the arrival"

        assert PortalPads.clickable_portal?(ret)

        assert {:ok, %{direction: :travel, faction: ^faction, to: to} = portal} =
                 Instances.portal(ret)

        assert to.world_id == world
        assert_in_delta distance(pos(to.position), spawn_position(world, transit)), 3.0, 0.05

        assert TransportShips.allowed?(portal, faction)
        refute TransportShips.allowed?(portal, other)
        refute MapSet.member?(VisibilityGates.faction_hidden(limited, faction), guid)
        assert MapSet.member?(VisibilityGates.faction_hidden(limited, other), guid)

        {:ok, row} = BezgelorData.Store.get_creature_full(ret)
        assert Prerequisite.met?(row.prerequisiteIdVisibility, %{faction: faction, level: 50})
        unit
      end

    [a, b] = units
    assert distance(pos(a.position), pos(b.position)) >= 2.0
  end

  # The general rule behind it: a world without captured units has no way out but the ones we place. Every open
  # world a ship or an exit unit leads to must have, for each faction, a unit that leaves it.
  test "every open world without captured units that a ship or exit unit leads to has a way out for each faction" do
    destinations =
      for(%{to: to} <- Map.values(TransportShips.all()), do: to.world_id) ++
        for(e <- Map.values(ObjectiveTeleports.all().units), do: e.to.world_id)

    worlds =
      for world <- Enum.uniq(destinations),
          not Instances.Rules.instanced?(world),
          captured(world) == [],
          do: world

    assert 3519 in worlds

    for world <- worlds, faction <- [166, 167] do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

      assert Enum.any?(defs, fn spawn ->
               case TransportShips.get(spawn.creature_id) do
                 %{to: to} = entry ->
                   to.world_id != world and TransportShips.allowed?(entry, faction)

                 nil ->
                   false
               end
             end),
             "nothing takes a player of faction #{faction} out of world #{world}"
    end
  end

  test "a unit with no faction limit is hidden from nobody" do
    zone = %{creatures: %{1 => %{entity: %{creature_id: @ship}}, 2 => %{entity: %{creature_id: 0}}, 3 => %{}}}
    limited = VisibilityGates.faction_limited(zone)

    assert limited == %{}
    assert VisibilityGates.faction_hidden(limited, 166) == MapSet.new()
    assert VisibilityGates.faction_hidden(%{1 => 167}, nil) == MapSet.new()
  end

  test "a ship without a faction is for everyone, the one-way ships and the capitals' ships included" do
    for ship <- [67_490, 67_501, 67_494, 47_606] do
      entry = TransportShips.get(ship)
      refute Map.has_key?(entry, :faction)
      assert TransportShips.allowed?(entry, 166)
      assert TransportShips.allowed?(entry, 167)
    end
  end

  test "an entry's faction is read from the table" do
    table =
      TransportShips.parse(%{
        "ships" => [
          %{"creature" => 1, "faction" => 167, "to" => %{"world_id" => 51, "position" => [1, 2, 3]}},
          %{"creature" => 2, "to" => %{"world_id" => 51, "position" => [1, 2, 3]}}
        ]
      })

    assert %{faction: 167} = table[1]
    refute Map.has_key?(table[2], :faction)
  end

  # Where the other returns stand: one each.
  defp arrival_world(46_185), do: 51
  defp arrival_world(ret) when ret in [46_184, 50_776], do: 1658
  defp arrival_world(ret) when ret in [50_789, 70_780], do: 2997
  defp arrival_world(70_781), do: 3335

  defp return_ids, do: [46_185, 46_184, 50_776, 50_789, 70_780, 70_781, 44_777, 44_779]

  defp spawn_position(world, creature) do
    {:ok, zone} = BezgelorData.Store.get_creature_spawns(world)

    Enum.find_value((zone[:creature_spawns] || []) ++ (zone[:object_spawns] || []), fn s ->
      if s.creature_id == creature, do: pos(s.position)
    end)
  end

  defp captured(world) do
    case BezgelorData.Store.get_creature_spawns(world) do
      {:ok, zone} -> (zone[:creature_spawns] || []) ++ (zone[:object_spawns] || [])
      _ -> []
    end
  end

  defp marker_at(%{position0: x, position1: y, position2: z}), do: {x / 1, y / 1, z / 1}

  defp pos({x, y, z}), do: {x, y, z}
  defp pos([x, y, z]), do: {x * 1.0, y * 1.0, z * 1.0}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # Farside (#309): Illium's and Thayd's ships land at Virtue's Landing (WorldLocation2 36743) and Walker's
  # Landing (36742), the markers of the client's older spells for the trips (42161, 44076). Each landing has its
  # ship home where Jabbithole's users saw it, about 40 m away, whose own activate spell names its capital's
  # spaceport: Ship to Illium 44779 (Spell4 44079: WorldLocation2 36729) and Ship to Thayd 44777 (44078: 36732).
  test "Farside's ships go there, and each landing has its ship home to the capital it came from" do
    for {ship, landing, home, home_to, world, faction} <- [
          {67_492, 36_743, 44_779, 36_729, 22, 166},
          {67_487, 36_742, 44_777, 36_732, 51, 167}
        ] do
      assert %{to: %{world_id: 1421} = to} = TransportShips.get(ship)
      assert {:ok, %{direction: :travel}} = Instances.portal(ship)
      assert {:ok, marker} = BezgelorData.Store.get_world_location(landing)
      assert distance(to.position, marker_at(marker)) < 0.01

      assert %{to: %{world_id: ^world} = back, faction: ^faction} = TransportShips.get(home)
      assert {:ok, %{direction: :travel}} = Instances.portal(home)
      assert {:ok, spaceport} = BezgelorData.Store.get_world_location(home_to)
      assert distance(back.position, marker_at(spaceport)) < 0.01

      assert [unit] = for(s <- BezgelorWorld.DesignedSpawns.for_world(1421), s.creature_id == home, do: s)
      assert distance(pos(unit.position), to.position) < 45.0
    end
  end

  test "the return ships arrive in the capitals' spaceports" do
    for ship <- [47_606, 51_204, 70_404, 70_386, 70_388],
        do: assert(%{to: %{world_id: 22, zone_id: 2193}} = TransportShips.get(ship))

    for ship <- [47_605, 51_208, 70_405, 70_387, 70_389],
        do: assert(%{to: %{world_id: 51, zone_id: 2548}} = TransportShips.get(ship))
  end

  test "the Thayd ships land in the Exile places" do
    # Whitevale: Thermock Hold; Grimvault: The Final Stand.
    assert %{to: %{world_id: 51, zone_id: 1099}} = TransportShips.get(67_490)
    assert %{to: %{world_id: 1061, zone_id: 2526}} = TransportShips.get(67_488)
  end

  test "the Wilderrun ships land where each faction's Scientist portal arrives" do
    # Illium: Fort Vigilance (WorldLocation2 21660); Thayd: Fool's Hope (21659).
    assert %{to: %{world_id: 22, zone_id: 1404, position: {x, _, z}}} = TransportShips.get(47_505)
    assert_in_delta x, 1153.26, 0.01
    assert_in_delta z, -2001.445, 0.01

    assert %{to: %{world_id: 22, zone_id: 1403}} = TransportShips.get(47_459)
  end

  test "an entry with an explicit position, and one whose destination is unknown" do
    table =
      TransportShips.parse(%{
        "ships" => [
          %{
            "creature" => 1,
            "to" => %{"world_id" => 51, "zone_id" => 7, "position" => [1, 2, 3], "yaw" => 180}
          },
          %{"creature" => 2, "to" => nil},
          %{"creature" => 3, "to" => %{"world_location" => 0}}
        ]
      })

    assert %{
             1 => %{
               to: %{
                 world_id: 51,
                 zone_id: 7,
                 position: {x, y, z},
                 rotation: {yaw, _, _}
               }
             }
           } = table

    assert {x, y, z} == {1.0, 2.0, 3.0}
    assert_in_delta yaw, :math.pi(), 1.0e-6
    assert map_size(table) == 1
  end
end
