defmodule BezgelorPortalWeb.RegisterLive do
  @moduledoc """
  LiveView for new user registration.

  Handles account creation with email verification: the new account cannot
  sign in, on the website or in the game, until the link in the verification
  email is clicked.
  """
  use BezgelorPortalWeb, :unlogged_live_view

  alias BezgelorDb.Accounts
  alias BezgelorPortal.{Notifier, RateLimiter}
  alias BezgelorPortalWeb.Community

  @min_password_length 8
  @max_password_length BezgelorDb.Accounts.max_password_length()

  defp max_password_length, do: @max_password_length

  require Logger

  def mount(_params, session, socket) do
    Logger.debug("RegisterLive mount called, connected=#{connected?(socket)}")

    # Redirect if already logged in (session is a map in LiveView, not a Plug.Conn)
    if BezgelorPortal.Auth.session_account_exists?(session) do
      {:ok, push_navigate(socket, to: ~p"/dashboard")}
    else
      # Use a simple map for the initial form to avoid changeset issues
      # Include terms_accepted to preserve checkbox state during validation
      form = to_form(%{"email" => "", "password" => "", "password_confirmation" => "", "terms_accepted" => "false"}, as: :registration)

      # Store client IP during mount for rate limiting (can only access connect_info in mount)
      client_ip =
        if connected?(socket) do
          BezgelorPortalWeb.ClientIp.rate_limit_key(
            get_connect_info(socket, :peer_data),
            get_connect_info(socket, :x_headers)
          )
        else
          "unknown"
        end

      {:ok,
       assign(socket,
         page_title: "Create account",
         form: form,
         password_strength: nil,
         check_errors: false,
         client_ip: client_ip
       )}
    end
  end

  def render(assigns) do
    ~H"""
    <h2 class="card-title text-2xl justify-center mb-6">Create Account</h2>

    <p id="verify-notice" class="text-sm text-base-content/70 mb-4">
      After you create the account we send a message to your email address. Click the link in it to verify
      the address before you sign in, on this website or in the game.
    </p>

    <p :if={Phoenix.Flash.get(@flash, :error) == limit_message(:address) && Community.discord?()} class="mb-4">
      You can also <a href={Community.discord_url()} target="_blank" rel="noopener" class="link link-primary">ask us on Discord</a>.
    </p>

    <.form method="post" for={@form} phx-change="validate" phx-submit="register" class="space-y-4">
      <.input
        field={@form[:email]}
        type="email"
        label="Email"
        placeholder="you@example.com"
        required
        autocomplete="email"
        phx-debounce="300"
      />

      <div>
        <.input
          field={@form[:password]}
          type="password"
          label="Password"
          placeholder={"8 to #{max_password_length()} characters"}
          required
          autocomplete="new-password"
          phx-debounce="300"
        />
        <.password_strength_indicator strength={@password_strength} />
      </div>

      <.input
        field={@form[:password_confirmation]}
        type="password"
        label="Confirm Password"
        placeholder="Confirm your password"
        required
        autocomplete="new-password"
      />

      <div class="form-control">
        <label class="label cursor-pointer justify-start gap-3 items-start whitespace-normal">
          <input
            type="checkbox"
            name="registration[terms_accepted]"
            value="true"
            checked={@form[:terms_accepted].value == "true"}
            class="checkbox checkbox-primary mt-0.5 flex-shrink-0"
            required
          />
          <span class="label-text min-w-0 flex-1">
            I agree to the <a href="/terms" class="link link-primary">Terms of Service</a>.
            The <a href="/privacy" class="link link-primary">Privacy Policy</a> says how my data is handled.
          </span>
        </label>
      </div>

      <div class="form-control mt-6">
        <.button type="submit" variant="primary" class="w-full">
          Create Account
        </.button>
      </div>
    </.form>

    <div class="divider">OR</div>

    <p class="text-center text-sm text-base-content/70">
      Already have an account?
      <.link href="/login" class="link link-primary">Sign in</.link>
    </p>
    """
  end

  attr :strength, :atom, default: nil

  defp password_strength_indicator(assigns) do
    ~H"""
    <div :if={@strength} class="mt-2">
      <div class="flex gap-1">
        <div class={[
          "h-1 flex-1 rounded",
          strength_color(@strength, 1)
        ]} />
        <div class={[
          "h-1 flex-1 rounded",
          strength_color(@strength, 2)
        ]} />
        <div class={[
          "h-1 flex-1 rounded",
          strength_color(@strength, 3)
        ]} />
        <div class={[
          "h-1 flex-1 rounded",
          strength_color(@strength, 4)
        ]} />
      </div>
      <p class={["text-xs mt-1", strength_text_color(@strength)]}>
        {strength_label(@strength)}
      </p>
    </div>
    """
  end

  defp strength_color(strength, level) do
    required = case strength do
      :weak -> 1
      :fair -> 2
      :good -> 3
      :strong -> 4
      _ -> 0
    end

    if level <= required do
      case strength do
        :weak -> "bg-error"
        :fair -> "bg-warning"
        :good -> "bg-info"
        :strong -> "bg-success"
        _ -> "bg-base-300"
      end
    else
      "bg-base-300"
    end
  end

  defp strength_text_color(strength) do
    case strength do
      :weak -> "text-error"
      :fair -> "text-warning"
      :good -> "text-info"
      :strong -> "text-success"
      _ -> "text-base-content/50"
    end
  end

  defp strength_label(strength) do
    case strength do
      :weak -> "Weak - add more characters or variety"
      :fair -> "Fair - consider adding symbols or numbers"
      :good -> "Good password"
      :strong -> "Strong password"
      _ -> ""
    end
  end

  # Nothing the form sends is ever logged: it holds the password.
  def handle_event("validate", %{"registration" => params}, socket) when is_map(params) do
    # Ensure terms_accepted has a value (browsers don't send unchecked checkboxes)
    params = Map.put_new(params, "terms_accepted", "false")

    # Only use changeset validation if check_errors is true (after submit attempt)
    # Otherwise just update the form values
    form = if socket.assigns.check_errors do
      changeset =
        params
        |> registration_changeset()
        |> Map.put(:action, :validate)
      to_form(changeset, as: :registration)
    else
      to_form(params, as: :registration)
    end

    password_strength = calculate_password_strength(params["password"] || "")

    {:noreply, assign(socket, form: form, password_strength: password_strength)}
  end

  # Catch-all for validate to prevent crashes
  def handle_event("validate", _params, socket) do
    Logger.warning("RegisterLive: validate event without the form, ignored")
    {:noreply, socket}
  end

  def handle_event("register", %{"registration" => params}, socket) when is_map(params) do
    # Ensure terms_accepted has a value (browsers don't send unchecked checkboxes)
    params = Map.put_new(params, "terms_accepted", "false")

    changeset = registration_changeset(params)

    cond do
      not changeset.valid? ->
        {:noreply,
         assign(socket,
           form: to_form(%{changeset | action: :validate}, as: :registration),
           check_errors: true
         )}

      # Check both limits before looking up the email, so an existing account counts
      # exactly like a new one. A network over its limit uses none of the site's quota.
      RateLimiter.check_registration(socket.assigns.client_ip) != :ok ->
        refused(socket, params, :address)

      RateLimiter.check_registration_global() != :ok ->
        refused(socket, params, :site)

      true ->
        create_account(params, socket)
    end
  end

  # An unmatched event would crash the page, and a crash report carries the event as it arrived.
  def handle_event("register", _params, socket) do
    Logger.warning("RegisterLive: register event without the form, ignored")
    {:noreply, socket}
  end

  defp refused(socket, params, limit) do
    Logger.info("Sign-up refused by #{limit} limit")
    form = to_form(Map.take(params, ["email", "terms_accepted"]), as: :registration)

    {:noreply,
     socket
     |> assign(form: form, password_strength: nil)
     |> put_flash(:error, limit_message(limit))}
  end

  defp limit_message(:address),
    do: "There have been a lot of sign-ups from your network. Please try again in an hour."

  defp limit_message(:site),
    do: "Sign-up is very busy right now. Please try again in an hour."

  defp create_account(params, socket) do
    email = params["email"]
    password = params["password"]

    case Accounts.register_account(email, password) do
      {:ok, account} ->
        # Send verification email
        Notifier.deliver_verification_email(account)
        account_created(socket)

      # A disposable test world takes its accounts from live (Change Realm), never a sign-up.
      {:error, :registration_closed} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Sign-up is closed on this test world. Enter it from the live server's Change Realm."
         )}

      {:error, %Ecto.Changeset{} = changeset} ->
        # The address has an account already: the same reply as a new account, so the page
        # does not tell which addresses are registered, and a mail to the address's owner.
        if taken_email?(changeset) do
          notify_owner(email)
          account_created(socket)
        else
          {:noreply,
           socket
           |> assign(form: to_form(changeset, as: :registration), check_errors: true)}
        end
    end
  end

  defp account_created(socket) do
    {:noreply,
     socket
     |> put_flash(
       :info,
       "Account created. We sent a message to your email address. " <>
         "Click the link in it to verify your address, then sign in."
     )
     |> push_navigate(to: ~p"/login")}
  end

  defp taken_email?(changeset) do
    Enum.any?(changeset.errors, fn {field, {_msg, opts}} -> field == :email and opts[:constraint] == :unique end)
  end

  # The owner of an address someone signed up with again: an account still waiting for
  # verification gets the verification mail again (the owner may have lost it), any other open
  # account a notice that it exists. At most a few mails per address an hour (the verification
  # resend limit), so the form cannot be used to flood an inbox; none for a closed account.
  defp notify_owner(email) do
    with :ok <- RateLimiter.check_verification_resend(email),
         %{deleted_at: nil} = account <- Accounts.get_by_email(email) do
      result =
        if account.email_verified_at,
          do: Notifier.deliver_existing_account_notice(account),
          else: Notifier.deliver_verification_email(account)

      with {:error, reason} <- result,
           do: Logger.warning("sign-up notice to an existing account failed: #{inspect(reason)}", account_id: account.id)
    end

    :ok
  end

  defp registration_changeset(params) do
    types = %{
      email: :string,
      password: :string,
      password_confirmation: :string,
      terms_accepted: :string
    }

    {%{}, types}
    |> Ecto.Changeset.cast(params, Map.keys(types))
    |> Ecto.Changeset.validate_required([:email, :password, :password_confirmation])
    |> Ecto.Changeset.validate_format(:email, ~r/^[^\s]+@[^\s]+\.[^\s]+$/,
      message: "must be a valid email address"
    )
    |> Ecto.Changeset.validate_length(:password,
      min: @min_password_length,
      message: "must be at least #{@min_password_length} characters"
    )
    |> Ecto.Changeset.validate_change(:password, fn :password, password ->
      if BezgelorDb.Accounts.client_password(password) == password,
        do: [],
        else: [password: "must be at most #{@max_password_length} characters (the game client takes no more)"]
    end)
    |> validate_password_confirmation()
    |> validate_terms_accepted()
  end

  defp validate_terms_accepted(changeset) do
    terms = Ecto.Changeset.get_field(changeset, :terms_accepted)

    if terms == "true" do
      changeset
    else
      Ecto.Changeset.add_error(changeset, :terms_accepted, "must be accepted")
    end
  end

  defp validate_password_confirmation(changeset) do
    password = Ecto.Changeset.get_field(changeset, :password)
    confirmation = Ecto.Changeset.get_field(changeset, :password_confirmation)

    if password && confirmation && password != confirmation do
      Ecto.Changeset.add_error(changeset, :password_confirmation, "does not match password")
    else
      changeset
    end
  end

  defp calculate_password_strength(password) when byte_size(password) == 0, do: nil

  defp calculate_password_strength(password) do
    score = 0

    # Length scoring
    score = score + min(div(String.length(password), 4), 3)

    # Character variety
    score = if Regex.match?(~r/[a-z]/, password), do: score + 1, else: score
    score = if Regex.match?(~r/[A-Z]/, password), do: score + 1, else: score
    score = if Regex.match?(~r/[0-9]/, password), do: score + 1, else: score
    score = if Regex.match?(~r/[^a-zA-Z0-9]/, password), do: score + 2, else: score

    cond do
      score < 3 -> :weak
      score < 5 -> :fair
      score < 7 -> :good
      true -> :strong
    end
  end

end
