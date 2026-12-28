defmodule BezgelorWorld.Matching.BoardTest do
  @moduledoc """
  The group finder's counts for addons (BezgelorWorld.Matching.Board): who is counted in which row,
  that nothing about a player but the roles they offer goes into them, that small role counts are left out
  and cannot be worked out, that a map with 3 or more players says which roles nobody offers, that one answer serves everybody for 5 seconds, and the ICComm channel they are
  asked on.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ICComm
  alias BezgelorWorld.Handler.FieldKitHandler
  alias BezgelorWorld.Matching.{Board, Core, Manager, Roles, Rules}

  @tank Roles.tank()
  @healer Roles.healer()
  @dps Roles.dps()

  # Classes: Warrior 1 (tank/dps), Esper 3 (healer/dps).
  @warrior 1
  @esper 3

  @dungeon %{
    id: 10,
    game_type_id: 7,
    world_id: 382,
    name: "Test Dungeon",
    match_type: 1,
    team_size: 5,
    min_level: 20,
    max_level: 50,
    type_flags: 0x83,
    veteran?: false,
    prerequisite_id: 0,
    prep_ms: 0,
    match_ms: 0
  }
  @other_dungeon %{@dungeon | id: 11, world_id: 1336, name: "Other Dungeon"}
  @expedition %{
    @dungeon
    | id: 107,
      game_type_id: 78,
      world_id: 3404,
      name: "Test Expedition",
      match_type: 8
  }
  @battleground %{
    @dungeon
    | id: 27,
      game_type_id: 1,
      world_id: 797,
      name: "Test Battleground",
      match_type: 0,
      team_size: 10
  }
  @maps [@dungeon, @other_dungeon, @expedition, @battleground]

  defp core do
    Core.new(
      map: fn id -> Enum.find(@maps, &(&1.id == id)) end,
      random_pool: fn mt, _levels, _veteran? -> Enum.filter(@maps, &(&1.match_type == mt)) end,
      available?: fn _ -> true end,
      shuffle: & &1
    )
  end

  defp player(cid, class),
    do: %{cid: cid, name: "Secret#{cid}", level: 30, class: class, faction: 166, online: true}

  defp queue(state, player, map_ids, now, opts \\ []) do
    request = %{
      kind: Keyword.get(opts, :kind, :maps),
      party?: Keyword.has_key?(opts, :members),
      player: player,
      members: Keyword.get(opts, :members, [player]),
      match_type: Enum.find(@maps, &(&1.id == hd(map_ids))).match_type,
      map_ids: map_ids,
      game_type_id: 0,
      flags: Keyword.get(opts, :flags, 0),
      roles: Keyword.get(opts, :roles, Roles.eligible(player.class)),
      prime_level: 0
    }

    {state, _effects} = Core.queue(state, request, now)
    state
  end

  defp row(board, map_id), do: Enum.find(board.maps, &(&1.map == map_id))

  # Several players of one class in the queue of map 10, each alone, offering `roles`.
  defp queue_each(state, cids, class, roles, now \\ 0),
    do: Enum.reduce(cids, state, &queue(&2, player(&1, class), [10], now, roles: roles))

  # A queue for map 10 of so many players per role set, put in place without the matcher.
  defp waiting(counts) do
    entries =
      for {roles, count} <- counts, n <- 1..count//1, into: %{} do
        id = {roles, n}

        {id,
         %{
           match_type: 1,
           map_ids: [10],
           solo_match?: false,
           queued_at: 0,
           members: [%{cid: id, roles: roles}]
         }}
      end

    %{core() | entries: entries}
  end

  defp role_numbers(row), do: Map.take(row, [:tank, :healer, :dps, :offers])

  # The row of map 10 for a queue of so many players per role set.
  defp row_of(counts), do: counts |> waiting() |> Board.summary(0) |> row(10)

  describe "summary/2" do
    test "an empty queue has no rows" do
      assert Board.summary(core(), 0) == %{players: 0, maps: []}
    end

    test "a row counts the players of a map and the roles they offer, with the longest wait" do
      board =
        core()
        |> queue_each(1..3, @warrior, @tank, 5_000)
        |> queue_each(4..6, @esper, @healer + @dps, 20_000)
        |> Board.summary(65_000)

      assert board.players == 6

      assert row(board, 10) == %{
               map: 10,
               world: 382,
               name: "Test Dungeon",
               type: 1,
               veteran: false,
               players: 6,
               tank: 3,
               healer: 3,
               dps: 3,
               offers: %{"tank" => 3, "healer+dps" => 3},
               missing: [],
               waited: 60
             }
    end

    test "a player who waits for several maps is in each row and once in the total" do
      board =
        core()
        |> queue(player(1, @warrior), [10, 11], 0)
        |> queue(player(2, @warrior), [11], 0, roles: @dps)
        |> queue(player(1, @warrior), [107], 0)
        |> Board.summary(0)

      assert board.players == 2
      assert for(r <- board.maps, do: {r.map, r.players}) == [{10, 1}, {11, 2}, {107, 1}]
    end

    test "the random queue counts for every map it may pick" do
      board = core() |> queue(player(1, @esper), [10], 0, kind: :random) |> Board.summary(0)
      assert for(r <- board.maps, do: {r.map, r.players}) == [{10, 1}, {11, 1}]
    end

    test "every member of a queued group counts" do
      members = [player(1, @warrior), player(2, @esper)]
      state = queue(core(), hd(members), [10], 0, members: members)
      assert Board.summary(state, 0).players == 0, "the role check is not over"

      {state, _} = Core.role_response(state, 1, @tank, true, 0)
      {state, _} = Core.role_response(state, 2, @healer, true, 0)
      assert %{players: 2} = row(Board.summary(state, 0), 10)
    end

    test "a player who offers two roles is one offer, not two" do
      board =
        core()
        |> queue_each(1..4, @esper, @healer + @dps)
        |> queue_each(5..7, @esper, @dps)
        |> Board.summary(0)

      assert %{players: 7, healer: 4, dps: 7, offers: offers} = row(board, 10)
      assert offers == %{"healer+dps" => 4, "dps" => 3}
    end

    test "no PvP match type is counted, in a row or in the total" do
      queued =
        core()
        |> queue(player(1, @warrior), [27], 0)
        |> queue(player(2, @warrior), [27], 0)
        |> queue(player(2, @warrior), [10], 0)

      assert map_size(queued.entries) == 3
      board = Board.summary(queued, 0)

      assert board.players == 1,
             "the player who waits for the battleground only is not in the total"

      assert Enum.map(board.maps, & &1.map) == [10]

      # Battleground, arena, warplot, rated battleground, open arena: told by the type, whatever the map.
      [entry | _] = Map.values(waiting([{@dps, 1}]).entries)

      for type <- [0, 3, 4, 5, 6] do
        state = %{core() | entries: %{1 => %{entry | match_type: type}}}
        assert Board.summary(state, 0) == %{players: 0, maps: []}, "match type #{type}"
      end
    end

    test "one or two of a role are left out, three are the number, none is 0" do
      for count <- 1..2 do
        row = core() |> queue_each(1..count, @warrior, @tank) |> Board.summary(0) |> row(10)
        assert row.players == count
        assert role_numbers(row) == %{}, "#{count} of a role"
      end

      row = core() |> queue_each(1..3, @warrior, @tank) |> Board.summary(0) |> row(10)
      assert role_numbers(row) == %{tank: 3, healer: 0, dps: 0, offers: %{"tank" => 3}}
    end

    test "one small number leaves out every role number of the map" do
      # 5 players of whom 3 offer damage and none heals: with those numbers, the tanks are 2.
      row = row(Board.summary(waiting([{@tank, 2}, {@dps, 3}]), 0), 10)
      assert row.players == 5
      assert role_numbers(row) == %{}

      # Every role has 3 or more, but one player offers tank alone: 5 tanks less 4 who offer both.
      row = row(Board.summary(waiting([{@tank, 1}, {@tank + @dps, 4}]), 0), 10)
      assert row.players == 5
      assert role_numbers(row) == %{}
    end

    test "from three players on, a row says which roles nobody offers; below it does not" do
      # Two players: the total and the wait, nothing about roles.
      for counts <- [[{@tank, 1}], [{@tank, 2}], [{@tank, 1}, {@healer, 1}]] do
        refute Map.has_key?(row_of(counts), :missing), inspect(counts)
      end

      # Three, with the role numbers left out: the role is named, without a number.
      row = row_of([{@tank, 1}, {@dps, 2}])
      assert row.players == 3
      assert row.missing == [:healer]
      assert role_numbers(row) == %{}

      # Somebody offers healing beside damage: not missing any more.
      assert row_of([{@tank, 1}, {@dps, 1}, {@healer + @dps, 1}]).missing == []
      assert row_of([{@tank, 1}, {@healer + @dps, 2}]).missing == []

      # With the role numbers there, `missing` names the zeros, in the order tank, healer, dps.
      row = row_of([{@dps, 3}])
      assert row.missing == [:tank, :healer]
      assert %{tank: 0, healer: 0, dps: 3} = row
      assert row_of([{@healer, 4}]).missing == [:tank, :dps]
    end

    test "a number that was left out cannot be worked out from the rest of the row" do
      sets = [@tank, @tank + @dps, @dps, @healer + @dps, @healer]

      queues =
        for a <- 0..4, b <- 0..4, c <- 0..4, d <- 0..4, e <- 0..4, a + b + c + d + e > 0 do
          counts = Enum.zip(sets, [a, b, c, d, e])
          true_counts = %{tank: a + b, healer: d + e, dps: b + c + d}
          {row(Board.summary(waiting(counts), 0), 10), true_counts}
        end

      {given, left_out} = Enum.split_with(queues, fn {row, _} -> Map.has_key?(row, :tank) end)
      assert given != [] and left_out != []

      for {row, true_counts} <- given do
        assert Map.take(row, [:tank, :healer, :dps]) == true_counts

        for number <- [row.tank, row.healer, row.dps | Map.values(row.offers)],
            do: assert(number == 0 or number >= Board.least_counted(), inspect(row))
      end

      # A role is named as missing when nobody offers it, and only then.
      for {row, true_counts} <- queues, row.players >= Board.least_counted() do
        assert row.missing ==
                 for(role <- [:tank, :healer, :dps], true_counts[role] == 0, do: role),
               inspect(row)
      end

      # The same row stands for queues with different numbers of each role that somebody offers.
      for {row, all_counts} <- Enum.group_by(left_out, &elem(&1, 0), &elem(&1, 1)),
          role <- [:tank, :healer, :dps] -- Map.get(row, :missing, []) do
        possible = all_counts |> Enum.map(& &1[role]) |> Enum.uniq()
        assert length(possible) > 1, "#{inspect(row)} gives away #{role} #{inspect(possible)}"
      end
    end

    test "the longest wait is rounded to the nearest whole minute" do
      state =
        core() |> queue(player(1, @warrior), [10], 0) |> queue(player(2, @warrior), [10], 50_000)

      for {now, waited} <- [
            {50_000, 60},
            {89_999, 60},
            {90_000, 120},
            {149_999, 120},
            {150_000, 180}
          ],
          do: assert(row(Board.summary(state, now), 10).waited == waited, "after #{now} ms")

      fresh = queue(core(), player(1, @warrior), [10], 0)
      assert row(Board.summary(fresh, 29_999), 10).waited == 0
      assert row(Board.summary(fresh, 30_000), 10).waited == 60
    end

    test "an expedition has no roles; a request that wants no others is not counted" do
      board =
        1..4
        |> Enum.reduce(core(), &queue(&2, player(&1, @warrior), [107], 0))
        |> Board.summary(0)

      assert row(board, 107).players == 4
      refute Map.has_key?(row(board, 107), :tank)
      refute Map.has_key?(row(board, 107), :offers)
      refute Map.has_key?(row(board, 107), :missing)

      alone = queue(core(), player(1, @warrior), [107], 0, flags: Rules.flag(:solo_match))
      assert map_size(alone.entries) == 1
      assert Board.summary(alone, 0) == %{players: 0, maps: []}
    end
  end

  describe "shared/3" do
    test "two who ask within five seconds share one computed answer; the next one sees the change" do
      one = queue(core(), player(1, @warrior), [10], 0)
      two = queue(one, player(2, @warrior), [10], 1_000)

      first = Board.shared(nil, one, 1_000)
      assert {1_000, %{players: 1}} = first

      # The queue has changed; the answer is the first one, not a new count.
      assert Board.shared(first, two, 1_001) == first
      assert Board.shared(first, two, 5_999) == first

      # Five seconds old is too old.
      assert {6_000, %{players: 2}} = Board.shared(first, two, 6_000)
    end

    test "an empty queue is an answer like any other" do
      first = Board.shared(nil, core(), 0)
      assert first == {0, %{players: 0, maps: []}}
      queued = queue(core(), player(1, @warrior), [10], 0)
      assert Board.shared(first, queued, 4_999) == first
      assert {5_000, %{players: 1}} = later = Board.shared(first, queued, 5_000)
      assert {10_000, %{players: 0, maps: []}} = Board.shared(later, core(), 10_000)
    end
  end

  describe "the channel" do
    setup do
      before = :sys.get_state(Manager).core
      now = System.monotonic_time(:millisecond)
      queued = queue(core(), player(9_460_001, @warrior), [10], now)
      :sys.replace_state(Manager, &%{&1 | core: queued, board: nil})
      on_exit(fn -> :sys.replace_state(Manager, &%{&1 | core: before, board: nil}) end)
      {:ok, state: %{session_data: %{character_id: 9_460_002, character_name: "Asker"}}}
    end

    defp join(name, state) do
      PacketWriter.new()
      |> PacketWriter.write_bits(ICComm.channel_type(:global), 3)
      |> PacketWriter.write_bits(0, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.to_binary()
      |> FieldKitHandler.join(state)
    end

    # {the message result, the answer decoded (nil without one), its raw text, state}
    defp ask(text, state) do
      {:reply_multi_world_encrypted, [{:server_ic_comm_message_result, result} | rest], state} =
        PacketWriter.new()
        |> PacketWriter.write_bits(Board.channel_id(), 64)
        |> PacketWriter.write_bits(7, 32)
        |> PacketWriter.write_string(text)
        |> PacketWriter.write_wide_string("")
        |> PacketWriter.to_binary()
        |> FieldKitHandler.message(state)

      r = PacketReader.new(result)
      {:ok, _id, r} = PacketReader.read_bits(r, 64)
      {:ok, 7, r} = PacketReader.read_bits(r, 32)
      {:ok, code, _} = PacketReader.read_bits(r, 4)

      answer =
        case rest do
          [] ->
            nil

          [{:server_ic_comm_directed_message, data}] ->
            r = PacketReader.new(data)
            {:ok, id, r} = PacketReader.read_bits(r, 64)
            assert id == Board.channel_id()
            {:ok, answer, _} = PacketReader.read_string(r)
            answer
        end

      {code, answer && Jason.decode!(answer), answer, state}
    end

    @status ~s({"v":1,"id":3,"op":"queue.status"})

    test "opens for a player, without a Field Kit session", %{state: state} do
      {:reply_world_encrypted, :server_ic_comm_channel_join, payload, after_join} =
        join("BezgelorLFG", state)

      r = PacketReader.new(payload)
      {:ok, 1, r} = PacketReader.read_bits(r, 3)
      {:ok, id, r} = PacketReader.read_bits(r, 64)
      {:ok, "BezgelorLFG", _} = PacketReader.read_wide_string(r)
      assert id == Board.channel_id()
      assert after_join == state
    end

    test "answers the counts, and nothing that says who is queued", %{state: state} do
      {code, answer, text, _} = ask(@status, state)
      assert code == ICComm.message_result(:sent)

      assert %{"re" => 3, "ok" => true, "data" => %{"players" => 1, "maps" => [row]}} = answer

      assert Enum.sort(Map.keys(row)) ==
               ~w(map name players type veteran waited world)

      assert row["players"] == 1
      refute text =~ "tank"
      refute text =~ "Secret"
      refute text =~ "9460001"
    end

    test "every connection gets the kept answer while it is fresh, and a new one after", %{
      state: state
    } do
      kept = %{players: 99, maps: []}
      keep = fn at -> :sys.replace_state(Manager, &%{&1 | board: {at, kept}}) end
      other = put_in(state.session_data.character_id, 9_460_003)

      # (stamped ahead, so that a slow run cannot make it old)
      keep.(System.monotonic_time(:millisecond) + 60_000)

      for asker <- [state, other],
          do: assert({_, %{"data" => %{"players" => 99}}, _, _} = ask(@status, asker))

      keep.(System.monotonic_time(:millisecond) - Board.shared_ms())
      assert {_, %{"data" => %{"players" => 1}}, _, _} = ask(@status, state)
    end

    test "an empty queue is answered with no rows", %{state: state} do
      :sys.replace_state(Manager, &%{&1 | core: core(), board: nil})
      {_, answer, _, _} = ask(@status, state)
      assert %{"ok" => true, "data" => %{"players" => 0, "maps" => []}} = answer
    end

    test "another op and text that is no request are errors", %{state: state} do
      {_, answer, _, state} = ask(~s({"v":1,"id":4,"op":"bug.status"}), state)
      assert %{"re" => 4, "ok" => false, "error" => %{"code" => "unknown_op"}} = answer
      {_, answer, _, _} = ask("hello", state)
      assert %{"ok" => false, "error" => %{"code" => "bad_request"}} = answer
    end

    test "the eleventh question in ten seconds is throttled", %{state: state} do
      state = Enum.reduce(1..10, state, fn _, st -> @status |> ask(st) |> elem(3) end)
      {code, answer, _, _} = ask(@status, state)
      assert code == ICComm.message_result(:throttled)
      assert %{"re" => 3, "error" => %{"code" => "throttled"}} = answer
    end

    test "a connection without a character gets no answer" do
      {code, answer, _, _} = ask(@status, %{session_data: %{}})
      assert code == ICComm.message_result(:not_in_channel)
      assert answer == nil
    end
  end
end
