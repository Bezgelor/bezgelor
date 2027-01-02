defmodule BezgelorWorld.RestartNotice do
  @moduledoc """
  A planned restart, told to everybody online (#1638): an operator says in how many minutes the server restarts
  (`/admin/server`, Broadcast), and every player reads it then and again at 60, 30, 15, 10, 5, 2 and 1 minutes
  and at the restart, or that it is called off. It only tells: the restart itself is the operator's.

  The client has no message of its own for a restart: no opcode, no text and no countdown window. What it has is the
  realm broadcast (`ServerRealmBroadcast`), here at tier Medium: large text over the player for five seconds
  (FloatText.lua `OnRealmBroadcastTierMedium`), which needs no click in a fight, and a line in the chat log. Its
  character select shows the same message for ten seconds (Character.lua `OnRealmBroadcast`), so the players
  there are told too.

  A player who logs in while the time runs is told with the login notices (`BezgelorWorld.Notices`). The countdown is
  in memory: a restart of the server process ends it, or 15 minutes past the time, and until then it can be called
  off. The group finder's queues get their own notice when the server stops
  (`BezgelorWorld.Matching.Manager.announce_restart/0`).
  """
  use GenServer

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerRealmBroadcast
  alias BezgelorWorld.WorldManager

  require Logger

  # So long after the time is up, in minutes, the announcement stands and can still be called off: the players have
  # read "restarts now", and the restart may be late.
  @stands_after 15
  # Minutes left at which the players are told again (docs/design/designed-values.md, "Restart notice").
  @moments [60, 30, 15, 10, 5, 2, 1, 0]
  @max_minutes 240
  @minute_ms 60_000

  @doc "Options: `name`, and `minute_ms`, how long a minute is (a test's is shorter)."
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "The longest time a restart can be announced ahead, in minutes."
  def max_minutes, do: @max_minutes

  @doc """
  Tell everybody that the server restarts in `minutes`, and again as the time runs down. A second call replaces the
  first. Returns how many connections were told.
  """
  @spec announce(GenServer.server(), pos_integer()) ::
          {:ok, non_neg_integer()} | {:error, :minutes | :unavailable}
  def announce(server \\ __MODULE__, minutes)

  def announce(server, minutes) when is_integer(minutes) and minutes in 1..@max_minutes,
    do: call(server, {:announce, minutes}, {:error, :unavailable})

  def announce(_server, _minutes), do: {:error, :minutes}

  @doc "Call the restart off and tell everybody. Returns how many connections were told."
  @spec cancel(GenServer.server()) ::
          {:ok, non_neg_integer()} | {:error, :not_announced | :unavailable}
  def cancel(server \\ __MODULE__), do: call(server, :cancel, {:error, :unavailable})

  @doc """
  The minutes left, rounded up, or nil when no restart is announced. 0 when the time is up: the announcement stands
  for a while longer, so that it can be called off.
  """
  @spec minutes_left(GenServer.server()) :: non_neg_integer() | nil
  def minutes_left(server \\ __MODULE__), do: call(server, :minutes_left, nil)

  @doc "Tell one connection, a player who just logged in, when a restart is announced."
  @spec tell(GenServer.server(), pid()) :: :ok
  def tell(server \\ __MODULE__, connection) do
    with minutes when is_integer(minutes) <- minutes_left(server),
         do: send_to([connection], text(minutes))

    :ok
  end

  @doc "What the players read with `minutes` left."
  @spec text(non_neg_integer()) :: String.t()
  def text(0), do: "The server restarts now."
  def text(1), do: "The server restarts in 1 minute. Please find a safe place and log out."
  def text(minutes), do: "The server restarts in #{minutes} minutes."

  @called_off "The server restart is called off."

  # A page or a login goes on when the process is not there or is busy.
  defp call(server, message, otherwise) do
    GenServer.call(server, message)
  catch
    :exit, _ -> otherwise
  end

  # ---------------------------------------------------------------------------
  # Server
  # ---------------------------------------------------------------------------

  @impl true
  def init(opts),
    do:
      {:ok,
       %{minute_ms: Keyword.get(opts, :minute_ms, @minute_ms), ends_at: nil, ref: nil, timers: []}}

  @impl true
  def handle_call({:announce, minutes}, _from, state) do
    state = stop(state)
    ref = make_ref()
    ends_at = System.monotonic_time(:millisecond) + minutes * state.minute_ms

    timers =
      for left <- @moments ++ [-@stands_after],
          left < minutes,
          do: Process.send_after(self(), {:moment, ref, left}, (minutes - left) * state.minute_ms)

    {:reply, {:ok, tell_all(text(minutes))},
     %{state | ends_at: ends_at, ref: ref, timers: timers}}
  end

  def handle_call(:cancel, _from, %{ref: nil} = state),
    do: {:reply, {:error, :not_announced}, state}

  def handle_call(:cancel, _from, state), do: {:reply, {:ok, tell_all(@called_off)}, stop(state)}

  def handle_call(:minutes_left, _from, %{ref: nil} = state), do: {:reply, nil, state}

  def handle_call(:minutes_left, _from, state) do
    left = max(state.ends_at - System.monotonic_time(:millisecond), 0)
    {:reply, div(left + state.minute_ms - 1, state.minute_ms), state}
  end

  @impl true
  def handle_info({:moment, ref, left}, %{ref: ref} = state) when left < 0,
    do: {:noreply, stop(state)}

  def handle_info({:moment, ref, left}, %{ref: ref} = state) do
    tell_all(text(left))
    {:noreply, state}
  end

  # A moment of a countdown that was called off or replaced.
  def handle_info({:moment, _ref, _left}, state), do: {:noreply, state}

  defp stop(state) do
    Enum.each(state.timers, &Process.cancel_timer/1)
    %{state | ends_at: nil, ref: nil, timers: []}
  end

  # The players in the world, and the signed-in connections at character select.
  defp tell_all(text) do
    in_world =
      for {_account_id, session} <- WorldManager.list_sessions(), do: session.connection_pid

    signed_in =
      Registry.select(BezgelorWorld.AccountConnections, [{{:_, :"$1", :_}, [], [:"$1"]}])

    count = send_to(Enum.uniq(in_world ++ signed_in), text)
    Logger.info("[RestartNotice] told #{count} connections: #{text}")
    count
  end

  # Encoded once; each connection only encrypts and frames it.
  defp send_to(connections, text) do
    {:ok, writer} =
      ServerRealmBroadcast.write(ServerRealmBroadcast.new(:medium, text), PacketWriter.new())

    payload = PacketWriter.to_binary(writer)
    Enum.each(connections, &Connection.send_packet(&1, ServerRealmBroadcast.opcode(), payload))
    length(connections)
  end
end
