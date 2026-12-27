defmodule BezgelorWorld.Housing.PlugUnlockFlowTest do
  @moduledoc """
  A plug that a FABkit unlocks (`HousingPlugItem.prerequisiteIdUnlock`, or `prerequisiteId00` for four houses: an
  achievement of type 80), over the way a player goes: the kit is used from the bags with ClientItemUse, its spell runs and uses it up, the achievement is
  completed and sent, and the residence then takes the plug; after a relog too.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.WriteBehind
  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, Instances, Inventory, Progress}
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.Housing.{Commands, Rules}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @open 625
  @place 1
  @remove 2
  @prerequisite_not_met 32

  # plug => {the item that unlocks it, the achievement}: the client's HousingPlugItem, Prerequisite,
  # AchievementChecklist and Item2 rows.
  @kits %{
    367 => {40_687, 4726},
    543 => {83_625, 6752},
    554 => {86_652, 6950},
    557 => {90_399, 7033},
    524 => {85_824, 6894},
    534 => {83_648, 6767},
    545 => {83_673, 6895},
    547 => {85_728, 6903},
    548 => {85_729, 6896},
    549 => {85_730, 6897},
    555 => {87_939, 6967},
    564 => {91_251, 7076},
    565 => {91_390, 7082},
    567 => {92_111, 7098},
    568 => {92_129, 7101},
    571 => {92_324, 7159},
    574 => {92_546, 7166},
    575 => {92_549, 7167},
    576 => {92_645, 7178},
    577 => {92_653, 7179},
    579 => {92_777, 7202}
  }

  # A plot of the residence for each HousingPlotType of the plugs: {index, HousingPlotInfo}.
  @plots %{43 => {0, 165}, 44 => {0, 165}, 2 => {1, 166}, 1 => {2, 167}}

  setup do
    {account, owner} = account_with_character(%{level: 50, world_id: @open, world_zone_id: 0})

    # The Osun House asks for 300,000 Cosmic Reward Points (account currency 8) as well.
    {:ok, _} = BezgelorDb.AccountCurrencies.add(account.id, 8, 300_000, "test")

    # The achievements are read from their table after a relog, as in the game.
    Application.put_env(:bezgelor_world, :progress_store, Progress.DbStore)
    old = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if old == nil,
        do: Application.delete_env(:bezgelor_world, :housing_build_ms),
        else: Application.put_env(:bezgelor_world, :housing_build_ms, old)

      Progress.stop(owner.id)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end

      Application.put_env(:bezgelor_world, :progress_store, Progress.MemoryStore)
    end)

    {:ok, owner: owner, account: account}
  end

  defp at_home(account, owner) do
    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
      CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

    state = enter_world(state)
    {_packets, state} = Commands.run(["home"], state)
    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    _ = Manager.call(:list)
    state
  end

  defp give(owner, item_id) do
    {:ok, model} = Inventory.add(Inventory.load(owner.id), item_id, 1)
    {:ok, _packets} = Inventory.commit(model)
    held(owner, item_id)
  end

  defp held(owner, item_id),
    do: owner.id |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

  # ClientItemUse of the item where it lies in the bags.
  defp press(state, item) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(System.unique_integer([:positive]))
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(item.index)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(payload, state)
  end

  defp pressed_away?(state, owner, item_id) do
    item = held(owner, item_id)
    if item, do: press(state, item)
    item == nil
  end

  defp request(state, owner, plug, operation) do
    {_index, plot_info} = plot_of(plug)

    Housing.zone_request(state.session_data, {
      :plug,
      %{
        residence: {1, Housing.residence_of(owner.id).id},
        plot_info_id: plot_info,
        plug_item_id: if(operation == @remove, do: 0, else: plug),
        plug_facing: 2,
        operation: operation,
        contributions: List.duplicate([0, 0, 0, 0, 0], 5)
      }
    })

    {world, instance} = state.session_data.zone_key
    GenServer.call(Instance.via_tuple(world, instance), {:housing, :summary})
  end

  defp plot_of(plug), do: Map.fetch!(@plots, Data.plug(plug).housingPlotTypeId)

  defp standing(owner, plug) do
    {index, _} = plot_of(plug)

    BezgelorDb.Repo.get_by(BezgelorDb.Schema.ResidencePlot,
      residence_id: Housing.residence_of(owner.id).id,
      index: index
    ).plug_item_id
  end

  # The achievement ids of the next ServerAchievementUpdate that names `id`.
  defp assert_told(id) do
    assert_receive {:"$gen_cast", {:send_packet, :server_achievement_update, data}}, 3_000
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 1)
    {:ok, _count, reader} = PacketReader.read_bits(reader, 32)
    {:ok, told, reader} = PacketReader.read_bits(reader, 15)
    {:ok, _data0, reader} = PacketReader.read_bits(reader, 32)
    {:ok, _data1, reader} = PacketReader.read_bits(reader, 32)
    {:ok, completed_at, _reader} = PacketReader.read_bits(reader, 64)
    if told == id, do: assert(completed_at > 0), else: assert_told(id)
  end

  defp allowed(owner, plug),
    do: Rules.plug_allowed?(Data.plug(plug), Unit.player_facts(owner, %{type: :player}))

  for {plug, name} <- [{565, "Autumn Park"}, {549, "Arborian Festival"}] do
    test "the kit of the #{name} is used from the bags, and the plug can be placed, after a relog too",
         %{account: account, owner: owner} do
      plug = unquote(plug)
      {item_id, achievement} = @kits[plug]
      Bezgelor.Events.TestHelpers.subscribe([:housing_refused, :housing_plug_placed])
      state = at_home(account, owner)
      item = give(owner, item_id)

      # The kit in the bags is not enough: it has to be used.
      request(state, owner, plug, @place)
      assert_receive {:event, :housing_refused, %{result: @prerequisite_not_met}}
      refute standing(owner, plug) == plug

      press(state, item)
      assert_told(achievement)
      wait_until(fn -> achievement in PlayerCache.get(owner.id).achievements end)
      assert held(owner, item_id) == nil

      request(state, owner, plug, @place)
      assert_receive {:event, :housing_plug_placed, %{plug_item_id: ^plug}}
      refute_received {:event, :housing_refused, _}
      assert standing(owner, plug) == plug

      request(state, owner, plug, @remove)
      refute standing(owner, plug) == plug

      # Out of the game and back in: nothing but the saved rows knows of the use.
      :ok = WriteBehind.flush(owner.id, :all, 15_000)
      Progress.stop(owner.id)
      wait_until(fn -> Progress.whereis(owner.id) == nil end)
      refute achievement in PlayerCache.get(owner.id).achievements

      state = at_home(account, owner)
      request(state, owner, plug, @place)
      assert_receive {:event, :housing_plug_placed, %{plug_item_id: ^plug}}
      refute_received {:event, :housing_refused, _}
      assert standing(owner, plug) == plug
    end
  end

  test "these are all plugs that an item unlocks, each by its own item" do
    asked =
      for plug <- Data.plugs(),
          id <- [plug.prerequisiteId00, plug.prerequisiteIdUnlock],
          id > 0,
          {:ok, %{prerequisiteTypeId0: 7, objectId0: achievement}} <- [
            BezgelorData.Store.get_prerequisite(id)
          ],
          %{type_id: 80, checklist: [%{object_id: item}]} <- [
            BezgelorData.AchievementIndex.definition(achievement)
          ],
          into: %{},
          do: {plug.id, {item, achievement}}

    assert asked == @kits
  end

  test "the migration for plugs that stand gives each the achievement of its own item, and the Osun House none" do
    migration = BezgelorDb.Repo.Migrations.UnlockPlugsThatStand
    file = "priv/repo/migrations/20261227100000_unlock_plugs_that_stand.exs"
    unless Code.ensure_loaded?(migration), do: Code.require_file(file, Path.expand("../../../bezgelor_db", __DIR__))

    pairs =
      for [_, plug, achievement] <- Regex.scan(~r/\((\d+), (\d+)\)/, migration.sql()),
          into: %{},
          do: {String.to_integer(plug), String.to_integer(achievement)}

    assert pairs == for({plug, {_item, achievement}} <- Map.delete(@kits, 543), into: %{}, do: {plug, achievement})
  end

  test "every kit works from the bags at home: it is used up, and its plug, and no other, is unlocked",
       %{account: account, owner: owner} do
    state = at_home(account, owner)
    {:ok, _} = BezgelorDb.Inventory.modify_currency(owner.id, :gold, 1_000_000)
    kits = Enum.sort(@kits)

    results =
      for {plug, {item_id, achievement}} <- kits do
        before = for {id, _} <- kits, allowed(owner, id) == :ok, do: id
        achieved = PlayerCache.get(owner.id).achievements
        give(owner, item_id)

        # The global cooldown of the kit before may still run: press until it takes.
        used =
          soon?(fn -> pressed_away?(state, owner, item_id) end, 5_000) and
            soon?(fn -> allowed(owner, plug) == :ok end)

        now = for {id, _} <- kits, allowed(owner, id) == :ok, do: id
        # The achievements of the kits this use completed: its own, and no other.
        completed =
          for {_, {_, id}} <- kits,
              id in PlayerCache.get(owner.id).achievements and id not in achieved,
              do: id

        request(state, owner, plug, @place)
        {plug, used, completed == [achievement], now -- before, standing(owner, plug)}
      end

    assert results == for({plug, _} <- kits, do: {plug, true, true, [plug], plug})
  end
end
