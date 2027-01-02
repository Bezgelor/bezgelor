defmodule BezgelorWorld.Social.Chat do
  @moduledoc """
  Server-side chat channels (NexusForever's ChatServer, in process).

  Which channels there are, and how the client learns of them (decompiled
  client; ChatChannel.tbl flags):

  | Channel | Scope | Notes |
  |---|---|---|
  | Say, Yell, Emote | within 155 units | not server-side; handled by the zone |
  | Whisper, Account whisper | one player | `Social.Whisper` |
  | Party | the group | `Group.Manager` |
  | **Zone** (9) | the speaker's zone; in an instance, all of it | `Social.ZoneHooks`; server-side channel, one per world: joined on entering it |
  | **Trade** (11), **Nexus** (33) | the whole realm | server-side: joined on login |
  | **Custom** (18) | members | created by `/join name [password]`, persisted |

  The client only shows a server-side channel after ServerChatJoin, only
  accepts lines for it that carry its chat id, and names the zone-flagged
  channels (Zone, Trade, Nexus) after the current zone it was told about with
  ServerChatZoneChange (flag 0x400 in ChatChannel.tbl). NexusForever
  implements Trade, Nexus and custom channels; zone chat is added here.

  Custom channels follow `Chat.Core` (owner, moderators, mutes, password) and
  are stored in the database with their members, so they survive logout and
  restarts. Trade and Nexus have no member list: everyone online is in them.

  Sending a line (`send_text/5`) runs in the sender's process and reads the
  ETS mirror; only changes to channels go through this process.
  """

  use GenServer

  alias BezgelorDb.ChatChannels
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.LogPlayer
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Config, Presence, Tables}
  alias BezgelorWorld.Social.Chat.Core
  alias BezgelorWorld.Social.Friends

  require Logger

  @custom 18
  @zone 9
  @trade 11
  @nexus 33
  # Chat ids of zone channels: far above the database ids of the others.
  @zone_base 1_000_000_000_000

  @doc "The chat id of the zone channel of a world."
  @spec zone_chat_id(non_neg_integer()) :: non_neg_integer()
  def zone_chat_id(world_id), do: @zone_base + world_id

  ## Reading (ETS)

  @doc "A custom channel as the sender path sees it: `%{type, name, members: %{cid => flags}}`."
  @spec view(non_neg_integer()) :: map() | nil
  def view(chat_id) do
    case :ets.lookup(Tables.table(:channel_members), chat_id) do
      [{_, view}] -> view
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "The chat id of the Trade or Nexus channel."
  @spec realm_channel(:trade | :nexus) :: non_neg_integer() | nil
  def realm_channel(kind) do
    case :ets.lookup(Tables.table(:channel_members), {:realm, kind}) do
      [{_, id}] -> id
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "All custom channels with their members' flags (portal)."
  @spec channels() :: [map()]
  def channels do
    for {id, %{type: @custom} = view} <- :ets.tab2list(Tables.table(:channel_members)),
        is_integer(id),
        do: Map.put(view, :id, id)
  rescue
    ArgumentError -> []
  end

  @doc "The chat ids of the custom channels a character is in."
  @spec channels_of(non_neg_integer()) :: [non_neg_integer()]
  def channels_of(character_id) do
    case :ets.lookup(Tables.table(:character_channels), character_id) do
      [{_, ids}] -> ids
      [] -> []
    end
  rescue
    ArgumentError -> []
  end

  ## Sending a line

  @doc """
  Send `text` from `sender` (a Presence record) to the channel
  (`type`, `chat_id`) as ClientChat does. Returns `:ok` (recipients got it) or
  `{:error, result}` (a `Chat.Core` result atom). Muting by an administrator
  is checked by the caller (`Social.Moderation`).
  """
  @spec send_text(map(), non_neg_integer(), non_neg_integer(), String.t(), list()) ::
          :ok | {:error, atom()}
  def send_text(sender, @custom, chat_id, text, formats) do
    case view(chat_id) do
      %{type: @custom, members: members} = view ->
        case Map.fetch(members, sender.character_id) do
          :error ->
            {:error, :not_member}

          {:ok, flags} ->
            if Bitwise.band(flags, Core.muted_flag()) != 0 do
              {:error, :no_speaking}
            else
              recipients = for {cid, _} <- members, cid != sender.character_id, do: cid
              deliver(sender, recipients, @custom, chat_id, text, formats)
              log(sender, @custom, chat_id, view.name, text)
              :ok
            end
        end

      _ ->
        {:error, :doesnt_exist}
    end
  end

  def send_text(sender, type, chat_id, text, formats) when type in [@trade, @nexus] do
    kind = if type == @trade, do: :trade, else: :nexus

    case realm_channel(kind) do
      ^chat_id when chat_id != nil ->
        recipients = for %{character_id: cid} <- Presence.all(), cid != sender.character_id, do: cid
        deliver(sender, recipients, type, chat_id, text, formats)
        log(sender, type, chat_id, Atom.to_string(kind), text)
        :ok

      _ ->
        {:error, :doesnt_exist}
    end
  end

  # Guild, Guild Officer, Society (circle), War Party, War Party Officer, Community
  def send_text(sender, type, chat_id, text, formats) when type in [15, 16, 17, 29, 30, 47],
    do: BezgelorWorld.Guild.Chat.send_text(sender, type, chat_id, text, formats)

  def send_text(_sender, _type, _chat_id, _text, _formats), do: {:error, :doesnt_exist}

  # Encode once per cross-faction variant; skip players who ignore the sender.
  defp deliver(sender, recipients, type, chat_id, text, formats) do
    line = fn cross? ->
      Social.encode(%ServerChat{
        channel_type: type,
        chat_id: chat_id,
        gm: sender[:gm] || false,
        from_realm_id: Social.realm_id(),
        from_id: sender.character_id,
        from_name: sender.name,
        presence_state: sender[:presence] || 0,
        text: text,
        formats: formats,
        cross_faction: cross?
      })
    end

    same = line.(false)
    cross = line.(true)

    for cid <- recipients,
        %{connection: pid, faction: faction} <- [Presence.get(cid)],
        is_pid(pid),
        not Friends.ignores?(cid, sender.character_id) do
      payload = if faction == sender.faction, do: same, else: cross
      Social.send_encoded(pid, {:server_chat, payload})
    end

    :ok
  end

  defp log(sender, type, chat_id, channel_name, text) do
    BezgelorWorld.Social.Moderation.log(%{
      channel_type: type,
      chat_id: chat_id,
      channel_name: channel_name,
      sender: sender,
      text: text,
      gm: sender[:gm] || false
    })
  end

  ## Requests (casts)

  def join(cid, type, name, password, order), do: cast({:join, cid, type, name, password, order})
  def leave(cid, chat_id), do: cast({:request, cid, :leave, [chat_id]})
  def list(cid, chat_id), do: cast({:request, cid, :list, [chat_id]})
  def kick(cid, chat_id, name), do: cast({:request, cid, :kick, [chat_id, name]})
  def owner(cid, chat_id, name), do: cast({:request, cid, :pass_owner, [chat_id, name]})

  def moderator(cid, chat_id, name, set?),
    do: cast({:request, cid, :set_moderator, [chat_id, name, set?]})

  def mute(cid, chat_id, name, set?), do: cast({:request, cid, :set_muted, [chat_id, name, set?]})
  def password(cid, chat_id, password), do: cast({:request, cid, :set_password, [chat_id, password]})

  @doc "Delete a custom channel (portal): its members are told they left."
  def close(chat_id), do: cast({:close, chat_id})

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  @doc "Forget the in-memory channels and load them again from the database (tests)."
  def reload, do: GenServer.call(__MODULE__, :reload, 15_000)

  defp cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  ## Process

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts),
    do: {:ok, %{core: Core.new(), realm: %{trade: nil, nexus: nil}, loaded?: false}, {:continue, :load}}

  @impl true
  def handle_continue(:load, state), do: {:noreply, load(state)}

  # Load channels from the database. When it isn't reachable yet (startup, or
  # tests without a database) the service starts empty and tries again with the
  # next request or in 10 s.
  defp load(%{loaded?: true} = state), do: state

  defp load(state) do
    channels = ChatChannels.list_all()
    realm = ensure_realm_channels(channels)

    custom =
      for c <- channels, c.type == @custom do
        %{
          id: c.id,
          type: c.type,
          name: c.name,
          password: c.password,
          owner: c.owner_character_id,
          members: Map.new(c.members, &{&1.character_id, %{flags: &1.flags, position: &1.position}})
        }
      end

    ids = custom |> Enum.flat_map(&Map.keys(&1.members)) |> Enum.uniq()
    core = Core.load(custom, ChatChannels.names_for(ids))

    # Forget what a previous load mirrored.
    :ets.delete_all_objects(Tables.table(:channel_members))
    :ets.delete_all_objects(Tables.table(:character_channels))
    Enum.each(custom, &mirror(core, &1.id))
    for {kind, id} <- realm, do: :ets.insert(Tables.table(:channel_members), {{:realm, kind}, id})

    Logger.info("[Chat] #{length(custom)} custom channels loaded; Trade #{realm.trade}, Nexus #{realm.nexus}")
    %{state | core: core, realm: realm, loaded?: true}
  rescue
    error ->
      Logger.warning("[Chat] Could not load channels yet: #{Exception.message(error)}")
      Process.send_after(self(), :retry_load, 10_000)
      state
  catch
    :exit, reason ->
      Logger.warning("[Chat] Could not load channels yet: exit #{inspect(reason)}")
      Process.send_after(self(), :retry_load, 10_000)
      state
  end

  # Trade and Nexus rows (NexusForever creates them when a world comes online).
  defp ensure_realm_channels(channels) do
    Map.new([{:trade, @trade, "Trade"}, {:nexus, @nexus, "Nexus"}], fn {kind, type, name} ->
      id =
        case Enum.find(channels, &(&1.type == type)) do
          nil ->
            {:ok, channel} = ChatChannels.create(%{type: type, name: name, reference_type: 0, reference_value: 1})
            channel.id

          channel ->
            channel.id
        end

      {kind, id}
    end)
  end

  @impl true
  def handle_call(:sync, _from, state), do: {:reply, :ok, state}

  def handle_call(:reload, _from, state) do
    {:reply, :ok, load(%{state | loaded?: false, core: Core.new()})}
  end

  @impl true
  def handle_info(:retry_load, state), do: {:noreply, load(state)}
  def handle_info(_msg, state), do: {:noreply, state}

  @impl true
  def handle_cast({:presence, event, record, old}, state) do
    state = load(state)
    about(record.character_id, fn -> guarded(:presence, fn -> presence(state, event, record, old) end) end)
    {:noreply, state}
  end

  def handle_cast({:join, cid, type, name, password, order}, state) do
    state = load(state)

    {:noreply,
     about(cid, fn ->
       guarded_state(state, :join, fn -> do_join(state, cid, type, name, password, order) end)
     end)}
  end

  def handle_cast({:request, cid, fun, args}, state) do
    state = load(state)
    {:noreply, about(cid, fn -> guarded_state(state, fun, fn -> do_request(state, cid, fun, args) end) end)}
  end

  def handle_cast({:close, chat_id}, state) do
    state = load(state)

    {:noreply,
     guarded_state(state, :close, fn ->
       case Core.channel(state.core, chat_id) do
         nil ->
           state

         channel ->
           core =
             Enum.reduce(Map.keys(channel.members), state.core, fn cid, core ->
               case Core.leave(core, cid, chat_id, 1) do
                 {:ok, core, effects} ->
                   apply_effects(core, effects)
                   core

                 _ ->
                   core
               end
             end)

           mirror(core, chat_id)
           %{state | core: core}
       end
     end)}
  end

  # This process works for every player: a request's log lines name its player, the next ones don't
  # (`Social.log_metadata/2` adds the name inside).
  defp about(cid, fun), do: LogPlayer.during([character_id: cid, character: nil], fun)

  defp guarded(what, fun) do
    fun.()
  rescue
    error -> Logger.error("[Chat] #{what} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
  catch
    :exit, reason -> Logger.error("[Chat] #{what} failed: exit #{inspect(reason)}")
  end

  defp guarded_state(state, what, fun) do
    fun.()
  rescue
    error ->
      Logger.error("[Chat] #{what} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  catch
    :exit, reason ->
      Logger.error("[Chat] #{what} failed: exit #{inspect(reason)}")
      state
  end

  ## Joining and leaving

  defp do_join(state, cid, type, name, password, order) do
    case Presence.get(cid) do
      nil ->
        state

      record ->
        Social.log_metadata(cid, record.name)
        player = %{id: cid, name: record.name}
        max = Config.get(:max_custom_channels)

        result =
          case Core.join(state.core, player, type, name, password, order, max) do
            :create -> create_and_join(state.core, player, name, password, order)
            other -> other
          end

        case result do
          {:ok, core, effects} ->
            apply_effects(core, effects)
            chat_id = effects |> Enum.find_value(fn {:send, ^cid, %P.Join{chat_id: id}} -> id; _ -> nil end)
            mirror(core, chat_id)
            Logger.info("[Chat] #{record.name} joined channel #{name}")
            Social.telemetry(:channel_join, %{count: 1}, %{type: type})
            %{state | core: core}

          {:error, reason} ->
            Logger.warning("[Chat] #{record.name} could not join #{inspect(name)}: #{reason}")
            Social.telemetry(:channel_refused, %{count: 1}, %{reason: reason})

            Social.send_to(cid, %P.JoinResult{channel_id: type, name: name, result: Core.result_code(reason)})
            state
        end
    end
  end

  defp create_and_join(core, player, name, password, order) do
    password = if password in [nil, ""], do: nil, else: password

    case ChatChannels.create(%{type: @custom, name: name, password: password}) do
      {:ok, channel} ->
        core = Core.add_channel(core, %{id: channel.id, type: @custom, name: channel.name, password: password})
        Core.join_channel(core, Core.channel(core, channel.id), player, password || "", order)

      {:error, _changeset} ->
        # Someone else created it a moment ago (unique name): join that one.
        case ChatChannels.get_by_name(@custom, name) do
          nil ->
            {:error, :bad_name}

          channel ->
            core =
              Core.add_channel(core, %{
                id: channel.id,
                type: @custom,
                name: channel.name,
                password: channel.password,
                owner: channel.owner_character_id
              })

            Core.join_channel(core, Core.channel(core, channel.id), player, password || "", order)
        end
    end
  end

  defp do_request(state, cid, fun, args) do
    chat_id = hd(args)
    result = apply(Core, fun, [state.core, cid | args])

    case result do
      {:ok, core, effects} ->
        apply_effects(core, effects)
        mirror(core, chat_id)
        Logger.debug("[Chat] #{cid} #{fun} #{inspect(args)}")
        %{state | core: core}

      {:error, reason} ->
        Logger.warning("[Chat] #{cid} #{fun} #{inspect(args)} refused: #{reason}")
        type = (Core.channel(state.core, chat_id) || %{type: @custom}).type

        Social.send_to(cid, %P.Result{
          channel_id: type,
          chat_id: chat_id,
          result: Core.result_code(reason)
        })

        state
    end
  end

  ## Effects

  defp apply_effects(_core, effects) do
    for effect <- effects do
      case effect do
        {:send, cid, packet} -> Social.send_to(cid, packet)
        {:db, op} -> persist(op)
      end
    end

    :ok
  end

  defp persist({:add_member, channel, cid, flags, position}),
    do: ChatChannels.add_member(channel, cid, flags, position)

  defp persist({:remove_member, channel, cid}), do: ChatChannels.remove_member(channel, cid)
  defp persist({:set_flags, channel, cid, flags}), do: ChatChannels.set_flags(channel, cid, flags)
  defp persist({:update_channel, channel, attrs}), do: ChatChannels.change_channel(channel, attrs)
  defp persist({:delete_channel, channel}), do: ChatChannels.delete(channel)

  ## ETS mirror

  defp mirror(_core, nil), do: :ok

  defp mirror(core, chat_id) do
    case Core.channel(core, chat_id) do
      nil ->
        old = view(chat_id)
        :ets.delete(Tables.table(:channel_members), chat_id)
        if old, do: for(cid <- Map.keys(old.members), do: sync_character(core, cid))

      channel ->
        old = view(chat_id)
        members = Map.new(channel.members, fn {cid, m} -> {cid, m.flags} end)

        :ets.insert(
          Tables.table(:channel_members),
          {chat_id, %{type: channel.type, name: channel.name, owner: channel.owner, members: members}}
        )

        touched = Map.keys(members) ++ if(old, do: Map.keys(old.members), else: [])
        for cid <- Enum.uniq(touched), do: sync_character(core, cid)
    end

    :ok
  end

  defp sync_character(core, cid) do
    case Core.channels_of(core, cid) do
      [] -> :ets.delete(Tables.table(:character_channels), cid)
      ids -> :ets.insert(Tables.table(:character_channels), {cid, ids})
    end
  end

  ## Presence events: what the client is told when it comes online or moves

  defp presence(state, :login, record, _old) do
    pid = record.connection
    cid = record.character_id

    # The client names the zone-flagged channels after the zone, so it learns the zone first.
    Social.send_to_connection(pid, %P.ZoneChange{world_zone_id: record.world_zone_id})
    join_zone(record)

    for {kind, type, name} <- [{:trade, @trade, "Trade"}, {:nexus, @nexus, "Nexus"}],
        chat_id = state.realm[kind] do
      Social.send_to_connection(pid, %P.Join{
        channel_id: type,
        chat_id: chat_id,
        name: name,
        member_count: Presence.count()
      })
    end

    for chat_id <- Core.channels_of(state.core, cid), channel = Core.channel(state.core, chat_id) do
      Social.send_to_connection(pid, Core.join_packet(channel, cid))
    end
  end

  defp presence(_state, :moved, record, old) do
    cond do
      old == nil ->
        :ok

      old.world_id != record.world_id ->
        Social.send_to_connection(record.connection, %P.Leave{
          channel_id: @zone,
          chat_id: zone_chat_id(old.world_id),
          reason: 0
        })

        Social.send_to_connection(record.connection, %P.ZoneChange{world_zone_id: record.world_zone_id})
        join_zone(record)

      old.world_zone_id != record.world_zone_id ->
        Social.send_to_connection(record.connection, %P.ZoneChange{world_zone_id: record.world_zone_id})

      true ->
        :ok
    end
  end

  defp presence(_state, :zone, record, _old) do
    if is_pid(record.connection),
      do: Social.send_to_connection(record.connection, %P.ZoneChange{world_zone_id: record.world_zone_id})
  end

  defp presence(_state, _event, _record, _old), do: :ok

  defp join_zone(record) do
    Social.send_to_connection(record.connection, %P.Join{
      channel_id: @zone,
      chat_id: zone_chat_id(record.world_id),
      name: "Zone",
      member_count: 0
    })
  end
end
