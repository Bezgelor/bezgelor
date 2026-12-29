defmodule Bezgelor.Events.Maintenance do
  @moduledoc """
  Runs the stream's housekeeping at start and every `maintenance_ms` (1 h):
  partitions ahead (`Bezgelor.Events.Partitions`), then the retention jobs
  (`Bezgelor.Events.Retention`). The website's expired sign-in codes
  (`BezgelorDb.Oidc`) go at the same time. A failing job is logged and retried at the
  next run; it never stops the buffer.

  Off with `config :bezgelor_events, maintenance: false` (tests run the jobs
  directly).
  """

  use GenServer

  alias Bezgelor.Events.{Partitions, Retention}

  require Logger

  @default_ms 3_600_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Run every job now; returns a summary map."
  @spec run() :: map()
  def run do
    %{
      partitions: job(:partitions, fn -> Partitions.ensure_all(months_ahead()) end),
      debug_purged: job(:debug, fn -> Retention.purge_debug() end),
      ips_scrubbed: job(:ips, fn -> Retention.scrub_ips() end),
      toggles_expired: job(:toggles, fn -> Retention.purge_debug_targets() end),
      sign_in_codes_deleted: job(:sign_in_codes, fn -> BezgelorDb.Oidc.delete_expired_codes() end)
    }
  end

  defp months_ahead, do: Application.get_env(:bezgelor_events, :partition_months_ahead, 2)

  defp job(name, fun) do
    fun.()
  rescue
    error ->
      Logger.error("[Events] maintenance job #{name} failed: #{Exception.message(error)}")
      {:error, Exception.message(error)}
  catch
    :exit, reason ->
      Logger.error("[Events] maintenance job #{name} exited: #{inspect(reason)}")
      {:error, reason}
  end

  @impl true
  def init(opts) do
    Logger.metadata(service: :events)
    interval = Keyword.get(opts, :interval_ms) || Application.get_env(:bezgelor_events, :maintenance_ms, @default_ms)
    {:ok, %{interval: interval}, {:continue, :run}}
  end

  @impl true
  def handle_continue(:run, state) do
    summary = run()
    Logger.info("[Events] maintenance: #{inspect(summary)}")
    Process.send_after(self(), :run, state.interval)
    {:noreply, state}
  end

  @impl true
  def handle_info(:run, state) do
    summary = run()
    Logger.debug("[Events] maintenance: #{inspect(summary)}")
    Process.send_after(self(), :run, state.interval)
    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}
end
