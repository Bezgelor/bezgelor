defmodule BezgelorWorld.Social.Whisper do
  @moduledoc """
  Whispers (NexusForever's ChatWhisperRequestHandler) and account whispers.

  Runs in the sender's connection process and reads ETS only. What happens to
  a `/w Name text`:

    1. The text is checked (empty, too long), the sender's mute (an
       administrator's `Social.Moderation` mute: ServerChatResult `GMMuted`),
       and a rate limit (`:whisper_throttle`, 10 per 5 seconds).
    2. The recipient is found among the online characters of the realm. If it
       isn't online, is the sender, or has made itself invisible without having
       the sender as a friend, the sender gets ServerChatWhisperFail and the
       client prints "<name> can't be reached". The faction plays no part: an
       Exile and a Dominion character can whisper each other, on every world
       (NexusForever refuses it; players group and mail across factions, so
       here whispers cross too).
    3. If the recipient ignores the sender the whisper is dropped without a
       word: the sender gets the usual ServerChatAccept, so an ignore can't be
       told from a whisper that arrived (designed; NexusForever has no ignore
       checks). The ignore itself is the recipient's `Social.Friends` list.
    4. Otherwise the recipient gets a ServerChat (type Whisper, or Account
       Whisper) and the sender ServerChatAccept, which makes its client show
       "To <recipient>: ...". If the recipient is away or busy and set an
       auto-response message (`Social.Friends`), the sender also gets that as a
       ServerChat with the auto-response bit, from the recipient.

  An account whisper (`IsAccountWhisper`) goes to a character of an account
  friend; it is refused unless the two accounts are account friends. The
  client names the friend by its account display name (the name its account
  friend list carries), so that name is looked up among the sender's account
  friends first; then a character's name finds the account friend it belongs to.
  """

  alias BezgelorDb.AccountFriends
  alias BezgelorProtocol.Packets.World.Chat.{ServerChat, ServerChatAccept}
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Config, Friends, Moderation, Presence, RateLimit}

  require Logger

  @whisper 6
  @account_whisper 34
  @invalid_message_text 17
  @throttled 6

  @doc """
  Send a whisper from `sender` (a Presence record). `params` has `:to_name`,
  `:to_realm`, `:message`, `:formats`, `:chat_message_id`, `:account_whisper`.
  Returns the packets for the sender.
  """
  @spec send_whisper(map(), map()) :: [struct()]
  def send_whisper(sender, params) do
    type = if params.account_whisper, do: @account_whisper, else: @whisper
    message_id = params.chat_message_id

    result = fn code ->
      [%P.Result{channel_id: type, chat_id: 0, result: code, chat_message_id: message_id}]
    end

    cond do
      invalid_text?(params.message) ->
        Logger.warning("[Whisper] #{sender.name}: invalid text")
        result.(@invalid_message_text)

      match?({:muted, _}, Moderation.check(sender.character_id, sender.account_id)) ->
        {:muted, mute} = Moderation.check(sender.character_id, sender.account_id)
        Logger.warning("[Whisper] #{sender.name} is muted")
        Moderation.refusal(sender.character_id, type, 0, message_id, mute)

      match?({:shadow, _}, Moderation.check(sender.character_id, sender.account_id)) ->
        route(sender, params, type, true)

      not RateLimit.allow?({:whisper, sender.character_id}, Config.get(:whisper_throttle)) ->
        Logger.warning("[Whisper] #{sender.name} is throttled")
        result.(@throttled)

      true ->
        route(sender, params, type, false)
    end
  end

  # `shadow?`: the sender is shadow-muted. A recipient who can't be reached fails as ever (that
  # says nothing of the mute); one who can is not sent the line, and the sender is answered as
  # for a delivered whisper.
  defp route(sender, params, type, shadow?) do
    case recipient(sender, params, type) do
      {:ok, recipient} when shadow? ->
        shadow_deliver(sender, recipient, params, type)

      {:ok, recipient} ->
        deliver(sender, recipient, params, type)

      {:error, reason} ->
        # Info, not debug: production counts failed whispers by reason from the log (names only).
        Logger.info("[Whisper] failed reason=#{reason} from=#{sender.name} to=#{params.to_name}")
        Social.telemetry(:whisper_failed, %{count: 1}, %{reason: reason})

        [
          %P.WhisperFail{
            recipient: params.to_name,
            account_whisper: params.account_whisper,
            chat_message_id: params.chat_message_id
          }
        ]
    end
  end

  defp recipient(sender, params, type) do
    found = locate(sender, params, type)

    cond do
      found == nil ->
        {:error, :offline}

      params.to_realm not in [nil, ""] and not our_realm?(params.to_realm) ->
        {:error, :other_realm}

      found.character_id == sender.character_id ->
        {:error, :self}

      found.presence == 3 and not Friends.friend?(found.character_id, sender.character_id) ->
        {:error, :invisible}

      true ->
        check_account(sender, found, type)
    end
  end

  # A character whisper names a character. An account whisper names the friend's account display
  # name: the account friend list carries it, and ContextMenuPlayer.lua passes that name on. So
  # for an account whisper the name is looked up among the sender's account friends first and
  # answered by one of that account's online characters. A name that is no friend's display name is
  # looked up among the friends' characters: a friend without a nickname shows a character's name,
  # and the client keeps the one it got at login when another character has become the highest or
  # that one was deleted.
  defp locate(_sender, params, @whisper), do: Presence.get_by_name(params.to_name)

  defp locate(sender, params, @account_whisper) do
    with account_id when is_integer(account_id) <-
           AccountFriends.friend_by_display_name(sender.account_id, params.to_name) ||
             AccountFriends.friend_by_character_name(sender.account_id, params.to_name),
         %{} = character <- friend_character(account_id, params.to_name) do
      character
    else
      _ -> Presence.get_by_name(params.to_name)
    end
  end

  # One of an account friend's online characters: the one the whisper names when the account has
  # it online, else a reachable (not invisible) one, so a whisper finds the friend while any of
  # its characters can take it.
  defp friend_character(account_id, name) do
    case Presence.by_account(account_id) do
      [] ->
        nil

      online ->
        name = String.downcase(name)

        Enum.find(online, &(String.downcase(&1.name) == name)) ||
          Enum.find(online, &(&1.presence != 3)) || hd(online)
    end
  end

  defp check_account(_sender, recipient, @whisper), do: {:ok, recipient}

  defp check_account(sender, recipient, @account_whisper) do
    if AccountFriends.friendship_id(sender.account_id, recipient.account_id),
      do: {:ok, recipient},
      else: {:error, :not_account_friend}
  end

  defp deliver(sender, recipient, params, type) do
    ignored? =
      Friends.ignores?(recipient.character_id, sender.character_id) or
        (recipient.ignore_strangers and type == @account_whisper)

    unless ignored? do
      Social.send_to_connection(recipient.connection, %ServerChat{
        channel_type: type,
        gm: sender[:gm] || false,
        from_realm_id: Social.realm_id(),
        from_id: sender.character_id,
        from_name: sender.name,
        presence_state: sender[:presence] || 0,
        text: params.message,
        formats: params.formats
      })

      auto_response(sender, recipient, type)
    end

    Moderation.log(%{
      channel_type: type,
      sender: sender,
      recipient: recipient,
      text: params.message,
      gm: sender[:gm] || false
    })

    Logger.debug("[Whisper] #{sender.name} to #{recipient.name}#{if ignored?, do: " (ignored)", else: ""}")
    Social.telemetry(:whisper, %{count: 1}, %{ignored: ignored?})

    # A whisper is a chat.message to a character on the event stream (never the text).
    Bezgelor.Events.emit(:chat_message, %{
      character_id: sender.character_id,
      account_id: sender[:account_id],
      channel: type,
      length: String.length(params.message || ""),
      recipient_kind: :character,
      participant_character_ids: [recipient.character_id],
      recipient_character_id: recipient.character_id,
      ignored: ignored?
    })

    [
      %ServerChatAccept{
        chat_message_id: params.chat_message_id,
        gm: sender[:gm] || false,
        sender_name: recipient.name,
        unit_id: sender[:guid] || 0
      }
    ]
  end

  defp shadow_deliver(sender, recipient, params, type) do
    auto_response(sender, recipient, type)

    Moderation.shadow_log(%{
      channel_type: type,
      sender: sender,
      recipient: recipient,
      text: params.message,
      gm: sender[:gm] || false
    })

    Logger.debug("[Whisper] #{sender.name} to #{recipient.name} (shadowed)")

    [
      %ServerChatAccept{
        chat_message_id: params.chat_message_id,
        gm: sender[:gm] || false,
        sender_name: recipient.name,
        unit_id: sender[:guid] || 0
      }
    ]
  end

  # An away or busy recipient answers with the message it set.
  defp auto_response(sender, recipient, type) do
    message =
      case recipient.presence do
        1 -> recipient.away_message
        2 -> recipient.busy_message
        _ -> nil
      end

    if message not in [nil, ""] do
      Social.send_to_connection(sender.connection, %ServerChat{
        channel_type: type,
        auto_response: true,
        from_realm_id: Social.realm_id(),
        from_id: recipient.character_id,
        from_name: recipient.name,
        presence_state: recipient.presence,
        text: message
      })
    end
  end

  defp invalid_text?(text),
    do: String.trim(text) == "" or String.length(text) > Config.get(:max_text_length)

  # One realm: its name is the realm name from the config, or any name when none is set.
  defp our_realm?(realm_name) do
    case Application.get_env(:bezgelor_world, :realm_name) do
      nil -> true
      name -> String.downcase(name) == String.downcase(realm_name)
    end
  end
end
