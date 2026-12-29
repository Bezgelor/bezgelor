defmodule BezgelorDb.Repo.Migrations.CreateMultiClaimGiveBacks do
  use Ecto.Migration

  # The accounts that got back the Multi-Claim account items an older version deleted when they were taken
  # (BezgelorWorld.Account.GiveBack), one row each and what it was given, so it happens once. The table is
  # empty here on purpose: a migration runs while the older version is still serving players, and that
  # version would delete the items again. The accounts are done as they log in.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    create table(:multi_claim_give_backs, primary_key: false) do
      add(:account_id, references(:accounts, on_delete: :delete_all), primary_key: true)
      add(:account_item_ids, {:array, :integer}, null: false, default: [])
      timestamps(type: :utc_datetime, updated_at: false)
    end
  end
end
