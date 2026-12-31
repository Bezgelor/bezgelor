defmodule BezgelorAuth.Sts.ConnectionLimitsTest do
  @moduledoc """
  Limits on one login (STS) connection, before any login: the connection process has a heap
  ceiling, so a fault that grows it without end kills that connection and not the node, and a
  request whose header section or body is over its limit, or whose length is not a number,
  closes the connection. The listener allows a set number of connections in all and from one
  address, and a connection that sends nothing (the client pings every 30 s) is closed.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorAuth.Test.StsClient
  alias BezgelorProtocol.ConnectionLimits

  setup do
    saved = Application.get_env(:bezgelor_protocol, :connection_limits)

    on_exit(fn ->
      if saved,
        do: Application.put_env(:bezgelor_protocol, :connection_limits, saved),
        else: Application.delete_env(:bezgelor_protocol, :connection_limits)
    end)

    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)

    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, packet: :raw])
    [pid] = wait_for_connection(ref)
    %{socket: socket, pid: pid, port: port, ref: ref}
  end

  describe "connections" do
    test "the login listener allows the configured number of connections" do
      opts = BezgelorAuth.Application.transport_opts("127.0.0.1", 0)
      assert opts.max_connections == ConnectionLimits.get(:sts, :max_connections)
    end

    test "one over the limit from an address is closed", %{port: port, ref: ref} do
      # The setup's connection is the first from 127.0.0.1. Ranch lists it before its process has
      # counted it, and on a busy machine the second could be counted first: wait for the count.
      wait_for_count(ref, 1)
      set_limits(max_per_ip: 1)

      {:ok, second} =
        :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, packet: :raw])

      assert {:error, :closed} = :gen_tcp.recv(second, 0, 2_000)
    end

    test "a connection that sends nothing is closed after the idle timeout", %{port: port} do
      set_limits(idle_timeout_ms: 300)

      {:ok, socket} =
        :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, packet: :raw])

      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end

    test "a connection that pings is kept, and closed once it stops", %{port: port} do
      set_limits(idle_timeout_ms: 300)
      client = StsClient.connect(port)

      # /Sts/Ping every 100 ms for 900 ms (the client pings every 30 s), each answered.
      client =
        Enum.reduce(1..9, client, fn _, client ->
          {client, 200, _} = StsClient.request(client, "/Sts/Ping", "")
          Process.sleep(100)
          client
        end)

      assert {:error, :closed} = :gen_tcp.recv(client.socket, 0, 2_000)
    end
  end

  test "the connection process has a heap ceiling that kills it", %{pid: pid} do
    # The login connection sends nothing first, so wait for its setup instead of a greeting.
    assert {:max_heap_size, %{size: size, kill: true}} = heap_ceiling(pid)

    assert size ==
             div(ConnectionLimits.get(:sts, :max_heap_bytes), :erlang.system_info(:wordsize))
  end

  describe "request size" do
    test "a header section over the limit with no end closes the connection", %{socket: socket} do
      junk = :binary.copy("x", ConnectionLimits.get(:sts, :max_header_bytes) + 1)
      :ok = :gen_tcp.send(socket, "POST /Sts/Connect STS/1.0\r\n" <> junk)
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end

    test "a body length over the limit closes the connection on the header", %{socket: socket} do
      too_long = ConnectionLimits.get(:sts, :max_body_bytes) + 1
      :ok = :gen_tcp.send(socket, "POST /Auth/LoginStart STS/1.0\r\nl:#{too_long}\r\ns:1\r\n\r\n")
      assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
    end

    test "a body length that is not a number closes the connection without a crash",
         %{socket: socket} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          :ok = :gen_tcp.send(socket, "POST /Auth/LoginStart STS/1.0\r\nl:abc\r\ns:1\r\n\r\n")
          assert {:error, :closed} = :gen_tcp.recv(socket, 0, 2_000)
          Process.sleep(100)
        end)

      refute log =~ "ArgumentError"
      refute log =~ "exit with reason"
    end
  end

  defp set_limits(sts), do: Application.put_env(:bezgelor_protocol, :connection_limits, sts: sts)

  defp heap_ceiling(pid, tries \\ 100) do
    case Process.info(pid, :max_heap_size) do
      {:max_heap_size, %{size: 0}} when tries > 0 ->
        Process.sleep(10)
        heap_ceiling(pid, tries - 1)

      info ->
        info
    end
  end

  defp wait_for_count(ref, count, tries \\ 200) do
    case ConnectionLimits.count(ref, {127, 0, 0, 1}) do
      ^count ->
        :ok

      _other when tries > 0 ->
        Process.sleep(10)
        wait_for_count(ref, count, tries - 1)

      other ->
        flunk("#{other} connections counted from 127.0.0.1, not #{count}")
    end
  end

  defp wait_for_connection(ref, tries \\ 50) do
    case :ranch.procs(ref, :connections) do
      [] when tries > 0 ->
        Process.sleep(10)
        wait_for_connection(ref, tries - 1)

      pids ->
        pids
    end
  end
end
