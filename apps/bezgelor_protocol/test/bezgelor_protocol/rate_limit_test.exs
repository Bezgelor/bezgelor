defmodule BezgelorProtocol.RateLimitTest do
  @moduledoc """
  Per-connection rate limits (`BezgelorProtocol.RateLimit`): a session shaped like
  the real client's busiest traffic passes in every mode; a flood is logged in
  `:log` mode, and dropped and finally disconnected in `:reject` mode, also
  through a real connection.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorProtocol.{Connection, Framing, Opcode, RateLimit, TcpListener}

  setup do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    on_exit(fn -> restore(previous) end)
    :ok
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_protocol, :trust_checks)
  defp restore(previous), do: Application.put_env(:bezgelor_protocol, :trust_checks, previous)

  defp mode(mode, extra \\ []),
    do: Application.put_env(:bezgelor_protocol, :trust_checks, rate_limit: [mode: mode] ++ extra)

  defp state, do: %{session_data: %{client_addr: "test", character_name: "Tester"}}

  # Feed `[{ms, opcode}]` through admit/3: {state, verdict counts}.
  defp feed(state, schedule) do
    Enum.reduce(schedule, {state, %{}}, fn {at, opcode}, {state, counts} ->
      {verdict, state} = RateLimit.admit(state, opcode, at)
      {state, Map.update(counts, verdict, 1, &(&1 + 1))}
    end)
  end

  # The real client's busiest traffic (logs/dev.log, 2026-10-17 and 2026-10-22), all
  # at once: 29 movement messages in the first second, then 8 a second; 11 casts a
  # second (a held key); 11 interactions in one second; 16 other messages in one
  # second, then the statistics every few seconds; an emote.
  defp normal_session do
    movement =
      for(i <- 0..28, do: {div(i * 1000, 29), :client_entity_command}) ++
        for i <- 0..(8 * 120 - 1), do: {1000 + div(i * 1000, 8), :client_entity_command}

    casts =
      for i <- 0..(11 * 60 - 1), do: {5000 + div(i * 1000, 11), :client_cast_spell_continuous}

    interactions = for i <- 0..10, do: {20_000 + i * 90, :client_entity_select}

    other =
      for(i <- 0..15, do: {i * 60, :client_statistics_watchdog}) ++
        for(i <- 1..60, do: {i * 2000, :client_statistics_watchdog})

    chat = [{30_000, :client_emote}, {30_500, :client_chat}]

    Enum.sort_by(movement ++ casts ++ interactions ++ other ++ chat, &elem(&1, 0))
  end

  test "families" do
    assert RateLimit.family(:client_entity_command) == :movement
    assert RateLimit.family(:server0635) == :movement
    assert RateLimit.family(:client_cast_spell) == :cast
    assert RateLimit.family(:client_spell_stop_cast) == :cast
    assert RateLimit.family(:client_chat) == :chat
    assert RateLimit.family(:client_emote) == :chat
    assert RateLimit.family(:client_random_roll_request) == :chat
    assert RateLimit.family(:client_loot_item) == :interaction
    assert RateLimit.family(:client_entity_interact) == :interaction
    assert RateLimit.family(:client_statistics_watchdog) == :other
  end

  test "a normal session passes, in :log and :reject" do
    for m <- [:log, :reject] do
      mode(m)
      {state, counts} = feed(state(), normal_session())
      assert Map.keys(counts) == [:ok], "#{m}: #{inspect(counts)}"
      assert RateLimit.totals(state.session_data) == %{}
    end
  end

  test ":off counts nothing" do
    mode(:off)
    {state, counts} = feed(state(), for(_ <- 1..1000, do: {0, :client_entity_command}))
    assert counts == %{ok: 1000}
    refute Map.has_key?(state.session_data, :rate_limit)
  end

  test ":log: a flood is logged, not dropped" do
    mode(:log)

    log =
      capture_log(fn ->
        {state, counts} = feed(state(), for(i <- 1..500, do: {div(i, 10), :client_cast_spell}))
        assert counts == %{ok: 500}
        # The burst of 60 and the 50 ms of refill (30/s) pass.
        assert %{cast: over} = RateLimit.totals(state.session_data)
        assert over in (500 - 62)..(500 - 60)
      end)

    assert log =~ "[RateLimit] Tester (test): cast over its limit (30/s, burst 60)"
    assert log =~ "allowed (log mode)"
  end

  test ":reject: a flood is logged, dropped, then disconnected" do
    mode(:reject)

    log =
      capture_log(fn ->
        {state, counts} = feed(state(), for(i <- 1..400, do: {div(i, 10), :client_chat}))
        # 20 pass (the burst) and the odd refill; 200 dropped, then the disconnect;
        # everything after it is dropped.
        assert counts[:ok] in 20..30
        assert counts[:disconnect] == 1
        assert counts[:drop] == 400 - counts[:ok] - 1
        assert state.session_data[:packet_flood]
        assert {:drop, _} = RateLimit.admit(state, :client_entity_command, 100_000)
      end)

    assert log =~ "chat over its limit (5/s, burst 20) at :client_chat; dropped"
    assert log =~ "disconnecting (packet flood)"
  end

  describe "the line of the disconnect" do
    defp disconnect_line(schedule) do
      log = capture_log(fn -> assert {_, %{disconnect: 1}} = feed(state(), schedule) end)

      assert [line] =
               log |> String.split("\n") |> Enum.filter(&(&1 =~ "disconnecting (packet flood)"))

      line
    end

    test "names the two messages dropped most, with their counts" do
      mode(:reject, families: %{other: {30, 100}})

      # The burst of 100 is used up by a third message; at one instant nothing comes back.
      burst = for _ <- 1..100, do: {0, :client_statistics_watchdog}
      once = [{0, :client_statistics_watchdog}]
      few = for _ <- 1..49, do: {0, :client_item_move}
      many = for _ <- 1..150, do: {0, :client_item_split}

      line = disconnect_line(burst ++ once ++ few ++ many)

      assert line =~
               "200 other messages dropped within 10000 ms (:client_item_split 150, :client_item_move 49);"

      refute line =~ "watchdog"
    end

    test "names one when there was only one, and counts the last window alone" do
      mode(:reject, families: %{other: {30, 100}})

      # An earlier window with another message, too few to end the connection.
      earlier = for _ <- 1..250, do: {0, :client_item_move}
      later = for _ <- 1..300, do: {60_000, :client_item_split}

      assert disconnect_line(earlier ++ later) =~
               "dropped within 10000 ms (:client_item_split 200);"
    end
  end

  describe "through a connection" do
    setup do
      {:ok, _} =
        TcpListener.start_link(
          port: 0,
          handler: Connection,
          name: :rate_limit_listener,
          handler_opts: [connection_type: :auth]
        )

      on_exit(fn -> TcpListener.stop(:rate_limit_listener) end)
      %{port: TcpListener.get_port(:rate_limit_listener)}
    end

    defp flood(port, count) do
      {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
      {:ok, _hello} = :gen_tcp.recv(socket, 0, 5000)
      frame = Framing.frame_packet(Opcode.to_integer(:client_pregame_keep_alive), <<>>)
      :ok = :gen_tcp.send(socket, :binary.copy(frame, count))
      socket
    end

    # The server closing the socket: recv answers {:error, :closed}.
    defp closed?(socket, deadline \\ System.monotonic_time(:millisecond) + 5_000) do
      case :gen_tcp.recv(socket, 0, 200) do
        {:error, :closed} -> true
        _ -> System.monotonic_time(:millisecond) < deadline and closed?(socket, deadline)
      end
    end

    test ":reject disconnects a flood; :log keeps the connection", %{port: port} do
      mode(:reject)

      log =
        capture_log(fn ->
          socket = flood(port, 400)
          assert closed?(socket)
        end)

      assert log =~ "other over its limit (30/s, burst 100)"
      assert log =~ "Disconnecting client: packet flood"

      mode(:log)

      log =
        capture_log(fn ->
          socket = flood(port, 400)
          refute closed?(socket, System.monotonic_time(:millisecond) + 1_000)
          :gen_tcp.close(socket)
        end)

      assert log =~ "other over its limit"
      refute log =~ "packet flood"
    end
  end
end
