defmodule BezgelorPortalWeb.OidcCodeRaceTest do
  @moduledoc """
  The same authorisation code sent several times at once (docs/design/openid-provider.md): one request
  gets the token. On real database connections, since a sandbox gives every process the same one and
  its queries wait for each other.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.{Accounts, Oidc, Repo}
  alias BezgelorDb.Schema.{Account, OidcSubject}

  @redirect_uri "https://site.example.invalid/auth/callback"
  @rounds 30
  @at_once 6

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    key = :public_key.generate_key({:rsa, 2048, 65_537})
    pem = :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, key)])

    Application.put_env(:bezgelor_portal, :oidc_provider,
      issuer: "https://portal.example.invalid",
      client_id: "site",
      client_name: "The Site",
      redirect_uri: @redirect_uri,
      client_secret_sha256: Base.encode16(:crypto.hash(:sha256, "secret")),
      signing_key: pem
    )

    {:ok, account} =
      Accounts.create_account(
        "race#{System.unique_integer([:positive])}#{System.system_time()}@example.invalid",
        "hunter22hunter"
      )

    on_exit(fn ->
      Application.delete_env(:bezgelor_portal, :oidc_provider)
      Repo.delete_all(from(s in OidcSubject, where: s.account_id == ^account.id))
      Repo.delete_all(from(a in Account, where: a.id == ^account.id))
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    {:ok, account: account}
  end

  test "one of the requests gets the token, every time", %{account: account} do
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    challenge = Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)

    for round <- 1..@rounds do
      code =
        Oidc.issue_code(account.id, %{
          session_epoch: nil,
          client_id: "site",
          redirect_uri: @redirect_uri,
          scope: "openid",
          nonce: "n",
          code_challenge: challenge
        })

      body =
        URI.encode_query(%{
          "grant_type" => "authorization_code",
          "code" => code,
          "redirect_uri" => @redirect_uri,
          "code_verifier" => verifier
        })

      tasks =
        for _ <- 1..@at_once do
          Task.async(fn ->
            receive do: (:go -> :ok)

            build_conn()
            |> put_req_header("content-type", "application/x-www-form-urlencoded")
            |> put_req_header("authorization", "Basic " <> Base.encode64("site:secret"))
            |> post("/oauth/token", body)
            |> Map.fetch!(:status)
          end)
        end

      Enum.each(tasks, &send(&1.pid, :go))
      statuses = tasks |> Task.await_many(30_000) |> Enum.sort()
      assert statuses == [200 | List.duplicate(400, @at_once - 1)], "round #{round}"
    end
  end
end
