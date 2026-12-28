defmodule BezgelorWorld.Housing.DoorTest do
  @moduledoc """
  The house door (report: "I'm never prompted with an F to enter the house and F does
  nothing at the door"). The client reports the door decor it attached itself with
  ClientHousingPlaceDecor (a real session: decor 633 outside and a hundred metres lower
  inside); the zone spawns the door's own unit, bound to the door that the client has drawn, for
  the mouse, and an invisible one for a player who walks up to it; ClientHousingDoorInteraction moves the player to the other side. The test process is the
  player's connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.Housing, as: P
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.{Commands, Doors, Plugs}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @house 1229
  @plug 293
  @door 633
  # What the client reported in a real session (docs/research/2026-10-11-housing.md).
  @outside {1487.921875, -711.7042236328125, 1440.810546875}
  @inside {1482.39453125, -811.41650390625, 1444.5390625}
  @rotation [-3.5403354559093714e-5, 0.7071065902709961, 3.5382287023821846e-5, 0.70710688829422]

  setup do
    {:ok, account} =
      Accounts.create_account("door#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "DoorRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Doorman#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 166,
        level: 14,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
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

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp zone_state(key), do: :sys.get_state(Instance.via_tuple(elem(key, 0), elem(key, 1)))

  defp request(rid, {x, y, z}, opts \\ []) do
    %{
      residence: {1, rid},
      decor_id: Keyword.get(opts, :decor_id, 4_000_001),
      decor_info_id: Keyword.get(opts, :info, @door),
      operation: 0,
      floats: [x, y, z | Keyword.get(opts, :rotation, @rotation)]
    }
  end

  # Home with the Cozy Cassian house (whose door is decor 633) on plot 0.
  defp home(state, character) do
    state = log_in(state, character)
    %{id: rid} = Housing.residence_of(character.id)
    :ok = Db.put_plot(rid, 0, %{plug_item_id: @plug, build_state: 4})
    {_, state} = Commands.run(["home"], state)
    {rid, enter_world(state)}
  end

  defp report(state, request) do
    Housing.zone_request(state.session_data, {:place_decor, request})
    _ = zone_state(state.session_data.zone_key)
    :ok
  end

  describe "the report" do
    test "validate: only the residence's door decor, in its plot", %{character: character, state: state} do
      {rid, state} = home(state, character)
      r = BezgelorWorld.Housing.Residence.from_db(Db.load(rid))
      assert Doors.validate(r, request(rid, @outside)) |> elem(0) == :ok
      assert {:error, :not_the_door} = Doors.validate(r, request(rid, @outside, info: 634))
      assert {:error, :preview} = Doors.validate(r, request(rid, @outside, decor_id: 0))
      assert {:error, :out_of_plot} = Doors.validate(r, request(rid, {0.0, -711.0, 0.0}))
      assert {:error, :out_of_plot} = Doors.validate(r, request(rid, {1487.0, 5.0, 1440.0}))
      assert {:error, :other_residence} = Doors.validate(r, request(rid + 1, @outside))
      assert {:error, :malformed} = Doors.validate(r, %{})
      _ = state
    end
  end

  describe "the zone" do
    test "spawns two units at each reported place: the door's own, bound to the door, and one that offers F nearby",
         %{character: character, state: state} do
      {rid, state} = home(state, character)
      key = state.session_data.zone_key
      # A real session's ids: the residence's outside, the same with the top bit inside.
      inside_id = rid + 0x8000000000000000
      flush()

      report(state, request(rid, @outside, decor_id: rid))
      report(state, request(rid, @inside, decor_id: inside_id))
      # The same place twice, a different decor and a place off the plot: nothing more.
      report(state, request(rid, @outside, decor_id: rid))
      report(state, request(rid, @outside, decor_id: rid, info: 634))
      report(state, request(rid, {0.0, -711.0, 0.0}, decor_id: rid))

      zone = zone_state(key)
      assert [%{guids: [_, _] = g1}, %{guids: [_, _] = g2}] = zone.housing.doors
      assert length(Enum.uniq(g1 ++ g2)) == 4
      assert door_units(zone) == Enum.sort(g1 ++ g2)

      # The door decor's active prop, a Simple object that names no spell: the client sends
      # ClientHousingDoorInteraction for it.
      {:ok, %{description: "Housing Door", CreationTypeEnum: 10} = door} = BezgelorData.Store.get_creature_full(72_338)
      assert Map.get(door, :spell4IdActivate00, 0) == 0
      socket = Plugs.plot_socket_id(zone.housing.residence.property_info_id, 0)
      assert socket > 0

      for %{guids: [guid, near], position: {_, y, _} = position} <- zone.housing.doors do
        unit = zone.zone_creatures.creatures[guid]
        assert %{creature_id: 72_338, position: ^position, display_info: 21_780} = unit.entity

        packet = ServerEntityCreate.from_creature(unit)
        assert packet.entity_type == 10
        assert packet.active_prop_id == if(y < -760, do: inside_id, else: rid)
        assert packet.socket_id == socket

        # The unit for a player nearby: bound to nothing, used with the Activate spell, at the same place.
        unit = zone.zone_creatures.creatures[near]
        concealed = if(y < -760, do: 47_118, else: 47_115)
        assert %{creature_id: ^concealed, position: ^position, display_info: 21_780} = unit.entity
        assert ServerEntityCreate.from_creature(unit).active_prop_id == 0
        assert {:ok, %{spell4IdActivate00: 1817}} = BezgelorData.Store.get_creature_full(concealed)
      end

      # Not attached to the decor.
      opcode = P.ServerHousingAttachUnitToDecorItem.opcode()
      refute_receive {:"$gen_cast", {:send_packet, ^opcode, _}}, 200
    end

    test "the unit for a player nearby is the door too, and both units go with the door",
         %{character: character, state: state} do
      {rid, state} = home(state, character)
      key = state.session_data.zone_key
      report(state, request(rid, @outside, decor_id: rid))
      report(state, request(rid, @inside, decor_id: rid + 0x8000000000000000))
      flush()

      [%{guids: [_, near]} | _] = zone_state(key).housing.doors
      # (The cast takes the unit's Creature2 activateSpellCastTime, 2 s, as the client's cast bar does.)
      :ok = Instance.activate_unit(key, state.session_data.entity_guid, near, :cast)
      assert_receive {:teleport_to, %{position: @inside, world_id: @house}}, 4_000

      # Another door (a remodel): the old door's four units go.
      :sys.replace_state(Instance.via_tuple(elem(key, 0), elem(key, 1)), &BezgelorWorld.Zone.HousingDoors.clear/1)
      assert zone_state(key).housing.doors == []
      assert door_units(zone_state(key)) == []
    end

    test "the door that each house comes with names the same unit" do
      # (One residence row names a door that has no decor row; no house is sold for it.)
      doors =
        for %{housingDecorInfoIdDefaultDoor: door} <- BezgelorData.Store.list(:housing_residence_info),
            BezgelorData.Housing.decor(door) != nil,
            do: door

      assert length(doors) > 10
      assert Enum.all?(doors, &(Doors.active_prop(&1) == 72_338))
    end

    test "a door with the id of a decor of the residence gets only the unit that is bound to nothing",
         %{character: character, state: state} do
      {rid, state} = home(state, character)
      key = state.session_data.zone_key
      # (the decor whose id is the residence's: ids are given out over all residences)
      :sys.replace_state(Instance.via_tuple(elem(key, 0), elem(key, 1)), fn zone ->
        put_in(zone.housing.residence.decor[rid], %{decor_type: 0, decor_info_id: 1})
      end)

      report(state, request(rid, @outside, decor_id: rid))
      report(state, request(rid, @inside, decor_id: rid))
      flush()

      # The outside door is a "Concealed Door" (Opening), the inside one its Exiting twin.
      zone = zone_state(key)

      assert length(zone.housing.doors) == 2

      for %{guids: guids, position: {_, y, _}} <- zone.housing.doors do
        assert [guid] = guids
        unit = zone.zone_creatures.creatures[guid]
        assert unit.entity.creature_id == if(y < -760, do: 47_118, else: 47_115)
        assert ServerEntityCreate.from_creature(unit).active_prop_id == 0
      end

      [%{guids: [door]} | _] = zone.housing.doors
      :ok = Instance.activate_unit(key, state.session_data.entity_guid, door, :cast)
      assert_receive {:teleport_to, %{position: inside, world_id: @house}}, 4_000
      assert inside == @inside
    end

    test "using the door moves the player to the other side, and back", %{character: character, state: state} do
      {rid, state} = home(state, character)
      report(state, request(rid, @outside))
      report(state, request(rid, @inside))
      flush()

      # Outside (the entrance): in.
      Housing.zone_request(state.session_data, {:door, %{residence: {1, rid}}})
      assert_receive {:teleport_to, %{position: inside, rotation: {yaw_in, _, _}, world_id: @house}}, 2_000
      assert inside == @inside

      {:ok, packets, state} = BezgelorProtocol.Teleport.teleport_to(state, %{world_id: @house, position: inside, rotation: {yaw_in, 0.0, 0.0}, zone_id: nil})
      assert {:server_world_enter, _} = List.keyfind(packets, :server_world_enter, 0)
      state = enter_world(state)
      assert state.session_data.zone_key == {@house, elem(state.session_data.zone_key, 1)}

      # Inside: out, and facing away from the door.
      Housing.zone_request(state.session_data, {:door, %{residence: {1, rid}}})
      assert_receive {:teleport_to, %{position: outside, rotation: {yaw_out, _, _}}}, 2_000
      assert outside == @outside
      assert_in_delta abs(yaw_out - yaw_in), :math.pi(), 0.01
    end

    test "the Remodel panel's preview of a door does not move the door's unit",
         %{character: character, state: state} do
      {rid, state} = home(state, character)
      key = state.session_data.zone_key
      {:ok, _} = BezgelorDb.Inventory.modify_currency(character.id, :gold, 100_000)
      report(state, request(rid, @outside))
      report(state, request(rid, @inside))

      # Picking a door in the panel: the client reports the shown door and the picked one with
      # decor id 0, a few metres off the door (a real session: 4 to 6 m along, 3.4 m lower), and
      # nothing with the real id after the remodel.
      {x, y, z} = @outside
      preview = {x - 5.5, y - 3.4, z - 1.8}
      report(state, request(rid, preview, decor_id: 0))
      report(state, request(rid, preview, decor_id: 0, info: 655))
      remodel(state, rid, 655)
      report(state, request(rid, preview, decor_id: 0, info: 655))
      assert %{door_decor_info_id: 655} = Db.get(rid)

      places = zone_state(key).housing.doors |> Enum.map(& &1.position) |> Enum.sort()
      assert places == Enum.sort([@outside, @inside]), "the preview moved the door's unit"

      flush()
      Housing.zone_request(state.session_data, {:door, %{residence: {1, rid}}})
      assert_receive {:teleport_to, %{position: @inside, world_id: @house}}, 2_000
    end

    test "a door not reported yet is refused", %{character: character, state: state} do
      {rid, state} = home(state, character)
      flush()
      Housing.zone_request(state.session_data, {:door, %{residence: {1, rid}}})
      refute_receive {:teleport_to, _}, 300
    end
  end

  describe "the places" do
    test "the lower door is the inside; arriving outside faces away from the door" do
      doors = [
        %{decor_id: 1, decor_info_id: 633, position: @inside, rotation: List.to_tuple(@rotation), guids: [1]},
        %{decor_id: 2, decor_info_id: 633, position: @outside, rotation: List.to_tuple(@rotation), guids: [2]}
      ]

      assert Doors.side(doors, {1500.0, -711.0, 1440.0}) == :outside
      assert Doors.side(doors, {1480.0, -811.0, 1444.0}) == :inside
      assert {:ok, %{side: :inside}} = Doors.destination(doors, {1500.0, -711.0, 1440.0})
      assert {:ok, %{side: :outside}} = Doors.destination(doors, {1480.0, -811.0, 1444.0})
      assert {:error, :no_doors} = Doors.destination([], {0.0, 0.0, 0.0})
      assert {:error, :one_door} = Doors.destination([hd(doors)], {0.0, 0.0, 0.0})
    end
  end

  # Every unit of a house door that stands in the zone.
  defp door_units(zone) do
    for({guid, %{entity: %{creature_id: id}}} <- zone.zone_creatures.creatures, id in [72_338, 47_115, 47_118], do: guid)
    |> Enum.sort()
  end

  defp remodel(state, rid, door) do
    request = %{
      residence: {1, rid},
      wallpaper: 0,
      roof: 0,
      entryway: 0,
      door: door,
      sky: 0,
      music: 0,
      ground: 0,
      operation: 1
    }

    Housing.zone_request(state.session_data, {:remodel, request})
    _ = zone_state(state.session_data.zone_key)
    :ok
  end

  defp flush do
    receive do
      {:"$gen_cast", {:send_packet, _, _}} -> flush()
    after
      50 -> :ok
    end
  end
end
