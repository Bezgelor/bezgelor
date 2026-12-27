defmodule BezgelorWorld.Housing.MannequinsTest do
  @moduledoc """
  Mannequins without a zone process: their index and pose in a home and on the wire, the clothes a crate and a
  database row keep, and the unit that shows them (#153).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Schema.ResidenceDecor
  alias BezgelorProtocol.Packets.World.{ServerCostume, ServerEntityCreate}
  alias BezgelorWorld.Housing.{Mannequins, Props, Residence, Rules}
  alias BezgelorWorld.Zone.{Creatures, HousingProps}

  @male 726
  # A home's property, whose first plot is WorldSocket 1159.
  @property 35
  @female 1334
  @chair 48
  # Item2 1, a chest (ItemSlot 1, display 3954).
  @chest 1

  defp crated(id, info), do: %{Residence.new_crated(info) | id: id}

  defp home(decor),
    do: %{id: 7, property_info_id: @property, plots: %{}, decor: Map.new(decor, &{&1.id, &1})}

  # A ClientHousingDecorUpdate entry that puts decor `id` in the world as the client does.
  defp update(id, mannequin, attrs \\ []) do
    Map.merge(
      %{
        id: id,
        decor_type: 8,
        mannequin: mannequin,
        hook_index: 0,
        plot_index: Rules.no_plot(),
        scale: 0.0,
        position: {1.0, 2.0, 3.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        parent_id: 0,
        colour_shift: 0
      },
      Map.new(attrs)
    )
  end

  defp place(r, id, mannequin, attrs \\ []) do
    {:ok, r, _decor} = Residence.change_decor(r, update(id, mannequin, attrs))
    r
  end

  defp dress(r, id, items),
    do: Residence.put_decor(r, Mannequins.dress(r.decor[id], 0xFFFF_FFFF, items))

  defp field(r, id), do: Residence.packet_decor(r, r.decor[id]).mannequin

  test "the two mannequins are the decor of their hook type, and a home holds as many as the client has costumes" do
    own = for %{hookTypeId: 54, id: id} <- Data.decor_list(), do: id
    assert Enum.sort(own) == [@male, @female]

    for id <- own,
        do: assert(Mannequins.body(Data.decor(id).creature2IdActiveProp), "decor #{id}")

    assert Data.category_limit(Data.decor(@male).housingDecorLimitCategoryId) == 5
    assert Mannequins.new(@chair) == nil
  end

  test "the index and the pose the client chose are its own; an index another has is not given twice" do
    r = home([crated(1, @male), crated(2, @female), crated(3, @male), crated(4, @chair)])
    # In the crate the field is 0: the client has no costume for it.
    assert field(r, 1) == 0

    r = place(r, 1, 0 ||| 1 <<< 16)
    r = place(r, 2, 3 ||| 2 <<< 16)
    assert {field(r, 1), field(r, 2)} == {0x1_0000, 0x2_0003}

    # The client still thought 0 was free, or found none free.
    r = place(r, 3, 0 ||| 3 <<< 16)
    assert field(r, 3) == 0x3_0001
    r = place(r, 4, 0xFFFF_FFFF, decor_type: 4)
    assert field(r, 4) == 0

    # Moved, it keeps its index whatever the update names; a pose that doesn't exist changes nothing.
    r = place(r, 2, 4 ||| 3 <<< 16, position: {9.0, 2.0, 3.0})
    assert field(r, 2) == 0x3_0003
    for pose <- [0, 4, 0xFFFF], do: assert(field(place(r, 2, 3 ||| pose <<< 16), 2) == 0x3_0003)
  end

  test "a mannequin bought straight into the world has an index too" do
    r = home([crated(1, @male)]) |> place(1, 0x1_0000)

    assert {:ok, decor, {2, 2000}} =
             Residence.create_decor(r, Map.put(update(0, 0x1_0000), :decor_info_id, @female))

    assert decor.mannequin.index == 1
  end

  test "what the database keeps: the clothes and the pose; the index is given anew, one each" do
    r = home([crated(5, @male), crated(9, @female)]) |> place(5, 0x2_0004) |> place(9, 0x1_0002)

    items = %{
      0 => %{item2_id: @chest, dye_data: 0xFFFF_FFFF},
      6 => %{item2_id: 39_208, dye_data: 0}
    }

    r = dress(r, 9, items)

    rows =
      for {id, d} <- r.decor,
          do: struct(ResidenceDecor, Map.put(Residence.decor_to_db(d), :id, id))

    # A mannequin placed before homes kept any of it, a chair and wallpaper with a mannequin's id.
    old = %ResidenceDecor{id: 7, decor_info_id: @male, decor_type: 8}
    chair = %ResidenceDecor{id: 1, decor_info_id: @chair, decor_type: 4}
    wall = %ResidenceDecor{id: 2, decor_info_id: @male, decor_type: 3}

    decor =
      Residence.from_db(%{plots: [], neighbours: [], decor: rows ++ [old, chair, wall]}).decor

    assert Map.new(decor, fn {id, d} -> {id, Mannequins.packed(d)} end) ==
             %{1 => 0, 2 => 0, 5 => 0x2_0000, 7 => 0x1_0001, 9 => 0x1_0002}

    assert %{0 => %{item2_id: @chest, dye_data: 0xFFFF_FFFF}, 6 => %{item2_id: 39_208}} =
             decor[9].mannequin.items

    assert Enum.map([5, 7, 9, 1, 2], &Mannequins.dressed?(decor[&1])) == [
             false,
             false,
             true,
             false,
             false
           ]

    assert {decor[1].mannequin, decor[2].mannequin} == {nil, nil}
  end

  test "a player can't put a dressed one away; one the house puts in the crate keeps its clothes there" do
    r = home([crated(1, @male)]) |> place(1, 0x1_0000)
    assert {:ok, _, %{decor_type: 0}} = Residence.change_decor(r, update(1, 0, decor_type: 0))

    # Dyes and hidden slots alone are no clothes.
    undressed = dress(r, 1, %{0 => %{item2_id: 0, dye_data: 5}})
    assert {:ok, _, _} = Residence.change_decor(undressed, update(1, 0, decor_type: 0))

    dressed = dress(r, 1, %{0 => %{item2_id: @chest, dye_data: 0}})
    assert {:error, {:dressed, 29}} = Residence.change_decor(dressed, update(1, 0, decor_type: 0))
    # It can still be moved.
    assert {:ok, _, %{position: {5.0, +0.0, +0.0}}} =
             Residence.change_decor(dressed, update(1, 0, position: {5.0, 0.0, 0.0}))

    {crate, [%{decor_type: 0}]} = Residence.crate_all(dressed)
    assert field(crate, 1) == 0

    assert [%ServerCostume{type: 1, costume: costume}] =
             Mannequins.costume_packets(place(crate, 1, 0x1_0002).decor, crate.decor)

    assert %{index: 2, items: %{0 => %{item2_id: @chest}}} = costume
  end

  test "the costumes sent: every placed mannequin's to a new player, then only what changed" do
    r =
      home([crated(1, @male), crated(2, @female), crated(3, @male), crated(4, @chair)])
      |> place(1, 0x1_0000)
      |> place(2, 0x1_0001)

    # An undressed one too: the client may hold the costume of another home at that index.
    assert [
             %ServerCostume{
               type: 1,
               costume: %{index: 0, visibility_mask: 0xFFFF_FFFF, items: none}
             },
             %ServerCostume{type: 1, costume: %{index: 1}}
           ] = Mannequins.costume_packets(r.decor)

    assert none == %{}
    after_dressing = dress(r, 2, %{0 => %{item2_id: @chest, dye_data: 0}})

    assert [%ServerCostume{costume: %{index: 1}}] =
             Mannequins.costume_packets(after_dressing.decor, r.decor)

    assert Mannequins.costume_packets(place(r, 2, 0x3_0001).decor, r.decor) == []
  end

  # -- the unit -----------------------------------------------------------------------

  defp zone(r),
    do:
      HousingProps.reconcile(%{
        housing: %{residence: r},
        zone_creatures: Creatures.new(1229),
        player_info: %{}
      })

  defp now(state, r) do
    before = state.housing.residence.decor
    HousingProps.reconcile(put_in(state.housing.residence, r), before)
  end

  defp created(state, id),
    do:
      state.zone_creatures
      |> Creatures.get(HousingProps.unit_of(state, id), 0)
      |> ServerEntityCreate.from_creature()

  test "its unit is created in its clothes and in the StandState that takes the decor's pose" do
    items = %{0 => %{item2_id: @chest, dye_data: 77}, 1 => %{item2_id: 1128, dye_data: 0}}

    r =
      home([crated(1, @male), crated(2, @chair)])
      |> place(1, 0x1_0000)
      |> place(2, 0, decor_type: 4)

    # The legs are hidden.
    r = Residence.put_decor(r, Mannequins.dress(r.decor[1], 0b1111101, items))
    state = zone(r)

    create = created(state, 1)
    assert create.visible_items == [{1, 3954, 0, 77}]
    assert List.keyfind(create.stats, 12, 0) |> elem(2) == 13
    assert create.display_info == Props.display_info(47_305)

    chair = created(state, 2)
    assert chair.visible_items == []
    refute match?({12, _, 13}, List.keyfind(chair.stats, 12, 0))
  end

  test "dressed or posed it is the same unit, for whoever comes later too; turned it is placed anew" do
    r = home([crated(1, @male)]) |> place(1, 0x1_0000)
    state = zone(r)
    unit = HousingProps.unit_of(state, 1)

    dressed = dress(r, 1, %{0 => %{item2_id: @chest, dye_data: 0}})
    state = now(state, dressed)
    assert HousingProps.unit_of(state, 1) == unit
    assert created(state, 1).visible_items == [{1, 3954, 0, 0}]

    # The client sends the decor back with a new pose; its rotation differs in the last bits.
    posed = place(dressed, 1, 0x2_0000, rotation: {0.0, 1.0e-8, 0.0, 1.0})
    state = now(state, posed)
    assert HousingProps.unit_of(state, 1) == unit

    turned = place(posed, 1, 0x2_0000, rotation: {0.0, 0.5, 0.0, 0.8})
    state = now(state, turned)
    assert HousingProps.unit_of(state, 1) != unit
    assert created(state, 1).visible_items == [{1, 3954, 0, 0}]

    undressed = dress(turned, 1, %{0 => %{item2_id: 0, dye_data: 0}})
    assert created(now(state, undressed), 1).visible_items == []
  end
end
