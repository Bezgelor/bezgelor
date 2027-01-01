defmodule BezgelorDb.Oidc do
  @moduledoc """
  What the website stores as an OpenID Connect provider (docs/design/openid-provider.md): the
  account's subject, its player's yes to each site, and the authorisation codes that have not been
  used yet.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{OidcCode, OidcConsent, OidcSubject}

  # How long a code can be exchanged, in seconds.
  @code_seconds 60

  @doc "How long an authorisation code can be exchanged, in seconds."
  @spec code_seconds() :: pos_integer()
  def code_seconds, do: @code_seconds

  @doc """
  The account's subject: 24 random bytes in URL-safe Base64, made the first time it is asked
  for and the same ever after, on every site.
  """
  @spec subject(integer()) :: String.t()
  def subject(account_id) when is_integer(account_id) do
    query = from(s in OidcSubject, where: s.account_id == ^account_id, select: s.subject)

    case Repo.one(query) do
      nil ->
        # Two first sign-ins at once: one row wins, and both read it.
        Repo.insert!(%OidcSubject{account_id: account_id, subject: random(24)},
          on_conflict: :nothing,
          conflict_target: :account_id
        )

        Repo.one!(query)

      subject ->
        subject
    end
  end

  @doc """
  Record that the account's player agreed to give the site `client_id` the data of `scope`. What they
  agreed to for another site stays.
  """
  @spec consent(integer(), String.t(), String.t()) :: :ok
  def consent(account_id, client_id, scope) when is_integer(account_id) do
    _ = subject(account_id)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert!(
      %OidcConsent{
        account_id: account_id,
        client_id: client_id,
        scope: scope,
        consented_at: now
      },
      on_conflict: {:replace, [:scope, :consented_at]},
      conflict_target: [:account_id, :client_id]
    )

    # A release from before `oidc_consents` knows only these columns, with room for one site: the
    # first one keeps them.
    Repo.update_all(
      from(s in OidcSubject,
        where:
          s.account_id == ^account_id and
            (is_nil(s.consent_client_id) or s.consent_client_id == ^client_id)
      ),
      set: [consented_at: now, consent_client_id: client_id, consent_scope: scope]
    )

    :ok
  end

  @doc "Whether the account's player agreed to give this site at least the data of `scope`."
  @spec consented?(integer(), String.t(), String.t()) :: boolean()
  def consented?(account_id, client_id, scope) when is_integer(account_id) do
    # Also where a release from before `oidc_consents` wrote it, which may still be running.
    older =
      from(s in OidcSubject,
        where:
          s.account_id == ^account_id and s.consent_client_id == ^client_id and
            not is_nil(s.consent_scope),
        select: s.consent_scope
      )

    from(c in OidcConsent,
      where: c.account_id == ^account_id and c.client_id == ^client_id,
      select: c.scope,
      union_all: ^older
    )
    |> Repo.all()
    |> Enum.any?(fn agreed -> String.split(scope) -- String.split(agreed) == [] end)
  end

  @doc """
  Issue a code for `account_id`, bound to `binding`. Returns the code, which is stored only as
  its hash. Codes that expired unused are deleted on the way (and every hour, by
  `Bezgelor.Events.Maintenance`).
  """
  @spec issue_code(integer(), %{
          session_epoch: integer() | nil,
          client_id: String.t(),
          redirect_uri: String.t(),
          scope: String.t(),
          nonce: String.t(),
          code_challenge: String.t()
        }) :: String.t()
  def issue_code(account_id, binding) when is_integer(account_id) do
    now = DateTime.utc_now()
    _ = delete_expired_codes(now)

    code = random(32)

    OidcCode
    |> struct!(binding)
    |> Map.merge(%{
      account_id: account_id,
      code_hash: hash(code),
      expires_at: DateTime.add(now, @code_seconds, :second)
    })
    |> Repo.insert!()

    code
  end

  @doc "Delete the codes that expired unused. Returns how many there were."
  @spec delete_expired_codes(DateTime.t()) :: non_neg_integer()
  def delete_expired_codes(now \\ DateTime.utc_now()) do
    {count, _} = Repo.delete_all(from(c in OidcCode, where: c.expires_at <= ^now))
    count
  end

  @doc """
  Use a code up: its row is deleted and returned by one statement, so of two requests with the
  same code at most one gets it. `:error` for a code that is unknown, used or expired. The caller
  compares the bindings; a code whose bindings do not match is used up too.
  """
  @spec take_code(String.t()) :: {:ok, OidcCode.t()} | :error
  def take_code(code) when is_binary(code) do
    now = DateTime.utc_now()
    query = from(c in OidcCode, where: c.code_hash == ^hash(code), select: c)

    case Repo.delete_all(query) do
      {1, [row]} -> if DateTime.after?(row.expires_at, now), do: {:ok, row}, else: :error
      {0, _} -> :error
    end
  end

  defp hash(code), do: :crypto.hash(:sha256, code)

  defp random(bytes), do: Base.url_encode64(:crypto.strong_rand_bytes(bytes), padding: false)
end
