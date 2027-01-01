defmodule BezgelorWorld.Matching.ModuleChecksTest do
  @moduledoc """
  Issue #2309: server modules and the group finder. A module may keep a character out of it, or two characters out of
  one team; the finder asks wherever it puts players together.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Matching.{Core, Match, Result, Roles}
  alias BezgelorWorld.Test.ModuleStub

  @warrior 1
  @map %{
    id: 107,
    game_type_id: 78,
    world_id: 3404,
    name: "Test Expedition",
    match_type: 8,
    team_size: 5,
    min_level: 22,
    max_level: 50,
    type_flags: 0x3,
    veteran?: false,
    prerequisite_id: 0,
    prep_ms: 0,
    match_ms: 0
  }

  defp core do
    Core.new(
      map: fn id -> if id == @map.id, do: @map end,
      maps_for_game_type: fn id -> if id == @map.game_type_id, do: [@map], else: [] end,
      random_pool: fn _, _, _ -> [@map] end,
      available?: fn _ -> true end,
      shuffle: & &1
    )
  end

  defp player(cid),
    do: %{cid: cid, name: "P#{cid}", level: 30, class: @warrior, faction: 166, online: true}

  defp req(cid, others \\ []) do
    %{
      kind: :maps,
      party?: others != [],
      player: player(cid),
      members: Enum.map([cid | others], &player/1),
      match_type: 8,
      map_ids: [@map.id],
      game_type_id: 0,
      flags: 0,
      roles: Roles.eligible(@warrior),
      prime_level: 0
    }
  end

  defp queue_all(state, cids),
    do: Enum.reduce(cids, state, fn cid, s -> elem(Core.queue(s, req(cid), 0), 0) end)

  defp packets(effects, cid), do: for({:send, ^cid, p} <- effects, do: p)

  # Refuse these pairs (`{cid, nil}`: a player alone), whichever of the two is asked about first.
  defp refuse(pairs) do
    ModuleStub.install(
      check: [
        may_interact: fn %{kind: :group_finder} = asked ->
          pair = {asked.character_id, asked.other_character_id}
          back = {asked.other_character_id, asked.character_id}
          if pair in pairs or back in pairs, do: {:deny, "Not with them."}, else: :ok
        end
      ]
    )
  end

  test "a player who may not use the finder is refused, and told why" do
    refuse([{1, nil}])
    {state, effects} = Core.queue(core(), req(1), 0)
    assert Core.queued_types(state, 1) == []

    assert [
             %W.ServerMatchingQueueResultAnnounce{result: result},
             %ServerChat{text: "Not with them."}
           ] = packets(effects, 1)

    assert Result.name(result) == :unable_to_queue
    {state, _} = Core.queue(state, req(2), 0)
    assert Core.queued_types(state, 2) == [8]
  end

  test "a group with two who may not play together is refused" do
    refuse([{1, 2}])
    {state, effects} = Core.queue(core(), req(3, [1, 2]), 0)
    assert %{entries: 0, role_checks: 0} = Core.stats(state)
    assert Enum.any?(packets(effects, 3), &match?(%ServerChat{text: "Not with them."}, &1))
    {state, _} = Core.queue(state, req(3, [1, 4]), 0)
    assert %{role_checks: 1} = Core.stats(state)
  end

  test "two who may not play together are not put in one team" do
    refuse([{1, 2}])
    state = queue_all(core(), 1..5)
    assert Core.stats(state).proposals == 0
    state = queue_all(state, [6])
    assert %{responses: responses} = Core.proposal_of(state, 1)
    assert Enum.sort(Map.keys(responses)) == [1, 3, 4, 5, 6]
  end

  test "a replacement whom a member may not play with is not offered the place" do
    state = queue_all(core(), 1..5)

    {state, effects} =
      Enum.reduce(1..5, {state, []}, fn cid, {s, all} ->
        {s, more} = Core.proposal_response(s, cid, true, 100)
        {s, all ++ more}
      end)

    [id] = for {:form_match, id} <- effects, do: id
    {state, _} = Match.ready(state, id, 1, {3404, 7}, 200)

    state =
      Enum.reduce(1..4, state, fn cid, s ->
        elem(Match.member_entered(s, cid, {3404, 7}, 300), 0)
      end)

    {state, _} = Match.leave(state, 5, 400)
    {state, _} = Match.look_for_replacements(state, 1, 0, 500)

    refuse([{3, 9}])
    {state, _} = Core.queue(state, req(9), 600)
    assert Core.proposal_of(state, 9) == nil
    {state, effects} = Core.queue(state, req(10), 700)
    assert Core.proposal_of(state, 10)

    assert Enum.any?(
             packets(effects, 10),
             &match?(%W.ServerMatchingMatchInProgressReady{}, &1)
           )
  end

  test "without a module the same five make a team" do
    assert Core.stats(queue_all(core(), 1..5)).proposals == 1
  end
end
