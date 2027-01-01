defmodule BezgelorPortalWeb.Admin.UserBanModalTest do
  @moduledoc """
  The admin pop-ups open (and close) from the page. The dialog is opened by the
  server render, not by a client JS call: `JS.exec("showModal()")` runs the
  commands stored in an attribute of that name and never opens a dialog.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["users.view", "users.ban"]

  alias BezgelorDb.Accounts
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  defp account do
    {:ok, account} =
      Accounts.create_account("modal#{System.unique_integer([:positive])}@test.local", "password")

    account
  end

  test "clicking Ban/Suspend renders the ban dialog open", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    refute has_element?(view, "#ban-modal")

    view |> element("button", "Ban/Suspend") |> render_click()

    assert has_element?(view, "dialog#ban-modal[open]")
    assert has_element?(view, "dialog#ban-modal.modal-open")
  end

  test "Cancel, the close button and the backdrop close it", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    for selector <- [
          "#ban-modal button",
          "#ban-modal button[aria-label=close]",
          "#ban-modal .modal-backdrop button"
        ] do
      view |> element("button", "Ban/Suspend") |> render_click()
      assert has_element?(view, "dialog#ban-modal[open]")

      view |> element(selector, close_text(selector)) |> render_click()
      refute has_element?(view, "#ban-modal")
    end
  end

  test "submitting the ban form creates the suspension and closes it", %{conn: conn} do
    account = account()
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    view |> element("button", "Ban/Suspend") |> render_click()
    assert has_element?(view, "dialog#ban-modal[open]")

    view
    |> form("#ban-modal form[phx-submit=ban_account]", %{
      "reason" => "Cheating",
      "duration" => "7"
    })
    |> render_submit()

    assert Accounts.get_active_suspension(account)
    refute has_element?(view, "#ban-modal")
  end

  describe "the player is told by email" do
    setup do
      Mailbox.delete_all()
      :ok
    end

    defp ban(conn, account, params) do
      {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")
      render_click(view, "show_ban_modal", %{})
      render_submit(view, "ban_account", params)
      assert [mail] = Enum.filter(Mailbox.all(), &(&1.to == [{"", account.email}]))
      mail
    end

    test "a suspension says until when and where to write, and not what staff wrote", %{conn: conn} do
      account = account()
      mail = ban(conn, account, %{"reason" => "Spam in Thayd", "duration" => "7"})

      until = Calendar.strftime(Accounts.get_active_suspension(account).end_time, "%Y-%m-%d %H:%M")
      assert mail.subject == "Your Bezgelor account is suspended"

      for body <- [mail.text_body, mail.html_body] do
        assert body =~ "suspended until #{until} UTC"
        assert body =~ BezgelorPortalWeb.Community.contact_email()
        refute body =~ "Spam in Thayd"
      end
    end

    test "a ban says it is permanent", %{conn: conn} do
      mail = ban(conn, account(), %{"reason" => "Cheating", "permanent" => "on", "duration" => "7"})
      assert mail.subject == "Your Bezgelor account is banned"
      assert mail.text_body =~ "permanently banned"
      refute mail.text_body =~ "until"
    end
  end

  defp close_text("#ban-modal button"), do: "Cancel"
  defp close_text(_), do: nil
end
