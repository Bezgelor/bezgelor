defmodule BezgelorMod.AccountAchievements.Migrations.CreateCompletions do
  use Ecto.Migration

  # Runs in the Postgres schema mod_account_achievements (Bezgelor.Modules.Migrate).
  def change do
    create table(:completions, primary_key: false) do
      add(:account_id, :integer, null: false, primary_key: true)
      add(:achievement_id, :integer, null: false, primary_key: true)
      add(:first_character_id, :integer, null: false)
      add(:completed_at, :utc_datetime, null: false)
    end

    # One row, written when the backfill has run.
    create table(:backfills, primary_key: false) do
      add(:done_at, :utc_datetime, null: false)
    end
  end
end
