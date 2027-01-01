defmodule BezgelorWorld.Housing.PlugSourcesTest do
  @moduledoc """
  The plugs and remodel options of a home whose FABkit or unlock item had no source, end to end: the item is bought
  with the client's own message, then the plug is built or the option chosen in the residence's zone. Every FABkit and
  every unlock item of `decor_vendors.json` goes through it, so an item that is sold and unlocks nothing is found here.
  An unlock item is a channel of 6 s, so of the items of one spell the first is used with the client's message and the
  rest are used up as the end of that cast does it. The test process is the owner's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorData.{DecorSources, Store}
  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorDb.{AccountCurrencies, Achievements, Inventory, Reputations}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.{ServerStoreOffers, ServerVendorItemsUpdated}
  alias BezgelorWorld.{Housing, Instances, ItemUse, LiveEvents, Vendor}
  alias BezgelorWorld.Handler.{ItemUseHandler, VendorPurchaseHandler}
  alias BezgelorWorld.Housing.{Commands, Rules}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  import Bitwise

  @open 625
  @deckard 26_949
  @nanami 72_975
  @mika 10_004
  @peddler_cal 68_080
  @fabkit 164
  @renown 2
  @shade_silver 6
  # The headings of the goods that are no decor
  @kits 755_533
  @remodels 134_720
  # HousingWallpaperInfo.flags: which list of the Remodel window an option is in
  @kinds [sky: 0x40, music: 0x100, ground: 0x200]
  @interior 0x1 ||| 0x4 ||| 0x8 ||| 0x10
  # A room of the Spacious Granok House (WorldZone)
  @room 412

  setup do
    before = LiveEvents.overrides()
    Application.put_env(:bezgelor_world, :live_event_overrides, %{})
    Vendor.reset_session()

    # (the achievements in the database, as in a running server)
    env = [
      housing_build_ms: 20,
      housing_buff_tick_ms: 100_000,
      progress_store: BezgelorWorld.Progress.DbStore
    ]

    old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
    Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :live_event_overrides, before)

      for {k, v} <- old do
        if v == nil,
          do: Application.delete_env(:bezgelor_world, k),
          else: Application.put_env(:bezgelor_world, k, v)
      end

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)
  end

  # -- what is sold ---------------------------------------------------------------------

  test "the FABkits and the remodel options have a heading of their own in Vendor Deckard's window, which still fits" do
    {:ok, %{categories: categories, items: items} = window} = Vendor.open(@deckard, 9)

    under = fn text ->
      heading = Enum.find(categories, &(&1.localised_text_id == text))
      assert heading, "no heading of text #{text}"
      for %{category_index: i, item_id: id} <- items, i == heading.index, do: id
    end

    {kits, remodels} = {under.(@kits), under.(@remodels)}
    # Halon Ring's FABkit and the deed to the Black-Hole House; a sky and a track
    assert Enum.all?([90_492, 83_648], &(&1 in kits))
    assert Enum.all?([83_637, 84_006], &(&1 in remodels))

    assert length(kits) + length(remodels) ==
             length(goods(@deckard, &(&1[:group] in [@kits, @remodels])))

    {:ok, writer} = ServerVendorItemsUpdated.write(window, PacketWriter.new())
    assert byte_size(PacketWriter.to_binary(writer)) < ServerStoreOffers.limits().bytes
  end

  test "Nanami's own FABkit is sold by another vendor: she is only met once it is built" do
    [kit] = kits(Data.plug(550))
    assert kit in Enum.map(goods(@deckard), & &1.item_id)
    refute kit in Enum.map(goods(@nanami), & &1.item_id)
  end

  test "what is held back or of a party no vendor sells" do
    sold = for %{goods: goods} <- DecorSources.vendors(), %{item_id: id} <- goods, do: id

    # The Winterfest sky that waits to be seen on a plot, the Starfall sky, and the four of the Boom-Box
    assert Enum.filter([85_125, 86_219, 44_805, 44_806, 44_807, 44_808], &(&1 in sold)) == []
  end

  test "Shade's Eve's FABkits are sold for its own money while it is on" do
    for {event, on?} <- [{:off, false}, {:on, true}] do
      LiveEvents.override("shades_eve", event)
      {:ok, %{items: items}} = Vendor.open(@peddler_cal, 9)
      ids = Enum.map(items, & &1.item_id)
      assert Enum.all?([49_084, 49_715], &(&1 in ids == on?))
    end

    assert [{@shade_silver, 100}, _] = Vendor.buy_price(49_084)
    assert [{@shade_silver, 100}, _] = Vendor.buy_price(49_715)
  end

  test "a reputation vendor sells its recorded FABkit at the recorded standing" do
    {owner, state} = at_home(166)
    # The Deradune Biome's FABkit, for 16,000 with The Deradune Watch (Faction2 609), in credits
    kit = 31_358
    [{1, price}, _] = Vendor.buy_price(kit)
    {:ok, _} = Inventory.modify_currency(owner.id, :gold, price)

    Reputations.save(owner.id, 609, 15_999)
    buy(state, @mika, kit)
    assert Inventory.count_item(owner.id, kit) == 0

    Reputations.save(owner.id, 609, 16_000)
    buy(state, @mika, kit)
    assert Inventory.count_item(owner.id, kit) == 1
    assert (Inventory.money(owner.id)[1] || 0) == 0
  end

  # -- from the vendor to the plot ------------------------------------------------------

  test "every FABkit of Deckard and Nanami is bought for renown and builds its plug" do
    {owner, state} = at_home(166)
    rid = Housing.residence_of(owner.id).id
    {:ok, _} = Inventory.modify_currency(owner.id, :renown, 1_000_000)

    sold = for v <- [@deckard, @nanami], %{item_id: id} <- goods(v), kit?(id), do: {v, id}
    assert length(sold) == 15

    for {vendor, kit} <- sold do
      plug = Enum.find(Data.plugs(), &(public?(&1) and kit in kits(&1)))
      assert plug, "FABkit #{kit} is of no plug a player can choose"
      renown = Inventory.money(owner.id)[@renown]
      [{@renown, price}, _] = Vendor.buy_price(kit)

      # (without it: refused)
      refute build(state, rid, plug, kit), "plug #{plug.id} was built without its FABkit"

      buy(state, vendor, kit)
      assert Inventory.count_item(owner.id, kit) == 1, "FABkit #{kit} was not bought"
      assert Inventory.money(owner.id)[@renown] == renown - price

      assert build(state, rid, plug, kit), "plug #{plug.id} was refused"
      assert Inventory.count_item(owner.id, kit) == 0
      clear(state, rid, plug)
    end
  end

  test "every item that unlocks a plug is used up, and the plug can be had after it" do
    {owner, state} = at_home(166)
    rid = Housing.residence_of(owner.id).id
    rich(owner)

    for {id, cast?} <- unlock_items(&plug_of/1), plug = plug_of(id) do
      refute build(state, rid, plug, nil), "plug #{plug.id} was not locked"
      use_up(owner, state, id, cast?)
      assert build(state, rid, plug, nil), "item #{id} did not unlock plug #{plug.id}"
      clear(state, rid, plug)
    end
  end

  test "every item that unlocks a remodel option is used up, and the option can be chosen after it" do
    {owner, state} = at_home(166)
    rid = Housing.residence_of(owner.id).id
    rich(owner)

    items = unlock_items(&option_of/1)
    assert length(items) == 33

    Enum.reduce(items, [], fn {id, cast?}, bought ->
      option = option_of(id)

      # (the client's rows of the ground 280 and the sky 279 share one unlock: bought, the one gives the other)
      free? = option.unlockIndex in bought
      assert remodel(state, rid, option) == free?, "option #{option.id} was not locked"
      use_up(owner, state, id, cast?)
      assert remodel(state, rid, option), "item #{id} did not unlock option #{option.id}"
      [option.unlockIndex | bought]
    end)
  end

  test "a sky of the Cosmic Rewards asks for its item used and for the points of its step" do
    {owner, state} = at_home(166)
    rid = Housing.residence_of(owner.id).id
    rich(owner)
    # Sky 228, unlocked by item 81243 of the step at 122,000 Cosmic Reward Points
    {item, sky, points} = {81_243, Data.wallpaper(228), 122_000}

    use_up(owner, state, item, false)
    {:ok, _} = AccountCurrencies.add(owner.account_id, 8, points - 1, "test")
    refute remodel(state, rid, sky), "the sky was open one point below its step"
    {:ok, ^points} = AccountCurrencies.add(owner.account_id, 8, 1, "test")
    assert remodel(state, rid, sky)
  end

  # -- the items ------------------------------------------------------------------------

  defp goods(creature, which \\ fn _ -> true end),
    do:
      Enum.find(DecorSources.vendors(), &(&1.creature_id == creature)).goods |> Enum.filter(which)

  # What Deckard and Nanami sell that unlocks one of `what`: `{item id, is it the first of its spell?}`.
  defp unlock_items(what) do
    ids =
      for v <- [@deckard, @nanami],
          %{item_id: id} <- goods(v, &(&1[:group] in [@kits, @remodels])),
          checklist(id) != nil and what.(id) != nil,
          do: id

    first = ids |> Enum.uniq_by(&Store.get_item_special(&1).spell4IdOnActivate) |> MapSet.new()
    for id <- ids, do: {id, id in first}
  end

  defp kit?(id) do
    {:ok, item} = Store.get(:items, id)
    item.type_id == @fabkit and checklist(id) == nil
  end

  # The achievement (type 80) whose checklist names the item: `BezgelorWorld.Progress.Engine` completes it.
  defp checklist(item_id) do
    rows =
      for %{objectId: ^item_id, achievementId: id} <- Store.list(:achievement_checklists),
          consumed?(id),
          do: id

    List.first(rows)
  end

  defp consumed?(id), do: match?({:ok, %{achievementTypeId: 80}}, Store.get(:achievements, id))

  defp option_of(item_id) do
    Enum.find(
      Store.list(:housing_wallpaper_info),
      &asks?(&1.prerequisiteIdUnlock, checklist(item_id))
    )
  end

  defp plug_of(item_id) do
    asked = [:prerequisiteId00, :prerequisiteId01, :prerequisiteId02, :prerequisiteIdUnlock]

    Enum.find(Data.plugs(), fn p ->
      public?(p) and Enum.any?(asked, &asks?(p[&1], checklist(item_id)))
    end)
  end

  defp asks?(prerequisite, achievement) do
    case Store.get_prerequisite(prerequisite || 0) do
      {:ok, row} ->
        Enum.any?(
          0..2,
          &(row[:"prerequisiteTypeId#{&1}"] == 7 and row[:"objectId#{&1}"] == achievement)
        )

      _ ->
        false
    end
  end

  # The items a plug's price asks for (HousingContributionInfo type 2).
  defp kits(plug) do
    for k <- 0..4,
        %{housingContributionTypeId: 2} = row <- [
          Data.contribution(plug[:"housingContributionInfoId0#{k}"])
        ],
        tier <- 0..4,
        id = row[:"item2IdTier0#{tier}"],
        id > 0,
        do: id
  end

  defp public?(plug), do: (plug.flags &&& 0x2) == 0 and plug.housingPlotTypeId in [1, 2, 43, 44]

  # -- the owner ------------------------------------------------------------------------

  defp rich(owner) do
    for {kind, amount} <- [gold: 2_000_000_000, renown: 1_000_000],
        do: {:ok, _} = Inventory.modify_currency(owner.id, kind, amount)
  end

  # Buy one of `item_id` from `creature` with ClientVendorPurchase. Vendor Deckard stands at the home; the others are
  # opened without a unit, as the window has none to be near to then.
  defp buy(state, creature, item_id) do
    {:ok, %{items: items}} = Vendor.open(creature, unit(state, creature))
    %{index: index} = Enum.find(items, &(&1.item_id == item_id))
    VendorPurchaseHandler.handle(<<index::little-32, 1::little-32>>, state)
  end

  defp unit(%{session_data: %{zone_key: {world, id}}}, creature) do
    zone = :sys.get_state(Instance.via_tuple(world, id))

    Enum.find_value(zone.zone_creatures.creatures, fn {guid, c} ->
      if c.entity.creature_id == creature, do: guid
    end)
  end

  # Put `item_id` in the bags and use it (`cast?`: with ClientItemUse); returns once its achievement is complete.
  defp use_up(owner, state, item_id, cast?) do
    {:ok, _} = Inventory.add_item(owner.id, item_id, 1)

    %{id: guid, slot: slot} =
      Enum.find(Inventory.get_items(owner.id, :bag), &(&1.item_id == item_id))

    used? = fn -> Inventory.count_item(owner.id, item_id) == 0 end

    # (a press while the channel of another item goes on is refused: it is pressed again)
    if cast?,
      do:
        assert(
          Enum.any?(1..4, fn _ -> press(state, slot) && soon?(used?, 7_000) end),
          "item #{item_id} was not used up"
        ),
      else:
        ItemUse.consume(
          %{guid: guid, character_id: owner.id, zone: state.session_data.zone_key},
          self()
        )

    assert used?.()
    done = fn -> Achievements.completed_any?(owner.id, [checklist(item_id)]) end

    assert soon?(done, 5_000),
           "item #{item_id} did not complete achievement #{checklist(item_id)}"
  end

  defp press(state, slot), do: ItemUseHandler.handle(use_packet(slot), state)

  # CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_packet(slot) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(System.unique_integer([:positive]) |> rem(1_000_000))
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(slot)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_bits(0, 9)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.write_float32(0.0)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # -- the residence --------------------------------------------------------------------

  # Build `plug` on the first plot it fits (true when it stands or is being built), paid with one `kit`.
  defp build(state, rid, plug, kit) do
    plot = plot_for(plug)

    paid =
      for k <- 0..4, do: for(t <- 0..4, do: if(kit && tier(plug, k, t) == kit, do: 1, else: 0))

    plug_request(state, rid, plot, plug.id, 1, paid)
    row(rid, plot.index).plug_item_id == plug.id
  end

  defp tier(plug, k, t) do
    case Data.contribution(plug[:"housingContributionInfoId0#{k}"]) do
      nil -> nil
      row -> row[:"item2IdTier0#{t}"]
    end
  end

  defp clear(state, rid, plug) do
    plot = plot_for(plug)

    if plot.index != 0,
      do: plug_request(state, rid, plot, 0, 2, List.duplicate([0, 0, 0, 0, 0], 5))
  end

  defp plot_for(plug), do: Enum.find(plots(), &(Rules.plug_fits?(&1, plug) == :ok))

  defp plots, do: Rules.default_plots(Data.residence_property())

  defp plug_request(state, rid, plot, plug_id, operation, contributions) do
    Housing.zone_request(state.session_data, {
      :plug,
      %{
        residence: {1, rid},
        plot_info_id: plot.plot_info_id,
        plug_item_id: plug_id,
        plug_facing: 0,
        operation: operation,
        contributions: contributions
      }
    })

    settled(state)
  end

  # An interior option is chosen for a slot of a room, the rest for the residence.
  defp remodel(state, rid, option), do: remodel(state, rid, option, kind(option))

  defp remodel(state, rid, option, :interior) do
    entry = %{flags: @room, hook_index: 2, decor_info_id: option.id}
    Housing.zone_request(state.session_data, {:interior_wallpaper, %{decor: [entry]}})
    settled(state)

    Enum.any?(
      Db.load(rid).decor,
      &match?(%{decor_type: 3, decor_info_id: id} when id == option.id, &1)
    )
  end

  defp remodel(state, rid, option, {key, field}) do
    untouched = Map.new(~w(wallpaper roof entryway door sky music ground)a, &{&1, 0})

    request =
      untouched |> Map.put(key, option.id) |> Map.merge(%{residence: {1, rid}, operation: 1})

    Housing.zone_request(state.session_data, {:remodel, request})
    settled(state)
    Map.get(Db.get(rid), field) == option.id
  end

  defp kind(option) do
    case Enum.find(@kinds, fn {_, bit} -> (option.flags &&& bit) != 0 end) do
      {:sky, _} -> {:sky, :sky_wallpaper_id}
      {:music, _} -> {:music, :music_id}
      {:ground, _} -> {:ground, :ground_wallpaper_id}
      nil when (option.flags &&& @interior) != 0 -> :interior
    end
  end

  defp settled(%{session_data: %{zone_key: {world, id}}}),
    do: {:ok, _} = GenServer.call(Instance.via_tuple(world, id), {:housing, :summary}, 15_000)

  defp row(rid, index),
    do: BezgelorDb.Repo.get_by(BezgelorDb.Schema.ResidencePlot, residence_id: rid, index: index)

  defp at_home(faction_id) do
    account = create_account()

    owner =
      create_character!(account.id, %{
        race: 1,
        faction_id: faction_id,
        level: 50,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    {_, state} = Commands.run(["home"], enter_world(state))
    {owner, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end
end
