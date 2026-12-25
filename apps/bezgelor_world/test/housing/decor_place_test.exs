defmodule BezgelorWorld.Housing.DecorPlaceTest do
  @moduledoc """
  Where the unit of a usable decor stands on the house's plot and inside the house. The client reads the position and
  rotation of decor on plot index 0 from the house's building (`0x1404c27a0`), not from the middle of the plot, so
  the unit was up to 10 m off the decor, and a quarter turn round in the houses whose building is not turned.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorWorld.Housing.Rules
  alias BezgelorWorld.Zone.{Creatures, HousingProps}

  @property 35
  @chair 48
  @no_plot 0x7FFF_FFFF
  @no_turn {0.0, 0.0, 0.0, 1.0}

  # Every plug that is a house, but for the three internal ones (19, 37, 38).
  @houses [80, 83, 86, 125, 291, 292, 293, 294, 295, 296, 297, 298, 299, 367, 398, 530, 534, 543, 554, 557]
  @cozy_cassian 293
  # Their building stands in its plug world without a turn.
  @not_turned [530, 534]

  defp home(plug, decor \\ %{}),
    do: %{id: 7, property_info_id: @property, plots: %{0 => %{plug_item_id: plug}}, decor: decor}

  defp decor(opts),
    do: Map.merge(%{decor_type: 4, decor_info_id: @chair, plot_index: 0, position: {0.0, 0.0, 0.0}, rotation: @no_turn}, Map.new(opts))

  defp place(plug, opts), do: HousingProps.wanted(home(plug, %{55 => decor(opts)}))[55]

  defp zone(residence),
    do: HousingProps.reconcile(%{housing: %{residence: residence}, zone_creatures: Creatures.new(1229), player_info: %{}})

  defp unit(state), do: state.zone_creatures.creatures[HousingProps.unit_of(state, 55)]

  # The floor of the Cozy Cassian House is at -97.2185 in its own model (PH_CassianSmallHouse.Sector_Interior.i3). A
  # client reported the door on it at (1482.4, -811.4, 1444.5) (`Housing.Doors`).
  test "a decor on the floor inside the Cozy Cassian House stands on the floor its door stands on" do
    %{position: {x, y, z}} = place(@cozy_cassian, position: {-3.559, -97.2185, 11.076})
    assert_in_delta x, 1482.4, 0.05
    assert_in_delta y, -811.4, 0.05
    assert_in_delta z, 1444.5, 0.05
  end

  # {plug, the height of its floor in the interior model, the client's place inside it (a WorldLocation2 in the plug's
  # world), how much higher the plug's world is put down in the sky (`Rules`, `@buildings`)}. The ship of 557 is drawn
  # smaller than its model.
  @inside [{557, -199.868, 53_062, 308.25}, {534, -196.77, 49_876, 312.25}, {530, -196.4, 49_346, 309.0}]

  test "a decor on the floor of a house is as high as the client's own place inside it" do
    heights =
      for {plug, floor, location, up} <- @inside do
        {:ok, %{position1: y}} = BezgelorData.Store.get_world_location(location)
        %{position: {_, decor_y, _}} = place(plug, position: {0.0, floor, 0.0})
        {plug, decor_y - (y + up)}
      end

    assert for({plug, off} <- heights, abs(off) > 0.05, do: {plug, off}) == []
  end

  # What one client sent for a mannequin it placed in the Spacious Granok House: the decor's own place
  # (ClientHousingDecorUpdate) and its place in the world (ClientHousingPlaceDecor).
  test "a decor placed in the Spacious Granok House stands where the client says it is in the world" do
    turned = {0.0, 0.4339451193809509, 0.0, 0.9009392857551575}
    %{position: {x, y, z}} = place(291, position: {0.8035888671875, -180.60760498046875, 0.7647705078125}, rotation: turned)
    assert_in_delta x, 1470.0461, 0.02
    assert_in_delta y, -895.6918, 0.02
    assert_in_delta z, 1430.6788, 0.02
  end

  test "every house has its building's place, within its plot" do
    for plug <- @houses do
      axes = Rules.decor_axes(home(plug), 0)
      refute axes == Rules.decor_axes(home(plug), @no_plot), "house #{plug} has no place of its own"
      {x, y, z} = axes.origin
      assert abs(x - 1472.0) < 16.0 and abs(z - 1440.0) < 16.0 and abs(y + 715.0) < 16.0, "house #{plug}"
      assert axes.turn == if(plug in @not_turned, do: :none, else: :quarter), "house #{plug}"
    end
  end

  test "in a house whose building is not turned the decor is not either" do
    for plug <- @not_turned do
      %{position: {ox, oy, oz}} = place(plug, [])
      assert %{position: {x, y, z}, yaw: yaw} = place(plug, position: {5.0, 1.0, 2.0})
      assert_in_delta x - ox, 5.0, 1.0e-6
      assert_in_delta y - oy, 1.0, 1.0e-6
      assert_in_delta z - oz, 2.0, 1.0e-6
      assert_in_delta yaw, 0.0, 1.0e-6
    end
  end

  test "decor anywhere else, and on the Construction Yard, is in the residence's own axes" do
    for {plug, plot} <- [{@cozy_cassian, @no_plot}, {@cozy_cassian, 3}, {Rules.construction_yard(), 0}] do
      assert %{position: {1474.0, -714.0, 1435.0}, yaw: yaw} = place(plug, plot_index: plot, position: {5.0, 1.0, 2.0})
      assert_in_delta yaw, :math.pi() / 2, 1.0e-6
    end
  end

  test "a decor turned where it stands turns its unit; one left alone keeps it" do
    residence = home(@cozy_cassian, %{55 => decor([])})
    state = zone(residence)
    before = unit(state)
    assert HousingProps.reconcile(state) == state

    turned = put_in(residence.decor[55].rotation, {0.0, 1.0, 0.0, 0.0})
    after_turn = unit(HousingProps.reconcile(put_in(state.housing.residence, turned)))
    assert after_turn.entity.position == before.entity.position
    {yaw, _, _} = before.spawn_def.rotation
    {new_yaw, _, _} = after_turn.spawn_def.rotation
    assert_in_delta :math.cos(new_yaw - yaw), -1.0, 1.0e-6
  end

  test "these are all the houses" do
    plugs = for %{id: id} <- Data.plugs(), Data.plug_residence_info(id) != nil, do: id
    assert Enum.sort(plugs) -- [19, 37, 38] == @houses
  end
end
