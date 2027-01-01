defmodule BezgelorMod.Rulesets.Migrations.CreateFellowships do
  use Ecto.Migration

  # Runs in the Postgres schema mod_rulesets (Bezgelor.Modules.Migrate).
  def change do
    create table(:fellowships) do
      add(:realm_id, :integer, null: false)
      add(:founder_id, :integer, null: false)
      add(:created_at, :utc_datetime, null: false)
    end

    # A character is in one fellowship at most. The id says who has been in it longest.
    create table(:members) do
      add(:fellowship_id, :integer, null: false)
      add(:character_id, :integer, null: false)
      add(:joined_at, :utc_datetime, null: false)
    end

    create(unique_index(:members, [:character_id]))
    create(index(:members, [:fellowship_id]))
  end
end
