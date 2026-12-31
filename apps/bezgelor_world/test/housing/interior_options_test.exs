defmodule BezgelorWorld.Housing.InteriorOptionsTest do
  @moduledoc """
  The interior options of the Remodel window (floor, ceiling, trim, walls, lighting, music) belong to one room
  of the house. The client names the room (its WorldZone id) in the entry's flags, and shows an option only in
  the room its ServerHousingResidenceDecor entry names. The test process is the owner's connection.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Housing, as: Db
  alias BezgelorDb.Inventory
  alias BezgelorProtocol.{Connection, PacketReader}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ClientHousing
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.Commands
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  # Two rooms of the Spacious Granok House, as a client reported them walking from one to the other.
  @hall 412
  @room 434
  # HousingWallpaperInfo 6 "Wood" (1000 credits) and 8 "Chua Metal" (5000), and the client's "none".
  @wood 6
  @metal 8
  @none 5
  # The slot of the music, and HousingWallpaperInfo 162 (500,000 credits) and 190 (100,000), two tracks.
  @music 6
  @boulderbacks 162
  @bombing_run 190
  # HousingPlugItem 367, the Spaceship, whose one room is @hall, and the player's place inside it (dev log).
  @spaceship 367
  @in_the_ship {1490.5, -902.2, 1440.0}
  # What the client names where no room reaches: the plot's ground has no zone, the sky plot's is 1136.
  @no_zone 0
  @sky_plot 1136
  @chair 48
  # The longest wait for the zone, whose first tick takes seconds on a busy machine.
  @patience 15_000

  setup do
    ensure_realm()
    place = %{level: 14, world_id: @open, location_x: 10.0, location_y: 20.0, location_z: 30.0}
    {account, owner} = account_with_character(place)

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    connection = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, _} = Inventory.modify_currency(owner.id, :gold, 100_000)
    {state, key} = at_home(connection, owner)

    {:ok,
     owner: owner,
     connection: connection,
     state: state,
     key: key,
     rid: Housing.residence_of(owner.id).id}
  end

  # The owner logs in and goes home: `{state, zone key}`. What the map entries answer is sent to the test too.
  defp at_home(connection, owner) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, connection)

    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    {travel, state} = Commands.run(["home"], state)
    {:reply_multi_world_encrypted, entry, state} = WorldEntryHandler.handle(<<>>, state)

    for {opcode, data} <- travel ++ entry,
        do: send(self(), {:"$gen_cast", {:send_packet, opcode, data}})

    {state, state.session_data.zone_key}
  end

  defp call({world, instance}, request),
    do: GenServer.call(Instance.via_tuple(world, instance), {:housing, request}, @patience)

  # A request of the owner's, done.
  defp ask(ctx, request) do
    Housing.zone_request(ctx.state.session_data, request)
    {:ok, summary} = call(ctx.key, :summary)
    summary
  end

  # What the Remodel window sends for one slot of the room the player stands in.
  defp choose(ctx, room, slot, option) do
    entry = %{flags: room, hook_index: slot, decor_info_id: option}
    untouched = %{flags: 0, hook_index: 0, decor_info_id: 0}
    ask(ctx, {:interior_wallpaper, %{decor: [entry, untouched]}})
  end

  # The interior options as a client files them: `{room, slot} => option`, from the decor messages so far.
  defp shown(seen \\ %{}) do
    receive do
      {:"$gen_cast", {:send_packet, :server_housing_residence_decor, data}} ->
        data |> entries() |> Enum.reduce(seen, &file/2) |> shown()

      {:"$gen_cast", {:send_packet, _, _}} ->
        shown(seen)
    after
      100 -> Map.new(seen, fn {_id, {place, option}} -> {place, option} end)
    end
  end

  defp file(%{decor_info_id: 0, id: id}, seen), do: Map.delete(seen, id)

  defp file(%{decor_type: 3} = d, seen),
    do: Map.put(seen, d.id, {{d.flags, d.hook_index}, d.decor_info_id})

  defp file(_other, seen), do: seen

  defp entries(data) do
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _remaining, r} = PacketReader.read_bits(r, 32)

    {entries, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, entry, r} = ClientHousing.decor(r)
        {entry, r}
      end)

    entries
  end

  defp stored(rid),
    do:
      for(
        %{decor_type: 3} = d <- Db.load(rid).decor,
        into: %{},
        do: {{d.zone_id, d.hook_index}, d.decor_info_id}
      )

  test "each room keeps its own, and is sent it again when the home is loaded again", ctx do
    choose(ctx, @hall, 2, @wood)
    choose(ctx, @hall, 4, @wood)
    choose(ctx, @room, 2, @metal)

    all = %{{@hall, 2} => @wood, {@hall, 4} => @wood, {@room, 2} => @metal}
    assert shown() == all
    assert stored(ctx.rid) == all

    # Another option in one room, none in the other.
    choose(ctx, @hall, 2, @metal)
    choose(ctx, @room, 2, @none)
    left = %{{@hall, 2} => @metal, {@hall, 4} => @wood}
    assert stored(ctx.rid) == left

    {world, instance} = ctx.key
    Instances.force_reset(ctx.key)
    InstanceSupervisor.stop_instance(world, instance)
    _ = shown()
    at_home(ctx.connection, ctx.owner)
    assert shown() == left
  end

  test "a purchase from before rooms were saved can be applied in two rooms without another debit", ctx do
    before = Inventory.get_currency(ctx.owner.id, :gold)
    {:ok, _} = Db.update(ctx.rid, %{unlocked_wallpapers: [@wood]})
    legacy = %{decor_type: 3, hook_index: 2, decor_info_id: @wood, plot_index: 0}
    assert {:ok, [%{zone_id: 0}]} = Db.insert_decor(ctx.rid, [legacy])

    {world, instance} = ctx.key
    Instances.force_reset(ctx.key)
    InstanceSupervisor.stop_instance(world, instance)
    _ = shown()
    {state, key} = at_home(ctx.connection, ctx.owner)
    reloaded = %{ctx | state: state, key: key}
    assert stored(ctx.rid) == %{{0, 2} => @wood}
    choose(reloaded, @hall, 2, @wood)
    choose(reloaded, @room, 2, @wood)

    expected = %{{@hall, 2} => @wood, {@room, 2} => @wood}
    assert stored(ctx.rid) == expected
    assert shown() == expected
    assert Db.get(ctx.rid).unlocked_wallpapers == [@wood]
    assert Inventory.get_currency(ctx.owner.id, :gold) == before
  end

  test "an option with no room spends nothing and leaves the whole request unapplied", ctx do
    before = Inventory.get_currency(ctx.owner.id, :gold)
    home = Db.load(ctx.rid)

    entries = [
      %{flags: @hall, hook_index: 2, decor_info_id: @wood},
      %{flags: 0, hook_index: 2, decor_info_id: @metal}
    ]

    ask(ctx, {:interior_wallpaper, %{decor: entries}})
    assert Inventory.get_currency(ctx.owner.id, :gold) == before
    assert Db.get(ctx.rid).unlocked_wallpapers == home.unlocked_wallpapers
    assert stored(ctx.rid) == %{}
    assert shown() == %{}
  end

  test "inside the house, an option chosen where the client knows no room is for the room behind the door", ctx do
    {:ok, _} = Inventory.modify_currency(ctx.owner.id, :gold, 1_000_000)
    before = Inventory.get_currency(ctx.owner.id, :gold)
    {_, _} = Commands.run(["plug", "0", "#{@spaceship}"], ctx.state)
    {world, instance} = ctx.key
    :ok = Instance.player_moved({world, instance}, ctx.state.session_data.entity_guid, @in_the_ship, {0.0, 0.0, 0.0})

    choose(ctx, @no_zone, @music, @boulderbacks)
    assert stored(ctx.rid) == %{{@hall, @music} => @boulderbacks}

    choose(ctx, @sky_plot, @music, @bombing_run)
    assert stored(ctx.rid) == %{{@hall, @music} => @bombing_run}
    assert shown() == %{{@hall, @music} => @bombing_run}

    # Back to the first one, bought already, and then to none.
    choose(ctx, @no_zone, @music, @boulderbacks)
    assert stored(ctx.rid) == %{{@hall, @music} => @boulderbacks}
    assert Inventory.get_currency(ctx.owner.id, :gold) == before - 600_000
    choose(ctx, @no_zone, @music, @none)
    assert stored(ctx.rid) == %{}
  end

  test "only the last choice per room and slot is stored, unlocked and charged", ctx do
    before = Inventory.get_currency(ctx.owner.id, :gold)

    entries =
      for {room, option} <- [{@hall, @metal}, {@room, @wood}, {@hall, @wood}, {@hall, 0}],
          do: %{flags: room, hook_index: 2, decor_info_id: option}

    ask(ctx, {:interior_wallpaper, %{decor: entries}})
    home = Db.load(ctx.rid)
    assert length(Enum.filter(home.decor, &(&1.decor_type == 3))) == 2
    assert home.unlocked_wallpapers == [@wood]
    assert Inventory.get_currency(ctx.owner.id, :gold) == before - 1000
    expected = %{{@hall, 2} => @wood, {@room, 2} => @wood}
    assert stored(ctx.rid) == expected
    assert shown() == expected
  end

  test "a final removal discards a pending purchase and clears the old choice", ctx do
    choose(ctx, @hall, 2, @wood)
    before = Inventory.get_currency(ctx.owner.id, :gold)

    entries =
      for option <- [@metal, @none],
          do: %{flags: @hall, hook_index: 2, decor_info_id: option}

    ask(ctx, {:interior_wallpaper, %{decor: entries}})
    assert stored(ctx.rid) == %{}
    assert shown() == %{}
    assert Db.get(ctx.rid).unlocked_wallpapers == [@wood]
    assert Inventory.get_currency(ctx.owner.id, :gold) == before
  end

  test "one bought for a room is free in the others", ctx do
    before = Inventory.get_currency(ctx.owner.id, :gold)
    choose(ctx, @hall, 2, @wood)
    choose(ctx, @room, 2, @wood)
    assert Inventory.get_currency(ctx.owner.id, :gold) == before - 1000
  end

  test "Crate All and a reset that keeps the decor don't turn them into decor of the same id",
       ctx do
    {:ok, 1} = call(ctx.key, {:grant_decor, @chair, 1})
    choose(ctx, @hall, 2, @wood)
    assert %{crated: 1} = ask(ctx, {:crate_all, {1, ctx.rid}})
    assert stored(ctx.rid) == %{{@hall, 2} => @wood}

    :ok = call(ctx.key, {:reset, keep_decor: true})
    assert [%{decor_info_id: @chair, decor_type: 0}] = Db.load(ctx.rid).decor
  end
end
