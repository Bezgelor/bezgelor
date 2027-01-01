defmodule BezgelorWorld.Handler.ClientChatHandler do
  @moduledoc """
  ClientChat (NexusForever `ClientChatHandler`): lines starting with `!` are
  commands; everything else goes to the chat channels.

  Players type commands as `/c <command>`: the client's own `/c` slash command
  sends ClientCheat, which `BezgelorWorld.Handler.ClientCheatHandler` runs
  through `run_command/3` like a `!` line. `!` in chat keeps working (pressing
  `!` outside the chat box fires an action bar slot, `/` opens the chat box);
  replies and help name the `/c` form. Research:
  `docs/research/2026-10-14-slash-commands.md`.

  For a command NexusForever first sends ServerChatAccept (echoing the line's
  ChatMessageId), then runs it; replies are System-channel ServerChat lines.

  Commands (NexusForever `TeleportCommandCategory`, aliases teleport/port/tele/tp):

    * `/c teleport coordinates <x> <y> <z> [worldId]` - to a position, in the
      current world unless a world id is given
    * `/c teleport location <worldLocation2Id>` - to a WorldLocation2 entry,
      facing as it says
    * `/c teleport transmat <name>` - to a Transmat Terminal's arrival spot,
      matched by name (exact, then prefix, then substring)

  Shortcuts for testers (`BezgelorWorld.TeleportShortcuts`):

    * `/c tp npc <name or creature id>` - to the nearest spawn of a creature, 2 units in front of it
    * `/c tp quest <quest id or title words>` - to the quest's giver
    * `/c tp next [quest]` - to the next step of that quest, or of the tracked quest
    * `/c tp challenge <challenge id or title words>` - to the challenge's map marker

  Quests for testers (`BezgelorWorld.QuestShortcuts`):

    * `/c quest add <id or title>` - give a quest whatever its prerequisites say
    * `/c quest prep <id or title>` - complete the quests before it, so its giver offers it
    * `/c quest complete|finish|reset <id or title>` - fill its objectives, hand it in, take it away
    * `/c quest list` - the active quests

  `/c teleport name <zone>` (a localized text search in NexusForever) isn't
  ported. NexusForever gates commands by RBAC permission; so does this: each
  command form needs its own permission (`BezgelorWorld.CommandPermissions`,
  docs/design/roles-and-permissions.md) unless
  `config :bezgelor_world, gm_commands_for_all: true` (set in dev). Privileged
  commands, run or refused, are written to the admin audit log
  (`BezgelorDb.Authorization.log_gm_command/2`).
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorDb.Authorization
  alias BezgelorProtocol.{PacketReader, PacketWriter, Teleport}
  alias BezgelorProtocol.Packets.World.Chat.{ClientChat, ServerChat, ServerChatAccept}
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorProtocol.Packets.World.ServerEntityStatUpdateInteger
  alias BezgelorWorld.BindPoint
  alias BezgelorWorld.CommandPermissions
  alias BezgelorWorld.GmActions
  alias BezgelorWorld.Social
  alias BezgelorWorld.QuestSetup
  alias BezgelorWorld.QuestShortcuts
  alias BezgelorWorld.TeleportShortcuts
  alias BezgelorWorld.Social.{Chat, Config, Moderation, Presence, RateLimit, Text}
  alias BezgelorWorld.Zone.Instance

  require Logger

  @command_prefix "!"

  @impl true
  def handle(payload, state) do
    case ClientChat.read(PacketReader.new(payload)) do
      {:ok, chat, _reader} ->
        handle_chat(chat, state)

      {:error, reason} ->
        Logger.warning("Failed to parse ClientChat: #{inspect(reason)}")
        {:ok, state}
    end
  end

  defp handle_chat(%ClientChat{message: @command_prefix <> command} = chat, state) do
    accept =
      encode(%ServerChatAccept{
        chat_message_id: chat.chat_message_id || 0,
        sender_name: state.session_data[:character_name] || "",
        unit_id: state.session_data[:entity_guid] || 0
      })

    {packets, state} = run_command(command, :chat, state)
    {:reply_multi_world_encrypted, [{:server_chat_accept, accept} | packets], state}
  end

  # A chat line to a channel. NexusForever GlobalChatManager: Say, Yell and
  # Emote are local (players within 155 units); the others go to the ChatServer,
  # here BezgelorWorld.Social. Zone (9) reaches the zone instance, Party (7)
  # the group, Custom (18), Trade (11) and Nexus (33) the members of the
  # channel named by the line's chat id.
  @local_channels [4, 5, 8]
  @zone_channel 9
  @party_channel 7
  @custom_channel 18
  @trade_channel 11
  @nexus_channel 33
  # Guild (15), Guild Officer (16), Society (17), War Party (29), War Party Officer (30), Community (47)
  @guild_channels [15, 16, 17, 29, 30, 47]
  @supported [@zone_channel, @party_channel, @custom_channel, @trade_channel, @nexus_channel] ++
               @guild_channels ++ @local_channels

  defp handle_chat(%ClientChat{channel_type: channel} = chat, state) when channel in @supported do
    case player_record(state) do
      nil ->
        Logger.debug("Chat from a player who isn't in the world: #{inspect(chat.message)}")
        {:ok, state}

      player ->
        Logger.metadata(character_id: player.character_id, character: player.name)
        chat_line(chat, player, state)
    end
  end

  defp handle_chat(%ClientChat{} = chat, state) do
    Logger.debug(
      "Chat not delivered (channel #{chat.channel_type} has no server-side handler): #{inspect(chat.message)}"
    )

    {:ok, state}
  end

  # The player's Social.Presence record, once it is in the world.
  defp player_record(state) do
    case state.session_data[:character] do
      %{id: cid} when is_integer(cid) -> Presence.get(cid)
      _ -> nil
    end
  end

  defp chat_line(chat, player, state) do
    channel = chat.channel_type

    cond do
      Text.invalid?(chat.message) ->
        Logger.warning("[Chat] #{player.name}: invalid text on channel #{channel}")
        refuse(chat, :invalid_message_text, state)

      match?({:muted, _}, Moderation.check(player.character_id, player.account_id)) ->
        {:muted, mute} = Moderation.check(player.character_id, player.account_id)
        Logger.warning("[Chat] #{player.name} is muted: channel #{channel} line refused")
        Social.telemetry(:chat_muted, %{count: 1}, %{channel: channel})

        packets =
          Moderation.refusal(
            player.character_id,
            channel,
            chat.chat_id,
            chat.chat_message_id,
            mute
          )

        {:reply_multi_world_encrypted, Enum.map(packets, &packet/1), state}

      # Shadow mute: the line is accepted as for anyone and goes to nobody; no refusal, no throttle.
      match?({:shadow, _}, Moderation.check(player.character_id, player.account_id)) ->
        Moderation.shadow_line(player, channel, chat.chat_id, chat.message)
        {:reply_multi_world_encrypted, [accept_packet(chat, player)], state}

      not RateLimit.allow?({:chat, player.character_id}, Config.get(:chat_throttle)) ->
        Logger.warning("[Chat] #{player.name} is throttled on channel #{channel}")
        refuse(chat, :throttled, state)

      true ->
        formats = Text.relay_formats(player.character_id, chat.formats, chat.message)
        deliver(chat, formats, player, state)
    end
  end

  # Say, Yell, Emote and Zone: the zone instance delivers (range, ignores).
  defp deliver(%ClientChat{channel_type: channel} = chat, formats, player, state)
       when channel in [@zone_channel | @local_channels] do
    session = state.session_data

    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      Instance.chat(
        {world_id, session[:instance_id] || 1},
        guid,
        channel,
        %ServerChat{
          channel_type: channel,
          chat_id: if(channel == @zone_channel, do: Chat.zone_chat_id(world_id), else: 0),
          gm: player[:gm] || false,
          from_realm_id: Social.realm_id(),
          from_id: player.character_id,
          from_name: player.name,
          presence_state: player.presence,
          text: chat.message,
          formats: formats,
          unit_id: guid
        }
      )

      Moderation.log(%{channel_type: channel, sender: player, text: chat.message})
    end

    accept(chat, player, state)
  end

  # Party: the other members of the player's group (NexusForever ChatChannel of
  # type Party; BezgelorWorld.Group.Core.party_chat/5).
  defp deliver(%ClientChat{channel_type: @party_channel} = chat, _formats, player, state) do
    BezgelorWorld.Group.Manager.request(:party_chat, [
      player.character_id,
      player.name,
      player.guid || 0,
      chat.message
    ])

    Moderation.log(%{channel_type: @party_channel, sender: player, text: chat.message})
    accept(chat, player, state)
  end

  # Custom, Trade, Nexus: the channel's members.
  defp deliver(%ClientChat{} = chat, formats, player, state) do
    case Chat.send_text(player, chat.channel_type, chat.chat_id, chat.message, formats) do
      :ok ->
        accept(chat, player, state)

      {:error, reason} ->
        Logger.warning(
          "[Chat] #{player.name}: channel #{chat.channel_type}/#{chat.chat_id}: #{reason}"
        )

        refuse(chat, reason, state)
    end
  end

  defp accept(chat, player, state) do
    # chat.message on the event stream: the channel and length, never the text.
    Bezgelor.Events.emit(:chat_message, %{
      character_id: player.character_id,
      account_id: player[:account_id],
      channel: chat.channel_type,
      chat_id: chat.chat_id,
      length: String.length(chat.message || ""),
      recipient_kind: recipient_kind(chat.channel_type)
    })

    {:reply_multi_world_encrypted, [accept_packet(chat, player)], state}
  end

  defp accept_packet(chat, player) do
    packet(%ServerChatAccept{
      chat_message_id: chat.chat_message_id,
      gm: player[:gm] || false,
      sender_name: player.name,
      unit_id: player.guid || 0
    })
  end

  defp recipient_kind(@party_channel), do: :group
  defp recipient_kind(channel) when channel in @local_channels, do: :nearby
  defp recipient_kind(@zone_channel), do: :zone
  defp recipient_kind(_), do: :channel

  # ServerChatResult: the client prints its own wording of the result.
  defp refuse(chat, reason, state) do
    packet =
      packet(%BezgelorProtocol.Packets.World.Chat.ServerPackets.Result{
        channel_id: chat.channel_type,
        chat_id: chat.chat_id,
        result: Chat.Core.result_code(reason),
        chat_message_id: chat.chat_message_id
      })

    {:reply_multi_world_encrypted, [packet], state}
  end

  defp packet(%module{} = packet), do: {module.opcode(), encode(packet)}

  @doc """
  Run a command the player typed, either as a chat line starting with `!` (`via: :chat`) or
  with the client's own `/c` slash command, which arrives as ClientCheat (`via: :slash`,
  `BezgelorWorld.Handler.ClientCheatHandler`). `line` is the text after the prefix. Records
  `gm.command` (the verb only, never the arguments) for commands that are not player commands,
  and `[:bezgelor, :chat_command, :run]` telemetry for all. Returns the reply packets and the
  new connection state.
  """
  @spec run_command(String.t(), :chat | :slash, map()) :: {[{atom(), binary()}], map()}
  def run_command(line, via, state) do
    parts = String.split(line)
    verb = List.first(parts)
    player? = verb in BezgelorWorld.PlayerCommands.verbs() or BezgelorWorld.ModuleCommands.command?(verb)
    access = access(parts, state)

    Logger.debug("[Commands] #{inspect(verb)} via #{via}",
      character_id: state.session_data[:character_id]
    )

    # gm.command on the event stream: the verb only, never the arguments' text. (`/c bug` is for
    # every player and has its own bug.* events.)
    if not player? do
      Bezgelor.Events.emit(:gm_command, %{
        character_id: state.session_data[:character_id],
        account_id: state.session_data[:account_id],
        command: verb,
        allowed: not match?({:denied, _}, access),
        via: via
      })
    end

    :telemetry.execute([:bezgelor, :chat_command, :run], %{count: 1}, %{
      via: via,
      player_command: player?
    })

    execute(parts, access, via, state)
  end

  @doc """
  Run a command line (without the `!` or `/c`), with the same permission check and audit log as
  `run_command/3`. Returns the packets to send and the new connection state.
  """
  @spec command(String.t(), map()) :: {[{atom(), binary()}], map()}
  def command(line, state) do
    parts = String.split(line)
    execute(parts, access(parts, state), nil, state)
  end

  @doc """
  Whether the connection's account may run a command (its words): `:public` for the forms anyone may
  use and unknown verbs, `{:granted, key}` or `{:denied, key}` by the account's roles, `{:switch, key}`
  when the development switch `gm_commands_for_all` lets everything through without looking at the
  account. Each form's key is in `BezgelorWorld.CommandPermissions` (declared in
  `BezgelorDb.Authorization.Registry`). A tester form run by an account without the form's key but
  with `tester.tools` (the Tester role) is `{:granted, "tester.tools"}`, so the audit log names it.
  """
  @spec access([String.t()], map()) ::
          :public | {:granted | :denied | :switch, String.t()}
  def access(parts, state) do
    case BezgelorWorld.CommandPermissions.required(parts) do
      key when key in [:public, :unknown] ->
        :public

      key ->
        cond do
          gm_switch?() -> {:switch, key}
          has_permission?(state.session_data[:account_id], key) -> {:granted, key}
          tester?(parts, state) -> {:granted, CommandPermissions.tester_key()}
          true -> {:denied, key}
        end
    end
  end

  # A privileged command is written to the admin audit log (who, the character, the command line,
  # the permission and the outcome) whether it ran or was refused. Commands let through only by the
  # development switch are not: on such a server everyone is an administrator.
  @doc """
  Run a command line (its words, as typed after `/c`) as if typed, through the door `via`: the
  command's own permission check and admin audit entry, then the command. `{packets, state}`.
  A test plan's setup line (`BezgelorWorld.Testing`) runs this way from either door.
  """
  @spec run_typed([String.t()], atom(), map()) :: {list(), map()}
  def run_typed(parts, via, state), do: execute(parts, nil, via, state)

  # -- /c test (BezgelorWorld.Testing) ----------------------------------------------------------

  @test_usage "Usage: /c test list | /c test setup <case> <step> <line> | " <>
                "/c test report <case> pass|fail|comment [words]"

  defp test_plan(["list"], state), do: test_lines(BezgelorWorld.Testing.list(state.session_data), state)

  defp test_plan(["setup", key, step, line], state) do
    with {s, ""} when s > 0 <- Integer.parse(step),
         {l, ""} when l > 0 <- Integer.parse(line) do
      case BezgelorWorld.Testing.setup_line(key, s, l) do
        {:ok, words} ->
          {packets, state} = run_typed(words, :chat, state)
          {system("#{key} step #{s}: /c #{Enum.join(words, " ")}") ++ packets, state}

        {:error, reason} ->
          reply(state, BezgelorWorld.Testing.refusal(reason))
      end
    else
      _ -> reply(state, @test_usage)
    end
  end

  defp test_plan(["report", key, verdict | words], state),
    do:
      test_lines(
        BezgelorWorld.Testing.report(state.session_data, key, verdict, Enum.join(words, " ")),
        state
      )

  defp test_plan(_args, state), do: reply(state, @test_usage)

  defp test_lines({:ok, _data, lines}, state), do: {Enum.flat_map(lines, &system/1), state}

  defp test_lines({:error, reason}, state),
    do: reply(state, BezgelorWorld.Testing.refusal(reason))

  defp execute(parts, access, via, state) do
    case authorize(parts, access, via, state, fn -> dispatch(parts, state) end) do
      {:ok, result} -> result
      {:denied, key} -> denied(state, key)
    end
  end

  @doc """
  Run `fun` if the account may use the command form `parts` (its words, as typed after `/c`), with
  the permission check and admin audit log of a typed command: `{:ok, fun_result}`, or
  `{:denied, key}` (written to the audit log as refused). `access` is `access(parts, state)`, or
  nil to compute it. `via` names the door (`:chat`, `:slash`, `:field_kit`). The Field Kit
  (`BezgelorWorld.FieldKit.Requests`) runs each typed request through this with the command form it
  stands for, so both doors need, and record, the same permission.
  """
  @spec authorize([String.t()], term(), atom() | nil, map(), (-> result)) ::
          {:ok, result} | {:denied, String.t()}
        when result: term()
  def authorize(parts, access, via, state, fun) do
    case access || access(parts, state) do
      :public ->
        {:ok, fun.()}

      {:switch, _key} ->
        {:ok, fun.()}

      {:granted, key} ->
        result =
          try do
            fun.()
          rescue
            error ->
              audit(parts, key, "failed", via, state)
              reraise error, __STACKTRACE__
          end

        audit(parts, key, "ran", via, state)
        {:ok, result}

      {:denied, key} ->
        audit(parts, key, "denied", via, state)
        {:denied, key}
    end
  end

  defp audit(parts, key, outcome, via, state) do
    session = state.session_data

    BezgelorDb.Authorization.log_gm_command(session[:account_id], %{
      character_id: session[:character_id],
      character: session[:character_name],
      command: Enum.join(parts, " "),
      verb: BezgelorWorld.CommandPermissions.canonical(hd(parts)),
      args: tl(parts),
      permission: key,
      outcome: outcome,
      via: via && to_string(via)
    })
  end

  defp dispatch(parts, state) do
    case parts do
      # Player bug reports (everyone; BezgelorWorld.BugReport.Chat): a guided conversation.
      ["bug" | args] ->
        bug_report(Enum.join(args, " "), state)

      # Suggestions, apart from bug reports (everyone; BezgelorWorld.Ideas.Chat).
      ["idea" | args] ->
        lines = BezgelorWorld.Ideas.Chat.run(Enum.join(args, " "), state.session_data)
        {Enum.flat_map(lines, &system/1), state}

      # More commands for everyone (BezgelorWorld.PlayerCommands, docs/design/player-commands.md).
      ["remember" | args] ->
        remember(Enum.join(args, " "), state)

      ["stuck" | args] ->
        {Enum.flat_map(
           BezgelorWorld.Stuck.Chat.run(Enum.join(args, " "), state.session_data),
           &system/1
         ), state}

      # Your exact position, to paste (BezgelorWorld.Where): the height checks of designed units.
      ["where" | _] ->
        {system(BezgelorWorld.Where.line(state.session_data)), state}

      # Out of the instance you are in, at once (BezgelorWorld.Instances.Leave).
      ["leave" | args] ->
        BezgelorWorld.Instances.Leave.run(args, state)

      ["why" | args] ->
        why(Enum.join(args, " "), state)

      # The fixes you helped with and the release notes (everyone; BezgelorWorld.BugReport.News).
      ["news" | _] ->
        {Enum.flat_map(
           BezgelorWorld.BugReport.News.chat_lines(state.session_data),
           &system/1
         ), state}

      # Known issues in your quests (everyone; BezgelorWorld.BugReport.KnownIssues). The GM
      # workarounds for those who may run `/c quest complete`: quests.modify, or the tester tools
      # key (tester.tools, a tester form), so testers see them too.
      ["known" | args] ->
        gm? = match?({g, _} when g in [:granted, :switch], access(["quest", "complete"], state))

        {Enum.flat_map(
           BezgelorWorld.BugReport.KnownIssues.chat(
             Enum.join(args, " "),
             state.session_data,
             gm?
           ),
           &system/1
         ), state}

      [category | args] when category in ["progress", "guess", "wip"] ->
        {Enum.flat_map(
           BezgelorWorld.Guess.Chat.run(Enum.join(args, " "), state.session_data),
           &system/1
         ), state}

      # The death flow (GM; BezgelorWorld.Death.Commands).
      ["death" | args] ->
        {Enum.flat_map(BezgelorWorld.Death.Commands.run(args, state.session_data), &system/1),
         state}

      [category | args] when category in ["teleport", "port", "tele", "tp"] ->
        teleport(args, state)

      ["character" | args] ->
        character(args, state)

      ["item" | args] ->
        item(args, state)

      # Testers take, skip, finish and reset quests (BezgelorWorld.QuestShortcuts); setup runs
      # several steps, a teleport among them (BezgelorWorld.QuestSetup).
      ["quest", "setup" | args] ->
        quest_setup(args, state)

      ["quest" | args] ->
        quest(args, state)

      # The test plan (BezgelorWorld.Testing; the Field Kit's tests.* ops run the same functions).
      ["test" | args] ->
        test_plan(args, state)

      # The storefront economy (BezgelorWorld.Storefront.Commands): account currencies,
      # the store, reward tracks and the daily login.
      ["currency", "account" | _] = parts ->
        economy_command("currency", tl(parts), state)

      [category | args] when category in ["store", "rewardtrack", "dailylogin"] ->
        economy_command(category, args, state)

      ["currency" | args] ->
        currency(args, state)

      # Every connection's round trips, worst first (BezgelorWorld.Latency.Commands, #2498).
      ["latency" | _] ->
        {Enum.flat_map(BezgelorWorld.Latency.Commands.lines(), &system/1), state}

      # The event stream's debug tier (F12): BezgelorWorld.EventStreamCommands.
      ["events" | args] ->
        reply(state, BezgelorWorld.EventStreamCommands.run(args, state.session_data))

      ["mount" | args] ->
        mount(args, state)

      # Instanced maps (F4): enter, join, leave, reset, list (BezgelorWorld.Instances.Commands)
      ["instance" | args] ->
        BezgelorWorld.Instances.Commands.run(args, state)

      # The group finder: queue, accept, force, close (BezgelorWorld.Matching.Commands)
      ["matching" | args] ->
        BezgelorWorld.Matching.Commands.run(args, state)

      # Housing: residences, decor, privacy, plugs, neighbours (BezgelorWorld.Housing.Commands)
      ["house" | args] ->
        BezgelorWorld.Housing.Commands.run(args, state)

      # Tradeskills: learn, XP, schematics, satchel (BezgelorWorld.Tradeskills.Commands)
      ["tradeskill" | args] ->
        BezgelorWorld.Tradeskills.Commands.run(args, state)

      # Loot pinata test aids and the pinata switch (BezgelorWorld.Loot.Commands).
      ["loot" | args] ->
        reply(
          state,
          BezgelorWorld.Loot.Commands.run(
            args,
            zone(state),
            state.session_data[:entity_guid],
            state.session_data[:account_id]
          )
        )

      ["creature", "attack", id] ->
        creature_attack(id, state)

      # The spatial index behind in_range/5: on or off, and a 1-in-n check (BezgelorWorld.Zone.CreatureIndex).
      ["creature", "index" | args] ->
        reply(state, BezgelorWorld.Zone.CreatureIndex.run(args))

      # How creatures turn to their target on this server: sweep or snap (BezgelorWorld.Zone.CreatureTurn).
      ["creature", "turn" | args] ->
        {Enum.flat_map(BezgelorWorld.Zone.CreatureTurn.run(args, state.session_data), &system/1), state}

      # Whether a creature's tether places its anchor object (BezgelorWorld.Zone.TetherAnchors).
      ["creature", "tether" | args] ->
        {Enum.flat_map(BezgelorWorld.Zone.TetherAnchors.run(args, state.session_data), &system/1), state}

      ["path" | args] ->
        path(args, state)

      ["script" | args] ->
        reply(
          state,
          BezgelorWorld.Script.Commands.run(
            args,
            zone(state),
            state.session_data[:entity_guid]
          )
        )

      # Live events (holidays) on and off (BezgelorWorld.LiveEvents.Commands).
      ["holiday" | args] ->
        reply(state, BezgelorWorld.LiveEvents.Commands.run(args, state.session_data))

      ["place" | args] ->
        reply(
          state,
          BezgelorWorld.Script.Commands.place(args, zone(state), state.session_data[:entity_guid])
        )

      ["scene" | args] ->
        case BezgelorWorld.Script.Commands.scene(
               args,
               zone(state),
               state.session_data[:entity_guid]
             ) do
          nil -> {[], state}
          text -> reply(state, text)
        end

      ["event" | args] ->
        reply(
          state,
          BezgelorWorld.PublicEvent.Commands.event(
            args,
            zone(state),
            state.session_data[:entity_guid]
          )
        )

      ["challenge" | args] ->
        reply(
          state,
          BezgelorWorld.PublicEvent.Commands.challenge(
            args,
            zone(state),
            state.session_data[:entity_guid]
          )
        )

      [category | args] when category in ["achievement", "title", "reputation"] ->
        reply(
          state,
          BezgelorWorld.Progress.Commands.run(
            category,
            args,
            state.session_data[:character_id]
          )
        )

      ["guild" | args] ->
        reply(
          state,
          BezgelorWorld.Guild.Commands.run(args, state.session_data[:character_id])
        )

      [category | args] when category in ["bank", "durability", "bindpoint", "recall"] ->
        BezgelorWorld.Services.Commands.run(category, args, state)

      [category | args] when category in ["account", "costume", "dye", "pet"] ->
        appearance_command(category, args, state)

      [category | args]
      when category in ["datacube", "archive", "map", "tutorial", "zonecompletion"] ->
        reply(
          state,
          BezgelorWorld.Lore.Commands.run(category, args, lore_session(state), self())
        )

      ["help" | _] ->
        reply(
          state,
          server_line() <>
            "For everyone (each answers help): /c bug | /c idea | /c remember | /c stuck | /c where | /c leave | /c why | /c known | /c news | /c progress" <>
            BezgelorWorld.ModuleCommands.help() <>
            ". " <>
            "Commands: /c teleport coordinates <x> <y> <z> [world] | /c teleport location <id> | " <>
            "/c teleport transmat <name> | /c tp npc <name or id> | /c tp quest <id or title> | /c tp next [id or title] | /c tp challenge <id or title> | " <>
            "/c quest add|prep|complete|finish|reset|info <id or title> | /c quest step <id or title> <step> | /c quest list | /c quest setup <id or title> [reset] [level [n]] [prep|add] [go|next] | " <>
            "/c character xp <amount> | /c character level <level> | " <>
            "/c character resource <vital> <amount> | /c item add <id> [quantity] [level] [quality] | /c item fill [free] | /c item clear-filler | " <>
            "/c currency character add credits|coldcash <amount> | /c path [xp <n> | mission complete|reset <id> | holdout <id> | scanbot | " <>
            "activate <path> | unlock <path>] | /c mount unlock|summon <spell4Id> | /c mount dismount | " <>
            "/c achievement grant|revoke|progress|info|list | /c title add|revoke|set|clear|all|none|list | " <>
            "/c reputation add|set|reset|list | " <>
            "/c account currency|item|entitlement ... | /c currency account add|remove|set <currency> <amount> | " <>
            "/c store mode|list|info|on|off|price|reset|buy ... | /c store coins [amount] (testing server) | /c rewardtrack list|points|reset | /c dailylogin [set|claim|reset] | " <>
            "/c costume unlock|forget|list|wear|clear | /c dye unlock|list | /c pet flair|vanity|summon|dismiss|list | " <>
            "/c script list|errors|reload|signal <name>|cinematic <name>|damage <percent> | " <>
            "/c loot pinata [nodisplay|unit|notify|faction] [copper]|pinata kill|pinatas [on|off] | " <>
            "/c event list|start <id>|stop <id>|advance <id> <obj> [n]|activate <id> <obj> | " <>
            "/c holiday [<id> on|off|auto] | " <>
            "/c challenge list|unlock|start|abandon|cooldown <id>|advance <id> [n] | " <>
            "/c guild [create <name>|circle <name>|influence <n>|money <n>|give <tab> <item> [n]|perk <id>|forcerename|disband|leader <name>] | " <>
            "/c bank [buyslot|slots <n>|give <id> [n]] | " <>
            "/c durability [set <pct>|repair] | /c bindpoint [set <id>|clear] | /c recall reset | " <>
            "/c death [kill|revive|cooldown|mode gentle|retail] | " <>
            "/c instance enter <world> [veteran] [prime]|join <world> <id>|leave|reset [all|<world>]|kill|list|info | " <>
            "/c datacube grant|volume|revoke|revokevolume|list | /c archive unlock|revoke|list | /c map reveal|hide|info | " <>
            "/c tutorial send|reset|list | /c zonecompletion | " <>
            "/c matching status|queue <mapId> [group] [solo]|random <matchType> [group] [veteran]|maps [matchType]|" <>
            "role <tank|healer|dps>|accept|decline|leave|exit|enter|force <mapId> [fast] [name ...]|close | " <>
            "/c house [home]|visit <name>|leave|info|decor add <id> [count]|decor lookup <text>|" <>
            "privacy public|neighbours|roommates|private|plug <plot> <plug> [facing]|unplug <plot>|" <>
            "decay <plot> [seconds]|here|neighbour <name> [roommate]|reset [keep] | " <>
            "/c tradeskill [info]|learn <id> [dropId]|xp <id> <xp>|schematic <id>|satchel <itemId> <count>|" <>
            "points <id> <n>|cooldown|vouchers <n>|salvage <itemId> | " <>
            "/c events debug on|off [hours]|debug <name> on|off [hours]|debug global on|off|status | " <>
            "/c creature attack <spell4Id> (0 restores it) | /c creature turn [sweep|snap] | " <>
            "/c creature index on|off|check <n>|check off|status"
        )

      [] ->
        {[], state}

      # A command of a server module (BezgelorWorld.ModuleCommands), or nobody's.
      [name | args] ->
        case BezgelorWorld.ModuleCommands.run(name, args, state.session_data) do
          {:ok, lines} -> {Enum.flat_map(lines, &system/1), state}
          :none -> reply(state, "Unknown command: #{name}")
        end
    end
  end

  # -- character, item, currency (NexusForever Character/Item/CurrencyCommandCategory)

  # Experience and level: BezgelorWorld.GmActions, shared with the Field Kit. Outside the world
  # nothing happens and the reply is the same, as before the actions were shared.
  defp character(["xp", amount], state) do
    with {n, ""} when n > 0 <- Integer.parse(amount),
         result when result != {:error, :invalid_amount} <-
           GmActions.grant_xp(state.session_data, n) do
      reply(state, "Granted #{n} experience.")
    else
      _ -> reply(state, "Usage: /c character xp <amount>")
    end
  end

  # NexusForever sets the level directly; GmActions.set_level/2 grants the
  # experience the level needs, so the level-up path (stats, abilities) runs.
  defp character(["level", level], state) do
    with {n, ""} <- Integer.parse(level),
         result when result != {:error, :invalid_level} <-
           GmActions.set_level(state.session_data, n) do
      reply(state, "Raising your level to #{n}.")
    else
      _ -> reply(state, "Usage: /c character level <level> (2-50)")
    end
  end

  # Beyond NexusForever: add to a class resource (Spell.Vital: 6 is Kinetic
  # Energy / Psi Points / Volatility / Actuators, 8 Suit Power, 9 Spell Power,
  # 15 Focus; negative amounts take away), for trying the spenders.
  defp character(["resource", vital, amount], state) do
    with {v, ""} <- Integer.parse(vital),
         {n, ""} <- Integer.parse(amount) do
      zone_cast(state, &Instance.change_vital(&1, &2, v, n))
      reply(state, "Resource #{v} changed by #{n}.")
    else
      _ -> reply(state, "Usage: /c character resource <vital> <amount>")
    end
  end

  # Level scaling (BezgelorWorld.LevelScaling): scale yourself down to a level, as rally and
  # mentoring will. Your properties, equipment and combat use it and the client shows it
  # (Stat 11) until you leave the zone; 0, or your own level or above, ends it.
  defp character(["effectivelevel", level], state) do
    case Integer.parse(level) do
      {n, ""} when n in 0..50 ->
        zone_cast(state, &Instance.set_effective_level(&1, &2, n))
        reply(state, effective_level_text(n))

      _ ->
        reply(state, "Usage: /c character effectivelevel <level> (1-50, 0 ends it)")
    end
  end

  # Any integer stat (0-31) on the player's own unit, for working out which
  # stat the client reads for what. Client-side only, like effectivelevel.
  defp character(["stat", stat, value], state) do
    with {s, ""} when s in 0..31 <- Integer.parse(stat),
         {v, ""} when v >= 0 <- Integer.parse(value) do
      {stat_packet(state, s, v) ++ system("Sent stat #{s} = #{v} to your client."), state}
    else
      _ -> reply(state, "Usage: /c character stat <stat 0-31> <value>")
    end
  end

  defp character(_args, state),
    do:
      reply(
        state,
        "Usage: /c character xp <amount> | /c character level <level> | /c character resource <vital> <amount> | " <>
          "/c character effectivelevel <level> | /c character stat <stat> <value>"
      )

  defp stat_packet(state, stat, value) do
    packet = %ServerEntityStatUpdateInteger{
      unit_id: state.session_data[:entity_guid] || 0,
      stat: stat,
      value: value
    }

    [{:server_entity_stat_update_integer, encode(packet)}]
  end

  defp effective_level_text(0), do: "Effective level ended: back to your own level."

  defp effective_level_text(n),
    do: "Scaled to level #{n} until you leave this zone, if below your own (0 ends it)."

  # The highest level of an item that `item add` gives a level (the best items of the table have it).
  @highest_level 140
  # The permission to give an item a level or a quality, beside that of the command.
  @level_key "economy.grant_items"

  defp item(["add", id | rest], state) do
    with [] <- Enum.drop(rest, 3),
         {item_id, ""} <- Integer.parse(id),
         {count, ""} <- Integer.parse(List.first(rest) || "1"),
         true <- count > 0,
         {:ok, attrs} <- own_level(item_id, Enum.at(rest, 1), Enum.at(rest, 2), state),
         character_id when is_integer(character_id) <- state.session_data[:character_id],
         model = BezgelorWorld.Inventory.load(character_id),
         {:ok, model} <-
           BezgelorWorld.Inventory.create(model, item_id, count, :player_requested, attrs: attrs),
         {:ok, packets} <- BezgelorWorld.Inventory.commit(model, reason: :gm) do
      zone_cast(state, &Instance.items_changed(&1, &2, [item_id]))

      {Enum.map(packets, &{&1.__struct__.opcode(), encode(&1)}) ++
         system("Added item #{item_id} x#{count}#{level_text(attrs)}."), state}
    else
      {:error, :item_inventory_full} ->
        reply(state, "Your inventory is full.")

      {:error, :not_scalable} ->
        reply(state, "Item #{id} has a fixed level: leave the level out.")

      {:error, :level_not_allowed} ->
        reply(state, "Choosing an item's level or quality needs the permission #{@level_key}.")

      {:error, :invalid_level} ->
        reply(state, "The level must be a number from 1 to #{@highest_level}.")

      {:error, :invalid_quality} ->
        reply(
          state,
          "The quality must be a number from the item's own to 6 (4 blue, 5 purple, 6 orange)."
        )

      _ ->
        reply(state, "Usage: /c item add <itemId> [quantity] [level] [quality]")
    end
  rescue
    _ -> reply(state, "Unknown item.")
  end

  # The tester's bag filler: Failed Craft (Item2 81889), what a failed tradeskill craft leaves. It does
  # not stack (MaxStackCount 1), has no level, class or faction requirement, never binds, starts and
  # finishes no quest and nothing uses it up, and a vendor takes it for 10 copper. `item fill` puts it
  # in every free bag slot but `free`; `item clear-filler` takes every one of them out again and
  # nothing else. For the checks that need full bags.
  @filler_item 81_889
  @filler_name "Failed Craft"
  # InventoryLocation Inventory (the bags).
  @inventory_location 1
  @item_usage "Usage: /c item add <itemId> [quantity] [level] [quality] | /c item fill [free] | /c item clear-filler"

  defp item(["fill" | rest], state) do
    with [] <- Enum.drop(rest, 1),
         {free, ""} <- Integer.parse(List.first(rest) || "0"),
         true <- free >= 0,
         character_id when is_integer(character_id) <- state.session_data[:character_id] do
      model = BezgelorWorld.Inventory.load(character_id)
      empty = BezgelorWorld.Inventory.free_slots(model, @inventory_location)
      count = empty - free

      if count <= 0 do
        reply(state, "Nothing to fill. Free bag slots: #{empty}. Slots to leave free: #{free}.")
      else
        {:ok, model} =
          BezgelorWorld.Inventory.create(model, @filler_item, count, :player_requested)

        write_filler(
          model,
          "Filled #{count} bag slots with #{@filler_name} (item #{@filler_item}). " <>
            "Free bag slots: #{free}. /c item clear-filler takes them out again.",
          state
        )
      end
    else
      _ ->
        reply(
          state,
          "Usage: /c item fill [free] (free: the bag slots to leave empty, 0 if left out)"
        )
    end
  end

  defp item(["clear-filler"], state) do
    case state.session_data[:character_id] do
      character_id when is_integer(character_id) ->
        model = BezgelorWorld.Inventory.load(character_id)
        count = BezgelorWorld.Inventory.item_count(model, @filler_item)

        if count == 0 do
          reply(state, "No #{@filler_name} (item #{@filler_item}) in your bags.")
        else
          model =
            BezgelorWorld.Inventory.remove_count(model, @filler_item, count, :player_requested)

          write_filler(
            model,
            "Removed #{count} #{@filler_name} (item #{@filler_item}). " <>
              "Free bag slots: #{BezgelorWorld.Inventory.free_slots(model, @inventory_location)}.",
            state
          )
        end

      _ ->
        reply(state, "You can only do this in the world.")
    end
  end

  defp item(_args, state), do: reply(state, @item_usage)

  # A level, and a quality above the item's, for the copy itself, for the items that have no level of their own
  # (`BezgelorData.ScaledItems`). At most the level of the best items of the table (Item2 powerLevel).
  defp own_level(_item_id, nil, nil, _state), do: {:ok, %{}}

  defp own_level(item_id, level, quality, state) do
    with {:allowed, true} <- {:allowed, gm_switch?() or has_permission?(state.session_data[:account_id], @level_key)},
         {:level, {level, ""}} <- {:level, Integer.parse(level)},
         {:quality, {quality, ""}} <-
           {:quality, if(quality, do: Integer.parse(quality), else: {nil, ""})} do
      if level <= @highest_level,
        do: BezgelorData.ScaledItems.at_level(item_id, level, quality),
        else: {:error, :invalid_level}
    else
      {:allowed, _} -> {:error, :level_not_allowed}
      {:level, _} -> {:error, :invalid_level}
      {:quality, _} -> {:error, :invalid_quality}
    end
  end

  defp level_text(%{item_level: level, item_quality: quality}),
    do: " at level #{level}, quality #{quality}"

  defp level_text(_attrs), do: ""

  defp write_filler(model, text, state) do
    case BezgelorWorld.Inventory.commit(model, reason: :gm) do
      {:ok, packets} ->
        zone_cast(state, &Instance.items_changed(&1, &2, [@filler_item]))
        {Enum.map(packets, &{&1.__struct__.opcode(), encode(&1)}) ++ system(text), state}

      {:error, reason} ->
        Logger.warning("[Chat] filler items not written: #{inspect(reason, limit: 8)}")
        reply(state, "Your bags changed in the meantime. Nothing was done. Please try again.")
    end
  end

  defp quest(args, state) do
    {:say, lines, session} = QuestShortcuts.run(args, state.session_data)
    {Enum.flat_map(lines, &system/1), %{state | session_data: session}}
  end

  # `/c quest setup` needs quests.modify like the rest of /c quest; each of its steps also needs the
  # permission of its own command (BezgelorWorld.QuestSetup.permissions/1), checked before any runs.
  defp quest_setup(args, state) do
    with {:ok, query, plan} <- QuestSetup.parse(args),
         {:ok, id, session} <-
           TeleportShortcuts.resolve_quest(query, state.session_data, command: "/c quest setup") do
      state = %{state | session_data: TeleportShortcuts.clear_offer(session)}
      plan = %{plan | quest_id: id}

      case setup_denied(plan, nil, state) do
        nil ->
          {results, packets, state} = QuestSetup.run(plan, state)
          {packets ++ Enum.flat_map(QuestSetup.lines(results), &system/1), state}

        key ->
          denied(state, key)
      end
    else
      :error ->
        reply(state, QuestSetup.usage())

      {:say, lines, session} ->
        {Enum.flat_map(lines, &system/1), %{state | session_data: session}}
    end
  end

  @doc """
  The first permission a quest setup plan needs and the account lacks (written to the audit log as
  refused, with the step's command form), or nil when every step may run. Shared with the Field Kit.
  """
  @spec setup_denied(QuestSetup.t(), atom() | nil, map()) :: String.t() | nil
  def setup_denied(plan, via, state) do
    Enum.find_value(QuestSetup.permissions(plan), fn {_step, words} ->
      parts = words ++ [Integer.to_string(plan.quest_id)]

      case access(parts, state) do
        {:denied, key} ->
          audit(parts, key, "denied", via, state)
          key

        _ ->
          nil
      end
    end)
  end

  # The character currencies the command adds: name => {CurrencyType id, column}.
  @character_currencies %{"credits" => {1, :gold}, "1" => {1, :gold}, "coldcash" => {9, :cold_cash}, "9" => {9, :cold_cash}}
  @currency_usage "Usage: /c currency character add credits|coldcash <amount>"

  defp currency(["character", "add", type, amount], state) when is_map_key(@character_currencies, type) do
    {type_id, field} = @character_currencies[type]

    with {n, ""} when n > 0 <- Integer.parse(amount),
         character_id when is_integer(character_id) <- state.session_data[:character_id],
         {:ok, currency} <- BezgelorDb.Inventory.modify_currency(character_id, field, n) do
      total = Map.fetch!(currency, field)
      BezgelorWorld.EconomyEvents.currency(character_id, type_id, n, total, :gm)
      update = ServerCombatReward.currency(type_id, total)
      name = if field == :gold, do: "credits", else: "ColdCash"
      {[{:server_combat_reward, encode(update)}] ++ system("Added #{n} #{name}."), state}
    else
      _ -> reply(state, @currency_usage)
    end
  end

  defp currency(_args, state), do: reply(state, @currency_usage)

  # Mounts (no NexusForever command): unlock a mount spell as its UnlockMount
  # item would, cast it, or get off. E.g. 2823 "[PMOUNT] Summon Spell - Ground
  # Mount - Equivar".
  @summon_mount_effect 0x24

  defp mount([action, id], state) when action in ["unlock", "summon"] do
    with {spell4_id, ""} <- Integer.parse(id),
         true <- mount_spell?(spell4_id) do
      case action do
        "unlock" ->
          zone_cast(state, &Instance.unlock_mount(&1, &2, spell4_id))
          reply(state, "Unlocking mount spell #{spell4_id}.")

        "summon" ->
          zone_cast(state, &Instance.cast_spell(&1, &2, %{spell4_id: spell4_id}))
          reply(state, "Summoning mount spell #{spell4_id}.")
      end
    else
      _ ->
        reply(state, "#{id} isn't a mount spell (a Spell4 with a SummonMount effect, e.g. 2823).")
    end
  end

  defp mount(["dismount"], state) do
    zone_cast(state, &Instance.take_off_ride(&1, &2))
    reply(state, "Dismounting.")
  end

  defp mount(_args, state),
    do:
      reply(
        state,
        "Usage: /c mount unlock <spell4Id> | /c mount summon <spell4Id> | /c mount dismount"
      )

  defp mount_spell?(spell4_id) do
    spell4_id
    |> BezgelorData.Store.get_spell4_effects()
    |> Enum.any?(&(Map.get(&1, :effectType) == @summon_mount_effect))
  end

  # Testing aid for creature attack animations (issue #62): the targeted
  # creature attacks with this spell from now on; 0 restores its own.
  defp creature_attack(id, state) do
    case Integer.parse(id) do
      {spell4_id, ""} when spell4_id >= 0 ->
        zone_cast(state, &Instance.set_creature_attack(&1, &2, spell4_id))
        reply(state, "Your target now attacks with spell #{spell4_id} (0 = its own).")

      _ ->
        reply(state, "Usage: /c creature attack <spell4Id> (on your target; 0 restores it)")
    end
  end

  # -- path (NexusForever PathCommandCategory, plus mission completion) ---------

  @path_usage "Usage: /c path | /c path xp <amount> | /c path mission complete|reset <missionId> | " <>
                "/c path holdout <missionId> [cancel] | /c path scanbot | /c path node <missionId> <index> | " <>
                "/c path activate <path> | /c path unlock <path> (path: soldier, settler, scientist, explorer or 0-3)"

  defp path([], state), do: path(["info"], state)

  defp path(["info"], state) do
    zone_cast(state, &Instance.path(&1, &2, :describe))
    {[], state}
  end

  defp path(["xp", amount], state) do
    case Integer.parse(amount) do
      {n, ""} when n > 0 ->
        zone_cast(state, &Instance.path(&1, &2, {:add_xp, n}))
        reply(state, "Granted #{n} path experience.")

      _ ->
        reply(state, @path_usage)
    end
  end

  defp path(["mission", "complete", id], state) do
    case Integer.parse(id) do
      {n, ""} when n > 0 ->
        zone_cast(state, &Instance.path(&1, &2, {:complete_mission, n}))
        reply(state, "Completing path mission #{n}.")

      _ ->
        reply(state, @path_usage)
    end
  end

  defp path(["mission", "reset", id], state) do
    case Integer.parse(id) do
      {n, ""} when n > 0 ->
        zone_cast(state, &Instance.path(&1, &2, {:reset_mission, n}))

        # The client has no "un-start"; a fresh path log mid-session crashed it (PlayerPaths.reset_mission/2).
        reply(
          state,
          "Resetting path mission #{n}. Your client shows it after you relog or change zone."
        )

      _ ->
        reply(state, @path_usage)
    end
  end

  # Path missions (BezgelorWorld.Zone.PathHooks): start or cancel a holdout here,
  # toggle the scanbot, report an explorer node.
  defp path(["holdout", id | rest], state) do
    case Integer.parse(id) do
      {n, ""} when n > 0 ->
        request = if rest == ["cancel"], do: {:cancel_holdout, n}, else: {:start_holdout, n}
        zone_cast(state, &Instance.path_mission(&1, &2, request))

        reply(
          state,
          if(rest == ["cancel"], do: "Cancelling holdout #{n}.", else: "Starting holdout #{n}.")
        )

      _ ->
        reply(state, @path_usage)
    end
  end

  defp path(["scanbot"], state) do
    zone_cast(state, &Instance.path_mission(&1, &2, {:request_scanbot, 1}))
    {[], state}
  end

  defp path(["node", id, index], state) do
    with {n, ""} <- Integer.parse(id), {i, ""} <- Integer.parse(index) do
      zone_cast(state, &Instance.path_mission(&1, &2, {:progress_report, n, i}))
      {[], state}
    else
      _ -> reply(state, @path_usage)
    end
  end

  defp path([action, name], state) when action in ["activate", "unlock"] do
    case path_id(name) do
      nil ->
        reply(state, @path_usage)

      path ->
        request = if action == "activate", do: {:force_change, path}, else: {:force_unlock, path}
        zone_cast(state, &Instance.path(&1, &2, request))
        {[], state}
    end
  end

  defp path(_args, state), do: reply(state, @path_usage)

  defp path_id(name) do
    case String.downcase(name) do
      n when n in ["0", "soldier"] -> 0
      n when n in ["1", "settler"] -> 1
      n when n in ["2", "scientist"] -> 2
      n when n in ["3", "explorer"] -> 3
      _ -> nil
    end
  end

  defp zone(state) do
    case state.session_data[:world_id] do
      nil -> nil
      world_id -> {world_id, state.session_data[:instance_id] || 1}
    end
  end

  defp zone_cast(state, fun) do
    with world_id when not is_nil(world_id) <- state.session_data[:world_id],
         guid when not is_nil(guid) <- state.session_data[:entity_guid] do
      fun.({world_id, state.session_data[:instance_id] || 1}, guid)
    end
  end

  # Account layer, costumes, dyes and pets (BezgelorWorld.Appearance.Commands).
  defp appearance_command(category, args, state) do
    ctx = BezgelorWorld.Appearance.Session.ctx(state)
    {text, packets, effects} = BezgelorWorld.Appearance.Commands.run(category, args, ctx)

    Enum.each(effects, fn effect ->
      BezgelorWorld.Appearance.Session.effect(effect, state.session_data)
    end)

    {Enum.map(packets, &BezgelorWorld.Account.Delivery.encode/1) ++ system(text), state}
  end

  defp economy_command(category, args, state) do
    ctx = BezgelorWorld.Appearance.Session.ctx(state)
    {text, packets, effects} = BezgelorWorld.Storefront.Commands.run(category, args, ctx)

    Enum.each(effects, fn effect ->
      BezgelorWorld.Appearance.Session.effect(effect, state.session_data)
    end)

    {Enum.map(packets, &BezgelorWorld.Account.Delivery.encode/1) ++ system(text), state}
  end

  defp bug_report(text, state) do
    {lines, session} = BezgelorWorld.BugReport.Chat.run(text, state.session_data)
    {Enum.flat_map(lines, &system/1), %{state | session_data: session}}
  end

  defp remember(text, state) do
    {lines, session} = BezgelorWorld.Memory.Chat.run(text, state.session_data)
    {Enum.flat_map(lines, &system/1), %{state | session_data: session}}
  end

  defp why(text, state) do
    {lines, session} = BezgelorWorld.Why.Chat.run(text, state.session_data)
    {Enum.flat_map(lines, &system/1), %{state | session_data: session}}
  end

  defp denied(state, key),
    do: reply(state, "You don't have permission to use this command (it needs #{key}).")

  # -- teleport -----------------------------------------------------------------

  # What the lore commands need to know about the player.
  defp lore_session(state) do
    session = state.session_data
    character = session[:character] || %{}

    %{
      character_id: session[:character_id],
      guid: session[:entity_guid],
      position: with(%{position: p} <- session[:entity], do: p) || {0.0, 0.0, 0.0},
      race: Map.get(character, :race),
      faction_id: Map.get(character, :faction_id),
      zone_id: session[:zone_id],
      world_id: session[:world_id]
    }
  end

  defp teleport(["coordinates", x, y, z | rest], state) do
    with {:ok, position} <- floats([x, y, z]),
         {:ok, world_id} <- world_arg(rest, state) do
      start_teleport(state, %{world_id: world_id, position: List.to_tuple(position)})
    else
      _ -> reply(state, "Usage: /c teleport coordinates <x> <y> <z> [worldId]")
    end
  end

  defp teleport(["location", arg], state) do
    case Integer.parse(arg) do
      {id, ""} ->
        case Teleport.world_location(id) do
          {:ok, location} -> start_teleport(state, location)
          :error -> reply(state, "WorldLocation2 entry not found: #{id}")
        end

      _ ->
        reply(state, "Usage: /c teleport location <worldLocation2Id>")
    end
  end

  defp teleport(["transmat"], state) do
    faction_id = faction_id(state)
    world_id = state.session_data[:world_id]

    terminals =
      BindPoint.all()
      |> Map.values()
      |> Enum.filter(&(&1.world_id == world_id and BindPoint.faction_allowed?(&1, faction_id)))
      |> Enum.sort_by(& &1.name)
      |> Enum.take(20)

    case terminals do
      [] ->
        reply(state, "No Transmat Terminals here.")

      terminals ->
        reply(state, "Transmat Terminals here: " <> Enum.map_join(terminals, ", ", & &1.name))
    end
  end

  defp teleport(["transmat" | rest], state) do
    name = Enum.join(rest, " ")

    case BindPoint.find_by_name(name, faction_id(state)) do
      {:ok, terminal} -> start_teleport(state, BindPoint.arrival(terminal))
      {:several, terminals} -> reply(state, several_message(terminals))
      :none -> reply(state, "No Transmat Terminal called #{name}.")
    end
  end

  defp teleport([form | _] = args, state) when form in ["npc", "quest", "next", "challenge"] do
    case TeleportShortcuts.run(args, state.session_data) do
      {:say, lines, session} ->
        {Enum.flat_map(lines, &system/1), %{state | session_data: session}}

      {:go, location, text, session} ->
        start_teleport(%{state | session_data: session}, location, text)
    end
  end

  defp teleport(["name" | _], state),
    do: reply(state, "/c teleport name isn't supported yet; use /c teleport location <id>.")

  defp teleport(_args, state) do
    reply(
      state,
      "Usage: /c teleport coordinates <x> <y> <z> [worldId] | /c teleport location <worldLocation2Id> | " <>
        "/c teleport transmat <name> | /c tp npc <name or id> | /c tp quest <id or title words> | /c tp next [id or title words] | /c tp challenge <id or title words>"
    )
  end

  defp several_message(terminals) do
    shown = terminals |> Enum.take(5) |> Enum.map_join(", ", & &1.name)
    more = length(terminals) - 5

    if more > 0 do
      "Several terminals match: #{shown} (and #{more} more). Be more specific."
    else
      "Several terminals match: #{shown}. Be more specific."
    end
  end

  defp faction_id(state) do
    case state.session_data[:character] do
      %{faction_id: faction_id} -> faction_id
      _ -> 0
    end
  end

  # `arrived`: the reply to add once the teleport has started (the shortcuts say where they took the player).
  defp start_teleport(state, location, arrived \\ nil) do
    case GmActions.teleport(state, location) do
      {:ok, packets, state} ->
        {packets ++ if(arrived, do: system(arrived), else: []), state}

      {:error, reason, packets, state} ->
        case GmActions.teleport_refusal(reason, location) do
          nil -> {packets, state}
          text -> {packets ++ system(text), state}
        end
    end
  end

  defp world_arg([], state) do
    case get_in(state.session_data, [:spawn_location, :world_id]) || state.session_data[:world_id] do
      nil -> :error
      world_id -> {:ok, world_id}
    end
  end

  defp world_arg([world_id], _state) do
    case Integer.parse(world_id) do
      {id, ""} when id >= 0 -> {:ok, id}
      _ -> :error
    end
  end

  defp world_arg(_, _state), do: :error

  defp floats(strings) do
    Enum.reduce_while(strings, {:ok, []}, fn s, {:ok, acc} ->
      case Float.parse(s) do
        {f, ""} -> {:cont, {:ok, acc ++ [f]}}
        _ -> {:halt, :error}
      end
    end)
  end

  # -- helpers -----------------------------------------------------------------

  # Which server instance answers, before the help text: "Server: Testing (realm 2). " (none on a
  # server without an instance label, the development server).
  defp server_line do
    case BezgelorCore.Realm.label() do
      nil -> ""
      _ -> "Server: #{BezgelorCore.Realm.describe()} (realm #{BezgelorCore.Realm.id()}). "
    end
  end

  defp gm_switch?, do: Application.get_env(:bezgelor_world, :gm_commands_for_all, false) == true

  defp has_permission?(account_id, key) when is_integer(account_id) do
    Authorization.has_permission?(account_id, key)
  rescue
    _ -> false
  end

  defp has_permission?(_, _), do: false

  defp tester?(parts, state) do
    CommandPermissions.tester_form?(parts) and
      has_permission?(state.session_data[:account_id], CommandPermissions.tester_key())
  end

  defp reply(state, text), do: {system(text), state}

  defp system(text), do: [{:server_chat, encode(ServerChat.system(text))}]

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
