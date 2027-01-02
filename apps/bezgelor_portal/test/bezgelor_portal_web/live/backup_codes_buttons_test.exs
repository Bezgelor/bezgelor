defmodule BezgelorPortalWeb.BackupCodesButtonsTest do
  @moduledoc """
  The page that shows the backup codes once, after two-factor authentication is turned on: "Copy Codes"
  and "Download" give the player the codes that are on the page. The browser's side of both is in
  `assets/js` (`copy.js`, and the `phx:download` listener of `app.js`).
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorCrypto.Totp
  alias BezgelorDb.Accounts

  setup do
    {:ok, account} =
      Accounts.create_account("p#{System.unique_integer([:positive])}@test.local", "password")

    conn =
      Phoenix.ConnTest.build_conn()
      |> init_test_session(%{
        current_account_id: account.id,
        session_epoch: BezgelorPortal.Auth.session_epoch(account)
      })

    {:ok, view, _} = live(conn, ~p"/settings/totp/setup")

    [_, b32] = Regex.run(~r/select-all">([A-Z2-7]+)</, render_click(view, "toggle_secret", %{}))
    code = b32 |> Base.decode32!(padding: false) |> Totp.code(System.os_time(:second))
    verify = %{"password" => "password", "code" => code}
    render_submit(view, "verify_code", %{"verify" => verify})

    # The page signs this browser in again and comes back with the codes.
    conn = follow_trigger_action(form(view, "#enabled-callback"), conn)
    {:ok, view, html} = live(recycle(conn), ~p"/settings/totp/setup")

    # A code is the whole text of its element.
    shown =
      Regex.scan(~r/<code[^>]*>\s*([A-Z2-9]{5}-[A-Z2-9]{5})\s*</, html, capture: :all_but_first)

    shown = List.flatten(shown)
    assert length(shown) == Totp.backup_code_count()

    %{view: view, shown: shown}
  end

  test "Copy Codes names the codes shown, and the page says nothing before they are copied", c do
    page = c.view |> render() |> LazyHTML.from_fragment()
    button = LazyHTML.query(page, "#copy-backup-codes")
    assert LazyHTML.attribute(button, "phx-hook") == ["CopyButton"]

    # The script copies the text of what this selector finds.
    [selector] = LazyHTML.attribute(button, "data-copy-lines")

    assert page |> LazyHTML.query(selector) |> Enum.map(&String.trim(LazyHTML.text(&1))) ==
             c.shown

    # It writes the result of the copy into this element; the page itself claims nothing.
    feedback = LazyHTML.query(button, ~s([data-copy-feedback][aria-live="polite"]))
    assert Enum.map(feedback, &LazyHTML.text/1) == [""]
    refute has_element?(c.view, "#flash-info")
  end

  test "Download sends a text file with the codes shown", c do
    c.view |> element("button", "Download") |> render_click()

    assert_push_event(c.view, "download", %{
      filename: "bezgelor-backup-codes.txt",
      content_type: "text/plain",
      content: content
    })

    lines = String.split(content, "\n")
    assert Enum.filter(lines, &(&1 =~ ~r/^[A-Z2-9]{5}-[A-Z2-9]{5}$/)) == c.shown
  end
end
