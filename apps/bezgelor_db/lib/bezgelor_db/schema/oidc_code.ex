defmodule BezgelorDb.Schema.OidcCode do
  @moduledoc """
  An authorisation code that has not been used yet (`BezgelorDb.Oidc`): the SHA-256 of the code,
  never the code, and everything it is bound to. `session_epoch` is the account's at the sign-in
  (`BezgelorPortal.Auth.session_epoch/1`), so a password reset since then voids the code.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  schema "oidc_codes" do
    belongs_to :account, BezgelorDb.Schema.Account
    field :code_hash, :binary, redact: true
    field :session_epoch, :integer
    field :client_id, :string
    field :redirect_uri, :string
    field :scope, :string
    field :nonce, :string, redact: true
    field :code_challenge, :string, redact: true
    field :expires_at, :utc_datetime_usec
  end
end
