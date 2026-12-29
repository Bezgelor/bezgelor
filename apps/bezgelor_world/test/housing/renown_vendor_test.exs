defmodule BezgelorWorld.Housing.RenownVendorTest do
  @moduledoc """
  The renown vendor of the housing arrival platform (Creature2 68423 Sergeant Syrrus, 68424 Agent
  Tetch): a residence's zone has both, each shown to its own faction's players only, on the map's
  hologram stand, as a hologram, with the stock of the capital's vendor. The test process is the
  player's connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.{CreatureVisualEffects, Store}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Instances, Vendor}
  alias BezgelorWorld.Housing.{Commands, Exit, RenownVendor}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @syrrus 68_423
  @tetch 68_424
  @exile 167
  @dominion 166
  # Prerequisite.tbl type 250 (BaseFaction), comparison 1 (Equal).
  @base_faction 250
  @equal 1

  # Logs a character of `faction_id` in and takes it home; its connection state in the residence.
  defp at_home(race, faction_id) do
    unique = System.unique_integer([:positive])
    {:ok, account} = Accounts.create_account("renown#{unique}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "RenownRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Renown#{unique}",
        sex: 0,
        race: race,
        class: 1,
        faction_id: faction_id,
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

    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {_, state} = Commands.run(["home"], enter_world(state))
    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  # The vendors' units in the player's residence, `%{creature_id => unit_id}`.
  defp vendors(%{session_data: %{zone_key: {world, id}}}) do
    zone = :sys.get_state(Instance.via_tuple(world, id))

    for {unit, %{entity: %{creature_id: creature}}} <- zone.zone_creatures.creatures,
        creature in [@syrrus, @tetch],
        into: %{},
        do: {creature, unit}
  end

  defp hidden(%{session_data: %{zone_key: key, entity_guid: guid}}),
    do: Instance.hidden_units(key, guid)

  test "an Exile at home is shown Sergeant Syrrus and not Agent Tetch" do
    state = at_home(1, @exile)
    assert %{@syrrus => syrrus, @tetch => tetch} = vendors(state)
    refute MapSet.member?(hidden(state), syrrus)
    assert MapSet.member?(hidden(state), tetch)
  end

  test "a Dominion player at home is shown Agent Tetch and not Sergeant Syrrus" do
    state = at_home(1, @dominion)
    assert %{@syrrus => syrrus, @tetch => tetch} = vendors(state)
    refute MapSet.member?(hidden(state), tetch)
    assert MapSet.member?(hidden(state), syrrus)
  end

  test "each vendor's faction is the one its client visibility prerequisite names" do
    for {player_faction, %{creature_id: id}} <- RenownVendor.spawn_defs() do
      {:ok, %{prerequisiteIdVisibility: gate}} = Store.get_creature_full(id)

      assert {:ok,
              %{
                prerequisiteTypeId0: @base_faction,
                prerequisiteComparisonId0: @equal,
                value0: ^player_faction,
                prerequisiteTypeId1: 0,
                prerequisiteTypeId2: 0
              }} = Store.get_prerequisite(gate)
    end
  end

  test "both stand on the platform, within reach of the arrival point and clear of the exit teleporter" do
    {:ok, %{position: arrival}} = BezgelorProtocol.Teleport.world_location(17_419)
    {:ok, %{position: exit}} = BezgelorProtocol.Teleport.world_location(Exit.location_id())

    for {_faction, %{position: [x, y, z]}} <- RenownVendor.spawn_defs() do
      assert distance({x, y, z}, arrival) < 8.0
      assert distance({x, y, z}, exit) > 8.0
    end
  end

  test "each is a hologram, by the effects of its client action set" do
    assert CreatureVisualEffects.get(@syrrus) == [12_397, 21_423]
    assert CreatureVisualEffects.get(@tetch) == [19_670, 20_205]
  end

  test "each is offered as a vendor and sells what the capital's vendor of its name sells" do
    for {housing, capital} <- [{@syrrus, 51_882}, {@tetch, 40_534}] do
      assert Vendor.offered?(housing)
      assert {:ok, %{items: [_ | _] = items}} = Vendor.stock(housing)
      assert {:ok, %{items: ^items}} = Vendor.stock(capital)
    end
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
