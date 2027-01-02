defmodule BezgelorDb.Repo.Migrations.CreateApiKeys do
  use Ecto.Migration

  # Keys for programs that read this server's data (BezgelorDb.ApiKeys, docs/design/api-keys.md). Only the hash of a
  # key is stored. A new table alone: code from before it does not know it.
  def change do
    create table(:api_keys) do
      add(:name, :string, null: false)
      add(:contact, :string, null: false)
      add(:permissions, {:array, :string}, null: false)
      add(:per_minute, :integer, null: false)
      add(:key_hash, :binary, null: false)
      # Who made it. The key outlives the account.
      add(:created_by, references(:accounts, on_delete: :nilify_all))
      add(:last_used_at, :utc_datetime)
      add(:expires_at, :utc_datetime)
      add(:revoked_at, :utc_datetime)
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create(unique_index(:api_keys, [:key_hash]))
  end
end
