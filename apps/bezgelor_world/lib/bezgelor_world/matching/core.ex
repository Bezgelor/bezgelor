defmodule BezgelorWorld.Matching.Core do
  @moduledoc """
  The group finder as pure state transitions: queue requests, role checks,
  match proposals and (in `BezgelorWorld.Matching.Match`) the matches they
  become. `BezgelorWorld.Matching.Manager` owns the state, executes the
  effects these functions return and answers its timers.

  Ported from NexusForever `Game/Matching` (`MatchingManager`,
  `MatchingQueue*`, `MatchingRoleCheck`, `MatchProposal*`) and completed where
  it stops (see `docs/research/2026-10-11-matching.md`):

  | NexusForever | here |
  |---|---|
  | one queue per match type, requests join incomplete "queue groups" | requests wait; `Matcher` builds a team from them on demand |
  | validator: in game, in queue, solo+group, cross faction, group size, level, world disabled / no entrance | the same results, plus roles, offline members, invalid maps, prerequisites and penalties |
  | role check of the nearby players (no groups yet) | role check of the client's group (`Group.Manager`) |
  | a proposal that expires leaves its silent members queued, so it re-forms forever | silent members are treated as declined |
  | `QueueRandomParty` model without a handler | random party queue |
  | MMR, ignore list: TODO | the ignore list is enforced; MMR is a hook (`Matcher`) |
  | no vote-kick, surrender or replacements | `Matching.Match` |

  ## State

  `new/1` makes it; requests are maps (see `queue/3`), players are `%{cid,
  name, level, class, faction}`. Time is the caller's monotonic ms.

  ## Effects

    * `{:send, cid, packet}` - a packet for an online player
    * `{:form_match, match_id}` - make the group and the instance for a
      proposal that all accepted; answered with `Match.ready/5` or `Match.form_failed/4`
    * `{:backfill, match_id, [cid]}` - add accepted replacements to the match's group
    * `{:teleport_in, cid, match_id}` / `{:exit_player, cid, match_id, reason}`
    * `{:close_instance, instance_key, reason}`
    * `{:group_leave, group_id, cid}` - the player leaves the match's group
    * `{:reward, match_id, [cid]}` - the completion reward
    * `{:telemetry, event, measurements, metadata}`, `{:log, level, message}`
  """

  alias BezgelorWorld.Matching.{Data, Matcher, Messages, Result, Roles, Rules}

  defstruct seq: 0,
            opts: %{},
            entries: %{},
            char_entries: %{},
            role_checks: %{},
            char_role_check: %{},
            proposals: %{},
            char_proposal: %{},
            matches: %{},
            char_match: %{},
            waits: %{},
            penalties: %{}

  @type t :: %__MODULE__{}
  @type effect :: tuple()

  @doc """
  An empty state. `opts` (all optional, for tests and the operator):
  `map` (id -> map record), `maps_for_game_type`, `random_pool`
  (match_type, levels, veteran? -> maps), `available?`, `ignores?`
  (cid, cid -> boolean), `rating_ok?`, `fill_timeout`, `shuffle`,
  `prerequisite_met?` (player, prerequisite id -> boolean).
  """
  def new(opts \\ []) do
    defaults = %{
      map: &Data.map/1,
      maps_for_game_type: &Data.maps_for_game_type/1,
      random_pool: &Data.random_pool/3,
      available?: &Data.available?/1,
      ignores?: fn _, _ -> false end,
      prerequisite_met?: &Data.side_met?(&2, &1.faction),
      shuffle: &Enum.shuffle/1
    }

    %__MODULE__{opts: Map.merge(defaults, Map.new(opts))}
  end

  # -- queries --------------------------------------------------------------------------

  @doc "The requests a character is part of (match type => entry)."
  def entries_of(state, cid) do
    for {_mt, id} <- Map.get(state.char_entries, cid, %{}), e = state.entries[id], do: e
  end

  @doc "The match a character is in, or nil."
  def match_of(state, cid), do: state.matches[state.char_match[cid]]

  @doc "The proposal a character must answer, or nil."
  def proposal_of(state, cid), do: state.proposals[state.char_proposal[cid]]

  @doc "The role check a character must answer, or nil."
  def role_check_of(state, cid), do: state.role_checks[state.char_role_check[cid]]

  @doc "The match types a character is queued for."
  def queued_types(state, cid), do: state.char_entries |> Map.get(cid, %{}) |> Map.keys() |> Enum.sort()

  @doc "The average wait for a match type (ms), over the last samples; 10 minutes with none."
  def average_wait(state, match_type) do
    case Map.get(state.waits, match_type, []) do
      [] -> Rules.default_average_wait_ms()
      samples -> div(Enum.sum(samples), length(samples))
    end
  end

  @doc "Counts for the portal and metrics."
  def stats(state) do
    %{
      entries: map_size(state.entries),
      players_queued: state.char_entries |> Enum.count(fn {_cid, m} -> map_size(m) > 0 end),
      role_checks: map_size(state.role_checks),
      proposals: map_size(state.proposals),
      matches: map_size(state.matches)
    }
  end

  # -- queueing --------------------------------------------------------------------------

  @doc """
  A queue request. `req`:

    * `kind` `:maps` (the client picked maps / a game type) or `:random`
    * `party?` - ClientMatchingQueueParty / QueueRandomParty (the whole group)
    * `player` - the sender; `members` - for a party, every member of the group
      (`online: false` for one who is offline); the sender alone otherwise
    * `match_type`, `map_ids`, `game_type_id`, `flags` (MatchingQueueFlags),
      `roles` (the sender's), `prime_level`

  Returns `{state, effects}`. A refused request answers with
  ServerMatchingQueueResultAnnounce and changes nothing.
  """
  @spec queue(t(), map(), integer()) :: {t(), [effect()]}
  def queue(state, req, now) do
    case validate(state, req, now) do
      {:error, code} ->
        {state,
         [{:send, req.player.cid, Messages.result(Result.code(code), 0)}] ++
           refusal_line(state, req, code) ++
           way_in_lines(state, req) ++
           [{:log, :warning, "queue refused for #{req.player.name}: #{code}"}] ++ refusal_telemetry(req, code)}

      {:ok, maps} ->
        {state, effects} =
          if req.party? do
            start_role_check(state, req, maps, now)
          else
            member = member(req.player, Roles.limit_to_class(req.roles, req.player.class), maps)
            add_entry(state, entry_params(req, maps, [member]), now)
          end

        {state, effects ++ way_in_lines(state, req)}
    end
  end

  # Whose side the map is for, in chat (nothing we know of shows that the client puts the result into words).
  defp refusal_line(state, req, code) when code in [:dungeon_prerequisite, :not_eligible_for_random] do
    maps = if req.kind == :random, do: random_pool(state, req, req.members), else: asked_maps(state, req)

    for m <- maps, side = Data.side(m.prerequisite_id), refused_to(state, req.members, [m]) do
      # (a random request is refused only when no other map is left: which one opens next)
      next = if code == :not_eligible_for_random, do: Data.next_map(req.match_type, req.members)
      {:send, req.player.cid, Messages.one_side_only(m.name, side, next)}
    end
  end

  defp refusal_line(_state, _req, _code), do: []

  # The maps asked for by name that the finder does not open and that have another way in.
  defp way_in_lines(state, %{kind: :maps} = req) do
    for m <- asked_maps(state, req),
        way_in = Data.way_in(m),
        do: {:send, req.player.cid, Messages.not_in_finder(m.name, way_in)}
  end

  defp way_in_lines(_state, _req), do: []

  defp refusal_telemetry(req, code),
    do: [{:telemetry, [:bezgelor, :matching, :refused], %{count: 1}, %{match_type: req.match_type, reason: code, characters: [req.player.cid]}}]

  defp member(player, roles, maps) do
    # Where roles aren't enforced and none was given, the class's roles stand in.
    roles = if roles == 0 and maps != [] and not Rules.composition_enforced?(hd(maps).match_type), do: Roles.eligible(player.class), else: roles

    %{cid: player.cid, name: player.name, level: player.level, class: player.class, faction: player.faction, roles: roles}
  end

  defp entry_params(req, maps, members) do
    %{
      match_type: req.match_type,
      game_type_id: req[:game_type_id] || 0,
      map_ids: Enum.map(maps, & &1.id),
      flags: req[:flags] || 0,
      prime_level: req[:prime_level] || 0,
      party?: req.party?,
      random?: req.kind == :random,
      solo_match?: flag?(req[:flags], :solo_match),
      faction: req.player.faction,
      leader: req.player.cid,
      members: members
    }
  end

  # CanQueue (NexusForever MatchingQueueValidator), with the client's own
  # checks (MatchMaker.lua) and what NexusForever leaves out.
  defp validate(state, req, now) do
    members = req.members
    party? = req.party?

    with :ok <- check(party? and length(members) < 2, :not_in_group),
         :ok <- check(party? and Enum.any?(members, &(Map.get(&1, :online, true) == false)), :offline_group_member),
         {:ok, maps} <- resolve_maps(state, req, members),
         :ok <- check(Enum.any?(maps, &(&1.match_type != req.match_type)), :type_mismatch),
         :ok <- check(Enum.any?(maps, &(not state.opts.available?.(&1))), :unable_to_queue),
         :ok <- check(Enum.any?(members, fn p -> Enum.any?(maps, &(not Data.level_ok?(&1, p.level))) end), :level),
         :ok <- check(Enum.any?(maps, &(length(members) > &1.team_size)), :group_size),
         :ok <- check_prerequisites(state, members, maps),
         :ok <- check(Enum.any?(members, &penalized?(state, &1.cid, req.match_type, now)), :unable_to_queue),
         :ok <- check(Enum.any?(members, &in_game?(state, &1.cid)), :in_game),
         :ok <- check(Enum.any?(members, &(queued_types(state, &1.cid) |> Enum.member?(req.match_type))), :in_queue),
         :ok <- check(Enum.any?(members, &mixed_queue?(state, &1.cid, party?)), :cannot_queue_solo_and_group),
         :ok <- check(Rules.single_faction?(req.match_type) and Enum.uniq_by(members, & &1.faction) |> length() > 1, :cannot_queue_cross_faction),
         :ok <- check_roles(req, maps, members) do
      {:ok, maps}
    end
  end

  defp check(true, code), do: {:error, code}
  defp check(false, _code), do: :ok

  defp flag?(flags, name), do: Bitwise.band(flags || 0, Rules.flag(name)) != 0

  defp resolve_maps(state, req, members) do
    maps =
      case req.kind do
        :random ->
          pool = random_pool(state, req, members)
          # (a map one of them may not enter is left out, not a reason to refuse the others)
          fits = Enum.reject(pool, &refused_to(state, members, [&1]))
          if pool != [] and fits == [], do: :none_fits, else: fits

        :maps ->
          asked_maps(state, req)
      end

    cond do
      maps == :none_fits ->
        {:error, :not_eligible_for_random}

      req.kind == :maps and length(maps) != length(Enum.uniq(req[:map_ids] || [])) and (req[:game_type_id] || 0) == 0 ->
        {:error, :invalid_game}

      maps == [] and req.kind == :random -> {:error, :unable_to_queue}
      maps == [] -> {:error, :invalid_game}
      # (a game type names no maps: an arena is asked for that way)
      (req[:game_type_id] || 0) != 0 -> {:ok, maps}
      true -> {:ok, open(state, maps)}
    end
  end

  # One who ticks several maps queues for those the server can run (a client lists the others as well). When it can run
  # none of them the request is refused.
  defp open(state, maps) do
    case Enum.filter(maps, state.opts.available?) do
      [] -> maps
      open -> open
    end
  end

  defp random_pool(state, req, members),
    do: state.opts.random_pool.(req.match_type, Enum.map(members, & &1.level), flag?(req[:flags], :veteran))

  defp asked_maps(state, req) do
    if (req[:game_type_id] || 0) != 0,
      do: state.opts.maps_for_game_type.(req.game_type_id),
      else: for(id <- req[:map_ids] || [], m = state.opts.map.(id), do: m)
  end

  defp check_prerequisites(state, members, maps),
    do: check(refused_to(state, members, maps), :dungeon_prerequisite)

  # Does one of `maps` ask for something one of `members` does not meet (MatchingGameMap.prerequisiteId)?
  defp refused_to(state, members, maps) do
    Enum.any?(maps, fn m ->
      m.prerequisite_id != 0 and Enum.any?(members, &(not state.opts.prerequisite_met?.(&1, m.prerequisite_id)))
    end)
  end

  defp penalized?(state, cid, match_type, now) do
    case state.penalties[cid] do
      nil -> false
      pens -> Enum.any?([match_type, :all], fn k -> left(pens[k], now) > 0 end)
    end
  end

  defp in_game?(state, cid) do
    case match_of(state, cid) do
      %{status: status} when status in [:forming, :in_progress] -> true
      _ -> false
    end
  end

  defp mixed_queue?(state, cid, party?), do: Enum.any?(entries_of(state, cid), &(&1.party? != party?))

  defp check_roles(req, maps, members) do
    if Rules.composition_enforced?(req.match_type) and not req.party? do
      if Enum.all?(members, fn p -> Roles.limit_to_class(req.roles, p.class) != 0 end), do: :ok, else: {:error, :role}
    else
      _ = maps
      :ok
    end
  end

  # -- role check ------------------------------------------------------------------------

  defp start_role_check(state, req, maps, now) do
    id = state.seq + 1
    members = for p <- req.members, do: p.cid

    rc = %{
      id: id,
      req: req,
      maps: maps,
      initiator: req.player.cid,
      answers: Map.new(members, &{&1, nil}),
      players: Map.new(req.members, &{&1.cid, &1}),
      expires_at: now + Rules.role_check_ms()
    }

    state = %{
      state
      | seq: id,
        role_checks: Map.put(state.role_checks, id, rc),
        char_role_check: Enum.reduce(members, state.char_role_check, &Map.put(&2, &1, id))
    }

    effects =
      Enum.flat_map(members, fn cid ->
        waiting = if cid == rc.initiator, do: :waiting_roles_player, else: :waiting_roles_party

        [
          {:send, cid, Messages.queue_status(waiting, queued_types(state, cid), Messages.none(), req.match_type)},
          {:send, cid, Messages.role_check_started(true)}
        ]
      end) ++
        [
          {:log, :info, "role check #{id} for #{length(members)} players (match type #{req.match_type}) started by #{req.player.name}"},
          {:telemetry, [:bezgelor, :matching, :role_check], %{count: length(members)}, %{match_type: req.match_type, result: :started, characters: members}}
        ]

    {state, effects}
  end

  @doc """
  A member answers the role check (ClientMatchingRoleCheckResponse). A
  decline (or no roles) cancels it for everyone with the Role result, as
  NexusForever does.
  """
  def role_response(state, cid, roles, accept?, now) do
    case role_check_of(state, cid) do
      nil ->
        {state, [{:send, cid, Messages.result(Result.code(:not_confirming_role), 0)}]}

      rc ->
        player = rc.players[cid]
        roles = Roles.limit_to_class(roles, player.class)

        cond do
          not accept? ->
            cancel_role_check(state, rc, :declined, "declined by #{player.name}")

          roles == 0 and Rules.composition_enforced?(rc.req.match_type) ->
            {state, [{:send, cid, Messages.result(Result.code(:role), 0)}]}

          rc.answers[cid] != nil ->
            {state, []}

          true ->
            rc = %{rc | answers: Map.put(rc.answers, cid, roles)}
            state = %{state | role_checks: Map.put(state.role_checks, rc.id, rc)}

            others = for other <- Map.keys(rc.answers), other != cid, do: {:send, other, Messages.role_selection(cid, roles)}

            if Enum.all?(Map.values(rc.answers), &(&1 != nil)),
              do: finish_role_check(state, rc, others, now),
              else: {state, others}
        end
    end
  end

  defp finish_role_check(state, rc, effects, now) do
    members =
      for {cid, roles} <- rc.answers, do: member(rc.players[cid], roles, rc.maps)

    state = drop_role_check(state, rc)

    feasible? =
      not Rules.composition_enforced?(rc.req.match_type) or
        Roles.feasible?(for m <- members, do: {m.cid, m.roles})

    if feasible? do
      # Members' own single requests of this type are replaced by the group's.
      {state, drop} = drop_solo_entries(state, members, rc.req.match_type, now)
      {state, more} = add_entry(state, entry_params(rc.req, rc.maps, members), now)
      {state, effects ++ drop ++ more}
    else
      announce = for m <- members, do: {:send, m.cid, Messages.result(Result.code(:group_size), 0)}
      {state, effects ++ announce ++ [{:log, :info, "role check #{rc.id}: the roles can't fill a team"}]}
    end
  end

  # NexusForever: "remove member from all solo queues" when the group queues.
  defp drop_solo_entries(state, members, match_type, now) do
    Enum.reduce(members, {state, []}, fn m, {state, effects} ->
      solos = for e <- entries_of(state, m.cid), not e.party?, e.match_type == match_type, do: e
      Enum.reduce(solos, {state, effects}, fn e, {s, ef} ->
        {s, more} = remove_entry(s, e, :left, now)
        {s, ef ++ more}
      end)
    end)
  end

  defp cancel_role_check(state, rc, why, note) do
    effects =
      for cid <- Map.keys(rc.answers),
          do: {:send, cid, Messages.result(Result.code(:role), 0)}

    state = drop_role_check(state, rc)

    {state,
     effects ++
       [
         {:log, :info, "role check #{rc.id} cancelled: #{note}"},
         {:telemetry, [:bezgelor, :matching, :role_check], %{count: map_size(rc.answers)}, %{match_type: rc.req.match_type, result: why, characters: Map.keys(rc.answers)}}
       ]}
  end

  defp drop_role_check(state, rc) do
    %{
      state
      | role_checks: Map.delete(state.role_checks, rc.id),
        char_role_check: Map.drop(state.char_role_check, Map.keys(rc.answers))
    }
  end

  # -- entries ---------------------------------------------------------------------------

  defp add_entry(state, params, now) do
    id = state.seq + 1

    entry =
      Map.merge(params, %{
        id: id,
        queued_at: now,
        status: :waiting,
        proposal_id: nil
      })

    char_entries =
      Enum.reduce(entry.members, state.char_entries, fn m, acc ->
        Map.update(acc, m.cid, %{entry.match_type => id}, &Map.put(&1, entry.match_type, id))
      end)

    state = %{state | seq: id, entries: Map.put(state.entries, id, entry), char_entries: char_entries}
    wait = average_wait(state, entry.match_type)

    effects =
      Enum.flat_map(entry.members, fn m ->
        [
          {:send, m.cid, Messages.queue_join(entry, m, now, wait)},
          {:send, m.cid, Messages.queue_status(:in_queue, queued_types(state, m.cid))}
        ]
      end) ++
        [
          {:log, :info, "queued #{entry_label(entry)} for match type #{entry.match_type} (maps #{inspect(entry.map_ids)})"},
          {:telemetry, [:bezgelor, :matching, :queued], %{count: length(entry.members)},
           %{match_type: entry.match_type, party: entry.party?, random: entry.random?, solo_match: entry.solo_match?, characters: Enum.map(entry.members, & &1.cid)}}
        ]

    {state, more} = sweep(state, now)
    {state, effects ++ more}
  end

  defp entry_label(e), do: "#{Enum.map_join(e.members, ", ", & &1.name)}"

  @doc """
  Take a request out of its queue (leaving, a decline, logout, a GM): every
  member hears `reason` (a `Result` name). A request in a proposal cancels it.
  """
  def remove_entry(state, entry, reason, now) do
    {state, cancel} =
      case entry.proposal_id && state.proposals[entry.proposal_id] do
        nil -> {state, []}
        p -> cancel_proposal(state, p, now)
      end

    entry = state.entries[entry.id] || entry

    char_entries =
      Enum.reduce(entry.members, state.char_entries, fn m, acc ->
        case Map.get(acc, m.cid) do
          nil -> acc
          types ->
            types = Map.delete(types, entry.match_type)
            if types == %{}, do: Map.delete(acc, m.cid), else: Map.put(acc, m.cid, types)
        end
      end)

    state = %{state | entries: Map.delete(state.entries, entry.id), char_entries: char_entries}

    effects =
      Enum.flat_map(entry.members, fn m ->
        [
          {:send, m.cid, Messages.result(Result.code(reason), 0)},
          {:send, m.cid, Messages.queue_status(:not_in_queue, queued_types(state, m.cid))}
        ]
      end) ++
        [
          {:log, :info, "removed #{entry_label(entry)} from the #{entry.match_type} queue (#{reason})"},
          {:telemetry, [:bezgelor, :matching, :left_queue], %{count: length(entry.members), waited_ms: max(now - entry.queued_at, 0)},
           %{match_type: entry.match_type, reason: reason, characters: Enum.map(entry.members, & &1.cid)}}
        ]

    {state, cancel ++ effects}
  end

  @doc """
  ClientMatchingQueueLeave (`match_type`), QueueLeaveAsGroup and QueueLeaveAll
  (`:all`): the character's requests leave their queues (a group request
  leaves for all its members).
  """
  def leave_queue(state, cid, which, now) do
    entries =
      entries_of(state, cid)
      |> Enum.filter(&(which == :all or &1.match_type == which))

    case entries do
      [] ->
        {state, [{:send, cid, Messages.result(Result.code(:not_queued), 0)}]}

      entries ->
        Enum.reduce(entries, {state, []}, fn e, {s, ef} ->
          {s, more} = remove_entry(s, e, :left, now)
          {s, ef ++ more}
        end)
    end
  end

  @doc "A GM or the portal takes a character out of every queue (the RemovedByServer result)."
  def force_remove(state, cid, now) do
    entries = entries_of(state, cid)

    {state, effects} =
      Enum.reduce(entries, {state, []}, fn e, {s, ef} ->
        {s, more} = remove_entry(s, e, :removed_by_server, now)
        {s, ef ++ more}
      end)

    # A pending role check or proposal too.
    {state, rc} =
      case role_check_of(state, cid) do
        nil -> {state, []}
        rc -> cancel_role_check(state, rc, :removed, "removed by a GM")
      end

    {state, pr} =
      case proposal_of(state, cid) do
        nil -> {state, []}
        p -> decline_proposal(state, p, [cid], :removed_by_server, now)
      end

    {state, effects ++ rc ++ pr}
  end

  @doc """
  The server is about to restart. Queues, role checks, proposals and matches
  live in memory and a restart empties them (a persisted queue would hold
  players who are no longer connected: designed-values.md, "Matching"), so
  every player who is queued, in a role check or a proposal is taken out of it
  the normal way (the client's own "removed by the server" result) and told to
  queue again, and every member of a match is told the match ends with the
  server. Returns the effects; the counts are in the log effect.
  """
  def restart_notice(state, now) do
    {queued, in_match} = restart_audience(state)

    {state, removed} =
      Enum.reduce(queued, {state, []}, fn cid, {s, effects} ->
        {s, more} = force_remove(s, cid, now)
        {s, effects ++ more}
      end)

    notices =
      for(cid <- queued, do: {:send, cid, Messages.restart_notice(:queue)}) ++
        for(cid <- in_match, do: {:send, cid, Messages.restart_notice(:match)})

    log = {:log, :info, "restart notice: #{length(queued)} queued players told, #{length(in_match)} players in matches told"}
    {state, removed ++ notices ++ [log]}
  end

  @doc """
  Who a restart notice goes to: `{queued, in_match}` character ids (queued, in a
  role check or a proposal; members of a match).
  """
  def restart_audience(state) do
    queued =
      Enum.uniq(
        (for {cid, types} <- state.char_entries, map_size(types) > 0, do: cid) ++
          Map.keys(state.char_role_check) ++ Map.keys(state.char_proposal)
      )

    {queued, Map.keys(state.char_match) -- queued}
  end

  @doc "Refuse a request before it reaches the queue (a Result to the player)."
  def refuse(state, cid, code, _now), do: {state, [{:send, cid, Messages.result(Result.code(code), 0)}]}

  @doc """
  GM and portal: start a match for `players` (maps with `cid, name, level,
  class, faction`) in `map_id` now, without a proposal: their queued requests
  are replaced, everyone counts as having accepted. Refused (a log line) when
  the map is unknown or not available.
  """
  def force_match(state, players, map_id, now, opts \\ []) do
    map = state.opts.map.(map_id)

    cond do
      map == nil or not state.opts.available?.(map) ->
        {state, [{:log, :warning, "force match: map #{map_id} is unknown or not available"}]}

      players == [] ->
        {state, []}

      true ->
        {state, drop} =
          Enum.reduce(players, {state, []}, fn p, {s, ef} ->
            Enum.reduce(entries_of(s, p.cid), {s, ef}, fn e, {s2, ef2} ->
              {s2, more} = remove_entry(s2, e, :requeueing, now)
              {s2, ef2 ++ more}
            end)
          end)

        members = for p <- players, do: member(p, Roles.eligible(p.class), [map])

        # A battleground: the players take the sides in turns (a 1v1 test needs
        # two players of the same faction on opposite teams).
        members =
          if Rules.pvp?(map.match_type),
            do: members |> Enum.with_index() |> Enum.map(fn {m, i} -> Map.put(m, :team, rem(i, 2)) end),
            else: members

        id = state.seq + 1

        entry = %{
          id: id,
          match_type: map.match_type,
          game_type_id: map.game_type_id,
          map_ids: [map.id],
          flags: 0,
          prime_level: 0,
          party?: false,
          random?: false,
          solo_match?: true,
          faction: hd(players).faction,
          leader: hd(players).cid,
          members: members,
          queued_at: now,
          status: :waiting,
          proposal_id: nil
        }

        char_entries =
          Enum.reduce(members, state.char_entries, fn m, acc ->
            Map.update(acc, m.cid, %{map.match_type => id}, &Map.put(&1, map.match_type, id))
          end)

        state = %{state | seq: id, entries: Map.put(state.entries, id, entry), char_entries: char_entries}

        proposal = %{
          id: state.seq + 1,
          kind: :new,
          map_id: map.id,
          match_type: map.match_type,
          how: :forced,
          entry_ids: [id],
          responses: Map.new(members, &{&1.cid, true}),
          created_at: now,
          expires_at: now + Rules.proposal_ms(),
          match_id: nil,
          opts: Map.new(opts)
        }

        state = put_proposal(state, proposal, [entry])
        {state, more} = proposal_success(state, proposal, [], now)
        {state, drop ++ more}
    end
  end

  # -- matching --------------------------------------------------------------------------

  @doc """
  Form every team that can be formed from the waiting requests, and fill the
  vacancies of matches looking for replacements.
  """
  @spec sweep(t(), integer()) :: {t(), [effect()]}
  def sweep(state, now) do
    {state, effects} = form_teams(state, now, [])
    BezgelorWorld.Matching.Match.fill_vacancies(state, now, effects)
  end

  defp form_teams(state, now, effects) do
    waiting = for {_id, e} <- state.entries, e.status == :waiting, do: e

    opts = %{
      now: now,
      map: state.opts.map,
      ignores?: state.opts.ignores?,
      rating_ok?: Map.get(state.opts, :rating_ok?),
      fill_timeout: Map.get(state.opts, :fill_timeout, Rules.fill_timeout_ms()),
      shuffle: state.opts.shuffle,
      single_faction?: &Rules.single_faction?/1
    }

    opts = if opts.rating_ok? == nil, do: Map.delete(opts, :rating_ok?), else: opts

    case Matcher.find(waiting, opts) do
      :none ->
        {state, effects}

      {:ok, map, entries, how} ->
        {state, more} = create_proposal(state, map, entries, how, now)
        form_teams(state, now, effects ++ more)
    end
  end

  defp create_proposal(state, map, entries, how, now) do
    id = state.seq + 1
    cids = Enum.flat_map(entries, fn e -> Enum.map(e.members, & &1.cid) end)

    # A PvP match: who is on whose side (allies and enemies in the popup). A battleground
    # by faction, an arena by the team the matcher built (`:arena_team`).
    sides =
      if Rules.pvp?(map.match_type),
        do: for(e <- entries, m <- e.members, into: %{}, do: {m.cid, Map.get(e, :arena_team) || BezgelorWorld.Matching.Pvp.team_of_faction(m.faction)}),
        else: %{}

    proposal = %{
      id: id,
      kind: :new,
      map_id: map.id,
      match_type: map.match_type,
      how: how,
      entry_ids: Enum.map(entries, & &1.id),
      responses: Map.new(cids, &{&1, nil}),
      sides: sides,
      created_at: now,
      expires_at: now + Rules.proposal_ms(),
      match_id: nil
    }

    state = put_proposal(state, proposal, entries)

    effects =
      Enum.flat_map(cids, fn cid ->
        {allies, enemies} = ally_counts(sides, cid, length(cids))

        [
          {:send, cid, Messages.match_ready(map.match_type, allies, enemies)},
          {:send, cid, Messages.queue_status(:waiting_accept, queued_types(state, cid), Messages.none(), map.match_type)}
        ]
      end) ++
        [
          {:log, :info, "proposal #{id}: #{map.name} (#{map.id}) for #{length(cids)} players (#{how})"},
          {:telemetry, [:bezgelor, :matching, :proposal], %{count: length(cids)}, %{match_type: map.match_type, map_id: map.id, how: how, characters: cids}}
        ]

    {state, effects}
  end

  # {allies, enemies} a member is shown: everyone on a PvE proposal is an ally.
  defp ally_counts(sides, _cid, total) when map_size(sides) == 0, do: {total, 0}

  defp ally_counts(sides, cid, _total) do
    mine = sides[cid]
    allies = Enum.count(sides, fn {_c, s} -> s == mine end)
    {allies, map_size(sides) - allies}
  end

  @doc false
  def put_proposal(state, proposal, entries) do
    entries_map =
      Enum.reduce(entries, state.entries, fn e, acc ->
        Map.put(acc, e.id, %{state.entries[e.id] | status: :proposed, proposal_id: proposal.id})
      end)

    char_proposal = Enum.reduce(Map.keys(proposal.responses), state.char_proposal, &Map.put(&2, &1, proposal.id))

    %{
      state
      | seq: max(state.seq, proposal.id),
        entries: entries_map,
        proposals: Map.put(state.proposals, proposal.id, proposal),
        char_proposal: char_proposal
    }
  end

  @doc """
  A member answers the match proposal (ClientMatchingMatchReadyResponse). One
  decline cancels it: the decliner leaves the queue, the others stay.
  """
  def proposal_response(state, cid, accept?, now) do
    case proposal_of(state, cid) do
      nil ->
        {state, [{:send, cid, Messages.result(Result.code(:not_waiting_to_accept), 0)}]}

      p when not accept? ->
        decline_proposal(state, p, [cid], :declined, now)

      p ->
        if p.responses[cid] == true do
          {state, []}
        else
          p = %{p | responses: Map.put(p.responses, cid, true)}
          state = %{state | proposals: Map.put(state.proposals, p.id, p)}
          # The count each member sees moves for an ally (the same side) or an enemy.
          sides = Map.get(p, :sides, %{})

          updates =
            for other <- Map.keys(p.responses),
                do: {:send, other, Messages.participant_count(other != cid and (sides == %{} or sides[other] == sides[cid]))}

          if Enum.all?(Map.values(p.responses), &(&1 == true)),
            do: proposal_success(state, p, updates, now),
            else: {state, updates}
        end
    end
  end

  defp proposal_success(state, p, effects, now) do
    entries = for id <- p.entry_ids, e = state.entries[id], do: e

    case p.kind do
      :new ->
        {state, wait} = record_waits(state, entries, p.how, now)

        # The requests are done: out of the queue without an announcement
        # (NexusForever passes no reason), then a match.
        state =
          Enum.reduce(entries, drop_proposal(state, p), fn e, s -> drop_entry(s, e) end)

        match = BezgelorWorld.Matching.Match.new(state, p, entries, now)
        state = BezgelorWorld.Matching.Match.put(state, match)

        {state,
         effects ++
           wait ++
           [
             {:form_match, match.id},
             {:log, :info, "proposal #{p.id} accepted: match #{match.id} (#{match.map_name})"},
             {:telemetry, [:bezgelor, :matching, :accepted], %{count: map_size(match.members)}, %{match_type: p.match_type, map_id: p.map_id, characters: Map.keys(match.members)}}
           ]}

      :backfill ->
        state = drop_proposal(state, p)
        state = Enum.reduce(entries, state, fn e, s -> drop_entry(s, e) end)
        cids = Enum.flat_map(entries, fn e -> Enum.map(e.members, & &1.cid) end)
        BezgelorWorld.Matching.Match.backfill_accepted(state, p, entries, cids, effects, now)
    end
  end

  defp record_waits(state, entries, how, now) do
    # NexusForever skips solo matches: they say nothing about how long a team takes.
    if how in [:solo, :forced] do
      {state, []}
    else
      waits =
        Enum.reduce(entries, state.waits, fn e, acc ->
          list = Map.get(acc, e.match_type, []) ++ [max(now - e.queued_at, 0)]
          Map.put(acc, e.match_type, Enum.take(list, -Rules.wait_samples()))
        end)

      state = %{state | waits: waits}

      updates =
        for e <- entries, m <- e.members, do: {:send, m.cid, Messages.average_wait(e.match_type, average_wait(state, e.match_type))}

      {state, updates}
    end
  end

  defp drop_entry(state, e) do
    char_entries =
      Enum.reduce(e.members, state.char_entries, fn m, acc ->
        case Map.get(acc, m.cid) do
          nil ->
            acc

          types ->
            types = Map.delete(types, e.match_type)
            if types == %{}, do: Map.delete(acc, m.cid), else: Map.put(acc, m.cid, types)
        end
      end)

    %{state | entries: Map.delete(state.entries, e.id), char_entries: char_entries}
  end

  defp drop_proposal(state, p) do
    %{
      state
      | proposals: Map.delete(state.proposals, p.id),
        char_proposal: Map.drop(state.char_proposal, Map.keys(p.responses))
    }
  end

  # The proposal falls through: the requests of `decliners` leave the queue
  # (Declined), the others wait again with their original queue time.
  defp decline_proposal(state, p, decliners, reason, now) do
    declined_entries =
      for id <- p.entry_ids, e = state.entries[id], Enum.any?(e.members, &(&1.cid in decliners)), do: e

    state = unpause(state, p)
    state = drop_proposal(state, p)

    cancel = for cid <- Map.keys(p.responses), do: {:send, cid, Messages.ready_cancel()}

    {state, removed} =
      Enum.reduce(declined_entries, {state, []}, fn e, {s, ef} ->
        {s, more} = remove_entry(s, %{e | proposal_id: nil}, reason, now)
        {s, ef ++ more}
      end)

    # A decline may carry a queue penalty (designed; off by default).
    pen = Rules.decline_penalty_ms()

    {state, penalties} =
      if pen > 0 and reason == :declined do
        {Enum.reduce(decliners, state, &put_penalty(&2, &1, :all, now + pen)), []}
      else
        {state, []}
      end

    {state, more} = sweep(state, now)

    {state,
     cancel ++
       removed ++
       penalties ++
       more ++
       [
         {:log, :info, "proposal #{p.id} #{reason} by #{inspect(decliners)}"},
         {:telemetry, [:bezgelor, :matching, :declined], %{count: length(decliners)}, %{match_type: p.match_type, reason: reason, characters: decliners}}
       ]}
  end

  # The proposal is gone because one of its requests left or logged out:
  # everyone else returns to waiting.
  defp cancel_proposal(state, p, _now) do
    state = unpause(state, p)
    state = drop_proposal(state, p)

    {state,
     for(cid <- Map.keys(p.responses), do: {:send, cid, Messages.ready_cancel()}) ++
       [{:log, :info, "proposal #{p.id} cancelled"}]}
  end

  defp unpause(state, p) do
    entries =
      Enum.reduce(p.entry_ids, state.entries, fn id, acc ->
        case acc[id] do
          nil -> acc
          e -> Map.put(acc, id, %{e | status: :waiting, proposal_id: nil})
        end
      end)

    %{state | entries: entries}
  end

  @doc "Record a queue penalty (cid is closed out of `match_type` or `:all` until the monotonic time `until_ms`)."
  def put_penalty(state, cid, match_type, until_ms) do
    %{state | penalties: Map.update(state.penalties, cid, %{match_type => until_ms}, &Map.put(&1, match_type, until_ms))}
  end

  @doc "The 16 penalty times (ms remaining per match type) for ServerMatchingPenaltyUpdated."
  def penalty_times(state, cid, now) do
    pens = Map.get(state.penalties, cid, %{})
    all = left(pens[:all], now)
    for mt <- 0..15, do: max(left(pens[mt], now), all)
  end

  @doc """
  The milliseconds left until the monotonic time `until`: 0 once it has passed, and 0 for a time that was
  never set (`nil`). The manager's clock is `System.monotonic_time(:millisecond)`, which is below zero on a
  running server, so "never" is not 0: compared as 0 it is always in the future.
  """
  @spec left(integer() | nil, integer()) :: non_neg_integer()
  def left(nil, _now), do: 0
  def left(until, now), do: max(until - now, 0)

  # -- time and players ------------------------------------------------------------------

  @doc """
  Once a second: expire role checks (the Role result) and proposals (silent
  members count as declined), then the matches' own clocks, then form teams.
  """
  def tick(state, now) do
    {state, rc} =
      state.role_checks
      |> Map.values()
      |> Enum.filter(&(&1.expires_at <= now))
      |> Enum.reduce({state, []}, fn rc, {s, ef} ->
        {s, more} = cancel_role_check(s, rc, :expired, "expired")
        {s, ef ++ more}
      end)

    {state, pr} =
      state.proposals
      |> Map.values()
      |> Enum.filter(&(&1.expires_at <= now))
      |> Enum.reduce({state, []}, fn p, {s, ef} ->
        # (the proposal may have gone with an earlier one in this loop)
        case s.proposals[p.id] do
          nil ->
            {s, ef}

          p ->
            silent = for {cid, nil} <- p.responses, do: cid
            decliners = for {cid, false} <- p.responses, do: cid
            {s, more} = decline_proposal(s, p, silent ++ decliners, :declined, now)
            {s, ef ++ more}
        end
      end)

    {state, m} = BezgelorWorld.Matching.Match.tick(state, now)
    {state, sw} = sweep(state, now)
    {state, rc ++ pr ++ m ++ sw}
  end

  @doc """
  A character left the world (logout, disconnect, crash): its role check and
  proposal are declined, its requests leave the queue, and its place in a
  match is kept for a relog (`Match.member_left_world/3`).
  """
  def player_offline(state, cid, now) do
    {state, rc} =
      case role_check_of(state, cid) do
        nil -> {state, []}
        rc -> cancel_role_check(state, rc, :declined, "#{cid} logged out")
      end

    {state, pr} =
      case proposal_of(state, cid) do
        nil -> {state, []}
        p -> decline_proposal(state, p, [cid], :declined, now)
      end

    {state, en} =
      Enum.reduce(entries_of(state, cid), {state, []}, fn e, {s, ef} ->
        # The others of a group request hear why it ended.
        reason = if e.party?, do: :offline_group_member, else: :left
        {s, more} = remove_entry(s, e, reason, now)
        {s, ef ++ Enum.reject(more, &match?({:send, ^cid, _}, &1))}
      end)

    {state, mm} = BezgelorWorld.Matching.Match.member_left_world(state, cid, now)
    {state, rc ++ pr ++ en ++ mm}
  end

  @doc """
  What a character's client is told on entering the world: the queue status
  (NexusForever `OnLogin: SendMatchingStatus`), the match it is in and any
  penalty, and a match that is ready and waits for its answer: that window
  opened on another connection of the character, which gave it up.
  """
  def login(state, cid, now) do
    joined =
      case match_of(state, cid) do
        nil -> Messages.none()
        m -> m.match_type
      end

    status = [{:send, cid, Messages.queue_status(:not_in_queue, queued_types(state, cid), joined)}]
    {state, mm} = BezgelorWorld.Matching.Match.member_online(state, cid, now)
    {state, status ++ ready_again(state, cid) ++ mm}
  end

  defp ready_again(state, cid) do
    case proposal_of(state, cid) do
      %{responses: %{^cid => nil}} = p ->
        [
          {:send, cid, ready_window(state, p, cid)},
          {:send, cid,
           Messages.queue_status(
             :waiting_accept,
             queued_types(state, cid),
             Messages.none(),
             p.match_type
           )}
        ]

      _ ->
        []
    end
  end

  defp ready_window(state, %{kind: :backfill} = p, _cid),
    do:
      Messages.match_in_progress_ready(
        p.match_type,
        map_size(p.responses),
        map_size(state.matches[p.match_id].members)
      )

  defp ready_window(_state, p, cid) do
    {allies, enemies} = ally_counts(p.sides, cid, map_size(p.responses))
    Messages.match_ready(p.match_type, allies, enemies)
  end
end
