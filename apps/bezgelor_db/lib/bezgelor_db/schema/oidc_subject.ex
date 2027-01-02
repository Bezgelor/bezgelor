defmodule BezgelorDb.Schema.OidcSubject do
  @moduledoc """
  The opaque, random name an account has on the sites that sign people in with Bezgelor
  (`BezgelorDb.Oidc.subject/1`). It never changes. The row stays when its account is deleted,
  with no account on it, so the value is never given to anyone else.

  The `consent_*` fields have room for one site's yes and are from before
  `BezgelorDb.Schema.OidcConsent`, which has a row per site. They are still read and written
  (`BezgelorDb.Oidc.consent/3`), so a release from before it can run beside this one.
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
