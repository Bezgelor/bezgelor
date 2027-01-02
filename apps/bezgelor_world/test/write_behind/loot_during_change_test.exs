defmodule BezgelorWorld.WriteBehind.LootDuringChangeTest do
  @moduledoc """
  Loot that arrives while the same material is being changed. The zone gives loot and queues its
  write; the connection crafts, moves and splits in transactions of its own. Neither waits for the
  other, so each may plan from a count the other is about to change. Both changes must count: no
  unit twice and none lost, and the client is told the count that is stored.

  Real concurrency, on separate database connections (the sandbox is in auto mode for this module;
  the rows are committed, then deleted). A third connection holds the row, so that the change has
  read its count and waits to write it when the loot comes.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorData.ScaledItems
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.{Mail, Repo, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.Tradeskills, as: Satchel
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemStackCountUpdate}
  alias BezgelorWorld.Crafting.Payment
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{Crafting, Inventory, RealCommits, SupplySatchel, Tradeskills}
  alias BezgelorWorld.Social.Presence
  alias BezgelorWorld.SupplySatchel.Moves

  @moduletag :database
  @moduletag timeout: 120_000

  # Iron Chunk: Item2 81821, TradeskillMaterial 165.
  @iron 81_821
  @iron_material 165
  # A commodity.
  @other 15_891
  @plasm 14_781
  @yellowbell 14_426
  @serum 14_978
  @scalpels 91_695

  @satchel_row "SELECT 1 FROM character_supply_satchel WHERE character_id = $1 FOR UPDATE"
  @bag_row "SELECT 1 FROM inventory_items WHERE character_id = $1 AND item_id = 81821 FOR UPDATE"

  setup do
    :ok = RealCommits.setup([])
    character = RealCommits.player()
    id = character.id

    WriteBehind.open_session(id)

    Presence.online(
      character
      |> Map.take([:account_id, :name, :race, :class, :sex, :level])
      |> Map.merge(%{
        character_id: id,
        faction: character.faction_id,
        path: 0,
        world_id: 51,
        instance_id: 1,
        world_zone_id: 1,
        guid: 1,
        connection: self()
      })
    )

    Presence.sync()

    on_exit(fn ->
      Presence.offline(id)
      Presence.sync()
      WriteBehind.close_session(id)
    end)

    {:ok, id: id, character: %{id: id, name: character.name}}
  end

  # -- what is there ----------------------------------------------------------------------

  defp have(id, satchel: in_satchel, bags: in_bags) do
    Satchel.put_satchel(id, %{@iron_material => in_satchel})

    if in_bags > 0 do
      {:ok, model} = Inventory.create(Inventory.load(id), @iron, in_bags, :loot)
      {:ok, _} = Inventory.commit(model, emit: false)
    end

    # As after world entry: the inventory is in the session cache.
    Inventory.load(id)
  end

  defp in_satchel(id), do: Map.get(Satchel.satchel(id), @iron_material, 0)

  defp stacks(id) do
    Repo.all(
      from(i in InventoryItem,
        where: i.character_id == ^id and i.item_id == @iron,
        order_by: i.slot,
        select: i.quantity
      )
    )
  end

  defp stack(id), do: Enum.find(DbInventory.get_items(id), &(&1.item_id == @iron))

  # What the server believes the bags hold, with nothing queued any more.
  defp loaded(id), do: Inventory.item_count(Inventory.load(id), @iron)

  # -- the two sides ----------------------------------------------------------------------

  # As `Zone.Loot` gives a material that fits the satchel.
  defp loot_to_satchel(id, count) do
    before = SupplySatchel.load(id)
    {now, ^count, 0} = SupplySatchel.add(before, @iron, count)
    SupplySatchel.save(id, before, now, write_behind: true)
  end

  defp loot_to_bags(id, count), do: {:ok, _} = Inventory.add_loot(id, @iron, count, :loot)

  # As a Settler's build or a housing plug is paid for.
  defp pay(id, count) do
    WriteBehind.transaction(id, fn ->
      Satchel.lock_character!(id)

      case Payment.take(id, [{@iron, count}], :path_reward) do
        {:ok, packets, _deltas} -> packets
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # `change` reads its counts and waits to write them (another connection holds the row `sql`
  # names); then `loot` comes; then the row is free.
  defp loot_during(id, sql, change, loot) do
    test = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.query!(sql, [id])
          send(test, :held)

          receive do
            :release -> :ok
          after
            30_000 -> Repo.rollback(:timeout)
          end
        end)
      end)

    assert_receive :held, 10_000
    change = Task.async(change)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    loot.()
    assert WriteBehind.pending(id) > 0, "the loot was written before the change"
    send(holder.pid, :release)
    assert {:ok, :ok} = Task.await(holder, 30_000)
    result = Task.await(change, 30_000)
    :ok = WriteBehind.flush(id)
    result
  end

  defp await_lock_wait(deadline) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      n > 0 -> :ok
      System.monotonic_time(:millisecond) > deadline -> flunk("the change never waited to write")
      true -> Process.sleep(10) && await_lock_wait(deadline)
    end
  end

  # The guids of the item packets the server sent of its own accord, in order (each begins with one).
  defp told_items(told \\ []) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, payload}}
      when opcode in [:server_item_add, :server_item_delete, :server_item_stack_count_update] ->
        {:ok, guid, _} = PacketReader.read_uint64(PacketReader.new(payload))
        told_items([{opcode, guid} | told])

      {:"$gen_cast", {:send_packet, _, _}} ->
        told_items(told)
    after
      200 -> Enum.reverse(told)
    end
  end

  # The last packet with `opcode` the server sent to the connection of its own accord.
  defp last_told(opcode, last \\ nil) do
    receive do
      {:"$gen_cast", {:send_packet, ^opcode, payload}} -> last_told(opcode, payload)
      {:"$gen_cast", {:send_packet, _, _}} -> last_told(opcode, last)
    after
      200 -> last
    end
  end

  defp told_in_satchel do
    with payload when is_binary(payload) <- last_told(:server_supply_satchel_update) do
      {:ok, material, reader} = PacketReader.read_bits(PacketReader.new(payload), 14)
      {:ok, count, _} = PacketReader.read_bits(reader, 16)
      {material, count}
    end
  end

  defp told_stack do
    with payload when is_binary(payload) <- last_told(:server_item_stack_count_update) do
      {:ok, guid, reader} = PacketReader.read_uint64(PacketReader.new(payload))
      {:ok, count, _} = PacketReader.read_uint32(reader)
      {guid, count}
    end
  end

  # -- the supply satchel -----------------------------------------------------------------

  test "materials moved out of the satchel are not in it again", %{id: id, character: character} do
    have(id, satchel: 100, bags: 0)

    assert {:ok, _packets} =
             loot_during(
               id,
               @satchel_row,
               fn ->
                 Moves.from_satchel(character, %{material_id: @iron_material, amount: 100})
               end,
               fn -> loot_to_satchel(id, 3) end
             )

    assert {stacks(id), in_satchel(id)} == {[100], 3}
    assert told_in_satchel() == {@iron_material, 3}
  end

  test "materials moved into the satchel are not lost", %{id: id, character: character} do
    have(id, satchel: 10, bags: 50)
    move = %{item_guid: stack(id).id, amount: 50}

    assert {:ok, _packets} =
             loot_during(
               id,
               @satchel_row,
               fn -> Moves.to_satchel(character, move) end,
               fn -> loot_to_satchel(id, 3) end
             )

    assert {stacks(id), in_satchel(id)} == {[], 63}
    assert told_in_satchel() == {@iron_material, 63}
  end

  test "materials paid from the satchel stay paid", %{id: id} do
    have(id, satchel: 100, bags: 0)

    assert {:ok, _packets} =
             loot_during(id, @satchel_row, fn -> pay(id, 40) end, fn -> loot_to_satchel(id, 3) end)

    assert in_satchel(id) == 63
  end

  test "a transaction sees the materials that are stored, not the ones still queued", %{id: id} do
    have(id, satchel: 100, bags: 0)

    {:ok, _} =
      Repo.transaction(fn ->
        Repo.query!(@satchel_row, [id])
        Task.await(Task.async(fn -> loot_to_satchel(id, 3) end))
        assert SupplySatchel.load(id) == %{@iron_material => 100}
        assert WriteBehind.pending(id) > 0
      end)

    assert SupplySatchel.load(id) == %{@iron_material => 103}
  end

  # The surplus of a slot that both sides filled stays in it, and is the player's.
  test "a satchel slot above its limit can be emptied and takes nothing more", %{id: id, character: character} do
    have(id, satchel: 240, bags: 10)
    before = SupplySatchel.load(id)
    {now, 8, 0} = SupplySatchel.add(before, @iron, 8)
    assert {:ok, _packets} = Moves.to_satchel(character, %{item_guid: stack(id).id, amount: 10})

    SupplySatchel.save(id, before, now, write_behind: true)
    :ok = WriteBehind.flush(id)
    assert in_satchel(id) == 258
    assert told_in_satchel() == {@iron_material, 258}
    assert {_, 0, 5} = SupplySatchel.add(SupplySatchel.load(id), @iron, 5)

    assert {:ok, _packets} = Moves.from_satchel(character, %{material_id: @iron_material, amount: 258})
    assert {stacks(id), in_satchel(id)} == {[250, 8], 0}
  end

  # -- the bags ---------------------------------------------------------------------------

  test "materials paid from a stack stay paid", %{id: id} do
    have(id, satchel: 0, bags: 50)
    guid = stack(id).id

    assert {:ok, _packets} =
             loot_during(id, @bag_row, fn -> pay(id, 40) end, fn -> loot_to_bags(id, 3) end)

    assert stacks(id) == [13]
    assert loaded(id) == 13
    assert told_stack() == {guid, 13}
  end

  test "loot for a stack that is paid with meanwhile arrives", %{id: id} do
    have(id, satchel: 0, bags: 50)

    assert {:ok, _packets} =
             loot_during(id, @bag_row, fn -> pay(id, 50) end, fn -> loot_to_bags(id, 3) end)

    assert stacks(id) == [3]
    assert loaded(id) == 3
  end

  # Loot planned from the bags as they are now; the function it returns queues the write.
  defp planned_loot(id, count, item_id \\ @iron, opts \\ []) do
    {:ok, model} = Inventory.create(Inventory.load(id), item_id, count, :loot, opts)

    fn ->
      {:ok, packets} = Inventory.commit(model, emit: false, write_behind: true)
      :ok = WriteBehind.flush(id)
      packets
    end
  end

  test "loot for a stack that is gone when it is written is a new stack", %{id: id} do
    have(id, satchel: 0, bags: 50)
    guid = stack(id).id
    write = planned_loot(id, 3)
    assert {:ok, _packets} = pay(id, 50)
    assert stacks(id) == []

    assert [%ServerItemStackCountUpdate{guid: ^guid, stack_count: 53}] = write.()
    assert stacks(id) == [3]
    assert loaded(id) == 3

    # The client was told of 53 in the old stack: that one is gone, and there is a new one.
    assert told_items() == [server_item_delete: guid, server_item_add: stack(id).id]
  end

  test "loot for a stack that others filled meanwhile fills it, and the rest is a new stack", %{id: id} do
    have(id, satchel: 0, bags: 240)
    guid = stack(id).id
    write = planned_loot(id, 8)
    loot_to_bags(id, 7)
    :ok = WriteBehind.flush(id)

    write.()
    assert stacks(id) == [250, 5]
    assert loaded(id) == 255
    [%{id: ^guid}, %{id: rest}] = Enum.filter(DbInventory.get_items(id), &(&1.item_id == @iron))
    assert told_items() == [server_item_stack_count_update: guid, server_item_add: rest]
  end

  test "loot whose place was taken goes to another one", %{id: id} do
    have(id, satchel: 0, bags: 0)
    write = planned_loot(id, 3)
    {:ok, _} = fill(id, [0])

    assert [%ServerItemAdd{guid: guid, bag_index: 0}] = write.()
    assert %{id: ^guid, slot: 1, quantity: 3} = stack(id)
    assert loaded(id) == 3
    assert told_items() == [server_item_delete: guid, server_item_add: guid]
  end

  test "loot for a stack that is gone comes by mail when the bags are full", %{id: id} do
    have(id, satchel: 0, bags: 50)
    guid = stack(id).id
    write = planned_loot(id, 3)
    assert {:ok, _packets} = pay(id, 50)
    {:ok, _} = fill(id, 0..15)

    write.()
    assert {stacks(id), loaded(id)} == {[], 0}
    assert [%{sender_name: "Loot", attachments: [%{item_id: @iron, quantity: 3}]}] = Mail.list_inbox(id)
    assert told_items() == [server_item_delete: guid]
  end

  # A veteran dungeon's own item, whose level is on the copy.
  test "an item with a level of its own keeps it when its place was taken, and in the mail", %{id: id} do
    {:ok, level} = ScaledItems.at_level(@scalpels, 80)

    write = planned_loot(id, 1, @scalpels, attrs: level)
    {:ok, _} = fill(id, [0])
    write.()
    assert [moved] = for(i <- DbInventory.get_items(id), i.item_id == @scalpels, do: i)
    assert {moved.slot, Map.take(moved, ScaledItems.fields())} == {1, level}

    write = planned_loot(id, 1, @scalpels, attrs: level)
    {:ok, _} = fill(id, 2..15)
    write.()
    assert [%{attachments: [%{item_id: @scalpels} = sent]}] = Mail.list_inbox(id)
    assert Map.take(sent, ScaledItems.fields()) == level
  end

  # Another item in each of these places of the bags.
  defp fill(id, slots) do
    DbInventory.apply_changes(
      for slot <- slots,
          do: {:insert, %{character_id: id, item_id: @other, slot: slot, quantity: 1, max_stack: 99}}
    )
  end

  test "a stack that is split has no more units than before", %{id: id} do
    have(id, satchel: 0, bags: 50)
    guid = stack(id).id

    loot_during(
      id,
      @bag_row,
      fn ->
        InventoryHandler.run(%{session_data: %{character_id: id}}, "ClientItemSplit", fn model ->
          Inventory.split(model, guid, {1, Inventory.first_free(model, 1)}, 40)
        end)
      end,
      fn -> loot_to_bags(id, 3) end
    )

    # A split checks its stack: with the loot written first it is refused, otherwise it stands.
    assert Enum.sum(stacks(id)) == 53
    assert loaded(id) == 53
  end

  # -- the answer to the client -------------------------------------------------------------

  # Loot written between a change's read and its write: the change's own packets, which reach the
  # client after the loot's, have to end with the stored count.
  test "a change answers with the count that is stored", %{id: id} do
    have(id, satchel: 100, bags: 50)
    guid = stack(id).id

    assert %ServerItemStackCountUpdate{guid: ^guid, stack_count: 13} = answer_after_loot(id, 40)
    assert stacks(id) == [13]

    # All of the stack: the client is told that it is gone, then that it is there with the loot.
    assert %ServerItemAdd{guid: ^guid, stack_count: 3} = answer_after_loot(id, 13)
    assert stacks(id) == [3]

    before = SupplySatchel.load(id)
    {:ok, left} = SupplySatchel.take(before, @iron_material, 40)
    loot_to_satchel(id, 3)
    :ok = WriteBehind.flush(id)

    assert [%{material_id: @iron_material, stack_count: 63}] =
             SupplySatchel.save(id, before, left)

    assert in_satchel(id) == 63
  end

  defp answer_after_loot(id, count) do
    planned = Inventory.remove_count(Inventory.load(id), @iron, count, :craft)
    loot_to_bags(id, 3)
    :ok = WriteBehind.flush(id)
    {:ok, packets} = Inventory.commit(planned, emit: false)
    List.last(packets)
  end

  test "each side counts when nothing holds them back", %{id: id} do
    totals =
      for round <- 1..40 do
        Repo.delete_all(
          from(i in InventoryItem, where: i.character_id == ^id and i.item_id == @iron)
        )

        DbInventory.items_changed([id])
        have(id, satchel: 0, bags: 50)

        payment = Task.async(fn -> pay(id, 40) end)
        Process.sleep(rem(round, 4))
        loot_to_bags(id, 3)
        assert {:ok, _} = Task.await(payment, 30_000)
        :ok = WriteBehind.flush(id)
        Enum.sum(stacks(id))
      end

    assert Enum.frequencies(totals) == %{13 => 40}
  end

  # Serum (TradeskillSchematic2 2958): five Yellowbells and two Omni-Plasm.
  test "each craft and each loot counts in the satchel", %{id: id, character: character} do
    crafter = Map.put(character, :level, 10)
    {:ok, _} = Tradeskills.learn(crafter, 16, 0)
    Tradeskills.enter_world(id, 50)
    context = %{character: crafter, session: %{}, station_check: fn _, _, _ -> true end}
    plasm = SupplySatchel.material_id(@plasm)
    Satchel.put_satchel(id, %{plasm => 80})

    for round <- 1..40 do
      {:ok, model} = Inventory.create(Inventory.load(id), @yellowbell, 5, :loot)
      {:ok, _} = Inventory.commit(model, emit: false)

      craft =
        Task.async(fn ->
          Crafting.auto_craft(context, %{schematic_id: 2958, station_unit_id: 1, count: 1})
        end)

      Process.sleep(rem(round, 4))

      # Three units, one after the other, as three creatures give them.
      for _ <- 1..3 do
        before = SupplySatchel.load(id)
        {now, 1, 0} = SupplySatchel.add(before, @plasm, 1)
        SupplySatchel.save(id, before, now, write_behind: true)
      end

      assert {:ok, _packets} = Task.await(craft, 30_000)
      :ok = WriteBehind.flush(id)
      assert Satchel.satchel(id)[plasm] == 80 + round
    end

    assert SupplySatchel.count(SupplySatchel.load(id), @plasm) == 120
    assert Inventory.item_count(Inventory.load(id), @yellowbell) == 0
    assert Inventory.item_count(Inventory.load(id), @serum) == 200
  end
end
