defmodule BezgelorProtocol.ConnectionSendTimeoutTest do
  @moduledoc """
  A client that stops reading (frozen, stopped on a crash dialog, or on purpose) fills its socket,
  and the connection's next send waits for room. While it waits the connection process handles no
  disconnect, no idle check and no shutdown signal, and what the zone sends it meanwhile collects
  in its mailbox. A send that has waited
  `ConnectionLimits` `send_timeout_ms` fails and closes the socket, and the connection ends
  through its normal path.
  """
  use ExUnit.Case
  @moduletag :no_client_data
  @moduletag :capture_log

  alias BezgelorProtocol.{Connection, TcpListener}

  # Far more than the socket buffers of both ends hold.
  @packet :binary.copy(<<0>>, 64 * 1024)
  @packets 1_024

  for connection_type <- [:world, :auth] do
    describe "#{connection_type} connection" do
      setup do
        name = :"test_send_timeout_#{unquote(connection_type)}"

        # The listener reads the timeout when it starts.
        saved = Application.get_env(:bezgelor_protocol, :connection_limits)
        Application.put_env(:bezgelor_protocol, :connection_limits, game: [send_timeout_ms: 500])

        on_exit(fn ->
          if saved,
            do: Application.put_env(:bezgelor_protocol, :connection_limits, saved),
            else: Application.delete_env(:bezgelor_protocol, :connection_limits)
        end)

        {:ok, _} =
          TcpListener.start_link(
            port: 0,
            handler: Connection,
            name: name,
            handler_opts: [connection_type: unquote(connection_type)]
          )

        on_exit(fn -> TcpListener.stop(name) end)

        {:ok, socket} =
          :gen_tcp.connect(~c"localhost", TcpListener.get_port(name), [
            :binary,
            active: false,
            recbuf: 4_096
          ])

        # The ServerHello comes first. After it this client reads nothing more.
        {:ok, _hello} = :gen_tcp.recv(socket, 0, 5_000)
        [pid] = wait_for_connection(name)
        %{socket: socket, pid: pid}
      end

      test "a send that waits longer than the send timeout ends the connection",
           %{socket: socket, pid: pid} do
        ref = Process.monitor(pid)

        for _ <- 1..@packets, do: send(pid, {:send_packet, :server_chat, @packet})

        # Well inside the 15 s a connection has to authenticate, which would end it too if the
        # process were not held in its send.
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 5_000

        # The server closed its end: once what was already sent is read, the client sees it.
        assert drain(socket) == :closed
      end

      test "a client that keeps reading is sent everything", %{socket: socket, pid: pid} do
        ref = Process.monitor(pid)

        for _ <- 1..64, do: send(pid, {:send_packet, :server_chat, @packet})

        assert read_at_least(socket, 64 * byte_size(@packet)) == :ok
        refute_received {:DOWN, ^ref, :process, ^pid, _}
      end
    end
  end

  describe "a listener given no send timeout" do
    setup do
      # Nothing configured: the listener reads the default.
      saved = Application.get_env(:bezgelor_protocol, :connection_limits)
      Application.delete_env(:bezgelor_protocol, :connection_limits)

      on_exit(fn ->
        if saved, do: Application.put_env(:bezgelor_protocol, :connection_limits, saved)
      end)

      name = :test_send_timeout_default

      {:ok, _} =
        TcpListener.start_link(
          port: 0,
          handler: Connection,
          name: name,
          handler_opts: [connection_type: :auth]
        )

      on_exit(fn -> TcpListener.stop(name) end)

      {:ok, socket} =
        :gen_tcp.connect(~c"localhost", TcpListener.get_port(name), [:binary, active: false])

      {:ok, _hello} = :gen_tcp.recv(socket, 0, 5_000)
      [pid] = wait_for_connection(name)
      %{pid: pid}
    end

    # 30 s is the limit the listeners had before they set one: Ranch's own, for a listener that
    # gives none (ranch_tcp:listen/1). Setting the value here was not meant to change it.
    test "lets a send wait 30 s, then closes the socket", %{pid: pid} do
      %{socket: server_socket} = :sys.get_state(pid)

      assert :inet.getopts(server_socket, [:send_timeout, :send_timeout_close]) ==
               {:ok, [send_timeout: 30_000, send_timeout_close: true]}
    end
  end

  defp wait_for_connection(name, tries \\ 50) do
    case :ranch.procs(name, :connections) do
      [] when tries > 0 ->
        Process.sleep(10)
        wait_for_connection(name, tries - 1)

      pids ->
        pids
    end
  end

  defp drain(socket) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, _data} -> drain(socket)
      {:error, :closed} -> :closed
      {:error, other} -> other
    end
  end

  defp read_at_least(_socket, bytes) when bytes <= 0, do: :ok

  defp read_at_least(socket, bytes) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} -> read_at_least(socket, bytes - byte_size(data))
      {:error, reason} -> reason
    end
  end
end
