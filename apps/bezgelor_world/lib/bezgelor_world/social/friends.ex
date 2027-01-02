defmodule BezgelorWorld.Social.Friends do
  @moduledoc """
  Friends, rivals and ignores (NexusForever's FriendshipServer, in process).

  A character's list holds the characters it added: friends (0), ignores (1),
  rivals (3) or both friend and rival (4). It is not symmetric: a friend invite
  that is accepted adds the inviter's entry only; the invitee answers with
  "mutual" to add the inviter back. Invites wait seven days, also for players
  who are offline.

  The process serializes every change (the database is the truth) and mirrors
  the lists of online players into ETS (`relation/2`, `ignores?/2`,
  `friend?/2`) so whispers, party invites and chat lines can ask "does B
  ignore A" without a call. The rules are in `Friends.Core`; account friends
  are in `Friends.Accounts`.

  ## What players see (client behaviour from the FriendsList addon)

    * **Login:** the whole list (ServerFriendshipList), the invites waiting
      (ServerFriendshipInviteList) and the account settings. The client asks
      for each friend's name, class and level with ClientPlayerInfoRequest
      (`Handler.PlayerInfoHandler`), where online is "no last-online time".
      Friends who are online get a ServerFriendshipLastOnlineUpdate of 0 for
      the new arrival ("X has come online"). Character friends' locations are
      not pushed at login (see Level up below).
    * **Logout:** friends get a last-online time just past 0 ("X has gone
      offline"; 0 would mean online).
    * **Level up:** friends get ServerFriendshipLevelUpdate. Character friends'
      locations are sent only when asked (ClientFriendshipGetLocations), see
      issue 1328. Account
      friends still get their zone on a zone change (see `Social.Friends.Accounts`).
    * **Refusals** come as ServerFriendshipResult; a sent invite is
      confirmed with RequestSent (designed; NexusForever stays silent).
  """

  use GenServer

  alias BezgelorDb.Friendships
  alias BezgelorProtocol.Packets.World.Friendship, as: Packet
  alias BezgelorWorld.LogPlayer
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Config, Presence, Tables}
  alias BezgelorWorld.Social.Friends.{Accounts, Core}

  require Logger

  ## Reads (ETS; callable from any process)

  @doc "The type of `owner`'s entry for `other` (0, 1, 3 or 4), or nil. Only online owners are mirrored."
  @spec relation(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def relation(owner, other) do
    case :ets.lookup(Tables.table(:relations), {owner, other}) do
      [{_, type, _id}] -> type
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  @doc "Does `owner` ignore `other`?"
  @spec ignores?(non_neg_integer(), non_neg_integer()) :: boolean()
  def ignores?(owner, other), do: relation(owner, other) == 1

  @doc "Does `owner` have `other` as a friend?"
  @spec friend?(non_neg_integer(), non_neg_integer()) :: boolean()
  def friend?(owner, other), do: relation(owner, other) in [0, 4]

  ## Requests (casts, run by the process)

  def add_by_name(cid, name, realm_name, type, note),
    do: shadow_gate(cid, {:add, cid, {:name, name, realm_name}, type, blank(note)})

  def add_by_identity(cid, {_realm, id}, type, note),
    do: shadow_gate(cid, {:add, cid, {:id, id}, type, blank(note)})
  def respond(cid, invite_id, response), do: cast({:respond, cid, invite_id, response})
  def mark_seen(cid, invite_ids), do: cast({:mark_seen, cid, invite_ids})
  def remove_by_identity(cid, {_realm, id}, type), do: cast({:remove, cid, {:id, id}, type})
  def remove_by_name(cid, name, realm, type), do: cast({:remove, cid, {:name, name, realm}, type})
  def set_note_by_identity(cid, {_realm, id}, note), do: cast({:note, cid, {:id, id}, blank(note)})
  def set_note_by_name(cid, name, realm, note), do: cast({:note, cid, {:name, name, realm}, blank(note)})
  def locations(cid, identities, account_ids), do: cast({:locations, cid, identities, account_ids})
  def set_block(cid, block?), do: cast({:set_block, cid, block?})
  def set_ignore_strangers(cid, ignore?), do: cast({:set_ignore_strangers, cid, ignore?})
  def set_auto_response(cid, away, busy), do: cast({:set_auto_response, cid, blank(away), blank(busy)})
  def set_presence(cid, presence), do: cast({:set_presence, cid, presence})

  @doc "An account friend request; `request` is one of the tuples `Friends.Accounts` handles."
  def account(cid, request) when is_tuple(request) and elem(request, 0) in [:add_by_email, :upgrade],
    do: shadow_gate(cid, {:account, cid, request})

  def account(cid, request), do: cast({:account, cid, request})

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: GenServer.call(__MODULE__, :sync)

  # Friend, ignore and account friend requests of a shadow-muted player go nowhere, without an answer.
  defp shadow_gate(cid, msg) do
    if BezgelorWorld.Social.Moderation.shadowed?(cid), do: :ok, else: cast(msg)
  end

  defp cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  defp blank(nil), do: nil
  defp blank(text), do: if(String.trim(text) == "", do: nil, else: text)

  ## Process

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Logger.metadata(service: :friends)
    # Housekeeping: expired invites go (they are ignored when listed anyway).
    Process.send_after(self(), :expire_invites, 60_000)
    {:ok, %{}}
  end

  @impl true
  def handle_call(:sync, _from, state), do: {:reply, :ok, state}

  @impl true
  def handle_cast({:presence, event, record, old}, state) do
    about(record.character_id, fn -> guarded(:presence, fn -> presence(event, record, old) end) end)
    {:noreply, state}
  end

  def handle_cast({:account, cid, request}, state) do
    about(cid, fn -> guarded(:account, fn -> with_player(cid, &Accounts.handle(&1, request)) end) end)
    {:noreply, state}
  end

  def handle_cast(request, state) when is_tuple(request) do
    about(elem(request, 1), fn -> guarded(elem(request, 0), fn -> handle_request(request) end) end)
    {:noreply, state}
  end

  @impl true
  def handle_info(:expire_invites, state) do
    Process.send_after(self(), :expire_invites, 3_600_000)

    case Friendships.delete_expired_invites() do
      0 -> :ok
      n -> Logger.debug("[Friends] Deleted #{n} expired friend invites")
    end

    {:noreply, state}
  rescue
    error ->
      Logger.warning("[Friends] Expiring invites failed: #{Exception.message(error)}")
      {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  defp safely(fun) do
    fun.()
  rescue
    error -> Logger.warning("[Friends] #{Exception.message(error)}")
  catch
    :exit, reason -> Logger.warning("[Friends] exit #{inspect(reason)}")
  end

  # This process works for every player: a request's log lines name its player, the next ones don't
  # (`Social.log_metadata/2` adds the name inside).
  defp about(cid, fun), do: LogPlayer.during([character_id: cid, character: nil], fun)

  defp guarded(what, fun) do
    fun.()
  rescue
    error ->
      Logger.error("[Friends] #{what} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
  catch
    # The database (or its connection pool) going away mid-request is not a reason to die.
    :exit, reason -> Logger.error("[Friends] #{what} failed: exit #{inspect(reason)}")
  end

  defp with_player(cid, fun) do
    case Presence.get(cid) do
      nil ->
        Logger.debug("[Friends] request from #{cid}, who isn't online")

      record ->
        Social.log_metadata(cid, record.name)
        fun.(record)
    end
  end

  ## Requests

  defp handle_request({:add, cid, target, type, note}) do
    with_player(cid, fn player -> add(player, target, type, note) end)
  end

  defp handle_request({:respond, cid, invite_id, response}) do
    with_player(cid, fn player -> respond_to_invite(player, invite_id, Core.response(response)) end)
  end

  defp handle_request({:mark_seen, cid, ids}) do
    with_player(cid, fn _ -> Friendships.mark_seen(ids, cid) end)
  end

  defp handle_request({:remove, cid, target, type}) do
    with_player(cid, fn player -> remove(player, target, type) end)
  end

  defp handle_request({:note, cid, target, note}) do
    with_player(cid, fn player -> set_note(player, target, note) end)
  end

  defp handle_request({:locations, cid, identities, account_ids}) do
    with_player(cid, fn player ->
      locations(player, identities)
      if account_ids != [], do: Accounts.locations(player, account_ids)
    end)
  end

  defp handle_request({:set_block, cid, block?}) do
    with_player(cid, fn player -> Accounts.set_settings(player, %{block_friend_requests: block?}) end)
  end

  defp handle_request({:set_ignore_strangers, cid, ignore?}) do
    with_player(cid, fn player -> Accounts.set_settings(player, %{ignore_strangers: ignore?}) end)
  end

  defp handle_request({:set_auto_response, cid, away, busy}) do
    with_player(cid, fn player ->
      if too_long?(away) or too_long?(busy),
        do: result(player, :invalid_auto_response),
        else: Accounts.set_settings(player, %{away_message: away, busy_message: busy})
    end)
  end

  defp handle_request({:set_presence, cid, presence}) when presence in 0..3 do
    with_player(cid, fn player -> Accounts.set_settings(player, %{presence: presence}) end)
  end

  defp handle_request({:set_presence, cid, presence}) do
    Logger.warning("[Friends] #{cid} set an unknown presence #{presence}")
  end

  defp too_long?(nil), do: false
  defp too_long?(text), do: String.length(text) > Config.get(:max_note_length)

  ## Adding

  defp add(player, target, type, note) when type in [0, 1, 3] do
    cid = player.character_id

    case resolve(target) do
      {:error, reason} ->
        refuse(player, reason, type)

      {:ok, other} ->
        existing = Friendships.get_pair(cid, other.id)

        ctx = %{
          inviter: %{id: cid, faction: player.faction},
          invitee: %{id: other.id, faction: other.faction},
          existing: existing && existing.type,
          counts: counts(cid),
          invitee_invites: if(type == 0, do: Friendships.invite_count(other.id), else: 0),
          pending?: type == 0 and Friendships.pending_invite(cid, other.id) != nil,
          invitee_ignores_inviter?: ignores_in_db?(other.id, cid),
          invitee_friends_inviter?: friend_in_db?(other.id, cid),
          invitee_settings: invitee_settings(other),
          note: note
        }

        case Core.validate_add(ctx, type) do
          :ok -> do_add(player, other, existing, type, note)
          {:error, reason} -> refuse(player, reason, type)
        end
    end
  end

  # Account friends (type 8) have their own tables and rules.
  defp add(player, target, 8, note) do
    case resolve(target) do
      {:ok, other} -> Accounts.invite_character(player, other, note)
      {:error, reason} -> refuse(player, reason, 8)
    end
  end

  defp add(player, _target, type, _note) do
    Logger.warning("[Friends] #{player.name} tried to add with unknown type #{type}")
    result(player, :invalid_type)
  end

  defp do_add(player, other, _existing, 0, note) do
    case Friendships.create_invite(player.character_id, other.id, note, Config.get(:invite_lifetime_minutes)) do
      {:ok, invite} ->
        Logger.info("[Friends] #{player.name} invited #{other.name} (invite #{invite.id})")
        Social.telemetry(:friend_invite, %{count: 1}, %{inviter: player.character_id, invitee: other.id})
        send_invites(other.id)
        result(player, :request_sent)

      {:error, _changeset} ->
        result(player, :player_queued_requests)
    end
  end

  defp do_add(player, other, _existing, type, _note) do
    add_entry(player.character_id, other.id, type)
    Logger.info("[Friends] #{player.name} listed #{other.name} as type #{type}")
  end

  # A new friend or rival who is online: tell the owner it is, and where.
  defp announce_entry(owner_id, other_id, type) do
    if type != 1, do: tell_online(owner_id, other_id)
  end

  defp tell_online(cid, other_id) do
    with %{} <- Presence.get(other_id) do
      send_to(cid, %Packet.LastOnlineUpdate{identity: Social.identity(other_id), days: 0.0})
    end
  end

  ## Invites

  defp respond_to_invite(player, invite_id, response) do
    cid = player.character_id
    now = DateTime.utc_now()

    case Friendships.get_invite(invite_id) do
      %{invitee_character_id: ^cid} = invite ->
        cond do
          DateTime.compare(invite.expires_at, now) != :gt ->
            drop_invite(invite)
            result(player, :request_timed_out)

          response == :invalid ->
            result(player, :unable_to_process)

          true ->
            answer(player, invite, response)
        end

      _ ->
        result(player, :request_not_found)
    end
  end

  defp answer(player, invite, response) do
    case Friendships.character(invite.inviter_character_id) do
      nil ->
        drop_invite(invite)
        result(player, :player_not_found)

      inviter ->
        case apply_response(player, inviter, response) do
          :ok ->
            drop_invite(invite)
            Logger.info("[Friends] #{player.name} answered #{inviter.name}'s invite: #{response}")
            Social.telemetry(:friend_invite_answer, %{count: 1}, %{response: response})

          {:error, reason} ->
            result(player, reason)
        end
    end
  end

  # Accepting adds the inviter's entry; "mutual" adds the invitee's too (the UI
  # offers it even when they are already friends). "Ignore" on the popup makes
  # the invitee ignore the inviter. A final check first, in case something
  # changed since the invite was sent (NexusForever re-validates the same way).
  defp apply_response(_player, _inviter, :decline), do: :ok

  defp apply_response(player, inviter, :ignore) do
    add_entry(player.character_id, inviter.id, 1)
    :ok
  end

  defp apply_response(player, inviter, response) when response in [:accept, :mutual] do
    cid = player.character_id
    inviter_existing = Friendships.get_pair(inviter.id, cid)

    cond do
      inviter.faction_id != player.faction ->
        {:error, :unable_to_process}

      inviter_existing != nil and inviter_existing.type == 1 ->
        {:error, :unable_to_process}

      inviter_existing != nil and Core.friend?(inviter_existing.type) ->
        if response == :mutual, do: add_entry(cid, inviter.id, 0)
        :ok

      Friendships.count(inviter.id, :friend) >= Config.get(:max_friends) ->
        {:error, :max_friends}

      true ->
        add_entry(inviter.id, cid, 0)
        if response == :mutual, do: add_entry(cid, inviter.id, 0)
        :ok
    end
  end

  # Add an entry of `type` to `owner_id`'s list, or change the one it has; the
  # owner's client is told if it is online.
  defp add_entry(owner_id, other_id, type) do
    existing = Friendships.get_pair(owner_id, other_id)

    case Core.add_type(existing && existing.type, type) do
      {:insert, new_type} ->
        {:ok, friendship} = Friendships.put(owner_id, other_id, new_type)
        mirror(owner_id, other_id, new_type, friendship.id)
        send_to(owner_id, %Packet.Add{friend: friend_data(friendship)})
        announce_entry(owner_id, other_id, new_type)
        friend_event(:friend_added, owner_id, other_id, new_type)

      {:update, new_type} ->
        {:ok, friendship} = Friendships.set_type(existing, new_type)
        mirror(owner_id, other_id, new_type, friendship.id)
        send_to(owner_id, %Packet.TypeUpdate{id: friendship.id, type: new_type})
        announce_entry(owner_id, other_id, new_type)
        friend_event(:friend_added, owner_id, other_id, new_type)

      :unchanged ->
        :ok
    end
  end

  # friend.added / friend.removed on the event stream (`type`: FriendshipType, so
  # friends, rivals and ignores). The other character is a participant.
  defp friend_event(name, owner_id, other_id, type) do
    Bezgelor.Events.emit(name, %{
      character_id: owner_id,
      participant_character_ids: [other_id],
      other_character_id: other_id,
      type: type
    })
  end

  defp drop_invite(invite) do
    Friendships.delete_invite(invite)
    send_to(invite.invitee_character_id, %Packet.InviteRemove{id: invite.id})
  end

  # The invitee's whole list of waiting invites (what NexusForever sends on every change).
  defp send_invites(invitee_id) do
    if Presence.online?(invitee_id) do
      now = DateTime.utc_now()

      invites =
        for {invite, inviter} <- Friendships.invites_for(invitee_id) do
          %{
            id: invite.id,
            identity: Social.identity(inviter.id),
            seen: Core.seen_flag(invite.seen),
            expiry_days: Core.days_left(invite.expires_at, now),
            note: invite.note,
            name: inviter.name,
            class: inviter.class,
            path: inviter.active_path || 0,
            level: inviter.level
          }
        end

      send_to(invitee_id, %Packet.InviteList{invites: invites})
    end
  end

  ## Removing and notes

  defp remove(player, target, type) do
    cid = player.character_id

    with {:ok, other} <- resolve(target),
         %{} = entry <- Friendships.get_pair(cid, other.id) do
      case Core.remove_type(entry.type, type) do
        :delete ->
          {:ok, _} = Friendships.delete(entry)
          :ets.delete(Tables.table(:relations), {cid, other.id})
          send_to(cid, %Packet.Remove{id: entry.id})

        {:update, new_type} ->
          {:ok, _} = Friendships.set_type(entry, new_type)
          mirror(cid, other.id, new_type, entry.id)
          send_to(cid, %Packet.TypeUpdate{id: entry.id, type: new_type})
      end

      Logger.info("[Friends] #{player.name} removed #{other.name} (type #{type})")
      friend_event(:friend_removed, cid, other.id, type)
    else
      {:error, reason} -> refuse(player, reason, type)
      nil -> result(player, :player_not_friend)
    end
  end

  defp set_note(player, target, note) do
    cid = player.character_id

    with {:ok, other} <- resolve(target),
         %{} = entry <- Friendships.get_pair(cid, other.id) do
      if Core.valid_note?(note) do
        {:ok, _} = Friendships.set_note(entry, note)
        send_to(cid, %Packet.SetNote{id: entry.id, note: note || ""})
      else
        result(player, :invalid_note)
      end
    else
      {:error, reason} -> refuse(player, reason, 0)
      nil -> result(player, :player_not_friend)
    end
  end

  ## Locations

  defp locations(player, identities) do
    cid = player.character_id

    locations =
      for {_realm, id} <- identities,
          %{id: friendship_id} <- [entry(cid, id)],
          %{world_zone_id: zone} <- [Presence.get(id)],
          do: {friendship_id, zone}

    send_to(cid, %Packet.LocationUpdate{locations: Enum.take(locations, 255)})
  end

  ## Presence events

  defp presence(:login, record, _old) do
    cid = record.character_id
    Social.log_metadata(cid, record.name)

    entries = Friendships.list_with_characters(cid)
    load_relations(cid, entries)
    with_account(record, &Accounts.login/1)

    friends = for {friendship, _character} <- entries, do: friend_data(friendship)
    send_to_connection(record, %Packet.List{friends: friends})
    send_invites(cid)

    notify_watchers(cid, fn _owner, _id ->
      %Packet.LastOnlineUpdate{identity: Social.identity(cid), days: 0.0}
    end)

    Logger.debug("[Friends] #{record.name} logged in with #{length(entries)} list entries")
  end

  defp presence(:logout, record, _old) do
    cid = record.character_id
    Social.log_metadata(cid, record.name)

    :ets.match_delete(Tables.table(:relations), {{cid, :_}, :_, :_})
    # One indexed UPDATE; a failure is logged by `guarded/2` and doesn't stop the notifications below.
    safely(fn -> Friendships.touch_last_online(cid) end)

    days = Core.days_offline(DateTime.utc_now(), DateTime.utc_now())

    notify_watchers(cid, fn _owner, _id ->
      %Packet.LastOnlineUpdate{identity: Social.identity(cid), days: days}
    end)

    with_account(record, &Accounts.logout/1)
  end

  defp presence(:moved, record, old) do
    if old && old.world_zone_id != record.world_zone_id, do: presence(:zone, record, old)
    if old && old.level != record.level, do: presence(:level, record, old)
  end

  defp presence(:zone, record, _old) do
    # Character friends are not told: the stock addon cannot take an unasked location (issue 1328).
    with_account(record, &Accounts.zone_changed/1)
  end

  defp presence(:level, record, _old) do
    cid = record.character_id

    notify_watchers(cid, fn _owner, _id ->
      %Packet.LevelUpdate{identity: Social.identity(cid), level: record.level}
    end)

    with_account(record, &Accounts.level_changed/1)
  end

  defp presence(:presence, record, _old), do: with_account(record, &Accounts.presence_changed/1)

  # Account friends need an account (test characters and system entities may have none).
  defp with_account(%{account_id: nil}, _fun), do: :ok
  defp with_account(record, fun), do: fun.(record)

  # Send a packet to every online character that lists `cid` as a friend or
  # rival; `build.(owner_id, friendship_id)` makes the packet for one of them.
  defp notify_watchers(cid, build) do
    for {owner, friendship_id} <- Friendships.watchers(cid), Presence.online?(owner) do
      send_to(owner, build.(owner, friendship_id))
    end

    :ok
  end

  ## Helpers

  defp resolve({:id, id}) do
    case Presence.get(id) do
      %{} = record -> {:ok, summary(record)}
      nil -> db_summary(Friendships.character(id))
    end
  end

  defp resolve({:name, name, realm_name}) do
    cond do
      String.trim(name) == "" ->
        {:error, :player_not_found}

      realm_name not in [nil, ""] and not same_realm?(realm_name) ->
        {:error, :realm_not_found}

      true ->
        case Presence.get_by_name(name) do
          %{} = record -> {:ok, summary(record)}
          nil -> db_summary(Friendships.character_by_name(name))
        end
    end
  end

  defp db_summary(nil), do: {:error, :player_not_found}
  defp db_summary(character), do: {:ok, summary(character)}

  defp same_realm?(realm_name) do
    case Application.get_env(:bezgelor_world, :realm_name) do
      nil -> true
      name -> String.downcase(name) == String.downcase(realm_name)
    end
  end

  defp summary(%{character_id: id} = record),
    do: %{id: id, name: record.name, faction: record.faction, account_id: record.account_id}

  defp summary(%{id: id, name: name} = character),
    do: %{id: id, name: name, faction: character.faction_id, account_id: character.account_id}

  defp id_of(%{character_id: id}), do: id
  defp id_of(%{id: id}), do: id

  defp counts(cid) do
    %{
      friend: Friendships.count(cid, :friend),
      rival: Friendships.count(cid, :rival),
      ignore: Friendships.count(cid, :ignore)
    }
  end

  # The invitee's settings: from its presence record when online, else the database.
  defp invitee_settings(%{id: id, account_id: account_id}) do
    case Presence.get(id) do
      %{} = record ->
        Map.take(record, [:block_friend_requests, :ignore_strangers])

      nil ->
        social = BezgelorDb.AccountFriends.social(account_id)
        %{block_friend_requests: social.block_friend_requests, ignore_strangers: social.ignore_strangers}
    end
  end

  defp ignores_in_db?(owner, other) do
    case relation(owner, other) do
      nil -> match?(%{type: 1}, Friendships.get_pair(owner, other))
      type -> type == 1
    end
  end

  defp friend_in_db?(owner, other) do
    case relation(owner, other) do
      nil ->
        case Friendships.get_pair(owner, other) do
          %{type: type} -> Core.friend?(type)
          nil -> false
        end

      type ->
        Core.friend?(type)
    end
  end

  defp entry(cid, other_id) do
    case :ets.lookup(Tables.table(:relations), {cid, other_id}) do
      [{_, _type, id}] -> %{id: id}
      [] -> nil
    end
  end

  # Only online owners are mirrored (their list is loaded at login, dropped at logout).
  defp mirror(owner, other, type, friendship_id) do
    if Presence.online?(owner),
      do: :ets.insert(Tables.table(:relations), {{owner, other}, type, friendship_id})

    :ok
  end

  defp load_relations(cid, entries) do
    :ets.match_delete(Tables.table(:relations), {{cid, :_}, :_, :_})

    for {friendship, friend} <- entries,
        do: mirror(cid, friend.id, friendship.type, friendship.id)
  end

  defp friend_data(friendship) do
    %{
      id: friendship.id,
      identity: Social.identity(friendship.friend_character_id),
      note: friendship.note,
      type: friendship.type
    }
  end

  defp refuse(player, reason, type) do
    Logger.warning("[Friends] #{player.name}: type #{type} refused: #{reason}")
    Social.telemetry(:friend_refused, %{count: 1}, %{reason: reason})
    result(player, reason)
  end

  defp result(player, reason) do
    send_to(id_of(player), %Packet.Result{result: Core.result_code(reason)})
  end

  defp send_to(cid, packet), do: Social.send_to(cid, packet)
  defp send_to_connection(%{connection: pid}, packet), do: Social.send_to_connection(pid, packet)

  # Used by the portal and tests: the live view of one character's list.
  @doc false
  def lists_for(cid), do: Friendships.graph(cid)

end
