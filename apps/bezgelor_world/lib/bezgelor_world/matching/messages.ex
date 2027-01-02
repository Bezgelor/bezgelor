defmodule BezgelorWorld.Matching.Messages do
  @moduledoc """
  The packets the group finder sends, built from queue and match records
  (`BezgelorProtocol.Packets.World.ServerMatching*`, all oracle-tested). Kept
  apart so the state machines (`Matching.Core`, `Matching.Match`) stay free of
  wire details, and so a field renamed in a packet is changed in one place.

  Queue statuses (`ServerMatchingQueueStatus`, NexusForever
  `MatchingQueueStatus`): 0 NotInQueue, 1 InQueue (cancels the role check),
  2 MatchReady, 3 GroupQueuedWaitingPlayerRoleSelection, 4
  GroupQueuedWaitingPartyMemberRoleSelection, 5 WaitingAllParticipantsToAccept,
  6 MatchJoined (cancels the role check), 10-15 cause a MatchLeft event.
  """

  alias BezgelorCore.Realm
  alias BezgelorProtocol.Packets.World, as: W

  @not_in_queue 0
  @in_queue 1
  @match_ready 2
  @waiting_roles_player 3
  @waiting_roles_party 4
  @waiting_accept 5
  @match_joined 6

  @none 16

  def status(:not_in_queue), do: @not_in_queue
  def status(:in_queue), do: @in_queue
  def status(:match_ready), do: @match_ready
  def status(:waiting_roles_player), do: @waiting_roles_player
  def status(:waiting_roles_party), do: @waiting_roles_party
  def status(:waiting_accept), do: @waiting_accept
  def status(:match_joined), do: @match_joined

  @doc "ServerMatchingQueueResultAnnounce: a result code (`MatchingQueueResult`) for the player."
  def result(code, status \\ @not_in_queue), do: %W.ServerMatchingQueueResultAnnounce{result: code, status: status}

  @doc """
  A chat line for who is refused an adventure made for one side (`Data.side/1`), with the adventure that opens to them
  next (`Data.next_map/2`), if one is given. The wording is ours.
  """
  def one_side_only(name, side, next) do
    rest = if next, do: " Your next adventure, #{next.name}, opens at level #{next.min_level}.", else: ""
    W.Chat.ServerChat.system("#{name} is for #{side} characters only.#{rest}")
  end

  @doc "A chat line for who asks the group finder for a map it does not open, with the way that leads in. The wording is ours."
  def not_in_finder(name, way_in),
    do:
      W.Chat.ServerChat.system(
        "#{name} is not in the group finder for now. The way in is #{way_in}."
      )

  @doc """
  ServerMatchingQueueStatus: `queued` are the match types the player has a
  request in, `joined` the match type of the match it is in, `ready` the
  match type being role-checked or proposed.
  """
  def queue_status(status, queued, joined \\ @none, ready \\ @none) do
    %W.ServerMatchingQueueStatus{
      status: status(status),
      joined_match_type: joined,
      ready_match_type: ready,
      queues_joined: Enum.sort(queued)
    }
  end

  @doc "ServerMatchingQueueJoin for one member of a request."
  def queue_join(entry, member, now, average_wait_ms) do
    %W.ServerMatchingQueueJoin{
      match_type: entry.match_type,
      map_ids: entry.map_ids,
      matching_game_type: entry.game_type_id,
      queue_flags: entry.flags,
      is_party: entry.party?,
      queue_time_ms: max(now - entry.queued_at, 0),
      average_wait_ms: average_wait_ms,
      queued_roles: member.roles
    }
  end

  def role_check_started(roles_required?), do: %W.ServerMatchingRoleCheckStarted{roles_required: roles_required?}

  def role_selection(cid, roles), do: %W.ServerMatchingGroupMemberRoleSelection{realm_id: Realm.id(), character_id: cid, role: roles}

  def match_ready(match_type, pending_allies, pending_enemies \\ 0),
    do: %W.ServerMatchingMatchReady{match_type: match_type, pending_allies: pending_allies, pending_enemies: pending_enemies}

  def match_in_progress_ready(match_type, pending_allies, current_allies),
    do: %W.ServerMatchingMatchInProgressReady{match_type: match_type, pending_allies: pending_allies, current_allies: current_allies}

  def participant_count(ally?), do: %W.ServerMatchingMatchParticipantCountUpdate{ally: ally?}
  def ready_cancel, do: %W.ServerMatchingMatchReadyCancel{}

  def joined(map_id), do: %W.ServerMatchingMatchJoined{matching_game_map_id: map_id}
  def entered(map_id), do: %W.ServerMatchingMatchEntered{matching_game_map_id: map_id}
  def exited, do: %W.ServerMatchingMatchExited{}
  def left(match_type), do: %W.ServerMatchingMatchLeft{type: match_type}
  def finished, do: %W.ServerMatchingMatchFinished{}

  def average_wait(match_type, ms), do: %W.ServerMatchingAverageWaitTimeUpdate{type: match_type, average_wait_time_ms: ms}

  def looking_for_replacements, do: %W.ServerMatchingGroupIsQueued{}
  def stopped_looking, do: %W.ServerMatchingLeftQueue{}

  def vote_kick_begin(initiator, target),
    do: %W.ServerMatchingMatchVoteKickBegin{
      initiator_realm_id: Realm.id(),
      initiator_id: initiator,
      target_realm_id: Realm.id(),
      target_id: target
    }

  def vote_kick_cancelled, do: %W.ServerMatchingMatchVoteKickCancelled{}
  def vote_kick_failed, do: %W.ServerMatchingMatchVoteKickFailed{}
  def vote_kick_succeeded, do: %W.ServerMatchingMatchVoteKickSucceeded{}
  def vote_surrender_begin, do: %W.ServerMatchingMatchVoteSurrenderBegin{}
  def vote_surrender_failed, do: %W.ServerMatchingMatchVoteSurrenderFailed{}

  def operation_result(code, wait_ms \\ 0), do: %W.ServerMatchingMatchOperationResult{result: code, wait_time_ms: wait_ms}
  def kick_cooldown(code, wait_ms), do: %W.ServerMatchingMatchKickCooldownUpdate{result: code, wait_time_ms: wait_ms}

  @doc "ServerMatchingPenaltyUpdated: the ms each match type's queue stays closed (16 entries)."
  def penalties(times_ms), do: %W.ServerMatchingPenaltyUpdated{penalty_times_ms: times_ms}

  # -- PvP (battlegrounds) --------------------------------------------------------------------

  @doc """
  ServerMatchingMatchPvpStateInitial: sent to a player entering a PvP match: its
  team (0 Red, 1 Blue), the match state (0 Initialized .. 3 Finished) and how
  long the state has lasted.
  """
  def pvp_state_initial(team, state, elapsed_ms),
    do: %W.ServerMatchingMatchPvpStateInitial{team: team, state: state, time_elapsed_ms: elapsed_ms}

  @doc "ServerMatchingMatchPvpStateUpdated: the match entered `state`."
  def pvp_state_updated(state, elapsed_ms \\ 0),
    do: %W.ServerMatchingMatchPvpStateUpdated{state: state, time_elapsed_ms: elapsed_ms}

  @doc """
  ServerMatchingMatchPvpFinished: `winner` 0 Red, 1 Blue, 2 Draw; `reason` 0
  Completed, 1 Forfeit, 2 TimeExpired, 3 Cancelled; the rating changes of the two
  teams (u32 each, one u64 on the wire; 0 unrated).
  """
  def pvp_finished(winner, reason, rating1 \\ 0, rating2 \\ 0),
    do: %W.ServerMatchingMatchPvpFinished{winner: winner, reason: reason, results: Bitwise.bor(rating1, Bitwise.bsl(rating2, 32))}

  @doc "ServerMatchingPvpInactivityAlert: the player is idle and will be removed in `ms`."
  def pvp_inactivity(ms), do: %W.ServerMatchingPvpInactivityAlert{remaining_time_ms: ms}

  @doc """
  The notice a restart sends (ServerRealmBroadcast, the centre-screen tier): the
  queue is not kept across a restart (`Matching.Core.restart_notice/2`), so a
  queued player is told to queue again, and a player in a match that it ends
  with the server.
  """
  def restart_notice(:queue),
    do:
      W.ServerRealmBroadcast.new(
        :medium,
        "The server is restarting. Your place in the group finder queue is not kept: queue again when it is back."
      )

  def restart_notice(:match),
    do:
      W.ServerRealmBroadcast.new(
        :medium,
        "The server is restarting. Your group finder match ends with it: queue again when it is back."
      )

  def none, do: @none
end
