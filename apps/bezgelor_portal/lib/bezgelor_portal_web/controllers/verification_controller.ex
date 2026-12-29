defmodule BezgelorPortalWeb.VerificationController do
  @moduledoc """
  Controller for email verification.

  Handles the verification link clicked from the email.
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorDb.Accounts
  alias BezgelorPortal.Notifier

  @doc """
  Verify an email verification token.

  GET /verify/:token
  """
  def verify(conn, %{"token" => token}) do
    case Notifier.verify_email_token(token) do
      {:ok, account_id} ->
        case Accounts.get_by_id(account_id) do
          nil ->
            conn
            |> put_flash(:error, "Account not found.")
            |> redirect(to: ~p"/login")

          account ->
            if Accounts.email_confirmed?(account) do
              conn
              |> put_flash(:info, "Your email address is already verified. You can sign in.")
              |> redirect(to: ~p"/login")
            else
              case Accounts.verify_email(account) do
                {:ok, _account} ->
                  conn
                  |> put_flash(:info, "Your email address is verified. You can now sign in, on this website and in the game.")
                  |> redirect(to: ~p"/login")

                {:error, _changeset} ->
                  conn
                  |> put_flash(:error, "Failed to verify email. Please try again.")
                  |> redirect(to: ~p"/login")
              end
            end
        end

      {:error, :token_expired} ->
        conn
        |> put_flash(:error, "This verification link has expired. Use Send the verification email again on this page to get a new one.")
        |> redirect(to: ~p"/login")

      {:error, :invalid_token} ->
        conn
        |> put_flash(:error, "Invalid verification link.")
        |> redirect(to: ~p"/login")
    end
  end
end
