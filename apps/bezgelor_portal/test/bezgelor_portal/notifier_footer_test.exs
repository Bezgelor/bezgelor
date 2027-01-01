defmodule BezgelorPortal.NotifierFooterTest do
  @moduledoc """
  Every account email signs off with the project's name alone: "© Bezgelor" in the HTML body and
  "Bezgelor" in the plain-text body. Our own product names never carry "WildStar".
  """

  use BezgelorPortalWeb.ConnCase, async: false

  import Swoosh.TestAssertions

  alias BezgelorDb.Accounts
  alias BezgelorPortal.Notifier

  setup do
    previous = Application.get_env(:bezgelor_portal, BezgelorPortal.Mailer)
    Application.put_env(:bezgelor_portal, BezgelorPortal.Mailer, adapter: Swoosh.Adapters.Test)
    on_exit(fn -> Application.put_env(:bezgelor_portal, BezgelorPortal.Mailer, previous) end)

    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {:ok, account} =
      Accounts.register_account(
        "footer-#{System.unique_integer([:positive])}@example.invalid",
        "A1bbbbbbbbbbbb"
      )

    %{account: account}
  end

  defp assert_footer(email) do
    assert [_, footer] = Regex.run(~r/<div class="footer">(.*?)<\/div>/s, email.html_body)
    assert footer =~ "<p>&copy; Bezgelor</p>"
    assert String.ends_with?(String.trim_trailing(email.text_body), "--\nBezgelor")

    for body <- [email.html_body, email.text_body] do
      refute body =~ "WildStar Server Emulator"
      refute body =~ "Bezgelor WildStar"
    end
  end

  test "the verification email signs off as Bezgelor", %{account: account} do
    Notifier.deliver_verification_email(account)
    assert_email_sent(&assert_footer/1)
  end

  test "the password reset email signs off as Bezgelor", %{account: account} do
    Notifier.deliver_password_reset_email(account)
    assert_email_sent(&assert_footer/1)
  end

  test "the suspension email signs off as Bezgelor", %{account: account} do
    {:ok, suspension} = Accounts.create_suspension(account, "test", 3)
    Notifier.deliver_account_suspended(account, suspension)
    assert_email_sent(&assert_footer/1)
  end

  test "the email change email signs off as Bezgelor", %{account: account} do
    Notifier.deliver_email_change_verification(
      account,
      "new-#{System.unique_integer([:positive])}@example.invalid"
    )

    assert_email_sent(&assert_footer/1)
  end
end
