defmodule BezgelorDb.Repo.Migrations.CreateOidcProvider do
  use Ecto.Migration

  # The website as a sign-in provider for one registered site (docs/design/openid-provider.md).
  # Two new tables only, so it is safe on a running server, and rolling back drops them.
  def change do
    # The name an account has on the other site. It must never change and never pass to anyone
    # else, so a row outlives its account (nilify) and keeps its value taken.
    create table(:oidc_subjects) do
      add(:account_id, references(:accounts, on_delete: :nilify_all))
      add(:subject, :string, null: false)
      # The player's yes to handing their data over: when, to which site and for which scopes.
      add(:consented_at, :utc_datetime)
      add(:consent_client_id, :string)
      add(:consent_scope, :string)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create(unique_index(:oidc_subjects, [:account_id]))
    create(unique_index(:oidc_subjects, [:subject]))

    # Authorisation codes waiting to be used, by the SHA-256 of the code. Using one deletes it.
    create table(:oidc_codes) do
      add(:code_hash, :binary, null: false)
      add(:account_id, references(:accounts, on_delete: :delete_all), null: false)
      add(:session_epoch, :bigint)
      add(:client_id, :string, null: false)
      add(:redirect_uri, :text, null: false)
      add(:scope, :string, null: false)
      add(:nonce, :string, null: false)
      add(:code_challenge, :string, null: false)
      add(:expires_at, :utc_datetime_usec, null: false)
    end

    create(unique_index(:oidc_codes, [:code_hash]))
    create(index(:oidc_codes, [:account_id]))
    create(index(:oidc_codes, [:expires_at]))
  end
end
