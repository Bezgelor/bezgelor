defmodule BezgelorPortal.NotifierLogoTest do
  @moduledoc """
  The header of every account email is the site logo as an absolute image URL (a mail client cannot
  resolve a path), with the site name as alt text for clients that block images. The image is a
  small trimmed copy of the logotype and is served from /images.
  """

  use BezgelorPortalWeb.ConnCase, async: false

  import Swoosh.TestAssertions

  alias BezgelorDb.Accounts
  alias BezgelorPortal.Notifier

  @logo_path "/images/bezgelor_logotype_email.png"

  setup do
    previous = Application.get_env(:bezgelor_portal, BezgelorPortal.Mailer)
    Application.put_env(:bezgelor_portal, BezgelorPortal.Mailer, adapter: Swoosh.Adapters.Test)
    on_exit(fn -> Application.put_env(:bezgelor_portal, BezgelorPortal.Mailer, previous) end)

    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {:ok, account} =
      Accounts.register_account("logo-#{System.unique_integer([:positive])}@example.invalid", "A1bbbbbbbbbbbb")

    %{account: account}
  end

  defp header_image(html) do
    [src] = Regex.run(~r/<div class="header">\s*<img src="([^"]+)" alt="Bezgelor"/, html, capture: :all_but_first)
    src
  end

  test "the logo file is shipped with the site and is small enough for an email" do
    path = Path.join(Application.app_dir(:bezgelor_portal, "priv/static"), @logo_path)
    assert File.exists?(path)
    assert File.stat!(path).size < 60_000
  end

  test "the verification email's header is the absolute logo URL", %{account: account} do
    Notifier.deliver_verification_email(account)
    assert_email_sent(fn email -> assert header_image(email.html_body) =~ ~r{^https?://[^/]+#{@logo_path}$} end)
  end

  test "the password reset email's header is the absolute logo URL", %{account: account} do
    Notifier.deliver_password_reset_email(account)
    assert_email_sent(fn email -> assert header_image(email.html_body) =~ ~r{^https?://[^/]+#{@logo_path}$} end)
  end

  test "the suspension email's header is the absolute logo URL", %{account: account} do
    {:ok, suspension} = Accounts.create_suspension(account, "test", nil)
    Notifier.deliver_account_suspended(account, suspension)
    assert_email_sent(fn email -> assert header_image(email.html_body) =~ ~r{^https?://[^/]+#{@logo_path}$} end)
  end

  test "the email change email's header is the absolute logo URL", %{account: account} do
    Notifier.deliver_email_change_verification(account, "new-#{System.unique_integer([:positive])}@example.invalid")
    assert_email_sent(fn email -> assert header_image(email.html_body) =~ ~r{^https?://[^/]+#{@logo_path}$} end)
  end
end
