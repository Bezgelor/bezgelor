defmodule BezgelorWorld.Handler.FieldKitHandler do
  @moduledoc """
  The ICComm messages (docs/research/2026-10-22-addon-channel.md), where the Field Kit addon's
  channel arrives (`BezgelorWorld.FieldKit`, docs/design/field-kit.md).

    * `FieldKitHandler.Join` - ClientICCommChannelJoin. The Field Kit's channel (a Global channel
      named `BezgelorFieldKit`) is opened: ServerICCommChannelJoin with a channel id of this player's
      own, kept in the session as `:field_kit` (the same id again when the addon rejoins, after a
      `/reloadui`), and the connection registered for pushes. The reply is sent again after 1, 3
      and 8 seconds until the client sends its first message on the channel (the client sends the
      join once per session, so a reply it did not take would never be asked for again).
    * A **Group** channel (type 2) of any name (5 to 64 characters) is opened for a player in a group,
      with an id made from its name (so every member's client has the same id), and refused with
      `NoGroup` otherwise. A message on it is relayed to the sender's group members as they are when it
      is sent, with the sender's name: the addon-to-addon channel addons use to talk to their group
      (Eldan UI sends its interrupt cooldowns). A member whose client has not joined the channel answers
      ClientICCommChannelNotJoined and drops it.
    * The group finder's Global channel `BezgelorLFG` (`BezgelorWorld.Matching.Board`) is opened for any
      player: a message on it asks how many players are queued, and is answered to that player only.
    * Any other channel is refused with `BadName`: nothing else is relayed between players.
    * `FieldKitHandler.Message` - ClientICCommMessage. On the player's Field Kit channel: one JSON
      request (`BezgelorWorld.FieldKit.Protocol`), answered by `BezgelorWorld.FieldKit.Requests`
      with ServerICCommDirectedMessage to this player only. Every message is acknowledged with
      ServerICCommMessageResult (`Sent`, `Throttled`, or `NotInChannel` for another id). A Field
      Kit channel id this server handed out on an earlier connection (the client kept the channel
      and sent no join) is taken up again for the connection's character.
    * `FieldKitHandler.NotJoined` - ClientICCommChannelNotJoined: the client no longer has the
      channel (the addon was turned off and the UI reloaded): the session forgets it.

  A player may send at most 30 requests in 10 seconds (10 on the group finder's channel); more are
  answered `throttled`. The window is kept per connection in a session key of its own
  (`:field_kit_limits`), which a join, a channel taken up again and ClientICCommChannelNotJoined leave
  alone, so closing and reopening the channel does not start it afresh. Joins of the Field Kit's channel
  are limited too, to 5 in 10 seconds (more are ignored), and the join reply's resends are scheduled once
  per channel, not once per join.
  """

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ICComm

  alias BezgelorProtocol.Packets.World.ICComm.{
    ClientChannelJoin,
    ClientChannelNotJoined,
    ClientMessage,
    ServerChannelJoin,
    ServerChannelJoinResult,
    ServerMessageResult
  }

  alias BezgelorWorld.FieldKit
  alias BezgelorWorld.FieldKit.{Protocol, Requests}
  alias BezgelorWorld.Matching.Board

  require Logger

  @key :field_kit
  # The request window (bez-vxk1). Not in `@key`: a join, an adoption and NotJoined replace or drop
  # that map, and a window kept there started afresh with each of them (29 requests, NotJoined,
  # repeat: never throttled). Per connection like the rest of the session: a character switch on the
  # same connection keeps it, which costs the next character at most the rest of one window.
  @limits_key :field_kit_limits
  @window_ms 10_000
  @max_per_window 30
  # Joins of the Field Kit's channel per @window_ms. The client sends one per session (two or three
  # with /reloadui and a character switch); each schedules the reply's resends, so a client sending
  # joins in a loop would otherwise start three timers and processes for every one.
  @max_joins_per_window 5
  # The channel ids the server hands out: "FK" in the top bytes, so they are easy to spot in a log.
  @id_tag 0x464B_0000_0000_0000
  # Group channels: "GC" in the top bytes, the rest a hash of the name.
  @group_tag 0x4743_0000_0000_0000
  @max_group_message 1_024
  # Questions to the group finder per @window_ms: an open window asks every 10 seconds.
  @max_board_per_window 10

  defmodule Join do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state), do: BezgelorWorld.Handler.FieldKitHandler.join(payload, state)
  end

  defmodule Message do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state), do: BezgelorWorld.Handler.FieldKitHandler.message(payload, state)
  end

  defmodule NotJoined do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state),
      do: BezgelorWorld.Handler.FieldKitHandler.not_joined(payload, state)
  end

  # -- join -----------------------------------------------------------------------------------

  @doc false
  def join(payload, state) do
    case ClientChannelJoin.read(PacketReader.new(payload)) do
      {:ok, %ClientChannelJoin{} = join, _reader} ->
        do_join(join, state)

      {:error, reason} ->
        Logger.warning(
          "[FieldKit] ClientICCommChannelJoin refused: cannot read it (#{inspect(reason)})"
        )

        {:ok, state}
    end
  end

  defp do_join(%ClientChannelJoin{name: name, type: type} = join, state) do
    global = ICComm.channel_type(:global)
    character_id = state.session_data[:character_id]

    cond do
      type == ICComm.channel_type(:group) ->
        join_group_channel(join, character_id, state)

      name == Board.channel_name() and type == global and is_integer(character_id) ->
        joined = %ServerChannelJoin{type: type, channel_id: Board.channel_id(), name: name}
        {:reply_world_encrypted, :server_ic_comm_channel_join, encode(joined), state}

      name != FieldKit.channel_name() or type != global ->
        Logger.debug(
          "[FieldKit] ICComm channel #{inspect(join.name)} (type #{type}) refused: not relayed"
        )

        result = %ServerChannelJoinResult{
          type: type,
          result: ICComm.join_result(:bad_name),
          name: name
        }

        {:reply_world_encrypted, :server_ic_comm_channel_join_result, encode(result), state}

      not is_integer(character_id) ->
        {:ok, state}

      true ->
        now = System.monotonic_time(:millisecond)
        limits = state.session_data[@limits_key] || %{}

        case allow(limits[:joins], now, @max_joins_per_window) do
          {:ok, window} ->
            state = put_limits(state, Map.put(limits, :joins, window))
            open_channel(state, global, name, character_id, now)

          :throttled ->
            Logger.debug("[FieldKit] join ignored for character #{character_id}: too many joins")
            {:ok, state}
        end
    end
  end

  defp join_group_channel(%ClientChannelJoin{name: name, type: type}, character_id, state) do
    {result, packet} =
      cond do
        String.length(name) not in 5..64 ->
          {:bad_name, nil}

        not is_integer(character_id) or BezgelorWorld.Group.Manager.members(character_id) == [] ->
          {:no_group, nil}

        true ->
          {:join, %ServerChannelJoin{type: type, channel_id: group_channel_id(name), name: name}}
      end

    Logger.debug(
      "[ICComm] group channel #{inspect(name)} for character #{character_id}: #{result}"
    )

    case packet do
      nil ->
        refusal = %ServerChannelJoinResult{
          type: type,
          result: ICComm.join_result(result),
          name: name
        }

        {:reply_world_encrypted, :server_ic_comm_channel_join_result, encode(refusal), state}

      packet ->
        {:reply_world_encrypted, :server_ic_comm_channel_join, encode(packet), state}
    end
  end

  @doc false
  def group_channel_id(name),
    do: Bitwise.bor(@group_tag, :erlang.phash2(name, 0xFFFF_FFFF))

  defp group_channel?(channel_id),
    do: Bitwise.band(channel_id, 0xFFFF_0000_0000_0000) == @group_tag

  defp open_channel(state, global, name, character_id, now) do
    channel_id =
      case state.session_data[@key] do
        %{channel_id: id} -> id
        _ -> new_channel_id()
      end

    open =
      (state.session_data[@key] || %{})
      |> Map.delete(:spoken)
      |> Map.merge(%{channel_id: channel_id, opened_at: System.system_time(:second)})

    state = put_in(state.session_data[@key], open)
    FieldKit.register(character_id)
    Logger.debug("[FieldKit] channel open for character #{character_id} (#{channel_id})")

    joined = %ServerChannelJoin{type: global, channel_id: channel_id, name: name}
    payload = encode(joined)
    state = schedule_resends(state, channel_id, payload, now)
    {:reply_world_encrypted, :server_ic_comm_channel_join, payload, state}
  end

  # The client sends the join once per session (0x140631010), so the reply is the only chance. The
  # client's handler (0x140630930) ignores a reply it cannot match to a pending channel and says
  # nothing, and the server cannot see whether the client took it. The reply is therefore sent
  # again, unchanged, after 1, 3 and 8 seconds, until the first ClientICCommMessage shows the
  # client holds the channel. (Sending it again is harmless to the client: the handler stores the
  # same id and runs the join-result callback again, which the add-on ignores while its hello is on
  # its way. Whether any reply was ever lost is not established; see bez-9l2w.)
  @resend_after_ms [1_000, 3_000, 8_000]

  # Only when none are pending for this channel: a rejoin while they are (the same id) has them
  # already, and each would add three timers and processes. The session keeps which channel has
  # resends pending and until when (`:field_kit_limits`, `:resends`).
  defp schedule_resends(state, channel_id, payload, now) do
    limits = state.session_data[@limits_key] || %{}

    case limits[:resends] do
      {^channel_id, until} when until > now ->
        state

      _ ->
        connection = self()

        Enum.each(@resend_after_ms, fn delay ->
          # Runs in the connection's own process (Connection `:run`), serialised with its messages.
          fun = fn state -> {:ok, resend(state, channel_id, payload), state} end
          Process.send_after(connection, {:run, spawn(fn -> :ok end), make_ref(), fun}, delay)
        end)

        until = now + Enum.max(@resend_after_ms)
        put_limits(state, Map.put(limits, :resends, {channel_id, until}))
    end
  end

  defp put_limits(state, limits),
    do: %{state | session_data: Map.put(state.session_data, @limits_key, limits)}

  @doc false
  # The packets to send again: the join reply, while this connection's channel is open and the
  # client has not yet sent a message on it.
  def resend(state, channel_id, payload) do
    case state.session_data[@key] do
      %{channel_id: ^channel_id} = open when not is_map_key(open, :spoken) ->
        Logger.debug(
          "[FieldKit] join reply sent again for channel #{channel_id} (no message yet)"
        )

        [{:server_ic_comm_channel_join, payload}]

      _ ->
        []
    end
  end

  defp new_channel_id,
    do:
      Bitwise.bor(
        @id_tag,
        Bitwise.band(System.unique_integer([:positive, :monotonic]), 0xFFFF_FFFF_FFFF)
      )

  # -- messages -------------------------------------------------------------------------------

  @doc false
  def message(payload, state) do
    case ClientMessage.read(PacketReader.new(payload)) do
      {:ok, %ClientMessage{} = message, _reader} ->
        do_message(message, state)

      {:error, reason} ->
        Logger.warning(
          "[FieldKit] ClientICCommMessage refused: cannot read it (#{inspect(reason)})"
        )

        {:ok, state}
    end
  end

  defp do_message(%ClientMessage{channel_id: channel_id} = message, state) do
    cond do
      group_channel?(channel_id) -> relay_group(message, state)
      channel_id == Board.channel_id() -> board_message(message, state)
      true -> field_kit_message(message, adopt(channel_id, state))
    end
  end

  # The group finder's channel: the same id for everyone, so nothing is kept but the request window.
  defp board_message(%ClientMessage{channel_id: channel_id} = message, state) do
    now = System.monotonic_time(:millisecond)
    limits = state.session_data[@limits_key] || %{}

    with {:character, true} <- {:character, is_integer(state.session_data[:character_id])},
         {:ok, window} <- allow(limits[:board], now, @max_board_per_window) do
      packets =
        case FieldKit.directed(channel_id, Board.answer(message.message)) do
          {:ok, packet} -> [packet]
          :error -> []
        end

      {:reply_multi_world_encrypted, [message_result(message, :sent) | packets],
       put_limits(state, Map.put(limits, :board, window))}
    else
      {:character, false} ->
        {:reply_multi_world_encrypted, [message_result(message, :not_in_channel)], state}

      :throttled ->
        throttled(message, state)
    end
  end

  defp message_result(%ClientMessage{} = message, result) do
    {:server_ic_comm_message_result,
     encode(%ServerMessageResult{
       channel_id: message.channel_id,
       message_id: message.message_id,
       result: ICComm.message_result(result)
     })}
  end

  # The same request window as the Field Kit's (its own count), so a client cannot flood its group.
  defp relay_group(%ClientMessage{channel_id: channel_id} = message, state) do
    character_id = state.session_data[:character_id]
    now = System.monotonic_time(:millisecond)
    limits = state.session_data[@limits_key] || %{}

    {result, state} =
      cond do
        not is_integer(character_id) ->
          {:not_in_channel, state}

        byte_size(message.message) > @max_group_message ->
          {:invalid_text, state}

        true ->
          case allow(limits[:group], now, @max_per_window) do
            {:ok, window} ->
              relay = %BezgelorProtocol.Packets.World.ICComm.ServerDirectedMessage{
                channel_id: channel_id,
                message: message.message,
                sender: state.session_data[:character_name] || ""
              }

              for cid <- BezgelorWorld.Group.Manager.members(character_id),
                  cid != character_id,
                  do: BezgelorWorld.Account.Delivery.push_to_character(cid, [relay])

              {:sent, put_limits(state, Map.put(limits, :group, window))}

            :throttled ->
              {:throttled, state}
          end
      end

    reply = %ServerMessageResult{
      channel_id: channel_id,
      message_id: message.message_id,
      result: ICComm.message_result(result)
    }

    {:reply_world_encrypted, :server_ic_comm_message_result, encode(reply), state}
  end

  defp field_kit_message(%ClientMessage{channel_id: channel_id} = message, state) do
    case state.session_data[@key] do
      %{channel_id: ^channel_id} = open ->
        now = System.monotonic_time(:millisecond)
        limits = state.session_data[@limits_key] || %{}

        case allow(limits[:requests], now, @max_per_window) do
          {:ok, window} ->
            session =
              state.session_data
              |> Map.put(@key, Map.put(open, :spoken, true))
              |> Map.put(@limits_key, Map.put(limits, :requests, window))

            state = %{state | session_data: session}

            answer(message, state)

          :throttled ->
            throttled(message, state)
        end

      _ ->
        result = %ServerMessageResult{
          channel_id: channel_id,
          message_id: message.message_id,
          result: ICComm.message_result(:not_in_channel)
        }

        {:reply_world_encrypted, :server_ic_comm_message_result, encode(result), state}
    end
  end

  defp answer(%ClientMessage{channel_id: channel_id} = message, state) do
    {messages, packets, state} =
      case Protocol.decode(message.message) do
        {:ok, request} ->
          Logger.debug(
            "[FieldKit] #{inspect(request.op)} (#{request.id}) from character #{state.session_data[:character_id]}"
          )

          Requests.handle(request, state)

        {:error, id, code, text, extra} ->
          {[Protocol.error(id, code, text, extra)], [], state}
      end

    sent = %ServerMessageResult{
      channel_id: channel_id,
      message_id: message.message_id,
      result: ICComm.message_result(:sent)
    }

    replies =
      Enum.flat_map(messages, fn text ->
        case FieldKit.directed(channel_id, text) do
          {:ok, packet} -> [packet]
          :error -> []
        end
      end)

    {:reply_multi_world_encrypted,
     [{:server_ic_comm_message_result, encode(sent)} | replies] ++ packets, state}
  end

  defp throttled(%ClientMessage{channel_id: channel_id} = message, state) do
    id =
      case Protocol.decode(message.message) do
        {:ok, %{id: id}} -> id
        {:error, id, _, _, _} -> id
      end

    result = %ServerMessageResult{
      channel_id: channel_id,
      message_id: message.message_id,
      result: ICComm.message_result(:throttled)
    }

    error = Protocol.error(id, "throttled", "Too many requests; wait a few seconds.", %{})

    packets =
      case FieldKit.directed(channel_id, error) do
        {:ok, packet} -> [packet]
        :error -> []
      end

    {:reply_multi_world_encrypted, [{:server_ic_comm_message_result, encode(result)} | packets],
     state}
  end

  # The client keeps a channel it joined, and the flag that says it is open (0x140631010 sends the
  # join only the first time a name and type are joined; the channel outlives a /reloadui). Should
  # it also outlive a character switch (not traced; the owner's log shows sessions after a switch
  # with no join at all), the add-on speaks on a Field Kit channel this connection never opened.
  # The id is one this server handed out (its tag) and answers go to this connection only, so the
  # channel is opened again for this character instead of the message being refused.
  defp adopt(channel_id, state) do
    character_id = state.session_data[:character_id]

    if state.session_data[@key] == nil and is_integer(character_id) and
         Bitwise.band(channel_id, 0xFFFF_0000_0000_0000) == @id_tag do
      FieldKit.register(character_id)

      Logger.debug(
        "[FieldKit] channel #{channel_id} taken up again for character #{character_id} (no join on this connection)"
      )

      put_in(state.session_data[@key], %{
        channel_id: channel_id,
        opened_at: System.system_time(:second)
      })
    else
      state
    end
  end

  # A fixed window: at most `max` per @window_ms.
  defp allow(nil, now, _max), do: {:ok, {now, 1}}
  defp allow({start, _count}, now, _max) when now - start >= @window_ms, do: {:ok, {now, 1}}
  defp allow({start, count}, _now, max) when count < max, do: {:ok, {start, count + 1}}
  defp allow(_window, _now, _max), do: :throttled

  # -- not joined -----------------------------------------------------------------------------

  @doc false
  def not_joined(payload, state) do
    case ClientChannelNotJoined.read(PacketReader.new(payload)) do
      {:ok, %ClientChannelNotJoined{channel_id: channel_id}, _reader} ->
        case state.session_data[@key] do
          %{channel_id: ^channel_id} ->
            Logger.debug("[FieldKit] the client closed channel #{channel_id}")
            {:ok, %{state | session_data: Map.delete(state.session_data, @key)}}

          _ ->
            {:ok, state}
        end

      {:error, _reason} ->
        {:ok, state}
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
