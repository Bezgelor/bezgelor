defmodule BezgelorWorld.E2E.SameCharacterSessionTest do
  @moduledoc """
  A character selected on a new connection while an older one still has it (`BezgelorProtocol.EntryHandover`): the older
  one leaves the world first, the new one reads what it left behind, and exactly one of them plays. The same for two
  characters of one account: the one that was in the world is signed out.
  """
  use BezgelorDb.DataCase

  defmodule Unread do
    @moduledoc "The way out to a client that takes nothing: a send waits until the test lets it fail."
    defdelegate setopts(socket, opts), to: :ranch_tcp
    defdelegate close(socket), to: :ranch_tcp

    def send(_socket, _data) do
      unless Process.get(__MODULE__) do
        Kernel.send(BezgelorWorld.E2E.SameCharacterSessionTest, {:sending, self()})

        reason =
          receive do
            {:fail, reason} -> reason
          after
            60_000 -> :closed
          end

        Process.put(__MODULE__, reason)
      end

      {:error, Process.get(__MODULE__)}
    end
  end

  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]
  import Ecto.Query, only: [from: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Characters, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Mail, as: Mails
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{ClientMessages, Connection, EntryHandover, PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, HeldWrites, TestClient, VendorStand, WorldManager}
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Matching.Manager, as: Finder
  alias BezgelorWorld.Social.Presence
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log
  @moduletag timeout: 600_000

  @world 426
  # Thayd, on the continent (world, zone, place)
  @elsewhere {51, 4408}
  @thayd {3717.6, -837.912, -1638.79}
  # Beside the mailbox of Northern Wilds
  @mailbox {4320.0, -751.5, -5672.0}
  # Supply Officer Mazzu
  @vendor 24_491
  # Bound to nobody (Item2 bind_flags 0)
  @herbs 1_889
  @sword 3_795
  @wand 3_815
  # A serum a vendor pays for
  @serum 14_978
  # Infestation in the group finder: an expedition, levels 19 and up
  @expedition 8
  @infestation 74
  # Its world
  @infested 1_232
  # The time limit of a flush on a running server (`BezgelorDb.WriteBehind`)
  @flush_ms 15_000
  # ServerForceKick: "This account has been disconnected"
  @disconnected 19
  # ServerP2PTradeResult: 5 bits, cancelled in bit 5
  @accepted 3
  @left 1 + 32

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_same_character_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_same_character_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_same_character_listener)}
  end

  setup do
    on_exit(fn -> BezgelorWorld.TestHelpers.stop_all_instances() end)
    :ok
  end

  # -- the two connections -----------------------------------------------------------------------------------------

  defp character_list(port, p) do
    port
    |> TestClient.connect()
    |> TestClient.oracle_sample(3, 25)
    |> TestClient.skip_oracle([:server_item_add])
    |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
    |> TestClient.send_packet(:client_character_list, <<>>)
    |> TestClient.expect(:server_character_list)
    |> elem(0)
  end

  defp choose(client, p),
    do:
      TestClient.send_packet(
        client,
        :client_character_select,
        ClientMessages.character_select(p.character.id)
      )

  # Up to the loading screen, with what the client was sent of its character.
  defp loading(client, p),
    do: client |> choose(p) |> TestClient.expect(:server_player_create, 60_000)

  defp holders(p), do: WorldManager.holders(p.account.id, p.character.id)

  defp units(p) do
    [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})

    zone
    |> :sys.get_state(120_000)
    |> Map.fetch!(:player_info)
    |> Map.values()
    |> Enum.filter(&(&1.character.id == p.character.id))
  end

  defp guid(p), do: EntityId.player(p.character.id)

  # The client is told, and the connection ends once the other one is in.
  defp told_and_closed(client) do
    {client, <<reason, _::bits>>} = TestClient.expect(client, :server_force_kick, 30_000)
    assert Bitwise.band(reason, 0b11111) == @disconnected
    assert TestClient.closed_by_server?(client, 30_000)
  end

  # One connection has the character, one unit stands in the zone, and it is that connection's.
  defp plays_alone(p) do
    assert [connection] = holders(p)
    assert [%{connection: ^connection}] = units(p)
    assert %{connection_pid: ^connection} = WorldManager.get_session_by_character(p.character.id)
    connection
  end

  defp gone(p) do
    wait_until(
      fn -> holders(p) == [] and WorldManager.get_session_by_character(p.character.id) == nil end,
      30_000
    )
  end

  # -- what the client is sent of its character ----------------------------------------------------------------------

  # ServerPlayerCreate begins with the number of its items.
  defp item_count(<<count::little-32, _::binary>>), do: count

  # The amount stands in it as a number of 64 bits, at whatever bit.
  defp says?(payload, amount) do
    whole = :binary.decode_unsigned(payload, :little)

    Enum.any?(
      0..(bit_size(payload) - 64),
      &(whole |> Bitwise.bsr(&1) |> Bitwise.band(0xFFFF_FFFF_FFFF_FFFF) == amount)
    )
  end

  defp rows(p),
    do:
      Repo.all(from(i in InventoryItem, where: i.character_id == ^p.character.id, order_by: i.id))

  defp gold(p), do: Db.get_currency(p.character.id, :gold)

  defp give(p, item, quantity \\ 1) do
    {:ok, [row]} = Db.add_item(p.character.id, item, quantity, %{max_stack: max(quantity, 1)})
    row
  end

  defp unit(p) do
    {:ok, entity} = Instance.get_entity({@world, 1}, guid(p))
    entity
  end

  # The client of a character at the mailbox opens a vendor who stands there.
  defp at_vendor(client, p) do
    {vendor, _} =
      VendorStand.stand(
        %{
          session_data: %{
            world_id: @world,
            instance_id: 1,
            position: @mailbox,
            character_id: p.character.id,
            entity: unit(p)
          }
        },
        @vendor
      )

    client
    |> TestClient.send_packet(:client_entity_interact, ClientMessages.interact(vendor, 0x31))
    |> TestClient.expect(:server_vendor_items_updated)
    |> elem(0)
  end

  defp sell(client, row),
    do:
      TestClient.send_packet(
        client,
        :client_sell_item_to_vendor,
        ClientMessages.vendor_sell({1, row.slot})
      )

  # -- the tests -----------------------------------------------------------------------------------------------------

  test "the new connection plays, the old one is told and ends, the group and the friends see nobody leave",
       %{port: port} do
    [p, friend] = for n <- 1..2, do: GroupRun.player("Same", n, 1, 10)
    old = GroupRun.enter(port, p)
    other = GroupRun.enter(port, friend)
    {old, other} = GroupRun.invite(old, other, friend.character.name)
    group = Groups.group_id(p.character.id)
    assert group
    [old_connection] = holders(p)
    other = TestClient.clear(other)

    new = GroupRun.enter(port, p)
    told_and_closed(old)

    refute plays_alone(p) == old_connection
    wait_until(fn -> not Process.alive?(old_connection) end)
    Groups.sync()
    Presence.sync()
    assert Groups.group_id(p.character.id) == group

    assert Enum.sort(Groups.members(p.character.id)) ==
             Enum.sort([p.character.id, friend.character.id])

    assert %{online: true} = Groups.state().players[p.character.id]
    assert Presence.online?(p.character.id)
    assert Presence.connection(p.character.id) == hd(holders(p))

    {_, packets} = TestClient.collect(other, 500)
    refute List.keymember?(packets, :server_group_leave, 0)
    refute List.keymember?(packets, :server_group_remove, 0)
    for client <- [new, other], do: TestClient.close(client)
  end

  test "a place in the queue is kept", %{port: port} do
    p = GroupRun.player("Queued", 1, 1, 20)
    old = GroupRun.enter(port, p)

    old =
      TestClient.send_packet(
        old,
        :client_matching_queue,
        GroupRun.queue_payload(@expedition, @infestation, 0, 4)
      )

    {old, _} = TestClient.expect(old, :server_matching_queue_join, 15_000)
    assert Finder.waiting?(p.character.id)

    new = GroupRun.enter(port, p)
    told_and_closed(old)
    Finder.sync()
    assert Finder.waiting?(p.character.id)

    # An ordinary logout gives it up, as ever.
    TestClient.close(new)
    gone(p)
    Finder.sync()
    refute Finder.waiting?(p.character.id)
  end

  test "a third login takes over from the second one's loading screen, and the place in the queue is kept",
       %{port: port} do
    p = GroupRun.player("Chain", 1, 1, 20)
    old = GroupRun.enter(port, p)
    [first] = holders(p)

    old =
      TestClient.send_packet(
        old,
        :client_matching_queue,
        GroupRun.queue_payload(@expedition, @infestation, 0, 4)
      )

    {old, _} = TestClient.expect(old, :server_matching_queue_join, 15_000)

    {second, _} = port |> character_list(p) |> loading(p)
    {third, _} = port |> character_list(p) |> loading(p)

    # The first one still stands by.
    Finder.sync()
    assert Process.alive?(first)
    assert Finder.waiting?(p.character.id)

    GroupRun.loaded(third)
    for client <- [old, second], do: told_and_closed(client)
    wait_until(fn -> not Process.alive?(first) end)
    refute plays_alone(p) == first
    Finder.sync()
    assert Finder.waiting?(p.character.id)
  end

  test "a question to stand down from a connection that is gone is not obeyed", %{port: port} do
    p = GroupRun.player("Asked", 1, 1, 10)
    client = GroupRun.enter(port, p)
    [connection] = holders(p)
    {gone, down} = spawn_monitor(fn -> :ok end)
    assert_receive {:DOWN, ^down, :process, ^gone, _}
    send(connection, {:stand_down, gone, p.character.id})
    :sys.get_state(connection)
    assert plays_alone(p) == connection
    TestClient.close(client)
  end

  describe "items and money" do
    setup %{port: port} do
      p = GroupRun.player("Owner", 1, 1, 10, 167, at: {@world, 647, @mailbox})
      beta = GroupRun.player("Other", 2, 1, 10, 167, at: {@world, 647, @mailbox})
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)

      items = %{
        herbs: give(p, @herbs, 4),
        serum: give(p, @serum, 5),
        sword: give(p, @sword),
        wand: give(p, @wand)
      }

      {old, sent} = port |> character_list(p) |> loading(p)
      assert says?(sent, 7_654_321)
      old = GroupRun.loaded(old)
      other = GroupRun.enter(port, beta)

      mailbox =
        @world
        |> BezgelorWorld.CreatureManager.get_creatures_in_range(@mailbox, 30.0)
        |> Enum.find(&(&1.spawn_def[:entity_type] == 12))

      old = at_vendor(old, p)

      {:ok,
       p: p,
       beta: beta,
       items: items,
       old: old,
       other: other,
       mailbox: mailbox.entity.guid,
       count: item_count(sent)}
    end

    defp mail(client, to, unit, credits, item) do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_wide_string(to)
        |> PacketWriter.write_wide_string("")
        |> PacketWriter.write_wide_string("Hello")
        |> PacketWriter.write_wide_string("Here is something for you")
        |> PacketWriter.write_uint64(credits)
        |> PacketWriter.write_uint64(0)
        |> PacketWriter.write_bits(0, 2)
        |> PacketWriter.write_uint32(unit)
        |> then(fn w ->
          Enum.reduce([item | List.duplicate(0, 9)], w, &PacketWriter.write_uint64(&2, &1))
        end)
        |> PacketWriter.to_binary()

      TestClient.send_packet(client, :client_mail_send, payload)
    end

    # Both trade windows open, `item` offered by `a` and locked by it: the other's yes is all that is missing.
    defp offered(a, b, beta, item) do
      a = TestClient.send_packet(a, :client_p2p_trading_initiate_trade, <<guid(beta)::little-32>>)
      {b, _} = TestClient.expect(b, :server_p2p_trade_invite)
      b = TestClient.send_packet(b, :client_p2p_trading_accept_invite, <<>>)
      {a, <<@accepted>>} = TestClient.expect(a, :server_p2p_trade_result)
      {b, <<@accepted>>} = TestClient.expect(b, :server_p2p_trade_result)
      a = TestClient.send_packet(a, :client_p2p_trading_add_item, <<item.id::little-64>>)
      {a, _} = TestClient.expect(a, :server_p2p_trade_update_item)
      {b, _} = TestClient.expect(b, :server_p2p_trade_update_item)
      a = TestClient.send_packet(a, :client_p2p_trading_commit, <<>>)
      {a, _} = TestClient.expect(a, :server_p2p_trade_result)
      {b, _} = TestClient.expect(b, :server_p2p_trade_result)
      {a, b}
    end

    defp mailed(beta),
      do:
        for(
          m <- Mails.list_all(beta.character.id),
          a <- m.attachments,
          do: {a.item_id, a.quantity}
        )

    test "what was mailed, sold and traded before is where it went",
         ctx do
      %{p: p, beta: beta, items: items, old: old, other: other} = ctx

      old = mail(old, beta.character.name, ctx.mailbox, 2_000, items.herbs.id)
      {old, <<1::little-32, _::64, 0, _::bits>>} = TestClient.expect(old, :server_mail_result)
      {old, other} = offered(old, other, beta, items.sword)

      # The sale is on its way as the character is chosen on the new connection: it is made, or it is not.
      old = sell(old, items.serum)
      client = character_list(ctx.port, p)
      {new, sent} = loading(client, p)
      {_other, <<@left>>} = TestClient.expect(other, :server_p2p_trade_result)

      money = gold(p)
      kept = Enum.map(rows(p), & &1.id)
      assert items.sword.id in kept and items.wand.id in kept
      refute items.herbs.id in kept
      # (the credits, the postage and the price of the serum)
      assert if(items.serum.id in kept, do: money <= 7_652_321, else: money > 7_600_000)
      assert item_count(sent) == ctx.count - (4 - length(kept))
      assert says?(sent, money)

      # (the old client goes on sending)
      _ =
        old
        |> mail(beta.character.name, ctx.mailbox, 3_000, items.wand.id)
        |> sell(items.wand)
        |> sell(items.sword)

      Process.sleep(500)
      assert gold(p) == money
      assert Enum.map(rows(p), & &1.id) == kept

      new = GroupRun.loaded(new)
      told_and_closed(old)
      plays_alone(p)
      assert gold(p) == money
      assert Enum.map(rows(p), & &1.id) == kept
      assert mailed(beta) == [{@herbs, 4}]
      assert rows(beta) == []
      model = BezgelorWorld.Inventory.load(p.character.id)

      assert model |> BezgelorWorld.Inventory.items() |> Enum.map(& &1.item_id) |> Enum.sort() ==
               p |> rows() |> Enum.map(& &1.item_id) |> Enum.sort()

      # An ordinary login afterwards is sent the same.
      TestClient.close(new)
      gone(p)
      {again, same} = ctx.port |> character_list(p) |> loading(p)
      assert item_count(same) == item_count(sent)
      assert says?(same, money)
      TestClient.close(again)
    end

    test "a trade that is agreed to in the same moment is made whole or not at all", ctx do
      %{p: p, beta: beta, items: items} = ctx
      {old, other} = offered(ctx.old, ctx.other, beta, items.sword)
      client = character_list(ctx.port, p)

      other = TestClient.send_packet(other, :client_p2p_trading_commit, <<>>)
      {new, sent} = loading(client, p)
      owner = Repo.get!(InventoryItem, items.sword.id).character_id
      assert owner in [p.character.id, beta.character.id]
      assert item_count(sent) == if(owner == p.character.id, do: ctx.count, else: ctx.count - 1)

      GroupRun.loaded(new)
      told_and_closed(old)
      plays_alone(p)
      assert Repo.get!(InventoryItem, items.sword.id).character_id == owner
      refute BezgelorWorld.Trade.active?(p.character.id)
      refute BezgelorWorld.Trade.active?(beta.character.id)
      TestClient.close(other)
    end
  end

  describe "writes that are still queued" do
    setup %{port: port} do
      p = GroupRun.player("Paid", 1, 1, 10)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      {:ok, p: p, old: GroupRun.enter(port, p)}
    end

    test "are in what the new client is sent", %{port: port, p: p, old: old} do
      {:ok, 7_655_321} = Db.add_currency_behind(p.character.id, :gold, 1_000)
      {_, sent} = port |> character_list(p) |> loading(p)
      assert says?(sent, 7_655_321)
      TestClient.close(old)
    end

    # A gain as `add_currency_behind/3` queues it, whose write the database refuses every time.
    test "one that fails for good is not: the client is sent what is stored", %{
      port: port,
      p: p,
      old: old
    } do
      cid = p.character.id
      token = WriteBehind.put_overlay(cid, {:currency, :gold}, 7_655_321)
      cleared = fn _ -> WriteBehind.clear_overlay(cid, {:currency, :gold}, token) end

      :ok =
        WriteBehind.enqueue(cid, :currency, fn -> {:error, :refused_by_the_test} end,
          after: cleared
        )

      {new, sent} = port |> character_list(p) |> loading(p)
      assert says?(sent, 7_654_321)
      refute says?(sent, 7_655_321)
      GroupRun.loaded(new)
      told_and_closed(old)
      plays_alone(p)
      assert gold(p) == 7_654_321
    end

    test "while they cannot be made the choice fails, and the next one has them", %{
      port: port,
      p: p,
      old: old
    } do
      release = HeldWrites.hold(p.character.id, @flush_ms)
      {:ok, 7_655_321} = Db.add_currency_behind(p.character.id, :gold, 1_000)

      new = port |> character_list(p) |> told_to_wait(p)
      told_and_closed(old)
      gone(p)

      release.()
      {new, sent} = loading(new, p)
      assert says?(sent, 7_655_321)
      GroupRun.loaded(new)
      plays_alone(p)
    end
  end

  # Chooses while writes of the account can't be made: within the time limits it is refused, with the client's "Please
  # try again in a minute" (FailedCharacterInWorld, 4), and stays on the character select.
  defp told_to_wait(client, p) do
    client = choose(client, p)
    started = System.monotonic_time(:millisecond)
    {client, payload} = TestClient.expect(client, :server_character_select_fail, 60_000)
    waits = EntryHandover.limit_ms() + EntryHandover.settle_ms()
    assert System.monotonic_time(:millisecond) - started < waits + 3_000
    assert <<_::5, 4::3>> = binary_part(payload, 0, 1)
    client
  end

  describe "an old connection that does not answer" do
    setup %{port: port} do
      p = GroupRun.player("Hung", 1, 1, 10)
      {:ok, p: p, port: port}
    end

    defp timed(fun) do
      started = System.monotonic_time(:millisecond)
      result = fun.()
      {System.monotonic_time(:millisecond) - started, result}
    end

    test "in the world: it is ended at the limit, before anything is read, and what its client sent is never done",
         %{port: port} do
      p = GroupRun.player("Hung", 2, 1, 10, 167, at: {@world, 647, @mailbox})
      wand = give(p, @wand)
      serum = give(p, @serum, 5)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      {old, first_sent} = port |> character_list(p) |> loading(p)
      old = old |> GroupRun.loaded() |> at_vendor(p)
      [hung] = holders(p)
      down = Process.monitor(hung)
      :ok = :sys.suspend(hung)

      # They wait in front of the question to stand down.
      old = old |> sell(serum) |> sell(wand)
      _ = GroupRun.move(old, {4100.0, -724.1, -5300.0})
      before = Enum.map(rows(p), & &1.id)
      client = character_list(port, p)

      # Nobody else waits meanwhile: neither the zone nor the list of sessions.
      others =
        Task.async(fn ->
          Process.sleep(1_000)

          timed(fn ->
            {Process.alive?(hung), Instance.get_entity({@world, 1}, guid(p)),
             WorldManager.get_session_by_character(p.character.id)}
          end)
        end)

      {took, {new, sent}} = timed(fn -> loading(client, p) end)
      assert took >= EntryHandover.limit_ms()
      assert_received {:DOWN, ^down, :process, ^hung, :killed}
      assert {meanwhile, {true, {:ok, _}, %{}}} = Task.await(others)
      assert meanwhile < 1_000
      assert item_count(sent) == item_count(first_sent)
      assert says?(sent, 7_654_321)

      new = new |> GroupRun.loaded() |> GroupRun.move({4152.0, -724.1, -5383.0})
      plays_alone(p)
      assert gold(p) == 7_654_321
      assert Enum.map(rows(p), & &1.id) == before

      TestClient.close(new)
      gone(p)
      :ok = WriteBehind.flush(p.character.id)
      assert %{location_x: x, location_z: z} = Characters.get_character(p.character.id)
      assert_in_delta x, 4152.0, 0.5
      assert_in_delta z, -5383.0, 0.5
    end

    test "on its loading screen: it is ended, and the login goes on", %{port: port, p: p} do
      {_old, _} = port |> character_list(p) |> loading(p)
      [hung] = holders(p)
      down = Process.monitor(hung)
      :ok = :sys.suspend(hung)

      new = GroupRun.enter(port, p)
      assert_received {:DOWN, ^down, :process, ^hung, :killed}
      plays_alone(p)
      TestClient.close(new)
    end

    test "one whose process has died keeps nobody out", %{port: port, p: p} do
      GroupRun.enter(port, p)
      [dead] = holders(p)
      Process.exit(dead, :kill)
      new = GroupRun.enter(port, p)
      plays_alone(p)
      TestClient.close(new)
    end
  end

  describe "a loading screen" do
    # A client that is gone without a word leaves its connection open.
    test "an old client that stopped there keeps nobody out", %{port: port} do
      p = GroupRun.player("Loading", 1, 1, 10)
      {old, _} = port |> character_list(p) |> loading(p)
      client = character_list(port, p)
      new = client |> loading(p) |> elem(0) |> GroupRun.loaded()
      told_and_closed(old)
      plays_alone(p)
      TestClient.close(new)
    end

    test "a new client that leaves there leaves nobody online", %{port: port} do
      p = GroupRun.player("Back", 1, 1, 10)
      old = GroupRun.enter(port, p)
      {new, _} = port |> character_list(p) |> loading(p)
      assert units(p) == []
      TestClient.close(new)

      told_and_closed(old)
      gone(p)
      Presence.sync()
      wait_until(fn -> not Presence.online?(p.character.id) end)
      refute WriteBehind.session?(p.character.id)
      assert Registry.lookup(BezgelorProtocol.AbilityEntryGuard, p.character.id) == []

      again = GroupRun.enter(port, p)
      plays_alone(p)
      TestClient.close(again)
    end
  end

  for {name, before} <- [
        {"nobody", :nobody},
        {"an older connection", :plays},
        {"an older connection that hangs", :hangs}
      ] do
    test "three logins at the same moment, with #{name} in the world: one of them plays", %{
      port: port
    } do
      p = GroupRun.player("Thrice", 1, 1, 10)
      if unquote(before) != :nobody, do: GroupRun.enter(port, p)
      if unquote(before) == :hangs, do: for(pid <- holders(p), do: :ok = :sys.suspend(pid))
      thrice(port, p)
    end
  end

  defp thrice(port, p) do
    clients = for _ <- 1..3, do: character_list(port, p)
    ended = play_on(for client <- clients, do: {:choosing, choose(client, p)})
    connection = plays_alone(p)
    wait_until(fn -> holders(p) == [connection] end)
    one_plays(ended)
  end

  # Each client does what a client does: it loads what it is sent, until nothing moves any more.
  defp play_on(clients) do
    Enum.reduce_while(1..40, clients, fn _, clients ->
      clients = Enum.map(clients, &step/1)

      if Enum.any?(clients, &(elem(&1, 0) in [:choosing, :loading])),
        do: {:cont, clients},
        else: {:halt, clients}
    end)
  end

  defp one_plays(ended) do
    assert ended |> Enum.map(&elem(&1, 0)) |> Enum.count(&(&1 == :plays)) >= 1

    # Whoever came in before the last one has been told.
    still =
      for {:plays, client} <- ended,
          {_, packets} = received(client, 300),
          not List.keymember?(packets, :server_force_kick, 0),
          do: client

    assert [_] = still
  end

  defp step({state, client}) when state in [:choosing, :loading] do
    {client, packets} = received(client, 500)
    has? = &List.keymember?(packets, &1, 0)

    cond do
      has?.(:server_force_kick) ->
        {:told, client}

      has?.(:server_character_select_fail) ->
        {:refused, client}

      has?.(:server_player_entered_world) ->
        {:plays, client}

      state == :choosing and has?.(:server_player_create) ->
        loaded(client)

      true ->
        {state, client}
    end
  end

  defp step(ended), do: ended

  # The client has loaded and says so. Another choice can have signed it out in the meantime: its connection is closed.
  defp loaded(client) do
    {:loading, TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)}
  rescue
    error in MatchError ->
      assert error.term == {:error, :closed}
      {:told, client}
  end

  # What the client is sent, or the kick that comes before the connection closes.
  defp received(client, ms) do
    TestClient.collect(client, ms)
  rescue
    ExUnit.AssertionError -> {client, [{:server_force_kick, <<>>}]}
  end

  # The way out of a fight or of death: the same as a connection that drops and a login after it.
  for {name, change} <- [{"dead", :dead}, {"hurt", :hurt}] do
    test "one who is #{name} comes back as after an ordinary drop", %{port: port} do
      [p, q] = for n <- 1..2, do: GroupRun.player("Mortal", n, 1, 10)

      [old, dropped] =
        for who <- [p, q] do
          client = GroupRun.enter(port, who)
          harm(who, unquote(change))
          client
        end

      new = GroupRun.enter(port, p)
      told_and_closed(old)
      TestClient.close(dropped)
      gone(q)
      again = GroupRun.enter(port, q)

      assert condition(p) == condition(q)
      for client <- [new, again], do: TestClient.close(client)
    end
  end

  defp harm(p, :dead), do: {:ok, _} = Instance.death_admin({@world, 1}, guid(p), :kill)

  defp harm(p, :hurt) do
    [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
    :sys.replace_state(zone, fn state -> put_in(state.entities[guid(p)].health, 50) end, 120_000)
  end

  defp condition(p) do
    [info] = units(p)
    %{health: health, max_health: max} = unit(p)
    {info[:ghost] != nil, health == 0, health == max}
  end

  # -- another character of the account ------------------------------------------------------------------------------

  describe "another character of the account" do
    defp sibling(p, opts \\ []) do
      {x, y, z} = Keyword.get(opts, :at, {4150.8, -724.1, -5382.8})

      {world, zone} = Keyword.get(opts, :world, {@world, 647})

      place = %{
        level: Keyword.get(opts, :level, 10),
        world_id: world,
        world_zone_id: zone,
        location_x: x,
        location_y: y,
        location_z: z
      }

      %{p | character: create_character!(p.account.id, place)}
    end

    # One connection has a character of the account, and it is this one.
    defp only_one(p) do
      connection = plays_alone(p)
      assert WorldManager.account_holders(p.account.id) == [{p.character.id, connection}]
      connection
    end

    defp out(p) do
      gone(p)
      refute WriteBehind.session?(p.character.id)
      Presence.sync()
      wait_until(fn -> not Presence.online?(p.character.id) end)
    end

    test "comes in, and the one that was there is signed out as at a logout", %{port: port} do
      [p, friend] = for n <- 1..2, do: GroupRun.player("First", n, 1, 10)
      alt = sibling(p)
      old = GroupRun.enter(port, p)
      other = GroupRun.enter(port, friend)
      {old, other} = GroupRun.invite(old, other, friend.character.name)
      old = GroupRun.move(old, {4152.0, -724.1, -5383.0})

      {new, _} = port |> character_list(alt) |> loading(alt)
      # Before the new one has anything on its screen, the old one is out and written.
      assert holders(p) == []
      assert units(p) == []
      assert %{location_x: x, location_z: z} = Characters.get_character(p.character.id)
      assert_in_delta x, 4152.0, 0.5
      assert_in_delta z, -5383.0, 0.5

      new = GroupRun.loaded(new)
      told_and_closed(old)
      out(p)
      only_one(alt)

      # For the group it is a member who logged out, and another account's character is left alone.
      Groups.sync()
      assert %{online: false} = Groups.state().players[p.character.id]
      assert Groups.group_id(alt.character.id) == nil
      plays_alone(friend)

      # And the other way round.
      again = GroupRun.enter(port, p)
      told_and_closed(new)
      out(alt)
      only_one(p)
      for client <- [again, other], do: TestClient.close(client)
    end

    test "chosen while the first is on its loading screen: the first never comes in", %{
      port: port
    } do
      p = GroupRun.player("Loads", 1, 1, 10)
      alt = sibling(p)
      {old, _} = port |> character_list(p) |> loading(p)
      new = GroupRun.enter(port, alt)
      told_and_closed(old)
      out(p)
      only_one(alt)
      assert units(p) == []
      TestClient.close(new)
    end

    test "takes over from a chain: those who stood by for the first end as well", %{port: port} do
      p = GroupRun.player("Chained", 1, 1, 10)
      alt = sibling(p)
      first = GroupRun.enter(port, p)
      {second, _} = port |> character_list(p) |> loading(p)
      new = GroupRun.enter(port, alt)
      for client <- [first, second], do: told_and_closed(client)
      out(p)
      only_one(alt)
      TestClient.close(new)
    end

    test "a place in the queue goes with the one that was signed out", %{port: port} do
      p = GroupRun.player("Fielded", 1, 1, 20)
      alt = sibling(p, level: 20)
      old = GroupRun.enter(port, p)

      old =
        TestClient.send_packet(
          old,
          :client_matching_queue,
          GroupRun.queue_payload(@expedition, @infestation, 0, 4)
        )

      {old, _} = TestClient.expect(old, :server_matching_queue_join, 15_000)
      assert Finder.waiting?(p.character.id)

      new = GroupRun.enter(port, alt)
      told_and_closed(old)
      out(p)
      Finder.sync()
      refute Finder.waiting?(p.character.id)
      refute Finder.waiting?(alt.character.id)
      only_one(alt)
      TestClient.close(new)
    end

    test "one in an instance comes back to the same world as after an ordinary drop", %{
      port: port
    } do
      # (`!instance enter` for accounts without its permission)
      Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :gm_commands_for_all) end)

      [p, q] = for n <- 1..2, do: GroupRun.player("Inside", n, 1, 20)
      alt = sibling(p)

      [old, dropped] =
        for who <- [p, q],
            do: hd(GroupRun.enter_by_command([GroupRun.enter(port, who)], @infested))

      new = GroupRun.enter(port, alt)
      told_and_closed(old)
      TestClient.close(dropped)
      for who <- [p, q], do: out(who)
      only_one(alt)

      # (the account's character is chosen again: now the other one goes)
      assert [world, world] =
               for(
                 who <- [p, q],
                 do:
                   port
                   |> character_list(who)
                   |> choose(who)
                   |> GroupRun.change_world()
                   |> elem(1)
               )

      told_and_closed(new)
    end

    for {name, change} <- [{"dead", :dead}, {"hurt", :hurt}] do
      test "one who is #{name} comes back as after an ordinary drop", %{port: port} do
        [p, q] = for n <- 1..2, do: GroupRun.player("Struck", n, 1, 10)
        alt = sibling(p)

        [old, dropped] =
          for who <- [p, q] do
            client = GroupRun.enter(port, who)
            harm(who, unquote(change))
            client
          end

        new = GroupRun.enter(port, alt)
        told_and_closed(old)
        TestClient.close(dropped)
        for who <- [p, q], do: out(who)
        again = for who <- [p, q], do: GroupRun.enter(port, who)
        told_and_closed(new)
        assert condition(p) == condition(q)
        for client <- again, do: TestClient.close(client)
      end
    end

    test "a trade that is agreed to in the same moment is made whole or not at all", %{port: port} do
      p = GroupRun.player("Trader", 1, 1, 10, 167, at: {@world, 647, @mailbox})
      beta = GroupRun.player("Partner", 2, 1, 10, 167, at: {@world, 647, @mailbox})
      alt = sibling(p, at: @mailbox)
      sword = give(p, @sword)
      [old, other] = for who <- [p, beta], do: GroupRun.enter(port, who)
      {old, other} = offered(old, other, beta, sword)
      client = character_list(port, alt)

      other = TestClient.send_packet(other, :client_p2p_trading_commit, <<>>)
      {new, _} = loading(client, alt)
      owner = Repo.get!(InventoryItem, sword.id).character_id
      assert owner in [p.character.id, beta.character.id]

      GroupRun.loaded(new)
      told_and_closed(old)
      out(p)
      only_one(alt)
      assert Repo.get!(InventoryItem, sword.id).character_id == owner
      assert length(rows(p)) + length(rows(beta)) == 1
      for who <- [p, beta], do: refute(BezgelorWorld.Trade.active?(who.character.id))
      TestClient.close(other)
    end

    test "what the first one still has to write is written first, however often it takes", %{
      port: port
    } do
      p = GroupRun.player("Owes", 1, 1, 10)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      alt = sibling(p)
      old = GroupRun.enter(port, p)
      release = HeldWrites.hold(p.character.id, @flush_ms)
      {:ok, 7_655_321} = Db.add_currency_behind(p.character.id, :gold, 1_000)

      new = port |> character_list(alt) |> told_to_wait(alt)
      told_and_closed(old)
      # The first one's connection is gone; the next choice waits for its writes all the same, also one of a client that
      # was started anew.
      TestClient.close(new)
      new = port |> character_list(alt) |> told_to_wait(alt)

      release.()
      {new, _} = loading(new, alt)
      :ok = WriteBehind.flush(p.character.id)
      assert gold(p) == 7_655_321
      GroupRun.loaded(new)
      only_one(alt)
    end

    test "one that does not answer is ended at the limit, and what its client sent is never done",
         %{port: port} do
      p = GroupRun.player("Stuck", 1, 1, 10, 167, at: {@world, 647, @mailbox})
      wand = give(p, @wand)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      alt = sibling(p)
      old = port |> GroupRun.enter(p) |> at_vendor(p)
      [hung] = holders(p)
      down = Process.monitor(hung)
      :ok = :sys.suspend(hung)
      sell(old, wand)
      client = character_list(port, alt)

      {took, {new, _}} = timed(fn -> loading(client, alt) end)
      assert took >= EntryHandover.limit_ms()
      assert_received {:DOWN, ^down, :process, ^hung, :killed}
      GroupRun.loaded(new)
      out(p)
      only_one(alt)
      wait_until(fn -> units(p) == [] end)
      assert gold(p) == 7_654_321
      assert Enum.map(rows(p), & &1.id) == [wand.id]
    end

    test "what one that does not answer was at is waited for, by whichever client asks", %{
      port: port
    } do
      p = GroupRun.player("Lost", 1, 1, 10)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      alt = sibling(p)
      GroupRun.enter(port, p)
      [hung] = holders(p)
      release = HeldWrites.hold(p.character.id, @flush_ms)
      {:ok, 7_655_321} = Db.add_currency_behind(p.character.id, :gold, 1_000)
      :ok = :sys.suspend(hung)

      port |> character_list(alt) |> told_to_wait(alt) |> TestClient.close()
      refute Process.alive?(hung)
      assert units(p) == []
      assert [{id, ^hung, {@world, 1}, _, _}] = WorldManager.ended(p.account.id)
      assert id == p.character.id
      port |> character_list(alt) |> told_to_wait(alt) |> TestClient.close()

      release.()
      new = GroupRun.enter(port, alt)
      assert gold(p) == 7_655_321
      assert WorldManager.ended(p.account.id) == []
      only_one(alt)
      TestClient.close(new)
    end

    # (the other character stands in another world: nobody enters one that hangs)
    test "a zone that hangs keeps the account out for half a minute, and no longer", %{port: port} do
      p = GroupRun.player("Held", 1, 1, 10)
      alt = sibling(p, world: @elsewhere, at: @thayd)
      GroupRun.enter(port, p)
      [hung] = holders(p)
      [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
      :ok = :sys.suspend(zone)

      try do
        client = port |> character_list(alt) |> told_to_wait(alt)
        refute Process.alive?(hung)
        assert [{_, ^hung, {@world, 1}, ago, ^zone}] = WorldManager.ended(p.account.id)

        {waited, client} = timed(fn -> let_in(client, alt) end)
        assert ago + waited >= EntryHandover.zone_wait_ms()
        assert waited < 45_000
        client = GroupRun.loaded(client)
        assert [{id, _}] = WorldManager.account_holders(p.account.id)
        assert id == alt.character.id
        TestClient.close(client)
        gone(alt)

        # The one that still stands there is not read before that zone has let it go, at this login or a later one.
        for _ <- 1..2 do
          assert [{_, ^hung, {@world, 1}, _, ^zone}] = WorldManager.ended(p.account.id)
          port |> character_list(p) |> told_to_wait(p) |> TestClient.close()
        end
      after
        :sys.resume(zone)
      end

      # Once it answers again, what it had of the first is gone as after any other drop, and the first plays.
      wait_until(fn -> units(p) == [] end)
      again = GroupRun.enter(port, p)
      assert WorldManager.ended(p.account.id) == []
      only_one(p)
      TestClient.close(again)
    end

    test "a zone that hangs and is ended lets its character go, as it was stored last", %{
      port: port
    } do
      Application.put_env(:bezgelor_world, :entry_zone_wait_ms, 0)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :entry_zone_wait_ms) end)
      p = GroupRun.player("Freed", 1, 1, 10)
      {:ok, _} = Db.modify_currency(p.character.id, :gold, 7_654_321)
      GroupRun.enter(port, p)
      [hung] = holders(p)
      [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
      :ok = :sys.suspend(zone)
      {:ok, 7_655_321} = Db.add_currency_behind(p.character.id, :gold, 1_000)

      port |> character_list(p) |> told_to_wait(p) |> TestClient.close()
      refute Process.alive?(hung)
      assert [{id, ^hung, {@world, 1}, _, ^zone}] = WorldManager.ended(p.account.id)
      assert id == p.character.id

      # Its supervisor starts the zone again, with nobody in it.
      down = Process.monitor(zone)
      Process.exit(zone, :kill)
      assert_receive {:DOWN, ^down, :process, ^zone, :killed}, 5_000

      new = GroupRun.enter(port, p)
      assert [{again, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
      assert again != zone
      assert [_] = units(p)
      assert gold(p) == 7_655_321
      assert WorldManager.ended(p.account.id) == []
      only_one(p)
      TestClient.close(new)
    end

    # What a zone that is asked for the unit of an ended connection says: may that character come in, and another one?
    # (the results and the times in milliseconds: for the one that still stands there, and for another one)
    for {name, answers, waits, result, others, took, others_took} <- [
          {"that answers late is asked, whenever that is", :yes, 0, :ok, :ok, 0..1_000, 0..1_000},
          {"that hangs is waited for", :no, 60_000, {:error, :timeout}, {:error, :timeout},
           5_000..8_000, 5_000..8_000},
          {"that hangs is asked for a moment once the time is over, longer for the one it has",
           :no, 0, {:error, :timeout}, :ok, 5_000..8_000, 900..3_000}
        ] do
      test "a zone #{name}", _ctx do
        Application.put_env(:bezgelor_world, :entry_zone_wait_ms, unquote(waits))
        on_exit(fn -> Application.delete_env(:bezgelor_world, :entry_zone_wait_ms) end)
        p = GroupRun.player("Asked", 1, 1, 10)
        {account, id} = {p.account.id, p.character.id}
        key = {977_000 + System.unique_integer([:positive]), 7}
        zone = stub_zone(key, unquote(answers))
        # (where it came into the instance from)
        BezgelorDb.Instances.put_return(id, %{
          world_id: 51,
          position: {3717.6, -837.912, -1638.79}
        })

        visits(account, id, key)
        :ok = WorldManager.ending(account, id, self())
        assert [{^id, me, ^key, _, ^zone}] = WorldManager.ended(account)
        assert me == self()

        other = create_character!(account, %{level: 10}).id

        settle = fn chosen ->
          timed(fn ->
            EntryHandover.settle(account, chosen, [id, other], EntryHandover.deadline() - 2_000)
          end)
        end

        # At each login, whichever character it is for.
        for {chosen, result, expected} <- [
              {other, unquote(Macro.escape(others)), unquote(Macro.escape(others_took))},
              {id, unquote(Macro.escape(result)), unquote(Macro.escape(took))}
            ] do
          {took, settled} = settle.(chosen)
          assert settled == result
          assert took in expected
          if unquote(answers) == :no, do: assert_received({:asked_to_leave, _guid, ^me})
        end

        if unquote(answers) == :yes do
          # (once: its answer ends it)
          assert_received {:asked_to_leave, _guid, ^me}
          refute_received {:asked_to_leave, _guid, ^me}
          assert WorldManager.ended(account) == []
          {world, instance} = key

          assert %{instance_world_id: ^world, instance_id: ^instance, logged_out_at: %DateTime{}} =
                   BezgelorDb.Instances.get_return(id)
        else
          assert [_] = WorldManager.ended(account)
          # (asked once more under the account's lock, for one that ended in between)
          refute EntryHandover.free?(account, id, [id, other], [])
        end

        assert EntryHandover.free?(account, other, [id, other], [])
        WorldManager.settled(account)
        assert EntryHandover.free?(account, id, [id, other], [])
        Process.exit(zone, :kill)
      end
    end

    # (its supervisor starts a zone again under its key: that one has nothing of the player, and may not answer yet)
    test "a zone that ended is not waited for in the one that runs in its place, and the place in it is kept" do
      p = GroupRun.player("Moved", 1, 1, 10)
      {account, id} = {p.account.id, p.character.id}
      key = {world, instance} = {978_000 + System.unique_integer([:positive]), 7}
      BezgelorDb.Instances.put_return(id, %{world_id: 51, position: @thayd})
      first = stub_zone(key, :no)
      visits(account, id, key)
      :ok = WorldManager.ending(account, id, self())
      Process.exit(first, :kill)
      wait_until(fn -> Registry.lookup(BezgelorWorld.ZoneRegistry, key) == [] end)
      second = stub_zone(key, :no)

      {took, settled} =
        timed(fn -> EntryHandover.settle(account, id, [id], EntryHandover.deadline()) end)

      assert settled == :ok
      assert took < 900
      refute_received {:asked_to_leave, _guid, _pid}
      assert WorldManager.ended(account) == []

      assert %{instance_world_id: ^world, instance_id: ^instance, logged_out_at: %DateTime{}} =
               BezgelorDb.Instances.get_return(id)

      Process.exit(second, :kill)
    end

    test "one that drops while its zone hangs is read once that zone has let it go", %{port: port} do
      # Experience goes to the database here: that is what the next login reads.
      before = Application.fetch_env(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

      on_exit(fn ->
        case before do
          {:ok, store} -> Application.put_env(:bezgelor_world, :quest_store, store)
          :error -> Application.delete_env(:bezgelor_world, :quest_store)
        end
      end)

      p = GroupRun.player("Dropped", 1, 1, 10)
      client = GroupRun.enter(port, p)
      [connection] = holders(p)
      [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
      before = Repo.reload!(p.character).total_xp
      :ok = :sys.suspend(zone)

      try do
        # (what it still stores as it goes on is newer than what the next login would read now)
        Instance.grant_xp({@world, 1}, guid(p), 321, 0)
        TestClient.close(client)
        gone(p)
        assert [{id, ^connection, {@world, 1}, _, ^zone}] = WorldManager.ended(p.account.id)
        assert id == p.character.id
        port |> character_list(p) |> told_to_wait(p) |> TestClient.close()
        assert Repo.reload!(p.character).total_xp == before
      after
        :sys.resume(zone)
      end

      wait_until(fn -> units(p) == [] end)
      again = GroupRun.enter(port, p)
      assert Repo.reload!(p.character).total_xp >= before + 321
      assert WorldManager.ended(p.account.id) == []
      only_one(p)
      TestClient.close(again)
    end

    test "another one chosen on the connection whose zone hangs waits for that zone as well", %{
      port: port
    } do
      p = GroupRun.player("Changed", 1, 1, 10)
      alt = sibling(p, world: @elsewhere, at: @thayd)
      client = GroupRun.enter(port, p)
      [connection] = holders(p)
      [{zone, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1})
      :ok = :sys.suspend(zone)

      client =
        try do
          {client, _} =
            client |> choose(alt) |> TestClient.expect(:server_character_select_fail, 60_000)

          assert [{id, ^connection, {@world, 1}, _, ^zone}] = WorldManager.ended(p.account.id)
          assert id == p.character.id
          client
        after
          :sys.resume(zone)
        end

      wait_until(fn -> units(p) == [] end)
      client = client |> let_in(alt) |> GroupRun.loaded()
      assert WorldManager.ended(p.account.id) == []
      # (it stands in another world)
      assert WorldManager.account_holders(p.account.id) == [{alt.character.id, connection}]
      TestClient.close(client)
    end

    # The character's place in the world, for this process.
    defp visits(account, id, {world, instance}),
      do:
        WorldManager.track_entry(:visit, %{
          account_id: account,
          character_id: id,
          character: %{id: id},
          spawn_location: %{world_id: world},
          instance_id: instance,
          map_entry_ref: make_ref()
        })

    defp stub_zone(key, answers) do
      test = self()

      zone =
        spawn(fn ->
          {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, key, 0)
          send(test, :registered)
          stub_answers(test, answers)
        end)

      assert_receive :registered
      zone
    end

    defp stub_answers(test, answers) do
      receive do
        {:"$gen_call", from, {:leave_status, guid, pid, :logout}} ->
          send(test, {:asked_to_leave, guid, pid})
          if answers == :yes, do: GenServer.reply(from, :error)
          stub_answers(test, answers)
      end
    end

    # A player who chooses again each time the client says to.
    defp let_in(client, p), do: client |> choose(p) |> answered(p, 400)

    defp answered(client, p, left) when left > 0 do
      {client, _} = TestClient.collect(client, 250)
      told = Enum.map(client.inbox, &elem(&1, 0))

      cond do
        :server_player_create in told ->
          client

        :server_character_select_fail in told ->
          client |> TestClient.expect(:server_character_select_fail) |> elem(0) |> let_in(p)

        true ->
          answered(client, p, left - 1)
      end
    end

    # (as one is whose zone hangs while it takes the player in)
    test "one that hangs with the account's lock is ended, and the lock goes with it", %{
      port: port
    } do
      p = GroupRun.player("Lock", 1, 1, 10)
      alt = sibling(p)
      {_old, _} = port |> character_list(p) |> loading(p)
      [hung] = holders(p)
      test = self()

      spawn(fn ->
        :sys.replace_state(
          hung,
          fn state ->
            Connection.with_world_lock(state.session_data, fn ->
              send(test, :locked)
              Process.sleep(:infinity)
            end)
          end,
          :infinity
        )
      end)

      assert_receive :locked, 5_000
      new = GroupRun.enter(port, alt)
      refute Process.alive?(hung)
      only_one(alt)
      TestClient.close(new)
    end

    test "one that was killed is not online any more", %{port: port} do
      p = GroupRun.player("Killed", 1, 1, 10)
      GroupRun.enter(port, p)
      [connection] = holders(p)
      assert %{connection_pid: ^connection} = WorldManager.get_session(p.account.id)
      Process.exit(connection, :kill)
      gone(p)
      assert WorldManager.get_session(p.account.id) == nil
    end

    test "what was ended is kept until that very one is settled" do
      account = System.unique_integer([:positive])
      [first, second] = for _ <- 1..2, do: spawn(fn -> :ok end)

      WorldManager.track_entry(:visit, %{
        account_id: account,
        character_id: 7,
        character: %{id: 7},
        spawn_location: %{world_id: @world},
        instance_id: 1,
        map_entry_ref: make_ref()
      })

      :ok = WorldManager.ending(account, 7, self())
      assert [{7, me, {@world, 1}, _, _}] = seen = WorldManager.ended(account)
      assert me == self()

      # One that never reached a zone is ended after it: the zone of the first is still waited for.
      :ok = WorldManager.ending(account, 7, first)
      assert [{7, ^first, {@world, 1}, _, _}] = WorldManager.ended(account)
      :ok = WorldManager.ending(account, 8, second)
      :ok = WorldManager.settled(account, seen)
      assert length(WorldManager.ended(account)) == 2
      :ok = WorldManager.settled(account, [{7, first, nil, 0, nil}])
      assert [{8, ^second, nil, _, nil}] = WorldManager.ended(account)
      :ok = WorldManager.settled(account)
      assert WorldManager.ended(account) == []
    end

    test "chosen on the connection that plays the first, without a logout: the first leaves the world",
         %{
           port: port
         } do
      p = GroupRun.player("Switch", 1, 1, 10)
      alt = sibling(p)
      client = GroupRun.enter(port, p)
      connection = plays_alone(p)
      {client, _} = loading(client, alt)
      out(p)
      assert units(p) == []
      client = GroupRun.loaded(client)
      assert only_one(alt) == connection
      TestClient.close(client)
    end

    test "a choice of somebody else's character signs nobody out", %{port: port} do
      [p, stranger] = for n <- 1..2, do: GroupRun.player("Mine", n, 1, 10)
      client = GroupRun.enter(port, p)
      connection = plays_alone(p)
      other = port |> character_list(p) |> choose(stranger)
      Process.sleep(1_000)
      assert only_one(p) == connection
      for client <- [client, other], do: TestClient.close(client)
    end

    # (a row that outlived its use: the connection says each time that it has the character no more)
    for {name, message} <- [{"same", :stand_down}, {"other", :sign_out}] do
      test "a connection whose row stays keeps nobody out (the #{name} character)", _ctx do
        account = System.unique_integer([:positive])
        test = self()

        stale =
          spawn(fn ->
            WorldManager.track_entry(:visit, %{
              account_id: account,
              character_id: 7,
              character: %{id: 7},
              spawn_location: %{world_id: @world},
              instance_id: 1,
              map_entry_ref: make_ref()
            })

            send(test, :tracked)
            deny(unquote(message))
          end)

        assert_receive :tracked

        asked(unquote(message), account)

        refute Process.alive?(stale)
        assert WorldManager.account_holders(account) == []
        assert [{7, ^stale, {@world, 1}, _, _}] = WorldManager.ended(account)
        WorldManager.settled(account)
      end
    end

    defp asked(:stand_down, account),
      do: assert(EntryHandover.take_over(account, 7, [], EntryHandover.deadline()) == [])

    defp asked(:sign_out, account),
      do: assert(EntryHandover.sign_out_others(account, 8, [], EntryHandover.deadline()) == :ok)

    defp deny(message) do
      receive do
        {^message, pid, id} ->
          answer = if message == :stand_down, do: :not_standing_by, else: :signed_out
          send(pid, {answer, self(), id})
          deny(message)
      end
    end

    test "both chosen at the same moment, twice each: one of them plays", %{port: port} do
      p = GroupRun.player("Both", 1, 1, 10)
      alt = sibling(p)

      for order <- [[p, alt, p, alt], [alt, p, alt, p]] do
        clients = for who <- order, do: {character_list(port, who), who}
        ended = play_on(for {client, who} <- clients, do: {:choosing, choose(client, who)})

        wait_until(fn -> length(WorldManager.account_holders(p.account.id)) == 1 end, 30_000)
        [{id, _}] = WorldManager.account_holders(p.account.id)
        [in_world, away] = Enum.sort_by([p, alt], &(&1.character.id != id))
        only_one(in_world)
        out(away)
        one_plays(ended)
      end
    end

    test "a question to sign out from a connection that is gone is not obeyed", %{port: port} do
      p = GroupRun.player("Quizzed", 1, 1, 10)
      client = GroupRun.enter(port, p)
      [connection] = holders(p)
      {gone, down} = spawn_monitor(fn -> :ok end)
      assert_receive {:DOWN, ^down, :process, ^gone, _}
      send(connection, {:sign_out, gone, p.character.id})
      # (nor one about a character it does not have)
      send(connection, {:sign_out, self(), p.character.id + 1})
      assert_receive {:signed_out, ^connection, _}
      assert only_one(p) == connection
      TestClient.close(client)
    end
  end

  describe "a choice made on a connection that has lost its client" do
    for {whose, alt?} <- [{"the same character", false}, {"another character", true}],
        {what, by, reason} <- [
          {"an answer waited too long", :answer, :timeout},
          {"a message of the zone waited too long", :zone, :timeout},
          {"an answer found it closed", :answer, :closed}
        ] do
      @alt alt?
      @by by
      @reason reason
      test "#{whose}, #{what}: it is not carried out, and the one in the world stays", %{
        port: port
      } do
        Process.register(self(), __MODULE__)
        p = GroupRun.player("Stays", 1, 1, 10)
        chosen = if @alt, do: sibling(p), else: p
        before = connections()
        client = character_list(port, chosen)
        assert [lost] = connections() -- before
        down = Process.monitor(lost)
        playing = GroupRun.enter(port, p)
        [plays] = holders(p)

        :sys.replace_state(lost, &%{&1 | transport: Unread})

        client =
          if @by == :answer do
            TestClient.send_packet(client, :client_character_list, <<>>)
          else
            send(lost, {:send_packet, :server_chat, <<0>>})
            client
          end

        assert_receive {:sending, ^lost}, 30_000
        client = choose(client, chosen)

        wait_until(fn ->
          {:messages, waiting} = Process.info(lost, :messages)
          Enum.any?(waiting, &match?({:tcp, _, _}, &1))
        end)

        send(lost, {:fail, @reason})
        # A send that waited too long ends the connection by itself; a closed one ends as its close is heard.
        if @reason == :closed, do: TestClient.close(client)
        assert_receive {:DOWN, ^down, :process, ^lost, :normal}, 30_000

        assert only_one(p) == plays

        {playing, _} =
          playing
          |> TestClient.send_packet(:client_character_list, <<>>)
          |> TestClient.expect(:server_character_list)

        assert only_one(p) == plays
        for c <- [client, playing], do: TestClient.close(c)
      end
    end

    defp connections, do: :ranch.procs(:e2e_same_character_listener, :connections)
  end

  describe "WorldManager.superseded?/1" do
    test "only a visit another entry of the character has taken" do
      account = System.unique_integer([:positive])

      session = %{
        account_id: account,
        character_id: 7,
        character: %{id: 7},
        spawn_location: %{world_id: @world},
        instance_id: 1,
        map_entry_ref: make_ref()
      }

      refute WorldManager.superseded?(session)
      WorldManager.track_entry(:visit, session)
      refute WorldManager.superseded?(session)
      newer = %{session | map_entry_ref: make_ref()}
      WorldManager.track_entry(:visit, newer)
      assert WorldManager.superseded?(session)
      refute WorldManager.superseded?(newer)
      WorldManager.release_entry(:visit, newer)
    end
  end
end
