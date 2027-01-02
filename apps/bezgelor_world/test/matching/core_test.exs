defmodule BezgelorWorld.Matching.CoreTest do
  @moduledoc """
  The group finder's state machine without processes: queue validation, role
  checks, team building (roles, factions, ignore list, fill timeout), match
  proposals (accept, decline, expiry), matches (join, leave, finish, close),
  replacements and votes.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  import Bitwise, only: [|||: 2]

  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorWorld.Matching.{Core, Match, Messages, Result, Roles}

  @tank Roles.tank()
  @healer Roles.healer()
  @dps Roles.dps()

  # Classes: Warrior 1 (tank/dps), Esper 3 (healer/dps), Medic 4, Stalker 5, Spellslinger 7.
  @warrior 1
  @esper 3
  @stalker 5
  @slinger 7

  @dungeon %{
    id: 10, game_type_id: 7, world_id: 382, name: "Test Dungeon", match_type: 1, team_size: 5,
    min_level: 20, max_level: 50, type_flags: 0x83, veteran?: false, prerequisite_id: 0, prep_ms: 0, match_ms: 0
  }
  @expedition %{
    id: 107, game_type_id: 78, world_id: 3404, name: "Test Expedition", match_type: 8, team_size: 5,
    min_level: 22, max_level: 50, type_flags: 0x3, veteran?: false, prerequisite_id: 0, prep_ms: 0, match_ms: 0
  }
  @other_expedition %{@expedition | id: 73, game_type_id: 59, world_id: 1319, name: "Other Expedition", min_level: 12}
  @maps [@dungeon, @expedition, @other_expedition]

  setup do
    Application.put_env(:bezgelor_world, :matching_fill_timeout_ms, 45_000)
    :ok
  end

  defp core(opts \\ []) do
    Core.new(
      Keyword.merge(
        [
          map: fn id -> Enum.find(@maps, &(&1.id == id)) end,
          maps_for_game_type: fn id -> Enum.filter(@maps, &(&1.game_type_id == id)) end,
          random_pool: fn mt, levels, vet? ->
            for m <- @maps, m.match_type == mt, m.veteran? == vet?, Enum.all?(levels, &(&1 >= m.min_level)), do: m
          end,
          available?: fn _ -> true end,
          shuffle: & &1
        ],
        opts
      )
    )
  end

  defp player(cid, class \\ @warrior, level \\ 30, faction \\ 166),
    do: %{cid: cid, name: "P#{cid}", level: level, class: class, faction: faction, online: true}

  defp req(player, map_id, opts \\ []) do
    map = Enum.find(@maps, &(&1.id == map_id))

    %{
      kind: :maps,
      party?: false,
      player: player,
      members: Keyword.get(opts, :members, [player]),
      match_type: map.match_type,
      map_ids: [map_id],
      game_type_id: 0,
      flags: Keyword.get(opts, :flags, 0),
      roles: Keyword.get(opts, :roles, Roles.eligible(player.class)),
      prime_level: 0
    }
  end

  defp queue(state, request, now \\ 0), do: Core.queue(state, request, now)

  defp packets(effects, cid), do: for({:send, ^cid, p} <- effects, do: p)
  defp has_packet?(effects, cid, module), do: Enum.any?(packets(effects, cid), &match?(%^module{}, &1))
  defp result_codes(effects, cid), do: for(%W.ServerMatchingQueueResultAnnounce{result: r} <- packets(effects, cid), do: Result.name(r))

  # Queue several solo requests; return the final state and all effects.
  defp queue_all(state, requests, now \\ 0) do
    Enum.reduce(requests, {state, []}, fn r, {s, ef} ->
      {s, more} = queue(s, r, now)
      {s, ef ++ more}
    end)
  end

  describe "queue validation" do
    test "a player below the map's level is refused with the Level result" do
      {state, effects} = queue(core(), req(player(1, @warrior, 10), 10))
      assert result_codes(effects, 1) == [:level]
      assert Core.queued_types(state, 1) == []
    end

    test "an unknown map is an invalid game; a party request without a group is not in group" do
      {_s, ef} = queue(core(), %{req(player(1), 10) | map_ids: [999]})
      assert result_codes(ef, 1) == [:invalid_game]

      {_s, ef} = queue(core(), %{req(player(1), 10) | party?: true})
      assert result_codes(ef, 1) == [:not_in_group]
    end

    test "queueing twice for the same match type is InQueue" do
      {state, _} = queue(core(), req(player(1), 107))
      {_s, ef} = queue(state, req(player(1), 73))
      assert result_codes(ef, 1) == [:in_queue]
    end

    test "a dungeon needs a role the class can fill" do
      # Esper roles are healer/dps; asking only for tank leaves nothing.
      {_s, ef} = queue(core(), req(player(1, @esper), 10, roles: @tank))
      assert result_codes(ef, 1) == [:role]
    end

    test "a map the server cannot run is UnableToQueue" do
      {_s, ef} = queue(core(available?: fn _ -> false end), req(player(1), 107))
      assert result_codes(ef, 1) == [:unable_to_queue]
    end

    # (one who ticks every expedition of the list)
    test "a map the server cannot run is left out when others are asked for with it" do
      state = core(available?: &(&1.id != 107))
      {state, ef} = queue(state, %{req(player(1), 73) | map_ids: [73, 107]})
      refute :unable_to_queue in result_codes(ef, 1)
      assert Core.queued_types(state, 1) == [8]

      assert [%W.ServerMatchingQueueJoin{map_ids: [73]}] =
               Enum.filter(packets(ef, 1), &match?(%W.ServerMatchingQueueJoin{}, &1))
    end

    # (an arena: the client names its type and no maps)
    test "a request by game type is refused when the server cannot run one of the type's maps" do
      state =
        core(
          available?: &(&1.id != 107),
          maps_for_game_type: fn 59 -> [@expedition, @other_expedition] end
        )

      {state, ef} = queue(state, %{req(player(1), 73) | map_ids: [], game_type_id: 59})
      assert result_codes(ef, 1) == [:unable_to_queue]
      assert Core.queued_types(state, 1) == []
    end

    test "a player in a running match cannot queue" do
      {state, _} = running_match()
      {_s, ef} = queue(state, req(player(1), 107))
      assert result_codes(ef, 1) == [:in_game]
    end

    test "a solo request cannot be mixed with a group request" do
      {state, _} = queue(core(), req(player(1), 107))
      members = [player(2), player(1)]
      {_s, ef} = queue(state, %{req(player(2), 10, members: members) | party?: true})
      assert result_codes(ef, 2) == [:cannot_queue_solo_and_group]
    end

    test "a queued request tells the player (QueueJoin, then the in-queue status)" do
      {state, ef} = queue(core(), req(player(1), 107), 1_000)
      [join, status] = packets(ef, 1)
      assert %W.ServerMatchingQueueJoin{match_type: 8, map_ids: [107], is_party: false, queued_roles: roles} = join
      assert roles == (@tank ||| @dps)
      assert %W.ServerMatchingQueueStatus{status: 1, queues_joined: [8]} = status
      assert Core.queued_types(state, 1) == [8]
    end
  end

  describe "teams" do
    test "five solo requests make a proposal; every member is told" do
      {state, ef} = queue_all(core(), for(cid <- 1..5, do: req(player(cid), 107)))
      assert Core.stats(state).proposals == 1
      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchReady))
      assert [%W.ServerMatchingMatchReady{match_type: 8, pending_allies: 5}] = Enum.take(packets(ef, 5) |> Enum.filter(&match?(%W.ServerMatchingMatchReady{}, &1)), 1)
    end

    test "a short team waits for the fill timeout, then starts with what it has" do
      {state, _} = queue_all(core(), for(cid <- 1..3, do: req(player(cid), 107)))
      assert Core.stats(state).proposals == 0

      {state, _ef} = Core.tick(state, 44_000)
      assert Core.stats(state).proposals == 0

      {state, ef} = Core.tick(state, 46_000)
      assert Core.stats(state).proposals == 1
      assert has_packet?(ef, 2, W.ServerMatchingMatchReady)
      assert %{responses: %{1 => nil, 2 => nil, 3 => nil}} = Core.proposal_of(state, 1)
    end

    test "dungeons never start short" do
      {state, _} = queue_all(core(), for(cid <- 1..3, do: req(player(cid), 10)))
      {state, _} = Core.tick(state, 600_000)
      assert Core.stats(state).proposals == 0
      assert Core.stats(state).entries == 3
    end

    test "a dungeon team is one tank, one healer and three damage dealers" do
      reqs = [
        req(player(1, @warrior), 10, roles: @tank),
        req(player(2, @warrior), 10, roles: @tank),
        req(player(3, @esper), 10, roles: @healer),
        req(player(4, @stalker), 10, roles: @dps),
        req(player(5, @slinger), 10, roles: @dps),
        req(player(6, @esper), 10, roles: @dps),
        req(player(7, @slinger), 10, roles: @dps)
      ]

      {state, _} = queue_all(core(), reqs)
      p = Core.proposal_of(state, 1)
      assert p, "a team forms"
      # The second tank can't be in it; the later damage dealers fill the last places.
      assert Enum.sort(Map.keys(p.responses)) == [1, 3, 4, 5, 6]
      assert Core.queued_types(state, 2) == [1]
      assert Core.proposal_of(state, 2) == nil
    end

    test "five tanks never make a dungeon" do
      {state, _} = queue_all(core(), for(cid <- 1..5, do: req(player(cid, @warrior), 10, roles: @tank)))
      assert Core.stats(state).proposals == 0
    end

    test "a request that asks to find no others starts at once, alone" do
      {state, ef} = queue(core(), req(player(1), 107, flags: 0x80))
      assert Core.stats(state).proposals == 1
      assert has_packet?(ef, 1, W.ServerMatchingMatchReady)
      assert %{how: :solo} = Core.proposal_of(state, 1)
    end

    test "solo-match requests are not combined with others" do
      {state, _} = queue_all(core(), [req(player(1), 107, flags: 0x80), req(player(2), 107)])
      assert map_size(state.proposals) == 1
      assert Core.proposal_of(state, 2) == nil
    end

    test "players of different factions are matched (designed)" do
      reqs = for cid <- 1..5, do: req(player(cid, @warrior, 30, if(cid == 3, do: 167, else: 166)), 107)
      {state, _} = queue_all(core(), reqs)
      assert Core.stats(state).proposals == 1
    end

    test "players who ignore each other are not put in one team" do
      ignores = fn a, b -> {a, b} == {1, 2} end
      {state, _} = queue_all(core(ignores?: ignores), for(cid <- 1..5, do: req(player(cid), 107)))
      # 1 and 2 conflict: the team of five can't be 1..5.
      assert Core.stats(state).proposals == 0
      {state, _} = queue(state, req(player(6), 107))
      p = Core.proposal_of(state, 1)
      assert p
      refute Map.has_key?(p.responses, 2), "the oldest request (1) keeps its place; the ignored player waits"
      assert Map.has_key?(p.responses, 6)
    end

    test "the oldest request is served first" do
      {state, _} = queue_all(core(), for(cid <- 1..6, do: req(player(cid), 107)), 0)
      assert Core.proposal_of(state, 1)
      assert Core.proposal_of(state, 6) == nil
    end

    test "requests for different maps are matched on a common map" do
      r1 = %{req(player(1), 107) | map_ids: [107, 73]}
      r2 = %{req(player(2), 73) | map_ids: [73]}
      {state, _} = queue_all(core(), [r1, r2, req(player(3), 73), req(player(4), 73), req(player(5), 73)])
      assert %{map_id: 73} = Core.proposal_of(state, 1)
    end

    test "a random queue picks from the pool the members' levels admit" do
      random = fn cid, level ->
        %{kind: :random, party?: false, player: player(cid, @warrior, level), members: [player(cid, @warrior, level)], match_type: 8, flags: 0, roles: @tank, prime_level: 0}
      end

      {state, _} = queue_all(core(), [random.(1, 15)])
      [entry] = Core.entries_of(state, 1)
      assert entry.map_ids == [73], "level 15 qualifies for the level 12 expedition only"
      assert entry.random?
    end

    test "the rating hook can veto a pairing" do
      # (a stand-in for a matchmaking-rating spread: 1 and 3 must not meet)
      veto = fn team, e ->
        not ((e.leader == 3 and Enum.any?(team, &(&1.leader == 1))) or (e.leader == 1 and Enum.any?(team, &(&1.leader == 3))))
      end

      {state, _} = queue_all(core(rating_ok?: veto), for(cid <- 1..5, do: req(player(cid), 107)))
      assert Core.stats(state).proposals == 0
      {state, _} = queue(state, req(player(6), 107))
      assert Core.proposal_of(state, 1)
      assert Core.proposal_of(state, 3) == nil or Core.proposal_of(state, 1).id != Core.proposal_of(state, 3).id
    end
  end

  describe "party requests and the role check" do
    defp party_req(leader, members, map_id, opts \\ []),
      do: %{req(leader, map_id, Keyword.put(opts, :members, members)) | party?: true}

    test "a group request starts a role check for every member" do
      members = [player(1), player(2, @esper), player(3, @stalker)]
      {state, ef} = queue(core(), party_req(hd(members), members, 107))

      for cid <- 1..3 do
        assert has_packet?(ef, cid, W.ServerMatchingRoleCheckStarted)
        assert %{roles_required: true} = hd(Enum.filter(packets(ef, cid), &match?(%W.ServerMatchingRoleCheckStarted{}, &1)))
      end

      assert Core.stats(state).role_checks == 1
      assert Core.stats(state).entries == 0
    end

    test "a group of both factions can queue (designed)" do
      members = [player(1), player(2, @esper, 30, 167), player(3, @stalker)]
      {state, ef} = queue(core(), party_req(hd(members), members, 107))
      assert result_codes(ef, 1) -- [:success] == []
      assert Core.stats(state).role_checks == 1
    end

    test "when everyone answers, the group is queued with their roles" do
      members = [player(1), player(2, @esper), player(3, @stalker)]
      {state, _} = queue(core(), party_req(hd(members), members, 107, flags: 0x80))
      {state, ef1} = Core.role_response(state, 1, @tank, true, 10)
      assert has_packet?(ef1, 2, W.ServerMatchingGroupMemberRoleSelection)
      {state, _} = Core.role_response(state, 2, @healer, true, 10)
      {state, ef} = Core.role_response(state, 3, @dps, true, 10)

      assert Core.stats(state).role_checks == 0
      [entry] = Core.entries_of(state, 1)
      assert entry.party?
      assert Enum.map(entry.members, &{&1.cid, &1.roles}) |> Enum.sort() == [{1, @tank}, {2, @healer}, {3, @dps}]
      assert %W.ServerMatchingQueueJoin{is_party: true, queued_roles: @healer} = Enum.find(packets(ef, 2), &match?(%W.ServerMatchingQueueJoin{}, &1))
      # "don't find others": the whole group is one proposal
      assert %{how: :solo} = Core.proposal_of(state, 3)
    end

    test "one decline cancels the role check for all" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 107))
      {state, ef} = Core.role_response(state, 2, 0, false, 5)
      assert Core.stats(state).role_checks == 0
      assert result_codes(ef, 1) == [:role]
      assert result_codes(ef, 2) == [:role]
    end

    test "an unanswered role check expires" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 107), 0)
      {state, _} = Core.role_response(state, 1, @tank, true, 5)
      {state, ef} = Core.tick(state, 31_000)
      assert Core.stats(state).role_checks == 0
      assert result_codes(ef, 1) == [:role]
    end

    test "roles that cannot fill a dungeon are refused when everyone has answered" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 10))
      {state, _} = Core.role_response(state, 1, @tank, true, 5)
      {state, ef} = Core.role_response(state, 2, @tank, true, 5)
      assert Core.stats(state).entries == 0
      assert result_codes(ef, 1) == [:group_size]
    end

    test "a group of six cannot queue for a team of five; an offline member blocks the request" do
      members = for cid <- 1..6, do: player(cid)
      {_s, ef} = queue(core(), party_req(hd(members), members, 107))
      assert result_codes(ef, 1) == [:group_size]

      members = [player(1), %{player(2) | online: false}]
      {_s, ef} = queue(core(), party_req(hd(members), members, 107))
      assert result_codes(ef, 1) == [:offline_group_member]
    end

    test "answering without a role check is NotConfirmingRole" do
      {_s, ef} = Core.role_response(core(), 1, @tank, true, 0)
      assert result_codes(ef, 1) == [:not_confirming_role]
    end

    test "a party and solo players fill one team" do
      members = [player(1), player(2, @esper)]
      {state, _} = queue(core(), party_req(hd(members), members, 107))
      {state, _} = Core.role_response(state, 1, @tank, true, 0)
      {state, _} = Core.role_response(state, 2, @healer, true, 0)
      {state, _} = queue_all(state, for(cid <- 3..5, do: req(player(cid), 107)))
      p = Core.proposal_of(state, 1)
      assert p
      assert Enum.sort(Map.keys(p.responses)) == [1, 2, 3, 4, 5]
    end
  end

  describe "proposals" do
    defp proposal_state do
      {state, _} = queue_all(core(), for(cid <- 1..5, do: req(player(cid), 107)))
      state
    end

    test "when everyone accepts, a match is formed" do
      state = proposal_state()

      {state, ef} =
        Enum.reduce(1..5, {state, []}, fn cid, {s, ef} ->
          {s, more} = Core.proposal_response(s, cid, true, 100)
          {s, ef ++ more}
        end)

      assert [{:form_match, match_id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
      match = state.matches[match_id]
      assert match.status == :forming
      assert Map.keys(match.members) |> Enum.sort() == [1, 2, 3, 4, 5]
      assert Core.stats(state).entries == 0
      assert Core.stats(state).proposals == 0
      assert Core.match_of(state, 3).id == match_id
    end

    test "each acceptance is announced to the team" do
      {_s, ef} = Core.proposal_response(proposal_state(), 2, true, 100)

      for cid <- 1..5 do
        assert %W.ServerMatchingMatchParticipantCountUpdate{ally: ally} = hd(packets(ef, cid))
        assert ally == (cid != 2)
      end
    end

    test "one who comes in on another connection is shown the window again, until the answer" do
      state = proposal_state()
      {^state, ef} = Core.login(state, 2, 100)
      windows = Enum.filter(packets(ef, 2), &match?(%W.ServerMatchingMatchReady{}, &1))

      assert [%W.ServerMatchingMatchReady{match_type: 8, pending_allies: 5, pending_enemies: 0}] =
               windows

      {state, _} = Core.proposal_response(state, 2, true, 200)
      {_, ef} = Core.login(state, 2, 300)
      refute has_packet?(ef, 2, W.ServerMatchingMatchReady)
      {_, ef} = Core.login(core(), 2, 300)
      refute has_packet?(ef, 2, W.ServerMatchingMatchReady)
    end

    test "a decline cancels the proposal; the decliner leaves the queue, the others wait again" do
      {state, ef} = Core.proposal_response(proposal_state(), 3, false, 100)

      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchReadyCancel))
      assert result_codes(ef, 3) == [:declined]
      assert Core.queued_types(state, 3) == []
      assert Core.queued_types(state, 1) == [8]
      assert Core.stats(state).proposals == 0
    end

    test "a player who does not answer in time counts as declined (NexusForever re-forms the same proposal forever)" do
      {state, _} = Core.proposal_response(proposal_state(), 1, true, 100)
      {state, ef} = Core.tick(state, 31_000)
      # 1 accepted but 2..5 were silent: all four are out, 1 stays
      assert Core.queued_types(state, 1) == [8]
      for cid <- 2..5, do: assert(Core.queued_types(state, cid) == [])
      assert result_codes(ef, 2) == [:declined]
    end

    test "a player who logs out declines" do
      {state, ef} = Core.player_offline(proposal_state(), 4, 100)
      assert has_packet?(ef, 1, W.ServerMatchingMatchReadyCancel)
      assert Core.queued_types(state, 4) == []
      assert Core.queued_types(state, 1) == [8]
    end

    test "answering without a proposal is NotWaitingToAccept" do
      {_s, ef} = Core.proposal_response(core(), 1, true, 0)
      assert result_codes(ef, 1) == [:not_waiting_to_accept]
    end

    test "leaving the queue during a proposal cancels it" do
      {state, ef} = Core.leave_queue(proposal_state(), 2, :all, 100)
      assert has_packet?(ef, 1, W.ServerMatchingMatchReadyCancel)
      assert result_codes(ef, 2) == [:left]
      assert Core.stats(state).proposals == 0
    end

    test "average wait times come from finished teams, not solo matches" do
      state = proposal_state()
      assert Core.average_wait(state, 8) == 600_000

      {state, _} =
        Enum.reduce(1..5, {state, []}, fn cid, {s, ef} ->
          {s, more} = Core.proposal_response(s, cid, true, 20_000)
          {s, ef ++ more}
        end)

      assert Core.average_wait(state, 8) == 20_000
    end

    test "waiting players are told when a team forms (average wait)" do
      state = proposal_state()

      {_state, ef} =
        Enum.reduce(1..5, {state, []}, fn cid, {s, ef} ->
          {s, more} = Core.proposal_response(s, cid, true, 20_000)
          {s, ef ++ more}
        end)

      assert %W.ServerMatchingAverageWaitTimeUpdate{type: 8, average_wait_time_ms: 20_000} =
               Enum.find(packets(ef, 1), &match?(%W.ServerMatchingAverageWaitTimeUpdate{}, &1))
    end
  end

  # A started match of players 1..5 in the test expedition, instance {3404, 7}, group 1.
  # `at:` is the time it is queued at (0; the votes on the server's clock start below zero).
  defp running_match(opts \\ []) do
    at = Keyword.get(opts, :at, 0)
    state = proposal_state_for(Keyword.get(opts, :core, core()), at)

    {state, ef} =
      Enum.reduce(1..5, {state, []}, fn cid, {s, ef} ->
        {s, more} = Core.proposal_response(s, cid, true, at + 100)
        {s, ef ++ more}
      end)

    [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
    {state, ef2} = Match.ready(state, id, 1, {3404, 7}, at + 200)
    {state, ef ++ ef2}
  end

  defp proposal_state_for(core, at \\ 0) do
    {state, _} = queue_all(core, for(cid <- 1..5, do: req(player(cid), 107)), at)
    state
  end

  defp match_id(state, cid), do: Core.match_of(state, cid).id

  describe "matches" do
    test "a started match joins everyone and sends them in" do
      {state, ef} = running_match()
      id = match_id(state, 1)

      for cid <- 1..5 do
        assert %W.ServerMatchingMatchJoined{matching_game_map_id: 107} = Enum.find(packets(ef, cid), &match?(%W.ServerMatchingMatchJoined{}, &1))
        assert {:teleport_in, cid, id} in ef
      end

      assert state.matches[id].status == :in_progress
      assert state.matches[id].instance == {3404, 7}
    end

    test "entering the instance sends MatchEntered once" do
      {state, _} = running_match()
      {state, ef} = Match.member_entered(state, 2, {3404, 7}, 300)
      assert [%W.ServerMatchingMatchEntered{matching_game_map_id: 107}] = Enum.filter(packets(ef, 2), &match?(%W.ServerMatchingMatchEntered{}, &1))
      {_state, ef} = Match.member_entered(state, 2, {3404, 7}, 301)
      assert ef == []
    end

    test "entering some other instance is ignored" do
      {state, _} = running_match()
      {_state, ef} = Match.member_entered(state, 2, {3404, 9}, 300)
      assert ef == []
    end

    test "leaving the instance by teleport sends MatchExited; the place is kept" do
      {state, _} = running_match()
      {state, _} = Match.member_entered(state, 2, {3404, 7}, 300)
      {state, ef} = Match.member_exited(state, 2, {3404, 7}, :teleport, 400)
      assert has_packet?(ef, 2, W.ServerMatchingMatchExited)
      assert Core.match_of(state, 2)
    end

    test "a logout keeps the place and a relog is told about the match again" do
      {state, _} = running_match()
      {state, _} = Match.member_entered(state, 2, {3404, 7}, 300)
      {state, ef} = Core.player_offline(state, 2, 400)
      refute has_packet?(ef, 2, W.ServerMatchingMatchExited)
      assert Core.match_of(state, 2)
      {_state, ef} = Core.login(state, 2, 500)
      assert has_packet?(ef, 2, W.ServerMatchingMatchJoined)
    end

    test "leaving the match: out of the instance, MatchLeft, not in the match any more" do
      {state, _} = running_match()
      {state, _} = Match.member_entered(state, 2, {3404, 7}, 300)
      id = match_id(state, 2)
      {state, ef} = Match.leave(state, 2, 400)
      assert {:exit_player, 2, id, :left} in ef
      assert %W.ServerMatchingMatchLeft{type: 8} = Enum.find(packets(ef, 2), &match?(%W.ServerMatchingMatchLeft{}, &1))
      assert Core.match_of(state, 2) == nil
      assert Core.match_of(state, 1)
    end

    test "when the last member leaves the match closes and the instance resets" do
      {state, _} = running_match()
      {state, ef} = Enum.reduce(1..5, {state, []}, fn cid, {s, ef} -> {s, more} = Match.leave(s, cid, 400); {s, ef ++ more} end)
      assert {:close_instance, {3404, 7}, :empty} in ef
      assert state.matches == %{}
    end

    test "finishing: MatchFinished to all, the reward, then it closes after the timer" do
      Application.put_env(:bezgelor_world, :matching_close_ms, 60_000)
      {state, _} = running_match()
      {state, ef} = Match.finished(state, {3404, 7}, :success, 1_000)
      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchFinished))
      id = match_id(state, 1)
      assert {:reward, id, [1, 2, 3, 4, 5]} in ef

      # twice is nothing
      {_s, again} = Match.finished(state, {3404, 7}, :success, 1_001)
      assert again == []

      {state, ef} = Core.tick(state, 30_000)
      assert ef == [] or not Enum.any?(ef, &match?({:close_instance, _, _}, &1))
      {state, ef} = Core.tick(state, 62_000)
      assert {:close_instance, {3404, 7}, :closed} in ef
      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchLeft))
      assert state.matches == %{}
    after
      Application.delete_env(:bezgelor_world, :matching_close_ms)
    end

    test "a member who leaves the match's group leaves the match" do
      {state, _} = running_match()
      {state, _} = Match.member_entered(state, 3, {3404, 7}, 300)
      id = match_id(state, 3)
      {state, ef} = Match.group_check(state, fn cid -> if cid == 3, do: nil, else: 1 end, 400)
      assert {:exit_player, 3, id, :left_group} in ef
      assert has_packet?(ef, 3, W.ServerMatchingMatchLeft)
      assert Core.match_of(state, 3) == nil
      assert Core.match_of(state, 1)
      # nobody else is touched while the group holds
      assert {_, []} = Match.group_check(state, fn _ -> 1 end, 500)
    end

    test "a failed run finishes without a reward" do
      {state, _} = running_match()
      {_state, ef} = Match.finished(state, {3404, 7}, :failure, 1_000)
      refute Enum.any?(ef, &match?({:reward, _, _}, &1))
    end

    test "after the match finished, leaving the instance leaves the match" do
      {state, _} = running_match()
      {state, _} = Match.member_entered(state, 2, {3404, 7}, 300)
      {state, _} = Match.finished(state, {3404, 7}, :success, 1_000)
      {state, ef} = Match.member_exited(state, 2, {3404, 7}, :teleport, 1_100)
      assert has_packet?(ef, 2, W.ServerMatchingMatchLeft)
      assert Core.match_of(state, 2) == nil
    end

    test "a member who could not be teleported (dead, loading) is retried until the give-up time" do
      {state, _} = running_match()
      id = match_id(state, 3)
      {state, _} = Match.teleport_failed(state, 3, id, :dead, 500)
      {state, ef} = Core.tick(state, 6_000)
      assert {:teleport_in, 3, id} in ef
      {_state, ef} = Core.tick(state, 130_000)
      refute {:teleport_in, 3, id} in ef
    end

    test "TransferIntoMatch sends a member who is outside back in" do
      {state, _} = running_match()
      id = match_id(state, 3)
      {_state, ef} = Match.transfer_into(state, 3, 500)
      assert {:teleport_in, 3, id} in ef
      {state, _} = Match.member_entered(state, 3, {3404, 7}, 600)
      {_state, ef} = Match.transfer_into(state, 3, 700)
      assert ef == []
    end

    test "a match nobody has been in for a long time closes" do
      {state, _} = running_match()
      {_state, ef} = Core.tick(state, 200 + 700_000)
      assert {:close_instance, {3404, 7}, :idle} in ef
    end

    test "a GM can force a match for players who were never queued" do
      players = for cid <- 1..2, do: player(cid)
      {state, ef} = Core.force_match(core(), players, 107, 0)
      assert [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
      assert state.matches[id].map_id == 107
      assert Core.queued_types(state, 1) == []
    end

    test "a GM can remove a player from every queue and proposal" do
      {state, ef} = Core.force_remove(proposal_state(), 2, 10)
      assert result_codes(ef, 2) |> Enum.member?(:removed_by_server)
      assert Core.queued_types(state, 2) == []
      assert Core.stats(state).proposals == 0
    end
  end

  describe "leaving a queue" do
    test "leave a queue, leave all, and leaving when not queued" do
      {state, _} = queue(core(), req(player(1), 107))
      {_s, ef} = Core.leave_queue(state, 1, 10, 0)
      assert result_codes(ef, 1) == [:not_queued]

      {state, ef} = Core.leave_queue(state, 1, 8, 0)
      assert result_codes(ef, 1) == [:left]
      assert Core.queued_types(state, 1) == []

      {state, _} = queue(state, req(player(1), 107))
      {state, _} = Core.leave_queue(state, 1, :all, 0)
      assert Core.stats(state).entries == 0
    end

    test "a group request leaves for all its members" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 107))
      {state, _} = Core.role_response(state, 1, @tank, true, 0)
      {state, _} = Core.role_response(state, 2, @dps, true, 0)
      {state, ef} = Core.leave_queue(state, 2, 8, 0)
      assert result_codes(ef, 1) == [:left]
      assert Core.stats(state).entries == 0
    end

    test "a player who logs out leaves the queue; the rest of the group is told" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 107))
      {state, _} = Core.role_response(state, 1, @tank, true, 0)
      {state, _} = Core.role_response(state, 2, @dps, true, 0)
      {state, ef} = Core.player_offline(state, 2, 5)
      assert result_codes(ef, 1) == [:offline_group_member]
      assert Core.stats(state).entries == 0
    end
  end

  describe "a server restart (the queue is not kept: it is announced)" do
    defp restart_text(effects, cid, kind) do
      [%W.ServerRealmBroadcast{message: text}] =
        for {:send, ^cid, %W.ServerRealmBroadcast{} = p} <- effects, p == Messages.restart_notice(kind), do: p

      text
    end

    test "queued players are taken out of the queue and told to queue again" do
      {state, _} = queue(core(), req(player(1), 107))
      {state, _} = queue(state, req(player(2), 73))
      assert {[1, 2], []} = Core.restart_audience(state) |> then(fn {q, m} -> {Enum.sort(q), m} end)

      {state, ef} = Core.restart_notice(state, 5_000)

      assert Core.stats(state).entries == 0
      assert Core.queued_types(state, 1) == []
      # the client's own "removed by the server" result, then the notice
      assert :removed_by_server in result_codes(ef, 1)
      assert restart_text(ef, 1, :queue) =~ "queue again when it is back"
      assert restart_text(ef, 2, :queue) =~ "restarting"
      assert Enum.any?(ef, &match?({:log, :info, "restart notice: 2 queued players told, 0" <> _}, &1))
    end

    test "a role check and a proposal are cancelled too; the players are told" do
      members = [player(1), player(2)]
      {state, _} = queue(core(), party_req(hd(members), members, 107))
      assert {[_, _], []} = Core.restart_audience(state)

      {state, ef} = Core.restart_notice(state, 100)
      assert Core.stats(state).role_checks == 0
      for cid <- [1, 2], do: assert(restart_text(ef, cid, :queue))

      # a proposal waiting for answers
      state = proposal_state_for(core())
      {state, ef} = Core.restart_notice(state, 100)
      assert Core.stats(state).proposals == 0
      assert Core.stats(state).entries == 0
      for cid <- 1..5, do: assert(restart_text(ef, cid, :queue))
    end

    test "the members of a running match are told that it ends with the server, and are not queued twice" do
      {state, _} = running_match()
      {state, _} = queue(state, req(player(9), 107))
      assert {[9], match_members} = Core.restart_audience(state)
      assert Enum.sort(match_members) == [1, 2, 3, 4, 5]

      {_state, ef} = Core.restart_notice(state, 1_000)
      assert restart_text(ef, 9, :queue) =~ "queue"
      for cid <- 1..5, do: assert(restart_text(ef, cid, :match) =~ "match ends with it")
      assert Enum.count(ef, &match?({:send, 3, %W.ServerRealmBroadcast{}}, &1)) == 1
    end

    test "nothing queued: nothing is sent" do
      {state, ef} = Core.restart_notice(core(), 0)
      assert Core.stats(state).entries == 0
      assert [{:log, :info, "restart notice: 0 queued players told, 0" <> _}] = ef
    end
  end

  describe "replacements" do
    defp short_match do
      # Players 1..4 in a running expedition match; 5 leaves.
      {state, _} = running_match()
      Enum.reduce(1..4, state, fn cid, s -> elem(Match.member_entered(s, cid, {3404, 7}, 300), 0) end)
    end

    test "a match with a vacancy can look for replacements and the group is told" do
      {state, _} = running_match()
      {state, _} = Match.leave(state, 5, 400)
      {state, ef} = Match.look_for_replacements(state, 1, 0, 500)
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingGroupIsQueued))
      assert Core.match_of(state, 1).looking
    end

    test "a full match refuses" do
      {state, _} = running_match()
      {_state, ef} = Match.look_for_replacements(state, 1, 0, 500)
      assert result_codes(ef, 1) == [:requires_full_group]
    end

    test "a waiting solo request is offered the vacancy and joins the group on accept" do
      state = short_match()
      {state, _} = Match.leave(state, 5, 400)
      {state, _} = Match.look_for_replacements(state, 1, 0, 500)
      {state, ef} = queue(state, req(player(9), 107), 600)

      assert has_packet?(ef, 9, W.ServerMatchingMatchInProgressReady)
      assert %W.ServerMatchingMatchInProgressReady{match_type: 8, current_allies: 4} = Enum.find(packets(ef, 9), &match?(%W.ServerMatchingMatchInProgressReady{}, &1))
      # (and again on another connection)
      {_, again} = Core.login(state, 9, 1_001)
      window = Enum.find(packets(ef, 9), &match?(%W.ServerMatchingMatchInProgressReady{}, &1))
      assert window in packets(again, 9)

      {state, ef} = Core.proposal_response(state, 9, true, 700)
      id = match_id(state, 1)
      assert {:backfill, id, [9]} in ef
      assert {:teleport_in, 9, id} in ef
      assert has_packet?(ef, 9, W.ServerMatchingMatchJoined)
      # the match is full: the group stops looking
      for cid <- [1, 2, 3, 4, 9], do: assert(has_packet?(ef, cid, W.ServerMatchingLeftQueue))
      assert Core.match_of(state, 9).id == id
      assert Core.match_of(state, 1).looking == nil
    end

    test "a candidate who declines is out of the queue and the group keeps looking" do
      state = short_match()
      {state, _} = Match.leave(state, 5, 400)
      {state, _} = Match.look_for_replacements(state, 1, 0, 500)
      {state, _} = queue(state, req(player(9), 107), 600)
      {state, ef} = Core.proposal_response(state, 9, false, 700)
      assert result_codes(ef, 9) == [:declined]
      assert Core.match_of(state, 1).looking
      assert Core.match_of(state, 9) == nil
    end

    test "a dungeon vacancy wants the role it lacks" do
      # a dungeon team: tank, healer, 3 dps; the healer leaves
      state = core()
      reqs = [
        req(player(1, @warrior), 10, roles: @tank), req(player(2, @esper), 10, roles: @healer), req(player(3, @stalker), 10, roles: @dps),
        req(player(4, @slinger), 10, roles: @dps), req(player(5, @esper), 10, roles: @dps)
      ]

      {state, _} = queue_all(state, reqs)
      {state, ef} = Enum.reduce(1..5, {state, []}, fn cid, {s, ef} -> {s, m} = Core.proposal_response(s, cid, true, 10); {s, ef ++ m} end)
      [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
      {state, _} = Match.ready(state, id, 1, {382, 3}, 20)
      {state, _} = Match.leave(state, 2, 30)
      {state, _} = Match.look_for_replacements(state, 1, @healer, 40)

      # a damage dealer and a second tank don't fit; a healer does
      {state, _} = queue_all(state, [req(player(6, @stalker), 10, roles: @dps), req(player(7, @warrior), 10, roles: @tank)], 50)
      assert Core.proposal_of(state, 6) == nil
      assert Core.proposal_of(state, 7) == nil
      {state, ef} = queue(state, req(player(8, @esper), 10, roles: @healer), 60)
      assert has_packet?(ef, 8, W.ServerMatchingMatchInProgressReady)
      assert Core.proposal_of(state, 8)
    end

    test "stopping the search tells the group; a candidate who is not a fit is ignored" do
      state = short_match()
      {state, _} = Match.leave(state, 5, 400)
      {state, _} = Match.look_for_replacements(state, 1, 0, 500)
      {state, ef} = Match.stop_looking(state, 2, 600)
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingLeftQueue))
      {state, ef} = queue(state, req(player(9), 107), 700)
      refute has_packet?(ef, 9, W.ServerMatchingMatchInProgressReady)
      assert Core.match_of(state, 1).looking == nil
    end

    test "a candidate of the other faction is offered the place, unless cross-faction is off" do
      state = short_match()
      {state, _} = Match.leave(state, 5, 400)
      {state, _} = Match.look_for_replacements(state, 1, 0, 500)
      {_state, ef} = queue(state, req(player(9, @warrior, 30, 167), 107), 600)
      assert has_packet?(ef, 9, W.ServerMatchingMatchInProgressReady)
    end
  end

  describe "votes" do
    defp entered_match(at \\ 0) do
      {state, _} = running_match(at: at)
      Enum.reduce(1..5, state, fn cid, s -> elem(Match.member_entered(s, cid, {3404, 7}, at + 300), 0) end)
    end

    test "a kick vote needs the target's team to agree" do
      state = entered_match()
      {state, ef} = Match.initiate_kick(state, 1, 5, 1_000)

      # everyone but the target is asked
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteKickBegin))
      refute has_packet?(ef, 5, W.ServerMatchingMatchVoteKickBegin)
      assert %W.ServerMatchingMatchVoteKickBegin{initiator_id: 1, target_id: 5} =
               Enum.find(packets(ef, 2), &match?(%W.ServerMatchingMatchVoteKickBegin{}, &1))

      {state, ef} = Match.cast_kick(state, 2, 5, true, 1_100)
      assert ef == []
      {state, ef} = Match.cast_kick(state, 3, 5, true, 1_200)
      # 3 yes of 4 voters: kicked
      id = match_id(state, 1)
      assert {:exit_player, 5, id, :kicked} in ef
      assert {:group_leave, 1, 5} in ef
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteKickSucceeded))
      assert has_packet?(ef, 5, W.ServerMatchingMatchLeft)
      assert Core.match_of(state, 5) == nil
      # and the kicked player is penalised: it cannot queue
      {_s, ef} = queue(state, req(player(5), 107), 2_000)
      assert result_codes(ef, 5) == [:unable_to_queue]
    end

    test "a kick vote that fails sets the cooldowns" do
      state = entered_match()
      {state, _} = Match.initiate_kick(state, 1, 5, 1_000)
      {state, _} = Match.cast_kick(state, 2, 5, false, 1_100)
      {state, ef} = Match.cast_kick(state, 3, 5, false, 1_200)
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteKickFailed))
      assert Core.match_of(state, 5)

      {_s, ef} = Match.initiate_kick(state, 1, 4, 2_000)
      assert %W.ServerMatchingMatchOperationResult{result: r} = hd(packets(ef, 1))
      assert Result.name(r) == :personal_kick_cooldown
      {_s, ef} = Match.initiate_kick(state, 2, 4, 2_000)
      assert %W.ServerMatchingMatchOperationResult{result: r} = hd(packets(ef, 2))
      assert Result.name(r) == :global_kick_cooldown
    end

    test "a vote nobody answers fails when its time is up" do
      state = entered_match()
      {state, _} = Match.initiate_kick(state, 1, 5, 1_000)
      {state, ef} = Core.tick(state, 40_000)
      assert has_packet?(ef, 2, W.ServerMatchingMatchVoteKickFailed)
      assert Core.match_of(state, 1).kick == nil
    end

    test "you cannot kick yourself; only one vote at a time; two members are too few" do
      state = entered_match()
      {_s, ef} = Match.initiate_kick(state, 1, 1, 1_000)
      assert Result.name(hd(packets(ef, 1)).result) == :cannot_kick_yourself

      {state2, _} = Match.initiate_kick(state, 1, 5, 1_000)
      {_s, ef} = Match.initiate_kick(state2, 2, 4, 1_000)
      assert Result.name(hd(packets(ef, 2)).result) == :kick_already_active

      {state3, _} = Enum.reduce([3, 4, 5], {state, []}, fn cid, {s, _} -> Match.leave(s, cid, 900) end)
      {_s, ef} = Match.initiate_kick(state3, 1, 2, 1_000)
      assert Result.name(hd(packets(ef, 1)).result) == :vote_kick_disabled
    end

    test "the vote ends when the target leaves" do
      state = entered_match()
      {state, _} = Match.initiate_kick(state, 1, 5, 1_000)
      {state, ef} = Match.leave(state, 5, 1_100)
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteKickCancelled))
      assert Core.match_of(state, 1).kick == nil
    end

    test "a vote to disband ends the run when most agree" do
      state = entered_match()
      {state, ef} = Match.initiate_disband(state, 1, 1_000)
      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteSurrenderBegin))
      {state, _} = Match.cast_disband(state, 2, true, 1_100)
      {state, ef} = Match.cast_disband(state, 3, true, 1_200)
      assert {:close_instance, {3404, 7}, :disbanded} in ef
      assert state.matches == %{}
    end

    test "a vote to disband that most refuse fails" do
      state = entered_match()
      {state, _} = Match.initiate_disband(state, 1, 1_000)
      {state, _} = Match.cast_disband(state, 2, false, 1_100)
      {state, _} = Match.cast_disband(state, 3, false, 1_200)
      {state, ef} = Match.cast_disband(state, 4, false, 1_300)
      assert has_packet?(ef, 5, W.ServerMatchingMatchVoteSurrenderFailed)
      assert Core.match_of(state, 1)
    end
  end

  # `Matching.Manager` gives every function `System.monotonic_time(:millisecond)`, which is below zero on a
  # running server (about -576,460,752,000 when it starts). A time that was never set is therefore not 0:
  # compared as 0 it is always in the future.
  describe "on the server's clock, which is below zero" do
    @boot -576_460_752_000

    test "a first kick vote starts" do
      state = entered_match(@boot)
      {_state, ef} = Match.initiate_kick(state, 1, 5, @boot + 1_000)
      for cid <- 1..4, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteKickBegin))
    end

    test "a first vote to disband starts" do
      state = entered_match(@boot)
      {_state, ef} = Match.initiate_disband(state, 1, @boot + 1_000)
      for cid <- 1..5, do: assert(has_packet?(ef, cid, W.ServerMatchingMatchVoteSurrenderBegin))
    end

    test "a refused kick vote names the wait that is left, and the next one starts after it" do
      state = entered_match(@boot)
      {state, _} = Match.initiate_kick(state, 1, 5, @boot + 1_000)
      {state, _} = Match.cast_kick(state, 2, 5, false, @boot + 1_100)
      # the second no of four voters: failed at +1,200; the initiator waits 5 minutes, everybody 60 s
      {state, _} = Match.cast_kick(state, 3, 5, false, @boot + 1_200)

      {_s, ef} = Match.initiate_kick(state, 1, 4, @boot + 2_200)
      assert [%W.ServerMatchingMatchOperationResult{result: r, wait_time_ms: 299_000}] = packets(ef, 1)
      assert Result.name(r) == :personal_kick_cooldown

      {_s, ef} = Match.initiate_kick(state, 2, 4, @boot + 2_200)
      assert [%W.ServerMatchingMatchOperationResult{result: r, wait_time_ms: 59_000}] = packets(ef, 2)
      assert Result.name(r) == :global_kick_cooldown

      {_s, ef} = Match.initiate_kick(state, 2, 4, @boot + 61_200)
      assert has_packet?(ef, 1, W.ServerMatchingMatchVoteKickBegin)
    end

    test "a refused vote to disband names the wait that is left, and the next one starts after it" do
      state = entered_match(@boot)
      {state, _} = Match.initiate_disband(state, 1, @boot + 1_000)
      {state, _} = Match.cast_disband(state, 2, false, @boot + 1_100)
      {state, _} = Match.cast_disband(state, 3, false, @boot + 1_200)
      # the third no of five voters: failed at +1,300; the initiator waits 5 minutes
      {state, _} = Match.cast_disband(state, 4, false, @boot + 1_300)

      {_s, ef} = Match.initiate_disband(state, 1, @boot + 2_300)
      assert [%W.ServerMatchingMatchOperationResult{result: r, wait_time_ms: 299_000}] = packets(ef, 1)
      assert Result.name(r) == :personal_surrender_cooldown

      # another member waits for nothing
      {_s, ef} = Match.initiate_disband(state, 2, @boot + 2_300)
      assert has_packet?(ef, 5, W.ServerMatchingMatchVoteSurrenderBegin)

      {_s, ef} = Match.initiate_disband(state, 1, @boot + 301_300)
      assert has_packet?(ef, 5, W.ServerMatchingMatchVoteSurrenderBegin)
    end

    test "a kicked player is shown the penalty, cannot queue during it and can after it" do
      state = entered_match(@boot)
      {state, _} = Match.initiate_kick(state, 1, 5, @boot + 1_000)
      {state, _} = Match.cast_kick(state, 2, 5, true, @boot + 1_100)
      {state, ef} = Match.cast_kick(state, 3, 5, true, @boot + 1_200)

      # 15 minutes for each of the 16 match types
      assert [%W.ServerMatchingPenaltyUpdated{penalty_times_ms: times}] =
               Enum.filter(packets(ef, 5), &match?(%W.ServerMatchingPenaltyUpdated{}, &1))

      assert times == List.duplicate(900_000, 16)

      {_s, ef} = queue(state, req(player(5), 107), @boot + 2_000)
      assert result_codes(ef, 5) == [:unable_to_queue]

      {_s, ef} = queue(state, req(player(5), 107), @boot + 901_200)
      refute :unable_to_queue in result_codes(ef, 5)
      assert has_packet?(ef, 5, W.ServerMatchingQueueJoin)
    end

    test "a penalty for one match type closes that type only" do
      # match type 1 is the test dungeon's; the expedition's is 8
      state = Core.put_penalty(core(), 9, 1, @boot + 60_000)

      assert Core.penalty_times(state, 9, @boot + 1_000) ==
               List.replace_at(List.duplicate(0, 16), 1, 59_000)

      {_s, ef} = queue(state, req(player(9), 10), @boot + 1_000)
      assert result_codes(ef, 9) == [:unable_to_queue]

      {_s, ef} = queue(state, req(player(9), 107), @boot + 1_000)
      refute :unable_to_queue in result_codes(ef, 9)
      assert has_packet?(ef, 9, W.ServerMatchingQueueJoin)
    end

    test "a player without a penalty is shown none" do
      assert Core.penalty_times(core(), 9, @boot + 1_000) == List.duplicate(0, 16)
    end
  end

  describe "MMR hook and PvP" do
    test "PvP maps cannot be queued (not built)" do
      pvp = %{@dungeon | id: 20, match_type: 0, team_size: 10}
      c = core(map: fn 20 -> pvp; id -> Enum.find(@maps, &(&1.id == id)) end, available?: fn m -> m.match_type != 0 end)
      {_s, ef} = queue(c, %{req(player(1), 107) | match_type: 0, map_ids: [20]})
      assert result_codes(ef, 1) == [:unable_to_queue]
    end
  end
end
