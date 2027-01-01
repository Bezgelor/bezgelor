defmodule BezgelorWorld.BugReport.Retest do
  @moduledoc """
  The retest queue: "reported, fixed, confirmed" (docs/design/bug-reports.md, "The retest
  queue"). When a bug a player filed is fixed and the fix is in the running server, the player
  is asked to check it: *Works now* closes it with thanks, *Still broken* reopens it with their
  words.

  Nothing here is stored state of its own. A report's place in the queue is derived from the
  report (`status`, `fixed_at`, `fix_commit`, `player_verdict`, `verdict_at`), which the sync
  job mirrors from the bead, and from the running server (`BezgelorWorld.BugReport.Deploy`):

  | `state/2` | when |
  |---|---|
  | `:check` | status `fixed`, the fix is deployed, no verdict since the fix |
  | `:awaiting_deploy` | status `fixed`, the fix is not in this server yet |
  | `:works` | the player said it works, after the fix |
  | `:reopened` | the player said it is still broken, after the fix (until the bead is fixed again) |
  | `nil` | anything else, and a report its player withdrew |

  A verdict counts only for the fix it answered (`verdict_at` after `fixed_at`): a bead reopened
  by a player and fixed again asks the player again.

  Testers (accounts that may run `/c quest setup`: quests.modify, or tester.tools through the
  Tester role) also see the beads marked `retest` (`BezgelorDb.Schema.TrackerIssue`) with the quest
  setup that gets them there.

  `opts` everywhere: `:deploy` (options for `Deploy.deployed?/2`), `:now`.
  """

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.{Chat, Deploy}

  @type state :: :check | :awaiting_deploy | :works | :reopened | nil

  @doc "Where a report stands in the retest queue (see the module doc)."
  @spec state(BugReport.t() | map(), keyword()) :: state()
  def state(report, opts \\ [])
  def state(%{status: "withdrawn"}, _opts), do: nil

  def state(report, opts) do
    current = verdict_current?(report)

    cond do
      current and report.player_verdict == "works" -> :works
      current and report.player_verdict == "still_broken" -> :reopened
      report.status != "fixed" -> nil
      Deploy.deployed?(report, Keyword.get(opts, :deploy, [])) -> :check
      true -> :awaiting_deploy
    end
  end

  defp verdict_current?(%{player_verdict: v, verdict_at: %DateTime{} = at} = report)
       when is_binary(v) do
    case Map.get(report, :fixed_at) do
      %DateTime{} = fixed -> DateTime.compare(at, fixed) != :lt
      _ -> true
    end
  end

  defp verdict_current?(_), do: false

  @doc "The words for a report's status, the retest state first when it has one."
  @spec status_text(BugReport.t() | map(), keyword()) :: String.t()
  def status_text(report, opts \\ []) do
    case state(report, opts) do
      :check -> "fixed, please check it"
      :awaiting_deploy -> "fixed, coming with the next server update"
      :works -> "fixed, you confirmed it works"
      :reopened -> "reopened with your words"
      nil -> Chat.status_text(report.status)
    end
  end

  @doc "The account's reports waiting for its check (`:check`), newest first."
  @spec to_check(integer() | nil, keyword()) :: [BugReport.t()]
  def to_check(account_id, opts \\ [])

  def to_check(account_id, opts) when is_integer(account_id) do
    account_id
    |> BugReports.fixed_for_account()
    |> Enum.filter(&(state(&1, opts) == :check))
  end

  def to_check(_, _opts), do: []

  @doc """
  The line a player is shown at login (and at once when a fix lands while they play) when
  reports wait for their check, or nil.
  """
  @spec notice_line(integer() | nil, keyword()) :: String.t() | nil
  def notice_line(account_id, opts \\ []) do
    case to_check(account_id, opts) do
      [] ->
        nil

      [one] ->
        "The problem you reported in #{about(one)} is fixed. Please check it: " <>
          "/c bug confirm #{one.id} if it works, /c bug reopen #{one.id} <what happens> if not."

      many ->
        "#{length(many)} problems you reported are fixed (#{Enum.map_join(many, ", ", &about/1)}). " <>
          "/c bug list shows them; please check if they work now."
    end
  end

  @doc "What a report was about, for a player: `'Reporting for Duty'`, or the area."
  @spec about(BugReport.t()) :: String.t()
  def about(report) do
    case Chat.target(report) do
      nil -> Chat.summary(report)
      target -> "'#{target}'"
    end
  end

  # -- the player's check --------------------------------------------------------------------

  @doc """
  The player says the fix works: recorded on the report (the sync job adds a note to the bead
  and mails the thanks). `{:ok, report}` or `{:error, reason}`: `:not_found` (no such report
  of this account), `:not_fixed`, `:not_deployed`, `:already`.
  """
  @spec confirm(map(), integer(), keyword()) :: {:ok, BugReport.t()} | {:error, atom()}
  def confirm(session, report_id, opts \\ []) do
    with {:ok, report} <- own(session, report_id),
         :ok <- checkable(report, opts),
         {:ok, report} <- record(report, "works", nil, opts) do
      event(report, "works")
      {:ok, report}
    end
  end

  @doc """
  The player says it is still broken, with `note` (their words, 1 to
  #{BugReport.max_note()} characters): recorded on the report; the sync job reopens the bead
  with their words. Errors as `confirm/3`, and `:empty_note`, `:too_long`.
  """
  @spec reopen(map(), integer(), String.t(), keyword()) :: {:ok, BugReport.t()} | {:error, atom()}
  def reopen(session, report_id, note, opts \\ []) do
    note = note |> to_string() |> String.replace(~r/[\x00-\x1F\x7F]/u, " ") |> String.trim()

    with :ok <- note_ok(note),
         {:ok, report} <- own(session, report_id),
         :ok <- checkable(report, opts),
         {:ok, report} <- record(report, "still_broken", note, opts) do
      event(report, "still_broken")
      {:ok, report}
    end
  end

  defp note_ok(""), do: {:error, :empty_note}

  defp note_ok(note),
    do: if(String.length(note) > BugReport.max_note(), do: {:error, :too_long}, else: :ok)

  # Only the account's own reports; another account's is "not found", so nothing about it leaks.
  defp own(session, report_id) do
    with id when is_integer(id) <- session[:account_id],
         %BugReport{account_id: ^id} = report <- BugReports.get(report_id) do
      {:ok, report}
    else
      _ -> {:error, :not_found}
    end
  end

  defp checkable(report, opts) do
    case state(report, opts) do
      :check -> :ok
      :awaiting_deploy -> {:error, :not_deployed}
      state when state in [:works, :reopened] -> {:error, :already}
      nil -> {:error, :not_fixed}
    end
  end

  defp record(report, verdict, note, opts) do
    case BugReports.record_verdict(
           report,
           verdict,
           note,
           Keyword.get(opts, :now, DateTime.utc_now())
         ) do
      {:ok, report} -> {:ok, report}
      {:error, _} -> {:error, :invalid}
    end
  end

  defp event(report, verdict) do
    Bezgelor.Events.emit(:bug_verdict, %{
      bug_report_id: report.id,
      account_id: report.account_id,
      character_id: report.character_id,
      verdict: verdict
    })
  end

  @doc "The plain words for a refused check."
  @spec refusal(atom()) :: String.t()
  def refusal(:not_found), do: "You have no report with that number."

  def refusal(:not_fixed),
    do: "That report is not marked as fixed yet, so there is nothing to check."

  def refusal(:not_deployed),
    do: "The fix for that report comes with the next server update. Please check it after that."

  def refusal(:already), do: "You already told us about that fix. Thank you!"
  def refusal(:empty_note), do: "Please add a few words about what still happens."
  def refusal(:too_long), do: "Please keep it under #{BugReport.max_note()} letters."
  def refusal(_), do: "Sorry, that could not be saved. Please try again in a moment."

  # -- the queue -----------------------------------------------------------------------------

  @doc """
  The retest queue for a session: the account's own fixed reports (`kind: "report"`, with their
  state) and, for testers (`tester?`), the beads marked `retest` (`kind: "bead"`). Each entry
  has `quest_id` and `setup` (the typed quest setup that gets a tester there, or nil).
  """
  @spec queue(map(), boolean(), keyword()) :: [map()]
  def queue(session, tester?, opts \\ []) do
    own =
      for r <- BugReports.fixed_for_account(session[:account_id] || -1),
          state = state(r, opts),
          state in [:check, :awaiting_deploy] do
        Map.merge(Chat.facts(r), %{
          kind: "report",
          report_id: r.id,
          bead_id: nil,
          quest_id: r.quest_id,
          about: about(r),
          state: Atom.to_string(state),
          status_text: status_text(r, opts),
          note: r.reply_note,
          setup: tester? && setup(r.quest_id)
        })
      end

    beads =
      if tester? do
        for t <- BugReports.retest_issues() do
          quest_id = List.first(t.quest_ids)

          %{
            kind: "bead",
            report_id: nil,
            bead_id: t.bead_id,
            quest_id: quest_id,
            about: bead_about(t, quest_id),
            state: if(t.bead_status == "closed", do: "check", else: "open"),
            status_text:
              if(t.bead_status == "closed",
                do: "fixed, please retest",
                else: "marked for a retest"
              ),
            note: t.retest_note,
            setup: setup(quest_id)
          }
        end
      else
        []
      end

    own ++ beads
  end

  defp bead_about(issue, nil), do: "Bead #{issue.bead_id}"

  defp bead_about(issue, quest_id) do
    title = BezgelorWorld.BugReport.Context.quest_title(quest_id)
    "Bead #{issue.bead_id}: " <> if(title, do: "'#{title}'", else: "quest #{quest_id}")
  end

  # The setup a tester runs to retest a quest: reset it, give it, go to its giver.
  defp setup(nil), do: nil
  defp setup(quest_id), do: "/c quest setup #{quest_id} reset level add go"
end
