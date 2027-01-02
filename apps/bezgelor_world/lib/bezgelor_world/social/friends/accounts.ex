defmodule BezgelorWorld.Social.Friends.Accounts do
  @moduledoc """
  Account friends and the account's social settings, run by
  `BezgelorWorld.Social.Friends`.

  An account friend is a friend of the whole account: the friend list shows
  the account's display name and, when any of its characters is online, those
  characters with their zone and level. They are invited by the email address
  of the account (`ClientFriendshipAccountAddByEmail`), by upgrading a
  character friend (`...UpgradeFromFriend`) or by adding a character with the
  Account type; the invitee accepts or declines; the friendship is mutual.
  Each side keeps a private note about the other, the account has a public
  note and a display name (nickname).

  The account settings also hold what the client calls personal status: the
  presence (available, away, busy, invisible), the away and busy
  auto-responses (shown to anyone who whispers while it applies), whether
  friend requests are blocked and whether strangers' requests are ignored.

  Rules are NexusForever's `FriendAccountInviteValidator`; where it has
  none (display names) they are designed here.
  """

  alias BezgelorDb.{AccountFriends, Friendships}
  alias BezgelorProtocol.Packets.World.Friendship, as: Packet
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Config, Presence}
  alias BezgelorWorld.Social.Friends.Core

  require Logger

  ## Login, logout and updates of the player's own characters

  @doc "A character logged in: load the account's settings, send its account state, tell its account friends."
  def login(record) do
    account_id = record.account_id
    social = AccountFriends.social(account_id)

    settings = %{
      presence: social.presence,
      away_message: social.away_message,
      busy_message: social.busy_message,
      ignore_strangers: social.ignore_strangers,
      block_friend_requests: social.block_friend_requests
    }

    Presence.update(record.character_id, settings)
    # Another character of the account may be online already: it keeps its settings.
    record = Map.merge(record, settings)

    send_status(record, social)
    send_to_connection(record, %Packet.IgnoreStrangersState{flags: flags(social)})

    friends = AccountFriends.list(account_id)
    send_to_connection(record, %Packet.AccountList{friends: Enum.map(friends, &friend_view(&1))})
    send_invites(record)

    if first_online?(record), do: tell_friends(record, friends)
  end

  @doc "A character logged out."
  def logout(record) do
    friends = AccountFriends.list(record.account_id)

    unless Enum.any?(Presence.by_account(record.account_id), &(&1.character_id != record.character_id)) do
      for f <- friends, %{} = friend <- [f], online <- online_characters(friend.friend_account_id) do
        send_to(online.character_id, %Packet.AccountUpdate{
          account_id: record.account_id,
          presence: record.presence,
          characters: []
        })

        send_to(online.character_id, %Packet.AccountLastOnlineUpdate{
          account_id: record.account_id,
          days: Core.days_offline(DateTime.utc_now(), DateTime.utc_now())
        })
      end
    end

    # The friends who are online learn it is this character that left.
    for f <- friends, online <- online_characters(f.friend_account_id) do
      send_to(online.character_id, %Packet.AccountRemovedCharacter{
        account_id: record.account_id,
        identity: Social.identity(record.character_id)
      })
    end

    :ok
  end

  def zone_changed(record) do
    each_friend_character(record.account_id, fn id, receiver ->
      send_to(receiver, %Packet.AccountCharacterZoneChanged{
        zones: [{id, Social.identity(record.character_id), record.world_zone_id}]
      })
    end)
  end

  def level_changed(record) do
    each_friend_character(record.account_id, fn _id, receiver ->
      send_to(receiver, %Packet.AccountCharacterLevelUpdate{
        account_id: record.account_id,
        identity: Social.identity(record.character_id),
        level: record.level
      })
    end)
  end

  def presence_changed(record) do
    each_friend_character(record.account_id, fn _id, receiver ->
      send_to(receiver, %Packet.AccountPresenceUpdate{
        account_id: record.account_id,
        presence: record.presence
      })
    end)
  end

  @doc "ClientFriendshipGetLocations for account friends."
  def locations(player, account_friend_ids) do
    zones =
      for id <- account_friend_ids,
          %{friend_account_id: friend} <- [AccountFriends.get(id, player.account_id)],
          character <- online_characters(friend),
          do: {id, Social.identity(character.character_id), character.world_zone_id}

    send_to(player.character_id, %Packet.AccountCharacterZoneChanged{zones: Enum.take(zones, 255)})
  end

  ## Settings

  @doc "Change the account's settings (presence, messages, blocks) and tell the player."
  def set_settings(player, changes) do
    case AccountFriends.update_social(player.account_id, changes) do
      {:ok, social} ->
        # Every online character of the account shares them.
        for p <- Presence.by_account(player.account_id) do
          Presence.update(p.character_id, Map.take(changes, Map.keys(p)))
        end

        send_status(player, social)
        send_to(player.character_id, %Packet.IgnoreStrangersState{flags: flags(social)})
        Logger.info("[Friends] #{player.name} changed account settings: #{inspect(Map.keys(changes))}")
        Social.telemetry(:settings, %{count: 1}, %{keys: Map.keys(changes)})

      {:error, _changeset} ->
        result(player, :unable_to_process)
    end
  end

  ## Requests

  @doc "Invite another character's account to be an account friend (Account type on a character)."
  def invite_character(player, other, note), do: invite(player, other.account_id, note)

  def handle(player, {:add_by_email, email, note}) do
    case AccountFriends.account_by_email(email) do
      nil -> result(player, :player_not_found)
      account -> invite(player, account.id, blank(note))
    end
  end

  def handle(player, {:upgrade, {_realm, id}, note}) do
    case Friendships.character(id) do
      nil -> result(player, :player_not_found)
      character -> invite(player, character.account_id, blank(note))
    end
  end

  def handle(player, {:invite_response, invite_id, accept?}) do
    account_id = player.account_id
    now = DateTime.utc_now()

    case AccountFriends.get_invite(invite_id) do
      %{invitee_account_id: ^account_id} = invite ->
        if DateTime.compare(invite.expires_at, now) != :gt do
          drop_invite(invite)
          result(player, :request_timed_out)
        else
          if accept?, do: befriend(invite.inviter_account_id, account_id)
          drop_invite(invite)
          Logger.info("[Friends] #{player.name} #{if accept?, do: "accepted", else: "declined"} an account invite")
        end

      _ ->
        result(player, :request_not_found)
    end
  end

  def handle(player, {:invite_mark_seen, invite_id}),
    do: AccountFriends.mark_seen(invite_id, player.account_id)

  def handle(player, {:remove, id}) do
    case AccountFriends.delete(id, player.account_id) do
      {:ok, friend_account_id} ->
        send_account(player.account_id, %Packet.AccountRemoved{id: id})
        send_account(friend_account_id, %Packet.AccountRemoved{id: id})
        Logger.info("[Friends] #{player.name} removed account friend #{id}")

      :error ->
        result(player, :friendship_not_found)
    end
  end

  def handle(player, {:set_public_note, text}) do
    if String.length(text) > Config.get(:max_note_length) do
      result(player, :invalid_public_note)
    else
      case AccountFriends.update_social(player.account_id, %{public_note: blank(text)}) do
        {:ok, social} ->
          send_status(player, social)

          each_friend_character(player.account_id, fn _id, receiver ->
            send_to(receiver, %Packet.AccountPublicNote{account_id: player.account_id, note: text})
          end)

        _ ->
          result(player, :unable_to_process)
      end
    end
  end

  def handle(player, {:set_display_name, text}) do
    name = String.trim(text)

    cond do
      name == "" or String.length(name) > 32 or not Regex.match?(~r/^[\p{L}\p{N} _.'-]+$/u, name) ->
        result(player, :invalid_display_name)

      true ->
        case AccountFriends.update_social(player.account_id, %{nickname: name}) do
          {:ok, social} ->
            send_status(player, social)

            each_friend_character(player.account_id, fn _id, receiver ->
              send_to(receiver, %Packet.AccountDisplayNameUpdate{
                account_id: player.account_id,
                display_name: name
              })
            end)

          {:error, _changeset} ->
            result(player, :name_unavailable)
        end
    end
  end

  def handle(player, {:set_private_data, id, text}) do
    cond do
      String.length(text) > Config.get(:max_note_length) ->
        result(player, :invalid_note)

      AccountFriends.set_note(id, player.account_id, blank(text)) == :ok ->
        send_to(player.character_id, %Packet.AccountPrivateNote{id: id, note: text})

      true ->
        result(player, :friendship_not_found)
    end
  end

  ## Inviting and befriending

  defp invite(player, invitee_account_id, note) do
    inviter = AccountFriends.social(player.account_id)
    invitee = AccountFriends.social(invitee_account_id)

    cond do
      inviter.invite_privileges_suspended ->
        result(player, :privileges_suspended)

      invitee_account_id == player.account_id ->
        result(player, :cannot_invite_self)

      # As for a character friend (`Friends.Core`): denied, without naming the list.
      Friendships.account_ignores?(invitee_account_id, player.character_id) ->
        result(player, :request_denied)

      invitee.block_friend_requests ->
        result(player, :blocked_for_strangers)

      AccountFriends.count(player.account_id) >= Config.get(:max_account_friends) ->
        result(player, :max_friends)

      AccountFriends.friendship_id(player.account_id, invitee_account_id) != nil ->
        result(player, :player_already_friend)

      AccountFriends.invite_count(invitee_account_id) >= Config.get(:max_account_friend_requests) ->
        result(player, :player_queued_requests)

      AccountFriends.pending_invite(player.account_id, invitee_account_id) != nil ->
        result(player, :player_queued_requests)

      not Core.valid_note?(note) ->
        result(player, :invalid_invite_note)

      true ->
        case AccountFriends.create_invite(
               player.account_id,
               invitee_account_id,
               note,
               Config.get(:account_invite_lifetime_minutes)
             ) do
          {:ok, _invite} ->
            Logger.info("[Friends] #{player.name} sent an account friend invite to account #{invitee_account_id}")
            Social.telemetry(:account_invite, %{count: 1})
            for c <- online_characters(invitee_account_id), do: send_invites(c)
            result(player, :request_sent)

          {:error, _} ->
            result(player, :player_queued_requests)
        end
    end
  end

  defp befriend(inviter_account_id, invitee_account_id) do
    case AccountFriends.create(inviter_account_id, invitee_account_id) do
      {:ok, _friendship} ->
        # Both accounts' online characters get their new list and the other's state.
        for account <- [inviter_account_id, invitee_account_id], character <- online_characters(account) do
          friends = AccountFriends.list(account)
          send_to(character.character_id, %Packet.AccountList{friends: Enum.map(friends, &friend_view/1)})
        end

      {:error, _} ->
        :ok
    end
  end

  defp drop_invite(invite) do
    AccountFriends.delete_invite(invite)

    send_account(invite.invitee_account_id, %Packet.AccountInviteRemove{
      account_id: invite.invitee_account_id,
      id: invite.id
    })
  end

  ## Sending

  defp send_status(record, social) do
    send_to(record.character_id, %Packet.AccountPersonalStatus{
      public_note: social.public_note || "",
      nickname: social.nickname || "",
      presence: social.presence,
      block_stranger_requests: social.block_friend_requests
    })
  end

  defp send_invites(%{character_id: cid, account_id: account_id}) do
    now = DateTime.utc_now()

    invites =
      for {invite, inviter_account} <- AccountFriends.invites_for(account_id) do
        %{
          id: invite.id,
          display_name: account_label(inviter_account.id),
          note: invite.note,
          expiry_days: Core.days_left(invite.expires_at, now),
          seen: Core.seen_flag(invite.seen)
        }
      end

    send_to(cid, %Packet.AccountInviteList{account_id: account_id, invites: invites})
  end

  # An account friend as ServerFriendshipAccountList shows it.
  defp friend_view(%{id: id, friend_account_id: account_id, note: note}) do
    social = AccountFriends.social(account_id)
    online = online_characters(account_id)
    invisible? = social.presence == 3

    %{
      account_id: account_id,
      id: id,
      public_note: social.public_note || "",
      days_since_login: if(online != [] and not invisible?, do: 0.0, else: days_since_login(account_id)),
      private_note: note || "",
      display_name: social.nickname || account_label(account_id),
      presence: social.presence,
      characters: if(invisible?, do: [], else: Enum.map(online, &character_data/1))
    }
  end

  defp character_data(record) do
    %{
      name: record.name,
      identity: Social.identity(record.character_id),
      class: record.class,
      race: record.race,
      path: record.path,
      level: record.level,
      world_zone_id: record.world_zone_id,
      faction: record.faction
    }
  end

  defp tell_friends(record, friends) do
    characters =
      Presence.by_account(record.account_id)
      |> Enum.map(&character_data/1)

    for friend <- friends, online <- online_characters(friend.friend_account_id) do
      send_to(online.character_id, %Packet.AccountUpdate{
        account_id: record.account_id,
        presence: record.presence,
        characters: if(record.presence == 3, do: [], else: characters)
      })
    end
  end

  defp first_online?(record) do
    Presence.by_account(record.account_id) |> Enum.all?(&(&1.character_id == record.character_id))
  end

  defp each_friend_character(account_id, fun) do
    for friend <- AccountFriends.list(account_id),
        online <- online_characters(friend.friend_account_id) do
      fun.(friend.id, online.character_id)
    end

    :ok
  end

  defp online_characters(account_id), do: Presence.by_account(account_id)

  defp days_since_login(account_id),
    do: Core.days_offline(AccountFriends.last_online(account_id), DateTime.utc_now())

  # The name an account shows to its friends: the nickname it set, else a
  # neutral label (never the email address).
  defp account_label(account_id), do: AccountFriends.display_name(account_id)

  defp flags(social), do: if(social.ignore_strangers, do: 1, else: 0)

  defp blank(nil), do: nil
  defp blank(text), do: if(String.trim(text) == "", do: nil, else: text)

  defp send_account(account_id, packet) do
    for c <- online_characters(account_id), do: send_to(c.character_id, packet)
    :ok
  end

  defp result(player, reason),
    do: send_to(player.character_id, %Packet.Result{result: Core.result_code(reason)})

  defp send_to(cid, packet), do: Social.send_to(cid, packet)
  defp send_to_connection(%{connection: pid}, packet), do: Social.send_to_connection(pid, packet)
end
