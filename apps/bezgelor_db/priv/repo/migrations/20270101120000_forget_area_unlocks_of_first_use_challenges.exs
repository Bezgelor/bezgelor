defmodule BezgelorDb.Repo.Migrations.ForgetAreaUnlocksOfFirstUseChallenges do
  use Ecto.Migration

  # Collect challenges whose units the client offers only while the challenge is locked or active (the Beer Cans of
  # Radiant Contraband, 443): their areas unlocked them, and the client then no longer offered the units. Records
  # unlocked that way and never completed or failed go, so that those characters can use the units too.
  @first_use [
    65,
    68,
    80,
    117,
    315,
    328,
    429,
    438,
    443,
    446,
    453,
    465,
    531,
    554,
    576,
    601,
    659,
    661,
    673,
    676,
    687,
    694,
    970,
    1_000,
    1_001,
    1_033,
    1_047,
    1_083,
    1_084
  ]

  def up, do: execute(sql())

  def sql do
    """
    DELETE FROM character_challenges
    WHERE challenge_id IN (#{Enum.join(@first_use, ", ")})
      AND completion_count = 0 AND failure_count = 0 AND best_tier = 0 AND last_tier = 0
      AND reward_points = 0 AND last_completed_at IS NULL AND cooldown_until IS NULL
    """
  end

  def down, do: :ok
end
