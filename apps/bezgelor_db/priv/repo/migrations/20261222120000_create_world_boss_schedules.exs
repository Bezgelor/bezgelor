defmodule BezgelorDb.Repo.Migrations.CreateWorldBossSchedules do
  use Ecto.Migration

  # When each world boss arrives next, and until when one who is up stays, so that a restart of the
  # server keeps both. One new table only: safe on a running server, an older release does not read
  # it, and rolling back drops it.
  def change do
    create table(:world_boss_schedules) do
      add(:boss, :string, null: false)
      add(:world_id, :integer, null: false)
      add(:arrives_at, :utc_datetime_usec, null: false)
      add(:leaves_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime)
    end

    create(unique_index(:world_boss_schedules, [:world_id, :boss]))
  end
end
