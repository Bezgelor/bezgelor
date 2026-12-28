defmodule BezgelorProtocol.CommodityInfoRateLimitTest do
  @moduledoc """
  ClientRequestCommodityInfo has its own allowance in `:reject`: the exchange sends
  one request per listed item, a buy list of at most 50 and a sell list of about 400,
  and the whole list again after every sale, so full sell lists in a row, twenty buy
  lists in a row and a sale a second must all reach the handler, while the `other`
  family keeps its whole allowance. Over the soft bound requests are dropped; an
  endless flood ends at the hard bound exactly once.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorProtocol.{PacketWriter, RateLimit}

  @opcode :client_request_commodity_info

  defmodule Recorder do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(_payload, state) do
      session = state.session_data
      {:ok, %{state | session_data: Map.update(session, :seen, 1, &(&1 + 1))}}
    end
  end

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    on_exit(fn -> restore(previous) end)
    Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :reject])
    :ok
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_protocol, :trust_checks)
  defp restore(previous), do: Application.put_env(:bezgelor_protocol, :trust_checks, previous)

  defp state do
    %{session_data: %{client_addr: "test", character_name: "Tester", seen: 0}}
  end

  # An item id the marketplace knows is a commodity; only its wire bits are read here.
  defp payload(item \\ 15_891),
    do: PacketWriter.new() |> PacketWriter.write_bits(item, 18) |> PacketWriter.to_binary()

  defp send_commodity_info(state, count) do
    Enum.reduce(1..count, state, fn _, state ->
      {:ok, state} = RateLimit.dispatch(state, @opcode, payload(), Recorder)
      state
    end)
  end

  defp attach_rate_limited do
    parent = self()
    id = "commodity-info-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(id, [:bezgelor, :trust, :rate_limited], fn _event, _measure, meta, _ ->
      send(parent, {:rate_limited, meta})
    end, nil)

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # As send_commodity_info, on buckets that get nothing back meanwhile, however slow the machine is.
  defp send_at_once(state, count) do
    Enum.reduce(1..count, state, fn _, state ->
      {:ok, state} = RateLimit.dispatch(stamp(state, now() + 60_000), @opcode, payload(), Recorder)
      state
    end)
  end

  defp stamp(state, at) do
    session =
      Enum.reduce([:commodity_soft, :commodity_hard], state.session_data, fn key, session ->
        if session[key], do: put_in(session[key].at, at), else: session
      end)

    session = if session[:rate_limit][:other], do: put_in(session[:rate_limit][:other].at, at), else: session
    %{state | session_data: session}
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp spent, do: %{tokens: 0.0, at: now() + 60_000}

  test "400 requests twice in a row all reach the handler and the connection stays" do
    state = send_commodity_info(state(), 400) |> send_commodity_info(400)
    assert state.session_data.seen == 800
    refute state.session_data[:packet_flood]
    refute_received {:disconnect, :packet_flood}
  end

  test "a sale a second from a list of 400 items loses no request" do
    # The client draws the list, and after every sale again, with one more request for the item sold.
    state =
      Enum.reduce(1..30, send_at_once(state(), 400), fn _sale, state ->
        # (a second passes)
        state = stamp(state, now() - 1_000)
        {:ok, state} = RateLimit.dispatch(state, @opcode, payload(), Recorder)
        send_at_once(state, 400)
      end)

    assert state.session_data.seen == 400 + 30 * 401
    refute state.session_data[:packet_flood]
    refute_received {:disconnect, :packet_flood}
  end

  test "twenty buy lists of 50 items in a row are all handed on" do
    state =
      Enum.reduce(1..20, state(), fn list, state ->
        state = send_commodity_info(state, 50)
        assert state.session_data.seen == list * 50
        refute state.session_data[:packet_flood]
        state
      end)

    assert state.session_data.seen == 1_000
    refute_received {:disconnect, :packet_flood}
  end

  test "after 400 requests the other family still has its whole allowance" do
    state = send_commodity_info(state(), 400)
    assert state.session_data.seen == 400

    # Its own burst is 100: every one of them passes.
    {state, counts} =
      Enum.reduce(1..100, {state, %{}}, fn _, {state, counts} ->
        {verdict, state} = RateLimit.admit(state, :client_statistics_watchdog)
        {state, Map.update(counts, verdict, 1, &(&1 + 1))}
      end)

    assert counts == %{ok: 100}
    assert RateLimit.totals(state.session_data) == %{}
    refute state.session_data[:packet_flood]
  end

  test "over the soft allowance is dropped, with one log line, no disconnect and no family counts" do
    attach_rate_limited()
    state = %{state() | session_data: Map.put(state().session_data, :commodity_soft, spent())}

    log =
      capture_log(fn ->
        send(self(), {:after, send_at_once(state, 3)})
      end)

    assert_received {:after, state}
    assert [_, _] = String.split(log, "commodity info requests over their allowance")

    assert state.session_data.seen == 0
    assert RateLimit.totals(state.session_data) == %{}
    refute state.session_data[:packet_flood]
    refute_received {:disconnect, :packet_flood}
    refute_received {:rate_limited, _}
    assert state.session_data[:rate_limit][:other] == nil
  end

  test "an endless flood ends the connection exactly once" do
    attach_rate_limited()
    state = send_at_once(state(), 4_300)

    assert state.session_data[:packet_flood]
    assert state.session_data.seen == 2_000
    assert RateLimit.totals(state.session_data) == %{}

    # Exactly one disconnect was sent, however many requests followed it.
    assert [%{family: :commodity_info, opcode: @opcode, dropped: true} | _] = drain_telemetry()
    assert drain_disconnects() == 1

    # A further request on the ended connection changes nothing and sends no second one.
    {:ok, state} = RateLimit.dispatch(state, @opcode, payload(), Recorder)
    assert drain_disconnects() == 0
    assert state.session_data.seen == 2_000
  end

  defp drain_disconnects(n \\ 0) do
    receive do
      {:disconnect, :packet_flood} -> drain_disconnects(n + 1)
    after
      0 -> n
    end
  end

  defp drain_telemetry(acc \\ []) do
    receive do
      {:rate_limited, meta} -> drain_telemetry([meta | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test ":log keeps every request and counts it in its family" do
    Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: :log])

    log =
      capture_log(fn ->
        state = send_at_once(state(), 150)
        assert state.session_data.seen == 150
        # The other family's burst is 100, the rest is logged only.
        assert %{other: over} = RateLimit.totals(state.session_data)
        assert over == 50
        refute state.session_data[:packet_flood]
        refute_received {:disconnect, :packet_flood}
      end)

    assert log =~ "other over its limit (30/s, burst 100) at :client_request_commodity_info"
    assert log =~ "allowed (log mode)"
  end

  test "the other exchange requests stay in their families" do
    for opcode <- [
          :client_request_owned_commodity_orders,
          :client_commodity_sell_order_submit,
          :client_commodity_order_cancel,
          :client_request_owned_item_auctions,
          :client_auction_sell_order_submit,
          :client_auction_buy_order_submit,
          :client_auction_cancel,
          :client_auctions_by_filter_request
        ] do
      assert RateLimit.family(opcode) == :other
    end

    # And a burst of an exchange request still spends the other family's bucket.
    state = %{state() | session_data: Map.put(state().session_data, :rate_limit, %{other: spent()})}
    assert {:drop, _} = RateLimit.admit(state, :client_request_owned_commodity_orders, now())
  end
end
