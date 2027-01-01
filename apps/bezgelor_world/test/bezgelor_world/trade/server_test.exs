defmodule BezgelorWorld.Trade.ServerTest do
  @moduledoc """
  The trade process with a real database and stand-ins for the zone and the
  two connections: packets and events are checked as they are delivered,
  and the database after every outcome.
  """
  use BezgelorDb.DataCase

  import Bezgelor.Events.TestHelpers
  import Bitwise, only: [&&&: 2, >>>: 2]

  alias BezgelorData.{Runes, Store}
  alias BezgelorDb.{Inventory, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Packets.World.{ServerItemAdd, ServerItemDelete, ServerItemError}
  alias BezgelorProtocol.Packets.World.{ServerP2PTradeInvite, ServerP2PTradeResult, ServerP2PTradeUpdateItem}
  alias BezgelorProtocol.Packets.World.ServerP2PTradeUpdateMoney
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Test.ModuleStub
  alias BezgelorWorld.Trade.{Rules, Server}

  @guid_a 0x2000_00A1
  @guid_b 0x2000_00B2

  setup do
    {_, ca} = account_with_character()
    {_, cb} = account_with_character()
    test = self()

    {:ok, a_conn} = Agent.start_link(fn -> nil end)
    {:ok, b_conn} = Agent.start_link(fn -> nil end)
    Process.unlink(a_conn)
    Process.unlink(b_conn)

    {:ok, zone} =
      Agent.start_link(fn ->
        %{
          @guid_a => probe(ca, a_conn, {0.0, 0.0, 0.0}),
          @guid_b => probe(cb, b_conn, {3.0, 0.0, 0.0})
        }
      end)

    subscribe([:trade_started, :trade_declined, :trade_cancelled, :trade_refused, :trade_completed])
    subscribe([:item_acquired, :item_removed, :currency_changed])

    on_exit(fn -> Process.exit(a_conn, :kill) end)
    on_exit(fn -> Process.exit(b_conn, :kill) end)

    {:ok,
     a: ca,
     b: cb,
     a_conn: a_conn,
     b_conn: b_conn,
     zone: zone,
     deliver: fn pid, packet -> send(test, {:to, pid, packet}) end,
     probe: fn guids -> Agent.get(zone, &Map.take(&1, guids)) end}
  end

  defp probe(character, conn, position) do
    %{
      character_id: character.id,
      name: character.name,
      faction: character.faction_id,
      level: 3,
      position: position,
      alive?: true,
      in_combat?: false,
      connection: conn
    }
  end

  defp change_zone(ctx, guid, fun), do: Agent.update(ctx.zone, &Map.update!(&1, guid, fun))

  defp start(ctx) do
    args = %{
      trade_id: System.unique_integer([:positive]),
      initiator: %{character_id: ctx.a.id, guid: @guid_a, name: ctx.a.name, connection: ctx.a_conn},
      target_guid: @guid_b,
      world: {1, 1},
      probe: ctx.probe,
      deliver: ctx.deliver
    }

    {:ok, pid} = Server.start_link(args)
    pid
  end

  # An open trade: invited, accepted. Drains the opening packets.
  defp open_trade(ctx) do
    pid = start(ctx)
    assert_receive {:to, _, %ServerP2PTradeInvite{inviter_unit_id: @guid_a}}
    Server.request(ctx.b.id, :accept_invite)
    assert_receive {:event, :trade_started, _}
    flush_packets()
    pid
  end

  defp flush_packets do
    receive do
      {:to, _, _} -> flush_packets()
    after
      50 -> :ok
    end
  end

  defp packets(conn, timeout \\ 300) do
    receive do
      {:to, ^conn, packet} -> [packet | packets(conn, timeout)]
    after
      timeout -> []
    end
  end

  defp results(packets), do: for(%ServerP2PTradeResult{} = r <- packets, do: {r.result, r.cancelled})

  defp gone?(pid) do
    ref = Process.monitor(pid)

    receive do
      {:DOWN, ^ref, _, _, _} -> true
    after
      2_000 -> false
    end
  end

  # -- data --------------------------------------------------------------------------

  defp tradable_item_ids do
    :persistent_term.get({__MODULE__, :ids}, nil) ||
      (
        ids =
          Store.list(:items)
          |> Enum.filter(fn i ->
            Bitwise.band(i.bind_flags, 0x08) == 0 and not Rules.quest_item?(i.id) and i.id < 200_000
          end)
          |> Enum.map(& &1.id)
          |> Enum.take(60)

        :persistent_term.put({__MODULE__, :ids}, ids)
        ids
      )
  end

  defp bop_item_id,
    do: Store.list(:items) |> Enum.find(&(Bitwise.band(&1.bind_flags, 0x08) != 0)) |> Map.fetch!(:id)

  defp quest_item_id do
    Enum.find(Rules.quest_items(), fn id ->
      match?({:ok, i} when (i.bind_flags &&& 8) == 0, Store.get(:items, id))
    end)
  end

  defp give(character, slot, item_id, attrs \\ %{}) do
    {:ok, item} =
      %InventoryItem{}
      |> InventoryItem.changeset(
        Map.merge(
          %{character_id: character.id, item_id: item_id, container_type: :bag, slot: slot, quantity: 1},
          attrs
        )
      )
      |> Repo.insert()

    item
  end

  defp credits(character, amount), do: {:ok, _} = Inventory.modify_currency(character.id, :gold, amount)
  defp gold(character), do: Inventory.get_currency(character.id, :gold)
  defp owner(item), do: Repo.get!(InventoryItem, item.id).character_id

  # -- starting ----------------------------------------------------------------------

  describe "starting" do
    test "the target gets the invite and the trade is registered for both", ctx do
      pid = start(ctx)
      assert_receive {:to, conn, %ServerP2PTradeInvite{inviter_unit_id: @guid_a}}
      assert conn == ctx.b_conn
      assert Server.whereis(ctx.a.id) == pid
      assert Server.whereis(ctx.b.id) == pid
      assert [%{phase: :invited}] = Server.list() |> Enum.filter(&(&1.a.character_id == ctx.a.id))
    end

    test "accepting opens the window for both and emits trade.started", ctx do
      start(ctx)
      assert_receive {:to, _, %ServerP2PTradeInvite{}}
      Server.request(ctx.b.id, :accept_invite)
      assert_receive {:event, :trade_started, %{character_id: a, target_character_id: b, trade_id: id}}
      assert {a, b} == {ctx.a.id, ctx.b.id}
      assert is_integer(id)
      assert results(packets(ctx.a_conn)) == [{:player_accepted_invite, false}]
      assert results(packets(ctx.b_conn)) == [{:player_accepted_invite, false}]
    end

    test "declining tells the initiator only and ends the trade", ctx do
      pid = start(ctx)
      assert_receive {:to, _, %ServerP2PTradeInvite{}}
      Server.request(ctx.b.id, :decline_invite)
      assert gone?(pid)
      assert results(packets(ctx.a_conn)) == [{:player_declined_invite, true}]
      assert packets(ctx.b_conn) == []
      assert_receive {:event, :trade_declined, %{reason: :declined}}
      assert Server.whereis(ctx.a.id) == nil
      assert Server.whereis(ctx.b.id) == nil
    end

    test "an unanswered invite expires", ctx do
      Application.put_env(:bezgelor_world, :trade, invite_timeout_ms: 50)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :trade) end)
      pid = start(ctx)
      assert gone?(pid)
      assert results(packets(ctx.b_conn)) == [{:player_canceled, true}]
      assert_receive {:event, :trade_declined, %{reason: :timeout}}
    end

    for {name, change, code} <- [
          {"a target out of range", :range, :error_initiating},
          {"a dead initiator", :dead_a, :error_initiating},
          {"an initiator in combat", :combat_a, :error_initiating},
          {"a dead target", :dead_b, :target_not_allowed_to_trade},
          {"a target in combat", :combat_b, :target_not_allowed_to_trade},
          {"a target of the other faction", :faction, :target_not_allowed_to_trade},
          {"a target that left the zone", :gone, :missing_player}
        ] do
      test "refused to start: #{name}", ctx do
        case unquote(change) do
          :range -> change_zone(ctx, @guid_b, &%{&1 | position: {100.0, 0.0, 0.0}})
          :dead_a -> change_zone(ctx, @guid_a, &%{&1 | alive?: false})
          :combat_a -> change_zone(ctx, @guid_a, &%{&1 | in_combat?: true})
          :dead_b -> change_zone(ctx, @guid_b, &%{&1 | alive?: false})
          :combat_b -> change_zone(ctx, @guid_b, &%{&1 | in_combat?: true})
          :faction -> change_zone(ctx, @guid_b, &%{&1 | faction: 166})
          :gone -> Agent.update(ctx.zone, &Map.delete(&1, @guid_b))
        end

        pid = start(ctx)
        assert gone?(pid)
        assert results(packets(ctx.a_conn)) == [{unquote(code), true}]
        assert packets(ctx.b_conn) == []
        assert_receive {:event, :trade_declined, %{phase: :refused}}
        assert Server.whereis(ctx.a.id) == nil
      end
    end

    test "a target who ignores the initiator is not allowed", ctx do
      {:ok, _} = BezgelorDb.Friendships.put(ctx.b.id, ctx.a.id, 1)
      pid = start(ctx)
      assert gone?(pid)
      assert results(packets(ctx.a_conn)) == [{:target_not_allowed_to_trade, true}]
    end

    # Issue #2309: the hook `may_interact`.
    test "a server module may refuse: the initiator is told why, the target hears nothing", ctx do
      test = self()

      ModuleStub.install(
        check: [
          may_interact: fn asked ->
            send(test, {:asked, asked})
            {:deny, "They do not trade."}
          end
        ]
      )

      pid = start(ctx)
      assert gone?(pid)
      to_a = packets(ctx.a_conn)
      assert [%ServerChat{text: "They do not trade."}, %ServerP2PTradeResult{}] = to_a
      assert results(to_a) == [{:target_not_allowed_to_trade, true}]
      assert packets(ctx.b_conn) == []
      assert_receive {:event, :trade_declined, %{phase: :refused, reason: :module}}
      assert_received {:asked, %{kind: :trade, level: 3, other_level: 3} = asked}
      assert {asked.character_id, asked.other_character_id} == {ctx.a.id, ctx.b.id}
    end

    test "a busy target: the second invite is refused and the first trade is untouched", ctx do
      first = open_trade(ctx)
      {_, c} = account_with_character()
      {:ok, c_conn} = Agent.start_link(fn -> nil end)
      Agent.update(ctx.zone, &Map.put(&1, 0x2000_00C3, probe(c, c_conn, {1.0, 0.0, 0.0})))

      args = %{
        trade_id: 1,
        initiator: %{character_id: c.id, guid: 0x2000_00C3, name: c.name, connection: c_conn},
        target_guid: @guid_b,
        world: {1, 1},
        probe: ctx.probe,
        deliver: ctx.deliver
      }

      {:ok, second} = Server.start_link(args)
      assert gone?(second)
      assert [{:target_busy, true}] = results(packets(c_conn))
      assert Server.whereis(ctx.b.id) == first
      assert Process.alive?(first)
    end

    test "a player already in a trade can't start another", ctx do
      open_trade(ctx)
      Process.flag(:trap_exit, true)

      args = %{
        trade_id: 2,
        initiator: %{character_id: ctx.a.id, guid: @guid_a, name: ctx.a.name, connection: ctx.a_conn},
        target_guid: @guid_b,
        world: {1, 1},
        probe: ctx.probe,
        deliver: ctx.deliver
      }

      assert {:error, :busy} = Server.start_link(args)
    end
  end

  # -- the exchange ------------------------------------------------------------------

  describe "a crafted item in the trade window (#2158)" do
    test "both traders see its chosen stats, its core and its multipliers", ctx do
      circuit = %{
        "props" => [34, 32, 0, 0, 0],
        "mults" => [1.0625, 0.875],
        "apsp" => 0,
        "apsp_max" => 1,
        "core" => 13_940
      }

      [id, plain_id | _] = tradable_item_ids()
      crafted = give(ctx.a, 0, id, %{circuit: circuit})
      plain = give(ctx.a, 1, plain_id)
      # The same item as the bags show it.
      bag = ServerItemAdd.from_db(Repo.get!(InventoryItem, crafted.id), :trade)
      plain_bag = ServerItemAdd.from_db(Repo.get!(InventoryItem, plain.id), :trade)

      open_trade(ctx)
      for item <- [crafted, plain], do: Server.request(ctx.a.id, {:add_item, item.id})

      for conn <- [ctx.a_conn, ctx.b_conn] do
        entries =
          for %ServerP2PTradeUpdateItem{} = e <- packets(conn), into: %{}, do: {e.item_guid, e}

        entry = entries[crafted.id]
        assert (entry.random_circuit_data &&& 0xFFFF) == 35 + 33 * 256
        assert Bitwise.bsr(entry.random_circuit_data, 56) == 1
        assert entry.random_circuit_data == bag.random_circuit_data
        assert entry.core_item_id == 13_940
        assert entry.microchips == bag.microchips
        assert length(entry.microchips) == 5
        # a plain item is the bags' plain item too, and both show their rune slots
        assert entries[plain.id].random_circuit_data == plain_bag.random_circuit_data
        assert Bitwise.band(plain_bag.random_circuit_data, 0x00FF_FFFF_FFFF_FFFF) == 0
        assert entries[plain.id].random_glyph_data == plain_bag.random_glyph_data
        assert entry.random_glyph_data == bag.random_glyph_data
      end
    end

    test "both traders see the rune slots of a piece of gear", ctx do
      id =
        Store.list(:items)
        |> Enum.find(
          &(&1.id < 200_000 and Bitwise.band(&1.bind_flags, 0x08) == 0 and
              not Rules.quest_item?(&1.id) and Runes.max_for(&1) >= 3)
        )
        |> Map.fetch!(:id)

      gear = give(ctx.a, 0, id, %{runes: %{"slots" => [4, 2, 7], "installed" => [0, 0, 0]}})
      open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, gear.id})

      for conn <- [ctx.a_conn, ctx.b_conn] do
        assert [entry] = for(%ServerP2PTradeUpdateItem{} = e <- packets(conn), do: e)
        # three bits a slot from bit 7
        assert (entry.random_glyph_data >>> 7 &&& 0x1FF) == 4 + 2 * 8 + 7 * 64
        # without the top byte the client clears the slots
        assert entry.random_circuit_data >>> 56 == 1
      end
    end
  end

  describe "the exchange" do
    test "items and credits change hands; each client is told; economy events carry source trade", ctx do
      [id1, id2, id3 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      shield = give(ctx.a, 1, id2, %{quantity: 4, max_stack: 20})
      potion = give(ctx.b, 0, id3)
      credits(ctx.a, 1_000)
      credits(ctx.b, 100)

      pid = open_trade(ctx)
      for item <- [sword, shield], do: Server.request(ctx.a.id, {:add_item, item.id})
      Server.request(ctx.b.id, {:add_item, potion.id})
      Server.request(ctx.a.id, {:set_money, 300})
      Server.request(ctx.b.id, {:set_money, 20})

      # both clients see every entry and both money amounts
      for conn <- [ctx.a_conn, ctx.b_conn] do
        seen = packets(conn)
        entries = for %ServerP2PTradeUpdateItem{} = e <- seen, do: {e.owner_unit_id, e.item_guid, e.quantity}

        assert Enum.sort(entries) ==
                 Enum.sort([{@guid_a, sword.id, 1}, {@guid_a, shield.id, 4}, {@guid_b, potion.id, 1}])

        assert Enum.sort(for %ServerP2PTradeUpdateMoney{} = m <- seen, do: {m.unit_id, m.credits}) ==
                 [{@guid_a, 300}, {@guid_b, 20}]
      end

      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert gone?(pid)

      assert owner(sword) == ctx.b.id
      assert owner(shield) == ctx.b.id
      assert owner(potion) == ctx.a.id
      assert gold(ctx.a) == 1_000 - 300 + 20
      assert gold(ctx.b) == 100 - 20 + 300

      assert_receive {:event, :trade_completed,
                      %{credits_out: 300, credits_in: 20, amount: 320, items_out: out, items_in: [[^id3, 1]]}}

      assert Enum.sort(out) == Enum.sort([[id1, 1], [id2, 4]])

      # packets: committed notices, then the inventory changes, then the success
      a_packets = packets(ctx.a_conn)
      assert Enum.sort(for %ServerItemDelete{guid: g, reason: :trade} <- a_packets, do: g) == Enum.sort([sword.id, shield.id])
      assert [%ServerItemAdd{guid: guid, reason: :trade}] = for(%ServerItemAdd{} = p <- a_packets, do: p)
      assert guid == potion.id
      assert List.last(results(a_packets)) == {:finished_success, true}
      b_packets = packets(ctx.b_conn)
      assert length(for %ServerItemAdd{} <- b_packets, do: 1) == 2
      assert List.last(results(b_packets)) == {:finished_success, true}

      # the event stream: item and currency changes with source/sink trade, both sides
      assert_receive {:event, :item_acquired, %{source: :trade, character_id: cb, trade_id: _}}
      assert cb in [ctx.a.id, ctx.b.id]
      assert_receive {:event, :item_removed, %{sink: :trade}}
      # one net currency event per player: A paid 300 and got 20, B the reverse
      a_id = ctx.a.id
      b_id = ctx.b.id
      assert_receive {:event, :currency_changed, %{sink: :trade, amount: -280, character_id: ^a_id, balance: 720}}
      assert_receive {:event, :currency_changed, %{source: :trade, amount: 280, character_id: ^b_id, balance: 380}}
    end

    test "a change after a commit unlocks the committed player: B's late addition stops the exchange", ctx do
      [id1, id2 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      gem = give(ctx.b, 0, id2)
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, sword.id})
      Server.request(ctx.a.id, :commit)
      # B adds an item after A locked, then commits: A is no longer locked, so no exchange
      Server.request(ctx.b.id, {:add_item, gem.id})
      Server.request(ctx.b.id, :commit)
      assert_receive {:to, conn, %ServerP2PTradeResult{result: :initiator_uncommitted}}
      assert conn in [ctx.a_conn, ctx.b_conn]
      flush_packets()
      assert Process.alive?(pid)
      assert owner(sword) == ctx.a.id and owner(gem) == ctx.b.id

      # A locks again and it goes through
      Server.request(ctx.a.id, :commit)
      assert gone?(pid)
      assert owner(sword) == ctx.b.id and owner(gem) == ctx.a.id
    end

    test "a full bag refuses the whole trade; the window stays open; making room completes it", ctx do
      [id1, id2 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      credits(ctx.a, 50)
      capacity = Inventory.capacity(ctx.b.id, :bag)
      fillers = for slot <- 0..(capacity - 1), do: give(ctx.b, slot, id2)

      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, sword.id})
      Server.request(ctx.a.id, {:set_money, 50})
      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)

      assert_receive {:event, :trade_refused, %{reason: :inventory_full, blame_character_id: blame}}
      assert blame == ctx.b.id
      b_packets = packets(ctx.b_conn)
      assert Enum.any?(b_packets, &match?(%ServerItemError{error_code: :item_inventory_full}, &1))
      assert owner(sword) == ctx.a.id
      assert gold(ctx.a) == 50
      assert Process.alive?(pid)

      # B makes room, both commit again
      Repo.delete!(hd(fillers))
      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert gone?(pid)
      assert owner(sword) == ctx.b.id
      assert gold(ctx.b) == 50
    end

    test "soulbound and quest items can't be offered; the client is told and the trade goes on", ctx do
      bop = give(ctx.a, 0, bop_item_id())
      bound = give(ctx.a, 1, hd(tradable_item_ids()), %{bound: true})
      quest = give(ctx.a, 2, quest_item_id())
      pid = open_trade(ctx)

      for item <- [bop, bound, quest] do
        Server.request(ctx.a.id, {:add_item, item.id})
      end

      assert [{:error_adding_item, false}, {:error_adding_item, false}, {:error_adding_item, false}] =
               results(packets(ctx.a_conn))

      assert Process.alive?(pid)
      [%{a: %{items: []}}] = Server.list() |> Enum.filter(&(&1.a.character_id == ctx.a.id))
    end

    test "ordinary goods a quest collects are traded like any other", ctx do
      # Iron Chunk, a Medishot and Steel Weave gear: collected by tradeskill quests
      # (QuestObjective type 4), not of Item2Family 24 and not bound when picked up.
      goods =
        for {id, slot} <- Enum.with_index([12_542, 14_838, 14_075]), do: give(ctx.a, slot, id)

      pid = open_trade(ctx)
      for item <- goods, do: Server.request(ctx.a.id, {:add_item, item.id})
      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert gone?(pid)
      assert_receive {:event, :trade_completed, _}
      for item <- goods, do: assert(owner(item) == ctx.b.id)
    end

    test "a quest's own items stay refused, bound or not" do
      collected =
        for %{type: 4, data: id} <- Store.list(:quest_objectives),
            {:ok, %{family_id: 24}} <- [Store.get(:items, id)],
            do: id

      pushed =
        for quest <- Store.list(:quests),
            id = quest.pushed_itemId0,
            match?({:ok, _}, Store.get(:items, id)),
            do: id

      assert collected != [] and pushed != []
      for id <- collected ++ pushed, do: assert({:error, _} = Rules.tradable(%{item_id: id}))
    end

    test "another player's item, an equipped or banked item and nonsense are refused", ctx do
      [id1 | _] = tradable_item_ids()
      theirs = give(ctx.b, 0, id1)
      worn = give(ctx.a, 0, id1, %{container_type: :equipped})
      banked = give(ctx.a, 1, id1, %{container_type: :bank})
      open_trade(ctx)

      for id <- [theirs.id, worn.id, banked.id, 987_654_321] do
        Server.request(ctx.a.id, {:add_item, id})
      end

      assert length(results(packets(ctx.a_conn))) == 4
    end

    test "an item moved out of the bags during the trade is dropped from the offer at commit", ctx do
      [id1, id2 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      shield = give(ctx.a, 1, id2)
      pid = open_trade(ctx)
      for item <- [sword, shield], do: Server.request(ctx.a.id, {:add_item, item.id})
      flush_packets()

      # the player banks the sword while the window is open
      sword |> Ecto.Changeset.change(container_type: :bank, slot: 3) |> Repo.update!()

      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert_receive {:event, :trade_refused, %{reason: :item_missing}}
      assert Process.alive?(pid)
      assert [%{a: %{items: [%{guid: guid}]}}] = Server.list() |> Enum.filter(&(&1.a.character_id == ctx.a.id))
      assert guid == shield.id
      assert owner(sword) == ctx.a.id and owner(shield) == ctx.a.id
    end

    test "a stack that changed since it was offered is refused at commit", ctx do
      [id1 | _] = tradable_item_ids()
      stack = give(ctx.a, 0, id1, %{quantity: 5, max_stack: 20})
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, stack.id})
      assert_receive {:to, _, %ServerP2PTradeUpdateItem{quantity: 5}}
      stack |> Ecto.Changeset.change(quantity: 4) |> Repo.update!()
      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert_receive {:event, :trade_refused, %{reason: :item_refused}}
      assert Process.alive?(pid)
      assert owner(stack) == ctx.a.id
    end

    test "money offered is clamped to the balance and spent money is taken out at commit", ctx do
      credits(ctx.a, 100)
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:set_money, 5_000})
      assert_receive {:to, _, %ServerP2PTradeUpdateMoney{unit_id: @guid_a, credits: 100}}

      # spent after offering
      {:ok, _} = Inventory.modify_currency(ctx.a.id, :gold, -60)
      Server.request(ctx.a.id, :commit)
      Server.request(ctx.b.id, :commit)
      assert_receive {:event, :trade_refused, %{reason: :insufficient_funds, blame_character_id: blame}}
      assert blame == ctx.a.id
      assert gold(ctx.a) == 40 and gold(ctx.b) == 0
      assert Process.alive?(pid)
    end

    test "an empty trade can't be committed", ctx do
      pid = open_trade(ctx)
      Server.request(ctx.a.id, :commit)
      assert_receive {:to, conn, %ServerP2PTradeResult{result: :nothing_to_trade, cancelled: false}}
      assert conn == ctx.a_conn
      assert Process.alive?(pid)
    end
  end

  # -- cancelling --------------------------------------------------------------------

  describe "cancelling" do
    test "a player cancelling ends it for both and nothing moves", ctx do
      [id1 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, sword.id})
      flush_packets()
      Server.request(ctx.b.id, :cancel)
      assert gone?(pid)
      assert [{:player_canceled, true}] = results(packets(ctx.a_conn))
      assert [{:player_canceled, true}] = results(packets(ctx.b_conn))
      assert_receive {:event, :trade_cancelled, %{reason: :cancelled, by_character_id: by}}
      assert by == ctx.b.id
      assert owner(sword) == ctx.a.id
      assert Server.whereis(ctx.a.id) == nil
    end

    for {name, change, reason, code} <- [
          {"walking out of range", :range, :range, :missing_player},
          {"death", :dead_b, :death, :player_canceled},
          {"entering combat", :combat_a, :combat, :player_canceled},
          {"leaving the zone", :gone, :zone_change, :missing_player}
        ] do
      test "#{name} cancels on the next probe", ctx do
        Application.put_env(:bezgelor_world, :trade, probe_ms: 20)
        on_exit(fn -> Application.delete_env(:bezgelor_world, :trade) end)
        [id1 | _] = tradable_item_ids()
        sword = give(ctx.a, 0, id1)
        pid = open_trade(ctx)
        Server.request(ctx.a.id, {:add_item, sword.id})
        flush_packets()

        case unquote(change) do
          :range -> change_zone(ctx, @guid_b, &%{&1 | position: {60.0, 0.0, 0.0}})
          :dead_b -> change_zone(ctx, @guid_b, &%{&1 | alive?: false})
          :combat_a -> change_zone(ctx, @guid_a, &%{&1 | in_combat?: true})
          :gone -> Agent.update(ctx.zone, &Map.delete(&1, @guid_a))
        end

        assert gone?(pid)
        assert [{unquote(code), true}] = results(packets(ctx.a_conn))
        assert [{unquote(code), true}] = results(packets(ctx.b_conn))
        assert_receive {:event, :trade_cancelled, %{reason: unquote(reason)}}
        assert owner(sword) == ctx.a.id
      end
    end

    test "moving away between the last probe and the commit still cancels", ctx do
      [id1 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, sword.id})
      Server.request(ctx.a.id, :commit)
      change_zone(ctx, @guid_b, &%{&1 | position: {90.0, 0.0, 0.0}})
      Server.request(ctx.b.id, :commit)
      assert gone?(pid)
      assert_receive {:event, :trade_cancelled, %{reason: :range}}
      assert owner(sword) == ctx.a.id
    end

    test "a logout cancels for the other player only", ctx do
      [id1 | _] = tradable_item_ids()
      sword = give(ctx.a, 0, id1)
      pid = open_trade(ctx)
      Server.request(ctx.a.id, {:add_item, sword.id})
      flush_packets()
      Process.exit(ctx.a_conn, :kill)
      assert gone?(pid)
      assert [{:player_log_out, true}] = results(packets(ctx.b_conn))
      assert packets(ctx.a_conn) == []
      assert_receive {:event, :trade_cancelled, %{reason: :logout, by_character_id: by}}
      assert by == ctx.a.id
      assert owner(sword) == ctx.a.id
    end

    test "an idle window closes", ctx do
      Application.put_env(:bezgelor_world, :trade, idle_timeout_ms: 60)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :trade) end)
      pid = open_trade(ctx)
      assert gone?(pid)
      assert_receive {:event, :trade_cancelled, %{reason: :timeout}}
    end

    test "requests for no trade are ignored", ctx do
      assert Server.request(ctx.a.id, :commit) == :no_trade
    end
  end
end
