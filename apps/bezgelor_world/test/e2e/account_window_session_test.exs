defmodule BezgelorWorld.E2E.AccountWindowSessionTest do
  @moduledoc """
  The lock on a Multi-Claim item in the client's open Account Inventory, from the packets the server sends, in
  their order (GitHub #2978).

  `Window` below draws as the client's AccountInventory.lua does. The lock is the item's own condition, worked
  out when the list is drawn (`RefreshInventory`). The list is drawn when the window opens, at the first bag
  update after an Ok to a take (`OnAccountOperationResults`, once), and when the account inventory changes.
  Not known from here is whether the client's bag already holds the item when it says that it changed, and what
  the player sees while the list is drawn: that takes the real client.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.{AccountItems, Accounts}
  alias BezgelorDb.Inventory, as: InventoryDb
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag :capture_log
  @moduletag timeout: 300_000

  # AccountOperation TakeItem; AccountOperationResult Ok, Prereq
  @take 3
  @ok 0
  @prereq 20
  # PrerequisiteType: another prerequisite, Spell4Base known, item held
  @nested 11
  @known 214
  @held 246

  defmodule Window do
    @moduledoc false
    defstruct [:item, :base, held: MapSet.new(), learned?: false, waiting?: false, lock?: false, drawn: 0, locks: []]

    @account [:server_account_items, :server_account_item_add, :server_account_item_remove]

    # The packets that change what the bags hold, and the item of an added one
    def packet(w, {:server_item_add, data}) do
      [guid, _, item] = read(data, [64, 64, 18])
      held = if item == w.item, do: MapSet.put(w.held, guid), else: w.held
      bag_update(%{w | held: held})
    end

    def packet(w, {:server_item_delete, data}) do
      [guid] = read(data, [64])
      bag_update(%{w | held: MapSet.delete(w.held, guid)})
    end

    def packet(w, {:server_ability_book, data}) do
      [count] = read(data, [32])
      [_ | values] = read(data, [32 | List.flatten(List.duplicate([18, 4, 3], count))])
      %{w | learned?: w.learned? or w.base in Enum.take_every(values, 3)}
    end

    def packet(w, {:server_account_operation_result, data}) do
      if read(data, [32, 32]) == [3, 0], do: %{w | waiting?: true}, else: w
    end

    def packet(w, {opcode, _}) when opcode in @account, do: draw(w)
    def packet(w, _), do: w

    defp bag_update(%{waiting?: true} = w), do: draw(%{w | waiting?: false})
    defp bag_update(w), do: w

    def draw(w) do
      lock? = w.learned? or MapSet.size(w.held) > 0
      %{w | lock?: lock?, drawn: w.drawn + 1, locks: w.locks ++ [lock?]}
    end

    def read(data, widths) do
      {values, _} =
        Enum.map_reduce(widths, PacketReader.new(data), fn width, reader ->
          {:ok, value, reader} = PacketReader.read_bits(reader, width)
          {value, reader}
        end)

      values
    end
  end

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_account_window_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_account_window_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_account_window_listener)}
  end

  # A character in the world, its account holding a pet that must be neither known nor held to be taken, and
  # the account window open on it.
  setup ctx do
    {row, base} = pet()
    account = create_account("e2ewindow")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    place = %{level: 10, world_id: 426, world_zone_id: 647, location_x: 4150.8, location_y: -724.1, location_z: -5382.8}
    character = create_character!(account.id, place)
    {:ok, stored} = AccountItems.add(account.id, row.id)

    {client, _} =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    {client, _} = client |> TestClient.send_packet(:client_character_select, select) |> TestClient.expect(:server_player_create, 30_000)
    {client, _} = client |> TestClient.send_packet(:client_entered_world, <<647::little-16>>) |> TestClient.expect(:server_player_entered_world, 90_000)
    {client, _} = TestClient.collect(client, 500)

    window = Window.draw(%Window{item: row.item2Id, base: base})
    refute window.lock?
    {:ok, client: TestClient.clear(client), stored: stored, character: character, row: row, window: window}
  end

  # The first login reward (AccountItem flags bit 1) whose condition is "pet not known and item not held"
  defp pet do
    Store.list(:daily_login_rewards)
    |> Enum.sort_by(& &1.loginDay)
    |> Enum.find_value(fn reward ->
      {:ok, row} = Store.get_account_item(reward.rewardObjectValue)

      with true <- (row.flags &&& 2) != 0,
           {:ok, %{prerequisiteTypeId0: @nested, prerequisiteTypeId1: @held} = both} <- Store.get_prerequisite(row.prerequisiteId),
           {:ok, %{prerequisiteTypeId0: @known} = known} <- Store.get_prerequisite(both.objectId0) do
        {row, known.objectId0}
      else
        _ -> nil
      end
    end)
  end

  defp click(client, stored) do
    TestClient.send_packet(client, :client_account_item_take, PacketWriter.new() |> PacketWriter.write_bits(stored.id, 64) |> PacketWriter.to_binary())
  end

  defp see(window, packets), do: Enum.reduce(packets, window, &Window.packet(&2, &1))

  defp results(packets), do: for({:server_account_operation_result, data} <- packets, do: Window.read(data, [32, 32]))

  # Nothing touches the list itself: no row goes, comes or is sent again.
  defp assert_list_untouched(packets, ctx) do
    refute Enum.any?(packets, &(elem(&1, 0) in [:server_account_items, :server_account_item_add, :server_account_item_remove]))
    assert Enum.map(AccountItems.list(ctx.character.account_id), & &1.id) == [ctx.stored.id]
  end

  test "a claim: the lock is there at once, the list drawn once", ctx do
    {client, packets} = ctx.client |> click(ctx.stored) |> TestClient.collect(1_000)
    TestClient.close(client)

    assert [:server_account_operation_result, :server_item_add] ==
             for({opcode, _} <- packets, opcode in [:server_account_operation_result, :server_item_add], do: opcode)

    window = see(ctx.window, packets)
    assert window.lock?
    assert window.drawn == ctx.window.drawn + 1
    assert_list_untouched(packets, ctx)
  end

  test "a second click is refused: one item, the lock stays, nothing is drawn again", ctx do
    {client, packets} = ctx.client |> click(ctx.stored) |> click(ctx.stored) |> TestClient.collect(1_000)
    assert results(packets) == [[@take, @ok], [@take, @prereq]]
    assert Enum.count(packets, &(elem(&1, 0) == :server_item_add)) == 1
    window = see(ctx.window, packets)
    assert window.lock?
    assert window.drawn == ctx.window.drawn + 1
    assert_list_untouched(packets, ctx)

    # And one more, long after
    {client, packets} = client |> TestClient.clear() |> click(ctx.stored) |> TestClient.collect(1_000)
    TestClient.close(client)
    assert results(packets) == [[@take, @prereq]]
    assert see(window, packets) == window
    assert_list_untouched(packets, ctx)
  end

  test "learning the pet: the item goes, the lock stays all the way", ctx do
    {client, packets} = ctx.client |> click(ctx.stored) |> TestClient.collect(1_000)
    window = see(ctx.window, packets)
    assert window.lock?

    %{slot: slot} = Enum.find(InventoryDb.get_items(ctx.character.id, :bag), &(&1.item_id == ctx.row.item2Id))
    widths = [{1, 32}, {1, 9}, {slot, 32}, {0, 32}, {0, 9}, {0, 32}, {0, 96}]
    use_item = Enum.reduce(widths, PacketWriter.new(), fn {value, width}, w -> PacketWriter.write_bits(w, value, width) end)

    {client, _} =
      client
      |> TestClient.clear()
      |> TestClient.send_packet(:client_item_use, PacketWriter.to_binary(use_item))
      |> TestClient.expect(:server_unlock_vanity_pet, 10_000)

    {client, packets} = TestClient.collect(client, 1_500)
    TestClient.close(client)
    learned = see(window, packets)
    assert learned.learned?
    assert MapSet.size(learned.held) == 0
    assert learned.lock?
    # Never drawn between the item gone and the pet known, when the lock would be off
    assert Enum.all?(learned.locks -- [false])
    assert learned.drawn == window.drawn
    # Opened again, it is still there
    assert Window.draw(learned).lock?
    assert_list_untouched(packets, ctx)
  end
end
