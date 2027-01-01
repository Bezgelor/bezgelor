defmodule BezgelorMod.AccountAchievements.Backfill do
  @moduledoc """
  The first time the module is enabled, read every completion already on the realm into its table, in batches, in
  this process (never in a zone). It runs once: the module's `backfills` table says when it did. Completions of
  an excluded category and rows other modules gave are not read.
  """

  use GenServer, restart: :transient

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorMod.AccountAchievements.{Classify, Completions}

  require Logger

  @batch 1_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(_opts), do: {:ok, nil, {:continue, :run}}

  @impl true
  def handle_continue(:run, state) do
    run()
    {:stop, :normal, state}
  rescue
    error ->
      Logger.error(
        "account achievements: backfill failed, it runs again at the next enable: #{Exception.message(error)}"
      )

      {:stop, :normal, state}
  end

  @doc "Run the backfill now: `:ok` when it ran, `:skipped` when the setting is off or it has run before."
  @spec run(keyword()) :: :ok | :skipped
  def run(opts \\ []) do
    settings = Bezgelor.Hooks.settings(:account_achievements)

    if settings[:backfill_on_enable] and not done?() do
      read(0, Keyword.get(opts, :batch, @batch), settings.exclude)

      Repo.insert_all("backfills", [%{done_at: DateTime.utc_now() |> DateTime.truncate(:second)}],
        prefix: "mod_account_achievements"
      )

      :ok
    else
      :skipped
    end
  end

  defp done?, do: Repo.exists?(from(b in "backfills", prefix: "mod_account_achievements"))

  defp read(after_id, batch, exclude) do
    case BezgelorDb.Achievements.completions_after(after_id, batch) do
      [] ->
        :ok

      rows ->
        rows
        |> Enum.reject(&Classify.excluded?(&1.achievement_id, exclude))
        |> Enum.map(&{&1.account_id, &1.achievement_id, &1.character_id, &1.date_completed})
        |> Completions.record_all()

        read(List.last(rows).id, batch, exclude)
    end
  end
end
