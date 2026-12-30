defmodule BezgelorWorld.Housing.HouseFloorTest do
  @moduledoc """
  The floor inside a house (#1828: players fell through it and kept falling).

  A house and its interior are one model in the plug's world: the client has both only once it has the
  plug's entity. It lets go of the loading screen when the world around the player has loaded
  (`0x1403e8000`) and moves the player from then on, so the plug has to be there before that gate can open:
  in the map entry, ahead of the plots the gate waits for. And a door the zone remembers has to be the door
  of the house that stands there now.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Handler.HousingHandler
  alias BezgelorWorld.Housing.{Commands, Doors, Exterior, Plugs, Rules}
  alias BezgelorWorld.Zone.{HousingDoors, HousingHooks, Instance, InstanceSupervisor}

  @open 625
  @house 1229
  @socket 1159
  @rotation [0.0, 0.7071067, 0.0, 0.7071067]

  @cozy_cassian 293
  @cozy_chua 295
  @spacious_chua 296

  # Every house the vendor offers: {plug, its world facing the property's way, the place inside, the place
  # outside, the interior model's box there}, in the sky plot. The places are the house's HousingResidenceInfo
  # rows (WorldLocation2) moved from the plug's world to plot 0's WorldSocket; the box is the bounding box in
  # the client's interior model (PH_*.Sector_*.i3) at its prop's place in Map\HousingPlugs00, moved the same way.
  @houses [
    {80, 1266, {1483.3, -895.6, 1440.2}, {1480.3, -711.9, 1440.6},
     {{1462.3, -896.4, 1428.2}, {1487.7, -878.8, 1453.6}}},
    {83, 1281, {1479.3, -897.6, 1444.0}, {1480.5, -711.7, 1443.6},
     {{1462.2, -898.8, 1432.8}, {1483.7, -879.1, 1454.7}}},
    {86, 1279, {1468.4, -894.0, 1444.6}, {1483.4, -711.2, 1447.3},
     {{1454.2, -894.8, 1423.6}, {1476.0, -882.1, 1449.5}}},
    {291, 2131, {1479.7, -895.7, 1425.2}, {1483.5, -712.0, 1432.0},
     {{1451.7, -896.4, 1408.4}, {1485.8, -871.5, 1440.6}}},
    {292, 2138, {1475.5, -912.6, 1442.2}, {1480.9, -711.3, 1442.5},
     {{1459.7, -912.7, 1430.9}, {1479.7, -893.9, 1454.4}}},
    {293, 1928, {1482.4, -811.4, 1444.5}, {1487.9, -711.7, 1440.8},
     {{1454.7, -814.4, 1434.9}, {1486.1, -791.4, 1453.5}}},
    {294, 1830, {1481.3, -822.2, 1440.5}, {1480.9, -713.2, 1440.4},
     {{1449.5, -823.8, 1427.6}, {1489.9, -777.2, 1453.9}}},
    {295, 1829, {1472.8, -814.8, 1444.4}, {1481.5, -709.0, 1444.2},
     {{1451.6, -815.1, 1430.9}, {1478.7, -792.7, 1458.5}}},
    {296, 1937, {1486.1, -867.7, 1455.5}, {1490.4, -711.3, 1446.3},
     {{1462.9, -869.6, 1439.8}, {1493.6, -846.7, 1472.4}}},
    {297, 2121, {1466.9, -893.1, 1457.4}, {1486.1, -708.9, 1432.8},
     {{1443.4, -895.2, 1443.0}, {1472.0, -871.1, 1469.3}}},
    {298, 1919, {1474.4, -810.3, 1441.8}, {1484.4, -710.5, 1442.0},
     {{1449.0, -811.8, 1424.2}, {1480.1, -799.4, 1454.0}}},
    {299, 1923, {1484.0, -851.7, 1440.3}, {1490.1, -710.9, 1440.5},
     {{1454.5, -852.6, 1423.4}, {1493.7, -802.0, 1458.1}}},
    {367, 1995, {1490.5, -902.2, 1440.0}, {1490.2, -712.0, 1440.0},
     {{1458.8, -903.5, 1427.1}, {1495.8, -889.8, 1452.6}}},
    {530, 3175, {1493.7, -912.7, 1451.9}, {1471.6, -713.0, 1440.1},
     {{1440.0, -914.0, 1411.3}, {1504.1, -892.0, 1469.9}}},
    {534, 3343, {1471.5, -902.1, 1441.4}, {1481.6, -712.2, 1439.6},
     {{1436.7, -1009.0, 1404.8}, {1507.8, -788.9, 1472.9}}},
    {543, 3408, {1529.3, -969.2, 1440.6}, {1493.0, -715.1, 1440.1},
     {{1516.7, -973.8, 1432.3}, {1533.9, -938.8, 1447.9}}},
    {554, 3461, {1488.9, -985.7, 1440.3}, {1484.2, -713.1, 1440.1},
     {{1447.1, -988.2, 1415.9}, {1496.3, -943.0, 1464.3}}},
    {557, 3509, {1481.6, -903.6, 1439.7}, {1493.5, -714.6, 1439.4},
     {{1458.8, -903.5, 1427.1}, {1495.8, -889.8, 1452.6}}}
  ]

  test "every house's place inside is in the house and above the void, its place outside is not in it" do
    r = %{property_info_id: 35, plots: %{}}
    here = fn position -> %{player_info: %{1 => %{connection: self(), character: %{}}}, entities: %{1 => %{position: position}}} end

    for {plug, _, {_, y, _} = inside, outside, _} <- @houses do
      assert HousingDoors.inside(here.(inside), r) == [1], "plug #{plug}: the place inside"
      assert HousingDoors.inside(here.(outside), r) == [], "plug #{plug}: the place outside"
      refute Doors.below_houses?(y), "plug #{plug}: the place inside is in the void"
    end

    assert Doors.below_houses?(-1150.0)
  end

  setup do
    {account, character} =
      account_with_character(%{
        faction_id: 166,
        level: 14,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 50)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, old),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    %{id: rid} = Housing.residence_of(character.id)
    {:ok, state: enter_world(state), rid: rid, character: character}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  # The map entry home with `plug` on the house plot: its packets, and the state before ClientEnteredWorld.
  defp go_home(state, rid, plug) do
    :ok = Db.put_plot(rid, 0, %{plug_item_id: plug, build_state: 4})
    Commands.run(["home"], state)
  end

  defp zone_state(state) do
    {world, instance} = state.session_data.zone_key
    :sys.get_state(Instance.via_tuple(world, instance))
  end

  defp door_of(plug),
    do: Exterior.parts(%{plots: %{0 => %{plug_item_id: plug}}, wallpaper_id: 0}).door

  defp request(rid, plug, {x, y, z}),
    do: %{
      residence: {1, rid},
      decor_id: 1,
      decor_info_id: door_of(plug),
      operation: 0,
      floats: [x, y, z | @rotation]
    }

  defp report(state, rid, plug) do
    {_, _, inside, outside, _} = List.keyfind(@houses, plug, 0)

    for place <- [outside, inside],
        do: Housing.zone_request(state.session_data, {:place_decor, request(rid, plug, place)})

    zone_state(state)
  end

  defp use_door(state, rid) do
    Housing.zone_request(state.session_data, {:door, %{residence: {1, rid}}})
    _ = zone_state(state)
  end

  # The house plug's entity as the client is sent it.
  defp plug_create(world) do
    {:ok, writer} =
      ServerEntityCreate.write(
        %ServerEntityCreate{
          guid: EntityId.build(:object, 0x0F00_0000),
          entity_type: ServerEntityCreate.plug_type(),
          socket_id: @socket,
          plug_id: world,
          plug_flags: 63,
          faction1: 0,
          faction2: 0
        },
        PacketWriter.new()
      )

    {:server_entity_create, PacketWriter.to_binary(writer)}
  end

  defp index_of(packets, opcode), do: Enum.find_index(packets, &(elem(&1, 0) == opcode))

  defp place_decor_payload(%{residence: {realm, rid}} = r) do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(realm, 14)
      |> PacketWriter.write_bits(rid, 64)
      |> PacketWriter.write_bits(r.decor_id, 64)
      |> PacketWriter.write_bits(r.decor_info_id, 32)
      |> PacketWriter.write_bits(0, 3)

    r.floats
    |> Enum.reduce(writer, fn f, w ->
      <<n::32>> = <<f::float-32>>
      PacketWriter.write_bits(w, n, 32)
    end)
    |> PacketWriter.to_binary()
  end

  defp near?({ax, ay, az}, {bx, by, bz}),
    do: abs(ax - bx) < 0.1 and abs(ay - by) < 0.1 and abs(az - bz) < 0.1

  test "going home: the house comes with the map entry, ahead of the plots the loading screen waits for",
       ctx do
    {packets, state} = go_home(ctx.state, ctx.rid, @cozy_cassian)
    create = plug_create(1928)
    assert at = Enum.find_index(packets, &(&1 == create)), "the map entry has no house plug"
    assert at > index_of(packets, :server_world_enter)
    assert at < index_of(packets, :server_housing_plots)

    # The client knows the house by then: it isn't sent again.
    _ = state |> enter_world() |> zone_state()
    data = elem(create, 1)
    refute_receive {:"$gen_cast", {:send_packet, :server_entity_create, ^data}}, 200
  end

  test "through the door: the house is there before the player stands in it", ctx do
    {_, state} = go_home(ctx.state, ctx.rid, @cozy_cassian)
    state = enter_world(state)
    report(state, ctx.rid, @cozy_cassian)
    use_door(state, ctx.rid)
    assert_receive {:teleport_to, %{position: inside} = location}, 2_000
    assert near?(inside, {1482.4, -811.4, 1444.5})

    {:ok, packets, _state} = BezgelorProtocol.Teleport.teleport_to(state, location)
    create = plug_create(1928)
    assert at = Enum.find_index(packets, &(&1 == create)), "the map entry has no house plug"
    assert at < index_of(packets, :server_housing_plots)
  end

  test "a residence stored with the Granok House (125) loads with the Cozy Granok House (#2568)",
       ctx do
    # The vendor once offered plug 125, of the house plot's own type; with it on the house plot the client
    # never left the loading screen. The residence loads with the house it stands for, and keeps it.
    {_, state} = go_home(ctx.state, ctx.rid, 125)
    zone = state |> enter_world() |> zone_state()

    assert zone.housing.residence.plots[0].plug_item_id == 80

    assert %{plug_item_id: 80, build_state: 4} =
             Enum.find(Db.load(ctx.rid).plots, &(&1.index == 0))
  end

  test "every house on offer: its model is in the map entry and its door leads into its interior",
       ctx do
    offered =
      for %{id: id, housingPlotTypeId: type} = plug <- Data.plugs(),
          type in 42..45 and Rules.vendor_plug?(plug),
          do: id

    assert Enum.sort(offered) == Enum.map(@houses, &elem(&1, 0))

    {_, state} = go_home(ctx.state, ctx.rid, @cozy_cassian)
    zone = state |> enter_world() |> zone_state()
    ground = elem(Plugs.anchor(Data.residence_property(), 0), 1)

    for {plug, world, inside, outside, {low, high}} <- @houses do
      zone = put_in(zone.housing.residence.plots[0].plug_item_id, plug)
      encoded = Enum.map(HousingHooks.snapshot(zone), &Housing.encode/1)

      assert at = Enum.find_index(encoded, &(&1 == plug_create(world))),
             "house #{plug} isn't in the map entry"

      assert at < index_of(encoded, :server_housing_plots)

      r = zone.housing.residence
      assert {:ok, out_door} = Doors.validate(r, request(r.id, plug, outside))
      assert {:ok, in_door} = Doors.validate(r, request(r.id, plug, inside))
      assert Doors.unit_creature(elem(inside, 1), ground) == 47_118

      assert {:ok, %{side: :inside, position: arrival}} =
               Doors.destination([out_door, in_door], outside)

      # (0.6: the rows are the door's threshold, at most that far off the model's box.)
      for i <- 0..2 do
        assert elem(arrival, i) >= elem(low, i) - 0.6 and elem(arrival, i) <= elem(high, i) + 0.6,
               "house #{plug}: #{inspect(arrival)} is not in its interior"
      end
    end
  end

  test "a house always faces the property's way: the client has no interior for another facing",
       ctx do
    {_, state} = go_home(ctx.state, ctx.rid, @cozy_cassian)
    zone = state |> enter_world() |> zone_state()

    for facing <- 0..3 do
      zone = put_in(zone.housing.residence.plots[0].plug_facing, facing)

      assert plug_create(1928) in Enum.map(HousingHooks.snapshot(zone), &Housing.encode/1),
             "facing #{facing}"
    end
  end

  test "another house with the same door: the old house's doors are forgotten, the new ones taken",
       ctx do
    {_, state} = go_home(ctx.state, ctx.rid, @spacious_chua)
    state = enter_world(state)
    assert door_of(@spacious_chua) == door_of(@cozy_chua)
    assert [%{guids: [_, _] = g1}, %{guids: [_, _] = g2}] = report(state, ctx.rid, @spacious_chua).housing.doors

    {_, state} = Commands.run(["plug", "0", "#{@cozy_chua}"], state)
    zone = zone_state(state)
    assert zone.housing.residence.plots[0].plug_item_id == @cozy_chua
    assert zone.housing[:doors] in [nil, []]
    for guid <- g1 ++ g2, do: refute(Map.has_key?(zone.zone_creatures.creatures, guid))
    wait_until(fn -> zone_state(state).housing.residence.plots[0].build_state == 4 end, 3_000)

    report(state, ctx.rid, @cozy_chua)
    use_door(state, ctx.rid)
    # The Spacious house's inside is 53 m below the Cozy one's floor.
    assert_receive {:teleport_to, %{position: inside}}, 2_000
    assert near?(inside, {1472.8, -814.8, 1444.4})
  end

  test "a player inside a house that is replaced is put at the residence's entrance", ctx do
    {_, state} = go_home(ctx.state, ctx.rid, @spacious_chua)
    state = enter_world(state)
    report(state, ctx.rid, @spacious_chua)

    Instance.player_moved(
      state.session_data.zone_key,
      state.session_data.entity_guid,
      {1486.1, -867.7, 1455.5},
      nil
    )

    {_, state} = Commands.run(["plug", "0", "#{@cozy_chua}"], state)
    _ = zone_state(state)
    assert_receive {:teleport_to, %{world_id: @house, position: position}}, 2_000
    assert position == Data.entrance(Data.residence_property()).position
  end

  test "the doors the client reports while it loads are kept until the player is in", ctx do
    {_, state} = go_home(ctx.state, ctx.rid, @cozy_cassian)
    {_, _, inside, outside, _} = List.keyfind(@houses, @cozy_cassian, 0)

    state =
      for place <- [outside, inside], reduce: state do
        state ->
          payload = place_decor_payload(request(ctx.rid, @cozy_cassian, place))
          {:ok, state} = HousingHandler.handle(:client_housing_place_decor, payload, state)
          state
      end

    state = enter_world(state)
    assert [_, _] = Map.get(zone_state(state).housing, :doors, [])

    assert %P.ServerHousingPlots{} =
             Enum.find(
               HousingHooks.snapshot(zone_state(state)),
               &is_struct(&1, P.ServerHousingPlots)
             )
  end
end
