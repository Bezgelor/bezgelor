defmodule BezgelorDb.Schema.OidcConsent do
  @moduledoc """
  A player's yes to handing their data to one site that signs people in with Bezgelor
  (`BezgelorDb.Oidc.consent/3`): one row per account and site, with the scopes agreed to and when.
  It goes with its account.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "oidc_consents" do
    belongs_to :account, BezgelorDb.Schema.Account
    field :client_id, :string
    field :scope, :string
    field :consented_at, :utc_datetime
  end
end
