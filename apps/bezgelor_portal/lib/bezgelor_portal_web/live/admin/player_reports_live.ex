defmodule BezgelorPortalWeb.Admin.PlayerReportsLive do
  @moduledoc """
  The staff queue of the client's Report Player window (docs/design/player-reports.md): who reported
  whom, why, where from, and the chat line or mail it is about. Needs `reports.view`; deciding a
  report needs `reports.handle`.

  A report holds what a player wrote, so **opening one is audited** (`reports.view_report`) and so is
  every decision (`reports.handle`). The audit entry names the report and the decision, never the
  text, a name or the note. The list shows no text.

  The text comes from the reporter's client, which could send anything. So the page puts the server's
  own record beside it, for staff who may read that record anyway: the chat log for `chat.view_logs`,
  the mail log for `mail.view_log`. The page mutes and bans nobody: it links to the pages that do.
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Accounts, Authorization, ChatModeration, PlayerReports}
  alias BezgelorDb.Schema.PlayerReport
  alias BezgelorPortal.GameData

  @per_page 50
  @statuses PlayerReport.statuses()
  @reasons PlayerReport.reasons()

  # How far back the chat log is shown, and how long after the line: the log is written in batches.
  @chat_minutes 10
  @chat_after_s 60

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Player reports",
       statuses: @statuses,
       reasons: @reasons,
       per_page: @per_page,
       chat_minutes: @chat_minutes,
       params: %{},
       status: "open",
       reports: [],
       counts: %{},
       report: nil,
       history: nil,
       handler: nil,
       chat: nil,
       mail: nil
     ), layout: {BezgelorPortalWeb.Layouts, :admin}}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    with {int, ""} <- Integer.parse(id),
         %PlayerReport{} = report <- PlayerReports.get(int) do
      socket = show_report(socket, report)

      Authorization.log_action(
        socket.assigns.current_account,
        "reports.view_report",
        "player_report",
        report.id,
        %{
          status: report.status,
          chat_log: socket.assigns.chat != nil,
          mail_log: socket.assigns.mail not in [nil, :none]
        }
      )

      {:noreply, socket}
    else
      _ ->
        {:noreply,
         socket
         |> assign(report: nil)
         |> put_flash(:error, "No such report")
         |> push_patch(to: ~p"/admin/player-reports")}
    end
  end

  def handle_params(params, _uri, socket) do
    {:noreply, load(socket, Map.take(params, ~w(status reason before)))}
  end

  @impl true
  def handle_event("filter", form, socket) do
    params = form |> Map.take(~w(status reason)) |> Map.reject(fn {_k, v} -> v == "" end)
    {:noreply, push_patch(socket, to: ~p"/admin/player-reports?#{params}")}
  end

  # The key is checked before this runs (BezgelorPortalWeb.AdminEvents).
  def handle_event("handle", %{"status" => status} = form, socket) when status in @statuses do
    admin = socket.assigns.current_account
    note = form |> Map.get("note", "") |> to_string() |> String.trim()

    case decide(socket.assigns.report, status, admin.id, if(note != "", do: note)) do
      {:ok, report} ->
        Authorization.log_action(admin, "reports.handle", "player_report", report.id, %{
          status: status
        })

        {:noreply,
         socket |> show_report(report) |> put_flash(:info, "Saved: #{status_label(status)}")}

      {:error, :changed} ->
        {:noreply,
         socket
         |> show_report(PlayerReports.get(socket.assigns.report.id))
         |> put_flash(:error, "Somebody else decided this report first. Nothing was saved.")}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "Could not save the decision (is the note too long?)")}
    end
  end

  def handle_event("handle", _form, socket), do: {:noreply, socket}

  defp decide(%PlayerReport{} = report, status, account_id, note),
    do: PlayerReports.handle(report, status, account_id, note)

  defp decide(nil, _status, _account_id, _note), do: {:error, :no_report}

  defp load(socket, params) do
    status =
      if params["status"] in ["all" | @statuses], do: params["status"], else: "open"

    reports =
      PlayerReports.list(
        limit: @per_page,
        status: if(status != "all", do: status),
        reason: params["reason"],
        before: before(params["before"])
      )

    assign(socket,
      page_title: "Player reports",
      params: params,
      status: status,
      report: nil,
      reports: reports,
      counts: PlayerReports.status_counts()
    )
  end

  defp before(text) do
    case Integer.parse(text || "") do
      {id, ""} -> id
      _ -> nil
    end
  end

  defp show_report(socket, %PlayerReport{} = report) do
    keys =
      socket.assigns.current_account
      |> Authorization.get_account_permissions()
      |> Enum.map(& &1.key)

    assign(socket,
      page_title: "Player report #{report.id}",
      report: report,
      history: PlayerReports.history(report),
      handler: report.handled_by && Accounts.get_by_id(report.handled_by),
      can_handle: "reports.handle" in keys,
      chat: if("chat.view_logs" in keys, do: chat(report)),
      mail: if("mail.view_log" in keys, do: mail(report))
    )
  end

  # What the reported player wrote around the report; nil when nobody is known by the name.
  defp chat(%PlayerReport{target_character_id: nil}), do: nil

  defp chat(%PlayerReport{} = report) do
    ChatModeration.lines_before(
      report.target_character_id,
      report.reporter_character_id,
      DateTime.add(report.happened_at || report.inserted_at, @chat_after_s, :second),
      @chat_minutes
    )
  end

  defp mail(%PlayerReport{source: "mail"} = report),
    do: PlayerReports.mail_record(report) || :none

  defp mail(%PlayerReport{}), do: nil

  @impl true
  def render(%{report: %PlayerReport{}} = assigns) do
    ~H"""
    <div class="space-y-4">
      <.link patch={~p"/admin/player-reports"} class="link link-hover text-sm">&larr; All reports</.link>
      <div class="flex items-center gap-3">
        <h1 class="text-2xl font-bold">Player report {@report.id}</h1>
        <span class={["badge", status_class(@report.status)]} id="report-status">{status_label(@report.status)}</span>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <div class="card bg-base-100 shadow">
          <div class="card-body text-sm" id="report-target">
            <h2 class="card-title">Reported player</h2>
            <p class="text-lg">
              <.player name={@report.target_name} character_id={@report.target_character_id} />
            </p>
            <p :if={is_nil(@report.target_account_id)} class="text-warning">
              No character with this name or number existed when the report was sent.
            </p>
            <p :if={@report.target_account_id}>
              Other reports about this account: {@history.target.total}, from {@history.target.reporters} account(s); {@history.target.open} open.
            </p>
            <p :if={@report.target_account_id} class="flex gap-3">
              <.link navigate={~p"/admin/users/#{@report.target_account_id}"} class="link">Account</.link>
              <.link
                :if={@report.target_name}
                navigate={~p"/admin/chat?#{%{tab: "mutes", name: @report.target_name}}"}
                class="link"
              >
                Mute
              </.link>
            </p>
          </div>
        </div>

        <div class="card bg-base-100 shadow">
          <div class="card-body text-sm" id="report-from">
            <h2 class="card-title">Report</h2>
            <p>
              {reason_label(@report.reason)}, from {source_label(@report.source)}, {time(@report.inserted_at)}
            </p>
            <p :if={@report.reports > 1}>
              Sent {@report.reports} times, last {time(@report.last_reported_at)}
            </p>
            <p>
              By <.player name={@report.reporter_name} character_id={@report.reporter_character_id} />
            </p>
            <p>
              Other reports by this account: {@history.reporter.total}; action taken on {@history.reporter.acted}, no action on {@history.reporter.dismissed}.
            </p>
            <p :if={@report.world_id}>Sent from {place(@report)}</p>
          </div>
        </div>
      </div>

      <div :if={@report.text} class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">What was reported</h2>
          <p class="whitespace-pre-wrap break-words" id="report-text">{@report.text}</p>
          <p class="text-sm text-base-content/70">
            <span :if={@report.happened_at}>Shown to the reporter at {time(@report.happened_at)}.</span>
            This text was sent by the reporter's game client. Compare it with the server's own record before acting on it.
          </p>
        </div>
      </div>

      <div :if={@mail} class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="mail-record">
          <h2 class="card-title">The mail in the mail log</h2>
          <p :if={@mail == :none} class="text-warning">
            The mail log has no such mail from the reported player to the reporter.
          </p>
          <div :if={@mail != :none}>
            <p>{time(@mail.at)}: {@mail.sender_name} to {@mail.recipient_name}</p>
            <p class="font-semibold">{@mail.subject}</p>
            <p class="whitespace-pre-wrap break-words">{@mail.message}</p>
          </div>
        </div>
      </div>

      <div :if={@chat} class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="chat-record">
          <h2 class="card-title">The reported player in the chat log</h2>
          <p class="text-base-content/70">
            Channel lines and whispers to the reporter, from {@chat_minutes} minutes before. Whispers to others are left out.
          </p>
          <p :if={@chat == []} class="text-base-content/50">No lines. Older lines are deleted from the log.</p>
          <p :if={@report.source == "chat" and @chat != [] and not logged?(@chat, @report)} class="text-warning" id="line-not-logged">
            None of these lines is the reported one. A line with an item or quest link reads differently in the log.
          </p>
          <ul>
            <li :for={l <- @chat} class={["break-words", l.text == @report.text && "font-bold"]}>
              <span class="font-mono">{Calendar.strftime(l.inserted_at, "%H:%M:%S")}</span>
              <span :if={l.recipient_name}>to {l.recipient_name}:</span>
              <span :if={l.channel_name}>[{l.channel_name}]</span> {l.text}
            </li>
          </ul>
        </div>
      </div>

      <div class="card bg-base-100 shadow">
        <div class="card-body text-sm" id="decision">
          <h2 class="card-title">Decision</h2>
          <p :if={@report.handled_at}>
            {status_label(@report.status)}, {time(@report.handled_at)}<span :if={@handler}>, {@handler.email}</span>
          </p>
          <p :if={@report.note && !@can_handle} class="whitespace-pre-wrap">{@report.note}</p>
          <p :if={is_nil(@report.handled_at) && !@can_handle} class="text-base-content/50">None yet.</p>
          <form :if={@can_handle} method="post" phx-submit="handle" id="handle-form" class="flex flex-col gap-2">
            <select name="status" class="select select-bordered select-sm w-48" aria-label="Decision">
              <option :for={s <- @statuses} value={s} selected={@report.status == s}>{status_label(s)}</option>
            </select>
            <textarea
              name="note"
              class="textarea textarea-bordered"
              rows="3"
              maxlength="2000"
              placeholder="What was checked, and what was done"
            >{@report.note}</textarea>
            <button class="btn btn-sm btn-primary w-32">Save</button>
          </form>
        </div>
      </div>
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class="space-y-4">
      <div>
        <h1 class="text-2xl font-bold">Player reports</h1>
        <p class="text-base-content/70">
          What players sent with the game's Report Player window. Open a report to see what it is about; opening one is written to the audit log.
        </p>
      </div>

      <div class="flex gap-2 flex-wrap text-sm" id="status-counts">
        <span :for={s <- @statuses} class={["badge", status_class(s)]}>{status_label(s)}: {Map.get(@counts, s, 0)}</span>
      </div>

      <form method="post" phx-change="filter" class="flex gap-2" id="filter-form">
        <select name="status" class="select select-bordered select-sm" aria-label="Status">
          <option :for={s <- @statuses} value={s} selected={@status == s}>{status_label(s)}</option>
          <option value="all" selected={@status == "all"}>Any status</option>
        </select>
        <select name="reason" class="select select-bordered select-sm" aria-label="Reason">
          <option value="">Any reason</option>
          <option :for={r <- @reasons} value={r} selected={@params["reason"] == r}>{reason_label(r)}</option>
        </select>
      </form>

      <div class="overflow-x-auto">
        <table class="table table-sm" id="player-reports">
          <thead>
            <tr><th>#</th><th>Last sent</th><th>Status</th><th>Reported</th><th>Reason</th><th>From</th><th>Times</th><th>Reporter</th></tr>
          </thead>
          <tbody>
            <tr :for={r <- @reports} id={"report-#{r.id}"}>
              <td><.link patch={~p"/admin/player-reports/#{r.id}"} class="link link-primary">{r.id}</.link></td>
              <td class="whitespace-nowrap">{Calendar.strftime(r.last_reported_at, "%m-%d %H:%M")}</td>
              <td><span class={["badge badge-sm", status_class(r.status)]}>{status_label(r.status)}</span></td>
              <td>{name(r.target_name, r.target_character_id)}</td>
              <td>{reason_label(r.reason)}</td>
              <td>{source_label(r.source)}</td>
              <td>{r.reports}</td>
              <td>{name(r.reporter_name, r.reporter_character_id)}</td>
            </tr>
          </tbody>
        </table>
        <p :if={@reports == []} class="text-base-content/50 py-4">No reports match.</p>
      </div>
      <.link
        :if={length(@reports) == @per_page}
        patch={~p"/admin/player-reports?#{Map.put(@params, "before", List.last(@reports).id)}"}
        class="link text-sm"
        id="older"
      >
        Older reports
      </.link>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :character_id, :integer, required: true

  defp player(assigns) do
    ~H"""
    <.link :if={@character_id} navigate={~p"/admin/characters/#{@character_id}"} class="link">{name(@name, @character_id)}</.link><span :if={is_nil(@character_id)}>{name(@name, nil)}</span>
    """
  end

  defp name(nil, nil), do: "unknown"
  defp name(nil, character_id), do: "character #{character_id}"
  defp name(name, _character_id), do: name

  defp logged?(lines, report), do: Enum.any?(lines, &(&1.text == report.text))

  defp time(%DateTime{} = time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M UTC")

  defp place(report),
    do:
      "#{GameData.zone_name(report.zone_id)}, #{GameData.world_name(report.world_id, report.zone_id)}"

  defp status_label("open"), do: "Open"
  defp status_label("acted"), do: "Action taken"
  defp status_label("dismissed"), do: "No action"

  defp status_class("open"), do: "badge-warning"
  defp status_class("acted"), do: "badge-success"
  defp status_class(_), do: "badge-neutral"

  defp reason_label("spam"), do: "Spam"
  defp reason_label("bot"), do: "Botting"
  defp reason_label("cheat"), do: "Cheating"
  defp reason_label("afk"), do: "AFK in PvP"
  defp reason_label(_), do: "Unknown"

  defp source_label("default"), do: "a typed name"
  defp source_label("mail"), do: "a mail"
  defp source_label("friend_request"), do: "a friend request"
  defp source_label("party_request"), do: "a group invite"
  defp source_label("in_world"), do: "the player in the world"
  defp source_label("chat"), do: "a chat line"
  defp source_label("guild_request"), do: "a guild or circle invite"
  defp source_label("pvp_match"), do: "a PvP match"
  defp source_label("trade_request"), do: "a trade request"
  defp source_label("account_friend_request"), do: "an account friend request"
  defp source_label("neighbor_request"), do: "a neighbor request"
  defp source_label(_), do: "an unknown place"
end
