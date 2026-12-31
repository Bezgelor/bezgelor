defmodule BezgelorWorld.BindPointTest do
  @moduledoc "Bind points from BindPoint.tbl, Creature2.bindPointId and NexusForever's BindPoint entity spawns."
  use ExUnit.Case, async: true

  alias BezgelorWorld.{BindPoint, Recall}

  test "every BindPoint.tbl row is listed, those with a known place located" do
    rows = BindPoint.rows()
    assert length(rows) == 62
    located = Enum.filter(rows, & &1.located?)
    assert length(located) == map_size(BindPoint.all())
    assert length(located) > 30
  end

  test "Gallow's Transmat Terminal" do
    assert %{
             id: 6,
             creature_id: 10_483,
             world_id: 51,
             zone_id: 21,
             name: "Gallow",
             faction: 1,
             position: {4136.58, -1058.25, -4088.81}
           } = BindPoint.get(6)
  end

  test "Thayd's Transmat Terminal" do
    assert %{id: 21, world_id: 51, zone_id: 122, name: "Thayd", faction: 1} = BindPoint.get(21)
  end

  test "Farside's four terminals bind, each where its own unit says, on the map's gate" do
    for {id, creature, name, faction, {x, _, z}, marker} <- [
          {40, 29_787, "Touchdown Site Bravo", 1, {4349.4, -709.6, -5615.4}, 23_043},
          {41, 29_788, "Sovereign's Landing", 2, {4025.8, -722.5, -5275.1}, 23_044},
          {54, 53_949, "Walker's Landing", 1, {5888.1, -496.6, -4846.6}, 42_430},
          {55, 53_950, "Virtue's Landing", 2, {5353.5, -496.6, -4451.4}, 42_431}
        ] do
      assert %{creature_id: ^creature, world_id: 1421, name: ^name, faction: ^faction, position: {px, _, pz}} =
               bind_point = BindPoint.get(id)

      assert_in_delta px, x, 0.1
      assert_in_delta pz, z, 0.1

      # A recall lands on the client's marker beside the terminal.
      {:ok, l} = BezgelorData.Store.get_world_location(marker)
      assert %{world_id: 1421, position: {ax, _, az}} = BindPoint.arrival(bind_point)
      assert_in_delta ax, l.position0, 0.1
      assert_in_delta az, l.position2, 0.1

      # The unit takes the place of the gate the map draws.
      assert %{active_prop_id: prop} =
               Enum.find(BezgelorWorld.PropBindings.all()[1421], &(&1.creature_id == creature))

      assert prop > 0
    end
  end

  test "a creature's bind point is Creature2.bindPointId" do
    assert BindPoint.for_creature(10_483) == 6
    assert BindPoint.for_creature(20_897) == 21
    assert BindPoint.for_creature(24_491) == nil
    assert BindPoint.for_creature(nil) == nil
  end

  test "the faction decides who can bind (0 anyone, 1 Exile, 2 Dominion)" do
    exile = 167
    dominion = 166
    assert BindPoint.faction_allowed?(%{faction: 0}, dominion)
    assert BindPoint.faction_allowed?(%{faction: 1}, exile)
    refute BindPoint.faction_allowed?(%{faction: 1}, dominion)
    assert BindPoint.faction_allowed?(%{faction: 2}, dominion)
    refute BindPoint.faction_allowed?(%{faction: 2}, exile)
  end

  describe "match_by_name/3" do
    @exile 167
    @dominion 166

    defp terminal(id, name, faction \\ 0),
      do: %{
        id: id,
        name: name,
        faction: faction,
        world_id: 51,
        zone_id: 0,
        position: {0.0, 0.0, 0.0},
        yaw: 0.0,
        creature_id: id
      }

    test "an exact name wins over a prefix and a substring" do
      terminals = [
        terminal(1, "Thayd"),
        terminal(2, "Thayd Station"),
        terminal(3, "Greater Thayd")
      ]

      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "thayd", @exile)
      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "Thayd", @exile)
    end

    test "a unique prefix, with the name's spaces and any case" do
      terminals = [terminal(1, "Tempest Refuge"), terminal(2, "Thayd")]
      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "tempest re", @exile)
      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "TEMPEST", @exile)
    end

    test "a substring that is neither exact nor a prefix" do
      terminals = [terminal(1, "Tempest Refuge"), terminal(2, "Thayd")]
      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "refuge", @exile)
    end

    test "several matches name all of them, by id" do
      terminals = [terminal(2, "Thayd Station"), terminal(1, "Thayd Valley")]

      assert {:several, [%{id: 1}, %{id: 2}]} =
               BindPoint.match_by_name(terminals, "thayd", @exile)
    end

    test "the faction splits a shared name" do
      terminals = [terminal(1, "Fort Glory", 2), terminal(2, "Fort Glory", 1)]
      assert {:ok, %{id: 1}} = BindPoint.match_by_name(terminals, "Fort Glory", @dominion)
      assert {:ok, %{id: 2}} = BindPoint.match_by_name(terminals, "Fort Glory", @exile)
      # a faction 0 terminal is open to both, and so loses to a faction-specific one only on ties
      assert {:ok, %{id: 3}} =
               BindPoint.match_by_name(
                 terminals ++ [terminal(3, "Fort Glory", 0)],
                 "Fort Glory",
                 0
               )
    end

    test "nothing matches" do
      terminals = [terminal(1, "Thayd")]
      assert :none = BindPoint.match_by_name(terminals, "nowhere", @exile)
    end
  end

  test "find_by_name/2 over the real terminals" do
    assert {:ok, %{name: "Thayd"}} = BindPoint.find_by_name("thayd", 167)
    assert {:several, terminals} = BindPoint.find_by_name("Fort", 0)
    assert Enum.all?(terminals, &String.starts_with?(&1.name, "Fort"))
    assert :none = BindPoint.find_by_name("Not A Terminal", 167)
  end

  describe "arrival" do
    test "Skywatch: the WorldLocation2 row beside the terminal, on its platform, not the terminal's foot" do
      bind_point = BindPoint.get(18)
      assert %{kind: :location, id: 1731} = bind_point.spot
      arrival = BindPoint.arrival(bind_point)
      {_x, y, _z} = bind_point.position
      {ax, ay, az} = arrival.position

      assert arrival.world_id == 51
      assert_in_delta ax, 5774.64, 0.01
      assert_in_delta az, -2559.21, 0.01
      # The terminal's own y left the player half inside the platform.
      assert_in_delta ay - y, 0.99, 0.01
      # The row's facing.
      assert {yaw, _, _} = arrival.rotation
      assert_in_delta yaw, 2.46, 0.01
    end

    test "Gallow: the row 5 m from the terminal, 1.4 m above its foot, in its zone" do
      bind_point = BindPoint.get(6)
      arrival = BindPoint.arrival(bind_point)
      {_x, y, _z} = bind_point.position
      {_ax, ay, _az} = arrival.position

      assert %{kind: :location, id: 1726} = bind_point.spot
      assert arrival.world_id == 51
      assert arrival.zone_id == 21
      assert_in_delta ay - y, 1.41, 0.01
    end

    test "34 terminals have a row beside them, 5 only one on the terminal, 9 none" do
      kinds = BindPoint.all() |> Map.values() |> Enum.frequencies_by(&(&1.spot && &1.spot.kind))
      assert kinds == %{nil => 9, location: 34, height: 5}
    end

    test "every located terminal arrives above its foot" do
      for {_id, bp} <- BindPoint.all() do
        {_, y, _} = bp.position
        {_, ay, _} = BindPoint.arrival(bp).position
        assert ay - y >= 0.5, "#{bp.name}: #{ay - y}"
      end
    end

    test "no row beside the terminal: 3 units in front, 1.5 above its foot, facing the same way" do
      bind_point = %{id: 1, world_id: 51, zone_id: 7, position: {10.0, 5.0, 20.0}, yaw: 0.0, spot: nil}
      arrival = BindPoint.arrival(bind_point)
      assert arrival.position == {10.0, 6.5, 23.0}
      assert arrival.rotation == {0.0, 0.0, 0.0}
      assert arrival.zone_id == 7
    end

    test "only a row on the terminal itself: in front of the terminal at that row's height plus a margin" do
      bind_point = %{id: 1, world_id: 51, zone_id: 7, position: {10.0, 5.0, 20.0}, yaw: 0.0, spot: %{kind: :height, id: 9, y: 6.3}}
      {_, ay, az} = BindPoint.arrival(bind_point).position
      assert_in_delta ay, 6.8, 1.0e-6
      assert_in_delta az, 23.0, 1.0e-6
    end
  end

  describe "spot/3" do
    defp wl(id, {x, y, z}, extra \\ %{}) do
      Map.merge(
        %{id: id, worldId: 51, worldZoneId: 3, radius: 1.0, position0: x, position1: y, position2: z, facing0: 0.0, facing1: 0.0, facing2: 0.0, facing3: 1.0},
        extra
      )
    end

    test "picks the row nearest 4 m among those 1.5 to 7 m away and 0.5 to 2 m above" do
      rows = [
        wl(1, {6.0, 1.0, 0.0}),
        wl(2, {4.0, 1.0, 0.0}),
        # too high, too wide, another world, too far, too low
        wl(3, {4.1, 5.0, 0.0}),
        wl(4, {4.1, 1.0, 0.0}, %{radius: 50.0}),
        wl(5, {4.1, 1.0, 0.0}, %{worldId: 22}),
        wl(6, {9.0, 1.0, 0.0}),
        wl(7, {4.1, 0.1, 0.0})
      ]

      assert %{kind: :location, id: 2, position: {4.0, 1.0, +0.0}, rotation: nil, zone_id: 3} =
               BindPoint.spot(51, {0.0, 0.0, 0.0}, rows)
    end

    test "a row on the terminal gives only its height; nothing near gives nil" do
      assert %{kind: :height, id: 8, y: 1.3} = BindPoint.spot(51, {0.0, 0.0, 0.0}, [wl(8, {0.5, 1.3, 0.0})])
      assert BindPoint.spot(51, {0.0, 0.0, 0.0}, [wl(6, {9.0, 1.0, 0.0})]) == nil
    end
  end

  describe "the Recall cooldown" do
    test "20 minutes (SpellCoolDown 168)" do
      assert Recall.cooldown_ms() == 1_200_000
    end

    test "a running cooldown is carried to login for the recall spells that share it" do
      now = ~U[2026-10-11 12:00:00Z]
      ready = DateTime.add(now, 90, :second)

      assert %{8568 => 90_000, 49881 => 90_000} =
               Recall.persisted_cooldowns(%{recall_ready_at: ready}, now)

      assert %{} == Recall.persisted_cooldowns(%{recall_ready_at: now}, now)
      assert %{} == Recall.persisted_cooldowns(%{recall_ready_at: nil}, now)
      assert %{} == Recall.persisted_cooldowns(%{}, now)
    end

    test "the spells the client casts are GameFormula 971 and 972" do
      {:ok, f971} = BezgelorData.Store.get_game_formula(971)
      {:ok, f972} = BezgelorData.Store.get_game_formula(972)
      assert Recall.spell_bind() == f971.dataint0
      assert Recall.spell_house() == f972.dataint0
    end
  end

  test "recall to a house has a hook that answers no residence until housing sets it" do
    assert {:error, :no_residence} = Recall.house_destination(1)
  end
end
