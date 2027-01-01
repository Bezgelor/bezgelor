defmodule BezgelorWorld.Housing.DecorVendorTest do
  @moduledoc """
  Vendor Deckard (Creature2 26949) on the housing arrival platform, and the decor other vendors sell from
  `decor_vendors.json`: his place at every home, his headings and prices, the standing the reputation vendors'
  goods ask for and the holidays' goods in their holiday only. The test process is the player's connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.{DecorSources, Store}
  alias BezgelorDb.Reputations
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}

  alias BezgelorProtocol.Packets.World.{
    ServerGenericError,
    ServerStoreOffers,
    ServerVendorItemsUpdated
  }

  alias BezgelorWorld.{Faction, Instances, Inventory, LiveEvents, Vendor}
  alias BezgelorWorld.Housing.{Commands, DecorVendor, Exit, RenownVendor}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @deckard 26_949
  @nanami 72_975
  # Lord Gavius (Dominion) and the Reputation Dispensary A.R.S. (both factions) in Grimvault
  @gavius 38_265
  @dispensary 38_287
  @crusade 925
  @alliance 913
  @peddler_cal 68_080
  @salesbot 72_585
  @renown 2
  @shade_silver 6

  setup do
    before = LiveEvents.overrides()
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Vendor.reset_session()

    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, before) end)
  end

  defp holiday(on), do: Application.put_env(:bezgelor_world, :live_event_overrides, on)

  # -- at home --------------------------------------------------------------------------

  for {race, faction} <- [{1, 167}, {1, 166}] do
    test "he stands at the home of a player of faction #{faction}, shown and never hostile" do
      state = at_home(unquote(race), unquote(faction))
      %{zone_key: {world, id} = key, entity_guid: guid} = state.session_data
      zone = :sys.get_state(Instance.via_tuple(world, id))

      assert [{unit, creature}] =
               Enum.filter(zone.zone_creatures.creatures, fn {_, c} ->
                 c.entity.creature_id == @deckard
               end)

      refute MapSet.member?(Instance.hidden_units(key, guid), unit)

      refute Faction.client_disposition(unquote(faction), creature.entity.faction, %{}) ==
               :hostile

      assert creature.script_flags.passive
      assert Vendor.offered?(@deckard)
    end
  end

  test "his spot is near the arrival point and clear of the teleporter and the renown vendor" do
    %{position: [x, y, z]} = DecorVendor.spawn_def()
    {:ok, %{position: arrival}} = BezgelorProtocol.Teleport.world_location(17_419)
    {:ok, %{position: exit}} = BezgelorProtocol.Teleport.world_location(Exit.location_id())
    [{_, %{position: [rx, ry, rz]}} | _] = RenownVendor.spawn_defs()

    assert distance({x, y, z}, arrival) < 6.0
    assert distance({x, y, z}, exit) > 8.0
    assert distance({x, y, z}, {rx, ry, rz}) > 3.0
  end

  test "his display is the client's for him" do
    {:ok, %{creature2DisplayGroupId: group}} = Store.get_creature_full(@deckard)
    assert group == 23_925
    assert DecorVendor.spawn_def().display_info == 21_338
  end

  # -- his goods ------------------------------------------------------------------------

  test "his window has a heading for each decor category and every good under one" do
    assert {:ok, %ServerVendorItemsUpdated{categories: categories, items: items}} =
             Vendor.open(@deckard, 9)

    assert Enum.map(categories, & &1.index) == Enum.to_list(1..length(categories))
    texts = for c <- categories, do: elem(BezgelorData.get_text(c.localised_text_id), 1)
    assert "Statues, Sculptures" in texts
    assert texts == Enum.uniq(texts)

    indexes = MapSet.new(categories, & &1.index)
    assert Enum.all?(items, &(&1.category_index in indexes))
    assert length(items) > 600
  end

  test "his window fits one message of the client" do
    {:ok, window} = Vendor.open(@deckard, 9)
    {:ok, writer} = ServerVendorItemsUpdated.write(window, PacketWriter.new())
    # (the size our largest messages keep to, about a third of what the client takes)
    assert byte_size(PacketWriter.to_binary(writer)) < ServerStoreOffers.limits().bytes
  end

  test "every good of his and of Nanami's costs renown, by its quality" do
    prices = %{1 => 1000, 2 => 1000, 3 => 1250, 4 => 5000, 5 => 25_000, 6 => 25_000}

    for creature <- [@deckard, @nanami], %{item_id: id} <- decor(creature) do
      {:ok, item} = Store.get(:items, id)
      assert [{currency, amount}, _] = Vendor.buy_price(id)
      assert amount > 0, "item #{id} is free"

      # (where the client has a price of its own, that one)
      if is_map_key(DecorSources.prices(), id),
        do: assert({currency, amount} == {@renown, prices[item.quality_id]}, "item #{id}")
    end
  end

  test "a purchase takes the renown shown and gives the decor item" do
    {:ok, %{items: items}} = Vendor.open(@deckard, 9)
    good = Enum.find(items, &match?(%{extra_cost1: _}, &1))
    %{type: 2, quantity: price, item_or_currency_id: @renown} = good.extra_cost1

    assert {:ignore, :cannot_afford} =
             Vendor.purchase(bags(), %{@renown => price - 1}, good.index, 1)

    assert {:ok, model, [{@renown, cost}], []} =
             Vendor.purchase(bags(), %{@renown => price}, good.index, 1)

    assert cost == -price
    assert Inventory.has_item_count?(model, good.item_id, 1)
  end

  # -- reputation -----------------------------------------------------------------------

  test "a reputation vendor's decor asks for its recorded standing" do
    {_, character} = account_with_character()
    {:ok, %{items: items}} = Vendor.open(@gavius, 9)
    # The Grimvault Crusade at 2000 (row 26223)
    good = Enum.find(items, &(Map.get(&1, :prerequisite_id) == 26_223))
    [{1, price}, _] = Vendor.buy_price(good.item_id)
    money = %{1 => price}

    refused = {:error, %ServerGenericError{error: ServerGenericError.vendor_failed_pre_req()}}
    assert Vendor.purchase(bags(character.id), money, good.index, 1) == refused

    Reputations.save(character.id, @crusade, 1999)
    assert Vendor.purchase(bags(character.id), money, good.index, 1) == refused

    Reputations.save(character.id, @crusade, 2000)
    assert {:ok, _, [{1, _}], []} = Vendor.purchase(bags(character.id), money, good.index, 1)
  end

  test "the vendor of both factions takes the standing of either" do
    {_, character} = account_with_character()
    {:ok, %{items: items}} = Vendor.open(@dispensary, 9)
    good = Enum.find(items, &(Map.get(&1, :prerequisite_id) == 29_845))
    [{1, price}, _] = Vendor.buy_price(good.item_id)

    assert {:error, _} = Vendor.purchase(bags(character.id), %{1 => price}, good.index, 1)
    Reputations.save(character.id, @alliance, 2000)
    assert {:ok, _, _, []} = Vendor.purchase(bags(character.id), %{1 => price}, good.index, 1)
  end

  # -- holidays -------------------------------------------------------------------------

  test "a holiday's decor is on sale only while the holiday is on" do
    for {creature, event} <- [{@peddler_cal, "shades_eve"}, {@salesbot, "winterfest"}] do
      goods = MapSet.new(decor(creature), & &1.item_id)
      assert MapSet.size(goods) >= 10

      holiday(%{event => :off})
      assert MapSet.disjoint?(goods, sold(creature))

      holiday(%{event => :on})
      assert MapSet.subset?(goods, sold(creature))
    end
  end

  test "a holiday good the client asks nothing for has our price, not none" do
    # Grimgourd (Twisted): the client's row names credits and an amount of 0
    {:ok, row} = Store.get(:item_vendor_prices, 83_698)
    assert {row.currencyTypeId0, row.currencyAmount0} == {1, 0}
    assert [{@shade_silver, 10}, {0, 0}] = Vendor.buy_price(83_698)

    holiday(%{"shades_eve" => :on})
    {:ok, %{items: items}} = Vendor.open(@peddler_cal, 9)

    assert %{extra_cost1: %{type: 2, quantity: 10, item_or_currency_id: @shade_silver}} =
             Enum.find(items, &(&1.item_id == 83_698))
  end

  # -- helpers --------------------------------------------------------------------------

  defp decor(creature), do: Enum.find(DecorSources.vendors(), &(&1.creature_id == creature)).goods

  defp sold(creature) do
    {:ok, %{items: items}} = Vendor.open(creature, 9)
    MapSet.new(items, & &1.item_id)
  end

  defp bags(character_id \\ 1), do: Inventory.new(character_id, [])

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp at_home(race, faction_id) do
    account = create_account()

    character =
      create_character!(account.id, %{
        race: race,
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
end
