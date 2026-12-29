defmodule Bezgelor.Events.MaintenanceTest do
  @moduledoc "The hourly housekeeping also deletes the website's sign-in codes that nobody used."
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias Bezgelor.Events.Maintenance
  alias BezgelorDb.{Oidc, Repo}
  alias BezgelorDb.Schema.OidcCode

  test "an expired sign-in code goes, a live one stays" do
    account = create_account()

    binding = %{
      session_epoch: nil,
      client_id: "site",
      redirect_uri: "https://site.example.invalid/cb",
      scope: "openid",
      nonce: "n",
      code_challenge: "c"
    }

    live = Oidc.issue_code(account.id, binding)

    Repo.insert!(
      struct!(
        OidcCode,
        Map.merge(binding, %{
          account_id: account.id,
          code_hash: :crypto.strong_rand_bytes(32),
          expires_at: DateTime.add(DateTime.utc_now(), -1)
        })
      )
    )

    assert %{sign_in_codes_deleted: 1} = Maintenance.run()
    assert {:ok, _} = Oidc.take_code(live)
  end
end
