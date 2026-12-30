defmodule BezgelorWorld.Housing.PlugRoomsTest do
  @moduledoc """
  The rooms under the plots of the Protostar Mini-House (545), the Arborian Festival (549), the Underground
  Casino (561), the Ominous Cellar (564) and Lazarin's Laboratory (577): the unit outside takes a player in, the one in the room takes them out, a player in one is
  neither fallen nor in the house, and whoever is in it is put out when the plug goes. The test process is the
  player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.{Commands, Doors, PlugChallenges, Plugs}
  alias BezgelorWorld.Zone.{HousingDoors, HousingRooms, Instance, InstanceSupervisor}

  @open 625
  @house 1229
  # plug => {its unit outside, its unit in the room, a plot of its size}.
  @rooms %{
    545 => {72_032, 72_033, 1},
    549 => {72_940, 72_941, 1},
    561 => {75_294, 75_295, 3},
    564 => {75_513, 75_514, 3},
    577 => {75_911, 75_912, 3}
  }
  # The rooms with a WorldZone of their own ("Underground Casino", "Ominous Cellar"); the plot's is 1136 ("Skymap").
  @room_zones %{561 => 6015, 564 => 6024}

  setup do
    {account, character} =
      account_with_character(%{faction_id: 166, level: 14, world_id: @open, world_zone_id: 0})

    env = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if env,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, env),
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

    {:ok, character: character, state: state}
  end

  defp at_home(state, character) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    state = enter_world(state)

    :ok =
      Db.put_plot(Housing.residence_of(character.id).id, 0, %{plug_item_id: 293, build_state: 4})

    {_, state} = Commands.run(["home"], state)
    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  defp zone(%{session_data: %{zone_key: {world, id}}}),
    do: :sys.get_state(Instance.via_tuple(world, id))

  # The units of the rooms in the player's residence, `%{kind => {unit_id, creature_id, position}}`.
  defp doors(state) do
    for {unit, %{entity: entity, spawn_def: %{housing: %{kind: kind}}}} <-
          zone(state).zone_creatures.creatures,
        kind in [:room_door, :room_exit],
        into: %{},
        do: {kind, {unit, entity.creature_id, entity.position}}
  end

  defp plugged(state, plot, plug) do
    {_, state} = Commands.run(["plug", "#{plot}", "#{plug}"], state)
    wait_until(fn -> map_size(doors(state)) == 2 end, 5_000)
    flush()
    state
  end

  defp use_unit(state, unit),
    do:
      :ok =
        Instance.activate_unit(
          state.session_data.zone_key,
          state.session_data.entity_guid,
          unit,
          :cast
        )

  defp stand(state, position),
    do:
      :ok =
        Instance.player_moved(
          state.session_data.zone_key,
          state.session_data.entity_guid,
          position,
          nil
        )

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  # The plots the test process, the player's connection, was sent.
  defp sent_plots(seen \\ 0) do
    receive do
      {:"$gen_cast", {:send_packet, :server_housing_plots, _}} -> sent_plots(seen + 1)
    after
      0 -> seen
    end
  end

  defp first_place(%{offset: offset}), do: offset
  defp first_place(%{places: [{offset, _yaw} | _]}), do: offset

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  describe "the data" do
    test "no room's floor is at the height of a fall" do
      for {plug, {_, _, plot}} <- @rooms do
        {_, ground, _} = Plugs.anchor(Data.residence_property(), plot)
        %{inside: {{_, floor, _}, _}} = Plugs.room(plug, 2)

        refute Doors.below_houses?(ground + floor - 5.0),
               "plug #{plug}: its room is below every house"
      end
    end

    test "each of them has a door, a way out and a room at every facing; no other plug has a room" do
      for {plug, {door, exit, _}} <- @rooms, facing <- 0..3 do
        assert [%{kind: :room_door, creature_id: ^door}, %{kind: :room_exit, creature_id: ^exit} | _] =
                 Plugs.prop_units(plug, facing)

        assert %{inside: {{_, _, _}, _}, outside: {{_, _, _}, _}} = Plugs.room(plug, facing)
      end

      assert for(plug <- Data.plugs(), Plugs.room(plug, 2), do: plug.id) |> Enum.sort() == [
               545,
               549,
               561,
               564,
               577
             ]
    end

    test "a player arrives beside the other unit, on the plot, with their back to it" do
      for {plug, {_, _, plot}} <- @rooms do
        [door, exit | _] = plug |> Plugs.prop_units(2) |> Enum.map(&first_place/1)
        room = Plugs.room(plug, 2)
        property = Data.residence_property()
        {ax, ay, az} = Plugs.anchor(property, plot)
        area = PlugChallenges.area(Plugs.plot_socket_id(property, plot))

        for {unit, {{x, y, z} = arrival, yaw}} <- [{exit, room.inside}, {door, room.outside}] do
          # (The cellar's way out is at the head of its stairs, the arrival at their foot.)
          assert distance(unit, arrival) < 11.0
          {ux, _, uz} = unit
          # A player at yaw θ looks along (-sin θ, -cos θ).
          away = -:math.sin(yaw) * (x - ux) - :math.cos(yaw) * (z - uz)
          assert away > 1.5, "plug #{plug}: arrives facing the unit it came by"
          assert PlugChallenges.inside?(area, {ax + x, ay + y, az + z})
        end
      end
    end
  end

  # Where a player can stand at the laboratory's units, from the cell's floors: in the hatch's pipe, on the ground at its
  # foot and on the laboratory's floor before the pipe in the wall.
  test "a player can come within the 2 m of the laboratory's units" do
    for creature <- [75_911, 75_912] do
      assert {:ok, %{activateSpellMaxRange: range}} = Store.get_creature_full(creature)
      assert range == 2.0
    end

    places =
      for %{creature_id: creature, position: [x, y, z]} <-
            Plugs.prop_unit_spawns(7, 3, 577, 2, {0.0, 0.0, 0.0}),
          do: {creature, {x, y, z}}

    for {creature, {x, y, z}} <- [
          {75_911, {8.1, -0.6, 9.4}},
          {75_911, {10.9, 0.1, 9.4}},
          {75_912, {4.8, -334.8, 12.0}}
        ] do
      assert Enum.any?(places, fn {id, {ux, uy, uz}} ->
               id == creature and
                 :math.sqrt((ux - x) ** 2 + (uy - y) ** 2 + (uz - z) ** 2) <= 2.0
             end),
             "no unit #{creature} within 2 m of #{inspect({x, y, z})}"
    end
  end

  for {plug, {_, _, plot}} <- @rooms do
    test "plug #{plug}: in by the door, out by the way out", %{character: character, state: state} do
      state = state |> at_home(character) |> plugged(unquote(plot), unquote(plug))
      {door_creature, exit_creature, _} = @rooms[unquote(plug)]

      %{room_door: {door, ^door_creature, outside}, room_exit: {exit, ^exit_creature, inside}} =
        doors(state)

      # From the far side of the plot the door does nothing.
      {x, y, z} = outside
      stand(state, {x + 40.0, y, z})
      use_unit(state, door)
      refute_receive {:teleport_to, _}, 2_500

      stand(state, outside)
      use_unit(state, door)

      assert_receive {:teleport_to,
                      %{
                        world_id: @house,
                        position: {_, in_y, _} = room,
                        rotation: {_, _, _},
                        zone_id: room_zone
                      }},
                     5_000

      assert room_zone == @room_zones[unquote(plug)]
      assert distance(room, inside) < 11.0
      assert in_y < y - 300.0

      # In the room: not a fall, for a player who jumps down to its floor as well.
      stand(state, room)
      stand(state, {elem(room, 0), in_y - 2.0, elem(room, 2)})
      refute_receive {:teleport_to, _}, 300

      stand(state, inside)
      use_unit(state, exit)

      assert_receive {:teleport_to,
                      %{world_id: @house, position: {_, out_y, _} = back, zone_id: 1136}},
                     5_000

      assert_in_delta out_y, y, 2.0
      assert distance(back, outside) < 5.0
    end
  end

  test "the plug removed with a player in its room: they are put at the entrance; one outside stays",
       %{character: character, state: state} do
    state = state |> at_home(character) |> plugged(3, 561)
    %{room_door: {_, _, outside}, room_exit: {_, _, inside}} = doors(state)
    r = zone(state).housing.residence
    assert HousingRooms.plot_of(r, inside) == 3
    assert HousingRooms.plot_of(r, outside) == nil

    # The room is not the house: a new house puts nobody out of it.
    inside_house = fn position ->
      HousingDoors.inside(%{player_info: %{1 => %{connection: self(), character: character}}, entities: %{1 => %{position: position}}}, r)
    end

    assert inside_house.(inside) == []
    {ax, ay, az} = Plugs.anchor(Data.residence_property(), 0)
    assert inside_house.({ax, ay - 100.0, az}) == [1]

    stand(state, inside)
    sent_plots()
    {_, state} = Commands.run(["unplug", "3"], state)
    entrance = Data.entrance(Data.residence_property()).position
    assert_receive {:teleport_to, %{world_id: @house, position: ^entrance}}, 5_000
    wait_until(fn -> doors(state) == %{} end, 5_000)

    assert sent_plots() == 0,
           "the client in the room was told that the plug is gone: it takes the floor away before the player is out"

    state = plugged(state, 3, 561)
    stand(state, outside)
    sent_plots()
    {_, state} = Commands.run(["unplug", "3"], state)
    wait_until(fn -> doors(state) == %{} end, 5_000)
    refute_receive {:teleport_to, _}, 300
    assert sent_plots() == 1
  end

  test "another house built while a player is in a plug's room leaves them there; in the house they are put out",
       %{character: character, state: state} do
    state = state |> at_home(character) |> plugged(3, 561)
    %{room_exit: {_, _, room}} = doors(state)
    entrance = Data.entrance(Data.residence_property()).position

    stand(state, room)
    {_, state} = Commands.run(["plug", "0", "531"], state)
    wait_until(fn -> zone(state).housing.residence.plots[0].plug_item_id == 531 end, 5_000)
    refute_receive {:teleport_to, _}, 1_000

    {ax, ay, az} = Plugs.anchor(Data.residence_property(), 0)
    stand(state, {ax, ay - 100.0, az})
    sent_plots()
    {_, _state} = Commands.run(["plug", "0", "293"], state)
    assert_receive {:teleport_to, %{position: ^entrance}}, 5_000
    assert sent_plots() == 0
  end
end
