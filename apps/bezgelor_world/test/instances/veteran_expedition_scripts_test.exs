defmodule BezgelorWorld.Instances.VeteranExpeditionScriptsTest do
  @moduledoc """
  A veteran expedition's scripts bring their creatures in at the instance's veteran level (issue #2956): the client's
  veteran rows are level 50 (Creature2 69074 to 69084 for Outpost M-13). Outpost M-13's phases, marauders and asteroids
  had the normal level (14) whatever the run. (The Cyclopean Parasite's Spawnlings: infestation_cyclopean_test; the
  bosses' hazards: expedition_encounters_test.)
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Creatures
  alias BezgelorWorld.Scripts.{EvilFromTheEther, Expedition, OutpostM13, OutpostM13Shards}

  defp ctx(difficulty),
    do: %Context{
      z: %{zone_data: %{instance: %{difficulty: difficulty}}, player_info: %{}, entities: %{}}
    }

  # (a thing a script drops, Katja's schematics, names no level)
  defp levels(actions),
    do: for({:spawn, _, _, opts} <- actions, level = Map.new(opts)[:level], uniq: true, do: level)

  test "the level of a run is its document's, by difficulty" do
    # (An expedition of a housing plot is made at its players' level, `level.party`, and has no veteran run.)
    for doc <- Instances.all(), doc["kind"] == "expedition", doc["level"], is_nil(doc["level"]["party"]) do
      assert Expedition.creature_level(doc["world_id"], ctx(0)) ==
               doc["level"]["normal_creature_level"],
             doc["slug"]

      assert Expedition.creature_level(doc["world_id"], ctx(1)) == 50, doc["slug"]
    end
  end

  for {event, world, normal} <- [{OutpostM13.Event, 1319, 14}, {EvilFromTheEther.Event, 3404, 23}] do
    test "every phase of #{inspect(event)} comes at level #{normal}, on veteran at 50" do
      phases = Instances.phases(Instances.for_world(unquote(world)))

      for phase <- phases -- [0] do
        assert levels(unquote(event).on_public_event_phase(phase, ctx(1))) == [50],
               "phase #{phase}"

        assert levels(unquote(event).on_public_event_phase(phase, ctx(0))) in [
                 [],
                 [unquote(normal)]
               ],
               "phase #{phase}"
      end
    end
  end

  test "Outpost M-13's marauders come into the hold at the run's level" do
    for {difficulty, level} <- [{0, 14}, {1, 50}] do
      ctx = %{
        ctx(difficulty)
        | z: Map.put(ctx(difficulty).z, :zone_creatures, Creatures.new(1319))
      }

      {actions, _state} = OutpostM13Shards.on_public_event_objective(108, 253, :active, 0, ctx)
      marauders = for {:spawn, id, _, _} = a when id in [23_453, 23_454] <- actions, do: a
      assert length(marauders) == 4
      assert levels(marauders) == [level]
    end
  end
end
