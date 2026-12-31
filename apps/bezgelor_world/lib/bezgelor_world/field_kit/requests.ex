defmodule BezgelorWorld.FieldKit.Requests do
  @moduledoc """
  The Field Kit's requests (docs/design/field-kit.md), answered in the player's connection process.

  Every request stands for a typed command and runs the same action with the same permission
  check and audit log (`BezgelorWorld.Handler.ClientChatHandler.authorize/5` with the command's
  words, `via: :field_kit`):

  | op | typed command | needs |
  |---|---|---|
  | `hello` | (none: what this server offers) | everyone |
  | `client.error` | (none: an error the add-on caught, filed in `bug_reports`) | everyone |
  | `bug.context` | what `/c bug` offers to pick from | everyone |
  | `bug.submit` | `/c bug` | everyone |
  | `bug.status` | `/c bug status` | everyone |
  | `why` | `/c why [text]` | everyone |
  | `why.target` | `/c why` with a target | everyone |
  | `why.quest` | `/c why quest [id] [step] [details]` | everyone (details: characters.view) |
  | `known.quests` | `/c known [id]` | everyone (GM workarounds: quests.modify or tester.tools) |
  | `quest.where` | the "Where to go" line of `/c why quest` | everyone (teleport offer: characters.teleport) |
  | `bug.retest` | `/c bug retest` | everyone (retest beads and setups: quests.modify) |
  | `bug.confirm` | `/c bug confirm <n>` | everyone, own reports |
  | `bug.reopen` | `/c bug reopen <n> <words>` | everyone, own reports |
  | `bug.withdraw` | `/c bug withdraw <n>` | everyone, own open reports |
  | `news` | `/c news` | everyone (the fixes you helped with, and the release notes; BezgelorWorld.BugReport.News) |
  | `quest.info` | `/c quest info <id>` | characters.view |
  | `quest.list` | `/c quest list` | characters.view |
  | `quest.action` | `/c quest add\\|prep\\|complete\\|finish\\|reset <id>` | quests.modify |
  | `quest.setup` | `/c quest setup <id> [reset] [level [n]] [prep\\|add] [go\\|next]` | quests.modify and each step's own |
  | `tp.quest`, `tp.next`, `tp.npc` | `/c tp quest <id>`, `/c tp next [id]`, `/c tp npc <id>` | characters.teleport |
  | `character.level`, `character.xp` | `/c character level <n>`, `/c character xp <n>` | characters.modify_level |
  | `death.revive`, `death.kill` | `/c death revive`, `/c death kill` | characters.revive, characters.kill |
  | `target.kill` | `/c loot pinata kill` | loot.pinata |
  | `store.coins` | `/c store coins [<amount>]` (testing server only) | economy.grant_currency |

  `handle/2` returns `{messages, packets, state}`: the JSON messages for the addon in order (step
  pushes first, the reply last) and any other packets (a teleport), to send after them.
  """

  alias BezgelorWorld.BugReport.{
    Categories,
    Challenges,
    Chat,
    Context,
    Conversation,
    KnownIssues,
    News,
    Reports,
    Retest,
    Withdrawal
  }

  alias BezgelorWorld.BugReport.Chat, as: BugChat
  alias BezgelorWorld.PlayerCommands
  alias BezgelorWorld.Why.Objective
  alias BezgelorWorld.Death.Commands, as: DeathCommands
  alias BezgelorWorld.FieldKit.Protocol
  alias BezgelorProtocol.Packets.World.ICComm.ServerDirectedMessage
  alias BezgelorWorld.Handler.{BugReportHandler, ClientChatHandler}
  alias BezgelorWorld.Loot.Commands, as: LootCommands
  alias BezgelorWorld.Storefront.Commands, as: StoreCommands
  alias BezgelorWorld.Account.Delivery
  alias BezgelorWorld.Appearance.Session
  alias BezgelorDb.Schema.TestResult
  alias BezgelorWorld.{GmActions, QuestSetup, QuestShortcuts, TeleportShortcuts}

  require Logger

  # The command words each op stands for, to check what a player may do (`hello`).
  @ops %{
    "hello" => [],
    "client.error" => [],
    "bug.context" => ["bug"],
    "bug.submit" => ["bug"],
    "bug.status" => ["bug", "status"],
    "why" => ["why"],
    "why.target" => ["why"],
    "why.quest" => ["why", "quest"],
    "known.quests" => ["known"],
    "quest.where" => ["why", "quest"],
    "bug.retest" => ["bug", "retest"],
    "bug.confirm" => ["bug", "confirm"],
    "bug.reopen" => ["bug", "reopen"],
    "bug.withdraw" => ["bug", "withdraw"],
    "news" => [],
    "quest.info" => ["quest", "info"],
    "quest.list" => ["quest", "list"],
    "quest.action" => ["quest", "add"],
    "quest.setup" => ["quest", "setup"],
    "tp.quest" => ["teleport", "quest"],
    "tp.next" => ["teleport", "next"],
    "tp.npc" => ["teleport", "npc"],
    "character.level" => ["character", "level"],
    "character.xp" => ["character", "xp"],
    "death.revive" => ["death", "revive"],
    "death.kill" => ["death", "kill"],
    "target.kill" => ["loot", "pinata", "kill"],
    "store.coins" => ["store", "coins"],
    "tests.list" => ["test", "list"],
    "tests.setup" => ["test", "setup"],
    "tests.report" => ["test", "report"]
  }

  @player_ops ~w(hello client.error bug.context bug.submit bug.status why why.target why.quest known.quests
                 quest.where bug.retest bug.confirm bug.reopen bug.withdraw news)
  @origins ~w(tracker wizard target why)
  # The bounds of the whole numbers a request may carry. A quest id is a Quest2 id (24 bits). A
  # number that is stored (an ability id, the add-on's error count) fits the int4 columns. A unit
  # id is the client's 32-bit unit id (BezgelorCore.EntityId; a corpse's is 0x8000_0000 and up):
  # it is only looked up, and the creature it names is what is stored.
  @max_quest_id 0xFFFFFF
  @max_int4 0x7FFFFFFF
  @max_unit_id 0xFFFFFFFF
  @max_known_quests 40
  @quest_actions Map.keys(QuestShortcuts.verbs())
  @travel %{"none" => :none, "giver" => :giver, "next" => :next}

  @doc "The ops this server answers."
  @spec ops() :: [String.t()]
  def ops, do: Map.keys(@ops)

  @doc "Answer a decoded request (`BezgelorWorld.FieldKit.Protocol.decode/1`)."
  @spec handle(Protocol.request(), map()) :: {[binary()], list(), map()}
  def handle(%{id: id, op: op, args: args}, state) do
    if Map.has_key?(@ops, op) do
      {outcome, pushes, packets, state} = run(op, args, state)
      {pushes ++ [reply(id, outcome)], packets, state}
    else
      {[
         Protocol.error(id, "unknown_op", "This server does not know #{inspect(op)}.", %{
           ops: ops()
         })
       ], [], state}
    end
  rescue
    error ->
      Logger.warning("[FieldKit] #{inspect(op)} failed: #{Exception.message(error)}")

      {[Protocol.error(id, "failed", "The server could not do that. It has been logged.")], [],
       state}
  end

  defp reply(id, {:ok, data, lines}), do: Protocol.ok(id, data, lines)
  defp reply(id, {:error, code, message, extra}), do: Protocol.error(id, code, message, extra)

  # Measured with the longest request id, so the reply fits whatever id the add-on sent.
  defp news_fits?(data, lines),
    do: byte_size(Protocol.ok(@max_int4, data, lines)) <= ServerDirectedMessage.max_bytes()

  # -- the ops --------------------------------------------------------------------------------
  # Each returns {outcome, pushes, packets, state}; outcome {:ok, data, lines} or
  # {:error, code, message, extra}.

  defp run("hello", args, state) do
    allowed = Map.new(@ops, fn {op, words} -> {op, words == [] or allowed?(words, state)} end)
    gm? = Enum.any?(allowed, fn {op, ok?} -> ok? and op not in @player_ops end)

    Logger.info(
      "[FieldKit] #{state.session_data[:character_name]} connected: addon #{inspect(args["version"])}" <>
        if(gm?, do: " (tester tools)", else: "")
    )

    data = %{
      server: "Bezgelor",
      # Which server instance answers (production, testing): its realm id, name and label.
      realm: %{
        id: BezgelorCore.Realm.id(),
        name: BezgelorCore.Realm.display_name(),
        instance: BezgelorCore.Realm.label()
      },
      protocol: hd(Protocol.versions()),
      versions: Protocol.versions(),
      character: state.session_data[:character_name],
      ops: allowed,
      gm: gm?,
      bug: %{
        areas: for({id, label} <- Categories.areas(), do: %{id: id, label: label}),
        issues: for({id, label} <- Conversation.issues(), do: %{id: id, label: label}),
        max_description: Conversation.max_description(),
        max_note: BezgelorDb.Schema.BugReport.max_note()
      },
      # Fixed reports of this account waiting for its check (the retest queue).
      retest_waiting: length(Retest.to_check(state.session_data[:account_id])),
      limits: %{max_request_bytes: Protocol.max_request_bytes()}
    }

    {{:ok, data, []}, [], [], state}
  end

  # An error the add-on caught in itself (addons/BezgelorFieldKit/Errors.lua): filed as a report of
  # its own kind, with the add-on's version, the stack and what it was doing, so a fault in the
  # client is found without asking the player for a screenshot.
  defp run("client.error", args, state) do
    with {:ok, message} <- string(args, "message", nil, 500),
         {:ok, where} <- optional_string(args, "where", 200),
         {:ok, stack} <- optional_string(args, "stack", 4000),
         {:ok, step} <- optional_string(args, "step", 200),
         {:ok, version} <- optional_string(args, "version", 40),
         {:ok, count} <- optional_int(args, "count", @max_int4),
         {:ok, debug?} <- bool(args, "debug"),
         {:ok, restored?} <- bool(args, "restored") do
      error = %{
        message: message,
        where: where,
        stack: stack,
        step: step,
        version: version,
        count: count || 1,
        debug: debug?,
        restored: restored?
      }

      case Reports.file_addon_error(state.session_data, error) do
        {:ok, report_id, session} ->
          {{:ok, %{report_id: report_id}, []}, [], [], %{state | session_data: session}}

        {:error, :too_many} ->
          {{:error, "rate_limited",
            "Enough add-on errors from this session; the rest are logged.", %{}}, [], [], state}

        {:error, :rate_limited} ->
          {{:error, "rate_limited",
            "Enough add-on errors from this account for now; the rest are logged.", %{}}, [], [],
           state}

        {:error, reason} ->
          {failed(["The report could not be stored."], %{reason: reason}), [], [], state}
      end
    else
      error -> no_state(error, state)
    end
  end

  # Only the Challenge picker needs to read this player's live zone state.
  defp run("bug.context", %{"area" => "challenge"}, state) do
    data = %{challenges: Challenges.choices(state.session_data)}
    {{:ok, data, []}, [], [], state}
  end

  defp run("bug.context", _args, state) do
    session = state.session_data

    data = %{
      quests: Context.current_quests(session[:character_id]),
      abilities: Context.recent_abilities(session[:character_id]),
      target: target(Context.current_target(session))
    }

    {{:ok, data, []}, [], [], state}
  end

  defp run("bug.submit", args, state) do
    guarded(["bug"], state, fn -> bug_submit(args, state) end)
  end

  defp run("bug.status", _args, state) do
    guarded(["bug", "status"], state, fn ->
      session = state.session_data
      {{:ok, %{reports: Chat.recent(session)}, Chat.status_lines(session)}, [], [], state}
    end)
  end

  defp run("why", args, state) do
    with {:ok, about} <- string(args, "about", "", 200) do
      guarded(["why"], state, fn ->
        {lines, session} = BezgelorWorld.Why.Chat.run(about, state.session_data)
        {{:ok, %{}, lines}, [], [], %{state | session_data: session}}
      end)
    else
      error -> no_state(error, state)
    end
  end

  # "Why isn't this working?" on the player's target: the answer of `/c why` with a target.
  defp run("why.target", _args, state) do
    guarded(["why"], state, fn ->
      session = state.session_data

      case Context.current_target(session) do
        nil ->
          {{:error, "no_target", "Target a creature or an object first.", %{}}, [], [], state}

        t ->
          {lines, session} = BezgelorWorld.Why.Chat.run("", session)

          details =
            if allowed?(["quest", "info"], state),
              do: [
                "Target guid #{t[:guid]}, creature #{inspect(t[:creature_id])}, level #{inspect(t[:level])}" <>
                  if(t[:dead], do: ", dead", else: "")
              ]

          {{:ok, %{target: target(t), details: details}, lines}, [], [],
           %{state | session_data: session}}
      end
    end)
  end

  # "Why isn't this working?" on a quest or one of its steps (`/c why quest [id] [step]`).
  defp run("why.quest", args, state) do
    with {:ok, quest_id} <- optional_int(args, "quest_id", @max_quest_id),
         {:ok, index} <- step_index(args),
         {:ok, details?} <- bool(args, "details") do
      guarded(["why", "quest"], state, fn ->
        tester? = allowed?(["quest", "info"], state)
        details? = details? and tester?

        case BezgelorWorld.Why.Chat.quest_answer(state.session_data, quest_id, index,
               tester?: tester?
             ) do
          {:ok, result} ->
            {{:ok, Objective.data(result, details?), Objective.lines(result, details?)}, [], [],
             state}

          {:error, :not_in_world} ->
            {not_in_world(), [], [], state}

          {:error, reason} when reason in [:unknown_quest, :no_step, :no_quest] ->
            {{:error, "not_found", BezgelorWorld.Why.Chat.refusal(reason), %{}}, [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  # The known issues of the quests the tracker shows (`/c known`).
  defp run("known.quests", args, state) do
    with {:ok, ids} <- int_list(args, "quest_ids", @max_known_quests) do
      guarded(["known"], state, fn ->
        # GM workarounds for those who may complete a quest by command: quests.modify, or the
        # Tester role's tester.tools (`/c quest complete` is a tester form), as testers should.
        issues = KnownIssues.for_quests(ids, allowed?(["quest", "complete"], state))
        lines = if issues == [], do: [], else: KnownIssues.lines(issues)
        {{:ok, %{issues: Enum.map(issues, &Map.drop(&1, [:bead_id]))}, lines}, [], [], state}
      end)
    else
      error -> no_state(error, state)
    end
  end

  # Where to go for a quest or a step: a place for the map pin and the arrow. `teleport` says
  # whether this account may also be teleported there (the server checks again on tp.*).
  defp run("quest.where", args, state) do
    with {:ok, quest_id} <- quest_id(args),
         {:ok, index} <- step_index(args) do
      guarded(["why", "quest"], state, fn ->
        case PlayerCommands.snapshot(state.session_data) do
          {:ok, snap} ->
            case Objective.where(quest_id, index, snap) do
              {:ok, place} ->
                quest = Map.get(snap.log.quests, quest_id)
                in_log? = quest != nil and quest.state in [1, 2]

                data =
                  place
                  |> Objective.place_data()
                  |> Map.merge(%{
                    quest_id: quest_id,
                    here: place.world_id == snap.world_id,
                    teleport: allowed?(["teleport", "quest"], state),
                    teleport_op:
                      if(place.kind == "objective" and in_log?, do: "tp.next", else: "tp.quest")
                  })

                {{:ok, data, ["Where to go: #{place.label}."]}, [], [], state}

              :none ->
                {{:error, "not_found", "I do not know a place for that quest.", %{}}, [], [],
                 state}
            end

          {:error, _} ->
            {not_in_world(), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  # The retest queue: your fixed reports to check; for testers the retest beads and setups.
  defp run("bug.retest", _args, state) do
    guarded(["bug", "retest"], state, fn ->
      tester? = allowed?(["quest", "setup"], state)
      session = state.session_data

      entries =
        for e <- Retest.queue(session, tester?) do
          Map.put(e, :setup_plan, if(e.setup && e.quest_id, do: setup_args(e.quest_id)))
        end

      {{:ok,
        %{entries: entries, tester: tester?, teleport: allowed?(["teleport", "quest"], state)},
        BugChat.retest_lines(session, tester?)}, [], [], state}
    end)
  end

  # The News tab and `/c news`: the fixes this account helped with (confirm or reopen them as
  # the retest queue does) and the latest release notes (BezgelorWorld.BugReport.News).
  # The reply must fit one message (ServerICCommDirectedMessage, 32767 bytes) and the release notes
  # grow with every release, so the oldest are left out first (News.fit/2).
  defp run("news", _args, state) do
    {data, lines} = News.fit(News.data(state.session_data), &news_fits?/2)
    {{:ok, data, lines}, [], [], state}
  end

  defp run("bug.confirm", args, state) do
    with {:ok, id} <- int(args, "report_id", 1, @max_int4) do
      guarded(["bug", "confirm"], state, fn ->
        case Retest.confirm(state.session_data, id) do
          {:ok, report} ->
            {{:ok, %{report_id: report.id, retest: "works"},
              [
                "Thank you for checking! Report #{id} is closed; we will send you a short thank-you mail."
              ]}, [], [], state}

          {:error, reason} ->
            {verdict_refused(reason), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("bug.reopen", args, state) do
    with {:ok, id} <- int(args, "report_id", 1, @max_int4),
         {:ok, note} <- string(args, "note", "", BezgelorDb.Schema.BugReport.max_note()) do
      guarded(["bug", "reopen"], state, fn ->
        case Retest.reopen(state.session_data, id, note) do
          {:ok, report} ->
            {{:ok, %{report_id: report.id, retest: "reopened"},
              [
                "Thank you. Report #{id} is reopened with your words; the developers will look at it again."
              ]}, [], [], state}

          {:error, reason} ->
            {verdict_refused(reason), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  # The player takes an open report back (`/c bug withdraw <n>`); the undo is typed or on the website.
  defp run("bug.withdraw", args, state) do
    with {:ok, id} <- int(args, "report_id", 1, @max_int4) do
      guarded(["bug", "withdraw"], state, fn ->
        case Withdrawal.withdraw(state.session_data[:account_id], id) do
          :ok ->
            {{:ok, %{report_id: id, status: "withdrawn"}, Withdrawal.withdrawn_lines(id)}, [], [],
             state}

          {:error, :not_found} ->
            {verdict_refused(:not_found), [], [], state}

          {:error, reason} ->
            {failed([Withdrawal.refusal(reason)], %{reason: reason}), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("quest.info", args, state) do
    with {:ok, id} <- quest_id(args) do
      guarded(["quest", "info", "#{id}"], state, fn ->
        case QuestShortcuts.info(id, state.session_data) do
          nil -> {not_found(id), [], [], state}
          info -> {{:ok, info, QuestShortcuts.info_lines(info)}, [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("quest.list", _args, state) do
    guarded(["quest", "list"], state, fn ->
      case QuestShortcuts.perform(:list, state.session_data) do
        {:ok, {:list, quests} = reply} ->
          quests =
            for q <- quests, do: %{id: q.id, title: Context.quest_title(q.id), state: q.state}

          {{:ok, %{quests: quests}, QuestShortcuts.describe(reply)}, [], [], state}

        {:error, :not_in_world} ->
          {not_in_world(), [], [], state}
      end
    end)
  end

  defp run("quest.action", args, state) do
    with {:ok, id} <- quest_id(args),
         {:ok, action} <- one_of(args, "action", @quest_actions) do
      guarded(["quest", action, "#{id}"], state, fn ->
        case QuestShortcuts.perform({QuestShortcuts.verbs()[action], id}, state.session_data) do
          {:ok, {:error, reason} = reply} ->
            {failed(QuestShortcuts.describe(reply), %{reason: reason}), [], [], state}

          {:ok, reply} ->
            {{:ok, %{quest_id: id, result: elem(reply, 0)}, QuestShortcuts.describe(reply)}, [],
             [], state}

          {:error, :not_in_world} ->
            {not_in_world(), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("quest.setup", args, state) do
    with {:ok, plan} <- setup_plan(args) do
      guarded(["quest", "setup", "#{plan.quest_id}"], state, fn ->
        case ClientChatHandler.setup_denied(plan, :field_kit, state) do
          nil -> quest_setup(plan, state)
          key -> {forbidden(key), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("tp.quest", args, state) do
    with {:ok, id} <- quest_id(args) do
      guarded(["teleport", "quest", "#{id}"], state, fn ->
        travel(TeleportShortcuts.to_quest(id, state.session_data), state)
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("tp.next", args, state) do
    with {:ok, id} <- optional_int(args, "quest_id", @max_quest_id) do
      guarded(["teleport", "next" | if(id, do: ["#{id}"], else: [])], state, fn ->
        travel(TeleportShortcuts.to_next(id, state.session_data), state)
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("tp.npc", args, state) do
    with {:ok, id} <- int(args, "creature_id", 1, 0xFFFFFFFF) do
      guarded(["teleport", "npc", "#{id}"], state, fn ->
        travel(TeleportShortcuts.to_npc(id, state.session_data), state)
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("character.level", args, state) do
    with {:ok, level} <- int(args, "level", 1, 50) do
      guarded(["character", "level", "#{level}"], state, fn ->
        case GmActions.set_level(state.session_data, level) do
          {:ok, n} ->
            {{:ok, %{level: n}, ["Raising your level to #{n}."]}, [], [], state}

          {:error, :not_in_world} ->
            {not_in_world(), [], [], state}

          {:error, :invalid_level} ->
            {bad_request("level is not a level I can give."), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("character.xp", args, state) do
    with {:ok, amount} <- int(args, "amount", 1, 100_000_000) do
      guarded(["character", "xp", "#{amount}"], state, fn ->
        case GmActions.grant_xp(state.session_data, amount) do
          {:ok, n} -> {{:ok, %{amount: n}, ["Granted #{n} experience."]}, [], [], state}
          {:error, :not_in_world} -> {not_in_world(), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("death." <> action, _args, state) when action in ["revive", "kill"] do
    guarded(["death", action], state, fn ->
      lines =
        case DeathCommands.perform(
               state.session_data,
               if(action == "kill", do: :kill, else: :revive)
             ) do
          {:ok, :revived} -> {:ok, ["You wake up (GM)."]}
          {:ok, :killed} -> {:ok, ["You died (GM). The death dialog shows the rules in force."]}
          {:error, :not_in_world} -> :not_in_world
          {:error, reason} -> {:error, reason, DeathCommands.reason_text(reason)}
        end

      outcome =
        case lines do
          {:ok, lines} -> {:ok, %{}, lines}
          :not_in_world -> not_in_world()
          {:error, reason, text} -> failed([String.capitalize(text) <> "."], %{reason: reason})
        end

      {outcome, [], [], state}
    end)
  end

  defp run("target.kill", _args, state) do
    guarded(["loot", "pinata", "kill"], state, fn ->
      outcome =
        case GmActions.zone(state.session_data) do
          {:ok, zone, guid} ->
            case LootCommands.kill_target(zone, guid, state.session_data[:account_id]) do
              :ok ->
                {:ok, %{}, ["Your target was killed; its loot drops as on any kill."]}

              {:error, :no_target} ->
                {:error, "no_target", "Target a creature first.", %{}}

              {:error, other} ->
                failed(["Could not kill the target: #{inspect(other)}"], %{})
            end

          :error ->
            not_in_world()
        end

      {outcome, [], [], state}
    end)
  end

  # Premium coins for the tester's own account (`/c store coins`; refused on production).
  defp run("store.coins", args, state) do
    max = StoreCommands.max_tester_coins()

    with {:ok, amount} <- int(Map.put_new(args, "amount", max), "amount", 1, max) do
      guarded(["store", "coins", "#{amount}"], state, fn ->
        case StoreCommands.tester_coins(Session.ctx(state), amount) do
          {:ok, text, packets} ->
            {{:ok, %{amount: amount}, [text]}, [], Enum.map(packets, &Delivery.encode/1), state}

          {:error, text} ->
            {failed([text], %{}), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  # The test plan (BezgelorWorld.Testing, docs/design/field-kit-testing.md): the same functions
  # as `/c test`. A setup line runs as typed, behind its own command's permission and audit entry.
  defp run("tests.list", _args, state) do
    guarded(["test", "list"], state, fn ->
      {BezgelorWorld.Testing.list(state.session_data), [], [], state}
    end)
  end

  defp run("tests.setup", args, state) do
    with {:ok, key} <- case_key(args),
         {:ok, step} <- int(args, "step", 1, 99),
         {:ok, line} <- int(args, "line", 1, 99) do
      guarded(["test", "setup", key, "#{step}", "#{line}"], state, fn ->
        case BezgelorWorld.Testing.setup_line(key, step, line) do
          {:ok, words} ->
            {packets, state} = ClientChatHandler.run_typed(words, :field_kit, state)
            command = "/c " <> Enum.join(words, " ")

            {{:ok, %{key: key, step: step, line: line, command: command}, [command]}, [],
             packets, state}

          {:error, reason} ->
            {{:error, "not_found", BezgelorWorld.Testing.refusal(reason), %{}}, [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run("tests.report", args, state) do
    with {:ok, key} <- case_key(args),
         {:ok, verdict} <- one_of(args, "verdict", TestResult.verdicts()),
         {:ok, note} <- string(args, "note", "", TestResult.max_note()) do
      guarded(["test", "report", key, verdict], state, fn ->
        case BezgelorWorld.Testing.report(state.session_data, key, verdict, note) do
          {:ok, _data, _lines} = ok ->
            {ok, [], [], state}

          {:error, reason} ->
            {failed([BezgelorWorld.Testing.refusal(reason)], %{}), [], [], state}
        end
      end)
    else
      error -> no_state(error, state)
    end
  end

  defp run(op, _args, state),
    do: {{:error, "unknown_op", "Unknown op #{op}.", %{}}, [], [], state}

  # -- bug reports ----------------------------------------------------------------------------

  defp bug_submit(args, state) do
    session = state.session_data
    areas = for {id, _} <- Categories.areas(), do: Atom.to_string(id)
    issues = for {id, _} <- Conversation.issues(), do: Atom.to_string(id)

    with {:ok, area} <- one_of(args, "area", areas),
         {:ok, challenge_id} <- report_challenge(area, args),
         {:ok, issue} <- optional_one_of(args, "issue", issues),
         {:ok, quest_id} <- optional_int(args, "quest_id", @max_quest_id),
         {:ok, unit_id} <- optional_int(args, "unit_id", @max_unit_id),
         {:ok, ability_id} <- optional_int(args, "ability_id", @max_int4),
         {:ok, objective} <- step_index(args),
         {:ok, origin} <- optional_one_of(args, "origin", @origins),
         {:ok, description} <- string(args, "description", "", Conversation.max_description()) do
      # A report started from the quest tracker or a "why" answer carries the step and the
      # server's own why answer (computed here, never taken from the add-on).
      why = if origin in ["tracker", "why"], do: why_lines(session, quest_id, objective)

      attrs = %{
        source: "field_kit",
        area: String.to_existing_atom(area),
        issue: issue && String.to_existing_atom(issue),
        quest_id: quest_id,
        challenge_id: challenge_id,
        target_creature_id: BugReportHandler.unit_creature_id(session, unit_id),
        ability_id: ability_id,
        description: description,
        origin: origin,
        objective: quest_id && objective,
        why: why
      }

      outcome =
        case Reports.file(session, attrs) do
          {:ok, report} ->
            {:ok,
             %{
               report_id: report.id,
               status: report.status,
               status_text: Chat.status_text(report.status)
             },
             [
               "Thank you! Your report (number #{report.id}) was sent to the developers.",
               "We will send you a mail when we have looked at it."
             ]}

          {:error, reason} when reason in [:too_soon, :rate_limited] ->
            {:error, "rate_limited", Chat.refusal(reason),
             %{retry_after: Reports.retry_after(session[:account_id])}}

          {:error, :empty} ->
            bad_request(Chat.refusal(:empty))

          {:error, :too_long} ->
            {:error, "too_long", Chat.refusal(:too_long), %{max: Conversation.max_description()}}

          {:error, reason} ->
            failed([Chat.refusal(reason)], %{reason: reason})
        end

      {outcome, [], [], state}
    else
      {:error, _, _, _} = error -> {error, [], [], state}
    end
  end

  # A run can end between opening the picker and sending. Validate the table id, not
  # membership in a fresh list. A Challenge must never acquire a quest's retest actions.
  defp report_challenge("challenge", args) do
    id = args["challenge_id"]

    cond do
      Enum.any?(~w(quest_id ability_id unit_id), &(args[&1] not in [nil, 0])) or
        args["issue"] != nil or args["objective"] != nil or args["origin"] not in [nil, "wizard"] ->
        bad_request("Only a challenge and a description belong in a Challenge report.")

      is_nil(id) or Challenges.valid_id?(id) ->
        {:ok, id}

      true ->
        bad_request("Choose a known challenge or leave it unselected.")
    end
  end

  defp report_challenge(_area, %{"challenge_id" => id}) when not is_nil(id),
    do: bad_request("A challenge_id belongs only in a Challenge report.")

  defp report_challenge(_area, _args), do: {:ok, nil}

  # A report of another account is "not found"; the other refusals keep their reason.
  defp verdict_refused(:not_found), do: {:error, "not_found", Retest.refusal(:not_found), %{}}
  defp verdict_refused(:empty_note), do: bad_request(Retest.refusal(:empty_note))

  defp verdict_refused(:too_long),
    do:
      {:error, "too_long", Retest.refusal(:too_long),
       %{max: BezgelorDb.Schema.BugReport.max_note()}}

  defp verdict_refused(reason), do: failed([Retest.refusal(reason)], %{reason: reason})

  # The quest setup a tester runs to retest a quest (`quest.setup` args): reset, raise to the
  # quest's level, give it, go to its giver.
  defp setup_args(quest_id),
    do: %{quest_id: quest_id, reset: true, level: "min", add: true, prep: false, travel: "giver"}

  # The why answer filed with a report started from the quest tracker: what the server says now.
  defp why_lines(session, quest_id, objective) when is_integer(quest_id) do
    case BezgelorWorld.Why.Chat.quest_answer(session, quest_id, objective, tester?: false) do
      {:ok, result} -> Objective.lines(result, false)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp why_lines(_session, _quest_id, _objective), do: nil

  defp target(nil), do: nil

  defp target(t) do
    %{
      guid: t[:guid],
      name: t[:name],
      creature_id: t[:creature_id],
      level: t[:level],
      dead: t[:dead]
    }
  end

  # -- quest setup ----------------------------------------------------------------------------

  defp setup_plan(args) do
    with {:ok, id} <- quest_id(args),
         {:ok, reset} <- bool(args, "reset"),
         {:ok, prep} <- bool(args, "prep"),
         {:ok, add} <- bool(args, "add"),
         {:ok, travel} <- optional_one_of(args, "travel", Map.keys(@travel)),
         {:ok, level} <- setup_level(args["level"]) do
      plan = %QuestSetup{
        quest_id: id,
        reset: reset,
        prep: prep,
        add: add,
        level: level,
        travel: Map.get(@travel, travel || "none")
      }

      if QuestSetup.steps(plan) == [],
        do: bad_request("Choose at least one step: reset, level, prep, add or travel."),
        else: {:ok, plan}
    end
  end

  defp setup_level(nil), do: {:ok, nil}
  defp setup_level(false), do: {:ok, nil}
  defp setup_level("min"), do: {:ok, :min}
  defp setup_level(true), do: {:ok, :min}
  defp setup_level(n) when is_integer(n) and n >= 1 and n <= 50, do: {:ok, n}
  defp setup_level(_), do: bad_request("level must be a level from 1 to 50, \"min\" or null.")

  defp quest_setup(plan, state) do
    {results, packets, state} = QuestSetup.run(plan, state)

    steps =
      for r <- results do
        %{
          step: r.step,
          label: QuestSetup.label(r.step),
          status: r.status,
          lines: r.lines,
          data: r.data
        }
      end

    pushes =
      for step <- steps, do: Protocol.push("setup.step", Map.put(step, :quest_id, plan.quest_id))

    ok? = Enum.all?(results, &(&1.status == :done))

    outcome =
      if ok?,
        do: {:ok, %{quest_id: plan.quest_id, steps: steps}, QuestSetup.lines(results)},
        else:
          {:error, "failed", "A step failed; the steps after it were skipped.",
           %{quest_id: plan.quest_id, steps: steps}}

    {outcome, pushes, packets, state}
  end

  # -- travel ---------------------------------------------------------------------------------

  defp travel({:go, location, text, session}, state) do
    state = %{state | session_data: session}

    case GmActions.teleport(state, location) do
      {:ok, packets, state} ->
        {{:ok, %{world_id: location.world_id}, [text]}, [], packets, state}

      {:error, reason, packets, state} ->
        line =
          GmActions.teleport_refusal(reason, location) || "The teleport was refused (#{reason})."

        {failed([line], %{reason: reason}), [], packets, state}
    end
  end

  defp travel({:say, lines, session}, state),
    do: {failed(lines, %{reason: :no_place}), [], [], %{state | session_data: session}}

  # -- permission -----------------------------------------------------------------------------

  defp guarded(words, state, fun) do
    case ClientChatHandler.authorize(words, nil, :field_kit, state, fun) do
      {:ok, result} -> result
      {:denied, key} -> {forbidden(key), [], [], state}
    end
  end

  defp allowed?(words, state),
    do: not match?({:denied, _}, ClientChatHandler.access(words, state))

  # A validation error from a `with` becomes the op's result.
  defp no_state({:error, _, _, _} = error, state), do: {error, [], [], state}
  defp no_state(result, _state), do: result

  # -- outcomes and argument checks -----------------------------------------------------------

  defp forbidden(key),
    do:
      {:error, "forbidden", "You don't have permission to do that (it needs #{key}).",
       %{permission: key}}

  defp not_in_world, do: {:error, "not_in_world", "You can only do this in the world.", %{}}
  defp not_found(id), do: {:error, "not_found", "No quest has the id #{id}.", %{}}
  defp bad_request(message), do: {:error, "bad_request", message, %{}}

  defp failed([first | _] = lines, extra),
    do: {:error, "failed", first, Map.put(extra, :lines, lines)}

  defp failed([], extra), do: {:error, "failed", "That did not work.", extra}

  defp quest_id(args), do: int(args, "quest_id", 1, @max_quest_id)

  # A test case's key as the plan names it (`A24`, `G1b`).
  defp case_key(args) do
    case args["case"] do
      k when is_binary(k) and byte_size(k) <= 16 ->
        if k =~ ~r/\A[A-Za-z0-9]+\z/, do: {:ok, k}, else: bad_request("case must be a case key.")

      _ ->
        bad_request("case must be a case key.")
    end
  end

  defp int(args, key, min, max) do
    case args[key] do
      n when is_integer(n) and n >= min and n <= max -> {:ok, n}
      _ -> bad_request("#{key} must be a whole number from #{min} to #{max}.")
    end
  end

  # A whole number from 1 to `max`, or left out (nil or 0). Every caller names its own bound
  # (bez-5590): it was 2^64 for all of them, and a quest_id or ability_id above the int4 columns of
  # bug_reports made Postgrex raise when the report was stored.
  defp optional_int(args, key, max) do
    case args[key] do
      nil -> {:ok, nil}
      0 -> {:ok, nil}
      n when is_integer(n) and n > 0 and n <= max -> {:ok, n}
      _ -> bad_request("#{key} must be a whole number from 1 to #{max}, or left out.")
    end
  end

  # A quest step as the tracker counts it (0-based), or left out.
  defp step_index(args) do
    case args["objective"] do
      nil -> {:ok, nil}
      n when is_integer(n) and n >= 0 and n <= 31 -> {:ok, n}
      _ -> bad_request("objective must be a step number from 0 to 31, or left out.")
    end
  end

  defp int_list(args, key, max) do
    case args[key] do
      list when is_list(list) and length(list) <= max ->
        if Enum.all?(list, &(is_integer(&1) and &1 > 0 and &1 <= 0xFFFFFF)),
          do: {:ok, Enum.uniq(list)},
          else: bad_request("#{key} must be a list of quest ids.")

      list when is_list(list) ->
        {:error, "too_long", "#{key} may hold at most #{max} ids.", %{max: max}}

      _ ->
        bad_request("#{key} must be a list of quest ids.")
    end
  end

  defp bool(args, key) do
    case args[key] do
      nil -> {:ok, false}
      b when is_boolean(b) -> {:ok, b}
      _ -> bad_request("#{key} must be true or false.")
    end
  end

  defp string(args, key, default, max) do
    case Map.get(args, key, default) do
      s when is_binary(s) ->
        if String.length(s) <= max,
          do: {:ok, s},
          else: {:error, "too_long", "#{key} may be at most #{max} characters.", %{max: max}}

      _ ->
        bad_request("#{key} must be text.")
    end
  end

  defp optional_string(args, key, max) do
    case Map.get(args, key) do
      nil -> {:ok, nil}
      _ -> string(args, key, nil, max)
    end
  end

  defp one_of(args, key, values) do
    if args[key] in values,
      do: {:ok, args[key]},
      else:
        {:error, "bad_request", "#{key} must be one of #{Enum.join(values, ", ")}.",
         %{values: values}}
  end

  defp optional_one_of(args, key, values) do
    if args[key] == nil, do: {:ok, nil}, else: one_of(args, key, values)
  end
end
