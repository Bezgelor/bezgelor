defmodule BezgelorProtocol.TcpListener do
  @moduledoc """
  TCP listener wrapper around Ranch.

  ## Overview

  Manages a Ranch listener that accepts TCP connections and spawns
  connection handler processes.

  ## Example

      # Start a listener
      {:ok, _} = TcpListener.start_link(
        port: 6600,
        handler: MyConnectionHandler,
        name: :auth_listener
      )

      # Get the actual port (useful when port: 0)
      port = TcpListener.get_port(:auth_listener)

  ## In a supervision tree

  `child_spec/1` embeds the listener in the caller's tree (`:ranch.child_spec/5`),
  so stopping that tree stops the listener at once and shuts its connections
  down: each gets a shutdown exit signal and up to `connection_shutdown_ms/0`
  to finish (a world connection logs its player out,
  `BezgelorProtocol.Connection.terminate/2`). `start_link/1` starts the
  listener under Ranch's own supervisor instead (tests, `stop/1`).
  """

  require Logger

  # How long a connection may take to finish when its listener stops (Ranch's default).
  @connection_shutdown_ms 5_000

  @doc "How long each connection may take to finish when its listener stops (ms)."
  @spec connection_shutdown_ms() :: non_neg_integer()
  def connection_shutdown_ms, do: @connection_shutdown_ms

  @doc """
  Returns a child specification for supervision: the listener embedded in the
  supervisor that starts it (see the module doc).
  """
  @spec child_spec(keyword()) :: Supervisor.child_spec()
  def child_spec(opts) do
    name = Keyword.fetch!(opts, :name)
    {transport_opts, handler, handler_opts} = listener_args(opts)

    name
    |> :ranch.child_spec(:ranch_tcp, transport_opts, handler, handler_opts)
    |> Map.put(:id, {__MODULE__, name})
  end

  @doc """
  Start a TCP listener.

  ## Options

  - `:port` - Port to listen on (required, use 0 for random)
  - `:handler` - Connection handler module (required)
  - `:name` - Listener name atom (required)
  - `:host` - IP address to bind to (default: "0.0.0.0" for all interfaces)
  - `:num_acceptors` - Number of acceptor processes (default: 10)
  - `:max_connections` - Connections accepted at once (default:
    `BezgelorProtocol.ConnectionLimits`, `game: max_connections`)
  - `:send_timeout_ms` - How long one send may wait for room in the socket before it
    fails and the socket closes (default: `BezgelorProtocol.ConnectionLimits`,
    `game: send_timeout_ms`)
  - `:handler_opts` - Options passed to handler (default: [])

  ## Host Examples

      host: "0.0.0.0"      # All IPv4 interfaces (default)
      host: "127.0.0.1"    # Localhost only
      host: "192.168.1.10" # Specific IP address
      host: "::"           # All IPv6 interfaces
  """
  @spec start_link(keyword()) :: {:ok, pid()} | {:error, term()}
  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    {transport_opts, handler, handler_opts} = listener_args(opts)

    Logger.info(
      "Starting TCP listener #{name} on #{Keyword.get(opts, :host, "0.0.0.0")}:#{Keyword.fetch!(opts, :port)}"
    )

    :ranch.start_listener(name, :ranch_tcp, transport_opts, handler, handler_opts)
  end

  defp listener_args(opts) do
    port = Keyword.fetch!(opts, :port)
    handler = Keyword.fetch!(opts, :handler)
    host = Keyword.get(opts, :host, "0.0.0.0")

    # How long a client that stops reading may hold its connection process in a send: after the
    # send timeout the send fails and the socket closes (Connection ends on it). Ranch's own is
    # 30 s with the same close, and so is the default; set here, it can be configured.
    send_timeout =
      Keyword.get_lazy(opts, :send_timeout_ms, fn ->
        BezgelorProtocol.ConnectionLimits.get(:game, :send_timeout_ms)
      end)

    transport_opts = %{
      socket_opts:
        [port: port, send_timeout: send_timeout, send_timeout_close: true] ++ parse_host(host),
      num_acceptors: Keyword.get(opts, :num_acceptors, 10),
      max_connections:
        Keyword.get_lazy(opts, :max_connections, fn ->
          BezgelorProtocol.ConnectionLimits.get(:game, :max_connections)
        end),
      shutdown: @connection_shutdown_ms
    }

    {transport_opts, handler, Keyword.get(opts, :handler_opts, [])}
  end

  @doc "Get the port a listener is bound to."
  @spec get_port(atom()) :: non_neg_integer()
  def get_port(name) do
    :ranch.get_port(name)
  end

  @doc "Stop a listener."
  @spec stop(atom()) :: :ok
  def stop(name) do
    :ranch.stop_listener(name)
  end

  @doc "Get connection count for a listener."
  @spec connection_count(atom()) :: non_neg_integer()
  def connection_count(name) do
    :ranch.procs(name, :connections) |> length()
  end

  # Parse host string to :gen_tcp ip option
  defp parse_host(host) when is_binary(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip_tuple} -> [ip: ip_tuple]
      {:error, _} -> []
    end
  end

  defp parse_host(_), do: []
end
