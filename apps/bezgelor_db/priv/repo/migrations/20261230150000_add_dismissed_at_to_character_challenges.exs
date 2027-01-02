defmodule BezgelorDb.Repo.Migrations.AddDismissedAtToCharacterChallenges do
  use Ecto.Migration

  # When the character first gave a run of the challenge up. Null: never, or before this was kept.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    alter table(:character_challenges) do
      add(:dismissed_at, :utc_datetime_usec)
    end
  end
end
