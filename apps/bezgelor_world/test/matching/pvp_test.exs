defmodule BezgelorWorld.Matching.PvpTest do
  @moduledoc """
  A battleground in the group finder, without processes: two faction teams
  from the queue (full, short after the fill timeout, trimmed), the match's PvP
  states and clocks, the announcement and rewards after the zone's report, the
  deserter penalty, forfeits, GM matches and what a battleground refuses.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorWorld.Matching.{Core, Manager, Match, Result, Roles}

  @dominion 166
  @exile 167
  @warrior 1

  # Walatiki Temple's shape with a team of 3 so a test queues six players.
  @walatiki %{
    id: 27, game_type_id: 20, world_id: 797, name: "Walatiki Temple", match_type: 0, team_size: 3,
    min_level: 6, max_level: 14, type_flags: 0x83, veteran?: false, prerequisite_id: 0,
    prep_ms: 5_000, match_ms: 60_000, rules: 1, wave_ms: 30_000
  }
  @maps [@walatiki]
  @key {797, 4}

  setup do
    for {k, v} <- [pvp_entry_wait_ms: 10_000, pvp_fill_timeout_ms: 60_000, pvp_min_per_side: 2, pvp_forfeit_grace_ms: 20_000, pvp_deserter_ms: 900_000] do
      Application.put_env(:bezgelor_world, k, v)
    end

    for k <- [:pvp_prep_ms, :pvp_match_ms, :pvp_wave_ms], do: Application.delete_env(:bezgelor_world, k)

    on_exit(fn ->
      for k <- [:pvp_entry_wait_ms, :pvp_fill_timeout_ms, :pvp_min_per_side, :pvp_forfeit_grace_ms, :pvp_deserter_ms], do: Application.delete_env(:bezgelor_world, k)
    end)

    :ok
  end

  defp core do
    Core.new(
      map: fn id -> Enum.find(@maps, &(&1.id == id)) end,
      maps_for_game_type: fn id -> Enum.filter(@maps, &(&1.game_type_id == id)) end,
      random_pool: fn _, _, _ -> [] end,
      available?: fn _ -> true end,
      shuffle: & &1
    )
  end

  defp player(cid, faction, level \\ 10),
    do: %{cid: cid, name: "P#{cid}", level: level, class: @warrior, faction: faction, online: true}

  defp req(player) do
    %{
      kind: :maps,
      party?: false,
      player: player,
      members: [player],
      match_type: 0,
      map_ids: [27],
      game_type_id: 0,
      flags: 0,
      roles: Roles.eligible(player.class),
      prime_level: 0
    }
  end

  defp queue_all(state, players, now) do
    Enum.reduce(players, {state, []}, fn p, {s, ef} ->
      {s, more} = Core.queue(s, req(p), now)
      {s, ef ++ more}
    end)
  end

  defp packets(effects, cid), do: for({:send, ^cid, p} <- effects, do: p)
  defp of_type(effects, cid, module), do: Enum.filter(packets(effects, cid), &match?(%^module{}, &1))

  defp zone_msgs(effects), do: for({:zone_pvp, _key, msg} <- effects, do: msg)

  # Six players, three per side: queue, sweep, everyone accepts, the match starts.
  defp started(opts \\ []) do
    dominion = for cid <- 1..3, do: player(cid, @dominion)
    exile = for cid <- 4..6, do: player(cid, @exile)
    {state, _} = queue_all(core(), dominion ++ exile, 0)
    {state, ef} = Core.sweep(state, 1_000)
    assert [%{} = proposal] = Map.values(state.proposals)
    assert proposal.how == :full

    {state, ef2} =
      Enum.reduce(1..6, {state, ef}, fn cid, {s, ef} ->
        {s, more} = Core.proposal_response(s, cid, true, 2_000)
        {s, ef ++ more}
      end)

    [{:form_match, id}] = Enum.filter(ef2, &match?({:form_match, _}, &1))
    {state, ready} = Match.ready(state, id, nil, @key, Keyword.get(opts, :at, 3_000))
    {state, id, ready}
  end

  defp enter_all(state, cids, now) do
    Enum.reduce(cids, {state, []}, fn cid, {s, ef} ->
      {s, more} = Match.member_entered(s, cid, @key, now)
      {s, ef ++ more}
    end)
  end

  describe "queueing" do
    test "a group of both factions cannot queue for a battleground" do
      members = [player(1, 166), player(2, 167)]
      {state, ef} = Core.queue(core(), %{req(hd(members)) | party?: true, members: members}, 0)

      assert [BezgelorWorld.Matching.Result.code(:cannot_queue_cross_faction)] ==
               for(%W.ServerMatchingQueueResultAnnounce{result: r} <- packets(ef, 1), do: r)

      assert Core.stats(state).entries == 0
    end

    test "a full match needs both factions' full teams; one faction alone waits" do
      {state, _} = queue_all(core(), for(cid <- 1..6, do: player(cid, @exile)), 0)
      {state, ef} = Core.sweep(state, 1_000_000)
      assert state.proposals == %{}
      assert ef == []
    end

    test "three Dominion and three Exile make a proposal that tells each its allies and enemies" do
      dominion = for cid <- 1..3, do: player(cid, @dominion)
      exile = for cid <- 4..6, do: player(cid, @exile)
      {state, ef1} = queue_all(core(), dominion ++ exile, 0)
      {state, ef2} = Core.sweep(state, 1_000)
      ef = ef1 ++ ef2

      assert [%{how: :full, sides: sides}] = Map.values(state.proposals)
      assert sides == %{1 => 0, 2 => 0, 3 => 0, 4 => 1, 5 => 1, 6 => 1}

      for cid <- 1..6 do
        assert [%W.ServerMatchingMatchReady{pending_allies: 3, pending_enemies: 3}] = of_type(ef, cid, W.ServerMatchingMatchReady)
      end
    end

    test "after the fill timeout a short match starts when each side has the minimum" do
      {state, _} = queue_all(core(), [player(1, @dominion), player(2, @dominion), player(4, @exile), player(5, @exile)], 0)
      {state, _} = Core.sweep(state, 59_000)
      assert state.proposals == %{}
      {state, _} = Core.sweep(state, 60_000)
      assert [%{how: :short}] = Map.values(state.proposals)
    end

    test "the larger side is trimmed to the smaller, newest first" do
      players = [player(1, @dominion), player(2, @dominion), player(3, @dominion), player(4, @exile), player(5, @exile)]
      {state, _} = queue_all(core(), players, 0)
      {state, _} = Core.sweep(state, 60_000)
      assert [p] = Map.values(state.proposals)
      assert p.sides == %{1 => 0, 2 => 0, 4 => 1, 5 => 1}
      # the trimmed request is still queued
      assert Core.queued_types(state, 3) == [0]
    end

    test "a side below the minimum never starts, however long it waits" do
      {state, _} = queue_all(core(), [player(1, @dominion), player(2, @dominion), player(4, @exile)], 0)
      {state, _} = Core.sweep(state, 10_000_000)
      assert state.proposals == %{}
    end

    test "a battleground a server cannot run is refused (unavailable map)" do
      state = Core.new(map: fn _ -> @walatiki end, available?: fn _ -> false end)
      {_s, ef} = Core.queue(state, req(player(1, @dominion)), 0)
      assert [%W.ServerMatchingQueueResultAnnounce{result: r}] = of_type(ef, 1, W.ServerMatchingQueueResultAnnounce)
      assert Result.name(r) == :unable_to_queue
    end
  end

  describe "the client's own random battleground queue (real data)" do
    defp random_req(player) do
      %{kind: :random, party?: false, player: player, members: [player], match_type: 0, flags: 0, roles: Roles.eligible(player.class), prime_level: 0}
    end

    test "players of a bracket are matched into that bracket's Walatiki Temple, both factions" do
      Application.put_env(:bezgelor_world, :pvp_fill_timeout_ms, 1_000)
      players = [player(1, @dominion), player(2, @dominion), player(3, @exile), player(4, @exile)]

      {state, _} =
        Enum.reduce(players, {Core.new(), []}, fn p, {s, ef} ->
          {s, more} = Core.queue(s, random_req(p), 0)
          {s, ef ++ more}
        end)

      {state, _} = Core.sweep(state, 2_000)
      assert [%{map_id: 27, how: :short, sides: sides}] = Map.values(state.proposals)
      assert sides == %{1 => 0, 2 => 0, 3 => 1, 4 => 1}
    end

    test "a level 20 player is in the next bracket and does not meet level 10 players" do
      Application.put_env(:bezgelor_world, :pvp_fill_timeout_ms, 1_000)
      players = [player(1, @dominion, 10), player(2, @dominion, 20), player(3, @exile, 10), player(4, @exile, 10)]

      {state, _} =
        Enum.reduce(players, {Core.new(), []}, fn p, {s, ef} ->
          {s, more} = Core.queue(s, random_req(p), 0)
          {s, ef ++ more}
        end)

      {state, _} = Core.sweep(state, 2_000)
      assert state.proposals == %{}
    end

    test "a level 50 player cannot queue (the unrated brackets stop at 49; rated battlegrounds are not built)" do
      {_s, ef} = Core.queue(Core.new(), random_req(player(1, @dominion, 50)), 0)
      assert [%W.ServerMatchingQueueResultAnnounce{result: r}] = of_type(ef, 1, W.ServerMatchingQueueResultAnnounce)
      assert Result.name(r) == :unable_to_queue
    end
  end

  describe "a match starts" do
    test "teams by faction (Dominion Red 0, Exile Blue 1); the zone is told before anyone is sent in" do
      {state, id, ef} = started()
      match = state.matches[id]
      assert Map.new(match.members, fn {cid, m} -> {cid, m.team} end) == %{1 => 0, 2 => 0, 3 => 0, 4 => 1, 5 => 1, 6 => 1}
      assert match.group_id == nil
      assert match.pvp.state == :initialized

      assert [{:zone_pvp, @key, {:setup, setup}} | _] = ef
      assert setup.teams == %{1 => 0, 2 => 0, 3 => 0, 4 => 1, 5 => 1, 6 => 1}
      assert setup.prep_ms == 5_000 and setup.match_ms == 60_000 and setup.wave_ms == 30_000
      assert setup.world_id == 797

      for cid <- 1..6, do: assert({:teleport_in, cid, id} in ef)
    end

    test "each entrant is told its team and the state; the preparation begins when all are in" do
      {state, id, _} = started()
      {state, ef} = Match.member_entered(state, 1, @key, 3_500)
      assert [%W.ServerMatchingMatchPvpStateInitial{team: 0, state: 0, time_elapsed_ms: 500}] = of_type(ef, 1, W.ServerMatchingMatchPvpStateInitial)
      assert state.matches[id].pvp.state == :initialized

      {state, ef} = enter_all(state, 2..6, 4_000)
      assert [%W.ServerMatchingMatchPvpStateInitial{team: 1}] = of_type(ef, 4, W.ServerMatchingMatchPvpStateInitial)
      assert state.matches[id].pvp.state == :preparation
      assert {:state, :preparation} in zone_msgs(ef)

      # everyone inside hears the new state
      for cid <- 1..6, do: assert([%W.ServerMatchingMatchPvpStateUpdated{state: 1}] = of_type(ef, cid, W.ServerMatchingMatchPvpStateUpdated))
    end

    test "if somebody never comes the preparation starts after the entry wait" do
      {state, id, _} = started(at: 0)
      {state, _} = enter_all(state, 1..5, 1_000)
      assert state.matches[id].pvp.state == :initialized
      {state, ef} = Match.tick(state, 9_999)
      assert ef == [] or zone_msgs(ef) == []
      {state, ef} = Match.tick(state, 10_000)
      assert state.matches[id].pvp.state == :preparation
      assert {:state, :preparation} in zone_msgs(ef)
    end
  end

  describe "the clock" do
    setup do
      {state, id, _} = started(at: 0)
      {state, _} = enter_all(state, 1..6, 100)
      %{state: state, id: id}
    end

    test "preparation lasts the game type's time, then the match is in progress for its length", %{state: state, id: id} do
      assert state.matches[id].pvp.state == :preparation
      {state, _} = Match.tick(state, 5_099)
      assert state.matches[id].pvp.state == :preparation
      {state, ef} = Match.tick(state, 5_100)
      assert state.matches[id].pvp.state == :in_progress
      assert {:state, :in_progress} in zone_msgs(ef)
      assert state.matches[id].pvp.ends_at == 5_100 + 60_000
    end

    test "at the time limit the map script is asked for the winner; unanswered, it is a draw after 10 s", %{state: state, id: id} do
      {state, _} = Match.tick(state, 5_100)
      {state, ef} = Match.tick(state, 65_100)
      assert {:time_expired} in zone_msgs(ef)
      assert state.matches[id].status == :in_progress

      {state, ef} = Match.tick(state, 75_100)
      assert state.matches[id].pvp.state == :finished
      assert state.matches[id].pvp.winner == :draw
      assert {:finish, :draw, :time_expired} in zone_msgs(ef)
    end
  end

  describe "the end" do
    setup do
      {state, id, _} = started(at: 0)
      {state, _} = enter_all(state, 1..6, 100)
      {state, _} = Match.tick(state, 5_100)
      %{state: state, id: id}
    end

    test "the winner names a finished match; the announcement waits for the zone's report", %{state: state, id: id} do
      {state, ef} = Match.pvp_finished(state, @key, 1, :completed, 20_000)
      match = state.matches[id]
      assert match.status == :finished
      assert match.pvp.state == :finished
      assert {:finish, 1, :completed} in zone_msgs(ef)
      # nothing to the players yet: the scoreboard must come first
      assert Enum.all?(1..6, &(packets(ef, &1) == []))
      # (a second report of the end changes nothing)
      assert {_s, []} = Match.pvp_finished(state, @key, 0, :completed, 20_001)
    end

    test "the report announces the result and pays Prestige by result, kills and objectives", %{state: state} do
      {state, _} = Match.pvp_finished(state, @key, 1, :completed, 20_000)

      stats = %{
        1 => %{kills: 2, assists: 1, objectives: 0},
        4 => %{kills: 0, assists: 0, objectives: 3},
        5 => %{kills: 5, assists: 2, objectives: 0}
      }

      {state, ef} = Match.pvp_report(state, @key, stats, 20_100)

      for cid <- 1..6 do
        assert [%W.ServerMatchingMatchPvpStateUpdated{state: 3}] = of_type(ef, cid, W.ServerMatchingMatchPvpStateUpdated)
        assert [%W.ServerMatchingMatchPvpFinished{winner: 1, reason: 0}] = of_type(ef, cid, W.ServerMatchingMatchPvpFinished)
        assert [%W.ServerMatchingMatchFinished{}] = of_type(ef, cid, W.ServerMatchingMatchFinished)
      end

      rewards = for {:pvp_reward, _id, cid, r} <- ef, into: %{}, do: {cid, r}
      # Blue won (team 1 = the Exile): 100 + 2 per kill + 1 per assist + 10 per mask; the loss pays 40 + the same
      assert %{result: :loss, prestige: 45, xp_difficulty: 3} = rewards[1]
      assert %{result: :win, prestige: 130, xp_difficulty: 4} = rewards[4]
      assert %{result: :win, prestige: 112} = rewards[5]
      assert %{result: :loss, prestige: 40} = rewards[2]

      # announced once
      assert {_s, []} = Match.pvp_report(state, @key, stats, 20_200)
    end

    test "the match's zone is told to pay each player its reward, and the decor and the FABkit that go with it", %{state: state} do
      on_exit(fn -> Application.delete_env(:bezgelor_world, :loot) end)
      # (the test stands in for the match's zone)
      {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, @key, nil)
      {state, _} = Match.pvp_finished(state, @key, 1, :completed, 20_000)

      # Often enough for every player to get one of each, then none at all.
      Application.put_env(:bezgelor_world, :loot, %{decor: 100.0})
      with_decor = paid(state)
      Application.put_env(:bezgelor_world, :loot, %{decor: 0})
      without = paid(state)

      ids = fn %{items: items} -> Enum.map(items, &elem(&1, 0)) end
      decor = ids.(BezgelorData.DecorSources.matches())
      kits = ids.(BezgelorData.DecorSources.kit_matches())

      for cid <- 1..6 do
        guid = BezgelorCore.EntityId.player(cid)
        assert [{:item, item, 1}, {:item, kit, 1}] = with_decor[guid] -- without[guid]
        assert item in decor
        assert kit in kits
        assert {:currency, _, _} = hd(without[guid])
        refute Enum.any?(without[guid], &match?({:item, _, _}, &1))
      end
    end

    # The rewards the manager sends to the zone for the report of a finished match, by player.
    defp paid(core) do
      manager = %{core: core, conns: %{}, pending: %{}, board: nil}
      {:noreply, _} = Manager.handle_cast({:pvp_report, @key, %{}}, manager)

      for _ <- 1..6, into: %{} do
        assert_receive {:"$gen_cast", {:grant_reward, guid, actions}}
        {guid, actions}
      end
    end

    test "a draw pays the draw amount", %{state: state} do
      {state, _} = Match.pvp_finished(state, @key, :draw, :time_expired, 20_000)
      {_state, ef} = Match.pvp_report(state, @key, %{}, 20_100)
      assert [%W.ServerMatchingMatchPvpFinished{winner: 2, reason: 2}] = of_type(ef, 1, W.ServerMatchingMatchPvpFinished)
      assert %{result: :draw, prestige: 60} = Enum.find_value(ef, fn {:pvp_reward, _, 1, r} -> r; _ -> nil end)
    end

    test "if the zone never reports the result is announced after a grace", %{state: state} do
      {state, _} = Match.pvp_finished(state, @key, 0, :completed, 20_000)
      {state, ef} = Match.tick(state, 25_000)
      assert ef == [] or Enum.all?(1..6, &(of_type(ef, &1, W.ServerMatchingMatchPvpFinished) == []))
      {_state, ef} = Match.tick(state, 30_001)
      assert [%W.ServerMatchingMatchPvpFinished{winner: 0}] = of_type(ef, 1, W.ServerMatchingMatchPvpFinished)
    end

    test "the instance closes after the close timer", %{state: state, id: id} do
      {state, _} = Match.pvp_finished(state, @key, 0, :completed, 20_000)
      {state, _} = Match.pvp_report(state, @key, %{}, 20_100)
      close_at = state.matches[id].close_at
      {state, ef} = Match.tick(state, close_at)
      assert state.matches == %{}
      assert {:close_instance, @key, :closed} in ef
    end
  end

  describe "deserters and forfeits" do
    setup do
      {state, id, _} = started(at: 0)
      {state, _} = enter_all(state, 1..6, 100)
      {state, _} = Match.tick(state, 5_100)
      %{state: state, id: id}
    end

    test "leaving a match under way closes the queue for a quarter hour and tells the client", %{state: state} do
      {state, ef} = Match.leave(state, 2, 10_000)
      assert [%W.ServerMatchingPenaltyUpdated{penalty_times_ms: times}] = of_type(ef, 2, W.ServerMatchingPenaltyUpdated)
      assert hd(times) == 900_000
      assert Core.penalty_times(state, 2, 10_000) |> hd() == 900_000

      {_s, ef} = Core.queue(state, req(player(2, @dominion)), 11_000)
      assert [%W.ServerMatchingQueueResultAnnounce{result: r}] = of_type(ef, 2, W.ServerMatchingQueueResultAnnounce)
      assert Result.name(r) == :unable_to_queue
    end

    test "leaving a finished match is no desertion", %{state: state} do
      {state, _} = Match.pvp_finished(state, @key, 0, :completed, 20_000)
      {state, ef} = Match.leave(state, 2, 21_000)
      assert of_type(ef, 2, W.ServerMatchingPenaltyUpdated) == []
      assert Core.penalty_times(state, 2, 21_000) |> hd() == 0
    end

    test "a whole side leaving makes the other side win by forfeit", %{state: state, id: id} do
      {state, _} = Match.leave(state, 4, 10_000)
      {state, _} = Match.leave(state, 5, 10_001)
      {state, ef} = Match.leave(state, 6, 10_002)
      assert state.matches[id].pvp.state == :finished
      assert state.matches[id].pvp.winner == 0
      assert {:finish, 0, :forfeit} in zone_msgs(ef)
    end

    test "a side with nobody inside for the grace forfeits (all disconnected)", %{state: state, id: id} do
      state =
        Enum.reduce([4, 5, 6], state, fn cid, s ->
          {s, _} = Match.member_left_world(s, cid, 10_000)
          s
        end)

      {state, _} = Match.tick(state, 10_500)
      assert state.matches[id].pvp.state == :in_progress
      {state, ef} = Match.tick(state, 31_000)
      assert state.matches[id].pvp.state == :finished
      assert state.matches[id].pvp.reason == :forfeit
      assert {:finish, 0, :forfeit} in zone_msgs(ef)
    end

    test "a side that comes back inside the grace does not forfeit", %{state: state, id: id} do
      state =
        Enum.reduce([4, 5, 6], state, fn cid, s ->
          {s, _} = Match.member_left_world(s, cid, 10_000)
          s
        end)

      {state, _} = Match.tick(state, 10_500)
      {state, _} = Match.member_entered(state, 4, @key, 20_000)
      {state, _} = Match.tick(state, 40_000)
      assert state.matches[id].pvp.state == :in_progress
    end
  end

  describe "what a battleground refuses" do
    setup do
      {state, id, _} = started(at: 0)
      {state, _} = enter_all(state, 1..6, 100)
      %{state: state, id: id}
    end

    test "vote to kick and looking for replacements", %{state: state} do
      {_s, ef} = Match.initiate_kick(state, 1, 2, 10_000)
      assert [%W.ServerMatchingMatchOperationResult{result: r}] = of_type(ef, 1, W.ServerMatchingMatchOperationResult)
      assert Result.name(r) == :vote_kick_disabled

      {_s, ef} = Match.look_for_replacements(state, 1, 0, 10_000)
      assert [%W.ServerMatchingQueueResultAnnounce{result: r}] = of_type(ef, 1, W.ServerMatchingQueueResultAnnounce)
      assert Result.name(r) == :requires_full_group
    end

    test "surrender (PvP surrender is warplots only)", %{state: state} do
      {_s, ef} = Match.initiate_disband(state, 1, 10_000)
      assert [%W.ServerMatchingMatchOperationResult{result: r}] = of_type(ef, 1, W.ServerMatchingMatchOperationResult)
      assert Result.name(r) == :surrender_permission_denied
    end
  end

  describe "GM matches" do
    test "force_match puts players on opposite teams in turn, whatever their faction" do
      players = [player(1, @exile), player(2, @exile)]
      {state, ef} = Core.force_match(core(), players, 27, 0)
      [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
      assert Map.new(state.matches[id].members, fn {cid, m} -> {cid, m.team} end) == %{1 => 0, 2 => 1}
      {_state, ready} = Match.ready(state, id, nil, @key, 1)
      assert [{:zone_pvp, @key, {:setup, %{teams: %{1 => 0, 2 => 1}}}} | _] = ready
    end
  end
end
