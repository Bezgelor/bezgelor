defmodule BezgelorDb.Repo.Migrations.CreateCharacterBuffs do
  use Ecto.Migration

  # The persistent buffs of a character, for the next login (BezgelorDb.CharacterBuffs). One new table only: safe on
  # a running server, an older release does not read it, and rolling back drops it.
  def change do
    create table(:character_buffs) do
      add(:character_id, references(:characters, on_delete: :delete_all), null: false)
      add(:spell4_id, :integer, null: false)
      add(:stacks, :integer, null: false, default: 1)
      add(:rows, :map, null: false)
      add(:kept_at, :utc_datetime_usec, null: false)
    end

    create(index(:character_buffs, [:character_id]))
  end
end
