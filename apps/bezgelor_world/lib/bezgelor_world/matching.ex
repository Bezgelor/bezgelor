defmodule BezgelorWorld.Matching do
  @moduledoc """
  The group finder (NexusForever `Game/Matching`), connection side: what a
  player's client asks for becomes a request to `BezgelorWorld.Matching.Manager`.
  Runs in the player's connection process; every function takes the
  connection's state and returns nothing the connection must send (answers
  come from the Manager as packets).

  The client's MatchMaker window (docs/community/lua-api/addons/MatchMaker.md)
  builds its list of maps from its own tables and queues with:

  | Client | Message | Here |
  |---|---|---|
  | Queue (solo) | ClientMatchingQueue, ClientMatchingQueueRandom | `queue/3` |
  | QueueAsGroup | ClientMatchingQueueParty, ClientMatchingQueueRandomParty | `queue/3` with `party?: true` |
  | leave | QueueLeave, QueueLeaveAsGroup, QueueLeaveAll | `leave_queue/2` |
  | role check popup | ClientMatchingRoleCheckResponse | `role_check_response/2` |
  | match found popup | ClientMatchingMatchReadyResponse | `ready_response/2` |
  | in a match | MatchLeave, TransferIntoMatch | `leave_match/1`, `transfer_into/1` |
  | find replacements | InitiateLookingForReplacements, StopLookingForReplacements | `look_for_replacements/2`, `stop_looking/1` |
  | votes | InitiateVoteToKick, CastVoteKick, InitiateVoteToSurrender, CastVoteSurrender | `vote_kick/2` ... |

  A party request must come from the group's leader (the client only offers
  it to them; NexusForever's handler never checked).
  """

  alias BezgelorWorld.Group
  alias BezgelorWorld.Matching.Manager
  alias BezgelorWorld.Warplots

  require Logger

  @doc """
  Queue. `msg` is the parsed client message (`ClientMatching.read/2`);
  `opts`: `kind: :maps | :random`, `party?: boolean`.
  """
  @spec queue(map(), map(), keyword()) :: :ok
  def queue(state, msg, opts) do
    kind = Keyword.fetch!(opts, :kind)
    party? = Keyword.get(opts, :party?, false)

    with {:ok, player} <- player(state) do
      group = Group.Manager.group_info(player.cid)

      cond do
        party? and group == nil ->
          refuse(player, :not_in_group)

        party? and group.leader != player.cid ->
          refuse(player, :privilege_restricted)

        true ->
          members = if party?, do: Enum.map(group.members, &Map.put(&1, :faction, &1.faction)), else: [player]
          members = Enum.map(members, &Map.take(&1, [:cid, :name, :level, :class, :faction, :online]))
          warparty = Warplots.queue_for(msg.match_type, msg.queue_flags, player.cid, Enum.map(members, & &1.cid))

          req = %{
            kind: kind,
            party?: party?,
            player: player,
            members: members,
            match_type: msg.match_type,
            map_ids: Map.get(msg, :map_ids, []),
            game_type_id: Map.get(msg, :matching_game_type_id, 0),
            flags: msg.queue_flags,
            roles: msg.roles,
            prime_level: Map.get(msg, :prime_level, 0),
            conn: self()
          }

          Logger.debug("[Matching] #{player.name} queues (#{kind}#{if party?, do: ", group"}): #{inspect(Map.drop(req, [:player, :members, :conn]))}")

          case warparty do
            {:ok, guild_id} -> Manager.queue(Map.put(req, :warparty, guild_id))
            {:error, code} -> refuse(player, code)
          end
      end
    end

    :ok
  end

  @doc "ClientMatchingRoleCheckResponse."
  def role_check_response(state, msg), do: with_cid(state, fn cid -> Manager.request(:core, :role_response, [cid, msg.roles, msg.response]) end)

  @doc "ClientMatchingMatchReadyResponse."
  def ready_response(state, msg), do: with_cid(state, fn cid -> Manager.request(:core, :proposal_response, [cid, msg.accept]) end)

  @doc "ClientMatchingQueueLeave (`match_type`), QueueLeaveAsGroup, QueueLeaveAll (`:all`)."
  def leave_queue(state, which), do: with_cid(state, fn cid -> Manager.request(:core, :leave_queue, [cid, which]) end)

  @doc "ClientMatchingMatchLeave."
  def leave_match(state), do: with_cid(state, fn cid -> Manager.request(:match, :leave, [cid]) end)

  @doc "ClientMatchingTransferIntoMatch."
  def transfer_into(state), do: with_cid(state, fn cid -> Manager.request(:match, :transfer_into, [cid]) end)

  @doc "ClientMatchingMatchInitiateLookingForReplacements."
  def look_for_replacements(state, msg), do: with_cid(state, fn cid -> Manager.request(:match, :look_for_replacements, [cid, msg.roles]) end)

  @doc "ClientMatchingStopLookingForReplacements."
  def stop_looking(state), do: with_cid(state, fn cid -> Manager.request(:match, :stop_looking, [cid]) end)

  @doc "ClientMatchingMatchInitiateVoteToKick."
  def vote_kick(state, %{target: %{character_id: target}}), do: with_cid(state, fn cid -> Manager.request(:match, :initiate_kick, [cid, target]) end)

  @doc "ClientMatchingMatchCastVoteKick."
  def cast_vote_kick(state, %{target: %{character_id: target}, vote: vote}),
    do: with_cid(state, fn cid -> Manager.request(:match, :cast_kick, [cid, target, vote]) end)

  @doc "ClientMatchingMatchInitiateVoteToSurrender (a vote to disband a PvE run)."
  def vote_disband(state), do: with_cid(state, fn cid -> Manager.request(:match, :initiate_disband, [cid]) end)

  @doc "ClientMatchingMatchCastVoteSurrender."
  def cast_vote_disband(state, %{vote: vote}), do: with_cid(state, fn cid -> Manager.request(:match, :cast_disband, [cid, vote]) end)

  # -- helpers --------------------------------------------------------------------------

  defp with_cid(state, fun) do
    case state.session_data do
      %{character_id: cid, in_world: true} when is_integer(cid) -> fun.(cid)
      _ -> Logger.debug("[Matching] request while not in the world")
    end

    :ok
  end

  defp player(state) do
    s = state.session_data
    c = s[:character] || %{}

    if is_integer(s[:character_id]) and Map.get(s, :in_world, false) do
      {:ok,
       %{
         cid: s.character_id,
         name: s[:character_name] || Map.get(c, :name) || "",
         level: Map.get(c, :level) || 1,
         class: Map.get(c, :class) || 0,
         faction: Map.get(c, :faction_id) || 0,
         online: true
       }}
    else
      :error
    end
  end

  # A refusal before the Manager sees the request.
  defp refuse(player, code) do
    Manager.request(:core, :refuse, [player.cid, code])
  end
end
