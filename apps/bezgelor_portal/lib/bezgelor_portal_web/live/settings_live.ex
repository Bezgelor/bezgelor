defmodule BezgelorPortalWeb.SettingsLive do
  @moduledoc """
  LiveView for account settings management.

  Provides a tabbed interface for:
  - Profile: Email management; the Discord link (docs/design/discord-link.md), when a Discord
    application is configured: link and unlink after a fresh password (or two-factor code), and
    the Linked role opt-out
  - Security: Password change, TOTP setup; with 2FA on, new backup codes and
    the trusted IPs that skip the game login's code
  - Account: closing the account, with its address, its password and, with 2FA on, a code
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Accounts, Authorization, TwoFactor}
  alias BezgelorPortal.{Discord, Notifier, RateLimiter, TOTP}
  alias BezgelorPortalWeb.{ClientIp, DiscordLinkController}

  require Logger

  @min_password_length 8
  @max_password_length BezgelorDb.Accounts.max_password_length()

  defp max_password_length, do: @max_password_length

  def mount(_params, _session, socket) do
    account = socket.assigns.current_account
    roles = Authorization.get_account_roles(account)

    {:ok,
     assign(socket,
       page_title: "Account Settings",
       client_ip: ClientIp.from_socket(socket),
       active_tab: "profile",
       # Profile tab
       email_form: to_form(%{"new_email" => ""}, as: :email_change),
       email_error: nil,
       email_success: nil,
       # Discord link (Profile tab): nil, :link or :unlink while the password or code is asked
       discord_configured: Discord.configured?(),
       discord_action: nil,
       discord_form: discord_form(),
       discord_error: nil,
       discord_success: nil,
       discord_start_token: nil,
       # Security tab
       password_form: to_form(%{
         "current_password" => "",
         "new_password" => "",
         "new_password_confirmation" => ""
       }, as: :password_change),
       password_error: nil,
       password_success: nil,
       password_strength: nil,
       resign_token: nil,
       totp_enabled: account.totp_enabled_at != nil,
       backup_codes_left: TwoFactor.remaining_backup_codes(account),
       trusted_ips: TwoFactor.list_trusted_ips(account.id),
       backup_form: to_form(%{"code" => ""}, as: :backup_codes),
       backup_error: nil,
       new_backup_codes: nil,
       # Account tab
       roles: roles,
       delete_form: to_form(%{"confirm_email" => "", "password" => "", "code" => ""}, as: :delete_account),
       delete_error: nil,
       show_delete_modal: false
     )}
  end

  def render(assigns) do
    ~H"""
    <div class="max-w-6xl mx-auto">
      <nav class="breadcrumbs text-sm mb-4">
        <ul>
          <li><.link navigate={~p"/dashboard"}>Dashboard</.link></li>
          <li>Settings</li>
        </ul>
      </nav>

      <div class="flex items-center justify-between mb-6">
        <div>
          <h1 class="text-2xl font-bold">Account Settings</h1>
          <p class="text-base-content/70">Manage your profile and security</p>
        </div>
      </div>

      <div class="tabs tabs-boxed mb-6">
        <button
          class={["tab", @active_tab == "profile" && "tab-active"]}
          phx-click="switch_tab"
          phx-value-tab="profile"
        >
          <.icon name="hero-user" class="size-4 mr-2" />
          Profile
        </button>
        <button
          class={["tab", @active_tab == "security" && "tab-active"]}
          phx-click="switch_tab"
          phx-value-tab="security"
        >
          <.icon name="hero-shield-check" class="size-4 mr-2" />
          Security
        </button>
        <button
          class={["tab", @active_tab == "account" && "tab-active"]}
          phx-click="switch_tab"
          phx-value-tab="account"
        >
          <.icon name="hero-cog-6-tooth" class="size-4 mr-2" />
          Account
        </button>
      </div>

      <div class="card bg-base-100 shadow-xl">
        <div class="card-body">
          <%= case @active_tab do %>
            <% "profile" -> %>
              <.profile_tab
                account={@current_account}
                form={@email_form}
                error={@email_error}
                success={@email_success}
              />
              <.discord_section
                :if={@discord_configured}
                account={@current_account}
                action={@discord_action}
                form={@discord_form}
                error={@discord_error}
                success={@discord_success}
                totp_enabled={@totp_enabled}
              />
            <% "security" -> %>
              <.security_tab
                form={@password_form}
                error={@password_error}
                success={@password_success}
                password_strength={@password_strength}
                totp_enabled={@totp_enabled}
                backup_codes_left={@backup_codes_left}
                trusted_ips={@trusted_ips}
                backup_form={@backup_form}
                backup_error={@backup_error}
                new_backup_codes={@new_backup_codes}
              />
            <% "account" -> %>
              <.account_tab
                account={@current_account}
                roles={@roles}
                form={@delete_form}
                error={@delete_error}
                show_delete_modal={@show_delete_modal}
              />
          <% end %>
        </div>
      </div>

      <%!-- After a password change: this browser signs in again (the change ended its session). --%>
      <.form
        for={%{}}
        id="resign-callback"
        action={~p"/auth/callback"}
        method="post"
        phx-trigger-action={@resign_token != nil}
        class="hidden"
      >
        <input :if={@resign_token} type="hidden" name="login_token" value={@resign_token} />
      </.form>

      <%!-- After a fresh password or code: this browser goes to Discord (DiscordLinkController.start/2). --%>
      <.form
        :if={@discord_configured}
        for={%{}}
        id="discord-link-start"
        action={~p"/settings/discord/link"}
        method="post"
        phx-trigger-action={@discord_start_token != nil}
        class="hidden"
      >
        <input :if={@discord_start_token} type="hidden" name="link_token" value={@discord_start_token} />
      </.form>
    </div>
    """
  end

  # Profile Tab
  attr :account, :map, required: true
  attr :form, :map, required: true
  attr :error, :string, default: nil
  attr :success, :string, default: nil

  defp profile_tab(assigns) do
    ~H"""
    <div>
      <h2 class="card-title text-xl mb-6">Profile Settings</h2>

      <div class="space-y-6">
        <div class="form-control">
          <label class="label">
            <span class="label-text font-medium">Current Email</span>
          </label>
          <div class="flex items-center gap-3">
            <span class="text-lg">{@account.email}</span>
            <%= if @account.email_verified_at do %>
              <span class="badge badge-success gap-1">
                <.icon name="hero-check-circle" class="size-3" />
                Verified
              </span>
            <% else %>
              <span class="badge badge-warning gap-1">
                <.icon name="hero-exclamation-triangle" class="size-3" />
                Unverified
              </span>
            <% end %>
          </div>
        </div>

        <div class="divider">Change Email</div>

        <.form method="post" for={@form} phx-submit="change_email" class="space-y-4">
          <.input
            field={@form[:new_email]}
            type="email"
            label="New Email Address"
            placeholder="Enter your new email"
            required
          />

          <div :if={@error} class="alert alert-error">
            <.icon name="hero-exclamation-circle" class="size-5" />
            <span>{@error}</span>
          </div>

          <div :if={@success} class="alert alert-success">
            <.icon name="hero-check-circle" class="size-5" />
            <span>{@success}</span>
          </div>

          <div class="form-control">
            <.button type="submit" variant="primary">
              <.icon name="hero-envelope" class="size-4 mr-2" />
              Request Email Change
            </.button>
          </div>
          <p class="text-sm text-base-content/60">
            A confirmation link will be sent to your new email address. The page it opens asks for your
            current password; the address does not change until you enter it.
          </p>
        </.form>
      </div>
    </div>
    """
  end

  # Discord link (Profile tab)
  attr :account, :map, required: true
  attr :action, :atom, default: nil
  attr :form, :map, required: true
  attr :error, :string, default: nil
  attr :success, :string, default: nil
  attr :totp_enabled, :boolean, required: true

  defp discord_section(assigns) do
    ~H"""
    <div class="mt-8" id="discord-link">
      <div class="divider">Discord</div>

      <%= if @account.discord_id do %>
        <div class="flex items-center justify-between gap-4">
          <div>
            <p>
              Linked as <strong>{@account.discord_username || @account.discord_id}</strong>
              <span :if={@account.discord_linked_at} class="text-base-content/70">
                since {Calendar.strftime(@account.discord_linked_at, "%B %d, %Y")}
              </span>
            </p>
            <p class="text-sm text-base-content/60">
              Staff can confirm that a request sent from this Discord account comes from you.
            </p>
          </div>
          <button
            :if={@action == nil}
            type="button"
            id="discord-unlink-button"
            class="btn btn-sm btn-outline"
            phx-click="discord_begin"
            phx-value-action="unlink"
          >
            Unlink
          </button>
        </div>

        <form id="discord-badge-form" method="post" phx-change="discord_badge" class="mt-4">
          <label class="label cursor-pointer justify-start gap-3">
            <input type="hidden" name="show_badge" value="false" />
            <input
              type="checkbox"
              name="show_badge"
              value="true"
              class="checkbox checkbox-sm"
              checked={not @account.discord_badge_hidden}
            />
            <span class="label-text">Show the Linked role on the Bezgelor Discord server</span>
          </label>
        </form>
      <% else %>
        <div class="flex items-center justify-between gap-4">
          <p class="text-sm text-base-content/60">
            Link your Discord account so staff can confirm that a request sent on Discord comes from you.
            Bezgelor reads only your Discord user id and username.
          </p>
          <button
            :if={@action == nil}
            type="button"
            id="discord-link-button"
            class="btn btn-sm btn-primary"
            phx-click="discord_begin"
            phx-value-action="link"
          >
            Link Discord
          </button>
        </div>
      <% end %>

      <.form
        :if={@action}
        method="post"
        for={@form}
        id="discord-reauth-form"
        phx-submit="discord_reauth"
        class="space-y-4 mt-4"
      >
        <p class="text-sm">
          {if @totp_enabled, do: "Enter a code from your authenticator app", else: "Enter your password"}
          to {if @action == :link, do: "link a Discord account.", else: "unlink your Discord account."}
        </p>
        <%= if @totp_enabled do %>
          <.input
            field={@form[:code]}
            type="text"
            inputmode="numeric"
            maxlength="11"
            label="Authenticator Code"
            autocomplete="one-time-code"
            required
          />
        <% else %>
          <.input
            field={@form[:password]}
            type="password"
            label="Current Password"
            autocomplete="current-password"
            required
          />
        <% end %>
        <div class="flex gap-2">
          <button type="button" class="btn btn-ghost btn-sm" phx-click="discord_cancel">Cancel</button>
          <.button type="submit" variant="primary">
            {if @action == :link, do: "Continue to Discord", else: "Unlink Discord"}
          </.button>
        </div>
      </.form>

      <div :if={@error} class="alert alert-error mt-4">
        <.icon name="hero-exclamation-circle" class="size-5" />
        <span>{@error}</span>
      </div>
      <div :if={@success} class="alert alert-success mt-4">
        <.icon name="hero-check-circle" class="size-5" />
        <span>{@success}</span>
      </div>
    </div>
    """
  end

  # Security Tab
  attr :form, :map, required: true
  attr :error, :string, default: nil
  attr :success, :string, default: nil
  attr :password_strength, :atom, default: nil
  attr :totp_enabled, :boolean, required: true
  attr :backup_codes_left, :integer, default: 0
  attr :trusted_ips, :list, default: []
  attr :backup_form, :map, required: true
  attr :backup_error, :string, default: nil
  attr :new_backup_codes, :list, default: nil

  defp security_tab(assigns) do
    ~H"""
    <div>
      <h2 class="card-title text-xl mb-6">Security Settings</h2>

      <div class="space-y-8">
        <div>
          <h3 class="font-semibold text-lg mb-4">Change Password</h3>

          <.form method="post" for={@form} phx-change="validate_password" phx-submit="change_password" class="space-y-4">
            <.input
              field={@form[:current_password]}
              type="password"
              label="Current Password"
              placeholder="Enter your current password"
              required
              autocomplete="current-password"
            />

            <div>
              <.input
                field={@form[:new_password]}
                type="password"
                label="New Password"
                placeholder={"8 to #{max_password_length()} characters"}
                required
                autocomplete="new-password"
                phx-debounce="300"
              />
              <.password_strength_indicator strength={@password_strength} />
            </div>

            <.input
              field={@form[:new_password_confirmation]}
              type="password"
              label="Confirm New Password"
              placeholder="Confirm your new password"
              required
              autocomplete="new-password"
            />

            <div :if={@error} class="alert alert-error">
              <.icon name="hero-exclamation-circle" class="size-5" />
              <span>{@error}</span>
            </div>

            <div :if={@success} class="alert alert-success">
              <.icon name="hero-check-circle" class="size-5" />
              <span>{@success}</span>
            </div>

            <div class="form-control">
              <.button type="submit" variant="primary">
                <.icon name="hero-key" class="size-4 mr-2" />
                Update Password
              </.button>
            </div>
          </.form>
        </div>

        <div class="divider">Two-Factor Authentication</div>

        <div class="flex items-center justify-between">
          <div>
            <h3 class="font-semibold">Authenticator App</h3>
            <p class="text-sm text-base-content/60">
              Add an extra layer of security to your account.
            </p>
          </div>
          <%= if @totp_enabled do %>
            <div class="flex items-center gap-3">
              <span class="badge badge-success gap-1">
                <.icon name="hero-check-circle" class="size-3" />
                Enabled
              </span>
              <.link href={~p"/settings/totp/disable"} class="btn btn-sm btn-outline btn-error">
                Disable
              </.link>
            </div>
          <% else %>
            <.link href={~p"/settings/totp/setup"} class="btn btn-primary btn-sm">
              <.icon name="hero-device-phone-mobile" class="size-4 mr-2" />
              Set Up
            </.link>
          <% end %>
        </div>

        <div :if={@totp_enabled} class="space-y-6" id="two-factor-game">
          <div>
            <h3 class="font-semibold">Game login</h3>
            <p class="text-sm text-base-content/60">
              After your password, the game shows its 2-Step Verification keypad: click the six digits
              from your authenticator app, then Submit. Tick "Remember IP Address" to skip the code
              from this address for {TwoFactor.trusted_ip_days()} days.
            </p>
          </div>

          <div>
            <h3 class="font-semibold">Trusted IPs</h3>
            <%= if @trusted_ips == [] do %>
              <p class="text-sm text-base-content/60">No address skips the code.</p>
            <% else %>
              <table class="table table-sm mt-2" id="trusted-ips">
                <thead>
                  <tr><th>IP address</th><th>Last used</th><th>Expires</th><th></th></tr>
                </thead>
                <tbody>
                  <tr :for={t <- @trusted_ips}>
                    <td class="font-mono">{t.ip}</td>
                    <td>{format_time(t.last_used_at)}</td>
                    <td>{format_time(t.expires_at)}</td>
                    <td>
                      <button type="button" class="btn btn-xs btn-ghost" phx-click="forget_trusted_ip" phx-value-id={t.id}>
                        Forget
                      </button>
                    </td>
                  </tr>
                </tbody>
              </table>
            <% end %>
          </div>

          <div>
            <h3 class="font-semibold">Backup codes</h3>
            <p class="text-sm text-base-content/60">
              {@backup_codes_left} unused. Backup codes work on this website (login, disabling 2FA), not
              on the game's digit keypad. New codes replace the old ones.
            </p>
            <%= if @new_backup_codes do %>
              <div class="alert alert-warning my-3">
                <.icon name="hero-exclamation-triangle" class="size-5" />
                <span>Save these codes now; they won't be shown again.</span>
              </div>
              <div class="grid grid-cols-2 gap-2" id="new-backup-codes">
                <code :for={code <- @new_backup_codes} class="bg-base-200 p-2 rounded text-center font-mono select-all">
                  {code}
                </code>
              </div>
            <% else %>
              <.form method="post" for={@backup_form} phx-submit="regenerate_backup_codes" class="flex gap-2 items-start mt-2" id="regenerate-backup-codes">
                <.input
                  field={@backup_form[:code]}
                  type="text"
                  inputmode="numeric"
                  maxlength="6"
                  placeholder="Authenticator code"
                  autocomplete="one-time-code"
                />
                <.button type="submit">New backup codes</.button>
              </.form>
              <p :if={@backup_error} class="text-error text-sm">{@backup_error}</p>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Account Tab
  attr :account, :map, required: true
  attr :roles, :list, required: true
  attr :form, :map, required: true
  attr :error, :string, default: nil
  attr :show_delete_modal, :boolean, required: true

  defp account_tab(assigns) do
    ~H"""
    <div>
      <h2 class="card-title text-xl mb-6">Account Settings</h2>

      <div class="space-y-6">
        <div class="form-control">
          <label class="label">
            <span class="label-text font-medium">Account Created</span>
          </label>
          <span>{Calendar.strftime(@account.inserted_at, "%B %d, %Y")}</span>
        </div>

        <div :if={length(@roles) > 0} class="form-control">
          <label class="label">
            <span class="label-text font-medium">Roles</span>
          </label>
          <div class="flex flex-wrap gap-2">
            <span :for={role <- @roles} class="badge badge-primary">
              {role.name}
            </span>
          </div>
        </div>

        <div class="divider">Danger Zone</div>

        <div class="border border-error rounded-lg p-4">
          <div class="flex items-center justify-between">
            <div>
              <h3 class="font-semibold text-error">Close Account</h3>
              <p class="text-sm text-base-content/60">
                A closed account can no longer log in, here or in the game. Its data is kept: nothing is deleted
                automatically. See the <a href="/privacy#retention" class="link">Privacy Policy</a>.
              </p>
            </div>
            <button
              class="btn btn-outline btn-error"
              phx-click="show_delete_modal"
            >
              <.icon name="hero-trash" class="size-4 mr-2" />
              Close Account
            </button>
          </div>
        </div>
      </div>

      <.delete_modal
        :if={@show_delete_modal}
        account={@account}
        form={@form}
        error={@error}
      />
    </div>
    """
  end

  # Delete Confirmation Modal
  attr :account, :map, required: true
  attr :form, :map, required: true
  attr :error, :string, default: nil

  defp delete_modal(assigns) do
    ~H"""
    <div class="modal modal-open">
      <div class="modal-box">
        <h3 class="font-bold text-lg text-error">Close Account</h3>
        <p class="py-4">
          Your account will be closed and can no longer log in, here or in the game; ask staff if you change your
          mind. Your characters and records are kept: nothing is deleted automatically. The
          <a href="/privacy#retention" class="link">Privacy Policy</a> says how to ask for something to be removed.
        </p>

        <.form method="post" for={@form} phx-submit="delete_account">
          <p class="text-sm mb-2">
            Type <strong>{@account.email}</strong> to confirm:
          </p>
          <.input
            field={@form[:confirm_email]}
            type="email"
            placeholder="Enter your email address"
            required
          />
          <.input
            field={@form[:password]}
            type="password"
            label="Current Password"
            placeholder="Enter your password"
            required
            autocomplete="current-password"
          />
          <.input
            :if={TOTP.enabled?(@account)}
            field={@form[:code]}
            type="text"
            maxlength="11"
            label="Authenticator or backup code"
            required
            autocomplete="one-time-code"
          />

          <div :if={@error} class="alert alert-error mt-4">
            <.icon name="hero-exclamation-circle" class="size-5" />
            <span>{@error}</span>
          </div>

          <div class="modal-action">
            <button type="button" class="btn" phx-click="hide_delete_modal">
              Cancel
            </button>
            <button type="submit" class="btn btn-error">
              <.icon name="hero-trash" class="size-4 mr-2" />
              Close My Account
            </button>
          </div>
        </.form>
      </div>
      <div class="modal-backdrop" phx-click="hide_delete_modal" />
    </div>
    """
  end

  # Password strength indicator component
  attr :strength, :atom, default: nil

  defp password_strength_indicator(assigns) do
    ~H"""
    <div :if={@strength} class="mt-2">
      <div class="flex gap-1">
        <div class={["h-1 flex-1 rounded", strength_color(@strength, 1)]} />
        <div class={["h-1 flex-1 rounded", strength_color(@strength, 2)]} />
        <div class={["h-1 flex-1 rounded", strength_color(@strength, 3)]} />
        <div class={["h-1 flex-1 rounded", strength_color(@strength, 4)]} />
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

  defp format_time(nil), do: "-"
  defp format_time(dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M UTC")

  # Event Handlers

  def handle_event("forget_trusted_ip", %{"id" => id}, socket) do
    account = socket.assigns.current_account

    case Integer.parse(to_string(id)) do
      {id, ""} -> TwoFactor.forget_trusted_ip(account.id, id)
      _ -> :ok
    end

    {:noreply, assign(socket, trusted_ips: TwoFactor.list_trusted_ips(account.id))}
  end

  def handle_event("regenerate_backup_codes", %{"backup_codes" => %{"code" => code}}, socket) do
    account = socket.assigns.current_account

    # A TOTP code (not a backup code) proves the authenticator is in hand.
    case TOTP.verify_login_code(account, code, backup: false) do
      {:ok, _} ->
        {:ok, codes} = TwoFactor.regenerate_backup_codes(account)

        {:noreply,
         assign(socket, new_backup_codes: codes, backup_codes_left: length(codes), backup_error: nil)}

      {:error, reason} ->
        {:noreply, assign(socket, backup_error: TOTP.error_message(reason))}
    end
  end

  # Discord link: ask for the password (or the two-factor code), then link or unlink.
  def handle_event("discord_begin", %{"action" => action}, socket) when action in ["link", "unlink"] do
    {:noreply,
     assign(socket,
       discord_action: if(action == "link", do: :link, else: :unlink),
       discord_form: discord_form(),
       discord_error: nil,
       discord_success: nil
     )}
  end

  def handle_event("discord_cancel", _params, socket) do
    {:noreply, assign(socket, discord_action: nil, discord_error: nil, discord_form: discord_form())}
  end

  def handle_event("discord_reauth", %{"discord_reauth" => params}, %{assigns: %{discord_action: action}} = socket)
      when action in [:link, :unlink] do
    account = socket.assigns.current_account

    case reauthenticate(account, params, socket.assigns.client_ip) do
      :ok ->
        discord_action(action, account, socket)

      {:error, message} ->
        {:noreply, assign(socket, discord_error: message, discord_form: discord_form())}
    end
  end

  # Without the step that asked for it, nothing.
  def handle_event("discord_reauth", _params, socket), do: {:noreply, socket}

  def handle_event("discord_badge", params, socket) do
    hidden = params["show_badge"] != "true"
    {:ok, account} = Accounts.set_discord_badge_hidden(socket.assigns.current_account, hidden)
    {:noreply, assign(socket, current_account: account)}
  end

  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, active_tab: tab)}
  end

  def handle_event("change_email", %{"email_change" => %{"new_email" => new_email}}, socket) do
    account = socket.assigns.current_account

    cond do
      String.downcase(new_email) == String.downcase(account.email) ->
        {:noreply, assign(socket, email_error: "New email must be different from current email.")}

      not valid_email?(new_email) ->
        {:noreply, assign(socket, email_error: "Please enter a valid email address.")}

      true ->
        # The rate limit is counted before the new address is looked up, so the "in use" answer
        # cannot be used to test many addresses for accounts.
        with :ok <- RateLimiter.check_verification_resend(account.email),
             false <- Accounts.email_exists?(new_email) do
          # Generate email change token and send verification
          Notifier.deliver_email_change_verification(account, new_email)

          {:noreply,
           socket
           |> assign(
             email_error: nil,
             email_success: "Verification email sent to #{new_email}. Please check your inbox.",
             email_form: to_form(%{"new_email" => ""}, as: :email_change)
           )}
        else
          {:error, :rate_limited} ->
            {:noreply, assign(socket, email_error: "Too many requests. Please try again later.")}

          true ->
            {:noreply, assign(socket, email_error: "This email is already in use.")}
        end
    end
  end

  def handle_event("validate_password", %{"password_change" => params}, socket) do
    strength = calculate_password_strength(params["new_password"] || "")
    {:noreply, assign(socket, password_strength: strength)}
  end

  def handle_event("change_password", %{"password_change" => params}, socket) do
    account = socket.assigns.current_account

    case RateLimiter.check_account_password(account.id, socket.assigns.client_ip) do
      :ok ->
        change_password(params, account, socket)

      {:error, :rate_limited} ->
        Logger.warning(
          "[PasswordCheck] change of password refused, too many attempts: account #{account.id}, " <>
            "from #{socket.assigns.client_ip}"
        )

        {:noreply,
         assign(socket,
           password_error: "Too many wrong passwords. Wait 15 minutes, then try again.",
           password_success: nil
         )}
    end
  end

  def handle_event("show_delete_modal", _params, socket) do
    {:noreply, assign(socket, show_delete_modal: true)}
  end

  def handle_event("hide_delete_modal", _params, socket) do
    {:noreply, assign(socket, show_delete_modal: false, delete_error: nil)}
  end

  def handle_event("delete_account", %{"delete_account" => params}, socket) do
    account = socket.assigns.current_account

    if String.downcase(params["confirm_email"] || "") == String.downcase(account.email) do
      with :ok <- check_password(account, params["password"] || "", "closing the account", socket.assigns.client_ip),
           :ok <- check_code(account, params["code"] || ""),
           {:ok, _account} <- Accounts.soft_delete_account(account) do
        {:noreply,
         socket
         |> put_flash(:info, "Your account has been closed.")
         |> redirect(to: ~p"/logout")}
      else
        {:error, %Ecto.Changeset{}} ->
          {:noreply, assign(socket, delete_error: "Failed to close the account. Please try again.")}

        {:error, message} ->
          {:noreply, assign(socket, delete_error: message)}
      end
    else
      {:noreply, assign(socket, delete_error: "Email does not match. Please type your email exactly.")}
    end
  end

  # Helpers

  defp discord_form, do: to_form(%{"password" => "", "code" => ""}, as: :discord_reauth)

  # A fresh authentication: the two-factor code when it is on, else the password (with the
  # signed-in pages' attempt limit).
  defp reauthenticate(account, params, client_ip) do
    if TOTP.enabled?(account) do
      check_code(account, params["code"] || "")
    else
      check_password(account, params["password"] || "", "the Discord link", client_ip)
    end
  end

  # The two-factor code, when it is on: :ok, or the text to show.
  defp check_code(account, code) do
    if TOTP.enabled?(account) do
      case TOTP.verify_login_code(account, code) do
        {:ok, _type} -> :ok
        {:error, reason} -> {:error, TOTP.error_message(reason)}
      end
    else
      :ok
    end
  end

  # The account's password, with the signed-in pages' attempt limit: :ok, or the text to show.
  defp check_password(account, password, what, client_ip) do
    with :ok <- RateLimiter.check_account_password(account.id, client_ip),
         {:ok, _} <- Accounts.matching_password(account, password) do
      RateLimiter.clear_account_password(account.id, client_ip)
      :ok
    else
      {:error, :rate_limited} ->
        Logger.warning("[PasswordCheck] #{what} refused, too many attempts: account #{account.id}, from #{client_ip}")
        {:error, "Too many wrong passwords. Wait 15 minutes, then try again."}

      :error ->
        {:error, "Current password is incorrect."}
    end
  end

  # Link: the hidden form takes this browser to Discord (DiscordLinkController.start/2).
  defp discord_action(:link, account, socket) do
    {:noreply,
     assign(socket,
       discord_action: nil,
       discord_error: nil,
       discord_start_token: DiscordLinkController.start_token(account)
     )}
  end

  defp discord_action(:unlink, account, socket) do
    case Accounts.unlink_discord(account) do
      {:ok, updated} ->
        {:noreply,
         assign(socket,
           current_account: updated,
           discord_action: nil,
           discord_error: nil,
           discord_success: "Your Discord account is unlinked."
         )}

      {:error, :not_linked} ->
        {:noreply, assign(socket, discord_action: nil, discord_error: "No Discord account is linked.")}
    end
  end

  defp change_password(params, account, socket) do
    current_password = params["current_password"]

    case Accounts.matching_password(account, current_password) do
      {:ok, _} ->
        RateLimiter.clear_account_password(account.id, socket.assigns.client_ip)
        set_password(params, account, socket)

      :error ->
        {:noreply, assign(socket, password_error: "Current password is incorrect.", password_success: nil)}
    end
  end

  defp set_password(params, account, socket) do
    new_password = params["new_password"]
    confirmation = params["new_password_confirmation"]

    cond do
      String.length(new_password) < @min_password_length ->
        {:noreply, assign(socket, password_error: "New password must be at least #{@min_password_length} characters.", password_success: nil)}

      Accounts.client_password(new_password) != new_password ->
        {:noreply, assign(socket, password_error: "New password must be at most #{@max_password_length} characters (the game client takes no more).", password_success: nil)}

      new_password != confirmation ->
        {:noreply, assign(socket, password_error: "New passwords do not match.", password_success: nil)}

      true ->
        case Accounts.update_password(account, new_password) do
          {:ok, updated} ->
            # The change ends every website session of the account, this one too: the page
            # signs this browser in again with a short-lived token (the hidden form below,
            # AuthController.callback/2). Every other open page is disconnected now; this one is
            # left out, or it would be cut before its form is sent.
            BezgelorPortal.Auth.end_other_sessions(updated, transport_pid(socket))

            {:noreply,
             socket
             |> assign(
               resign_token: BezgelorPortal.Auth.login_token(updated),
               password_error: nil,
               password_success: "Password updated successfully.",
               password_form: to_form(%{
                 "current_password" => "",
                 "new_password" => "",
                 "new_password_confirmation" => ""
               }, as: :password_change),
               password_strength: nil
             )}

          {:error, %Ecto.Changeset{errors: errors}} ->
            message =
              case Keyword.get(errors, :password) do
                {text, _opts} -> "New password " <> text <> "."
                nil -> "Failed to update password. Please try again."
              end

            {:noreply, assign(socket, password_error: message, password_success: nil)}
        end
    end
  end

  defp valid_email?(email) do
    Regex.match?(~r/^[^\s]+@[^\s]+\.[^\s]+$/, email)
  end

  defp calculate_password_strength(password) when byte_size(password) == 0, do: nil

  defp calculate_password_strength(password) do
    score = 0
    score = score + min(div(String.length(password), 4), 3)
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
