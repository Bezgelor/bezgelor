defmodule BezgelorDb.Repo.Migrations.CreateModuleMintsAndCharacters do
  use Ecto.Migration

  # What a server module may do (docs/plans/2026-12-14-modules-design.md 3.7):
  #
  #   * module_mints: what a module has minted today, by kind (items, credits), against its daily cap.
  #   * module_characters: the characters a module owns (never logged in), found again by name.
  #
  # A module character belongs to an account of kind "module" (never logged in), so the kind check
  # that bots added (human, bot) gains that third value.
  def up do
    create table(:module_mints, primary_key: false) do
      add(:module, :string, null: false, primary_key: true)
      add(:day, :date, null: false, primary_key: true)
      add(:kind, :string, null: false, primary_key: true)
      add(:amount, :bigint, null: false, default: 0)
    end

    create table(:module_characters, primary_key: false) do
      add(:module, :string, null: false, primary_key: true)
      add(:realm_id, :integer, null: false, primary_key: true)
      add(:name, :string, null: false, primary_key: true)
      add(:account_id, :integer, null: false)
      add(:character_id, :integer, null: false)

      timestamps(type: :utc_datetime)
    end

    create(unique_index(:module_characters, [:character_id]))

    drop(constraint(:accounts, :accounts_kind))
    create(constraint(:accounts, :accounts_kind, check: "kind IN ('human', 'bot', 'module')"))
  end

  def down do
    drop(constraint(:accounts, :accounts_kind))
    create(constraint(:accounts, :accounts_kind, check: "kind IN ('human', 'bot')"))

    drop(table(:module_characters))
    drop(table(:module_mints))
  end
end
