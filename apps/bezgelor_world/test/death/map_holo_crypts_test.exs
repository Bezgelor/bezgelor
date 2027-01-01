defmodule BezgelorWorld.MapHoloCryptsTest do
  @moduledoc """
  The dead of the open world wake at the Holo-Crypts of the client's maps (`holo_crypts.json`,
  `tools/holo_crypts/generate.py`), the nearest their side may use, in their own region first.

  Three wakes of the live game are known: the patch note of 2014-07-31 ("Exile Players who die near Darkbite in the
  Verdant Vale will now wake at the Holocrypt in Camp Virdian rather than in Sylvan Glade"), Raxen's Holdout in
  Whitevale (https://www.youtube.com/watch?v=TWxGpl7EehQ&t=82s) and Bio-Dome 3 on Farside
  (https://www.youtube.com/watch?v=swK4CKh8wYY&t=1407s).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.{HoloCrypt, Zone}

  @exile 167
  @dominion 166

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp wake(world_id, position, faction_id, zone) do
    ctx = %{world_id: world_id, position: position, faction_id: faction_id, player_zone: zone}
    assert {:ok, %{world_id: ^world_id, position: at}, "the Holo-Crypt"} = HoloCrypt.open_world(ctx)
    at
  end

  @tag :zone_map
  test "an Exile who dies near Darkbite wakes in Camp Viridian" do
    # Darkbite (Creature2 33850) in The Verdant Vale (WorldZone 4439)
    at = wake(51, {2517.1, -923.2, -1661.0}, @exile, 4439)
    assert distance(at, {2642.3, -948.8, -1791.6}) < 4.0
  end

  @tag :zone_map
  test "who dies in Galeras wakes in Galeras" do
    # The place of report 2337 (#1770), in Excavation Site A83 (WorldZone 1017)
    at = wake(51, {5103.8, -835.2, -3990.2}, @exile, 1017)
    assert distance(at, {5054.5, -764.1, -3946.6}) < 4.0
  end

  test "one of the player's region comes before a nearer one of another region" do
    galeras = %{position: {900.0, 0.0, 0.0}, zone_id: 1146}
    algoroc = %{position: {100.0, 0.0, 0.0}, zone_id: 28}
    ctx = %{world_id: 51, position: {0.0, 0.0, 0.0}, faction_id: @exile, crypts: [galeras, algoroc]}
    assert {:ok, %{position: {900.0, _, _}}, _} = HoloCrypt.open_world(Map.put(ctx, :player_zone, 1017))
    assert {:ok, %{position: {100.0, _, _}}, _} = HoloCrypt.open_world(Map.put(ctx, :player_zone, 28))
  end

  test "within a region the nearest counts, not that of the player's own smaller zone" do
    # Excavation Site A83 (1017) and Windspire Vigil (1015) are sisters in Galeras.
    own = %{position: {900.0, 0.0, 0.0}, zone_id: 1017}
    sister = %{position: {100.0, 0.0, 0.0}, zone_id: 1015}
    ctx = %{world_id: 51, position: {0.0, 0.0, 0.0}, faction_id: @exile, crypts: [own, sister], player_zone: 1017}
    assert {:ok, %{position: {100.0, _, _}, zone_id: 1015}, _} = HoloCrypt.open_world(ctx)
  end

  @tag :zone_map
  test "the zone of the Holo-Crypt goes with the player" do
    ctx = %{world_id: 51, position: {2517.1, -923.2, -1661.0}, faction_id: @exile, player_zone: 4439}
    assert {:ok, %{zone_id: zone}, _} = HoloCrypt.open_world(ctx)
    assert {:ok, ^zone} = BezgelorData.ZoneMap.zone_at(51, {2642.3, -948.8, -1791.6})
  end

  @tag :zone_map
  test "a camp's terminal and depots say whose its Holo-Crypt is, before the units" do
    # Mondo's Camp in Auroria: the Dominion's depot and quest giver, and the seven Exiles it fights
    mondo = {-969.0, -834.0, -2360.0}
    assert distance(wake(22, mondo, @dominion, 36), mondo) < 6.0
    assert distance(wake(22, mondo, @exile, 36), mondo) > 60.0
    # Prosperity Junction: its terminal binds anyone, the two units near are the Exiles'
    junction = {3056.0, -1033.0, 737.0}
    for side <- [@exile, @dominion], do: assert(distance(wake(51, junction, side, 137), junction) < 6.0)
  end

  @tag :zone_map
  test "an Exile who dies beside Raxen's Holdout wakes there" do
    at = wake(51, {4060.0, -965.0, 300.0}, @exile, 1251)
    assert distance(at, {4005.3, -965.5, 244.5}) < 4.0
  end

  test "who dies in Bio-Dome 3 or in the Matrix under it wakes in the dome, on both sides" do
    # Farside has no zone map; the domes' floors are near -930, the ledges near -720, Touchdown Site Bravo 5 km away.
    for {faction, dead} <- [
          {@exile, {1302.5, -931.8, -1197.0}},
          {@exile, {1459.0, -1061.4, -1510.0}},
          {@dominion, {1440.7, -937.1, -1790.6}},
          {@dominion, {1539.4, -1061.4, -1510.0}}
        ] do
      {x, y, _z} = at = wake(1421, dead, faction, nil)
      assert x > 900.0 and x < 2100.0 and y < -880.0, "#{inspect(dead)} wakes at #{inspect(at)}"
    end
  end

  test "nobody wakes in a camp of the other side" do
    for {world_id, crypts} <- HoloCrypt.map_crypts(),
        %{side: side} = crypt when side != nil <- crypts do
      {own, other} = if side == :exile, do: {@exile, @dominion}, else: {@dominion, @exile}
      ctx = %{world_id: world_id, position: crypt.position, player_zone: nil, terminals: []}
      wake = crypt.wake

      assert {:ok, %{position: ^wake}, _} = HoloCrypt.open_world(Map.put(ctx, :faction_id, own))

      case HoloCrypt.open_world(Map.put(ctx, :faction_id, other)) do
        {:ok, %{position: at}, _} -> assert at != wake
        nil -> :ok
      end
    end
  end

  @tag timeout: 600_000
  test "nothing near a Holo-Crypt attacks who wakes there" do
    attackers =
      for {world_id, crypts} <- HoloCrypt.map_crypts(),
          {:ok, spawns} <- [Store.get_creature_spawns(world_id)],
          crypt <- crypts,
          near = Enum.filter(spawns.creature_spawns, &(flat(&1.position, crypt.wake) < 50.0)),
          {_, zone} = Zone.Creatures.load_spawns(Zone.Creatures.new(world_id), spawns: near),
          creature <- Map.values(zone.creatures),
          faction <- if(crypt.side, do: [faction(crypt.side)], else: [@exile, @dominion]),
          player = %{
            alive?: true,
            position: crypt.wake,
            hit_radius: 0.5,
            level: Map.get(creature.entity, :level) || 10,
            faction: faction
          },
          Zone.CreatureCombat.aggro_target(creature, %{1 => player}, creature.entity.position) == 1,
          do: {world_id, crypt.prop, creature.entity.creature_id, faction, round(flat(creature.entity.position, crypt.wake))}

    assert attackers == [], inspect(Enum.uniq(attackers), limit: :infinity, pretty: true)
  end

  defp faction(:exile), do: @exile
  defp faction(:dominion), do: @dominion

  defp flat(a, {x, _y, z}) do
    [ax, _, az] = if is_tuple(a), do: Tuple.to_list(a), else: a
    :math.sqrt((ax - x) ** 2 + (az - z) ** 2)
  end

  test "a player wakes beside the structure, looking away from it" do
    crypts = HoloCrypt.map_crypts() |> Map.values() |> List.flatten()
    assert length(crypts) > 150

    for %{position: {x, y, z}, wake: {wx, wy, wz}, yaw: yaw} = crypt <- crypts do
      flat = :math.sqrt((wx - x) ** 2 + (wz - z) ** 2)
      assert flat > 1.9 and flat < 3.6 and abs(wy - y) < 2.0, inspect(crypt)
      # (a unit's forward is -Z at yaw 0)
      assert_in_delta -:math.sin(yaw) * (wx - x) - :math.cos(yaw) * (wz - z), flat, 0.05
    end
  end

  test "a terminal stands in only where the player's region has no Holo-Crypt for their side" do
    exiles = %{position: {100.0, 0.0, 0.0}, wake: {102.5, 0.0, 0.0}, yaw: 1.0, side: :exile, zone_id: 13}
    terminal = %{world_id: 51, position: {5.0, 0.0, 0.0}, yaw: 0.0, faction: 0, name: "Near Terminal", zone_id: 13}
    ctx = %{world_id: 51, position: {0.0, 0.0, 0.0}, crypts: [exiles], terminals: [terminal], player_zone: 13}

    assert {:ok, %{position: {102.5, +0.0, +0.0}, rotation: {1.0, _, _}}, "the Holo-Crypt"} =
             HoloCrypt.open_world(Map.put(ctx, :faction_id, @exile))

    assert {:ok, _, "the Holo-Crypt at Near Terminal"} =
             HoloCrypt.open_world(Map.put(ctx, :faction_id, @dominion))
  end

  describe "a capital" do
    # Spaceport Alpha's middle, and the Exiles' Spaceport Horizon side of Thayd by its terminal
    @illium {-3362.0, -891.0, -800.0}
    @illium_region 2191
    @thayd_region 122

    test "a Dominion player who dies in Illium wakes at its terminal: the client's map has no Holo-Crypt there" do
      ctx = %{world_id: 22, position: @illium, faction_id: @dominion, player_zone: @illium_region}
      assert {:ok, %{position: at}, "the Holo-Crypt at Illium"} = HoloCrypt.open_world(ctx)
      assert distance(at, @illium) < 150.0
    end

    @tag :zone_map
    test "an Exile who dies in Illium does not wake in it" do
      at = wake(22, @illium, @exile, @illium_region)
      assert distance(at, @illium) > 1_000.0
    end

    @tag :zone_map
    test "a Dominion player who dies in Thayd does not wake in it, and an Exile does" do
      %{position: thayd} = BezgelorWorld.BindPoint.get(21)
      assert distance(wake(51, thayd, @exile, @thayd_region), thayd) < 600.0
      assert distance(wake(51, thayd, @dominion, @thayd_region), thayd) > 1_000.0
    end
  end

  @tag :zone_map
  test "in a region of one side no Holo-Crypt serves the other" do
    # {world, region, its side}: by their terminals, and the starting zones by their camps
    for {world_id, region, side} <- [
          {22, 483, :dominion},
          {22, 37, :dominion},
          {870, 622, :dominion},
          {1387, 1304, :dominion},
          {51, 13, :exile},
          {51, 248, :exile},
          {51, 29, :exile},
          {51, 122, :exile},
          {426, 35, :exile},
          {990, 1414, :exile}
        ] do
      here = Enum.filter(HoloCrypt.map_crypts()[world_id], &(region(&1.zone_id) == region))
      assert here != [], "#{region}"
      assert Enum.all?(here, &(&1.side == side)), inspect({region, here})
    end
  end

  defp region(nil), do: nil

  defp region(zone) do
    case Store.get(:zones, zone) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 -> region(parent)
      _ -> zone
    end
  end
end
