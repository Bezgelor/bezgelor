defmodule BezgelorWorld.Challenges.NearEnoughCountsTest do
  @moduledoc """
  "Near Enough Counts" (challenge 455, Larallen Highlands in Ellevar; GitHub #4301) asks for its rocket to be used on
  Shadowblade Spies, and the world had none. That a press of the rocket at one counts: `ability_units_test.exs`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Creatures

  @challenge 455
  @spy 31_395
  # The middle of the challenge's indicator (WorldLocation2 24292, radius 150 m).
  @indicator {-3050.2, -3915.5}

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    {:ok, spies: Enum.filter(defs, &(&1.creature_id == @spy))}
  end

  defp flat([x, _, z], {a, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  test "its spies stand in its area, more than a run needs", %{spies: spies} do
    spell = Challenge.ability_spell(@challenge)
    {running, _} = Challenge.activate(%Challenge{}, @challenge, 0, %{force: true})
    assert Challenge.ability_aimed?(running, spell, @spy)

    # It asks for seven in 95 seconds (ChallengeTier 1073).
    assert length(spies) > 2 * 7
    for spy <- spies, do: assert(flat(spy.position, @indicator) < 155.0)
  end

  test "each can be fought and is back after a minute", %{spies: spies} do
    for spy <- spies do
      assert spy.entity_type == 0
      assert spy.respawn_time_ms == 60_000
      assert spy.faction1 == 218
    end
  end

  test "no two of them are one spy seen twice", %{spies: spies} do
    for %{position: [x, _, z] = a} <- spies, %{position: b} <- spies, a != b do
      assert flat(b, {x, z}) > 14.0
    end
  end
end
