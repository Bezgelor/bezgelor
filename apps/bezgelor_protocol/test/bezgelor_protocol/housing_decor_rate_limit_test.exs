defmodule BezgelorProtocol.HousingDecorRateLimitTest do
  @moduledoc """
  A client entering a residence reports its decor in a burst: 500 distinct, valid
  ClientHousingPlaceDecor messages in one go (the house's door decor 633, one
  residence, rotation as the real client sent it). Every one of them must reach
  its handler, in order, and must not be taken for a flood: no message dropped,
  no packet-flood disconnect.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorProtocol.{PacketWriter, RateLimit, TrustChecks}
  alias BezgelorProtocol.Packets.World.ClientHousing

  @residence 1229
  @outside {1487.921875, -711.7042236328125, 1440.810546875}
  @count 500
  @first_id 7_000_000_001

  # The handler the connection would route the message to: it reads the payload
  # with the real reader and records the decor id it was given, in order, and the
  # decoded report with it (info, operation and place as the reader gives them).
  defmodule Forwarded do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      {:ok, %{decor_id: id} = report} = ClientHousing.read(:client_housing_place_decor, payload)
      session = state.session_data

      {:ok,
       %{
         state
         | session_data:
             session
             |> Map.update(:forwarded, [id], &[id | &1])
             |> Map.update(:forwarded_reports, [report], &[report | &1])
       }}
    end
  end

  # A handler for the messages that only touch the decor memory (ClientEnteredWorld): it
  # records nothing and changes nothing.
  defmodule PassThrough do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(_payload, state), do: {:ok, state}
  end

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    on_exit(fn -> restore(previous) end)

    # The real defaults, with only the rate limit set to reject.
    Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
    :ok
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_protocol, :trust_checks)
  defp restore(previous), do: Application.put_env(:bezgelor_protocol, :trust_checks, previous)

  test "500 valid decor reports all reach the handler, in order" do
    ids = for i <- 0..(@count - 1), do: @first_id + i
    payloads = Enum.map(ids, &place_decor(@residence, &1, @outside))

    # Every payload is what the real reader takes: one residence, decor 633, operation 0.
    for {id, payload} <- Enum.zip(ids, payloads) do
      assert {:ok,
              %{
                residence: {1, @residence},
                decor_id: ^id,
                decor_info_id: 633,
                operation: 0,
                floats: [_, _, _, _, _, _, _]
              }} = ClientHousing.read(:client_housing_place_decor, payload)
    end

    state = %{session_data: %{client_addr: "test", character_name: "Tester"}}

    state =
      Enum.reduce(payloads, state, fn payload, state ->
        {:ok, state} = RateLimit.dispatch(state, :client_housing_place_decor, payload, Forwarded)
        state
      end)

    forwarded = state.session_data[:forwarded] |> Enum.reverse()

    assert forwarded == ids,
           "the burst lost #{@count - length(forwarded)} of #{@count} decor reports" <>
             " (first lost #{inspect(first_missing(ids, forwarded))});" <>
             " messages over the limit: #{inspect(RateLimit.totals(state.session_data))}," <>
             " packet flood marker: #{inspect(state.session_data[:packet_flood])}"

    refute state.session_data[:packet_flood]
    refute_received {:disconnect, :packet_flood}
  end

  defp first_missing(ids, forwarded) do
    seen = MapSet.new(forwarded)
    Enum.find(ids, &(not MapSet.member?(seen, &1)))
  end

  # -- a change under an already seen decor id, with the soft allowance spent ---------------
  #
  # The client reports the same decor id more than once: the door it just placed, moved a
  # little, with another decor info, with another operation, or from the other side of the
  # house. `decor_verdict/4` takes the soft allowance for every report that is not a repeat
  # of the last one forwarded. With the allowance spent, a changed operation, decor info or
  # floor is discarded like excess motion, and a move on this floor can suppress the only
  # report of the other door. These cases pin what must still reach the handler.

  # The two doors a real client reported (`housing_session_test.exs`, "the house door"):
  # decor 633, outside, and the matching inside one a hundred metres lower.
  @door_info 633
  @inside {1482.39453125, -811.41650390625, 1444.5390625}

  # A session shaped like an old one: family buckets and statistics already there, no decor
  # keys and no map entry yet. Every decor case leaves these values as they are.
  @other_bucket %{tokens: 12.0, at: 1_000}
  @other_stats %{total: 3, window_at: 1_000, window: 1, pending: 0, logged_at: nil}

  defp old_session do
    %{
      client_addr: "test",
      character_name: "Tester",
      rate_limit: %{other: @other_bucket, movement: %{tokens: 40.0, at: 1_000}},
      rate_limit_stats: %{other: @other_stats}
    }
  end

  # The soft allowance as a spent one: a real empty bucket stamped a little in the future, so
  # that `TokenBucket.take/4` clamps the elapsed time to zero and a report at the wall clock
  # gets no token. No test sleeps for a bucket to refill.
  defp spent(now), do: %{tokens: 0.0, at: now + 60_000}

  defp fresh, do: %{tokens: 300.0, at: now()}

  defp now, do: System.monotonic_time(:millisecond)

  # Dispatch one real payload through the rate limit and answer the state it left.
  defp send_report(state, payload) do
    {:ok, state} = RateLimit.dispatch(state, :client_housing_place_decor, payload, Forwarded)
    state
  end

  # What Forwarded was given, oldest first.
  defp delivered(state), do: (state.session_data[:forwarded_reports] || []) |> Enum.reverse()

  defp last_delivered(state), do: List.last(delivered(state))

  # The state after one admitted report of decor id 41 at the outside door, with the soft
  # allowance spent: that one report is the only one delivered.
  defp spent_after_first(now) do
    state = send_report(%{session_data: old_session()}, place_decor(@residence, 41, @outside))
    assert [%{decor_id: 41}] = delivered(state)
    %{state | session_data: Map.put(state.session_data, :decor_soft, spent(now))}
  end

  # The family's bucket and statistics, the flood marker and any disconnect: unchanged.
  defp assert_old_family_state(state) do
    assert state.session_data[:rate_limit][:other] == @other_bucket
    assert state.session_data[:rate_limit_stats][:other] == @other_stats
    refute state.session_data[:packet_flood]
    refute_received {:disconnect, :packet_flood}
  end

  defp assert_position(floats, {x, y, z}) do
    assert [fx, fy, fz | _] = floats
    assert fx == x
    assert fy == y
    assert fz == z
  end

  # -- the live threshold changing under a session that already has state --------------
  #
  # `TrustChecks.rate_limit/0` is read for every message, so a setting changed while a
  # connection lives is the setting the next report is judged by. What the session
  # already holds (its last places, its soft allowance, its raw budget, its drop window
  # and its families' buckets) survives that change untouched.

  @high_drops 10_000
  @default_drops 200
  # A hard bucket's clock stamped this far ahead never refills: `TokenBucket.take/4`
  # clamps the elapsed time to zero, so a report costs exactly one token.
  @ahead_ms 60_000

  # The raw budget's clock, stamped a little ahead of the monotonic clock just before a
  # dispatch whose exact cost matters. Only `decor_hard.at` changes: its tokens, the
  # statistics, the remembered reports and every other key stay as they are.
  defp restamp_hard(state) do
    case state.session_data[:decor_hard] do
      %{at: _at} = hard ->
        put_in(state.session_data[:decor_hard], %{hard | at: now() + @ahead_ms})

      _none ->
        state
    end
  end

  # Every report in `payloads` goes through the rate limit and the handler, in order,
  # with the raw budget re-stamped before each one: every report costs exactly one token
  # and the drop count is the number of reports, not the scheduler's.
  defp send_all(state, payloads) do
    Enum.reduce(payloads, state, fn payload, state ->
      state = restamp_hard(state)
      {:ok, state} = RateLimit.dispatch(state, :client_housing_place_decor, payload, Forwarded)
      state
    end)
  end

  # The setting the server reads for the next report, and the mode it reads it in.
  defp assert_setting(drops) do
    config = TrustChecks.rate_limit()
    assert config.mode == :reject
    assert config.flood_drops == drops
  end

  # The decor statistics as `decor_over/3` leaves them just below the two boundary
  # drops of a cutoff: `cutoff - 2` drops in the window that is still open (stamped
  # ahead, so no report starts a new one), nothing logged and nothing pending.
  defp seeded_stats(cutoff),
    do: %{total: cutoff - 2, window_at: now() + @ahead_ms, window: cutoff - 2}

  # A session with the old family state and a hard bucket that holds no token: every
  # report is over the raw bound, and no test sleeps for one to refill (stamped ahead,
  # the elapsed time is clamped to zero).
  defp hard_session,
    do: %{
      session_data: Map.put(old_session(), :decor_hard, %{tokens: 0.0, at: now() + @ahead_ms})
    }

  # The old session's family bucket and statistics, with nothing counted in them.
  defp assert_families_unmoved(state) do
    assert state.session_data[:rate_limit][:other] == @other_bucket
    assert state.session_data[:rate_limit_stats][:other] == @other_stats
  end

  describe "the live threshold changing under a populated session" do
    test "an old session keeps its decor state and its families across a change" do
      previous = Application.get_env(:bezgelor_protocol, :trust_checks)

      Application.put_env(:bezgelor_protocol, :trust_checks,
        rate_limit: [mode: :reject, flood_drops: @high_drops]
      )

      on_exit(fn -> restore(previous) end)
      assert_setting(@high_drops)

      # An old session: family buckets and statistics, no decor keys, no entity_guid.
      session = old_session()

      state =
        %{session_data: session}
        |> restamp_hard()
        |> send_report(place_decor(@residence, 41, @outside))

      assert [%{decor_id: 41}] = delivered(state)
      assert_position(last_delivered(state).floats, @outside)
      remembered = state.session_data[:decor_last]
      soft = state.session_data[:decor_soft]
      assert is_map(remembered)
      assert is_map(state.session_data[:decor_hard])

      # Its exact repeat is suppressed and remembered nowhere: no second delivery, and
      # the place remembered stays the admitted one.
      budget = state.session_data[:decor_hard].tokens
      state = state |> restamp_hard() |> send_report(place_decor(@residence, 41, @outside))
      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_last] == remembered
      assert state.session_data[:decor_hard].tokens == budget - 1.0

      # The setting changes under that same populated state, in the same process.
      Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
      assert_setting(@default_drops)

      # The exact repeat is still suppressed by the surviving memory, and still costs
      # nothing of the soft allowance: it is not motion.
      state = state |> restamp_hard() |> send_report(place_decor(@residence, 41, @outside))
      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_last] == remembered
      assert state.session_data[:decor_soft] == soft

      # A move of 0.25 m on x, under the same id, decor info and operation: the same
      # decor still there, so still a repeat. Suppressed, nothing remembered, no token.
      near = place_decor_at(@residence, 41, 0, x(0.25))
      state = state |> restamp_hard() |> send_report(near)
      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_last] == remembered
      assert state.session_data[:decor_soft] == soft

      # Operation changes at the unchanged place use the same path: over the spent soft
      # allowance they are not motion over this floor, so each one reaches the handler.
      state = state |> restamp_hard() |> send_report(place_decor_at(@residence, 41, 1, @outside))
      assert [_, %{decor_id: 41, operation: 1} = turned] = delivered(state)
      assert_position(turned.floats, @outside)

      # 1 -> 0 back at the same place is another operation change, not a repeat of 1.
      state = state |> restamp_hard() |> send_report(place_decor_at(@residence, 41, 0, @outside))
      assert [_, _, %{decor_id: 41, operation: 0} = back] = delivered(state)
      assert_position(back.floats, @outside)

      # So 0 -> 1 -> 0 at one place delivered all three, oldest first, and the memory is
      # the last one: operation 0 at the same place as before.
      assert Enum.map(delivered(state), & &1.operation) == [0, 1, 0]
      assert state.session_data[:decor_last] == remembered

      # The other side of the house is still delivered, and so is a new decor id.
      state = state |> restamp_hard() |> send_report(place_decor(@residence, 41, @inside))
      assert [_, _, _, %{decor_id: 41} = inside] = delivered(state)
      assert_position(inside.floats, @inside)
      assert state.session_data[:decor_last] != remembered

      state = state |> restamp_hard() |> send_report(place_decor(@residence, 42, @outside))
      assert [_, _, _, _, %{decor_id: 42}] = delivered(state)
      remembered_before_repeat = state.session_data[:decor_last]

      # The last forwarded report of id 41, byte for byte as it was sent: at the inside
      # door now, and remembered so. Repeating it in the same map entry is suppressed,
      # and nothing of the memory moves, neither its entry nor the other id's.
      last_inside = place_decor(@residence, 41, @inside)
      state = state |> restamp_hard() |> send_report(last_inside)
      assert [_, _, _, _, %{decor_id: 42}] = delivered(state)
      assert state.session_data[:decor_last] == remembered_before_repeat

      # Only the map entry changes; the same payload is then a first report in this entry
      # and reaches the handler, whatever the place remembered under the old one.
      budget = state.session_data[:decor_hard].tokens
      entered = put_in(state.session_data[:map_entry_ref], make_ref())
      entered = entered |> restamp_hard() |> send_report(last_inside)

      assert [_, _, _, _, %{decor_id: 42}, %{decor_id: 41} = reentered] = delivered(entered)
      assert_position(reentered.floats, @inside)

      # The raw budget is the one the session already had, less exactly the one token
      # every raw report costs: a new map entry does not start it again.
      assert entered.session_data[:decor_hard].tokens == budget - 1.0

      # The old families are byte for byte what they were, with nothing counted.
      assert_old_family_state(entered)

      assert :erlang.term_to_binary(entered.session_data[:rate_limit]) ==
               :erlang.term_to_binary(session[:rate_limit])

      assert :erlang.term_to_binary(entered.session_data[:rate_limit_stats]) ==
               :erlang.term_to_binary(session[:rate_limit_stats])

      assert RateLimit.totals(entered.session_data) == %{other: @other_stats.total}
      refute Map.has_key?(entered.session_data, :decor_stats)
      refute_received {:disconnect, :packet_flood}

      # The setup's setting is the one restored, and it reads the default cutoff.
      restore(previous)
      assert_setting(@default_drops)
    end

    test "210 drops past 200 stay connected under 10_000, and the next one at 200 disconnects" do
      previous = Application.get_env(:bezgelor_protocol, :trust_checks)

      Application.put_env(:bezgelor_protocol, :trust_checks,
        rate_limit: [mode: :reject, flood_drops: @high_drops]
      )

      on_exit(fn -> restore(previous) end)
      assert_setting(@high_drops)

      # 210 raw drops over an empty hard bucket: past the default cutoff, far below the
      # live one. `send_all/2` re-stamps the budget before each report, so exactly 210
      # are dropped whatever the scheduler did between them.
      state =
        send_all(hard_session(), for(_ <- 1..210, do: place_decor(@residence, 41, @outside)))

      assert_setting(@high_drops)
      assert delivered(state) == []
      assert %{total: 210, window: 210} = state.session_data[:decor_stats]
      refute state.session_data[:packet_flood]
      refute_received {:disconnect, :packet_flood}
      assert_old_family_state(state)
      hard = state.session_data[:decor_hard]
      assert hard.tokens == 0.0

      # The same state and process under the default setting: its 210th drop in the window
      # the session already has reaches the cutoff, and disconnects exactly once.
      Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
      assert_setting(@default_drops)

      log =
        capture_log(fn ->
          send(
            self(),
            {:verdict,
             state
             |> restamp_hard()
             |> RateLimit.dispatch(
               :client_housing_place_decor,
               place_decor(@residence, 41, @outside),
               Forwarded
             )}
          )
        end)

      assert_received {:verdict, {:ok, disconnected}}
      assert_setting(@default_drops)
      assert disconnected.session_data[:packet_flood]
      assert %{total: 211, window: 211} = disconnected.session_data[:decor_stats]
      assert delivered(disconnected) == []
      # The empty budget is the one the session had, not a new full one (1200.0), and the
      # window is the one that was already open.
      assert disconnected.session_data[:decor_hard].tokens == hard.tokens

      assert disconnected.session_data[:decor_stats].window_at ==
               state.session_data[:decor_stats].window_at

      # The marker, once: the second one is not there.
      assert_received {:disconnect, :packet_flood}
      refute_received {:disconnect, :packet_flood}

      assert log =~ "211 decor reports dropped within 10000 ms; disconnecting (packet flood)"
      assert_families_unmoved(disconnected)

      # Everything after the disconnect is dropped, whatever the setting then reads.
      assert {:drop, _} = RateLimit.admit(disconnected, :client_housing_place_decor, now())
    end

    test "each cutoff disconnects on the drop that reaches it, and not below it" do
      previous = Application.get_env(:bezgelor_protocol, :trust_checks)
      on_exit(fn -> restore(previous) end)

      for cutoff <- [@default_drops, @high_drops] do
        Application.put_env(:bezgelor_protocol, :trust_checks,
          rate_limit: [mode: :reject, flood_drops: cutoff]
        )

        assert_setting(cutoff)

        # Seeded as the runtime leaves the statistics just below the boundary, over an
        # empty hard bucket: the next report is the last drop below the cutoff.
        state = put_in(hard_session().session_data[:decor_stats], seeded_stats(cutoff))
        payload = place_decor(@residence, 41, @outside)

        state = send_all(state, [payload])

        assert_setting(cutoff)
        assert delivered(state) == []
        assert %{total: total, window: window} = state.session_data[:decor_stats]
        assert {total, window} == {cutoff - 1, cutoff - 1}
        refute state.session_data[:packet_flood]
        refute_received {:disconnect, :packet_flood}
        assert_families_unmoved(state)
        hard = state.session_data[:decor_hard]
        seeded_window = state.session_data[:decor_stats].window_at

        # One more reaches the cutoff at that setting: one disconnect and one marker,
        # bought with exactly one token of the budget the session already had.
        log =
          capture_log(fn ->
            send(
              self(),
              {:verdict,
               state
               |> restamp_hard()
               |> RateLimit.dispatch(:client_housing_place_decor, payload, Forwarded)}
            )
          end)

        assert_received {:verdict, {:ok, disconnected}}
        assert_setting(cutoff)
        assert disconnected.session_data[:packet_flood]

        assert %{total: total, window: window} = disconnected.session_data[:decor_stats]
        assert {total, window} == {cutoff, cutoff}
        assert delivered(disconnected) == []
        # The empty budget stayed empty (a new one would hold 1200.0), and the window is
        # the seeded one: neither was started again by the disconnect.
        assert disconnected.session_data[:decor_hard].tokens == hard.tokens
        assert disconnected.session_data[:decor_stats].window_at == seeded_window
        # The marker, once: the second one is not there.
        assert_received {:disconnect, :packet_flood}
        refute_received {:disconnect, :packet_flood}

        assert log =~
                 "#{cutoff} decor reports dropped within 10000 ms; disconnecting (packet flood)"

        assert_families_unmoved(disconnected)
      end
    end
  end

  describe "a change under an already seen decor id, with the soft allowance spent" do
    test "the same id at the inside door reaches the handler, in order" do
      state = spent_after_first(System.monotonic_time(:millisecond))
      state = send_report(state, place_decor(@residence, 41, @inside))

      assert [first, last] = delivered(state)

      # The received operation, info and place, not only the id.
      assert %{decor_id: 41, decor_info_id: @door_info, operation: 0} = first
      assert_position(first.floats, @outside)
      assert %{decor_id: 41, decor_info_id: @door_info, operation: 0} = last
      assert_position(last.floats, @inside)

      assert_old_family_state(state)
    end

    test "a changed decor info at the unchanged place reaches the handler" do
      state = spent_after_first(System.monotonic_time(:millisecond))
      state = send_report(state, place_decor_info(@residence, 41, 634, 0, @outside))

      assert [first, last] = delivered(state)
      assert %{decor_id: 41, decor_info_id: @door_info, operation: 0} = first
      assert %{decor_id: 41, decor_info_id: 634, operation: 0} = last
      assert_position(last.floats, @outside)

      assert_old_family_state(state)
    end

    test "operation changes under the same id reach the handler, at the unchanged place" do
      state = spent_after_first(System.monotonic_time(:millisecond))

      state =
        Enum.reduce([1, 0, 2, 0], state, fn op, state ->
          state = send_report(state, place_decor_op(@residence, 41, @door_info, op, @outside))

          assert %{decor_id: 41, decor_info_id: @door_info, operation: ^op} =
                   last_delivered(state)

          assert_position(last_delivered(state).floats, @outside)
          state
        end)

      # The first report (operation 0), then 1, 0, 2 and 0 back at the same place.
      assert Enum.map(delivered(state), & &1.operation) == [0, 1, 0, 2, 0]
      assert_old_family_state(state)
    end

    test "motion within the vertical tolerance is held; a report beyond it passes" do
      state = spent_after_first(System.monotonic_time(:millisecond))

      # 0.6 m along the floor and 0.4 m up: still this floor (the same 0.5 m tolerance as
      # along it), so it is the motion the spent allowance holds, dropped quietly.
      state = send_report(state, place_decor_at(@residence, 41, 0, up(0.6, 0.4)))
      assert [%{decor_id: 41}] = delivered(state)

      # 0.6 m along and 0.9 m up, still the same decor info and operation: another floor, so
      # it does not take a motion token and reaches the handler.
      state = send_report(state, place_decor_at(@residence, 41, 0, up(0.6, 0.9)))

      assert [first, last] = delivered(state)
      assert %{decor_id: 41} = first
      assert %{decor_id: 41} = last
      assert_position(last.floats, up(0.6, 0.9))
      assert_old_family_state(state)
    end

    test "a horizontal move on this floor is dropped quietly and moves nothing" do
      now = System.monotonic_time(:millisecond)
      state = spent_after_first(now)

      # 0.6 m along x at the same elevation: motion, and no token for it.
      dropped = send_report(state, place_decor_at(@residence, 41, 0, x(0.6)))

      assert [only] = delivered(dropped)
      assert %{decor_id: 41} = only
      assert_position(only.floats, @outside)
      assert dropped.session_data[:decor_last] == state.session_data[:decor_last]
      assert dropped.session_data[:decor_soft].tokens == 0.0
      # No message over any family's limit: the totals are the old session's, unchanged.
      assert RateLimit.totals(dropped.session_data) == %{other: 3}
      assert_old_family_state(dropped)

      # And the inside door after it still reaches the handler.
      after_move = send_report(dropped, place_decor(@residence, 41, @inside))
      assert [first, inside] = delivered(after_move)
      assert %{decor_id: 41} = first
      assert %{decor_id: 41} = inside
      assert_position(inside.floats, @inside)
      assert_old_family_state(after_move)
    end

    test "small steps are judged against the last admitted report, not a dropped one" do
      state = spent_after_first(System.monotonic_time(:millisecond))
      admitted = state.session_data[:decor_last]

      # 0.6 m on: no token, dropped, and nothing about it remembered.
      state = send_report(state, place_decor_at(@residence, 41, 0, x(0.6)))
      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_last] == admitted

      # 0.9 m on, with a token: 0.3 m from the dropped report but 0.9 m from the last one
      # admitted. Compared with the dropped place, it would pass for the same decor.
      state = %{state | session_data: Map.put(state.session_data, :decor_soft, fresh())}
      state = send_report(state, place_decor_at(@residence, 41, 0, x(0.9)))

      assert [first, last] = delivered(state)
      assert %{decor_id: 41} = first
      assert %{decor_id: 41} = last
      assert_position(last.floats, x(0.9))
      assert_old_family_state(state)

      # 0.3 m from the report just admitted (0.6 m from the one before it) with a token: a
      # near repeat of the place remembered, so dropped and no token taken. A comparison
      # with a dropped report would have forwarded it.
      state = %{state | session_data: Map.put(state.session_data, :decor_soft, fresh())}
      soft = state.session_data[:decor_soft]
      state = send_report(state, place_decor_at(@residence, 41, 0, x(1.2)))
      assert [%{decor_id: 41}, %{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_soft] == soft
      assert_old_family_state(state)
    end

    test "the 0.5 m boundary is strict on every axis" do
      # With a token available only a repeat is dropped, so it is the boundary that is
      # measured, not the spent allowance.
      for {axis, index} <- [{:x, 0}, {:y, 1}, {:z, 2}] do
        state = send_report(%{session_data: old_session()}, place_decor(@residence, 41, @outside))
        state = %{state | session_data: Map.put(state.session_data, :decor_soft, fresh())}

        # 0.49975 m on that axis: the same decor still there, dropped, and no token taken.
        soft = state.session_data[:decor_soft]
        state = send_report(state, place_decor_at(@residence, 41, 0, at(axis, 0.499755859375)))
        assert length(delivered(state)) == 1, "#{axis}: 0.49975 m is a repeat"
        assert state.session_data[:decor_soft] == soft

        # Exactly 0.5 m: a move, so it takes the token and reaches the handler.
        moved = at(axis, 0.5)
        state = send_report(state, place_decor_at(@residence, 41, 0, moved))

        assert %{decor_id: 41, floats: floats} = last_delivered(state)
        assert Enum.at(floats, index) == elem(moved, index)

        # The 0.5 m report is the place now remembered: 0.49975 m further is that decor
        # again, dropped, and the remembered place does not move.
        remembered = state.session_data[:decor_last]
        state = send_report(state, place_decor_at(@residence, 41, 0, at(axis, 0.999755859375)))
        assert length(delivered(state)) == 2, "#{axis}: 0.49975 m from the admitted place"
        assert state.session_data[:decor_last] == remembered
      end
    end

    test "fresh ids are delivered with the soft allowance spent" do
      state = spent_after_first(System.monotonic_time(:millisecond))

      state =
        Enum.reduce(1..10, state, fn n, state ->
          send_report(state, place_decor(@residence, 100 + n, @outside))
        end)

      assert Enum.map(delivered(state), & &1.decor_id) == [41 | Enum.to_list(101..110)]
      assert_old_family_state(state)
    end

    test "a new map entry makes the same id and place a first report again" do
      state = spent_after_first(System.monotonic_time(:millisecond))

      # A world entry gives a new map entry: the place remembered under the old one cannot
      # match, even before anything is forgotten.
      entered = put_in(state.session_data[:map_entry_ref], make_ref())
      entered = send_report(entered, place_decor(@residence, 41, @outside))

      assert [first, second] = delivered(entered)
      assert %{decor_id: 41} = first
      assert %{decor_id: 41} = second
      assert_position(second.floats, @outside)
      assert_old_family_state(entered)
    end

    test "a world entry and a house update forget the remembered places" do
      state = spent_after_first(System.monotonic_time(:millisecond))
      assert is_map(state.session_data[:decor_last])
      assert_old_family_state(state)

      # The hook `dispatch/4` runs on ClientEnteredWorld, which is itself an `:other` message:
      # only that family's bucket moves, never the decor allowance or the hard bound.
      entered = put_in(state.session_data[:map_entry_ref], make_ref())
      hard = entered.session_data[:decor_hard]
      soft = entered.session_data[:decor_soft]
      {:ok, entered} = RateLimit.dispatch(entered, :client_entered_world, <<>>, PassThrough)
      assert entered.session_data[:decor_last] == nil
      assert entered.session_data[:decor_hard] == hard
      assert entered.session_data[:decor_soft] == soft
      assert entered.session_data[:rate_limit_stats][:other] == @other_stats

      entered = send_report(entered, place_decor(@residence, 41, @outside))
      assert [%{decor_id: 41}, %{decor_id: 41}] = delivered(entered)

      # The hook `Connection` runs on a residence update (ServerHousingResidences).
      updated = RateLimit.forget_decor(entered)
      assert updated.session_data[:decor_last] == nil

      updated = send_report(updated, place_decor(@residence, 41, @outside))
      assert [first, second, third] = delivered(updated)
      assert %{decor_id: 41} = first
      assert %{decor_id: 41} = second
      assert %{decor_id: 41} = third
      assert_position(third.floats, @outside)
      refute updated.session_data[:packet_flood]
      refute_received {:disconnect, :packet_flood}
    end

    test "the memory stays bounded, and an update at the cap keeps the other keys" do
      state = %{session_data: old_session()}

      # 256 decor ids: every first report is forwarded whatever the allowance has left.
      state =
        Enum.reduce(1..256, state, fn i, state ->
          send_report(state, place_decor(@residence, 20_000 + i, @outside))
        end)

      assert map_size(state.session_data[:decor_last]) == 256

      # An UPDATE of a key already there (a move of 0.6 m with a token): remembered in its
      # place, and the other 255 are not thrown away for it.
      state = %{state | session_data: Map.put(state.session_data, :decor_soft, fresh())}
      state = send_report(state, place_decor_at(@residence, 20_001, 0, x(0.6)))

      last = state.session_data[:decor_last]
      assert map_size(last) == 256
      assert Map.has_key?(last, {{1, @residence}, 20_002})
      assert Map.has_key?(last, {{1, @residence}, 20_256})

      # A 257th id at the cap starts the memory again: bounded, never growing.
      state = send_report(state, place_decor(@residence, 20_257, @outside))
      assert map_size(state.session_data[:decor_last]) <= 256
      assert_old_family_state(state)
    end
  end

  describe "the raw hard budget" do
    test "repeats are counted against it, and only against it" do
      now = System.monotonic_time(:millisecond)
      state = spent_after_first(now)

      # A real hard bucket of 50, stamped ahead of the wall clock before each report by
      # `send_all/2`: no refill between them, so every report costs exactly one token and
      # the soft allowance is full.
      hard = %{tokens: 50.0, at: now + 60_000}
      state = %{state | session_data: Map.put(state.session_data, :decor_hard, hard)}
      soft = state.session_data[:decor_soft]

      state =
        send_all(state, for(_ <- 1..3, do: place_decor(@residence, 41, @outside)))

      # The repeats are dropped before the soft allowance (no token there) but counted here.
      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:decor_hard].tokens == 47.0
      assert state.session_data[:decor_soft] == soft
      assert_old_family_state(state)
    end

    test "the hard burst capacity is separate from its sustained rate" do
      now = System.monotonic_time(:millisecond)

      # A full hard bucket (1200, the burst) that cannot refill: `send_all/2` stamps it ahead
      # of the wall clock before each report, so a report's elapsed time is clamped to zero
      # every time (`TokenBucket.take/4` writes the wall clock back as `at` on each dispatch,
      # so one future stamp alone would let a later take refill). 1000 repeats are fewer than
      # the burst, so the raw bound drops none of them, whatever the soft allowance holds
      # (300).
      full = %{tokens: 1_200.0, at: now + 60_000}
      state = %{session_data: Map.merge(old_session(), %{decor_hard: full, decor_soft: fresh()})}

      state =
        send_all(state, for(_ <- 1..1_000, do: place_decor(@residence, 41, @outside)))

      assert length(delivered(state)) == 1
      assert state.session_data[:decor_stats] == nil
      assert state.session_data[:decor_hard].tokens < 205.0
      assert_old_family_state(state)

      # The sustained rate is 120 a second: an empty bucket a second old has exactly that
      # much to refill, so of 130 reports at one instant 120 are admitted and 10 are over
      # the bound (the soft allowance is untouched: they are repeats).
      aged = %{tokens: 0.0, at: now - 1_000}
      state = %{state | session_data: Map.put(state.session_data, :decor_hard, aged)}

      state =
        Enum.reduce(1..130, state, fn _, state ->
          send_report(state, place_decor(@residence, 41, @outside))
        end)

      assert %{total: dropped} = state.session_data[:decor_stats]
      assert dropped in 5..12
      assert state.session_data[:decor_hard].tokens < 1.0
      refute state.session_data[:packet_flood]
      assert_old_family_state(state)
    end

    test "a sustained flood of repeats still disconnects" do
      # The real hard burst (1200) beside the soft one (300): a repeat is raw input and costs
      # a hard token. Its own flood window, so the test never waits for one: five drops in
      # the same window disconnect, as five over-limit family messages do.
      previous = Application.get_env(:bezgelor_protocol, :trust_checks)

      Application.put_env(:bezgelor_protocol, :trust_checks,
        rate_limit: [mode: :reject, flood_drops: 5, flood_window_ms: 60_000]
      )

      on_exit(fn -> restore(previous) end)

      now = System.monotonic_time(:millisecond)
      state = spent_after_first(now)

      # The hard bucket, empty and re-stamped ahead of the wall clock before each report by
      # `send_all/2`: every report now is over the bound, repeats included, and no time
      # passes in the window.
      state = %{state | session_data: Map.put(state.session_data, :decor_hard, spent(now))}

      log =
        capture_log(fn ->
          state = send_all(state, for(_ <- 1..5, do: place_decor(@residence, 41, @outside)))

          assert state.session_data[:packet_flood]
          assert_received {:disconnect, :packet_flood}
          assert [%{decor_id: 41}] = delivered(state)
          assert %{total: 5, window: 5} = state.session_data[:decor_stats]

          # Everything after the disconnect is dropped, whatever it is.
          assert {:drop, _} = RateLimit.admit(state, :client_housing_place_decor, now)
        end)

      assert log =~ "5 decor reports dropped within 60000 ms; disconnecting (packet flood)"
      assert state.session_data[:rate_limit][:other] == @other_bucket
      assert state.session_data[:rate_limit_stats][:other] == @other_stats
    end
  end

  describe "the paths this change leaves alone" do
    test "an already disconnected session drops a decor report without delivering it" do
      state = %{session_data: Map.put(old_session(), :packet_flood, true)}

      assert {:ok, state} =
               RateLimit.dispatch(
                 state,
                 :client_housing_place_decor,
                 place_decor(@residence, 41, @outside),
                 Forwarded
               )

      assert delivered(state) == []
      assert state.session_data[:decor_hard] == nil
      assert state.session_data[:decor_stats] == nil
    end

    test "a malformed report takes the families' path, counted in its family" do
      # Truncated: the reader refuses it and the report is counted in :other, as before.
      state = %{session_data: Map.put(old_session(), :rate_limit, %{other: spent(now())})}
      before = RateLimit.totals(state.session_data)

      state = send_report(state, <<1, 2, 3>>)

      assert delivered(state) == []
      assert RateLimit.totals(state.session_data) == %{other: before.other + 1}
      assert state.session_data[:decor_stats] == nil
      assert state.session_data[:decor_hard] == nil
    end

    test ":log keeps every decor report and counts it in its family" do
      previous = Application.get_env(:bezgelor_protocol, :trust_checks)

      Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :log])
      on_exit(fn -> restore(previous) end)

      # No :other token at all: in :log the report still reaches the handler, and is counted.
      state = %{session_data: Map.put(old_session(), :rate_limit, %{other: spent(now())})}
      before = RateLimit.totals(state.session_data)

      log =
        capture_log(fn ->
          state = send_report(state, place_decor(@residence, 41, @outside))
          state = send_report(state, place_decor(@residence, 41, @outside))

          assert [%{decor_id: 41}, %{decor_id: 41}] = delivered(state)
          # Both are over the family's limit, logged and counted, and both still delivered.
          assert RateLimit.totals(state.session_data) == %{other: before.other + 2}
          assert state.session_data[:decor_hard] == nil
        end)

      assert log =~ "other over its limit"
    end

    test "a wrapper is not counted" do
      state = %{session_data: old_session()}

      {:ok, state} =
        RateLimit.dispatch(
          state,
          :client_encrypted,
          place_decor(@residence, 41, @outside),
          Forwarded
        )

      assert [%{decor_id: 41}] = delivered(state)
      assert state.session_data[:rate_limit] == old_session().rate_limit
      assert state.session_data[:decor_hard] == nil
      assert state.session_data[:decor_last] == nil
    end
  end

  # The outside door with one axis moved by a step. These are the float32 values the reader
  # hands the comparison, not the decimal we typed.
  defp x(step), do: at(:x, step)

  # The outside door moved along x and up (y is the vertical axis in the world).
  defp up(dx, dy) do
    {x0, y0, z0} = @outside
    {f32(x0 + dx), f32(y0 + dy), z0}
  end

  defp at(axis, step) do
    {x0, y0, z0} = @outside

    case axis do
      :x -> {f32(x0 + step), y0, z0}
      :y -> {x0, f32(y0 + step), z0}
      :z -> {x0, y0, f32(z0 + step)}
    end
  end

  defp f32(value) do
    <<bits::little-unsigned-32>> = <<value::little-float-32>>
    <<decoded::little-float-32>> = <<bits::little-32>>
    decoded
  end

  defp place_decor_at(rid, id, op, position),
    do: place_decor_op(rid, id, @door_info, op, position)

  defp f(w, v), do: PacketWriter.write_float32_bits(w, v)
  defp bits(w, v, n), do: PacketWriter.write_bits(w, v, n)

  defp place_decor(rid, decor_id, position), do: place_decor_op(rid, decor_id, 633, 0, position)

  defp place_decor_info(rid, decor_id, info, op, position),
    do: place_decor_op(rid, decor_id, info, op, position)

  defp place_decor_op(rid, decor_id, info, op, {x, y, z}) do
    PacketWriter.new()
    |> bits(1, 14)
    |> bits(rid, 64)
    |> bits(decor_id, 64)
    |> bits(info, 32)
    |> bits(op, 3)
    |> f(x)
    |> f(y)
    |> f(z)
    |> f(-3.5403354559093714e-5)
    |> f(0.7071065902709961)
    |> f(3.5382287023821846e-5)
    |> f(0.70710688829422)
    |> PacketWriter.to_binary()
  end
end
