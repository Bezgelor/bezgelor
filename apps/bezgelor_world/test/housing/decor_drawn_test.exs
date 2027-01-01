defmodule BezgelorWorld.Housing.DecorDrawnTest do
  @moduledoc """
  Usable decor is seen once. The client draws the decor's own model and its unit's over it, so the server sends one of
  the two unseen (`Housing.Props.drawn_by/1`): in a client a placed T-2 Holo-Target was the hologram inside the cloth
  dummy (#2557).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorWorld.Housing.Props
  alias BezgelorWorld.Zone.{Creatures, HousingProps}

  # HousingDecorInfo rows: a T-2 Holo-Target, a chair, a door that opens, a mannequin.
  @holo_target 1782
  @microphone 2464
  @chair 48
  @door 26
  @mannequin 726

  # Creature2DisplayInfo: the invisible man, the doors' invisible ground marker.
  @invisible_man 21_780
  @invisible_ground 32_614

  defp decor(id, info, opts \\ []) do
    Map.merge(
      %{
        id: id,
        decor_info_id: info,
        decor_type: 4,
        hook_index: 0,
        plot_index: 0x7FFF_FFFF,
        scale: 1.5,
        position: {1.0, 0.0, 2.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        parent_id: 0,
        colour_shift: 0
      },
      Map.new(opts)
    )
  end

  defp home(decor) do
    HousingProps.reconcile(%{
      housing: %{residence: %{id: 7, property_info_id: 35, decor: Map.new(decor, &{&1.id, &1})}},
      zone_creatures: Creatures.new(1229),
      player_info: %{}
    })
  end

  # Decor id => the scale the messages give it.
  defp scales(packets),
    do: for(%P.ServerHousingResidenceDecor{decor: ds} <- packets, d <- ds, into: %{}, do: {d.id, d.scale})

  defp sent(%{housing: %{residence: r}}) do
    entries = Enum.map(r.decor, fn {_id, d} -> BezgelorWorld.Housing.Residence.packet_decor(r, d) end)
    scales(HousingProps.as_seen(r, P.decor_messages(entries)))
  end

  test "a person is drawn by its unit, a chair by the decor, a Holo-Target by its unit alone" do
    assert Props.drawn_by(Data.decor(@mannequin)) == :unit
    assert Props.drawn_by(Data.decor(@chair)) == :decor
    assert Props.drawn_by(Data.decor(@holo_target)) == :unit_alone
  end

  test "the unit of a decor that shows is invisible; the people, the animals and the Holo-Targets keep their looks" do
    own = &Props.display_info(&1.creature2IdActiveProp)
    usable = for %{creature2IdActiveProp: c} = d <- Data.decor_list(), c > 0, own.(d) != nil, do: d
    by = Enum.group_by(usable, &Props.drawn_by/1)

    assert Enum.sort(Enum.map(by.unit_alone, & &1.creature2IdActiveProp)) == Enum.to_list(65_803..65_807) ++ [72_513]
    for d <- by.unit ++ by.unit_alone, do: assert(Props.unit_display(d) == own.(d), "decor #{d.id}")

    for d <- by.decor,
        do: assert(Props.unit_display(d) in [@invisible_man, @invisible_ground], "decor #{d.id} is drawn twice")

    assert Props.unit_display(Data.decor(@chair)) == @invisible_man
    assert Props.unit_display(Data.decor(@door)) == @invisible_ground
  end

  test "the microphone unit draws the model at the chosen size, even on a resize without a move" do
    sizes = [{0.2, 0.0666}, {1.0, 0.333}, {8.0, 2.664}]

    Enum.reduce(sizes, home([]), fn {scale, expected}, state ->
      mic = decor(1, @microphone, scale: scale)
      state = put_in(state.housing.residence.decor, %{1 => mic}) |> HousingProps.reconcile()
      guid = HousingProps.unit_of(state, 1)
      unit = Creatures.view_state(state.zone_creatures.creatures[guid])
      packet = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(unit)

      assert packet.display_info == 27_637
      assert_in_delta packet.scale, expected, 0.000001
      assert packet.quest_checklist_idx == 7
      assert sent(state) == %{1 => 0.01}
      assert map_size(state.zone_creatures.creatures) == 1
      state
    end)
  end

  test "the units stand with those looks" do
    state = home([decor(1, @chair), decor(2, @holo_target), decor(3, @mannequin)])

    looks =
      for id <- 1..3 do
        state.zone_creatures.creatures[HousingProps.unit_of(state, id)].spawn_def.display_info
      end

    assert looks == [
             @invisible_man,
             Props.display_info(65_806),
             Props.display_info(Data.decor(@mannequin).creature2IdActiveProp)
           ]
  end

  test "a Holo-Target's own dummy is not shown; other decor is sent as it is" do
    state = home([decor(1, @chair), decor(2, @holo_target), decor(3, @holo_target, decor_type: 0)])

    # In the crate (type 0) it is not drawn at all.
    assert sent(state) == %{1 => 1.5, 2 => 0.01, 3 => 1.5}
  end

  test "a Holo-Target that other decor is linked to keeps its size: the client places the linked decor by it" do
    state = home([decor(1, @chair, parent_id: 2), decor(2, @holo_target)])
    assert sent(state) == %{1 => 1.5, 2 => 1.5}
  end

  test "wallpaper and a decor that is gone pass" do
    state = home([decor(2, @holo_target)])
    # Interior wallpaper (type 3) holds a HousingWallpaperInfo id where decor holds its row's.
    entries = [
      %{residence_id: 7, id: 4, decor_type: 3, scale: 1.0, decor_info_id: @holo_target},
      %{residence_id: 7, id: 5, decor_info_id: 0}
    ]

    messages = P.decor_messages(entries)
    assert HousingProps.as_seen(state.housing.residence, messages) == messages
  end

  test "a Holo-Target moved by a player comes back with the size it was sent with, and keeps its own" do
    r = home([decor(1, @chair), decor(2, @holo_target), decor(3, @holo_target, decor_type: 0, scale: 1.0)]).housing.residence
    stored = fn id, scale -> HousingProps.as_stored(r, %{id: id, scale: scale}).scale end

    # As the client's 32-bit float reads.
    assert stored.(2, 0.009999999776482582) == 1.5
    assert stored.(3, 0.01) == 1.0
    # A size the player chose, other decor and a decor that is not there: as sent.
    assert stored.(2, 3.0) == 3.0
    assert stored.(1, 0.01) == 0.01
    assert stored.(9, 0.01) == 0.01
  end
end
