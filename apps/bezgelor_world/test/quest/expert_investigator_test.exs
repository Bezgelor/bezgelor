defmodule BezgelorWorld.Quest.ExpertInvestigatorTest do
  @moduledoc """
  "Expert Investigator" (challenge 193, Galeras: "Can you find the key on your first try? Interrogate the lying XAS staff") counts
  one use of the CSP Disruptor, Spell4 26955 of the quest Spurious Logic (4850). It could not be finished: the disruptor was
  offered to no one. With the quest's ability the challenge can be finished, by a player who has the quest's step open.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.Quest.MemoryStore

  @challenge 193
  @quest 4850
  @accepted 1
  @csp_disruptor 26_955
  # An XAS guard of the quest, as designed_spawns.json places her at the excavation site (world 51).
  @staff 18_005
  @staff_at {5111.139, -757.106, -3951.322}

  test "a player questions one of the staff with the disruptor and finishes the challenge" do
    id = 86_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: @accepted,
      flags: 2,
      objectives: [0, 0, 0],
      reset: nil
    })

    zone =
      start_zone(
        scripts: nil,
        world_id: 51,
        instance_id: 986_000 + System.unique_integer([:positive]),
        load_timeout: 60_000
      )

    assert [_] = creatures_of(zone, @staff, @staff_at, 2.0)
    {x, y, z} = @staff_at

    player =
      enter(zone, connection(),
        id: id,
        position: {x + 4.0, y, z},
        character: [level: 17, faction_id: 167],
        health: 100_000
      )

    assert activity(zone, {:challenge, player, :unlock, @challenge, 1}) == :ok
    assert activity(zone, {:challenge, player, :activate, @challenge, 1}) == :ok
    collect_packets_for(200)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @csp_disruptor,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(
             fn ->
               records = activity(zone, {:player_challenges, player}).challenges.records
               match?(%{completion_count: 1}, records[@challenge])
             end,
             8_000
           )

    assert script_errors(zone) == []
  end
end
