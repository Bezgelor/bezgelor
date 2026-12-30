defmodule BezgelorWorld.Matching.WarplotMatchTest do
  @moduledoc """
  Warplots in the group finder, without processes: two warparties, each on its own side, with mercenaries for the
  places that are left; what does not make a match; the warparties the match is told of; that a warparty is busy from
  its first request to the end of its battle.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorWorld.Matching.{Core, Match, Pvp, Roles}

  @warrior 1
  @iron 71
  @steel 72

  # The client's map 1 with teams of 3; two members of a warparty have to be in the queue.
  @warplot %{
    id: 1,
    game_type_id: 9,
    world_id: 1610,
    name: "Warplots",
    match_type: 4,
    team_size: 3,
    min_level: 50,
    max_level: 50,
    type_flags: 0,
    veteran?: false,
    prerequisite_id: 0,
    prep_ms: 5_000,
    match_ms: 0,
    rules: 1,
    wave_ms: 15_000
  }

  setup do
    env = [
      pvp_entry_wait_ms: 10_000,
      pvp_fill_timeout_ms: 60_000,
      warplot_queue_members: 2,
      pvp_forfeit_grace_ms: 20_000
    ]

    for {k, v} <- env, do: Application.put_env(:bezgelor_world, k, v)
    on_exit(fn -> for {k, _} <- env, do: Application.delete_env(:bezgelor_world, k) end)
    :ok
  end

  defp core do
    Core.new(
      map: fn id -> if id == 1, do: @warplot end,
      maps_for_game_type: fn _ -> [@warplot] end,
      random_pool: fn _, _, _ -> [] end,
      available?: fn _ -> true end,
      shuffle: & &1
    )
  end

  # Factions alternate: a warparty's team may be of both.
  defp player(cid),
    do: %{
      cid: cid,
      name: "P#{cid}",
      level: 50,
      class: @warrior,
      faction: 166 + rem(cid, 2),
      online: true
    }

  defp req(cid, warparty) do
    player = player(cid)

    %{
      kind: :maps,
      party?: false,
      player: player,
      members: [player],
      match_type: 4,
      map_ids: [1],
      game_type_id: 0,
      flags: 0,
      roles: Roles.eligible(@warrior),
      prime_level: 0,
      warparty: warparty
    }
  end

  # `[{cid, warparty | nil}]`, queued one after the other.
  defp queued(requests) do
    Enum.reduce(requests, {core(), []}, fn {cid, warparty}, {s, ef} ->
      {s, more} = Core.queue(s, req(cid, warparty), 0)
      {s, ef ++ more}
    end)
  end

  defp proposal(state, now) do
    {state, _} = Core.sweep(state, now)
    {state, List.first(Map.values(state.proposals))}
  end

  test "two warparties and their mercenaries: each on its side, and the match knows whose is which" do
    {state, ef} = queued([{1, @iron}, {2, @iron}, {3, @steel}, {4, @steel}, {5, nil}, {6, nil}])
    assert {:warparty_queued, @iron} in ef and {:warparty_queued, @steel} in ef
    {state, p} = proposal(state, 1_000)

    assert p.how == :full
    assert %{1 => 0, 2 => 0, 3 => 1, 4 => 1} = p.sides
    assert Enum.sort([p.sides[5], p.sides[6]]) == [0, 1], "a mercenary for each side"
    assert p.warparties == %{0 => @iron, 1 => @steel}

    {state, ef} =
      Enum.reduce(1..6, {state, []}, fn cid, {s, ef} ->
        {s, more} = Core.proposal_response(s, cid, true, 2_000)
        {s, ef ++ more}
      end)

    [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
    {state, _} = Match.ready(state, id, nil, {1610, 3}, 3_000)
    match = state.matches[id]
    assert %{warparties: %{0 => @iron, 1 => @steel}, warplot_opts: %{}} = Pvp.setup(match)

    # Busy from the queue to the end.
    assert Core.warparty_busy?(state, @iron)
    refute Core.warparty_busy?(state, 73)
    refute Core.warparty_busy?(put_in(state.matches[id].status, :finished), @iron)
  end

  test "a warparty alone, with any number of mercenaries, or against too few of another, waits" do
    for requests <- [
          for(cid <- 1..6, do: {cid, @iron}),
          [{1, @iron}, {2, @iron} | for(cid <- 3..6, do: {cid, nil})],
          [{1, @iron}, {2, @iron}, {3, @steel}, {4, nil}, {5, nil}, {6, nil}],
          for(cid <- 1..6, do: {cid, nil})
        ] do
      {state, _} = queued(requests)
      assert {_, nil} = proposal(state, 10_000_000)
      assert Core.warparty_busy?(state, @iron) == List.keymember?(requests, @iron, 1)
    end
  end

  test "after the wait a battle starts with the places that are filled, the same on both sides" do
    {state, _} = queued([{1, @iron}, {2, @iron}, {3, @steel}, {4, @steel}, {5, @steel}])
    assert {state, nil} = proposal(state, 59_000)
    {state, p} = proposal(state, 60_000)
    assert p.how == :short
    assert p.sides == %{1 => 0, 2 => 0, 3 => 1, 4 => 1}
    assert Core.queued_types(state, 5) == [4], "the newest stays in the queue"
  end

  test "a battle has no time limit, and one a GM starts is not lost by an empty side" do
    players = [player(1), player(2)]

    opts = [
      teams: %{1 => 1, 2 => 1},
      warparties: %{0 => nil, 1 => @iron},
      no_forfeit: true,
      prep_ms: 100,
      warplot: %{structures: 0.05}
    ]

    {state, ef} = Core.force_match(core(), players, 1, 0, opts)
    [{:form_match, id}] = Enum.filter(ef, &match?({:form_match, _}, &1))
    {state, _} = Match.ready(state, id, nil, {1610, 3}, 0)

    assert %{warparties: %{1 => @iron}, warplot_opts: %{structures: 0.05}} =
             Pvp.setup(state.matches[id])

    assert Map.new(state.matches[id].members, fn {cid, m} -> {cid, m.team} end) == %{
             1 => 1,
             2 => 1
           }

    state =
      Enum.reduce(1..2, state, fn cid, s ->
        s |> Match.member_entered(cid, {1610, 3}, 10) |> elem(0)
      end)

    state =
      Enum.reduce([20, 200, 60_000, 100_000_000], state, fn now, s ->
        s |> Core.tick(now) |> elem(0)
      end)

    assert %{state: :in_progress, ends_at: nil} = state.matches[id].pvp
  end
end
