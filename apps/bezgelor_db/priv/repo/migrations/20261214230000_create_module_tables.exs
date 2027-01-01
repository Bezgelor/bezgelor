defmodule BezgelorDb.Repo.Migrations.CreateModuleTables do
  use Ecto.Migration

  # The server module system (apps/bezgelor_modules): which modules a realm enables, and their settings.
  # A module's own data lives in its own Postgres schema (mod_<name>), never here.
  def change do
    create table(:module_realms, primary_key: false) do
      add(:module, :string, null: false, primary_key: true)
      add(:realm_id, :integer, null: false, primary_key: true)
      add(:enabled, :boolean, null: false, default: false)
      add(:updated_by_account_id, :integer)

      timestamps(type: :utc_datetime)
    end

    # realm_id 0 is the setting for every realm; a row with a realm id overrides it for that realm.
    create table(:module_settings, primary_key: false) do
      add(:module, :string, null: false, primary_key: true)
      add(:realm_id, :integer, null: false, primary_key: true, default: 0)
      add(:key, :string, null: false, primary_key: true)
      add(:value, :map, null: false)
      add(:updated_by_account_id, :integer)

      timestamps(type: :utc_datetime)
    end
  end
end
