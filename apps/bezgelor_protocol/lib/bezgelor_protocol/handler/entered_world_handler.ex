defmodule BezgelorProtocol.Handler.EnteredWorldHandler do
  @moduledoc """
  ClientEnteredWorld: starts the zone the player goes to, waits until it has loaded, and then
  enters the player (`BezgelorProtocol.Handler.WorldEntryHandler`).

  A zone answers nothing until it has loaded, and a large world takes several seconds. Just after a
  server start the listener is open before the zones have loaded, and the first player into a world
  started on demand arrives before it has too. The entry gives the zone 10 s to answer
  (`BezgelorWorld.Zone.Instance.enter/7`), and the connection ended when loading took longer.

  A zone that answers within a second (every loaded one) is entered at once. Otherwise the
  connection waits without blocking, the player on the loading screen: it answers pings, sees the
  client close and can be kicked, and holds the client's messages (`hold/3`) until the zone reports.
  Then the connection enters the zone that answered and handles the held messages after it,
  in order (`resume/2`). The same happens when an instance's zone is stopped during the wait (a reset,
  a live event that closes): the player is sent back to where they came from, or enters it anew when
  the server still has the instance. When the zone crashes, takes longer than a minute, or is an
  open world's that ends, the connection is closed. Nothing of the entry has happened by then. A logout that comes due ends the
  wait (`cancel/1`).

  The message carries the WorldZone the client is in. When its map is up the client takes that zone as the
  one it last reported, without a ClientZoneChange (0x1403e83c1: 0x00F2 goes out with the value it has just
  set), so in a world the server has no zone map for this is the only word on where the player arrived:
  `BezgelorProtocol.WorldZone.arrived/2` enters it.
  """

  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.ConnectionLimits
  alias BezgelorProtocol.Handler.WorldEntryHandler
  alias BezgelorProtocol.WorldZone

  require Logger

  # docs/design/designed-values.md, "Instanced maps (F4) and world entry (F7)".
  @prompt_ms 1_000
  @load_timeout_ms 60_000
  # What a held message takes beside its payload, so that empty ones count too.
  @held_overhead_bytes 64

  @impl true
  def handle(payload, state) do
    state = WorldZone.client_entered(state, payload)

    case WorldEntryHandler.watch_zone_load(state) do
      {:ok, key, zone, ref} ->
        # A zone that ends meanwhile leaves its DOWN for the connection.
        receive do
          {:zone_loaded, ^ref} ->
            Process.demonitor(ref, [:flush])
            WorldEntryHandler.admit(state, {:ok, zone})
        after
          @prompt_ms ->
            wait = %{
              ref: ref,
              timer: :erlang.start_timer(@load_timeout_ms, self(), :entry_wait),
              zone_key: key,
              zone: zone,
              since_ms: System.monotonic_time(:millisecond),
              payload: payload,
              held: [],
              held_bytes: 0
            }

            {:ok, put_in(state.session_data[:entry_wait], wait)}
        end

      result ->
        WorldEntryHandler.admit(state, result)
    end
  end

  @doc """
  Keep a message the client sent during the wait. What is kept may take as much room as the
  connection's own buffer.
  """
  @spec hold(map(), non_neg_integer(), binary()) :: {:ok, map()} | {:error, :entry_wait_full}
  def hold(%{session_data: %{entry_wait: wait}} = state, opcode, payload) do
    bytes = wait.held_bytes + byte_size(payload) + @held_overhead_bytes

    if bytes > ConnectionLimits.get(:game, :max_buffer_bytes) do
      {:error, :entry_wait_full}
    else
      wait = %{wait | held: [{opcode, payload} | wait.held], held_bytes: bytes}
      {:ok, put_in(state.session_data[:entry_wait], wait)}
    end
  end

  @doc "Finish the original entry and return the messages to process after it."
  def resume(%{session_data: %{entry_wait: wait}} = state, outcome) do
    name = state.session_data.character.name
    state = cancel(state)

    result =
      case outcome do
        :loaded ->
          Logger.info(
            "'#{name}' waited #{waited_ms(wait)} ms for zone instance #{inspect(wait.zone_key)} to load"
          )

          WorldEntryHandler.admit(state, {:ok, wait.zone})

        :stopped ->
          Logger.warning(
            "Zone instance #{inspect(wait.zone_key)} stopped while '#{name}' waited for it to load " <>
              "(#{waited_ms(wait)} ms)"
          )

          # Only a managed stop before readiness can start a fresh watch.
          handle(wait.payload, state)
      end

    {result, Enum.reverse(wait.held)}
  end

  @doc "End the wait, if there is one, and forget the messages held for it."
  @spec cancel(map()) :: map()
  def cancel(%{session_data: %{entry_wait: wait}} = state) do
    Process.demonitor(wait.ref, [:flush])
    :erlang.cancel_timer(wait.timer)
    update_in(state.session_data, &Map.delete(&1, :entry_wait))
  end

  def cancel(state), do: state

  @doc "The zone did not load (it ended, or took too long): say so in the log."
  @spec log_failure(map(), term()) :: :ok
  def log_failure(%{session_data: %{entry_wait: wait} = session}, reason) do
    Logger.error(
      "Closing the connection of '#{session.character.name}': zone instance #{inspect(wait.zone_key)} " <>
        "did not load in #{waited_ms(wait)} ms: #{inspect(reason)}"
    )
  end

  defp waited_ms(wait), do: System.monotonic_time(:millisecond) - wait.since_ms
end
