defmodule BezgelorDb.Repo.Migrations.CreateOidcConsents do
  use Ecto.Migration

  # A player's yes, one row for each site they sign in to (docs/design/openid-provider.md). `oidc_subjects` has room
  # for one site's. The answers it holds are copied; the subjects themselves are not touched.
  #
  # Safe while an older release still runs: one new table, and nothing is renamed or dropped. That release goes on
  # reading and writing the `consent_*` columns of `oidc_subjects`. What it writes there after this copy counts too,
  # because `BezgelorDb.Oidc.consented?/3` reads both places. Rolling back drops the table and leaves the columns.
  def up do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'")

    create table(:oidc_consents) do
      add(:account_id, references(:accounts, on_delete: :delete_all), null: false)
      add(:client_id, :string, null: false)
      add(:scope, :string, null: false)
      add(:consented_at, :utc_datetime, null: false)
    end

    create(unique_index(:oidc_consents, [:account_id, :client_id]))

    execute(copy_sql())
  end

  def down do
    execute("SET LOCAL lock_timeout TO '5s'")
    drop(table(:oidc_consents))
  end

  # A subject whose account is gone has nobody left to ask.
  def copy_sql do
    """
    INSERT INTO oidc_consents (account_id, client_id, scope, consented_at)
    SELECT account_id, consent_client_id, consent_scope, consented_at
      FROM oidc_subjects
     WHERE account_id IS NOT NULL AND consent_client_id IS NOT NULL
       AND consent_scope IS NOT NULL AND consented_at IS NOT NULL
    ON CONFLICT (account_id, client_id) DO NOTHING
    """
  end
end
