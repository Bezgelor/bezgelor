defmodule BezgelorPortalWeb.Admin.UserDetailLive do
  @dialyzer :no_match

  @moduledoc """
  Admin LiveView for viewing and managing individual user accounts.

  Features:
  - Account info display
  - Character list
  - Password reset
  - Ban/suspend/unban; the player is told of a ban or suspension by email
  - Role management
  - Two-factor authentication: status (backup codes left, lockout, trusted
    IPs for game login) and an audited reset (`users.reset_2fa`)
  - Mark the email address verified (`users.reset_password`, audited as
    `user.verify_email`): signing in needs a verified email, so this is the
    support path when the verification email does not arrive
  """
  use BezgelorPortalWeb, :live_view

  alias BezgelorDb.{Accounts, Authorization, Characters, TwoFactor}
  alias BezgelorPortal.GameData
  alias BezgelorPortalWeb.AdminEvents

  require Logger

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case load_user(id) do
      {:ok, user} ->
        {:ok,
         assign(socket,
           page_title: "User: #{user.email}",
           user: user,
           characters: Characters.list_characters(user.id),
           roles: Authorization.list_roles(),
           user_roles: Authorization.get_account_roles(user),
           active_suspension: Accounts.get_active_suspension(user),
           trusted_ips: TwoFactor.list_trusted_ips(user.id),
           show_ban_modal: false,
           show_role_modal: false,
           ban_form: %{"reason" => "", "duration" => "7", "permanent" => false}
         )
         |> assign_permissions(),
         layout: {BezgelorPortalWeb.Layouts, :admin}}

      {:error, :not_found} ->
        {:ok,
         socket
         |> put_flash(:error, "User not found")
         |> push_navigate(to: ~p"/admin/users"),
         layout: {BezgelorPortalWeb.Layouts, :admin}}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Header -->
      <div class="flex items-center justify-between">
        <div>
          <.link navigate={~p"/admin/users"} class="text-sm text-base-content/70 hover:text-primary flex items-center gap-1">
            <.icon name="hero-arrow-left" class="size-4" />
            Back to Users
          </.link>
          <h1 class="text-2xl font-bold mt-2">{@user.email}</h1>
          <p class="text-base-content/70">Account ID: {@user.id}</p>
        </div>
        <div class="flex gap-2">
          <.status_badges user={@user} active_suspension={@active_suspension} />
        </div>
      </div>

      <!-- Account Info Card -->
      <div class="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <div class="card bg-base-100 shadow">
          <div class="card-body">
            <h2 class="card-title">Account Information</h2>
            <div class="grid grid-cols-2 gap-4 mt-4">
              <div>
                <span class="text-sm text-base-content/50">Registered</span>
                <p class="font-medium">{format_datetime(@user.inserted_at)}</p>
              </div>
              <div>
                <span class="text-sm text-base-content/50">Email Verified</span>
                <p class="font-medium">
                  <%= if @user.email_verified_at do %>
                    <span class="text-success">{format_datetime(@user.email_verified_at)}</span>
                  <% else %>
                    <span class="text-warning">Not verified</span>
                  <% end %>
                </p>
              </div>
              <div>
                <span class="text-sm text-base-content/50">Two-Factor Auth</span>
                <p class="font-medium">
                  <%= if @user.totp_enabled_at do %>
                    <span class="text-success" id="two-factor-status">Enabled {format_datetime(@user.totp_enabled_at)}</span>
                  <% else %>
                    <span class="text-base-content/70" id="two-factor-status">Not enabled</span>
                  <% end %>
                </p>
                <div :if={@user.totp_enabled_at} class="text-xs text-base-content/60 mt-1 space-y-0.5" id="two-factor-details">
                  <p>Backup codes left: {TwoFactor.remaining_backup_codes(@user)}</p>
                  <p :if={TwoFactor.locked_until(@user)} class="text-warning">
                    Code entry locked until {format_datetime(TwoFactor.locked_until(@user))} (too many wrong codes)
                  </p>
                  <p>
                    Trusted IPs (game login skips the code):
                    {if @trusted_ips == [], do: "none", else: Enum.map_join(@trusted_ips, ", ", & &1.ip)}
                  </p>
                </div>
              </div>
              <div>
                <span class="text-sm text-base-content/50">Discord Link</span>
                <BezgelorPortalWeb.Admin.DiscordLink.status account={@user} />
                <button
                  :if={"users.reset_2fa" in @permissions and @user.discord_id != nil}
                  type="button"
                  class="btn btn-outline btn-warning btn-xs ml-2"
                  phx-click="discord_unlink"
                  id="discord-staff-unlink"
                  data-confirm="Remove this account's Discord link? The Discord user can then link another account at once. Only do this after verifying the owner's identity."
                >
                  Remove link
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- Actions Card -->
        <div class="card bg-base-100 shadow">
          <div class="card-body">
            <h2 class="card-title">Actions</h2>
            <p :if={@holds_more} class="text-sm text-warning mt-4" id="account-holds-more">
              {AdminEvents.holds_more_message()}
            </p>
            <div class="flex flex-wrap gap-2 mt-4">
              <button
                :if={"users.reset_password" in @permissions}
                type="button"
                class="btn btn-outline btn-sm"
                phx-click="reset_password"
                data-confirm="Are you sure you want to reset this user's password? They will receive an email with a reset link."
              >
                <.icon name="hero-key" class="size-4" />
                Reset Password
              </button>

              <button
                :if={"users.reset_2fa" in @permissions and @user.totp_enabled_at != nil}
                type="button"
                class="btn btn-outline btn-warning btn-sm"
                phx-click="reset_2fa"
                id="reset-2fa"
                data-confirm="Turn off two-factor authentication for this account and forget its trusted IPs? Only do this after verifying the owner's identity."
              >
                <.icon name="hero-shield-exclamation" class="size-4" />
                Reset 2FA
              </button>

              <button
                :if={"users.reset_password" in @permissions and is_nil(@user.email_verified_at)}
                type="button"
                class="btn btn-outline btn-sm"
                phx-click="mark_email_verified"
                id="mark-email-verified"
                data-confirm="Mark this account's email address as verified? The account can then sign in on the website and in the game. Only do this after confirming that the owner controls the address."
              >
                <.icon name="hero-envelope-open" class="size-4" />
                Mark Email Verified
              </button>

              <%= if @active_suspension do %>
                <button
                  :if={"users.unban" in @permissions}
                  type="button"
                  class="btn btn-success btn-sm"
                  phx-click="unban"
                  data-confirm="Are you sure you want to remove the ban/suspension from this account?"
                >
                  <.icon name="hero-check-circle" class="size-4" />
                  Remove Ban
                </button>
              <% else %>
                <button
                  :if={"users.ban" in @permissions}
                  type="button"
                  class="btn btn-error btn-sm"
                  phx-click="show_ban_modal"
                >
                  <.icon name="hero-no-symbol" class="size-4" />
                  Ban/Suspend
                </button>
              <% end %>

              <button
                :if={"admin.assign_roles" in @permissions}
                type="button"
                class="btn btn-outline btn-sm"
                phx-click="show_role_modal"
              >
                <.icon name="hero-shield-check" class="size-4" />
                Manage Roles
              </button>

              <%= if @user.deleted_at do %>
                <button
                  :if={"users.restore" in @permissions}
                  type="button"
                  class="btn btn-warning btn-sm"
                  phx-click="restore_account"
                  data-confirm="Are you sure you want to restore this deleted account?"
                >
                  <.icon name="hero-arrow-uturn-left" class="size-4" />
                  Restore Account
                </button>
              <% else %>
                <button
                  :if={"users.delete" in @permissions}
                  type="button"
                  class="btn btn-error btn-outline btn-sm"
                  phx-click="delete_account"
                  data-confirm="Are you sure you want to delete this account? This is a soft delete and can be restored."
                >
                  <.icon name="hero-trash" class="size-4" />
                  Delete Account
                </button>
              <% end %>
            </div>
          </div>
        </div>
      </div>

      <!-- Suspension Info -->
      <div :if={@active_suspension} class="alert alert-error">
        <.icon name="hero-exclamation-triangle" class="size-6" />
        <div>
          <h3 class="font-bold">Account is {if is_nil(@active_suspension.end_time), do: "Permanently Banned", else: "Suspended"}</h3>
          <div class="text-sm">
            <p><strong>Reason:</strong> {@active_suspension.reason}</p>
            <p><strong>Since:</strong> {format_datetime(@active_suspension.start_time)}</p>
            <p :if={@active_suspension.end_time}>
              <strong>Until:</strong> {format_datetime(@active_suspension.end_time)}
            </p>
          </div>
        </div>
      </div>

      <!-- Roles Card -->
      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Roles</h2>
          <%= if Enum.empty?(@user_roles) do %>
            <p class="text-base-content/50">No roles assigned</p>
          <% else %>
            <div class="flex flex-wrap gap-2 mt-2">
              <span :for={role <- @user_roles} class="badge badge-lg badge-primary gap-1">
                <.icon name="hero-shield-check-micro" class="size-3" />
                {role.name}
              </span>
            </div>
          <% end %>
        </div>
      </div>

      <!-- Account layer: currencies, entitlements, account items -->
      <.live_component
        module={BezgelorPortalWeb.Admin.AccountLayerComponent}
        id="account-layer"
        account={@user}
        admin={@current_account}
        permissions={@permissions}
        locked={@holds_more}
        viewer={:admin}
      />

      <!-- Characters Card -->
      <div class="card bg-base-100 shadow">
        <div class="card-body">
          <h2 class="card-title">Characters ({length(@characters)})</h2>
          <%= if Enum.empty?(@characters) do %>
            <p class="text-base-content/50">No characters</p>
          <% else %>
            <div class="overflow-x-auto mt-4">
              <table class="table">
                <thead>
                  <tr>
                    <th>Name</th>
                    <th>Level</th>
                    <th>Class</th>
                    <th>Race</th>
                    <th>Last Online</th>
                    <th>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={char <- @characters} class="hover">
                    <td class="font-semibold">{char.name}</td>
                    <td>{char.level}</td>
                    <td>
                      <span style={"color: #{GameData.class_color(char.class)}"}>
                        {GameData.class_name(char.class)}
                      </span>
                    </td>
                    <td>{GameData.race_name(char.race)}</td>
                    <td class="text-sm text-base-content/70">
                      {GameData.format_relative_time(char.last_online)}
                    </td>
                    <td>
                      <.link navigate={~p"/admin/characters/#{char.id}"} class="btn btn-ghost btn-xs">
                        View
                      </.link>
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          <% end %>
        </div>
      </div>

      <!-- Ban Modal -->
      <.modal :if={@show_ban_modal} id="ban-modal" show on_cancel={JS.push("hide_ban_modal")}>
        <:title>Ban / Suspend Account</:title>
        <form method="post" phx-submit="ban_account" class="space-y-4">
          <div class="form-control">
            <label class="label">
              <span class="label-text">Reason</span>
            </label>
            <textarea
              name="reason"
              class="textarea textarea-bordered"
              placeholder="Enter reason for ban/suspension..."
              required
            >{@ban_form["reason"]}</textarea>
          </div>

          <div class="form-control">
            <label class="label cursor-pointer justify-start gap-2">
              <input
                type="checkbox"
                name="permanent"
                class="checkbox"
                checked={@ban_form["permanent"]}
                phx-click="toggle_permanent_ban"
              />
              <span class="label-text">Permanent ban</span>
            </label>
          </div>

          <div :if={!@ban_form["permanent"]} class="form-control">
            <label class="label">
              <span class="label-text">Duration (days)</span>
            </label>
            <select name="duration" class="select select-bordered">
              <option value="1" selected={@ban_form["duration"] == "1"}>1 day</option>
              <option value="3" selected={@ban_form["duration"] == "3"}>3 days</option>
              <option value="7" selected={@ban_form["duration"] == "7"}>7 days</option>
              <option value="14" selected={@ban_form["duration"] == "14"}>14 days</option>
              <option value="30" selected={@ban_form["duration"] == "30"}>30 days</option>
              <option value="90" selected={@ban_form["duration"] == "90"}>90 days</option>
            </select>
          </div>

          <div class="modal-action">
            <button type="button" class="btn" phx-click="hide_ban_modal">Cancel</button>
            <button type="submit" class="btn btn-error">
              <%= if @ban_form["permanent"] do %>
                Permanently Ban
              <% else %>
                Suspend Account
              <% end %>
            </button>
          </div>
        </form>
      </.modal>

      <!-- Role Modal -->
      <.modal :if={@show_role_modal} id="role-modal" show on_cancel={JS.push("hide_role_modal")}>
        <:title>Manage Roles</:title>
        <div class="space-y-4">
          <p class="text-sm text-base-content/70">
            Select roles to assign to this user. Users must have TOTP enabled to receive admin roles.
          </p>

          <div class="space-y-2">
            <div :for={role <- @roles} class="form-control">
              <label class="label cursor-pointer justify-start gap-3">
                <input
                  type="checkbox"
                  class="checkbox"
                  checked={role_assigned?(@user_roles, role)}
                  phx-click="toggle_role"
                  phx-value-role-id={role.id}
                />
                <div>
                  <span class="label-text font-medium">{role.name}</span>
                  <p :if={role.description} class="text-xs text-base-content/50">{role.description}</p>
                </div>
              </label>
            </div>
          </div>

          <div class="modal-action">
            <button type="button" class="btn" phx-click="hide_role_modal">Done</button>
          </div>
        </div>
      </.modal>
    </div>
    """
  end

  attr :user, :map, required: true
  attr :active_suspension, :any, required: true

  defp status_badges(assigns) do
    ~H"""
    <div class="flex gap-2">
      <%= if @user.deleted_at do %>
        <span class="badge badge-error badge-lg">Deleted</span>
      <% end %>
      <%= if @active_suspension do %>
        <%= if is_nil(@active_suspension.end_time) do %>
          <span class="badge badge-error badge-lg">Permanently Banned</span>
        <% else %>
          <span class="badge badge-warning badge-lg">Suspended</span>
        <% end %>
      <% end %>
      <%= if @user.email_verified_at do %>
        <span class="badge badge-success badge-lg">Verified</span>
      <% else %>
        <span class="badge badge-warning badge-lg">Unverified</span>
      <% end %>
    </div>
    """
  end

  # Event handlers

  @impl true
  def handle_event("show_ban_modal", _, socket) do
    {:noreply, assign(socket, show_ban_modal: true)}
  end

  @impl true
  def handle_event("hide_ban_modal", _, socket) do
    {:noreply, assign(socket, show_ban_modal: false)}
  end

  @impl true
  def handle_event("toggle_permanent_ban", _, socket) do
    ban_form = Map.update!(socket.assigns.ban_form, "permanent", &(!&1))
    {:noreply, assign(socket, ban_form: ban_form)}
  end

  @impl true
  def handle_event("ban_account", %{"reason" => reason} = params, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    duration_days =
      if params["permanent"] do
        nil  # Permanent ban
      else
        String.to_integer(params["duration"])
      end

    case Accounts.create_suspension(user, reason, duration_days) do
      {:ok, suspension} ->
        # Log the action
        action = if duration_days, do: "user.suspend", else: "user.ban"
        Authorization.log_action(admin, action, "account", user.id, %{
          reason: reason,
          duration_days: duration_days
        })

        {:noreply,
         socket
         |> put_flash(:info, "Account #{if duration_days, do: "suspended", else: "banned"} successfully")
         |> mail_suspension(user, suspension)
         |> assign(
           active_suspension: Accounts.get_active_suspension(user),
           show_ban_modal: false,
           ban_form: %{"reason" => "", "duration" => "7", "permanent" => false}
         )}

      {:error, _changeset} ->
        {:noreply, put_flash(socket, :error, "Failed to ban/suspend account")}
    end
  end

  @impl true
  def handle_event("unban", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    case socket.assigns.active_suspension do
      nil ->
        {:noreply, socket}

      suspension ->
        case Accounts.remove_suspension(suspension) do
          {:ok, _} ->
            Authorization.log_action(admin, "user.unban", "account", user.id, %{
              original_reason: suspension.reason
            })

            {:noreply,
             socket
             |> put_flash(:info, "Ban/suspension removed successfully")
             |> assign(active_suspension: nil)}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Failed to remove ban/suspension")}
        end
    end
  end

  @impl true
  def handle_event("reset_password", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    # A link for an account that cannot sign in would not work, so none is sent
    # (Accounts.password_reset_eligibility/1).
    case Accounts.password_reset_eligibility(user) do
      :ok -> send_password_reset(socket, admin, user)
      {:error, reason} -> {:noreply, put_flash(socket, :error, "Not sent: " <> reset_refusal(reason))}
    end
  end

  @impl true
  def handle_event("reset_2fa", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    cond do
      "users.reset_2fa" not in socket.assigns.permissions ->
        {:noreply, put_flash(socket, :error, "You don't have permission to reset two-factor authentication.")}

      is_nil(user.totp_enabled_at) ->
        {:noreply, put_flash(socket, :info, "Two-factor authentication is not enabled on this account.")}

      true ->
        case TwoFactor.admin_reset(user, admin.id) do
          {:ok, _} ->
            Authorization.log_action(admin, "user.reset_2fa", "account", user.id, %{
              trusted_ips_forgotten: length(socket.assigns.trusted_ips)
            })

            {:ok, user} = load_user(Integer.to_string(user.id))

            {:noreply,
             socket
             |> assign(user: user, trusted_ips: [])
             |> put_flash(:info, "Two-factor authentication reset for #{user.email}.")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Failed to reset two-factor authentication.")}
        end
    end
  end

  # Removes a Discord link for the owner, for instance so the Discord user can link the account
  # that replaced a closed one. Same permission as the 2FA reset, the other identity reset.
  @impl true
  def handle_event("discord_unlink", _, socket) do
    user = socket.assigns.user

    cond do
      "users.reset_2fa" not in socket.assigns.permissions ->
        {:noreply, put_flash(socket, :error, "You don't have permission to remove a Discord link.")}

      true ->
        case Accounts.unlink_discord(user, by: socket.assigns.current_account) do
          {:ok, _} ->
            {:ok, user} = load_user(Integer.to_string(user.id))

            {:noreply,
             socket
             |> assign(user: user)
             |> put_flash(:info, "Discord link removed. The Discord user can link another account now.")}

          {:error, :not_linked} ->
            {:noreply, put_flash(socket, :info, "This account has no Discord link.")}
        end
    end
  end

  # Support path for a player whose verification email does not arrive: signing in (website
  # and game) needs a verified email. Same permission as the password reset, the other
  # account-recovery action, and audited like the other account actions.
  @impl true
  def handle_event("mark_email_verified", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    cond do
      "users.reset_password" not in socket.assigns.permissions ->
        {:noreply, put_flash(socket, :error, "You don't have permission to mark an email address verified.")}

      user.email_verified_at != nil ->
        {:noreply, put_flash(socket, :info, "The email address is already verified.")}

      true ->
        case Accounts.verify_email(user) do
          {:ok, _} ->
            Authorization.log_action(admin, "user.verify_email", "account", user.id, %{
              email: user.email
            })

            {:ok, user} = load_user(Integer.to_string(user.id))

            {:noreply,
             socket
             |> assign(user: user)
             |> put_flash(:info, "Email address of #{user.email} marked verified.")}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Failed to mark the email address verified.")}
        end
    end
  end

  @impl true
  def handle_event("delete_account", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    case Accounts.soft_delete_account(user) do
      {:ok, updated_user} ->
        Authorization.log_action(admin, "user.delete", "account", user.id, %{})

        {:noreply,
         socket
         |> put_flash(:info, "Account deleted (soft delete)")
         |> assign(user: updated_user)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to delete account")}
    end
  end

  @impl true
  def handle_event("restore_account", _, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user

    case Accounts.restore_account(user) do
      {:ok, updated_user} ->
        Authorization.log_action(admin, "user.restore", "account", user.id, %{})

        {:noreply,
         socket
         |> put_flash(:info, "Account restored")
         |> assign(user: updated_user)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Failed to restore account")}
    end
  end

  @impl true
  def handle_event("show_role_modal", _, socket) do
    {:noreply, assign(socket, show_role_modal: true)}
  end

  @impl true
  def handle_event("hide_role_modal", _, socket) do
    {:noreply, assign(socket, show_role_modal: false)}
  end

  @impl true
  def handle_event("toggle_role", %{"role-id" => role_id}, socket) do
    if "admin.assign_roles" in socket.assigns.permissions,
      do: toggle_role(role_id, socket),
      else: {:noreply, put_flash(socket, :error, "You don't have the admin.assign_roles permission.")}
  end

  defp reset_refusal(:account_closed), do: "the account is closed."
  defp reset_refusal(:account_banned), do: "the account is banned."
  defp reset_refusal(:account_suspended), do: "the account is suspended."
  defp reset_refusal(:email_not_verified), do: "the email address is not verified."

  # The ban stands whether or not its email goes out; staff are told when it does not.
  defp mail_suspension(socket, user, suspension) do
    case BezgelorPortal.Notifier.deliver_account_suspended(user, suspension) do
      {:ok, _} ->
        socket

      {:error, reason} ->
        Logger.warning("suspension email failed: #{inspect(reason)}", account_id: user.id)
        put_flash(socket, :error, "The email that tells the player could not be sent")
    end
  end

  defp send_password_reset(socket, admin, user) do
    case BezgelorPortal.Notifier.deliver_password_reset_email(user) do
      {:ok, _} ->
        Authorization.log_action(admin, "user.reset_password", "account", user.id, %{
          email_sent_to: user.email
        })

        {:noreply,
         socket
         |> put_flash(:info, "Password reset email sent to #{user.email}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to send password reset email: #{inspect(reason)}")}
    end
  end

  defp toggle_role(role_id, socket) do
    admin = socket.assigns.current_account
    user = socket.assigns.user
    role_id = String.to_integer(role_id)

    case Authorization.get_role(role_id) do
      {:ok, role} ->
        if role_assigned?(socket.assigns.user_roles, role) do
          # Remove role
          {:ok, _} = Authorization.remove_role(user, role)

          Authorization.log_action(admin, "user.remove_role", "account", user.id, %{
            role_name: role.name
          })

          {:noreply,
           socket
           |> put_flash(:info, "Role '#{role.name}' removed")
           |> assign(user_roles: Authorization.get_account_roles(user))
           |> assign_permissions()}
        else
          # A role with any staff permission (BezgelorDb.Authorization.Registry) needs 2FA.
          staff_keys = BezgelorDb.Authorization.Registry.staff_keys()
          role_has_admin_perms = Enum.any?(role.permissions, &(&1.key in staff_keys))

          if role_has_admin_perms and is_nil(user.totp_enabled_at) do
            {:noreply, put_flash(socket, :error, "User must enable 2FA before receiving admin roles")}
          else
            case Authorization.assign_role(user, role, admin) do
              {:ok, _} ->
                Authorization.log_action(admin, "user.assign_role", "account", user.id, %{
                  role_name: role.name
                })

                {:noreply,
                 socket
                 |> put_flash(:info, "Role '#{role.name}' assigned")
                 |> assign(user_roles: Authorization.get_account_roles(user))
                 |> assign_permissions()}

              {:error, :already_assigned} ->
                {:noreply, put_flash(socket, :info, "Role already assigned")}

              {:error, _} ->
                {:noreply, put_flash(socket, :error, "Failed to assign role")}
            end
          end
        end

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Role not found")}
    end
  end

  # Helpers

  # What the staff member may do on this page: their keys, or none when the account holds staff
  # permissions they lack. This only hides buttons (and closes the account layer below); each action
  # is checked in BezgelorPortalWeb.AdminEvents.
  defp assign_permissions(socket) do
    %{current_account: admin, user: user} = socket.assigns
    holds_more = not Authorization.may_act_on?(admin, user)

    permissions =
      if holds_more, do: [], else: admin |> Authorization.get_account_permissions() |> Enum.map(& &1.key)

    assign(socket, holds_more: holds_more, permissions: permissions)
  end

  defp load_user(id) do
    case Integer.parse(id) do
      {id_int, ""} ->
        case Accounts.get_account_for_admin(id_int) do
          nil -> {:error, :not_found}
          user -> {:ok, user}
        end

      _ ->
        {:error, :not_found}
    end
  end

  defp role_assigned?(user_roles, role) do
    Enum.any?(user_roles, &(&1.id == role.id))
  end

  defp format_datetime(nil), do: "-"
  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M")
  end
end
