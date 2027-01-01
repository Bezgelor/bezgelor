defmodule BezgelorMod.AccountAchievements do
  @moduledoc """
  Account-wide achievements: a completion on one character counts for every character of the account on the
  realm. AzerothCore's `mod-account-achievements`, as a module.

  It shares **completions only** (done is done), not criteria progress (design decision 3).

    * Event `achievement_completed`: the completion is recorded for the account, once, with the character that
      got there first.
    * Filter `progress_loaded` (a character's progression has just loaded): the account's recorded completions
      the character lacks come back as grants. Core stores them marked as account grants, so a realm-first check
      ignores them, and the client's first achievement list already has them.
    * On enable, the completions already on the realm are read once into the module's table (`Backfill`).

  Settings:

    * `exclude`: categories never shared, comma separated: `realm_first`, `class`, `path`, `pvp`.
    * `share_titles`: the shared achievement's title is granted too.
    * `backfill_on_enable`: read the existing completions of every account the first time the module is enabled.

  A character that is online when another completes something sees it at its next login.
  """

  use Bezgelor.Module,
    id: :account_achievements,
    name: "Account-wide achievements",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary:
      "An achievement completed on one character counts for every character of the account.",
    url: "https://dred.bezgelor.com/modules/account_achievements"

  alias Bezgelor.Hooks.{AchievementCompleted, ProgressLoaded}
  alias BezgelorMod.AccountAchievements.{Backfill, Classify, Completions}

  @impl true
  def hooks, do: [filter: [progress_loaded: 50], event: [:achievement_completed]]

  @impl true
  def settings do
    [
      exclude: [
        type: :string,
        default: "realm_first,class,path,pvp",
        doc: "Categories never shared, comma separated: realm_first, class, path, pvp"
      ],
      share_titles: [
        type: :boolean,
        default: true,
        doc: "Grant the shared achievement's title too"
      ],
      backfill_on_enable: [
        type: :boolean,
        default: true,
        doc:
          "Read the completions already on the realm, once, the first time the module is enabled"
      ]
    ]
  end

  @impl true
  def migrations_path,
    do: Application.app_dir(:bezgelor_mod_account_achievements, "priv/migrations")

  # The one process of the module: it fills the table from the existing completions when it is enabled.
  def child_spec(_opts), do: Backfill.child_spec([])

  @impl true
  def handle_event(:achievement_completed, %AchievementCompleted{account_id: nil}, state),
    do: {:ok, state}

  def handle_event(:achievement_completed, %AchievementCompleted{} = event, state) do
    %{exclude: exclude} = Bezgelor.Hooks.settings(:account_achievements)

    unless Classify.excluded?(event.achievement_id, exclude) do
      Completions.record(
        event.account_id,
        event.achievement_id,
        event.character_id,
        event.at || DateTime.utc_now()
      )
    end

    {:ok, state}
  end

  @impl true
  def filter(:progress_loaded, %ProgressLoaded{account_id: nil} = payload, _ctx), do: payload

  def filter(:progress_loaded, %ProgressLoaded{account_id: account_id} = payload, %{
        settings: settings
      }) do
    have = MapSet.new(payload.completed_ids)

    grants =
      for completion <- Completions.for_account(account_id),
          not MapSet.member?(have, completion.achievement_id),
          not Classify.excluded?(completion.achievement_id, settings.exclude) do
        %{
          achievement_id: completion.achievement_id,
          completed_at: completion.completed_at,
          title?: settings.share_titles
        }
      end

    %{payload | grants: payload.grants ++ grants}
  end
end
