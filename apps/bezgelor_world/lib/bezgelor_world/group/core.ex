defmodule BezgelorWorld.Group.Core do
  @moduledoc """
  Groups (parties), as pure state transitions: a port of NexusForever's
  GroupServer (`NexusForever.Server.GroupServer/Group/Group.cs`, its message
  handlers, and the WorldServer handlers that turn its events into client
  messages). `BezgelorWorld.Group.Manager` owns the state and delivers what
  each function returns:

    * `{:send, character_id, packet}` - a packet for an online player
    * `{:zone, {world_id, instance_id}, packet}` - a packet for a whole zone instance
    * `{:mentor_level, character_id, level | nil}` - scale an online player to a
      mentee's level (nil: end it), in its zone

  Characters are known by id; on the wire they are identities
  `{realm_id, character_id}`, the realm being this node's (`BezgelorCore.Realm.id/0`).

  ## Differences from NexusForever (designed)

    * Groups live in memory, not a database: they survive members logging out
      (the member is flagged Disconnected, as NexusForever) but not a restart.
    * Inviting while not in a group creates the group at once (as NexusForever),
      so the inviter sees a one-member group. If that invite is declined or
      expires and no other invite is pending, the one-member group disbands
      (NexusForever keeps it until the player leaves it).
    * Only online players can be invited (NexusForever asks its world servers).
  """

  import Bitwise

  alias BezgelorProtocol.Packets.World.Chat.ServerChat

  alias BezgelorProtocol.Packets.World.{
    ServerEntityFaction,
    ServerEntityGroupAssociation,
    ServerGroupActionResult,
    ServerGroupFlagsChanged,
    ServerGroupInviteReceived,
    ServerGroupInviteResult,
    ServerGroupJoin,
    ServerGroupLeave,
    ServerGroupLootRulesChange,
    ServerGroupMarkUnit,
    ServerGroupMaxSizeChange,
    ServerGroupMemberAdd,
    ServerGroupMemberFlagsChanged,
    ServerGroupMentor,
    ServerGroupMemberStatUpdate,
    ServerGroupPositionUpdate,
    ServerGroupPromote,
    ServerGroupReferral,
    ServerGroupRemove,
    ServerGroupRequestJoinResponse,
    ServerGroupRequestJoinResult,
    ServerGroupSendReadyCheck,
    ServerGroupUpdatePlayerRealm,
    ServerZoneMapPing
  }

  @invite_seconds 30

  # GroupFlags
  @open_world 0x01
  @raid 0x02
  @join_request_closed 0x20
  @referrals_closed 0x80

  # GroupMemberInfoFlags
  @can_invite 0x0002
  @can_kick 0x0004
  @disconnected 0x0008
  @pending 0x0010
  @tank 0x0020
  @healer 0x0040
  @dps 0x0080
  @role_flags @tank ||| @healer ||| @dps
  @main_tank 0x0100
  @main_assist 0x0200
  @raid_assistant 0x0400
  @ready 0x0800
  @role_locked 0x1000
  @can_mark 0x2000
  @has_set_ready 0x4000
  @member_flags @can_mark
  @admin_flags @can_invite ||| @can_kick ||| @can_mark
  @can_ready_check @raid_assistant ||| @main_assist ||| @main_tank

  # GroupInviteResult
  @sent 0
  @declined 1
  @accepted 2
  @no_permissions 3
  @player_not_found 5
  @grouped 6
  @pending_invite 7
  @expired_inviter 8
  @invited_you 11
  @full 13
  @not_inviting_self 15
  @group_not_found 17
  @not_accepting_requests 18
  @busy 19
  @sent_to_leader 20
  @leader_offline 21

  # GroupActionResult
  @leave_success 1
  @disband_success 3
  @disband_failed 4
  @kick_success 5
  @kick_failed 6
  @promote_success 7
  @promote_failed 8
  @flags_success 9
  @flags_failed 10
  @member_flags_success 11
  @member_flags_failed 12
  @not_in_group 13
  @change_settings_success 14
  @change_settings_failed 15
  @mentoring_invalid_mentor 16
  @mentoring_invalid_mentee 17
  @invalid_group 18
  @mentoring_self 19
  @ready_check_failed 20
  @marking_not_permitted 21
  @invalid_mark_target 24

  # RemoveReason
  @kicked 1
  @left 3
  @disband 4

  @type cid :: non_neg_integer()
  @type out ::
          {:send, cid(), struct()}
          | {:zone, {non_neg_integer(), non_neg_integer()}, struct()}
          | {:mentor_level, cid(), pos_integer() | nil}

  @doc "Empty state."
  def new do
    %{next_id: 1, groups: %{}, membership: %{}, invited: %{}, players: %{}, names: %{}}
  end

  @doc "Flag constants other modules need."
  def flag(:disconnected), do: @disconnected
  def flag(:admin), do: @admin_flags
  def flag(:member), do: @member_flags
  def flag(:open_world), do: @open_world
  def flag(:raid), do: @raid

  @doc "The group id of a character, or nil."
  def group_of(state, cid), do: Map.get(state.membership, cid)

  @doc "Member character ids of a group (by join index)."
  def member_ids(state, group_id) do
    case state.groups[group_id] do
      nil -> []
      group -> group |> sorted_members() |> Enum.map(& &1.cid)
    end
  end

  ## Players coming and going

  @doc """
  A player entered a zone (login, or a world change on the same connection).

  `info`: `name, faction, race, class, sex, level, path, guid, connection,
  world_id, world_zone_id, instance_id, position, health, health_max, shield,
  shield_max`.

  On login a grouped member is no longer Disconnected, gets the whole group
  (ServerGroupJoin) and the other members' stats (NexusForever
  PlayerLoggedInHandler). On a world change the group hears the member's new
  world (ServerGroupUpdatePlayerRealm, NexusForever CharacterDirtyRealm job).
  Either way the zone learns its group (ServerEntityGroupAssociation), and the
  next `flush/1` sends the others the member's stats and position: `report/3`
  compares with what is stored here, so it never sees a change that came with
  the entry (NexusForever marks every value it stores, `Character.SetStat`).
  """
  def player_online(state, cid, info) do
    previous = Map.get(state.players, cid)

    login? =
      previous == nil or previous[:online] != true or previous[:connection] != info[:connection]

    # Not for a player without a group: `add_member/3` sends both when it joins.
    grouped? = group_of(state, cid) != nil

    player =
      (previous || %{})
      |> Map.merge(info)
      |> Map.merge(%{online: true, dirty_stats: grouped?, dirty_position: grouped?})

    state = %{
      state
      | players: Map.put(state.players, cid, player),
        names: Map.put(state.names, normalize(info.name), cid)
    }

    case group_of(state, cid) do
      nil ->
        {state, []}

      group_id ->
        {state, marked} = marker_follows(state, state.groups[group_id], previous[:guid], player[:guid])
        group = state.groups[group_id]

        if login? do
          {group, out} = set_member_flags(group, cid, &(&1 &&& bnot(@disconnected)), false, state)
          state = put_group(state, group)
          # The member itself learns its flags and the markers from ServerGroupJoin.
          out = Enum.reject(out ++ marked, &match?({:send, ^cid, _}, &1))

          state = positions_dirty(state, group)

          {state,
           out ++
             joined_packets(state, group, cid) ++
             association(state, cid, group_id) ++ faction_views(state, group, cid, :shown)}
        else
          realm = %ServerGroupUpdatePlayerRealm{
            group_id: group_id,
            target: identity(cid),
            realm_id: BezgelorCore.Realm.id(),
            world_zone_id: player[:world_zone_id] || 0,
            world_id: player[:world_id] || 0
          }

          {state,
           to_members(state, group, realm) ++
             association(state, cid, group_id) ++
             faction_views(state, group, cid, :shown) ++ mentor_level_again(state, group, cid) ++ marked}
        end
    end
  end

  @doc """
  A player logged out (or dropped). Its group keeps it, flagged Disconnected
  (NexusForever PlayerLoggedOutHandler); its pending invites go away.
  """
  def player_offline(state, cid) do
    case state.players[cid] do
      %{online: true} ->
        {state, out0} = end_mentoring(state, cid)
        player = state.players[cid]
        state = put_in(state.players[cid], %{player | online: false})
        {state, out1} = drop_invites_of(state, cid)

        {state, out2} =
          case group_of(state, cid) do
            nil ->
              {%{state | players: Map.delete(state.players, cid)}, []}

            group_id ->
              {group, out} =
                set_member_flags(
                  state.groups[group_id],
                  cid,
                  &(&1 ||| @disconnected),
                  false,
                  state
                )

              {put_group(state, group), out}
          end

        {state, out0 ++ out1 ++ out2}

      _ ->
        {state, []}
    end
  end

  @doc """
  The zone's view of a grouped player (every second): level, health, shield, world,
  position. Stats and position are marked dirty when they changed and sent by
  `flush/1` (NexusForever CharacterDirtyStats / GroupDirtyPosition jobs).
  """
  def report(state, cid, snapshot) do
    case state.players[cid] do
      %{online: true} = player ->
        stats? =
          Enum.any?(
            [:level, :health, :health_max, :shield, :shield_max],
            &(Map.get(snapshot, &1) != Map.get(player, &1))
          )

        moved? =
          Enum.any?(
            [:position, :world_id, :world_zone_id],
            &(Map.get(snapshot, &1) != Map.get(player, &1))
          )

        player =
          player
          |> Map.merge(snapshot)
          |> Map.update!(:dirty_stats, &(&1 or stats?))
          |> Map.update!(:dirty_position, &(&1 or moved?))

        {put_in(state.players[cid], player), []}

      _ ->
        {state, []}
    end
  end

  @doc """
  Send what changed since the last flush: each member's new stats to the other
  members (ServerGroupMemberStatUpdate) and moved members' positions to the
  whole group, one ServerGroupPositionUpdate per world.
  """
  def flush(state) do
    Enum.reduce(state.groups, {state, []}, fn {group_id, group}, {state, out} ->
      members = sorted_members(group)
      dirty = Enum.filter(members, &get_in(state.players, [&1.cid, :dirty_stats]))
      moved = Enum.filter(members, &get_in(state.players, [&1.cid, :dirty_position]))

      stats =
        Enum.flat_map(dirty, fn m ->
          to_members(state, group, stat_update(state, group_id, m), except: m.cid)
        end)

      positions =
        moved
        |> Enum.group_by(&get_in(state.players, [&1.cid, :world_id]))
        |> Enum.flat_map(fn {world_id, ms} ->
          packet = %ServerGroupPositionUpdate{
            group_id: group_id,
            world_id: world_id || 0,
            updates:
              Enum.map(ms, fn m ->
                p = state.players[m.cid]

                %{
                  identity: identity(m.cid),
                  position: p[:position] || {0.0, 0.0, 0.0},
                  world_zone_id: p[:world_zone_id] || 0,
                  flags: if(p[:in_combat], do: 2, else: 0)
                }
              end)
          }

          to_members(state, group, packet)
        end)

      players =
        Enum.reduce(dirty ++ moved, state.players, fn m, players ->
          Map.update!(players, m.cid, &%{&1 | dirty_stats: false, dirty_position: false})
        end)

      {%{state | players: players}, out ++ stats ++ positions}
    end)
  end

  ## Invites

  @doc """
  ClientGroupInvite (NexusForever GroupPlayerInviteHandler.Invite). The inviter
  hears the result (ServerGroupInviteResult), or, inviting without permission,
  the invite goes to the leader as a referral.
  """
  def invite(state, inviter, name, now_ms) do
    invitee = find_online(state, name)

    {state, result, out, referral?} =
      cond do
        not online?(state, inviter) -> {state, @player_not_found, [], false}
        invitee == nil -> {state, @player_not_found, [], false}
        # An ignored player's invite is declined for the invitee, without a word
        # (designed: NexusForever has no ignore checks; Social.Friends).
        ignores?(invitee, inviter) -> {state, @declined, [], false}
        group_of(state, invitee) != nil -> {state, @grouped, [], false}
        Map.has_key?(state.invited, invitee) -> {state, @pending_invite, [], false}
        invitee == inviter -> {state, @not_inviting_self, [], false}
        line = refused_by_module(state, invitee, inviter) -> {state, @declined, [{:send, inviter, line}], false}
        true -> invite_into_group(state, inviter, invitee, now_ms)
      end

    target_name = if invitee, do: state.players[invitee].name, else: name

    reply =
      if referral? do
        %ServerGroupRequestJoinResult{
          group_id: group_of(state, inviter) || 0,
          name: target_name,
          result: result,
          is_join: false
        }
      else
        %ServerGroupInviteResult{
          group_id: group_of(state, inviter) || 0,
          name: target_name,
          result: result
        }
      end

    {state, out ++ [{:send, inviter, reply}]}
  end

  # A server module may keep `joiner` from the group of `member`, or from `member` alone (`BezgelorWorld.ModuleChecks`):
  # the line that says why, or nil.
  defp refused_by_module(state, joiner, member) do
    group = state.groups[group_of(state, member)]
    others = if group, do: Map.keys(group.members), else: [member]
    who = fn cid -> %{id: cid, name: name_of(state, cid), level: get_in(state.players, [cid, :level])} end

    case BezgelorWorld.ModuleChecks.interact_all(:group, who.(joiner), for(cid <- others, cid != joiner, do: who.(cid))) do
      :ok -> nil
      {:deny, text} -> ServerChat.system(text)
    end
  end

  # Does `owner` ignore `other` (their Social.Friends list; ETS, no call)?
  defp ignores?(owner, other), do: BezgelorWorld.Social.Friends.ignores?(owner, other)

  defp invite_into_group(state, inviter, invitee, now_ms) do
    case group_of(state, inviter) do
      nil ->
        {state, group, out} = create_group(state, inviter)
        {state, result, out2} = invite_member(state, group.id, inviter, invitee, now_ms)
        {state, result, out ++ out2, false}

      group_id ->
        group = state.groups[group_id]
        member = group.members[inviter]

        if group.leader == inviter or (member.flags &&& @can_invite) != 0 do
          {state, result, out} = invite_member(state, group_id, inviter, invitee, now_ms)
          {state, result, out, false}
        else
          {state, result, out} = refer_member(state, group_id, inviter, invitee, now_ms)
          {state, result, out, true}
        end
    end
  end

  # Group.InviteMemberAsync.
  defp invite_member(state, group_id, inviter, invitee, now_ms) do
    group = state.groups[group_id]
    member = group.members[inviter]

    cond do
      member == nil ->
        {state, @group_not_found, []}

      group.leader != inviter and (member.flags &&& @can_invite) == 0 ->
        {state, @no_permissions, []}

      Map.has_key?(group.members, invitee) ->
        {state, @grouped, []}

      Map.has_key?(group.invites, invitee) ->
        {state, @pending_invite, []}

      map_size(group.members) >= max_size(group) ->
        {state, @full, []}

      true ->
        invite = %{inviter: inviter, expires: now_ms + @invite_seconds * 1000}
        group = put_in(group.invites[invitee], invite)
        state = put_group(state, group)
        state = %{state | invited: Map.put(state.invited, invitee, group_id)}
        members = sorted_members(group)

        packet = %ServerGroupInviteReceived{
          group_id: group_id,
          leader_index: position(members, group.leader),
          inviter_index: position(members, inviter),
          members: Enum.map(members, &character(state, &1))
        }

        {state, @sent, [{:send, invitee, packet}]}
    end
  end

  @doc """
  ClientGroupInviteResponse (Group.InviteMemberResponseAsync): accepting joins
  the group (unless it filled up); the inviter hears Accepted, Full or Declined.
  """
  def invite_response(state, invitee, group_id, accept?) do
    with %{} = group <- state.groups[group_id],
         %{inviter: inviter} <- group.invites[invitee] do
      state = remove_invite(state, group_id, invitee)
      group = state.groups[group_id]

      {state, result, out} =
        cond do
          not accept? -> {state, @declined, []}
          map_size(group.members) >= max_size(group) -> {state, @full, []}
          group_of(state, invitee) != nil -> {state, @grouped, []}
          line = refused_by_module(state, invitee, group.leader) -> {state, @declined, [{:send, invitee, line}]}
          true -> add_member(state, group_id, invitee)
        end

      reply = %ServerGroupInviteResult{
        group_id: group_id,
        name: name_of(state, invitee),
        result: result
      }

      {state, out2} = disband_if_alone(state, group_id)
      {state, out ++ [{:send, inviter, reply}] ++ out2}
    else
      _ -> {state, []}
    end
  end

  @doc "Expire invites and join requests older than 30 s (Group.InvitesExpireAsync / RequestMemberExpireAsync)."
  def expire(state, now_ms) do
    Enum.reduce(Map.keys(state.groups), {state, []}, fn group_id, {state, out} ->
      group = state.groups[group_id]

      {state, out1} =
        group.invites
        |> Enum.filter(fn {_, invite} -> invite.expires <= now_ms end)
        |> Enum.reduce({state, []}, fn {invitee, invite}, {state, out} ->
          state = remove_invite(state, group_id, invitee)

          {state,
           out ++
             [
               {:send, invite.inviter,
                %ServerGroupInviteResult{
                  group_id: group_id,
                  name: name_of(state, invitee),
                  result: @expired_inviter
                }},
               {:send, invitee,
                %ServerGroupInviteResult{
                  group_id: group_id,
                  name: name_of(state, invite.inviter),
                  result: 10
                }}
             ]}
        end)

      {state, out2} =
        case state.groups[group_id] do
          %{request: %{expires: expires} = request} = group when expires <= now_ms ->
            out = [
              {:send, request.requester,
               request_result(
                 group_id,
                 name_of(state, request.requestee),
                 @expired_inviter,
                 request.type
               )},
              {:send, group.leader,
               request_result(group_id, name_of(state, request.requestee), 10, request.type)}
            ]

            {put_group(state, %{group | request: nil}), out}

          _ ->
            {state, []}
        end

      {state, out3} = if out1 != [], do: disband_if_alone(state, group_id), else: {state, []}
      {state, out ++ out1 ++ out2 ++ out3}
    end)
  end

  ## Join requests and referrals

  @doc """
  ClientGroupRequestJoin (NexusForever GroupMemberRequestHandler): ask to join
  `name`'s group. If `name` isn't grouped this is an invite to them instead.
  """
  def request_join(state, requester, name, now_ms) do
    target = find_online(state, name)

    {state, result, out, request?} =
      cond do
        not online?(state, requester) ->
          {state, @player_not_found, [], true}

        group_of(state, requester) != nil ->
          {state, @grouped, [], true}

        target == nil ->
          {state, @player_not_found, [], true}

        target == requester ->
          {state, @not_inviting_self, [], true}

        ignores?(target, requester) ->
          {state, @declined, [], true}

        line = refused_by_module(state, requester, target) ->
          {state, @declined, [{:send, requester, line}], true}

        group_of(state, target) == nil ->
          {state, group, out} = create_group(state, requester)
          {state, result, out2} = invite_member(state, group.id, requester, target, now_ms)
          {state, result, out ++ out2, false}

        true ->
          {state, result, out} =
            request_member(state, group_of(state, target), requester, requester, :request, now_ms)

          {state, result || @sent, out, true}
      end

    target_name = if target, do: name_of(state, target), else: name

    reply =
      if request?,
        do: request_result(group_of(state, target || 0) || 0, target_name, result, :request),
        else: %ServerGroupInviteResult{
          group_id: group_of(state, requester) || 0,
          name: target_name,
          result: result
        }

    {state, out ++ [{:send, requester, reply}]}
  end

  # Group.ReferMemberAsync.
  defp refer_member(state, group_id, referer, referee, now_ms) do
    group = state.groups[group_id]

    if (group.flags &&& @referrals_closed) != 0 do
      {state, @not_accepting_requests, []}
    else
      {state, result, out} = request_member(state, group_id, referer, referee, :referral, now_ms)
      {state, result || @sent_to_leader, out}
    end
  end

  # Group.RequestMemberAsync; nil result = request sent.
  defp request_member(state, group_id, requester, requestee, type, now_ms) do
    group = state.groups[group_id]
    leader = group.members[group.leader]

    cond do
      type == :request and (group.flags &&& @join_request_closed) != 0 ->
        {state, @not_accepting_requests, []}

      Map.has_key?(group.members, requestee) ->
        {state, @grouped, []}

      group.request != nil and group.request.requestee == requestee ->
        {state, @invited_you, []}

      group.request != nil ->
        {state, @busy, []}

      map_size(group.members) >= max_size(group) ->
        {state, @full, []}

      leader == nil or (leader.flags &&& @disconnected) != 0 ->
        {state, @leader_offline, []}

      true ->
        request = %{
          requester: requester,
          requestee: requestee,
          type: type,
          expires: now_ms + @invite_seconds * 1000
        }

        state = put_group(state, %{group | request: request})

        packet =
          case type do
            :request ->
              %ServerGroupRequestJoinResponse{
                group_id: group_id,
                member: %{
                  identity: identity(requestee),
                  flags: 0,
                  character: character(state, requestee),
                  index: 0
                }
              }

            :referral ->
              %ServerGroupReferral{
                group_id: group_id,
                invitee: identity(requestee),
                name: name_of(state, requestee)
              }
          end

        {state, nil, [{:send, group.leader, packet}]}
    end
  end

  @doc "ClientGroupRequestJoinResponse (Group.RequestMemberResponseAsync): the leader answers a request or referral."
  def request_join_response(state, respondent, group_id, accept?) do
    with %{request: %{} = request} = group <- state.groups[group_id],
         true <- group.leader == respondent do
      state = put_group(state, %{group | request: nil})
      line = accept? && refused_by_module(state, request.requestee, group.leader)
      accept? = accept? and !line

      {state, out} =
        if accept? and group_of(state, request.requestee) == nil and
             online?(state, request.requestee),
           do:
             add_member(state, group_id, request.requestee) |> then(fn {s, _r, o} -> {s, o} end),
           else: {state, []}

      result = if accept?, do: @accepted, else: @declined
      target = if request.type == :request, do: respondent, else: request.requestee

      refused = if line, do: for(cid <- Enum.uniq([respondent, request.requester]), do: {:send, cid, line}), else: []

      {state,
       out ++
         refused ++
         [
           {:send, request.requester,
            request_result(group_id, name_of(state, target), result, request.type)}
         ]}
    else
      _ -> {state, []}
    end
  end

  defp request_result(group_id, name, result, type),
    do: %ServerGroupRequestJoinResult{
      group_id: group_id,
      name: name,
      result: result,
      is_join: type == :request
    }

  ## Leaving, kicking, disbanding, promoting

  @doc """
  ClientGroupLeave: leave, or (`disband?`, leader only) disband. The player
  hears ServerGroupActionResult (LeaveSuccess, DisbandSuccess/Failed).
  """
  def leave(state, cid, group_id, disband?) do
    case state.groups[group_id] do
      nil ->
        {state, [{:send, cid, action_result(group_id, cid, @invalid_group)}]}

      group when disband? ->
        if group.leader == cid do
          {state, out} = disband(state, group_id)
          {state, out ++ [{:send, cid, action_result(group_id, cid, @disband_success)}]}
        else
          {state, [{:send, cid, action_result(group_id, cid, @disband_failed)}]}
        end

      group ->
        if Map.has_key?(group.members, cid) do
          {state, out} = remove_member(state, group_id, cid, @left)
          {state, out ++ [{:send, cid, action_result(group_id, cid, @leave_success)}]}
        else
          {state, [{:send, cid, action_result(group_id, cid, @invalid_group)}]}
        end
    end
  end

  @doc "ClientGroupKick (Group.KickMemberAsync): needs CanKick."
  def kick(state, kicker, group_id, kicked) do
    {state, result, out} =
      with %{} = group <- state.groups[group_id],
           %{} = member <- group.members[kicker] do
        cond do
          (member.flags &&& @can_kick) == 0 ->
            {state, @kick_failed, []}

          not Map.has_key?(group.members, kicked) ->
            {state, @invalid_group, []}

          true ->
            remove_member(state, group_id, kicked, @kicked)
            |> then(fn {s, o} -> {s, @kick_success, o} end)
        end
      else
        _ -> {state, @invalid_group, []}
      end

    {state, out ++ [{:send, kicker, action_result(group_id, kicked, result)}]}
  end

  @doc "ClientGroupPromote (Group.PromoteMemberAsync): leader only."
  def promote(state, promoter, group_id, promotee) do
    {state, result, out} =
      case state.groups[group_id] do
        nil ->
          {state, @invalid_group, []}

        group ->
          cond do
            group.leader != promoter ->
              {state, @promote_failed, []}

            not Map.has_key?(group.members, promotee) ->
              {state, @invalid_group, []}

            true ->
              do_promote(state, group, promotee)
              |> then(fn {s, o} -> {s, @promote_success, o} end)
          end
      end

    {state, out ++ [{:send, promoter, action_result(group_id, promotee, result)}]}
  end

  @doc """
  ClientGroupSetRole (Group.SetMemberFlagsAsync): toggle `flags` on a member
  (roles, ready check answers; the leader or raid assistants for others).
  """
  def set_role(state, updater, group_id, target, flags) do
    {state, result, out} =
      with %{} = group <- state.groups[group_id],
           %{} = member <- group.members[target] do
        if group.leader != updater and not can_set_flags?(member, updater, flags) do
          {state, @member_flags_failed, []}
        else
          toggle =
            if (member.flags &&& flags) == 0, do: &(&1 ||| flags), else: &(&1 &&& bnot(flags))

          {group, out} = set_member_flags(group, target, toggle, false, state)
          {put_group(state, group), @member_flags_success, out}
        end
      else
        _ -> {state, @invalid_group, []}
      end

    {state, out ++ [{:send, updater, action_result(group_id, target, result)}]}
  end

  defp can_set_flags?(member, updater, flags) do
    cond do
      (member.flags &&& @role_locked) != 0 -> false
      (member.flags &&& @raid_assistant) != 0 -> true
      member.cid != updater -> false
      true -> (flags &&& (@role_flags ||| @has_set_ready ||| @ready)) == flags
    end
  end

  @doc """
  ClientGroupMentor (`GroupLib.AcceptMentoring`, not in NexusForever): `mentor`
  plays at the level of `mentee`, a lower-level member online (retail mentoring).
  The group hears it (ServerGroupMentor) and the mentor's zone scales it
  (`{:mentor_level, ...}`, BezgelorWorld.LevelScaling). A mentor mentors one member
  at a time: a new mentee replaces the old one.
  """
  def mentor(state, mentor, group_id, mentee) do
    with %{} = group <- state.groups[group_id],
         %{} <- group.members[mentor] || {:error, @mentoring_invalid_mentor},
         true <- mentor != mentee || {:error, @mentoring_self},
         %{} <- group.members[mentee] || {:error, @mentoring_invalid_mentee},
         true <- online?(state, mentee) || {:error, @mentoring_invalid_mentee},
         level when is_integer(level) <- mentee_level(state, mentee),
         true <- level < (get_in(state.players, [mentor, :level]) || 1) ||
                   {:error, @mentoring_invalid_mentee} do
      {state, ended} = end_mentoring_as_mentor(state, mentor)
      group = state.groups[group_id]
      group = put_in(group.members[mentor][:mentee], mentee)
      state = put_group(state, group)

      packet = %ServerGroupMentor{
        group_id: group_id,
        member_index: group.members[mentor].index,
        mentor: identity(mentor),
        mentee: identity(mentee)
      }

      {state, ended ++ to_members(state, group, packet) ++ [{:mentor_level, mentor, level}]}
    else
      {:error, result} -> {state, [{:send, mentor, action_result(group_id, mentee, result)}]}
      _ -> {state, [{:send, mentor, action_result(group_id, mentee, @invalid_group)}]}
    end
  end

  @doc """
  ClientGroupCancelMentoring (`GroupLib.CancelMentoring`): the mentor, or its
  mentee, ends the mentoring it is part of.
  """
  def cancel_mentoring(state, cid, group_id) do
    if group_of(state, cid) == group_id, do: end_mentoring(state, cid), else: {state, []}
  end

  # Every mentoring `cid` is part of ends: as mentor, or as someone's mentee.
  defp end_mentoring(state, cid) do
    {state, out} = end_mentoring_as_mentor(state, cid)

    with group_id when group_id != nil <- group_of(state, cid),
         %{} = group <- state.groups[group_id] do
      group.members
      |> Map.values()
      |> Enum.filter(&(Map.get(&1, :mentee) == cid))
      |> Enum.reduce({state, out}, fn m, {state, out} ->
        {state, more} = end_mentoring_as_mentor(state, m.cid)
        {state, out ++ more}
      end)
    else
      _ -> {state, out}
    end
  end

  defp end_mentoring_as_mentor(state, mentor) do
    with group_id when group_id != nil <- group_of(state, mentor),
         %{} = group <- state.groups[group_id],
         %{mentee: mentee} = member when mentee != nil <- group.members[mentor] do
      group = put_in(group.members[mentor], Map.delete(member, :mentee))
      state = put_group(state, group)

      packet = %ServerGroupMentor{
        group_id: group_id,
        member_index: member.index,
        mentor: identity(mentor),
        mentee: identity(mentee),
        cancel: true
      }

      level = if online?(state, mentor), do: [{:mentor_level, mentor, nil}], else: []
      {state, to_members(state, group, packet) ++ level}
    else
      _ -> {state, []}
    end
  end

  # A mentor entering another zone is scaled there again (a zone keeps a player's
  # effective level only while it is in it).
  defp mentor_level_again(state, group, cid) do
    with %{mentee: mentee} when mentee != nil <- group.members[cid],
         level when is_integer(level) <- mentee_level(state, mentee) do
      [{:mentor_level, cid, level}]
    else
      _ -> []
    end
  end

  defp mentee_level(state, cid), do: get_in(state.players, [cid, :level])

  @doc "ClientGroupFlagsChanged (Group.SetGroupFlagsAsync): leader only; converting to a raid raises the size to 20."
  def set_flags(state, cid, group_id, flags) do
    {state, result, out} =
      case state.groups[group_id] do
        %{leader: ^cid} = group ->
          to_raid? = (group.flags &&& @raid) == 0 and (flags &&& @raid) != 0
          group = %{group | flags: flags}
          state = put_group(state, group)

          out =
            to_members(state, group, %ServerGroupFlagsChanged{group_id: group_id, flags: flags})

          out =
            if to_raid?,
              do:
                out ++
                  to_members(state, group, %ServerGroupMaxSizeChange{
                    group_id: group_id,
                    flags: flags,
                    max_size: max_size(group)
                  }),
              else: out

          {state, @flags_success, out}

        nil ->
          {state, @invalid_group, []}

        _ ->
          {state, @flags_failed, []}
      end

    {state, out ++ [{:send, cid, action_result(group_id, cid, result)}]}
  end

  @doc "ClientGroupLootRulesChange (Group.SetLootRulesAsync): leader only."
  def set_loot_rules(state, cid, group_id, rules) do
    {state, result, out} =
      case state.groups[group_id] do
        nil ->
          {state, @invalid_group, []}

        %{leader: ^cid} = group ->
          group =
            Map.merge(
              group,
              Map.take(rules, [:loot_rule, :loot_rule_threshold, :loot_threshold, :harvest_rule])
            )

          state = put_group(state, group)

          packet = %ServerGroupLootRulesChange{
            group_id: group_id,
            loot_rule: group.loot_rule,
            loot_rule_threshold: group.loot_rule_threshold,
            loot_threshold: group.loot_threshold,
            harvest_rule: group.harvest_rule
          }

          {state, @change_settings_success, to_members(state, group, packet)}

        group ->
          if Map.has_key?(group.members, cid),
            do: {state, @change_settings_failed, []},
            else: {state, @invalid_group, []}
      end

    {state, out ++ [{:send, cid, action_result(group_id, cid, result)}]}
  end

  @doc """
  ClientGroupSendReadyCheck (Group.StartReadyCheckAsync): the leader (or, in a
  raid, an assistant / main tank / main assist) asks everyone; members are
  flagged Pending and answer with ClientGroupSetRole (Ready / HasSetReady).
  """
  def ready_check(state, cid, group_id, message) do
    with %{} = group <- state.groups[group_id],
         %{} = initiator <- group.members[cid] do
      allowed? =
        group.leader == cid or
          ((group.flags &&& @raid) != 0 and (initiator.flags &&& @can_ready_check) != 0)

      if allowed? do
        {group, out} =
          Enum.reduce(Map.keys(group.members), {group, []}, fn member_cid, {group, out} ->
            group =
              update_in(
                group.members[member_cid].flags,
                &(&1 &&& bnot(@has_set_ready ||| @ready))
              )

            {group, o} = set_member_flags(group, member_cid, &(&1 ||| @pending), false, state)
            {group, out ++ o}
          end)

        state = put_group(state, group)

        check = %ServerGroupSendReadyCheck{
          group_id: group_id,
          invoker: identity(cid),
          message: message
        }

        {state, out ++ to_members(state, group, check)}
      else
        {state, [{:send, cid, action_result(group_id, cid, @ready_check_failed)}]}
      end
    else
      _ -> {state, [{:send, cid, action_result(group_id, cid, @invalid_group)}]}
    end
  end

  # A member's unit has another id in the next world (`BezgelorCore.EntityId.next_player/1`): the target
  # marker it carries goes with it.
  defp marker_follows(state, group, old, new) when old != nil and old != new do
    case Enum.find(group.markers, fn {_marker, unit_id} -> unit_id == old end) do
      {marker, _} ->
        group = %{group | markers: Map.put(group.markers, marker, new)}

        {put_group(state, group),
         to_members(state, group, %ServerGroupMarkUnit{group_id: group.id, marker: marker, unit_id: new})}

      nil ->
        {state, []}
    end
  end

  defp marker_follows(state, _group, _old, _new), do: {state, []}

  @doc "ClientGroupMarkUnit (Group.SetTargetMarkerAsync): mark (unit_id) or clear (0) a target marker 1..8."
  def mark(state, cid, marker, unit_id) do
    with group_id when not is_nil(group_id) <- group_of(state, cid),
         group = state.groups[group_id],
         %{} = member <- group.members[cid] do
      cond do
        (member.flags &&& @can_mark) == 0 ->
          {state, [{:send, cid, action_result(group_id, cid, @marking_not_permitted)}]}

        marker < 1 or marker > 8 ->
          {state, [{:send, cid, action_result(group_id, cid, @invalid_mark_target)}]}

        unit_id == 0 and not Map.has_key?(group.markers, marker) ->
          {state, [{:send, cid, action_result(group_id, cid, @invalid_mark_target)}]}

        unit_id == 0 ->
          group = %{group | markers: Map.delete(group.markers, marker)}
          state = put_group(state, group)

          {state,
           to_members(state, group, %ServerGroupMarkUnit{
             group_id: group_id,
             marker: marker,
             unit_id: 0
           })}

        true ->
          # A unit carries one marker: its old marker is cleared first.
          {cleared, markers} =
            Enum.split_with(group.markers, fn {m, u} -> u == unit_id and m != marker end)

          group = %{group | markers: markers |> Map.new() |> Map.put(marker, unit_id)}
          state = put_group(state, group)

          out =
            Enum.flat_map(cleared, fn {m, _} ->
              to_members(state, group, %ServerGroupMarkUnit{
                group_id: group_id,
                marker: m,
                unit_id: 0
              })
            end) ++
              to_members(state, group, %ServerGroupMarkUnit{
                group_id: group_id,
                marker: marker,
                unit_id: unit_id
              })

          {state, out}
      end
    else
      _ -> {state, [{:send, cid, action_result(0, cid, @not_in_group)}]}
    end
  end

  @doc """
  ClientZoneMapPing: a member pinged the zone map at `position` (world coordinates). The
  other online members in the same world get ServerZoneMapPing with the pinger's identity
  (designed: who sees a ping is not recorded; the client shows a ping only for a player
  unit it knows, and the position is in the pinger's world). The pinger's own client shows
  its ping as it sends it, so the pinger is not sent one. Outside a group nothing is sent.
  """
  def map_ping(state, cid, {x, y, z} = position)
      when is_float(x) and is_float(y) and is_float(z) do
    with group_id when not is_nil(group_id) <- group_of(state, cid),
         %{online: true, world_id: world_id} when is_integer(world_id) <- state.players[cid] do
      ping = %ServerZoneMapPing{pinger: identity(cid), position: position}

      out =
        for {:send, member, _} = send <-
              to_members(state, state.groups[group_id], ping, except: cid),
            get_in(state.players, [member, :world_id]) == world_id,
            do: send

      {state, out}
    else
      _ -> {state, []}
    end
  end

  def map_ping(state, _cid, _position), do: {state, []}

  @doc """
  Party chat (ChatChannelType Party 7): the line goes to the other online
  members as ServerChat (NexusForever ChatChannelTextHandler: sender excluded,
  chat id 0 for a channel the client keeps itself, the sender's unit for the
  chat bubble). Outside a group nothing is sent.
  """
  def party_chat(state, cid, name, guid, text) do
    case group_of(state, cid) do
      nil ->
        {state, []}

      group_id ->
        line = %ServerChat{
          channel_type: 7,
          chat_id: 0,
          from_realm_id: BezgelorCore.Realm.id(),
          from_id: cid,
          from_name: name,
          text: text,
          unit_id: guid
        }

        {state, to_members(state, state.groups[group_id], line, except: cid)}
    end
  end

  ## Matching

  @doc """
  Put matched players into one group (designed; NexusForever's matching only
  links a match to a group that already exists). `cids` are the players of an
  accepted match, `leader` the party leader or the oldest request.

  The group they end up in is the largest existing group made up *only* of
  matched players (a party that queued together keeps its group, others join
  it); with none, a new group led by `leader`. Players in other groups leave
  them first (a group with outside members keeps those members). The group is
  not an open-world group (`NexusForever Group.Flags.OpenWorld`): it must not
  disband when it drops to two members inside the instance.

  `roles` maps a character to the role the finder gave it (`Matching.Roles`:
  Tank 1, Healer 2, DPS 4); each member gets that role flag, so the group frame
  shows who tanks, heals and deals damage (`set_finder_roles/3`). Returns
  `{state, group_id, out}`.
  """
  def form_group(state, cids, leader, roles \\ %{}) do
    wanted = MapSet.new(cids)

    contained =
      for {id, group} <- state.groups,
          members = Map.keys(group.members),
          members != [],
          Enum.all?(members, &MapSet.member?(wanted, &1)),
          do: {id, length(members)}

    {state, group_id, out} =
      case Enum.max_by(contained, fn {id, n} -> {n, -id} end, fn -> nil end) do
        {id, _} ->
          {state, id, []}

        nil ->
          {state, group, out} = create_group(state, leader)
          {state, group.id, out}
      end

    {state, out} =
      Enum.reduce(cids, {state, out}, fn cid, {state, out} ->
        case group_of(state, cid) do
          ^group_id ->
            {state, out}

          nil ->
            {state, _result, more} = add_member(state, group_id, cid)
            {state, out ++ more}

          other ->
            {state, left} = remove_member(state, other, cid, @left)
            {state, _result, more} = add_member(state, group_id, cid)
            {state, out ++ left ++ more}
        end
      end)

    group = state.groups[group_id]
    group = %{group | flags: group.flags &&& bnot(@open_world)}
    state = put_group(state, group)
    out = out ++ to_members(state, group, %ServerGroupFlagsChanged{group_id: group_id, flags: group.flags})

    {state, more} = set_finder_roles(state, group_id, Map.take(roles, cids))
    {state, group_id, out ++ more}
  end

  @doc """
  A character's group for the group finder: `%{group_id, leader, members:
  [%{cid, name, level, class, faction, online}]}` or nil when ungrouped.
  """
  def group_info_of(state, cid) do
    with group_id when is_integer(group_id) <- group_of(state, cid),
         %{} = group <- state.groups[group_id] do
      %{
        group_id: group_id,
        leader: group.leader,
        members:
          for m <- sorted_members(group) do
            p = Map.get(state.players, m.cid, %{})

            %{
              cid: m.cid,
              name: p[:name] || "",
              level: p[:level] || 1,
              class: p[:class] || 0,
              faction: p[:faction] || 0,
              online: online?(state, m.cid)
            }
          end
      }
    else
      _ -> nil
    end
  end

  @doc """
  Add a player to an existing group (a replacement found by the group finder),
  with the role the finder gave it (0: none, see `form_group/4`). `{state, out}`.
  """
  def add_to_group(state, group_id, cid, role \\ 0) do
    {state, out} =
      case {state.groups[group_id], group_of(state, cid)} do
        {nil, _} ->
          {state, []}

        {_group, ^group_id} ->
          {state, []}

        {_group, nil} ->
          {state, _result, out} = add_member(state, group_id, cid)
          {state, out}

        {_group, other} ->
          {state, left} = remove_member(state, other, cid, @left)
          {state, _result, out} = add_member(state, group_id, cid)
          {state, left ++ out}
      end

    {state, more} = set_finder_roles(state, group_id, %{cid => role})
    {state, out ++ more}
  end

  @doc """
  The role flag (GroupMemberInfoFlags Tank 0x20, Healer 0x40, DPS 0x80) for a
  group finder role (`Matching.Roles` Tank 1, Healer 2, DPS 4); 0 for none.
  """
  def finder_role_flag(1), do: @tank
  def finder_role_flag(2), do: @healer
  def finder_role_flag(4), do: @dps
  def finder_role_flag(_), do: 0

  # The finder's roles replace whatever role flags the members had: the group
  # hears ServerGroupMemberFlagsChanged for each (Group_MemberFlagsChanged in Lua).
  defp set_finder_roles(state, group_id, roles) do
    Enum.reduce(roles, {state, []}, fn {cid, role}, {state, out} ->
      group = state.groups[group_id]
      flag = finder_role_flag(role)

      if flag == 0 or is_nil(group) or is_nil(group.members[cid]) or
           (group.members[cid].flags &&& @role_flags) == flag do
        {state, out}
      else
        {group, more} = set_member_flags(group, cid, &((&1 &&& bnot(@role_flags)) ||| flag), false, state)
        {put_group(state, group), out ++ more}
      end
    end)
  end

  ## Internals

  defp create_group(state, leader) do
    group = %{
      id: state.next_id,
      flags: @open_world,
      leader: leader,
      members: %{},
      invites: %{},
      request: nil,
      # Items below the threshold (grey and white) are free for all; green and up
      # (loot_threshold 3, ItemQuality Good) are need before greed. NexusForever's
      # Group.Initialise rolls everything (loot_rule 2), which made a party roll on grey
      # vendor trash (production report 25, bez-uooz); no retail default is in evidence.
      # Designed: docs/design/designed-values.md, Group loot.
      loot_rule: 0,
      loot_rule_threshold: 2,
      loot_threshold: 3,
      harvest_rule: 1,
      markers: %{}
    }

    state = put_group(%{state | next_id: state.next_id + 1}, group)
    {state, _result, out} = add_member(state, group.id, leader)
    {state, state.groups[group.id], out}
  end

  # Group.AddMemberAsync + Character.AddGroupAsync: the new member gets the
  # group (ServerGroupJoin) and the others' stats; the others get the new member
  # (ServerGroupMemberAdd) and its stats; the zone learns its group.
  defp add_member(state, group_id, cid) do
    group = state.groups[group_id]
    index = next_index(group)
    flags = if group.leader == cid, do: @admin_flags, else: @member_flags
    flags = if online?(state, cid), do: flags, else: flags ||| @disconnected
    member = %{cid: cid, index: index, flags: flags}
    group = put_in(group.members[cid], member)
    state = put_group(state, group)
    state = %{state | membership: Map.put(state.membership, cid, group_id)}
    state = positions_dirty(state, group)

    add = %ServerGroupMemberAdd{group_id: group_id, member: member_info(state, member)}

    out =
      joined_packets(state, group, cid) ++
        association(state, cid, group_id) ++
        to_members(state, group, add, except: cid) ++
        to_members(state, group, stat_update(state, group_id, member), except: cid) ++
        faction_views(state, group, cid, :shown)

    {state, @accepted, out}
  end

  # Everyone's position goes out at the next flush (for a newcomer; NexusForever
  # sends every member's position each second, this only on change and join).
  defp positions_dirty(state, group) do
    players =
      Enum.reduce(Map.keys(group.members), state.players, fn member, players ->
        if Map.has_key?(players, member),
          do: Map.update!(players, member, &Map.put(&1, :dirty_position, true)),
          else: players
      end)

    %{state | players: players}
  end

  # GroupMemberJoinedHandler: ServerGroupJoin to the member, then every other
  # member's stats.
  defp joined_packets(state, group, cid) do
    join = %ServerGroupJoin{target: identity(cid), group: group_info(state, group)}

    stats =
      group
      |> sorted_members()
      |> Enum.reject(&(&1.cid == cid))
      |> Enum.map(&{:send, cid, stat_update(state, group.id, &1)})

    [{:send, cid, join} | stats]
  end

  # Group.RemoveMemberAsync.
  defp remove_member(state, group_id, cid, reason) do
    group = state.groups[group_id]

    cond do
      map_size(group.members) <= 2 and (group.flags &&& @open_world) != 0 ->
        disband(state, group_id)

      group.leader == cid ->
        case group |> sorted_members() |> Enum.find(&(&1.cid != cid)) do
          nil ->
            disband(state, group_id)

          new_leader ->
            {state, out} = do_promote(state, group, new_leader.cid)
            {state, out2} = remove_member_now(state, group_id, cid, reason)
            {state, out ++ out2}
        end

      true ->
        remove_member_now(state, group_id, cid, reason)
    end
  end

  # Character.RemoveGroupAsync (ServerGroupLeave to the member, association
  # cleared) and GroupMemberRemovedHandler (ServerGroupRemove to the group, the
  # leaving member included).
  defp remove_member_now(state, group_id, cid, reason) do
    {state, mentoring} = end_mentoring(state, cid)
    group = state.groups[group_id]
    remove = %ServerGroupRemove{group_id: group_id, target: identity(cid), reason: reason}

    out =
      mentoring ++
        [{:send, cid, %ServerGroupLeave{group_id: group_id, reason: reason}}] ++
        association(state, cid, 0) ++
        to_members(state, group, remove) ++ faction_views(state, group, cid, :real)

    group = %{group | members: Map.delete(group.members, cid)}
    state = put_group(state, group)
    state = %{state | membership: Map.delete(state.membership, cid)}
    {forget_offline(state, cid), out}
  end

  # Group.DisbandAsync: every member gets ServerGroupLeave (Disband).
  defp disband(state, group_id) do
    # Mentors scale back; the group's clients drop it with the group.
    mentoring =
      for %{cid: cid, mentee: mentee} <- Map.values(state.groups[group_id].members),
          mentee != nil,
          online?(state, cid),
          do: {:mentor_level, cid, nil}

    group = state.groups[group_id]

    out =
      group
      |> sorted_members()
      |> Enum.flat_map(fn m ->
        [{:send, m.cid, %ServerGroupLeave{group_id: group_id, reason: @disband}}] ++
          association(state, m.cid, 0)
      end)

    out =
      out ++ (group |> sorted_members() |> Enum.flat_map(&seen_by(state, group, &1.cid, :real)))

    state =
      Enum.reduce(Map.keys(group.invites), state, &%{&2 | invited: Map.delete(&2.invited, &1)})

    state =
      Enum.reduce(
        Map.keys(group.members),
        %{state | groups: Map.delete(state.groups, group_id)},
        fn cid, state ->
          forget_offline(%{state | membership: Map.delete(state.membership, cid)}, cid)
        end
      )

    {state, mentoring ++ out}
  end

  # A one-member group whose invite was declined or expired disbands (designed;
  # see the moduledoc).
  defp disband_if_alone(state, group_id) do
    case state.groups[group_id] do
      %{members: members, invites: invites, request: nil}
      when map_size(members) == 1 and map_size(invites) == 0 ->
        disband(state, group_id)

      _ ->
        {state, []}
    end
  end

  # Group.PromoteMemberAsync: the old leader loses and the new one gains the
  # admin flags (ServerGroupMemberFlagsChanged, from promotion), then
  # ServerGroupPromote.
  defp do_promote(state, group, promotee) do
    {group, out1} =
      set_member_flags(group, group.leader, &(&1 &&& bnot(@admin_flags)), true, state)

    group = %{group | leader: promotee}
    {group, out2} = set_member_flags(group, promotee, &(&1 ||| @admin_flags), true, state)
    state = put_group(state, group)

    promote = %ServerGroupPromote{
      group_id: group.id,
      leader_index: group.members[promotee].index,
      leader: identity(promotee)
    }

    {state, out1 ++ out2 ++ to_members(state, group, promote)}
  end

  # GroupMember.SetFlagAsync / RemoveFlagAsync: everyone hears the member's flags.
  defp set_member_flags(group, cid, fun, from_promotion?, state) do
    case group.members[cid] do
      nil ->
        {group, []}

      member ->
        member = %{member | flags: fun.(member.flags)}
        group = put_in(group.members[cid], member)

        packet = %ServerGroupMemberFlagsChanged{
          group_id: group.id,
          target: identity(cid),
          flags: member.flags,
          from_promotion: from_promotion?
        }

        {group, to_members(state, group, packet)}
    end
  end

  defp remove_invite(state, group_id, invitee) do
    state = update_in(state.groups[group_id].invites, &Map.delete(&1, invitee))

    if state.invited[invitee] == group_id,
      do: %{state | invited: Map.delete(state.invited, invitee)},
      else: state
  end

  # Invites to or from a player going offline are dropped.
  defp drop_invites_of(state, cid) do
    Enum.reduce(Map.keys(state.groups), {state, []}, fn group_id, {state, out} ->
      group = state.groups[group_id]

      stale =
        group.invites
        |> Enum.filter(fn {invitee, invite} -> invitee == cid or invite.inviter == cid end)
        |> Enum.map(&elem(&1, 0))

      state = Enum.reduce(stale, state, &remove_invite(&2, group_id, &1))

      state =
        case state.groups[group_id].request do
          %{requester: ^cid} -> put_group(state, %{state.groups[group_id] | request: nil})
          %{requestee: ^cid} -> put_group(state, %{state.groups[group_id] | request: nil})
          _ -> state
        end

      {state, out2} = if stale != [], do: disband_if_alone(state, group_id), else: {state, []}
      {state, out ++ out2}
    end)
  end

  defp forget_offline(state, cid) do
    case state.players[cid] do
      %{online: false} -> %{state | players: Map.delete(state.players, cid)}
      _ -> state
    end
  end

  defp put_group(state, group), do: %{state | groups: Map.put(state.groups, group.id, group)}

  defp next_index(group) do
    used = group.members |> Map.values() |> MapSet.new(& &1.index)
    Stream.iterate(1, &(&1 + 1)) |> Enum.find(&(not MapSet.member?(used, &1)))
  end

  defp max_size(group), do: if((group.flags &&& @raid) != 0, do: 20, else: 5)

  defp sorted_members(group), do: group.members |> Map.values() |> Enum.sort_by(& &1.index)

  defp position(members, cid), do: Enum.find_index(members, &(&1.cid == cid)) || 0

  defp to_members(state, group, packet, opts \\ []) do
    except = Keyword.get(opts, :except)

    for m <- sorted_members(group),
        m.cid != except,
        online?(state, m.cid),
        do: {:send, m.cid, packet}
  end

  # ServerEntityGroupAssociation to the member's zone (NexusForever
  # PlayerGroupAssociationUpdatedHandler: EnqueueToVisible, self included).
  defp association(state, cid, group_id) do
    case state.players[cid] do
      %{online: true, guid: guid, world_id: world_id} = p
      when is_integer(guid) and is_integer(world_id) ->
        [
          {:zone, {world_id, p[:instance_id] || 1},
           %ServerEntityGroupAssociation{unit_id: guid, group_id: group_id}}
        ]

      _ ->
        []
    end
  end

  # Members of the two factions in one group (designed; docs/design/designed-values.md,
  # "Groups"). The client works out friend and foe from the factions it was told, and the
  # Dominion's rows call Exile players hostile, so each member's client is told that its
  # groupmates of the other faction are of its own (ServerEntityFaction, to that one client
  # only; the server keeps everyone's faction). A zone creates every player of the instance
  # for every other, with its own faction, so this goes out again whenever a member enters a
  # zone, and the real faction when the membership ends.
  #
  # `cid` and each groupmate in its zone instance, both ways.
  defp faction_views(state, group, cid, mode) do
    seen_by(state, group, cid, mode) ++
      for m <- sorted_members(group),
          m.cid != cid,
          view <- view(state, m.cid, cid, mode),
          do: view
  end

  # What `viewer` is told about every other member in its zone instance.
  defp seen_by(state, group, viewer, mode) do
    for m <- sorted_members(group),
        m.cid != viewer,
        view <- view(state, viewer, m.cid, mode),
        do: view
  end

  defp view(state, viewer, shown, mode) do
    with %{online: true, faction: own, world_id: world, instance_id: instance} <-
           state.players[viewer],
         %{online: true, faction: theirs, guid: guid, world_id: ^world, instance_id: ^instance}
         when is_integer(guid) and theirs != own <- state.players[shown] do
      faction = if mode == :shown, do: own, else: theirs
      [{:send, viewer, %ServerEntityFaction{unit_id: guid, faction: faction}}]
    else
      _ -> []
    end
  end

  defp action_result(group_id, cid, result),
    do: %ServerGroupActionResult{group_id: group_id, target: identity(cid), result: result}

  defp stat_update(state, group_id, member),
    do: %ServerGroupMemberStatUpdate{
      group_id: group_id,
      target: identity(member.cid),
      character: character(state, member)
    }

  defp group_info(state, group) do
    %{
      id: group.id,
      flags: group.flags,
      members: group |> sorted_members() |> Enum.map(&member_info(state, &1)),
      max_size: max_size(group),
      loot_rule: group.loot_rule,
      loot_rule_threshold: group.loot_rule_threshold,
      loot_threshold: group.loot_threshold,
      harvest_rule: group.harvest_rule,
      leader: identity(group.leader),
      realm_id: BezgelorCore.Realm.id(),
      markers: Enum.sort(group.markers)
    }
  end

  defp member_info(state, member),
    do: %{
      identity: identity(member.cid),
      flags: member.flags,
      character: character(state, member),
      index: member.index
    }

  # GroupCharacter from what we know of the player (NexusForever
  # GroupCharacterMappingExtensions).
  defp character(state, %{cid: cid, index: index} = member) do
    c = character(state, cid) |> Map.put(:group_member_id, index)

    case Map.get(member, :mentee) do
      nil ->
        c

      mentee ->
        c
        |> Map.put(:mentoring_target, identity(mentee))
        |> Map.put(:effective_level, mentee_level(state, mentee) || c.level)
    end
  end

  defp character(state, cid) when is_integer(cid) do
    p = Map.get(state.players, cid, %{})

    %{
      name: p[:name] || "",
      faction: p[:faction] || 0,
      race: p[:race] || 0,
      class: p[:class] || 0,
      sex: p[:sex] || 0,
      level: p[:level] || 1,
      path: p[:path] || 0,
      group_member_id: 0,
      health: p[:health] || 0,
      health_max: p[:health_max] || 0,
      shield: p[:shield] || 0,
      shield_max: p[:shield_max] || 0,
      realm_id: BezgelorCore.Realm.id(),
      world_zone_id: p[:world_zone_id] || 0,
      world_id: p[:world_id] || 0
    }
  end

  defp identity(cid), do: {BezgelorCore.Realm.id(), cid}

  defp online?(state, cid), do: match?(%{online: true}, state.players[cid])
  defp name_of(state, cid), do: get_in(state.players, [cid, :name]) || ""

  defp find_online(state, name) do
    case state.names[normalize(name)] do
      nil -> nil
      cid -> if online?(state, cid), do: cid
    end
  end

  defp normalize(name), do: name |> to_string() |> String.trim() |> String.downcase()
end
