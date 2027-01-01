defmodule BezgelorWorld.BugReport.Chat do
  @moduledoc """
  The `/c bug` chat command: glue between the chat handler, the pure conversation
  (`BezgelorWorld.BugReport.Conversation`) and filing (`BezgelorWorld.BugReport.Reports`).

  Everyone can use it (it is not a GM command). The conversation lives in the connection's
  session data under `:bug_conversation`, so it is per player and ends with the connection.

      /c bug                 start (asks which part of the game)
      /c bug 2               answer with a number from the list shown
      /c bug <words>         answer with your own words
      /c bug yes             send the report once it is shown
      /c bug cancel          stop
      /c bug status          your recent reports and what became of them (also /c bug list)
      /c bug confirm <n>     a fixed report: it works now (closes it, with thanks)
      /c bug reopen <n> <words>  a fixed report: it still happens (reopens it with your words)
      /c bug withdraw <n>    take back an open report: it leaves your list, the team keeps a copy
      /c bug restore <n>     undo that
      /c bug retest          the retest queue: your fixed reports to check; for testers also
                             the beads marked for a retest, with the quest setup for each
      /c bug record on       keep the last two minutes of play for the next report
      /c bug record off      stop that; `/c bug record` alone says which it is
      /c bug help            how it works

  The recording is `BezgelorProtocol.SessionRecording`, in the connection's process, as is this command. A report
  carries what was recorded when it was begun: answering the questions can take longer than the recording goes back.

  The retest queue is `BezgelorWorld.BugReport.Retest`, taking a report back `BezgelorWorld.BugReport.Withdrawal`.

  `run/3` returns `{lines, session}`: the lines to show as system chat and the updated session.
  """

  alias BezgelorDb.BugReports
  alias BezgelorProtocol.SessionRecording

  alias BezgelorWorld.BugReport.{
    Categories,
    Challenges,
    Context,
    Conversation,
    Reports,
    Retest,
    Withdrawal
  }

  require Logger

  @key :bug_conversation
  @pending :bug_pending_report

  @help [
    "Found a problem? Type /c bug and I will ask a few short questions.",
    "Answer with /c bug 2 (a number from the list) or /c bug <your words>.",
    "/c bug cancel stops. /c bug list shows your earlier reports; /c bug confirm <n> or /c bug reopen <n> <words> answers a fix.",
    "/c bug withdraw <n> takes back a report you no longer need; /c bug restore <n> brings it back.",
    "/c bug record on keeps the last two minutes of your play, to send with your next report.",
    "The developers read what you send. You can also use the Report a Bug window in the Interface menu."
  ]

  @doc """
  Run `/c bug <text>` for the player with connection `session`. `opts` (tests): `:clock` (a
  millisecond clock), `:offers` (replaces the quests/challenges/abilities/target functions the conversation
  offers), `:report` (options for `Reports.file/3`), `:retest` (options for
  `BezgelorWorld.BugReport.Retest`), `:tester?` (whether the account may run quest setups; else
  the permission check decides).
  """
  @spec run(String.t(), map(), keyword()) :: {[String.t()], map()}
  def run(text, session, opts \\ []) do
    text = String.trim(text)

    case String.split(text, ~r/\s+/, parts: 3) |> Enum.map(&String.downcase/1) do
      [word] when word in ["help", "?"] ->
        {@help, session}

      [word] when word in ["status", "list", "mine"] ->
        {status_lines(session, opts), session}

      ["confirm" | rest] ->
        {confirm(rest, session, opts), session}

      ["reopen" | _] ->
        {reopen(text, session, opts), session}

      ["retest"] ->
        {retest_lines(session, tester?(session, opts), opts), session}

      ["record" | rest] when rest in [[], ["on"], ["off"]] ->
        {record(rest), session}

      [verb | rest] when verb in ["withdraw", "restore"] ->
        take_back(verb, rest, text, session, opts)

      _ ->
        converse(text, session, opts)
    end
  end

  # -- the recording ------------------------------------------------------------------------

  @record_content "fights, casts, quest steps, where you stand and which units you see. " <>
                    "No chat and no names of other players."

  defp record(["on"]) do
    unless SessionRecording.on?(), do: SessionRecording.start()

    [
      "Recording. The server keeps the last two minutes: #{@record_content}",
      "It is sent only with a report of yours. /c bug record off or logging out deletes it."
    ]
  end

  defp record(["off"]) do
    SessionRecording.stop()
    ["Not recording. What was kept is deleted."]
  end

  defp record([]) do
    if SessionRecording.on?(),
      do: ["Recording is on. /c bug record off stops it and deletes what was kept."],
      else: [
        "Recording is off. /c bug record on keeps the last two minutes for your next report: #{@record_content}"
      ]
  end

  # -- the player's check of a fix ----------------------------------------------------------

  defp confirm([n], session, opts) do
    case Integer.parse(n) do
      {id, ""} ->
        case Retest.confirm(session, id, Keyword.get(opts, :retest, [])) do
          {:ok, _} ->
            [
              "Thank you for checking! Report #{id} is closed; we will send you a short thank-you mail."
            ]

          {:error, reason} ->
            [Retest.refusal(reason)]
        end

      _ ->
        ["Usage: /c bug confirm <report number> (/c bug list shows the numbers)."]
    end
  end

  defp confirm(_, _session, _opts),
    do: ["Usage: /c bug confirm <report number> (/c bug list shows the numbers)."]

  defp reopen(text, session, opts) do
    case Regex.run(~r/^\S+\s+(\d+)\s*(.*)$/s, text) do
      [_, id, note] ->
        case Retest.reopen(session, String.to_integer(id), note, Keyword.get(opts, :retest, [])) do
          {:ok, _} ->
            [
              "Thank you. Report #{id} is reopened with your words; the developers will look at it again."
            ]

          {:error, reason} ->
            [Retest.refusal(reason)]
        end

      _ ->
        ["Usage: /c bug reopen <report number> <what still happens>."]
    end
  end

  # `withdraw 12` or `restore 12`. With other words it is the player's description of a problem ("withdraw
  # button in the guild bank does nothing"), as any other text.
  defp take_back(verb, [n], text, session, opts) do
    case n |> String.trim_leading("#") |> Integer.parse() do
      {id, ""} -> {taken_back(verb, session[:account_id], id), session}
      _ -> converse(text, session, opts)
    end
  end

  defp take_back("withdraw", [], _text, session, _opts),
    do: {["Usage: /c bug withdraw <report number> (/c bug list shows the numbers)."], session}

  defp take_back("restore", [], _text, session, _opts),
    do:
      {[
         "Usage: /c bug restore <report number> (My bug reports on the website shows the ones you withdrew)."
       ], session}

  defp take_back(_verb, _words, text, session, opts), do: converse(text, session, opts)

  defp taken_back("withdraw", account_id, id) do
    case Withdrawal.withdraw(account_id, id) do
      :ok -> Withdrawal.withdrawn_lines(id)
      {:error, reason} -> [Withdrawal.refusal(reason)]
    end
  end

  defp taken_back("restore", account_id, id) do
    case Withdrawal.restore(account_id, id) do
      {:ok, report} -> [Withdrawal.restored_line(report)]
      {:error, reason} -> [Withdrawal.refusal(reason)]
    end
  end

  # Testers: the accounts that may run a quest setup (the same check as the typed command).
  defp tester?(session, opts) do
    Keyword.get_lazy(opts, :tester?, fn ->
      match?(
        {granted, _} when granted in [:granted, :switch],
        BezgelorWorld.Handler.ClientChatHandler.access(["quest", "setup"], %{
          session_data: session
        })
      )
    end)
  end

  @doc """
  The lines `/c bug retest` shows: the account's fixed reports to check and, for testers, the
  beads marked for a retest with the quest setup that gets them there.
  """
  @spec retest_lines(map(), boolean(), keyword()) :: [String.t()]
  def retest_lines(session, tester?, opts \\ []) do
    case Retest.queue(session, tester?, Keyword.get(opts, :retest, [])) do
      [] ->
        ["Nothing waits for a retest."]

      entries ->
        ["To check:"] ++
          Enum.flat_map(entries, fn e ->
            head =
              if e.kind == "report",
                do: "#{e.report_id}. #{e.about}: #{e.status_text}",
                else: "#{e.about}: #{e.status_text}"

            note =
              cond do
                e.kind == "report" -> detail_lines(e)
                e.note -> ["   #{e.note}"]
                true -> []
              end

            hint =
              cond do
                e.kind == "report" and e.state == "check" ->
                  [
                    "   /c bug confirm #{e.report_id}, or /c bug reopen #{e.report_id} <what happens>"
                  ]

                true ->
                  []
              end

            setup = if e.setup, do: ["   Set up: #{e.setup}"], else: []
            [head] ++ note ++ hint ++ setup
          end)
    end
  end

  defp converse(text, session, opts) do
    now = Keyword.get_lazy(opts, :clock, fn -> System.monotonic_time(:millisecond) end)
    conv = session[@key]
    word = String.downcase(text)
    starting? = conv == nil and word not in ["cancel", "stop", "yes", "y", "send"]
    wait = if starting?, do: wait_seconds(session, opts), else: 0

    cond do
      # A report the limit refused earlier is kept; `/c bug yes` sends it once allowed.
      conv == nil and word in ["yes", "y", "send"] and session[@pending] != nil ->
        event({:submit, session[@pending]}, Map.delete(session, @pending), opts)

      conv == nil and word in ["cancel", "stop"] and session[@pending] != nil ->
        SessionRecording.release()
        {["Okay, the kept report was dropped."], Map.delete(session, @pending)}

      # Check the limit before asking anything, so nobody types a report for nothing.
      starting? and wait > 0 ->
        {["You can send another report #{in_time(wait)}. Please try again then."], session}

      true ->
        if starting?, do: SessionRecording.hold()
        talk(text, conv, session, opts, now)
    end
  end

  defp talk(text, conv, session, opts, now) do
    {conv, lines, events} = Conversation.handle(conv, text, ctx(session, opts), now)
    session = put_conversation(session, conv)

    Enum.reduce(events, {lines, session}, fn event, {lines, session} ->
      {more, session} = event(event, session, opts)
      {lines ++ more, session}
    end)
  end

  defp event({:submit, draft}, session, opts) do
    attrs = draft |> Map.merge(%{source: "chat"}) |> Map.merge(why_context(draft, session))

    case Reports.file(session, attrs, Keyword.get(opts, :report, [])) do
      {:ok, report} ->
        SessionRecording.release()

        {[
           "Thank you! Your report (number #{report.id}) was sent to the developers.",
           "We will send you a mail when we have looked at it. /c bug status shows where it stands."
         ] ++ recorded_line(report), Map.delete(session, BezgelorWorld.Why.Chat.quest_key())}

      {:error, reason} when reason in [:too_soon, :rate_limited] ->
        wait = wait_seconds(session, opts)

        {[
           "Your report is kept. You can send it #{in_time(wait)}: type /c bug yes then (/c bug cancel drops it)."
         ], Map.put(session, @pending, draft)}

      {:error, reason} ->
        SessionRecording.release()
        {[refusal(reason)], session}
    end
  end

  defp event({:cancelled, reason, step}, session, _opts) do
    SessionRecording.release()

    Bezgelor.Events.emit(:bug_cancelled, %{
      character_id: session[:character_id],
      account_id: session[:account_id],
      reason: reason,
      step: step
    })

    {[], session}
  end

  defp recorded_line(%{context: %{"recording" => [_ | _]}}),
    do: ["The recording of your last two minutes went with it."]

  defp recorded_line(_report), do: []

  defp wait_seconds(session, opts) do
    case session[:account_id] do
      id when is_integer(id) ->
        now = opts |> Keyword.get(:report, []) |> Keyword.get(:now, DateTime.utc_now())
        Reports.retry_after(id, now)

      _ ->
        0
    end
  end

  defp in_time(s) when s <= 1, do: "in a moment"
  defp in_time(s) when s < 60, do: "in #{s} seconds"
  defp in_time(s) when s < 120, do: "in about a minute"
  defp in_time(s), do: "in about #{div(s + 59, 60)} minutes"

  @doc "The plain-language line for a refused report."
  @spec refusal(atom()) :: String.t()
  def refusal(:too_soon), do: "Please wait a little before sending another report."

  def refusal(:rate_limited) do
    "You have sent a few reports already. Please try again later (up to #{Reports.limits().max_per_hour} an hour)."
  end

  def refusal(:empty), do: "Please write a few words about what happened, then send it again."

  def refusal(:too_long),
    do: "That is too long. Please keep it under #{Conversation.max_description()} letters."

  def refusal(_), do: "Sorry, your report could not be saved. Please try again in a moment."

  @doc "System chat packets (`{:server_chat, binary}`) for lines of text."
  @spec packets([String.t()]) :: [{atom(), binary()}]
  def packets(lines) do
    for line <- lines do
      {:ok, writer} =
        BezgelorProtocol.Packets.World.Chat.ServerChat.write(
          BezgelorProtocol.Packets.World.Chat.ServerChat.system(line),
          BezgelorProtocol.PacketWriter.new()
        )

      {:server_chat, BezgelorProtocol.PacketWriter.to_binary(writer)}
    end
  end

  # A report about the quest the player last asked `/c why quest` about carries that step and
  # answer (the Field Kit's tracker entries send the same).
  defp why_context(draft, session) do
    case session[BezgelorWorld.Why.Chat.quest_key()] do
      %{quest_id: id} = why when id == draft.quest_id and is_integer(id) ->
        %{origin: "why", objective: why.objective, why: why.why}

      _ ->
        %{}
    end
  end

  # The quest the player last asked `/c why quest` about comes first, then the tracked ones.
  defp with_why_quest(quests, session) do
    case session[BezgelorWorld.Why.Chat.quest_key()] do
      %{quest_id: id} when is_integer(id) ->
        {asked, rest} = Enum.split_with(quests, &(&1.id == id))

        asked =
          case {asked, Context.quest_title(id)} do
            {[q | _], _} -> [q]
            {[], nil} -> []
            {[], title} -> [%{id: id, title: title, tracked: false}]
          end

        asked ++ rest

      _ ->
        quests
    end
  end

  # What the conversation may offer, read only when a step needs it.
  defp ctx(session, opts) do
    case Keyword.get(opts, :offers) do
      nil ->
        %{
          quests: fn ->
            session[:character_id] |> Context.current_quests() |> with_why_quest(session)
          end,
          challenges: fn -> Challenges.choices(session) end,
          abilities: fn -> Context.recent_abilities(session[:character_id]) end,
          target: fn -> Context.current_target(session) end
        }

      ctx ->
        ctx
    end
  end

  defp put_conversation(session, nil), do: Map.delete(session, @key)
  defp put_conversation(session, conv), do: Map.put(session, @key, conv)

  # -- status -----------------------------------------------------------------------------

  @doc """
  The lines `/c bug status` (and `/c bug list`) shows: the player's latest reports and their
  state; a fixed report waiting for the player's check says how to answer it.
  """
  @spec status_lines(map(), keyword()) :: [String.t()]
  def status_lines(session, opts \\ []) do
    case session[:account_id] do
      id when is_integer(id) ->
        case recent(session, 5, opts) do
          [] ->
            # The ones they withdrew are not listed here.
            if BugReports.count_for_account(id) == 0,
              do: ["You have not sent any reports yet. Type /c bug to send one."],
              else: ["No reports in your list. Type /c bug to send one."]

          reports ->
            ["Your latest reports:"] ++
              Enum.flat_map(reports, fn r ->
                line = "#{r.id}. #{r.summary}: #{r.status_text}"

                hint =
                  if r.retest == "check",
                    do: [
                      "   Works now? /c bug confirm #{r.id}. Still broken? /c bug reopen #{r.id} <what happens>"
                    ],
                    else: []

                [line] ++ detail_lines(r) ++ hint
              end)
        end

      _ ->
        ["You have not sent any reports yet."]
    end
  end

  @doc """
  The player's latest reports, newest first, as `/c bug status` lists them (shared with the Field
  Kit): `[%{id, summary, quest_id, status, status_text, retest, withdrawable, filed_at}]`; `retest`
  is the report's place in the retest queue (`BezgelorWorld.BugReport.Retest.state/2`: "check",
  "awaiting_deploy", "works", "reopened") or nil. The ones the player withdrew are left out.
  """
  @spec recent(map(), pos_integer(), keyword()) :: [map()]
  def recent(session, limit \\ 5, opts \\ []) do
    retest = Keyword.get(opts, :retest, [])

    case session[:account_id] do
      id when is_integer(id) ->
        for r <- BugReports.list_for_account(id, limit) do
          state = Retest.state(r, retest)

          Map.merge(facts(r), %{
            id: r.id,
            summary: summary(r),
            quest_id: r.quest_id,
            status: r.status,
            status_text: Retest.status_text(r, retest),
            retest: state && Atom.to_string(state),
            withdrawable: Withdrawal.withdrawable?(r),
            note: r.reply_note,
            filed_at: r.inserted_at
          })
        end

      _ ->
        []
    end
  end

  @doc "The one-line summary names the selected quest or challenge, or the report area."
  @spec summary(BezgelorDb.Schema.BugReport.t()) :: String.t()
  def summary(%{area: "challenge"} = report),
    do: target(report) || Categories.area_label(report.area)

  def summary(report) do
    title = report.context |> get_in(["quest", "title"])
    if title, do: "Quest #{title}", else: Categories.area_label(report.area)
  end

  @doc "A status in plain words."
  defdelegate status_text(status), to: BezgelorDb.Schema.BugReport

  @description_max 400

  @doc """
  What a player needs to find a report again and recognise what they wrote. The Field Kit's rows
  and `/c news`, `/c bug list` and `/c bug retest` show the same facts:

  * `target`: the selected challenge, quest, creature or ability (`target/1`), or nil;
  * `category`: the area, then the client subcategory and the problem, joined with " - " (`category/1`);
  * `description`: what the player typed, trimmed, at most #{@description_max} characters (cut with
    "..."), or nil when they wrote nothing;
  * `filed`: the date filed, ISO 8601 (`YYYY-MM-DD`), or nil.
  """
  @spec facts(BugReport.t() | map()) :: %{
          target: String.t() | nil,
          category: String.t(),
          description: String.t() | nil,
          filed: String.t() | nil
        }
  def facts(report) do
    %{
      target: target(report),
      category: category(report),
      description: description(report.description),
      filed: filed(Map.get(report, :inserted_at))
    }
  end

  @doc "The name of the challenge, quest, creature or ability the report concerns, if known."
  @spec target(BugReport.t() | map()) :: String.t() | nil
  # A creature targeted while reporting a challenge is only background context.
  def target(%{area: "challenge"} = report) do
    title = get_in(Map.get(report, :context), ["challenge", "title"])
    if present?(title), do: title
  end

  def target(report) do
    quest_title = get_in(report.context || %{}, ["quest", "title"])

    candidates = [
      quest_title,
      is_integer(report.quest_id) && Context.quest_title(report.quest_id),
      is_integer(report.target_creature_id) && Context.creature_name(report.target_creature_id),
      is_integer(report.ability_id) && Context.ability_name(report.ability_id)
    ]

    Enum.find(candidates, &present?/1)
  end

  defp present?(text), do: is_binary(text) and text != ""

  @doc "The labels of a report's area, client subcategory and problem, joined with \" - \"."
  @spec category(BugReport.t() | map()) :: String.t()
  def category(report) do
    sub =
      case report.subcategory_id && Categories.subcategory(report.subcategory_id) do
        %{name: name} -> name
        _ -> nil
      end

    [Categories.area_label(report.area), sub, issue_label(report.issue)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" - ")
  end

  defp issue_label(nil), do: nil

  defp issue_label(issue) do
    Enum.find_value(Conversation.issues(), fn {key, label} ->
      if Atom.to_string(key) == to_string(issue), do: label
    end)
  end

  defp description(text) do
    text = text |> to_string() |> String.replace(~r/[\x00-\x1F\x7F]+/u, " ") |> String.trim()

    cond do
      text == "" ->
        nil

      String.length(text) > @description_max ->
        String.slice(text, 0, @description_max - 3) <> "..."

      true ->
        text
    end
  end

  defp filed(%DateTime{} = at), do: at |> DateTime.to_date() |> Date.to_iso8601()
  defp filed(_), do: nil

  @doc """
  The lines that say which report a row is, for `/c bug list`, `/c bug retest` and `/c news`: the
  category when a target names the report, what the player wrote (or that they wrote nothing),
  the filing date and the staff reply (`We said:`). `entry` is a map with `facts/1` keys and `note`.
  """
  @spec detail_lines(map(), String.t()) :: [String.t()]
  def detail_lines(entry, indent \\ "   ") do
    category =
      if Map.get(entry, :target) && Map.get(entry, :category),
        do: ["#{indent}Category: #{entry.category}"],
        else: []

    wrote =
      case Map.get(entry, :description) do
        nil -> "#{indent}You wrote: (no description)"
        text -> "#{indent}You wrote: \"#{text}\""
      end

    filed = if Map.get(entry, :filed), do: ["#{indent}Filed #{entry.filed}"], else: []
    note = if Map.get(entry, :note), do: ["#{indent}We said: #{entry.note}"], else: []

    category ++ [wrote] ++ filed ++ note
  end
end
