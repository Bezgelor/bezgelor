defmodule BezgelorWorld.Matching.WaitingTest do
  @moduledoc """
  Who waits for a match is not logged out for doing nothing (`BezgelorProtocol.Inactivity`): those in a queue, in a role
  check, or with an offered match on screen.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Matching.{Core, Manager, Roles}

  @expedition %{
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

  defp waiting?(core, cid) do
    assert {:reply, answer, %{core: ^core}} =
             Manager.handle_call({:waiting?, cid}, nil, %{core: core})

    answer
  end

  defp queued(cid) do
    core =
      Core.new(
        map: fn id -> if id == 107, do: @expedition end,
        maps_for_game_type: fn _ -> [@expedition] end,
        random_pool: fn _, _, _ -> [@expedition] end,
        available?: fn _ -> true end,
        shuffle: & &1
      )

    player = %{cid: cid, name: "P#{cid}", level: 30, class: 1, faction: 166, online: true}

    {core, _effects} =
      Core.queue(
        core,
        %{
          kind: :maps,
          party?: false,
          player: player,
          members: [player],
          match_type: 8,
          map_ids: [107],
          game_type_id: 0,
          flags: 0,
          roles: Roles.eligible(1),
          prime_level: 0
        },
        0
      )

    core
  end

  test "a player in a queue waits, one who isn't doesn't" do
    core = queued(5)
    assert Core.queued_types(core, 5) == [8]
    assert waiting?(core, 5)
    refute waiting?(core, 6)
  end

  test "a player taken out of the queue no longer waits" do
    {core, _effects} = Core.force_remove(queued(5), 5, 1)
    refute waiting?(core, 5)
  end

  test "a role check and an offered match count too" do
    core = queued(5)
    assert waiting?(%{core | char_role_check: Map.put(core.char_role_check, 6, 1)}, 6)
    assert waiting?(%{core | char_proposal: Map.put(core.char_proposal, 7, 1)}, 7)
  end

  test "the connection asks for its character; a session without one waits for nothing" do
    refute Instances.waiting_for_match?(%{character_id: 987_654_321})
    refute Instances.waiting_for_match?(%{})
  end
end
