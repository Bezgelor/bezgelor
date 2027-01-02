defmodule BezgelorDb.OidcTest do
  @moduledoc "The sign-in provider's subjects and codes (docs/design/openid-provider.md)."
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorDb.{Oidc, Repo}
  alias BezgelorDb.Schema.{OidcCode, OidcConsent, OidcSubject}

  @migration Path.expand(
               "../../priv/repo/migrations/20261231140000_create_oidc_consents.exs",
               __DIR__
             )

  defp code_binding,
    do: %{
      session_epoch: nil,
      client_id: "site",
      redirect_uri: "https://site.example.invalid/cb",
      scope: "openid",
      nonce: "n",
      code_challenge: "c"
    }

  test "a subject is random, the same every time and different per account" do
    {one, two} = {create_account(), create_account()}
    subject = Oidc.subject(one.id)

    assert byte_size(subject) == 32
    assert Oidc.subject(one.id) == subject
    assert Oidc.subject(two.id) != subject
  end

  test "a subject outlives its account, and nobody else can have it" do
    account = create_account()
    subject = Oidc.subject(account.id)
    Repo.delete!(account)

    assert %OidcSubject{account_id: nil} = Repo.get_by!(OidcSubject, subject: subject)
    other = create_account()

    assert_raise Ecto.ConstraintError, fn ->
      Repo.insert!(%OidcSubject{account_id: other.id, subject: subject})
    end
  end

  test "a yes is for one site and its scopes, and leaves the subject alone" do
    account = create_account()
    subject = Oidc.subject(account.id)
    refute Oidc.consented?(account.id, "site", "openid")

    :ok = Oidc.consent(account.id, "site", "openid")
    assert Oidc.consented?(account.id, "site", "openid")
    refute Oidc.consented?(account.id, "site", "openid email")
    refute Oidc.consented?(account.id, "other", "openid")
    assert Oidc.subject(account.id) == subject

    :ok = Oidc.consent(account.id, "site", "openid email")
    assert Oidc.consented?(account.id, "site", "openid")
  end

  test "a yes to one site leaves another's alone, and goes with the account" do
    account = create_account()
    :ok = Oidc.consent(account.id, "site", "openid email")
    :ok = Oidc.consent(account.id, "other", "openid")

    assert Oidc.consented?(account.id, "site", "openid email")
    assert Oidc.consented?(account.id, "other", "openid")
    refute Oidc.consented?(account.id, "other", "openid email")
    refute Oidc.consented?(create_account().id, "site", "openid")

    Repo.delete!(account)
    assert Repo.all(OidcConsent) == []
  end

  test "the migration copies the answers given before, once, and leaves the subjects alone" do
    {agreed, never, gone} = {create_account(), create_account(), create_account()}
    for account <- [agreed, never, gone], do: Oidc.subject(account.id)
    for account <- [agreed, gone], do: older_yes(account, "site", "openid email")
    Repo.delete!(gone)
    subjects = Repo.all(OidcSubject)

    Repo.query!(copy_sql())
    Repo.query!(copy_sql())

    assert [%{client_id: "site", scope: "openid email"} = row] = Repo.all(OidcConsent)
    assert row.account_id == agreed.id
    assert row.consented_at == ~U[2026-12-20 10:00:00Z]
    assert Repo.all(OidcSubject) == subjects
  end

  test "a yes that an older release writes after the copy counts" do
    account = create_account()
    Oidc.subject(account.id)
    older_yes(account, "site", "openid")
    :ok = Oidc.consent(account.id, "other", "openid email")

    assert Oidc.consented?(account.id, "site", "openid")
    refute Oidc.consented?(account.id, "site", "openid email")
  end

  # As the release before `oidc_consents` records it.
  defp older_yes(account, client_id, scope) do
    OidcSubject
    |> Repo.get_by!(account_id: account.id)
    |> Ecto.Changeset.change(
      consented_at: ~U[2026-12-20 10:00:00Z],
      consent_client_id: client_id,
      consent_scope: scope
    )
    |> Repo.update!()
  end

  defp copy_sql do
    mod = BezgelorDb.Repo.Migrations.CreateOidcConsents
    unless Code.ensure_loaded?(mod), do: Code.require_file(@migration)
    mod.copy_sql()
  end

  test "a code is taken once" do
    code = Oidc.issue_code(create_account().id, code_binding())
    assert {:ok, %OidcCode{client_id: "site"}} = Oidc.take_code(code)
    assert Oidc.take_code(code) == :error
    assert Oidc.take_code("unknown") == :error
  end

  test "an expired code is refused, and the next one issued clears it away" do
    account = create_account()
    code = Oidc.issue_code(account.id, code_binding())
    expire(code)
    assert Oidc.take_code(code) == :error

    expire(Oidc.issue_code(account.id, code_binding()))
    Oidc.issue_code(account.id, code_binding())
    assert Repo.aggregate(OidcCode, :count) == 1
  end

  test "expired codes are deleted by their age, a live one stays" do
    account = create_account()
    expire(Oidc.issue_code(account.id, code_binding()))
    live = Oidc.issue_code(account.id, code_binding())
    assert Oidc.delete_expired_codes() == 0

    assert Oidc.delete_expired_codes(DateTime.add(DateTime.utc_now(), 61)) == 1
    assert Oidc.take_code(live) == :error
  end

  defp expire(code) do
    OidcCode
    |> Repo.get_by!(code_hash: :crypto.hash(:sha256, code))
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(), -1))
    |> Repo.update!()
  end
end
