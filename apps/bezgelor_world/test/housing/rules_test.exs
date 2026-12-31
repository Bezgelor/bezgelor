defmodule BezgelorWorld.Housing.RulesTest do
  @moduledoc """
  Housing's pure rules and residence operations: privacy and relations, decor
  placement validation (bounds, rotation, scale, plots, parents), limits
  (placed, owned, category), remodel options, plug placement, names, and the
  decor operations of `Housing.Residence`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.{Exterior, Names, Residence, Rules}

  # A residence as the zone holds it: 7 plots, no decor.
  defp residence(opts \\ []) do
    plots = Map.new(Rules.default_plots(35), &{&1.index, &1})

    %{
      id: 1,
      owner_id: 100,
      owner_name: "Owner",
      name: "Owner's House",
      property_info_id: 35,
      privacy_level: Keyword.get(opts, :privacy, 0),
      wallpaper_id: 0,
      roof_decor_info_id: 0,
      entryway_decor_info_id: 0,
      door_decor_info_id: 0,
      ground_wallpaper_id: 0,
      music_id: 0,
      sky_wallpaper_id: 0,
      flags: 0,
      resource_sharing: 0,
      garden_sharing: 0,
      plots: plots,
      decor: Keyword.get(opts, :decor, %{}),
      neighbours: Keyword.get(opts, :neighbours, %{})
    }
  end

  defp update(attrs) do
    Map.merge(
      %{
        id: 0,
        decor_info_id: 4,
        decor_type: 4,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.0,
        position: {10.0, -700.0, 20.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        parent_id: 0,
        colour_shift: 0
      },
      Map.new(attrs)
    )
  end

  defp crated(id, info \\ 4), do: %{Residence.new_crated(info) | id: id}

  describe "a new residence" do
    test "the sky plot's seven plots, plot 0 with the Construction Yard in progress (NexusForever)" do
      plots = Rules.default_plots(35)
      assert Enum.map(plots, & &1.index) == [0, 1, 2, 3, 4, 5, 6]
      assert %{plug_item_id: 531, build_state: 4, plot_info_id: 165} = hd(plots)

      assert Enum.all?(
               tl(plots),
               &(&1.plug_item_id == 0 and &1.build_state == 0 and &1.plug_facing == 2)
             )

      assert Rules.default_name("Tester") == "Tester's House"
      assert Data.property_world(35) == 1229
      assert %{world_id: 1229, position: {x, _, _}} = Data.entrance(35)
      assert_in_delta x, 1573.51, 0.01
    end
  end

  describe "privacy" do
    test "levels, flags (ServerHousingBasics) and who may visit" do
      assert Enum.map(0..3, &Rules.privacy_flags/1) == [0, 2, 4, 1]

      for level <- 0..3, do: assert(Rules.may_visit?(level, :owner))
      assert Rules.may_visit?(0, :visitor)
      refute Rules.may_visit?(1, :visitor)
      assert Rules.may_visit?(1, :neighbour)
      assert Rules.may_visit?(1, :roommate)
      refute Rules.may_visit?(2, :neighbour)
      assert Rules.may_visit?(2, :roommate)
      refute Rules.may_visit?(3, :roommate)
    end

    test "relations: owner, roommate, neighbour, visitor; who decorates and manages" do
      r =
        residence(
          neighbours: %{
            5 => %{character_id: 5, permission: 1},
            6 => %{character_id: 6, permission: 0},
            8 => %{character_id: 8, permission: 2}
          }
        )
        |> Map.put(:owner_account_id, 900)

      assert Rules.relation(r, %{id: 100, account_id: 900}) == :owner
      assert Rules.relation(r, %{id: 5, account_id: 901}) == :roommate
      assert Rules.relation(r, %{id: 6, account_id: 901}) == :neighbour
      assert Rules.relation(r, %{id: 7, account_id: 901}) == :visitor
      # The owner's other characters, listed (permission 2) or not.
      assert Rules.relation(r, %{id: 8, account_id: 900}) == :roommate
      assert Rules.relation(r, %{id: 9, account_id: 900}) == :roommate
      # An owner whose account is not known has no other characters.
      assert Rules.relation(%{r | owner_account_id: nil}, %{id: 7, account_id: nil}) == :visitor
      assert Rules.may_decorate?(:roommate)
      assert Rules.may_destroy?(:owner)
      refute Rules.may_destroy?(:roommate)
      refute Rules.may_decorate?(:neighbour)
      assert Rules.may_manage?(:owner)
      refute Rules.may_manage?(:roommate)
      assert Enum.map([:owner, :roommate, :neighbour], &Rules.ownership/1) == [2, 1, 0]
    end
  end

  describe "decor placement" do
    test "a free-placed decor inside the bounds is accepted, its rotation normalized" do
      r = residence()
      info = Data.decor(4)
      assert {:ok, u} = Rules.validate_placement(r, info, update(rotation: {0.0, 2.0, 0.0, 2.0}))
      {_, y, _, w} = u.rotation
      assert_in_delta y, 0.7071, 0.001
      assert_in_delta w, 0.7071, 0.001
    end

    test "outside the bounds, not finite, or a zero rotation: refused" do
      r = residence()
      info = Data.decor(4)
      %{x: bx, y_max: ymax} = Rules.bounds()

      assert {:error, 20} =
               Rules.validate_placement(r, info, update(position: {bx + 1.0, 0.0, 0.0}))

      assert {:error, 20} =
               Rules.validate_placement(r, info, update(position: {0.0, ymax + 1.0, 0.0}))

      assert {:error, 20} =
               Rules.validate_placement(r, info, update(position: {1.0e31, 0.0, 0.0}))

      assert {:error, 24} =
               Rules.validate_placement(r, info, update(rotation: {0.0, 0.0, 0.0, 0.0}))

      assert {:error, 24} = Rules.validate_placement(r, info, update(decor_type: 5))
    end

    test "scale within HousingDecorInfo minScale..maxScale for scaled types; 0 becomes 1.0" do
      r = residence()
      info = Data.decor(4)
      assert info.minScale > 0 and info.maxScale > info.minScale
      assert {:ok, %{scale: 1.0}} = Rules.validate_placement(r, info, update(scale: 0.0))
      assert {:error, 24} = Rules.validate_placement(r, info, update(scale: info.maxScale + 1.0))
      assert {:error, 24} = Rules.validate_placement(r, info, update(scale: info.minScale / 2))
      assert {:error, 24} = Rules.validate_placement(r, info, update(scale: -1.0))
    end

    test "hook and wallpaper decor carry zeros and are kept as sent" do
      r = residence()

      assert {:ok, %{rotation: {+0.0, +0.0, +0.0, +0.0}, scale: +0.0}} =
               Rules.validate_placement(
                 r,
                 Data.decor(4),
                 update(
                   decor_type: 2,
                   rotation: {0.0, 0.0, 0.0, 0.0},
                   scale: 0.0,
                   position: {0.0, 0.0, 0.0}
                 )
               )
    end

    test "plots: one of the residence's or none; a parent must be another decor of the residence" do
      r = residence(decor: %{50 => crated(50)})
      info = Data.decor(4)
      assert {:ok, _} = Rules.validate_placement(r, info, update(plot_index: 3))
      assert {:error, 20} = Rules.validate_placement(r, info, update(plot_index: 99))
      assert {:ok, _} = Rules.validate_placement(r, info, update(id: 51, parent_id: 50))
      assert {:error, 24} = Rules.validate_placement(r, info, update(id: 51, parent_id: 77))
      assert {:error, 24} = Rules.validate_placement(r, info, update(id: 50, parent_id: 50))
    end

    test "limits: placed (GameFormula 1178: 500), owned (GameFormula 1035: 1000), per category" do
      assert Rules.placed_limit(:interior) == 500
      assert Rules.placed_limit(:exterior) == 500
      assert Rules.owned_limit() == 1000

      light = Enum.find(Data.decor_list(), &(&1.housingDecorLimitCategoryId == 2))
      assert Data.category_limit(2) == 40
      placed = List.duplicate(light, 40)
      assert {:error, 22} = Rules.placement_limits(light, placed)
      assert :ok = Rules.placement_limits(light, Enum.take(placed, 39))

      refute Rules.placed_full?(residence(), :interior, 499)
      assert Rules.placed_full?(residence(), :interior, 500)
    end

    test "price: HousingDecorInfo cost and currency" do
      assert {1, 22_500} = Rules.decor_price(Data.decor(4))
      assert Rules.decor_price(%{cost: 0, costCurrencyTypeId: 1}) == nil
    end
  end

  describe "remodel and plugs" do
    test "remodel: decor rows for roof/entryway/door, wallpaper rows with their flag for sky/music/ground" do
      r = residence()

      assert {:ok, %{roof_decor_info_id: 13, door_decor_info_id: 26}, _} =
               Rules.remodel(r, %{roof: 13, door: 26}, nil)

      sky =
        Enum.find(
          BezgelorData.Store.list(:housing_wallpaper_info),
          &(Bitwise.band(&1.flags, 0x40) != 0)
        )

      assert {:ok, %{sky_wallpaper_id: id}, _} = Rules.remodel(r, %{sky: sky.id}, nil)
      assert id == sky.id

      not_music =
        Enum.find(
          BezgelorData.Store.list(:housing_wallpaper_info),
          &(Bitwise.band(&1.flags, 0x100) == 0)
        )

      assert {:error, :invalid_option} = Rules.remodel(r, %{music: not_music.id}, nil)
      assert {:error, :invalid_option} = Rules.remodel(r, %{roof: 999_999}, nil)
      # Unchanged and zero fields change nothing.
      assert {:ok, attrs, []} =
               Rules.remodel(%{r | roof_decor_info_id: 13}, %{roof: 13, wallpaper: 0}, nil)

      assert attrs == %{}
    end

    test "remodel: a bought option is kept; switching back to it, or to the one it replaced, is free (#1534)" do
      [m1, m2 | _] =
        for w <- BezgelorData.Store.list(:housing_wallpaper_info),
            Bitwise.band(w.flags, 0x100) != 0,
            w.cost > 0,
            do: w

      r = residence()
      assert {:ok, a1, [_]} = Rules.remodel(r, %{music: m1.id}, nil)
      assert a1.unlocked_wallpapers == [m1.id]

      r = Map.merge(r, a1)
      assert {:ok, a2, [_]} = Rules.remodel(r, %{music: m2.id}, nil)
      assert Enum.sort(a2.unlocked_wallpapers) == Enum.sort([m1.id, m2.id])

      r = Map.merge(r, a2)
      assert {:ok, %{music_id: id}, []} = Rules.remodel(r, %{music: m1.id}, nil)
      assert id == m1.id

      # A residence that showed a bought option before unlocks were kept keeps it.
      old = %{residence() | music_id: m1.id}
      assert {:ok, a3, [_]} = Rules.remodel(old, %{music: m2.id}, nil)
      assert {:ok, _, []} = Rules.remodel(Map.merge(old, a3), %{music: m1.id}, nil)

      # Roof and door are HousingDecorInfo rows, kept apart from the wallpaper rows.
      decor = Map.put(residence(), :unlocked_decor, [13])
      assert {:ok, a4, [{1, 50}]} = Rules.remodel(decor, %{roof: 13, door: 26}, nil)
      assert Enum.sort(a4.unlocked_decor) == [13, 26]
      refute Map.has_key?(a4, :unlocked_wallpapers)
    end

    test "unlock bits: the residences entry carries each bought row's unlockIndex; a shared index is one unlock (#1534)" do
      rows = BezgelorData.Store.list(:housing_wallpaper_info)

      music =
        Enum.find(
          rows,
          &(Bitwise.band(&1.flags, 0x100) != 0 and &1.cost > 0 and &1.unlockIndex > 0)
        )

      [zero, zero2 | _] = for w <- rows, w.unlockIndex == 0, w.cost > 0, do: w

      r = Map.put(residence(), :unlocked_wallpapers, [music.id, zero.id])
      assert byte_size(Rules.unlock_bits(r)) == 64

      data =
        BezgelorProtocol.ClientOracle.encode(
          BezgelorProtocol.Packets.World.Housing.ServerHousingResidences,
          %BezgelorProtocol.Packets.World.Housing.ServerHousingResidences{
            residences: [Residence.packet_residence(r)]
          }
        )

      # Index 0 is no unlock index: its bit is never sent.
      assert [%{unlocks: [index]}] = BezgelorWorld.HousingDecode.residences(data)
      assert index == music.unlockIndex

      [a, b | _] =
        rows
        |> Enum.filter(&(&1.unlockIndex > 0))
        |> Enum.group_by(& &1.unlockIndex)
        |> Enum.find_value(fn {_i, group} -> if length(group) > 1, do: group end)

      assert Rules.owned?([a.id], :ground, b.id)
      refute Rules.owned?([zero.id], :ground, zero2.id)
      refute Rules.owned?([a.id], :decor, b.id)
      refute Rules.owned?([a.id], :ground, music.id)
    end

    test "unlock index 0 is no index: a 35-credit wall does not own a sky or the 250,000-credit music" do
      # Eight unrelated rows have unlockIndex 0.
      for id <- [1, 5, 53, 54, 55, 131, 188, 189],
          do: assert(%{unlockIndex: 0} = Data.wallpaper(id))

      refute Rules.owned?([1], :wallpaper, 53)
      refute Rules.owned?([53], :sky, 188)
      refute Rules.owned?([53], :music, 189)
      assert Rules.owned?([53], :wallpaper, 53)

      bought = Map.put(residence(), :unlocked_wallpapers, [1, 53, 188, 189])
      assert Rules.unlock_bits(bought) == <<0::512>>

      # After a 35-credit wall, the music is still charged.
      r = Map.put(residence(), :unlocked_wallpapers, [53])
      assert {:ok, %{music_id: 189}, [{1, 250_000}]} = Rules.remodel(r, %{music: 189}, nil)
    end

    test "plugs: houses on the house plot only, FABkits on a plot of their type" do
      plots = Map.new(Rules.default_plots(35), &{&1.index, &1})
      cozy = Data.plug(80)
      small = Data.plug(2)
      large = Data.plug(12)
      assert :ok = Rules.plug_fits?(plots[0], cozy)
      assert {:error, 33} = Rules.plug_fits?(plots[2], cozy)
      assert :ok = Rules.plug_fits?(plots[2], small)
      assert {:error, 33} = Rules.plug_fits?(plots[1], small)
      assert :ok = Rules.plug_fits?(plots[1], large)
      assert Rules.build_ms(cozy) > 0
      refute Rules.vendor_plug?(Data.plug(531))
      assert Rules.vendor_plug?(cozy)
    end

    test "the plug that stands on a plot is not sold for it again" do
      plug = Data.plug(25)
      assert {:error, 33} = Rules.new_plug?(%{plug_item_id: 25}, plug)
      assert :ok = Rules.new_plug?(%{plug_item_id: 0}, plug)
      assert :ok = Rules.new_plug?(%{plug_item_id: 8}, plug)
    end

    test "the house plot's own type is no house: the Granok House (125) isn't sold or placed (#2568)" do
      plots = Map.new(Rules.default_plots(35), &{&1.index, &1})
      granok = Data.plug(125)
      assert granok.housingPlotTypeId == 42

      refute Rules.vendor_plug?(granok)
      assert {:error, 33} = Rules.plug_fits?(plots[0], granok)

      # Nothing of the plot's type, the internal plugs included, goes on it.
      for %{housingPlotTypeId: 42} = plug <- Data.plugs(),
          do: assert({:error, 33} = Rules.plug_fits?(plots[0], plug), "plug #{plug.id} fits")
    end

    test "a stored house that doesn't fit becomes the house it stands for (#2568)" do
      plots = Map.new(Rules.default_plots(35), &{&1.index, &1})

      # The Granok House: the Cozy Granok House, the same worlds and HousingResidenceInfo.
      assert Rules.settled_house_plug(plots[0], 125) == 80
      # Internal type-42 plugs without a house of their own: the Construction Yard.
      assert Rules.settled_house_plug(plots[0], 108) == Rules.construction_yard()

      # What fits stays, and other plots are left alone.
      for plug <- [80, 291, 367, 531, 0], do: assert(Rules.settled_house_plug(plots[0], plug) == plug)
      assert Rules.settled_house_plug(plots[2], 2) == 2
      assert Rules.settled_house_plug(plots[2], 125) == 125
    end

    # The tooltips are the client's ("Level 50+", "Exile Only"), so the test does not repeat our reading of the
    # prerequisites.
    test "a plug asks for the level and the faction its tooltips say" do
      asks =
        for plug <- Data.plugs(), i <- 0..2, tip = tooltip(plug, i), do: {plug, tip}

      levels = for {plug, "Level " <> n} <- asks, do: {plug, n |> Integer.parse() |> elem(0)}
      assert length(levels) > 60
      assert {521, 50} in for({plug, level} <- levels, do: {plug.id, level})

      sides = %{"Exile Only" => 167, "Exiles Only" => 167, "Dominion Only" => 166}
      side = for {plug, tip} <- asks, faction = sides[tip], into: %{}, do: {plug.id, faction}
      assert %{314 => 166, 392 => 167} = side

      for {plug, level} <- levels do
        own = Map.get(side, plug.id, 166)
        unlocked = unlocked(plug)

        allowed? = fn level, faction ->
          Rules.plug_allowed?(plug, player(level, faction, unlocked))
        end

        assert {plug.id, :ok} == {plug.id, allowed?.(level, own)}
        assert {plug.id, {:error, 32}} == {plug.id, allowed?.(level - 1, own)}

        if side[plug.id],
          do: assert({plug.id, {:error, 32}} == {plug.id, allowed?.(level, 333 - own)})
      end

      # No level asked: from the first day.
      for id <- [25, 213, 356],
          do: assert(:ok == Rules.plug_allowed?(Data.plug(id), player(14, 166)))
    end

    test "a plug that is unlocked asks for its achievement; what the server cannot decide does not refuse" do
      # The Haunted House: its unlock item's achievement.
      haunted = Data.plug(524)
      assert {:error, 32} = Rules.plug_allowed?(haunted, player(50, 166))
      assert :ok = Rules.plug_allowed?(haunted, player(50, 166, [6894]))

      # The Osun House, the last reward of the sixth tier of the Cosmic Rewards: its achievement and that tier's points.
      osun = Data.plug(543)
      points = &Map.merge(&1, %{type: :player, cosmic_points: &2})
      assert {:error, 32} = Rules.plug_allowed?(osun, points.(player(50, 166), 300_000))
      assert {:error, 32} = Rules.plug_allowed?(osun, points.(player(50, 166, [6752]), 299_999))
      assert :ok = Rules.plug_allowed?(osun, points.(player(50, 166, [6752]), 300_000))

      # A warplot plug asks for a rating of the warparty, which the server does not keep.
      assert :ok = Rules.plug_allowed?(Data.plug(450), player(50, 166))
    end

    defp player(level, faction, achievements \\ []) do
      %{level: level, faction_id: faction}
      |> BezgelorWorld.Spell.Unit.player_facts(%{achievements: MapSet.new(achievements)})
    end

    defp tooltip(plug, i),
      do: BezgelorData.Names.text(Map.get(plug, :"localizedTextIdPrereqTooltip0#{i}"))

    # The achievement a plug's unlock asks for, or none.
    defp unlocked(%{prerequisiteIdUnlock: id}) when id > 0 do
      case BezgelorData.Store.get_prerequisite(id) do
        {:ok, %{prerequisiteTypeId0: 7, objectId0: achievement}} -> [achievement]
        _ -> []
      end
    end

    defp unlocked(_plug), do: []

    test "names: 3-24 characters, no edge or double spaces (HousingResidenceName)" do
      assert {:ok, "Sky Hut"} = Names.validate("Sky Hut")
      assert {:error, 47} = Names.validate("ab")
      assert {:error, 47} = Names.validate(String.duplicate("a", 25))
      assert {:error, 47} = Names.validate(" Sky")
      assert {:error, 47} = Names.validate("Sky  Hut")
    end
  end

  describe "residence decor operations" do
    test "buy into the crate, buy placed, refused unknown or over the owned limit" do
      r = residence()

      assert {:ok, %{decor_type: 0, decor_info_id: 4}, {1, 22_500}} =
               Residence.create_decor(r, update(decor_type: 0))

      assert {:ok, %{decor_type: 4, position: {10.0, -700.0, 20.0}}, _} =
               Residence.create_decor(r, update([]))

      assert {:error, 31} = Residence.create_decor(r, update(decor_info_id: 9_999_999))
      full = residence(decor: Map.new(1..1000, &{&1, crated(&1)}))
      assert {:error, 45} = Residence.create_decor(full, update(decor_type: 0))
    end

    test "only the decor of the vendor's catalogue is bought (HousingDecorInfo flag 0x1 hides a row)" do
      {hidden, sold} = Enum.split_with(Data.decor_list(), &(Bitwise.band(&1.flags, 1) == 1))
      assert hidden != [] and sold != []
      buy = &Residence.create_decor(residence(), update(decor_type: 0, decor_info_id: &1.id))

      bought = for d <- hidden, not match?({:error, 31}, buy.(d)), do: d.id
      assert bought == [], "#{length(bought)} of #{length(hidden)} rows the vendor hides are bought"

      refused = for d <- sold, not match?({:ok, _, _}, buy.(d)), do: d.id
      assert refused == [], "#{length(refused)} of #{length(sold)} rows the vendor lists are refused"
    end

    test "decor linked to one that is gone is on its own, where it was, and can be moved" do
      place = %{decor_type: 4, scale: 1.0, position: {10.0, -700.0, 20.0}, rotation: {0.0, 0.0, 0.0, 1.0}}
      linked = crated(2) |> Map.merge(place) |> Map.put(:parent_id, 1)
      r = residence(decor: %{1 => Map.merge(crated(1), place), 2 => linked})
      assert {^r, []} = Residence.unlink_orphans(r)

      {:ok, destroyed} = Residence.delete_decor(r, 1)
      {:ok, crated, _} = Residence.crate_decor(r, 1)

      for gone <- [destroyed, crated] do
        assert {freed, [%{id: 2, parent_id: 0}]} = Residence.unlink_orphans(gone)
        assert freed.decor[2] == %{linked | parent_id: 0}
        assert {:ok, _, _} = Residence.change_decor(freed, update(id: 2, position: {11.0, -700.0, 20.0}))
      end
    end

    test "change: crate to world, move, back to the crate; unknown decor refused" do
      r = residence(decor: %{7 => crated(7)})

      assert {:ok, r, %{decor_type: 4, position: {10.0, -700.0, 20.0}}} =
               Residence.change_decor(r, update(id: 7))

      assert [%{id: 7}] = Residence.placed(r)

      assert {:ok, r, %{position: {11.0, -700.0, 20.0}}} =
               Residence.change_decor(r, update(id: 7, position: {11.0, -700.0, 20.0}))

      assert {:error, 20} = Residence.change_decor(r, update(id: 7, position: {5000.0, 0.0, 0.0}))

      assert {:ok, r, %{decor_type: 0, scale: +0.0, plot_index: 0x7FFF_FFFF}} =
               Residence.change_decor(r, update(id: 7, decor_type: 0))

      assert [%{id: 7}] = Residence.crated(r)
      assert {:error, 31} = Residence.change_decor(r, update(id: 8))
    end

    test "placing from the crate counts against the placed limit" do
      # 500 inside (the default update below is 700 under the plot's ground).
      decor =
        Map.new(1..500, &{&1, %{crated(&1) | decor_type: 4, position: {0.0, -700.0, 0.0}}})
        |> Map.put(501, crated(501))

      r = residence(decor: decor)
      assert {:error, 22} = Residence.change_decor(r, update(id: 501))
      # Moving an already placed one is fine.
      assert {:ok, _, _} = Residence.change_decor(r, update(id: 1, position: {1.0, -700.0, 1.0}))
    end

    test "interior wallpaper counts toward no decor limit: its id is a HousingWallpaperInfo row" do
      # Interior wallpaper 85 has the id of a light (HousingDecorInfo 85, limit category 2: 40).
      assert Data.wallpaper(85)
      assert %{housingDecorLimitCategoryId: 2} = Data.decor(85)
      assert Data.category_limit(2) == 40

      lights = Map.new(1..39, &{&1, %{crated(&1, 85) | decor_type: 4}})
      wall = %{crated(40, 85) | decor_type: 3, hook_index: 1}
      # (The vendor does not sell the light: it comes out of the crate.)
      decor = Map.merge(lights, %{40 => wall, 41 => crated(41, 85)})

      assert {:ok, _, %{decor_type: 4, decor_info_id: 85}} =
               Residence.change_decor(residence(decor: decor), update(id: 41, decor_info_id: 85))

      full = residence(decor: %{decor | 40 => %{wall | decor_type: 4, hook_index: 0}})
      assert {:error, 22} = Residence.change_decor(full, update(id: 41, decor_info_id: 85))
    end

    test "delete, crate all, interior wallpaper slots" do
      r = residence(decor: %{1 => %{crated(1) | decor_type: 4}, 2 => crated(2)})
      assert {:ok, r2} = Residence.delete_decor(r, 2)
      refute Map.has_key?(r2.decor, 2)
      assert {:error, 31} = Residence.delete_decor(r2, 2)
      {r3, crated} = Residence.crate_all(r)
      assert [%{id: 1, decor_type: 0}] = crated
      assert Residence.placed(r3) == []

      wall = %{crated(9) | decor_type: 3, hook_index: 2, zone_id: 412}
      r = residence(decor: %{9 => wall})
      assert {^r, []} = Residence.crate_all(r)

      assert {:ok, r2, [9], %{decor_type: 3, hook_index: 2, decor_info_id: 4}, _} =
               Residence.set_wallpaper(r, 412, 2, 4)

      refute Map.has_key?(r2.decor, 9)
      assert {:ok, _, [9], nil, nil} = Residence.set_wallpaper(r, 412, 2, 5)
      assert {:error, 24} = Residence.set_wallpaper(r, 412, 7, 4)
      # The id is a HousingWallpaperInfo row with an interior flag, priced by its cost
      # (4 "Chua Gears": 1250 renown), not the HousingDecorInfo row of the same id (a roof).
      assert {:ok, _, _, _, {2, 1250}} = Residence.set_wallpaper(r, 412, 2, 4)
      assert {:error, 31} = Residence.set_wallpaper(r, 412, 2, 93), "a sky is not interior wallpaper"

      assert {:error, 31} = Residence.set_wallpaper(r, 412, 2, 30),
             "exterior walls are not interior wallpaper"
    end

    test "an interior option is one room's: the same slot of another room keeps its own" do
      option = fn id, zone -> %{crated(id) | decor_type: 3, hook_index: 2, zone_id: zone} end
      r = residence(decor: %{1 => option.(1, 412), 2 => option.(2, 434)})

      assert {:ok, r2, [1], %{zone_id: 412, hook_index: 2, decor_info_id: 4}, _} =
               Residence.set_wallpaper(r, 412, 2, 4)

      assert Map.keys(r2.decor) == [2]
      assert {:ok, _, [2], nil, nil} = Residence.set_wallpaper(r, 434, 2, 5)
      assert {:ok, _, [], %{zone_id: 1136}, _} = Residence.set_wallpaper(r, 1136, 2, 4)
      assert {:error, 24} = Residence.set_wallpaper(r, 999_999, 2, 4), "no such zone"

      # One kept without its room, which the client shows in none, goes with the slot's next change.
      old = residence(decor: %{1 => option.(1, 0), 2 => option.(2, 434)})
      assert {:ok, _, [1], %{zone_id: 412}, _} = Residence.set_wallpaper(old, 412, 2, 4)
      assert {:error, 24} = Residence.set_wallpaper(old, 0, 2, 4)
      assert {:ok, _, [1], nil, nil} = Residence.set_wallpaper(old, 0, 2, 5)

      # So does one kept under the sky plot's zone, which is no room either.
      old = residence(decor: %{1 => option.(1, 1136), 2 => option.(2, 434)})
      assert {:ok, _, [1], %{zone_id: 412}, _} = Residence.set_wallpaper(old, 412, 2, 4)

      # A place under a plot (the Underground Casino 6015) is not one of the house's rooms, but keeps its own.
      casino = residence(decor: %{1 => option.(1, 6015), 2 => option.(2, 434)})
      assert {:ok, _, [], %{zone_id: 412}, _} = Residence.set_wallpaper(casino, 412, 2, 4)
    end

    test "the room behind a house's door" do
      room = fn plug -> Exterior.entrance_room(%{residence() | plots: %{0 => %{plug_item_id: plug}}}) end
      assert Enum.map([412, 434, 441, 0, 1136, 1630, 1799], &Exterior.room?/1) == [true, true, true, false, false, false, false]
      # The Spaceship, a house whose row has its room under Inside, one that has it under Outside, no house.
      assert Enum.map([367, 38, 296, 0], room) == [412, 434, 412, 412]
    end
  end
end
