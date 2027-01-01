defmodule BezgelorMod.Rulesets.Migrations.CreateRuns do
  use Ecto.Migration

  # Runs in the Postgres schema mod_rulesets (Bezgelor.Modules.Migrate).
  def change do
    # A character takes on a ruleset once, so a run is never replaced: it ends in another state.
    create table(:runs) do
      add(:realm_id, :integer, null: false)
      add(:character_id, :integer, null: false)
      add(:ruleset, :string, null: false)
      add(:state, :string, null: false, default: "active")
      add(:joined_at, :utc_datetime, null: false)
      add(:joined_level, :integer, null: false)
      add(:ended_at, :utc_datetime)
      add(:ended_level, :integer)
      # When leaving takes effect, while it is waited for.
      add(:leave_at, :utc_datetime)
      # A fall: place, killer and cause. A restored run: who and when.
      add(:data, :map, null: false, default: %{})
    end

    create(unique_index(:runs, [:character_id, :ruleset]))
    create(index(:runs, [:realm_id, :ruleset, :state]))

    create table(:rewards, primary_key: false) do
      add(:run_id, :integer, null: false, primary_key: true)
      add(:key, :string, null: false, primary_key: true)
      # What it gives, as it was when it was earned: "title:78,item:77729".
      add(:gives, :text, null: false)
      add(:status, :string, null: false, default: "pending")
      add(:earned_at, :utc_datetime, null: false)
      add(:granted_at, :utc_datetime)
    end

    # One row for each quest, zone or faction that counts toward a milestone.
    create table(:steps, primary_key: false) do
      add(:run_id, :integer, null: false, primary_key: true)
      add(:milestone, :string, null: false, primary_key: true)
      add(:ref, :integer, null: false, primary_key: true)
    end

    # The characters whose players said they may be listed.
    create table(:listed, primary_key: false) do
      add(:character_id, :integer, null: false, primary_key: true)
    end
  end
end
