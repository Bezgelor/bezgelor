defmodule BezgelorWorld.BugReport.Withdrawal do
  @moduledoc """
  A player withdraws a bug report of their own while it is open, and may undo it
  (docs/design/bug-reports.md, "Withdrawn by the player"). The same two actions stand behind
  `/c bug withdraw <n>` and `/c bug restore <n>`, the Field Kit's Delete button (`bug.withdraw`)
  and the website's My bug reports.

  Nothing is deleted: the report is marked (`BezgelorDb.BugReports.withdraw/3`), leaves the
  player's list in the game, and gets no mail and no retest. Staff still read it, its bead stays as
  it is, and it still counts for the hourly limit.
  """

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.Retest

  @doc """
  Withdraw report `id` of `account_id`. Withdrawing one twice is no error and changes nothing.
  `{:error, reason}`: `:not_found` (no such report of this account) or `:not_open`.
  """
  @spec withdraw(integer() | nil, integer()) :: :ok | {:error, :not_found | :not_open}
  def withdraw(account_id, id) do
    case BugReports.withdraw(account_id, id) do
      {:ok, report} -> changed(report, report.withdrawn_from, "withdrawn")
      {:error, :already} -> :ok
      {:error, _} = error -> error
    end
  end

  @doc "Undo `withdraw/2`. `{:error, reason}`: `:not_found` or `:not_withdrawn`."
  @spec restore(integer() | nil, integer()) ::
          {:ok, BugReport.t()} | {:error, :not_found | :not_withdrawn}
  def restore(account_id, id) do
    with {:ok, report} <- BugReports.restore(account_id, id) do
      changed(report, "withdrawn", report.status)
      {:ok, report}
    end
  end

  defp changed(report, from, to) do
    Bezgelor.Events.emit(:bug_status_changed, %{
      bug_report_id: report.id,
      character_id: report.character_id,
      account_id: report.account_id,
      from: from,
      to: to,
      bead_id: report.bead_id
    })

    :ok
  end

  @doc "May the player withdraw the report now?"
  @spec withdrawable?(BugReport.t() | map()) :: boolean()
  def withdrawable?(report), do: report.status in BugReport.open_statuses()

  @doc "What the player is told once report `id` is withdrawn; the command has a line of its own, so it is not broken."
  @spec withdrawn_lines(integer()) :: [String.t()]
  def withdrawn_lines(id),
    do: [
      "Report #{id} is removed from your list. The team keeps a copy.",
      "To bring it back: /c bug restore #{id}"
    ]

  @doc "What the player is told once the report is back."
  @spec restored_line(BugReport.t()) :: String.t()
  def restored_line(report),
    do: "Report #{report.id} is back in your list: #{Retest.status_text(report)}."

  @doc "The plain words for a refused withdrawal or undo."
  @spec refusal(atom()) :: String.t()
  def refusal(:not_open), do: "That report is already fixed or closed, so it stays as it is."
  def refusal(:not_withdrawn), do: "That report was not withdrawn."
  def refusal(reason), do: Retest.refusal(reason)
end
