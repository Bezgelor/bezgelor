defmodule BezgelorDb.Repo.Migrations.ForgetAreaUnlocksOfGivenChallenges do
  use Ecto.Migration

  # Challenges that a unit in the world gives (an EMP Pistol, Fire Bombs, a Discarded Torch, a Glop Gun, a
  # dead soldier or trooper): their areas unlocked them, and the client then no longer offered the unit.
  # Records unlocked that way and never completed or failed go, so that those characters find the unit too.
  @given [63, 208, 522, 557, 689, 1088]

  def up, do: execute(sql())

  def sql do
    """
    DELETE FROM character_challenges
    WHERE challenge_id IN (#{Enum.join(@given, ", ")})
      AND completion_count = 0 AND failure_count = 0 AND best_tier = 0 AND last_tier = 0
      AND reward_points = 0 AND last_completed_at IS NULL AND cooldown_until IS NULL
    """
  end

  def down, do: :ok
end
