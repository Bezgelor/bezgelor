defmodule BezgelorDb.Schema.OidcSubject do
  @moduledoc """
  The opaque, random name an account has on a site that signs people in with Bezgelor
  (`BezgelorDb.Oidc.subject/1`). It never changes. The row stays when its account is deleted,
  with no account on it, so the value is never given to anyone else. It also holds the player's yes to
  handing their data over (`BezgelorDb.Oidc.consent/3`): when, to which site and for which scopes.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "oidc_subjects" do
    belongs_to :account, BezgelorDb.Schema.Account
    field :subject, :string
    field :consented_at, :utc_datetime
    field :consent_client_id, :string
    field :consent_scope, :string

    timestamps(type: :utc_datetime, updated_at: false)
  end
end
