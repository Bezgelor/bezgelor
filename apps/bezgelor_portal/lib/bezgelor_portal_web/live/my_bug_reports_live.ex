defmodule BezgelorPortalWeb.MyBugReportsLive do
  @moduledoc """
  All of the signed-in account's own bug reports, newest first, a page of
  `BezgelorDb.BugReports.per_page_max/0` at a time, each with the whole text the player wrote.
  The dashboard shows the ten newest and links here.

  An open report has a Delete button: the first press asks, the second withdraws it
  (`BezgelorWorld.BugReport.Withdrawal`, the same as `/c bug withdraw <n>` in the game). It stays on
  this page, gray, with the date and an undo.

  Only the session's account is ever read or changed: no parameter names an account, a report number in an
  event is looked up among the account's own, and staff roles get nothing more here (staff read every report
  at `/admin/bug-reports`).
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorPortalWeb.DashboardLive
  alias BezgelorWorld.BugReport.Withdrawal

  def mount(_params, _session, socket) do
    total = BugReports.count_for_account(socket.assigns.current_account.id)
    {:ok, assign(socket, page_title: "My bug reports", total: total, asking: nil)}
  end

  def handle_params(params, _uri, socket) do
    per_page = BugReports.per_page_max()
    pages = max(div(socket.assigns.total + per_page - 1, per_page), 1)
    page = params |> Map.get("page") |> page_number() |> min(pages)

    {:noreply, socket |> assign(page: page, pages: pages, asking: nil) |> load()}
  end

  defp load(socket) do
    %{current_account: account, page: page} = socket.assigns

    assign(socket,
      reports: BugReports.page_for_account(account.id, page, BugReports.per_page_max())
    )
  end

  # Delete asks first (`asking` is the report's number), then withdraws.
  def handle_event("ask", %{"id" => id}, socket),
    do: {:noreply, assign(socket, asking: report_id(id))}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, asking: nil)}

  def handle_event("withdraw", %{"id" => id}, socket) do
    socket =
      case Withdrawal.withdraw(socket.assigns.current_account.id, report_id(id)) do
        :ok -> put_flash(socket, :info, "Report #{id} is withdrawn.")
        {:error, reason} -> put_flash(socket, :error, Withdrawal.refusal(reason))
      end

    {:noreply, socket |> assign(asking: nil) |> load()}
  end

  def handle_event("restore", %{"id" => id}, socket) do
    socket =
      case Withdrawal.restore(socket.assigns.current_account.id, report_id(id)) do
        {:ok, report} -> put_flash(socket, :info, Withdrawal.restored_line(report))
        {:error, reason} -> put_flash(socket, :error, Withdrawal.refusal(reason))
      end

    {:noreply, load(socket)}
  end

  # The number a button carries; anything else is no report's.
  defp report_id(text) when is_binary(text) do
    case Integer.parse(text) do
      {id, ""} -> id
      _ -> 0
    end
  end

  defp report_id(_), do: 0

  # Anything that is not a whole number from 1 up reads as the first page.
  defp page_number(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} when n >= 1 -> n
      _ -> 1
    end
  end

  defp page_number(_), do: 1

  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <.link navigate={~p"/dashboard"} class="link link-hover text-sm">&larr; Dashboard</.link>

      <section class="mt-2" id="my-bug-reports">
        <h1 class="text-2xl font-bold mb-1">My bug reports</h1>
        <p class="text-base-content/70 text-sm mb-3">
          Every problem you reported in the game with
          <SiteComponents.game_command>/c bug</SiteComponents.game_command>
          or the Report a Bug window, newest first, with all you wrote and what became of it.
          You have sent
          <span id="my-reports-total">{@total}</span> {if @total == 1, do: "report", else: "reports"}.
        </p>
        <p :if={@reports == []} class="text-base-content/50">
          You have not sent any reports. In the game, type
          <SiteComponents.game_command>/c bug</SiteComponents.game_command>
          in the chat window to start (<a href="/help/reporting-bugs" class="link">how it works</a>).
        </p>
        <div :if={@reports != []} class="overflow-x-auto">
          <table class="table table-sm bg-base-100">
            <thead>
              <tr>
                <th>#</th>
                <th>Sent</th>
                <th>About</th>
                <th>What you wrote</th>
                <th>Where it stands</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={r <- @reports}
                id={"my-report-#{r.id}"}
                class={["align-top", r.status == "withdrawn" && "text-base-content/50"]}
              >
                <td>{r.id}</td>
                <td class="whitespace-nowrap">{Calendar.strftime(r.inserted_at, "%Y-%m-%d")}</td>
                <td>{DashboardLive.about(r)}</td>
                <td class="max-w-md">
                  <p class="report-text whitespace-pre-wrap break-words">{r.description}</p>
                </td>
                <td>
                  {status(r)}
                  <span :if={r.reply_note} class="block text-xs text-base-content/70">
                    {r.reply_note}
                  </span>
                  <.actions report={r} asking={@asking == r.id} />
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div :if={@pages > 1} class="flex justify-center items-center gap-2 mt-4">
          <.link :if={@page > 1} patch={page_path(@page - 1)} class="btn btn-sm">Newer</.link>
          <span id="my-reports-page" class="btn btn-sm btn-ghost">Page {@page} of {@pages}</span>
          <.link :if={@page < @pages} patch={page_path(@page + 1)} class="btn btn-sm">Older</.link>
        </div>
      </section>
    </div>
    """
  end

  attr(:report, :any, required: true)
  attr(:asking, :boolean, required: true)

  defp actions(%{report: %{status: "withdrawn"}} = assigns) do
    ~H"""
    <button
      phx-click="restore"
      phx-value-id={@report.id}
      class="btn btn-xs btn-outline text-base-content mt-2 block"
    >
      Undo
    </button>
    """
  end

  defp actions(assigns) do
    ~H"""
    <div :if={@asking and Withdrawal.withdrawable?(@report)} class="mt-2 max-w-xs">
      <p class="text-xs mb-1">
        This removes it from your list in the game. The team keeps a copy.
      </p>
      <button phx-click="withdraw" phx-value-id={@report.id} class="btn btn-xs btn-error">
        Yes, delete
      </button>
      <button phx-click="keep" class="btn btn-xs btn-ghost">Keep it</button>
    </div>
    <button
      :if={not @asking and Withdrawal.withdrawable?(@report)}
      phx-click="ask"
      phx-value-id={@report.id}
      class="btn btn-xs btn-outline mt-2 block"
    >
      Delete
    </button>
    """
  end

  defp page_path(1), do: ~p"/dashboard/bug-reports"
  defp page_path(page), do: ~p"/dashboard/bug-reports?#{%{page: page}}"

  defp status(%{status: "fixed", fixed_at: %DateTime{} = at}),
    do: "fixed on #{Calendar.strftime(at, "%Y-%m-%d")}"

  defp status(%{status: "withdrawn", withdrawn_at: %DateTime{} = at}),
    do: "withdrawn by you on #{Calendar.strftime(at, "%Y-%m-%d")}"

  defp status(r), do: BugReport.status_text(r.status)
end
