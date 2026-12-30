defmodule BezgelorWorld.Matching.Pvp do
  @moduledoc """
  The PvP half of a match (battlegrounds), as pure transitions on
  `BezgelorWorld.Matching.Core`'s state; `Matching.Match` calls it for a match
  whose map is PvP. From NexusForever's `PvpMatch`, extended where NF stops.

  ## States (`PvpGameState`)

      initialized -> preparation -> in_progress -> finished

    * **initialized**: the members are being sent in. It ends when everyone is
      inside or after `Pvp.Rules.entry_wait_ms/0` (NF: 10 s), whichever is first.
    * **preparation**: the game type's `preparationTimeMS` (Walatiki: 90 s):
      nobody can hurt anybody, the gates are shut.
    * **in_progress**: until the map script reports a winner, or for the game
      type's `matchTimeMS` (30 min; a warplot battle has none). At the time limit the map script is asked
      for the winner (NF: always a draw); it is a draw if the script does not
      answer within 10 s.
    * **finished**: the winner and the reason are announced (MatchPvpFinished,
      MatchFinished), the rewards are paid, the instance stays open for the
      close timer.

  An arena (the Slaughterdome, `rules: :pool`) runs the same states; its respawn pool,
  deaths and winner are the zone's (`Pvp.Deathmatch`, `Zone.PvpHooks`), which tells the
  finder the winner; the setup carries the pool, the respawn delay and the game size, and
  a member who leaves the match under way is reported to the zone (`{:left, cid}`).

  ## What the client is sent

  On entering: `ServerMatchingMatchPvpStateInitial` (team, state, how long the
  state has lasted). On each change: `ServerMatchingMatchPvpStateUpdated`.
  At the end: `ServerMatchingMatchPvpFinished`. The map script hears every
  change as `on_pvp_match_state/2` and the end as `on_pvp_match_finish/3`
  (`{:zone_pvp, instance_key, message}` effects).

  ## Teams, forfeit, deserters

  Teams are the two factions (Dominion Red, Exile Blue; `Pvp.Rules`), a warplot's two
  warparties, or, for a GM match, assigned in turns. A side with nobody left in the match, or nobody
  inside for `Pvp.Rules.forfeit_grace_ms/0`, forfeits. A player who leaves a match
  that is under way is a **deserter**: closed out of the battleground queue for
  `Pvp.Rules.deserter_ms/0` and told the time (ServerMatchingPenaltyUpdated).
  An open arena is practice and has no deserters (`Pvp.Rules.deserter_penalty?/1`), and one
  that ends by forfeit before the fight or early in it gives no reward (`Pvp.Rules.pays?/3`);
  the zone is told so with the end (`{:finish, winner, reason, :unpaid}`).
  """

  alias BezgelorWorld.Matching.{Core, Messages, Rules}
  alias BezgelorWorld.Pvp.Rules, as: PvpRules

  @expiry_grace_ms 10_000

  @doc "Is the match a PvP match (it has a PvP half)?"
  def pvp?(%{pvp: pvp}), do: pvp != nil
  def pvp?(_), do: false

  @doc "The team (0 Red, 1 Blue) of a member by faction."
  def team_of_faction(faction), do: PvpRules.faction_team_for_player(faction)

  @doc """
  The match's PvP half at the start: initialised, waiting for the members. `map`
  is the `Matching.Data` map record.
  """
  def init(match, map, now) do
    %{
      state: :initialized,
      since: now,
      ends_at: now + PvpRules.entry_wait_ms(),
      prep_ms: opt(match, :prep_ms) || PvpRules.prep_ms(map),
      match_ms: opt(match, :match_ms) || PvpRules.match_ms(map),
      wave_ms: opt(match, :wave_ms) || PvpRules.wave_ms(map),
      # DeathmatchPool (arenas): the respawns each team has and the delay before a dead player is brought back.
      rules: if(Map.get(map, :rules) == 2, do: :pool, else: :wave),
      pool: if(Map.get(map, :rules) == 2, do: opt(match, :pool) || Application.get_env(:bezgelor_world, :pvp_arena_pool) || Map.get(map, :pool)),
      respawn_ms: opt(match, :respawn_ms) || PvpRules.respawn_ms(map),
      started_at: nil,
      expiring_at: nil,
      winner: nil,
      reason: nil,
      pays?: true,
      empty_since: %{0 => nil, 1 => nil},
      stats: %{},
      announced?: false,
      world_id: match.world_id
    }
  end

  defp opt(match, key), do: match |> Map.get(:pvp_opts, %{}) |> Map.get(key)

  @doc "What the zone needs to know about the match, sent when it is made (`{:setup, setup}`)."
  def setup(match) do
    %{
      match_id: match.id,
      map_id: match.map_id,
      world_id: match.world_id,
      teams: Map.new(match.members, fn {cid, m} -> {cid, m.team} end),
      names: Map.new(match.members, fn {cid, m} -> {cid, m.name} end),
      state: match.pvp.state,
      prep_ms: match.pvp.prep_ms,
      match_ms: match.pvp.match_ms,
      wave_ms: match.pvp.wave_ms,
      rules: match.pvp.rules,
      pool: match.pvp.pool,
      respawn_ms: match.pvp.respawn_ms,
      team_size: match.team_size
    }
    |> warplot_setup(match)
  end

  # A warplot battle: whose warplots stand on the map, and a GM's test options (`Warplots.Field.sides/2`).
  defp warplot_setup(setup, match) do
    if Rules.warplot?(match.match_type),
      do: Map.merge(setup, %{warparties: match.warparties || %{}, warplot_opts: opt(match, :warplot) || %{}}),
      else: setup
  end

  # -- state ------------------------------------------------------------------------------

  @doc "How long the current state has lasted."
  def elapsed(%{pvp: pvp}, now), do: max(now - pvp.since, 0)

  @doc "A member entered the instance: told its team and the state; the preparation starts when everyone is in."
  def entered(state, match, cid, now) do
    initial =
      {:send, cid,
       Messages.pvp_state_initial(match.members[cid].team, PvpRules.state_code(match.pvp.state), elapsed(match, now))}

    all_in? = Enum.all?(match.members, fn {_c, m} -> m.in_instance end)
    # An arena's HUD shows each team's respawns: the zone sends the current figures after the state.
    initial = if match.pvp.rules == :pool, do: [initial, zone(match, {:send_pool, cid})], else: [initial]

    if match.pvp.state == :initialized and all_in? do
      {state, more} = advance(state, match, :preparation, now)
      {state, initial ++ more}
    else
      {state, initial}
    end
  end

  @doc "Move the match to `new_state` (a PvP state), tell the members inside and the zone."
  def advance(state, match, new_state, now) do
    pvp = %{match.pvp | state: new_state, since: now, ends_at: ends_at(match.pvp, new_state, now)}

    pvp =
      case new_state do
        :in_progress -> %{pvp | started_at: now}
        _ -> pvp
      end

    match = %{match | pvp: pvp}
    state = put(state, match)
    code = PvpRules.state_code(new_state)

    effects =
      for({cid, m} <- match.members, m.in_instance, do: {:send, cid, Messages.pvp_state_updated(code, 0)}) ++
        [
          zone(match, {:state, new_state}),
          {:log, :info, "match #{match.id} (#{match.map_name}): #{new_state}"},
          {:telemetry, [:bezgelor, :pvp, :state], %{count: 1},
           %{match_type: match.match_type, map_id: match.map_id, match_id: match.id, state: new_state, characters: []}}
        ]

    {state, effects}
  end

  defp ends_at(pvp, :preparation, now), do: now + pvp.prep_ms
  # (A game type without a time, the warplots', goes on until a team has won.)
  defp ends_at(%{match_ms: ms}, :in_progress, now), do: if(ms in [nil, 0], do: nil, else: now + ms)
  defp ends_at(_pvp, _state, _now), do: nil

  @doc """
  The map script (or the clock) reports the end: announce the result, pay out
  once the zone reports the stats. `winner` is 0, 1 or `:draw`; `reason` an end
  reason atom.
  """
  def finish(state, match, winner, reason, now) do
    if match.pvp.state == :finished or match.status != :in_progress do
      {state, []}
    else
      # (`started_at` is when the fight began: the preparation does not count)
      fought_ms = match.pvp.started_at && now - match.pvp.started_at
      pays? = PvpRules.pays?(match.match_type, reason, fought_ms)

      pvp = %{
        match.pvp
        | state: :finished,
          since: now,
          ends_at: nil,
          winner: winner,
          reason: reason,
          pays?: pays?
      }

      match = %{
        match
        | pvp: pvp,
          status: :finished,
          finished_at: now,
          close_at: now + Rules.close_after_finish_ms(),
          result: if(winner == :draw, do: :failure, else: :success)
      }

      state = put(state, match)
      cids = Map.keys(match.members)

      ended =
        if pays?, do: {:finish, winner, reason}, else: {:finish, winner, reason, :unpaid}

      # The announcement (state, result, MatchFinished) waits for the zone's report:
      # the scoreboard (PublicEventEnd) must be on the client's screen before
      # MatchPvpFinished, or the client draws no victory banner
      # (PublicEventStats.lua OnPVPMatchFinished returns if the window is closed).
      effects = [
        zone(match, ended),
        {:log, :info, "match #{match.id} (#{match.map_name}) finished: #{inspect(winner)} (#{reason}); closing in #{div(Rules.close_after_finish_ms(), 1000)} s"},
        {:telemetry, [:bezgelor, :matching, :match_finished], %{count: length(cids), duration_ms: now - (pvp.started_at || now)},
         %{match_type: match.match_type, map_id: match.map_id, result: if(winner == :draw, do: :failure, else: :success), match_id: match.id, characters: cids}},
        {:telemetry, [:bezgelor, :pvp, :finished], %{count: length(cids), duration_ms: now - (pvp.started_at || now)},
         %{match_type: match.match_type, map_id: match.map_id, winner: winner, reason: reason, match_id: match.id, characters: cids}}
      ]

      {state, effects}
    end
  end

  # The zone has ended its event: tell the members (once) and pay the rewards.
  defp announce(state, match, stats, now) do
    pvp = %{match.pvp | stats: stats, announced?: true}
    match = %{match | pvp: pvp}
    state = put(state, match)
    winner = pvp.winner
    reason = pvp.reason

    announcements =
      Enum.flat_map(match.members, fn {cid, m} ->
        if m.in_instance do
          [
            {:send, cid, Messages.pvp_state_updated(PvpRules.state_code(:finished), 0)},
            {:send, cid, Messages.pvp_finished(PvpRules.winner_code(winner), PvpRules.reason_code(reason))},
            {:send, cid, Messages.finished()}
          ]
        else
          [{:send, cid, Messages.finished()}]
        end
      end)

    rewards =
      for {cid, m} <- match.members, pvp.pays? do
        s = Map.get(stats, cid, %{})

        result =
          case winner do
            :draw -> :draw
            nil -> :loss
            team when team == m.team -> :win
            _ -> :loss
          end

        figures = %{
          result: result,
          kills: Map.get(s, :kills, 0),
          assists: Map.get(s, :assists, 0),
          objectives: Map.get(s, :objectives, 0),
          participation: 1.0
        }

        reward = if Rules.arena?(match.match_type), do: PvpRules.arena_rewards(figures), else: PvpRules.rewards(figures)

        {:pvp_reward, match.id, cid, Map.put(reward, :result, result)}
      end

    unpaid =
      if pvp.pays?,
        do: [],
        else: [{:log, :info, "match #{match.id} ended by an early forfeit: no reward"}]

    _ = now
    {state, announcements ++ rewards ++ unpaid}
  end

  @doc """
  The zone reports every player's stats at the end (`stats`: `cid => %{kills,
  deaths, assists, damage, healed, objectives}`), after it ended the map's event:
  the members are told the result (MatchPvpFinished, MatchFinished) and the
  rewards are paid (`{:pvp_reward, match_id, cid, reward}` effects; the Manager
  turns them into the zone's reward actions), if the match pays (`Pvp.Rules.pays?/3`).
  """
  def report(state, match, stats, now) do
    if match.pvp.announced?, do: {state, []}, else: announce(state, match, stats, now)
  end

  # -- clocks -----------------------------------------------------------------------------

  @doc "Once a second: state timers, the expiry grace, sides that emptied."
  def tick(state, match, now) do
    pvp = match.pvp

    cond do
      # The zone never reported (it crashed, or the script is gone): announce anyway.
      pvp.state == :finished ->
        if not pvp.announced? and now - pvp.since >= @expiry_grace_ms, do: announce(state, match, pvp.stats, now), else: {state, []}

      pvp.state == :initialized and now >= pvp.ends_at ->
        advance(state, match, :preparation, now)

      pvp.state == :preparation and now >= pvp.ends_at ->
        {state, more} = advance(state, match, :in_progress, now)
        {state, more}

      pvp.state == :in_progress and pvp.expiring_at == nil and pvp.ends_at != nil and now >= pvp.ends_at ->
        # Time is up: the map script names the winner (NF: a draw).
        match = %{match | pvp: %{pvp | expiring_at: now + @expiry_grace_ms}}
        {put(state, match), [zone(match, {:time_expired}), {:log, :info, "match #{match.id}: time expired"}]}

      pvp.state == :in_progress and pvp.expiring_at != nil and now >= pvp.expiring_at ->
        finish(state, match, :draw, :time_expired, now)

      true ->
        forfeit_check(state, match, now)
    end
  end

  # A side with nobody inside for the grace forfeits (not in a match a GM started for the players of one side).
  defp forfeit_check(state, %{pvp_opts: %{no_forfeit: true}}, _now), do: {state, []}

  defp forfeit_check(state, %{pvp: %{state: s}} = match, now) when s in [:preparation, :in_progress] do
    inside = fn team -> Enum.any?(match.members, fn {_c, m} -> m.team == team and m.in_instance end) end

    {empty, changed?} =
      Enum.reduce([0, 1], {match.pvp.empty_since, false}, fn team, {acc, ch} ->
        cond do
          inside.(team) and acc[team] != nil -> {Map.put(acc, team, nil), true}
          not inside.(team) and acc[team] == nil -> {Map.put(acc, team, now), true}
          true -> {acc, ch}
        end
      end)

    match = if changed?, do: %{match | pvp: %{match.pvp | empty_since: empty}}, else: match
    state = if changed?, do: put(state, match), else: state

    forfeiting =
      Enum.find([0, 1], fn team -> empty[team] != nil and now - empty[team] >= PvpRules.forfeit_grace_ms() end)

    if forfeiting != nil and inside.(PvpRules.other(forfeiting)),
      do: finish(state, match, PvpRules.other(forfeiting), :forfeit, now),
      else: {state, []}
  end

  defp forfeit_check(state, _match, _now), do: {state, []}

  # -- leaving ----------------------------------------------------------------------------

  @doc """
  A member left the match (`reason` as `Match.leave_member/6`): a deserter
  while the match is under way (but in an open arena), and a side with nobody left forfeits. `match` is
  the match as it was before the member was removed.
  """
  def left(state, match, cid, reason, now) do
    under_way? = match.pvp.state in [:preparation, :in_progress]

    deserter? =
      under_way? and reason in [:left, :exited, :kicked, :left_group] and
        PvpRules.deserter_penalty?(match.match_type)

    member = match.members[cid]

    {state, penalty} =
      if deserter? do
        until = now + PvpRules.deserter_ms()
        state = Core.put_penalty(state, cid, match.match_type, until)

        {state,
         [
           {:send, cid, Messages.penalties(Core.penalty_times(state, cid, now))},
           {:log, :info, "#{member.name} deserted match #{match.id}: closed out of the queue for #{div(PvpRules.deserter_ms(), 60_000)} min"},
           {:telemetry, [:bezgelor, :pvp, :deserter], %{count: 1}, %{match_type: match.match_type, match_id: match.id, map_id: match.map_id, characters: [cid]}}
         ]}
      else
        {state, []}
      end

    # Nobody left on that side: the other side wins at once.
    current = state.matches[match.id]

    {state, forfeit} =
      if current != nil and under_way? and match.pvp_opts[:no_forfeit] != true and
           not Enum.any?(current.members, fn {_c, m} -> m.team == member.team end) and
           Enum.any?(current.members, fn {_c, m} -> m.team != member.team end) do
        finish(state, current, PvpRules.other(member.team), :forfeit, now)
      else
        {state, []}
      end

    # An arena counts its living players: the zone is told who is gone for good, before the fight too.
    gone =
      if match.pvp.rules == :pool and match.pvp.state != :finished,
        do: [zone(match, {:left, cid})],
        else: []

    {state, gone ++ penalty ++ forfeit}
  end

  # -- helpers ----------------------------------------------------------------------------

  defp put(state, match), do: %{state | matches: Map.put(state.matches, match.id, match)}

  defp zone(match, message), do: {:zone_pvp, match.instance, message}
end
