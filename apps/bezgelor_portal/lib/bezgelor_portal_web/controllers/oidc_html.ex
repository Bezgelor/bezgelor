defmodule BezgelorPortalWeb.OidcHTML do
  @moduledoc """
  The pages of OidcController: the question before the first sign-in to the other site, the one for an
  address that nobody has confirmed, and the one shown when a visitor cannot be sent back to it.
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.Layouts

  def consent(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h2 class="card-title text-2xl justify-center mb-6">Continue to {@site}</h2>
      <p>You are signing in to {@site} ({@host}) with your Bezgelor account.</p>

      <h3 class="font-semibold mt-6 mb-2">{@site} receives:</h3>
      <ul id="consent-receives" class="list-disc list-inside space-y-1">
        <li>A random ID that stands for your account, always the same one</li>
        <li :if={@email} class="break-all">Your email address: <strong>{@email}</strong></li>
        <li :if={@email}>That this address is verified</li>
      </ul>

      <h3 class="font-semibold mt-6 mb-2">{@site} does not receive:</h3>
      <ul class="list-disc list-inside space-y-1">
        <li>Your password or 2-Step Verification codes</li>
        <li>Your characters or other game data</li>
        <li>Your linked Discord account</li>
      </ul>

      <p class="text-sm text-base-content/70 mt-6">
        You are asked this once. After that, signing in to {@site} takes you straight there.
      </p>

      <.form for={%{}} id="consent-form" action={~p"/oauth/consent"} method="post" class="mt-6 space-y-3">
        <input type="hidden" name="question" value={@question} />
        <.button type="submit" name="decision" value="continue" class="btn btn-primary w-full">
          Continue to {@site}
        </.button>
        <.button type="submit" name="decision" value="cancel" class="btn btn-primary btn-soft w-full">Cancel</.button>
      </.form>
    </Layouts.auth>
    """
  end

  def confirm_email(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h2 class="card-title text-2xl justify-center mb-6">Confirm your email address</h2>
      <p :if={@sent?} id="confirm-sent">We sent the email. The link in it works for 24 hours.</p>
      <p :if={!@sent?} id="confirm-ask" class="break-words">
        {@site} receives your email address, and we have never checked that this one is yours. We'll send an email to {@email}. Click the link in it, then sign in to {@site} again. You do this once.
      </p>
      <.form :if={!@sent?} for={%{}} id="confirm-form" action={~p"/oauth/confirm-email"} method="post" class="mt-6">
        <.button type="submit" class="btn btn-primary w-full">Send the email</.button>
      </.form>
    </Layouts.auth>
    """
  end

  def error(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h2 class="card-title text-2xl justify-center mb-6">Sign-in not possible</h2>
      <p id="oidc-error">{message(@reason)}</p>
      <p class="text-center text-sm text-base-content/70 mt-6">
        <.link href={~p"/"} class="link link-primary">Back to Bezgelor</.link>
      </p>
    </Layouts.auth>
    """
  end

  defp message(:rate_limited),
    do: "Too many sign-in requests. Try again in 15 minutes."

  defp message(:email_not_verified),
    do:
      "Verify your email address first: open the email we sent when you created the account and click the link in it."

  defp message(:mail_failed), do: "We could not send the email. Try again later."

  defp message(:not_a_person), do: "A bot's account cannot sign in to other sites."

  defp message(_client_id_or_redirect_uri),
    do:
      "The link that brought you here is not from a site that Bezgelor knows, or it is not complete. " <>
        "Nothing was shared. Go back to the site and start again."
end
