defmodule BezgelorWorld.Housing.PlugsTest do
  @moduledoc """
  Plugs beyond placement (pure): which plugs are harvest plugs and what their
  nodes are, prices from HousingContributionInfo (money, renown, items by
  tier), upkeep, the neighbour harvest split, the interior test, and the
  decor buffs and the rested bonus.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Housing.{Buffs, Plugs}

  describe "harvest plugs" do
    test "every harvest plug id is a plug of the table named for its kind and tier" do
      names = %{mining: "Mineral Deposit", relic: "Relic Excavation", survivalist: "Thicket", garden: "Garden"}

      for id <- Plugs.harvest_plug_ids() do
        {kind, tier} = Plugs.harvest(id)
        name = Data.name(Data.plug(id))
        assert String.contains?(name, names[kind]), "plug #{id} is #{name}, not #{kind}"

        if tier < 5,
          do: assert(String.contains?(name, "Tier #{tier}"), "plug #{id} (#{name}) is not tier #{tier}"),
          else: assert(String.contains?(name, "Elite"), "plug #{id} (#{name}) is not the elite one")
      end
    end

    test "a plug that is not a harvest plug has no kind" do
      assert Plugs.harvest(4) == nil
      assert Plugs.harvest(531) == nil
      assert Plugs.harvest(25) == {:mining, 1}
      assert Plugs.harvest(%{id: 519}) == {:garden, 5}
    end

    test "the nodes are harvest creatures of the plug's tradeskill and tier" do
      for id <- Plugs.harvest_plug_ids(), {kind, tier} = Plugs.harvest(id), kind != :garden do
        spawns = Plugs.node_spawns(7, 2, id, {1500.0, -700.0, 1300.0})
        assert length(spawns) == 4

        for s <- spawns do
          assert s.entity_type == 5
          assert s.housing == %{residence_id: 7, plot: 2, plug_id: id, kind: kind, tier: tier}
          assert s.display_info > 0

          node = BezgelorData.Tradeskills.harvest_node(s.creature_id)
          assert node, "creature #{s.creature_id} is no harvest node"

          expected = %{mining: 13, relic: 18, survivalist: 15}[kind]
          assert node.tradeskill_id == expected
          assert node.tier == tier
        end
      end
    end

    # How the client is told of a node of every tier, and of every grown plant: with its Health (stat 0) and
    # Level (stat 10), as every captured node is, or it draws a dead unit lying on the ground; and with its
    # Creature2 faction (Mining Node 876, Tree Node 995, Relic Node 996, Farming Node 994), or no gathering tool
    # is accepted on it (#1020).
    test "every tier's nodes and every grown plant are sent alive and with their node faction" do
      node_spawns =
        for id <- Plugs.harvest_plug_ids(), {kind, _tier} = Plugs.harvest(id), kind != :garden,
            do: hd(Plugs.node_spawns(7, 2, id, {1500.0, -700.0, 1300.0}))

      ground = hd(Plugs.node_spawns(7, 2, 8, {1490.0, -714.0, 1488.5}, 1164))

      plants =
        for id <- 1..100, {[_, _, ripe], _} <- [Plugs.plant(id)], do: Plugs.grown_spawn(ground, ripe)

      # 5 tiers of 3 kinds (the second tier 1 relic plug, 66, has the same node).
      assert node_spawns |> Enum.map(& &1.creature_id) |> Enum.uniq() |> length() == 15
      assert plants != []

      for spawn_def <- node_spawns ++ plants do
        cs = BezgelorWorld.Zone.Creatures.new(1229)
        {{:ok, guid}, cs} = BezgelorWorld.Zone.Creatures.spawn_dynamic(cs, spawn_def)
        sent = ServerEntityCreate.from_creature(Map.fetch!(cs.creatures, guid))
        id = spawn_def.creature_id

        assert Enum.any?(sent.stats, &match?({0, _, h} when h >= 1, &1)), "node #{id} is sent without health"
        assert Enum.any?(sent.stats, &match?({10, _, l} when l >= 1, &1)), "node #{id} is sent without a level"
        assert sent.faction1 in [876, 994, 995, 996], "node #{id} is sent with faction #{sent.faction1}"
      end
    end

    test "a garden plug lays a 3 x 2 grid of plant grounds on its socket" do
      spawns = Plugs.node_spawns(7, 2, 8, {1490.0, -714.0, 1488.5}, 1164)
      assert length(spawns) == 6
      assert Enum.all?(spawns, &(&1.entity_type == 35 and &1.creature_id == 5086 and &1.socket_id == 1164))
      xs = spawns |> Enum.map(&hd(&1.position)) |> Enum.uniq() |> Enum.sort()
      assert xs == [1485.0, 1490.0, 1495.0]
    end

    test "the nodes form a ring of 6 m around the anchor" do
      spawns = Plugs.node_spawns(1, 0, 25, {1000.0, -700.0, 2000.0})

      for %{position: [x, y, z]} <- spawns do
        assert y == -700.0
        assert_in_delta :math.sqrt((x - 1000) * (x - 1000) + (z - 2000) * (z - 2000)), 6.0, 0.001
      end

      assert length(Enum.uniq_by(spawns, & &1.position)) == length(spawns)
    end

    test "anchors of the sky plot are the centres of the plots' sockets, around the house" do
      assert {1472.0, y0, 1440.0} = Plugs.anchor(35, 0)
      assert {1456.0, y4, 1488.0} = Plugs.anchor(35, 4)
      assert {1488.0, y5, 1488.0} = Plugs.anchor(35, 5)
      assert_in_delta y0, -715.1, 0.1
      assert y4 == y5
      assert_in_delta y4, -714.75, 0.01
      assert length(Enum.uniq(for i <- 0..6, do: Plugs.anchor(35, i))) == 7

      # The nodes of plots 4 and 5 stay inside their plot (32 m square).
      for {index, plug} <- [{4, 8}, {5, 25}] do
        {ax, ay, az} = Plugs.anchor(35, index)

        for %{position: [x, _, z]} <- Plugs.node_spawns(1, index, plug, {ax, ay, az}) do
          assert abs(x - ax) <= 16 and abs(z - az) <= 16
        end
      end
    end

    test "anchors sit on an arc in front of the entrance, one per plot, and can be overridden" do
      entrance = %{position: {100.0, -50.0, 200.0}, rotation: {0.0, 0.0, 0.0}}
      # (A property without sockets in the tables.)
      anchors = for i <- 0..6, do: Plugs.anchor(9999, i, entrance)
      assert length(Enum.uniq(anchors)) == 7

      for {x, y, z} <- anchors do
        assert y == -50.0
        assert_in_delta :math.sqrt((x - 100) * (x - 100) + (z - 200) * (z - 200)), 14.0, 0.001
      end

      Application.put_env(:bezgelor_world, :housing_plot_anchors, %{{9999, 2} => {1.0, 2.0, 3.0}})
      on_exit(fn -> Application.delete_env(:bezgelor_world, :housing_plot_anchors) end)
      assert Plugs.anchor(9999, 2, entrance) == {1.0, 2.0, 3.0}
      assert Plugs.anchor(9999, 3, entrance) != {1.0, 2.0, 3.0}
      assert Plugs.anchor(35, 2, entrance) != {1.0, 2.0, 3.0}
    end
  end

  # The Crafting Kiosk and the BBQ Pit stand a station unit on their cell's table or grill (#1020, report 1862):
  # the client opens its crafting windows near a unit whose Creature2 tradeSkillIdStation serves the player's
  # tradeskill, and the server's craft check wants that unit.
  describe "crafting stations" do
    test "the Crafting Kiosk holds a station of every tradeskill, the BBQ Pit a Cooking Grill, at every facing" do
      assert Data.name(Data.plug(92)) == "Crafting Kiosk"
      assert Data.name(Data.plug(93)) == "BBQ Pit"

      for facing <- 0..3 do
        assert [%{creature_id: 23_172}] = Enum.filter(Plugs.prop_units(92, facing), &(&1.kind == :station))
        assert [%{kind: :station, creature_id: 6_999}] = Plugs.prop_units(93, facing)
        # BBQ Pit Tier One (internal) draws the same cell.
        assert [%{kind: :station, creature_id: 6_999}] = Plugs.prop_units(5, facing)
      end

      assert BezgelorData.Tradeskills.station(23_172) == :any
      # Cooking (2).
      assert BezgelorData.Tradeskills.station(6_999) == 2
    end

    test "every prop unit stands on a plug world a sold plug draws; every station is a station creature" do
      sold =
        for plug <- Data.plugs(),
            not Plugs.internal?(plug),
            f <- 0..3,
            do: Map.get(plug, :"worldIdPlug0#{f}")

      for world <- Plugs.prop_unit_worlds() do
        assert world in sold, "no sold plug draws world #{world}"
      end

      for plug <- Data.plugs(),
          f <- 0..3,
          %{kind: :station, creature_id: id} <- Plugs.prop_units(plug, f) do
        assert station?(id), "plug #{plug.id}: creature #{id} is no station"
      end

      # The Customization Station's other unit, the stylist, is none.
      refute station?(65_465)
    end

    # A tradeskill's station, or one where runes are made (the Customization Station's).
    defp station?(id) do
      BezgelorData.Tradeskills.station(id) != nil or
        BezgelorWorld.Crafting.station_serves?(id, %{
          tradeSkillId: BezgelorData.Tradeskills.id(:runecrafting)
        })
    end

    test "harvest plugs, the Large Crafting Station placeholder and unknown plugs have none" do
      assert Plugs.prop_units(25, 2) == []
      # The Large Crafting Station (internal) names only the build-animation and sign cells.
      for facing <- 0..3, do: assert(Plugs.prop_units(228, facing) == [])
      assert Plugs.prop_units(999_999, 2) == []
      assert Plugs.prop_units(92, 4) == []
      assert Plugs.prop_unit_spawns(7, 2, 25, 2, {0.0, 0.0, 0.0}) == []
    end

    test "the unit stands on the prop (the plot's centre plus the cell's offset), invisible, sent as a city station" do
      assert [s, _vendbot] = Plugs.prop_unit_spawns(7, 3, 92, 2, {1456.0, -714.75, 1488.0})
      assert %{entity_type: 10, creature_id: 23_172, display_info: 21_780, plain: true} = s
      assert s.housing == %{residence_id: 7, plot: 3, plug_id: 92, kind: :station}
      [x, y, z] = s.position
      assert_in_delta x, 1458.09, 0.001
      assert y == -714.75
      assert_in_delta z, 1490.71, 0.001
      assert {yaw, +0.0, +0.0} = s.rotation
      assert_in_delta yaw, 0.491, 0.001

      assert [grill] = Plugs.prop_unit_spawns(7, 4, 93, 0, {1456.0, -714.75, 1488.0})
      assert %{creature_id: 6_999, position: [gx, _, gz]} = grill
      assert_in_delta gx, 1456.89, 0.001
      assert_in_delta gz, 1490.73, 0.001

      # As the cities' Crafting Stations: a Simple object (10) of the creature's faction (219), here drawn invisible.
      for spawn_def <- [s, grill] do
        cs = BezgelorWorld.Zone.Creatures.new(1229)
        {{:ok, guid}, cs} = BezgelorWorld.Zone.Creatures.spawn_dynamic(cs, spawn_def)
        sent = ServerEntityCreate.from_creature(Map.fetch!(cs.creatures, guid))
        assert %{entity_type: 10, display_info: 21_780, faction1: 219} = sent
        assert sent.creature_id == spawn_def.creature_id
      end
    end
  end

  # The turret's and the dummy's places come from an archived fan database's records of the original game, whole metres
  # in the world (docs/research/2026-12-23-housing-useful-plugs.md): `{plug, creature, x range, z range}` from the
  # plot's centre. The vendor's and the bank's records are inside the machine and the vault, where a client does not
  # offer them: theirs is the ground in front of the machine and at the right edge of the vault's door. The kiosk's
  # vendbot is recorded at 3..4, -3, its machine, whose front is at x 3.4 towards the plot's middle: it stands before it.
  describe "the Crafting Kiosk's vending machine, the Vending Machine, the Storage Unit and the Training Grounds" do
    @places [
      {92, "Crafting Kiosk", 67_549, 2..3, -3..-2//1},
      {206, "Vending Machine", 39_021, 0..1, 2..3},
      {351, "Storage Unit", 42_328, 1..2, 1..2},
      {351, "Storage Unit", 42_351, 10..11, 1..2},
      {91, "Training Grounds", 50_715, -7..-6, 6..7}
    ]

    test "each unit stands in its place, at every facing" do
      for {plug, name, creature, xs, zs} <- @places, facing <- 0..3 do
        assert Data.name(Data.plug(plug)) == name
        spawns = Plugs.prop_unit_spawns(7, 3, plug, facing, {1456.0, -714.75, 1488.0}, 50)
        assert %{position: [x, y, z]} = Enum.find(spawns, &(&1.creature_id == creature))
        assert x - 1456.0 >= xs.first and x - 1456.0 <= xs.last, "#{name}: #{creature} at x #{x - 1456.0}"
        assert z - 1488.0 >= zs.first and z - 1488.0 <= zs.last, "#{name}: #{creature} at z #{z - 1488.0}"
        # On the plot: nothing under its ground nor up in the air.
        assert y + 714.75 >= 0.0 and y + 714.75 <= 1.0
      end

      assert length(Plugs.prop_units(351, 0)) == 2
      assert length(Plugs.prop_units(92, 0)) == 2
    end

    # The bank's own display (21526) is the invisible man at twice his size: in a client the bank icon, which hangs
    # over the unit's head, was over the vault's roof.
    test "the bank's icon hangs at a person's height beside the door" do
      %{offset: {_, y, _}, display_info: display} = Enum.find(Plugs.prop_units(351, 0), &(&1.kind == :bank))
      assert {_hit_radius, 1.0} = BezgelorData.Store.get_display_hit_radius(display)
      assert y < 0.5
    end

    test "each is sent as its Creature2 is made, friendly, but for the dummy" do
      for {plug, _name, creature, _, _} <- @places do
        {:ok, row} = BezgelorData.Store.get_creature_full(creature)
        [spawn_def] = for s <- Plugs.prop_unit_spawns(7, 3, plug, 0, {0.0, 0.0, 0.0}, 50), s.creature_id == creature, do: s
        assert spawn_def.entity_type == row."CreationTypeEnum"

        {{:ok, guid}, cs} = BezgelorWorld.Zone.Creatures.spawn_dynamic(BezgelorWorld.Zone.Creatures.new(1229), spawn_def)
        sent = ServerEntityCreate.from_creature(Map.fetch!(cs.creatures, guid))
        assert sent.faction1 == if(creature == 50_715, do: 1277, else: 219)
      end
    end

    # The unit's own display is the machine's model, which the cell draws already.
    test "the kiosk's vendbot is drawn invisible, over the machine of its cell" do
      assert %{display_info: 21_780} = Enum.find(Plugs.prop_units(92, 0), &(&1.kind == :vendor))
    end

    test "the machine sells its own stock, the storage is a bank, the turret talks" do
      assert {:ok, %{items: items}} = BezgelorWorld.Vendor.stock(39_021)
      assert length(items) == 14
      assert BezgelorWorld.Bank.banker?(42_328)
      assert {:ok, %{gossipSetId: set}} = BezgelorData.Store.get_creature_full(42_351)
      assert length(BezgelorData.Store.get_gossip_entries_for_set(set)) == 8
    end
  end

  describe "prices" do
    test "a mineral deposit costs one Money row of 10,000 copper; the vendor lists it" do
      plug = Data.plug(25)
      assert [%{kind: :money, requirement: 10_000, slot: 0}] = Plugs.cost(plug)
      assert Plugs.money(plug) == [{1, 10_000}]
      assert Plugs.list_price(plug) == 10_000
      assert {:ok, %{money: %{1 => 10_000}, items: %{}}} = Plugs.charges(Plugs.cost(plug), nil)
    end

    test "the upgrade tiers and house plugs are priced from the table too" do
      assert [%{kind: :item}] = Plugs.cost(Data.plug(26))
      # Water Well: one item of the first tier
      assert [%{kind: :item, requirement: 1, items: [{20_747, 1}]}] = Plugs.cost(Data.plug(4))
      assert Plugs.list_price(Data.plug(4)) == 0

      houses = for id <- [80, 530], do: Plugs.list_price(Data.plug(id))
      assert Enum.all?(houses, &(&1 > 0))
    end

    test "an item slot is paid with the tier counts the client sent, by points" do
      # contribution 2: requirement 100, tiers 14700..14704 worth 1..5 points
      slot = %{slot: 0, contribution_id: 2, kind: :item, requirement: 100, items: [{14_700, 1}, {14_701, 2}, {14_702, 3}, {14_703, 4}, {14_704, 5}]}

      assert {:ok, %{items: %{14_704 => 20}}} = Plugs.charges([slot], [[0, 0, 0, 0, 20]])
      assert {:ok, %{items: %{14_700 => 40, 14_703 => 15}}} = Plugs.charges([slot], [[40, 0, 0, 15, 0]])
      assert {:error, :short} = Plugs.charges([slot], [[10, 0, 0, 0, 0]])
      # nothing sent: the first tier, enough of it
      assert {:ok, %{items: %{14_700 => 100}}} = Plugs.charges([slot], nil)
      assert {:ok, %{items: %{14_700 => 100}}} = Plugs.charges([slot], [[0, 0, 0, 0, 0]])
    end

    test "renown rows are paid in renown, war coins refuse" do
      assert {:ok, %{money: %{2 => 100}}} = Plugs.charges([%{slot: 0, contribution_id: 1, kind: :renown, requirement: 100, items: []}], nil)
      assert {:error, :war_coins} = Plugs.charges([%{slot: 0, contribution_id: 1, kind: :war_coins, requirement: 5, items: []}], nil)
    end

    test "money rows of several slots add up" do
      slots = [
        %{slot: 0, contribution_id: 1, kind: :money, requirement: 100, items: []},
        %{slot: 1, contribution_id: 2, kind: :money, requirement: 50, items: []}
      ]

      assert {:ok, %{money: %{1 => 150}}} = Plugs.charges(slots, nil)
    end
  end

  describe "upkeep" do
    test "mining, relic and thicket plugs decay after their upkeep time; gardens and houses never" do
      for id <- [25, 28, 100, 517] do
        assert %{seconds: 2_592_000} = Plugs.upkeep(Data.plug(id)), "plug #{id}"
        assert [_ | _] = Plugs.upkeep_cost(Data.plug(id))
      end

      for id <- [8, 4, 80, 531], do: assert(Plugs.upkeep(Data.plug(id)) == nil, "plug #{id}")
    end

    test "the period can be overridden" do
      Application.put_env(:bezgelor_world, :housing_upkeep_seconds, 5)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :housing_upkeep_seconds) end)
      assert %{seconds: 5} = Plugs.upkeep(Data.plug(25))
    end
  end

  describe "the neighbour split" do
    test "the owner's share per setting" do
      assert Enum.map(0..4, &Plugs.owner_share(:harvest, &1)) == [100, 75, 50, 25, 0]
      assert Plugs.owner_share(:garden, 5) == :forbidden
      assert Plugs.owner_share(:harvest, 5) == 100
      assert Plugs.owner_share(:garden, 2) == 50
    end

    test "the owner's part is rounded down per item; the harvester keeps the rest" do
      drops = [
        %{kind: :item, item_id: 81_821, count: 3, quality: 1, source: :harvest},
        %{kind: :item, item_id: 81_822, count: 1, quality: 1, source: :harvest}
      ]

      assert {[%{item_id: 81_821, count: 2}, %{item_id: 81_822, count: 1}], [{81_821, 1}]} = Plugs.split(drops, 50)
      assert {^drops, []} = Plugs.split(drops, 0)
      assert {[], [{81_821, 3}, {81_822, 1}]} = Plugs.split(drops, 100)
      assert {[%{item_id: 81_821, count: 1}, %{item_id: 81_822, count: 1}], [{81_821, 2}]} = Plugs.split(drops, 75)
    end
  end

  describe "decor buffs and the rested bonus" do
    defp residence(decor_infos) do
      %{decor: Map.new(Enum.with_index(decor_infos, 1), fn {{info, type}, i} -> {i, %{decor_info_id: info, decor_type: type}} end)}
    end

    defp buff_decor do
      # decor with an interior buff spell, by spell: {decor info id, spell}
      for d <- Data.decor_list(), s = d.spell4IdInteriorBuff, s > 0 and s < 0xFFFF_FFFF, do: {d.id, s}
    end

    test "the buff spells are 15 housing decor spells of one RestedXpDecorBonus effect: 0.2, 0.4 or 0.6" do
      spells = buff_decor() |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
      assert length(spells) == 15

      for s <- spells do
        assert Enum.any?([0.2, 0.4, 0.6], &(abs(Buffs.value(s) - &1) < 0.001))
        assert Buffs.category(s) in ~w(Comfort Lighting Aroma Ambience Pride)
      end
    end

    test "placed decor gives its spell, crated decor does not, equal spells count once" do
      {d1, s1} = Enum.find(buff_decor(), fn {_, s} -> Buffs.category(s) == "Comfort" end)
      {d2, s2} = Enum.find(buff_decor(), fn {_, s} -> Buffs.category(s) == "Lighting" end)

      assert Buffs.interior_spells(residence([{d1, 4}, {d1, 4}, {d2, 0}])) == [s1]
      assert Buffs.interior_spells(residence([{d1, 4}, {d2, 4}])) == Enum.sort([s1, s2])
      assert Buffs.interior_spells(residence([])) == []
      # Interior wallpaper (type 3) holds a HousingWallpaperInfo id: the decor row of that id
      # (a buff decor) does not count.
      assert Buffs.interior_spells(residence([{d1, 3}])) == []
    end

    test "an interior wallpaper spawns no prop: its id is a wallpaper row, not the decor row of that id" do
      [{info, _creature} | _] =
        for d <- Data.decor_list(),
            c = d.creature2IdActiveProp,
            is_integer(c) and c > 0,
            BezgelorWorld.Housing.Props.display_info(c) != nil,
            do: {d.id, c}

      placed = fn type ->
        decor = %{
          decor_info_id: info,
          decor_type: type,
          position: {0.0, 0.0, 0.0},
          rotation: {0.0, 0.0, 0.0, 1.0}
        }

        %{decor: %{1 => decor}}
      end

      assert map_size(BezgelorWorld.Zone.HousingProps.wanted(placed.(1))) == 1
      assert BezgelorWorld.Zone.HousingProps.wanted(placed.(3)) == %{}
    end

    test "per category only the best counts; categories add up" do
      by_cat = Enum.group_by(buff_decor(), fn {_, s} -> Buffs.category(s) end, &elem(&1, 1))
      comfort = by_cat |> Map.fetch!("Comfort") |> Enum.uniq() |> Enum.sort_by(&Buffs.value/1)
      [small | _] = comfort
      large = List.last(comfort)
      [lighting | _] = by_cat |> Map.fetch!("Lighting") |> Enum.uniq()

      assert_in_delta Buffs.rested_bonus([small]), Buffs.value(small), 0.0001
      assert_in_delta Buffs.rested_bonus([small, large]), Buffs.value(large), 0.0001
      assert_in_delta Buffs.rested_bonus([large, lighting]), Buffs.value(large) + Buffs.value(lighting), 0.0001
      assert Buffs.rested_bonus([]) == 0.0

      assert Buffs.best([small, large, lighting]) == Enum.sort([large, lighting])
      assert Buffs.best([small]) == [small]
    end

    test "every decor's bonus is a buff the player keeps" do
      spells = buff_decor() |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
      assert length(spells) == 15

      for spell <- spells do
        assert Buffs.value(spell) > 0
        assert Enum.all?(BezgelorData.Store.get_spell4_effects(spell), &BezgelorWorld.Spell.AuraEffects.handles?/1), "spell #{spell}"
      end
    end
  end

  test "a sown seed grows into its harvestable plant on the ground" do
    assert Plugs.plant(2) == {[28_673, 28_693, 20_128], 25 * 60_000}
    assert Plugs.stage(1000, 0) == {0, 500}
    assert Plugs.stage(1000, 600) == {1, 400}
    assert Plugs.stage(1000, 1000) == {2, 0}
    assert Plugs.plant(99) == nil

    ground = %{entity_type: 35, creature_id: 5_086, socket_id: 7, health: 135, display_info: 22_418, faction1: 994, faction2: 994,
               position: [1.0, 2.0, 3.0], housing: %{kind: :garden, plot: 1}}

    grown = Plugs.grown_spawn(ground, 20_128)
    assert %{entity_type: 5, creature_id: 20_128, position: [1.0, 2.0, 3.0], housing: %{kind: :plant, plot: 1, ground: ^ground}} = grown
    refute Map.has_key?(grown, :socket_id)
    assert %{entity_type: 0, creature_id: 28_673, housing: %{kind: :growing}} = Plugs.grown_spawn(ground, 28_673, 0)
  end
end
