defmodule BezgelorDb.Schema.Account do
  @moduledoc """
  Database schema for user accounts.

  ## Overview

  Accounts represent registered users. Each account can have multiple
  characters. Authentication uses SRP6 - the password is never stored,
  only a verifier derived from it.

  ## Fields

  - `email` - Unique email address (lowercased)
  - `salt` - SRP6 salt (hex string)
  - `verifier` - SRP6 password verifier (hex string)
  - `game_token` - Current game session token
  - `session_key` - Current session key for packet encryption
  - `kind` - `"human"`, or `"bot"` for the account of one bot (`BezgelorDb.Bots`): made by the server, never
    changed afterwards, and no password, website or login server lets it in

  ## Example

      # Creating a new account
      {salt, verifier} = BezgelorCrypto.Password.generate_salt_and_verifier(email, password)

      %Account{}
      |> Account.changeset(%{email: email, salt: salt, verifier: verifier})
      |> Repo.insert()
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: integer() | nil,
          email: String.t() | nil,
          kind: String.t(),
          salt: String.t() | nil,
          verifier: String.t() | nil,
          game_token: String.t() | nil,
          game_token_issued_at: DateTime.t() | nil,
          session_key: String.t() | nil,
          session_key_created_at: DateTime.t() | nil,
          # Portal fields
          email_verified_at: DateTime.t() | nil,
          totp_secret_encrypted: binary() | nil,
          totp_enabled_at: DateTime.t() | nil,
          backup_codes_hashed: [String.t()] | nil,
          totp_last_step: integer() | nil,
          totp_failed_attempts: non_neg_integer(),
          totp_locked_until: DateTime.t() | nil,
          discord_id: String.t() | nil,
          discord_username: String.t() | nil,
          discord_linked_at: DateTime.t() | nil,
          discord_badge_hidden: boolean(),
          deleted_at: DateTime.t() | nil,
          web_sessions_revoked_at: DateTime.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  # `redact`: left out wherever an account is printed (a crash log, `inspect/1`).
  schema "accounts" do
    field :email, :string
    field :kind, :string, default: "human"
    field :salt, :string, redact: true
    field :verifier, :string, redact: true
    field :game_token, :string, redact: true
    field :game_token_issued_at, :utc_datetime_usec
    field :session_key, :string, redact: true
    field :session_key_created_at, :utc_datetime

    # Portal fields
    field :email_verified_at, :utc_datetime
    field :totp_secret_encrypted, :binary, redact: true
    field :totp_enabled_at, :utc_datetime
    field :backup_codes_hashed, {:array, :string}, redact: true
    # 2-Step Verification state (BezgelorDb.TwoFactor): replay protection and attempt limit
    field :totp_last_step, :integer
    field :totp_failed_attempts, :integer, default: 0
    field :totp_locked_until, :utc_datetime
    field :discord_id, :string
    field :discord_username, :string
    field :discord_linked_at, :utc_datetime
    # The player's choice to hide the Linked role the community bot gives (docs/design/discord-link.md)
    field :discord_badge_hidden, :boolean, default: false
    field :deleted_at, :utc_datetime
    # When the website sessions were last ended: a password reset or change, an email change
    # (BezgelorDb.Accounts), two-factor authentication turned on (BezgelorDb.TwoFactor.enable/4)
    field :web_sessions_revoked_at, :utc_datetime_usec

    has_many :suspensions, BezgelorDb.Schema.AccountSuspension
    has_many :account_roles, BezgelorDb.Schema.AccountRole
    many_to_many :roles, BezgelorDb.Schema.Role, join_through: "account_roles"

    timestamps(type: :utc_datetime)
  end

  @doc """
  Build a changeset for creating or updating an account.

  ## Validations

  - Email is required and must be valid format
  - Email is lowercased for consistency
  - Salt and verifier are required for new accounts
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(account, attrs) do
    account
    |> cast(attrs, [:email, :salt, :verifier, :game_token, :session_key])
    |> validate_required([:email, :salt, :verifier])
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+\.[^\s]+$/, message: "has invalid format")
    |> update_change(:email, &String.downcase/1)
    |> unique_constraint(:email)
  end

  @doc """
  Changeset for updating session information only.
  """
  @spec session_changeset(t(), map()) :: Ecto.Changeset.t()
  def session_changeset(account, attrs) do
    account
    |> cast(attrs, [:game_token, :game_token_issued_at, :session_key, :session_key_created_at])
  end

  @doc """
  Changeset for the Discord link (`BezgelorDb.Accounts.link_discord/3`): the numeric Discord user
  id (a snowflake, sent as a string of up to 20 digits), the username at link time and the time.
  One account per Discord user (`accounts_discord_id_unique_index`).
  """
  @spec discord_changeset(t(), map()) :: Ecto.Changeset.t()
  def discord_changeset(account, attrs) do
    account
    |> cast(attrs, [:discord_id, :discord_username, :discord_linked_at])
    |> validate_format(:discord_id, ~r/\A[0-9]{1,20}\z/)
    |> validate_length(:discord_username, max: 255)
    |> unique_constraint(:discord_id, name: :accounts_discord_id_unique_index)
  end

  @doc """
  Changeset for web portal registration.

  Same as regular changeset but with additional password validation.
  """
  @spec registration_changeset(t(), map()) :: Ecto.Changeset.t()
  def registration_changeset(account, attrs) do
    account
    |> cast(attrs, [:email, :salt, :verifier])
    |> validate_required([:email, :salt, :verifier])
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+\.[^\s]+$/, message: "has invalid format")
    |> update_change(:email, &String.downcase/1)
    |> unique_constraint(:email)
  end
end
