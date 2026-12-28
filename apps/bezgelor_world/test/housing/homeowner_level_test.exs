defmodule BezgelorWorld.Housing.HomeownerLevelTest do
  @moduledoc """
  A residence is the unlock: the Stuck window's Go Home, the recall menu's House and Take me home all go by
  owning one, not by the level. So nothing a player does below `Housing.min_level/0` may make one on the way
  (GitHub #1687: a level 7 character reached its sky plot with /stuck). The test process is the player's connection.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.Housing.ServerHousingResult
  alias BezgelorWorld.{Housing, Instances, Inventory}
  alias BezgelorWorld.Handler.{HousingHandler, StuckHandler}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.InstanceSupervisor

  @open 625
  @house 1229
  # Item2 30596, Coffee Table (Graffiti): decor any level can buy for a few copper from Merchant Weeboo in Illium.
  @coffee_table 30_596
  # ClientStuck's action RecallHouse.
  @recall_house 2

  setup do
    ensure_realm()

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key),
          do: stop({world, id})
    end)

    :ok
  end

  defp stop({world, id} = key) do
    Instances.force_reset(key)
    InstanceSupervisor.stop_instance(world, id)
  end

  defp player(level) do
    {account, character} =
      account_with_character(%{
        level: level,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    {character,
     %Connection{
       connection_type: :world,
       state: :authenticated,
       buffer: <<>>,
       session_data: %{account_id: account.id}
     }}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _] = packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {packets, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp world_of(packets) do
    {_, <<low, high, _::binary>>} = List.keyfind(packets, :server_world_enter, 0)
    Bitwise.band(low + high * 256, 0x7FFF)
  end

  # The residence id of ServerHousingBasics: not 0 shows the Stuck window's Go Home button.
  defp home_button_id(packets) do
    {_, <<id::little-64, _::binary>>} = List.keyfind(packets, :server_housing_basics, 0)
    id
  end

  defp use_decor(state, character) do
    {:ok, model} = Inventory.add(Inventory.load(character.id), @coffee_table, 1)
    {:ok, _} = Inventory.commit(model)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(coffee_table(character).id, 64)
      |> PacketWriter.to_binary()

    HousingHandler.handle(:client_housing_add_item_to_crate, payload, state)
  end

  defp coffee_table(character),
    do:
      character.id
      |> Inventory.load()
      |> Inventory.items()
      |> Enum.find(&(&1.item_id == @coffee_table))

  defp go_home_from_stuck(state) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(@recall_house, 3)
      |> PacketWriter.write_bits(1, 32)
      |> PacketWriter.to_binary()

    StuckHandler.handle(payload, state)
  end

  # The client's "You are not a homeowner." (PlayerNotAHomeowner; with a name it would speak of someone else).
  defp assert_not_a_homeowner(reply) do
    refusal = Housing.encode(%ServerHousingResult{residence_id: 0, player_name: "", result: 5})
    assert {:reply_multi_world_encrypted, [^refusal], state} = reply
    state
  end

  test "decor used at level 7 makes no residence, so /stuck has no home to go to" do
    {character, state} = player(7)
    {_, state} = log_in(state, character)

    reply = use_decor(state, character)
    refute Housing.residence_of(character.id), "the decor item made a residence at level 7"
    state = assert_not_a_homeowner(reply)
    assert coffee_table(character), "the refused decor item is gone from the bags"

    # The Stuck window: no Go Home button after the next loading screen, and the request itself is refused.
    state = Connection.leave_world(state)
    {packets, state} = log_in(state, character)
    assert home_button_id(packets) == 0
    assert {:reply_multi_world_encrypted, [{:server_chat, _}], _} = go_home_from_stuck(state)
  end

  test "decor used at level 14 goes to the crate" do
    {character, state} = player(14)
    {_, state} = log_in(state, character)

    assert {:reply_multi_world_encrypted, [_ | _], _} = use_decor(state, character)
    refute coffee_table(character)
    assert %{crated: 1} = BezgelorDb.Housing.decor_counts(Housing.residence_of(character.id).id)
  end

  test "Take me home below the level leaves a visitor where it is" do
    {host, _} = player(14)
    {:ok, home} = Housing.ensure_residence(host)
    {visitor, state} = player(7)
    {_, state} = log_in(state, visitor)
    {packets, state} = Housing.visit(state, %{player_name: host.name, target: {0, 0}})
    assert world_of(packets) == @house
    state = enter_world(state)
    key = state.session_data.zone_key

    assert Housing.zone(home.id) ==
             BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)

    reply = HousingHandler.handle(:client_housing_take_me_home, <<>>, state)
    refute Housing.residence_of(visitor.id), "Take me home made a residence at level 7"
    state = assert_not_a_homeowner(reply)
    assert state.session_data.zone_key == key
  end

  test "a visitor below the level whose host's residence closed logs in where it came from" do
    {host, _} = player(14)
    {:ok, _} = Housing.ensure_residence(host)
    {visitor, state} = player(7)
    {_, state} = log_in(state, visitor)
    {_, state} = Housing.visit(state, %{player_name: host.name, target: {0, 0}})
    state = enter_world(state)
    key = state.session_data.zone_key

    state = Connection.leave_world(state)
    _ = Manager.call(:list)
    stop(key)

    {packets, _} = log_in(state, visitor)
    refute Housing.residence_of(visitor.id), "logging in made a residence at level 7"
    assert world_of(packets) == @open
    assert home_button_id(packets) == 0
  end

  test "a residence owned before the level (the store's, a GM's) is still home" do
    {character, state} = player(7)
    {:ok, residence} = Housing.ensure_residence(character)
    {packets, state} = log_in(state, character)
    assert home_button_id(packets) == residence.id
    assert {:ok, _} = go_home_from_stuck(state)
    assert {:reply_multi_world_encrypted, [_ | _], _} = use_decor(state, character)
    refute coffee_table(character)
  end
end
