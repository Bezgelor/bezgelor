defmodule BezgelorPortalWeb.AdminEvents do
  @moduledoc """
  The permission each action of an admin page needs (docs/design/roles-and-permissions.md), checked
  on the server for every event the page receives. `BezgelorPortalWeb.AdminPages` decides who may
  open a page; this decides what they may do on it. Hiding a button is not the check: an event can
  be pushed by hand from the browser.

  A page listed here declares every event it handles: an action by its permission key, a view-only
  event (a tab, a dialog opening or closing, a filter) as `:open`. An event a listed page does not
  declare is refused, so a new handler cannot ship unchecked. Pages that are not listed check
  their actions in their own handlers. Events sent to a LiveComponent (`phx-target={@myself}`) go
  to the component, which checks its own keys.

  A page about one account (`@about_account`) asks one thing more of every action: the staff member
  holds every staff permission that account holds (`BezgelorDb.Authorization.may_act_on?/2`). A
  Moderator bans players and other Moderators, not an Admin.

  `BezgelorPortalWeb.Live.Hooks` (`:require_admin_page`) runs the check before the page's
  `handle_event/3`. The keys are declared in `BezgelorDb.Authorization.Registry`; a key that is not
  declared fails the compile.
  """

  alias BezgelorDb.Authorization
  alias BezgelorDb.Authorization.Registry
  alias BezgelorPortalWeb.Admin

  @type requirement :: String.t() | :open

  @events %{
    Admin.UserDetailLive => %{
      "show_ban_modal" => :open,
      "hide_ban_modal" => :open,
      "toggle_permanent_ban" => :open,
      "show_role_modal" => :open,
      "hide_role_modal" => :open,
      "ban_account" => "users.ban",
      "unban" => "users.unban",
      "reset_password" => "users.reset_password",
      "mark_email_verified" => "users.reset_password",
      "reset_2fa" => "users.reset_2fa",
      "discord_unlink" => "users.reset_2fa",
      "delete_account" => "users.delete",
      "restore_account" => "users.restore",
      "toggle_role" => "admin.assign_roles"
    },
    Admin.BotsLive => %{
      "show" => :open,
      "span" => :open,
      "hide" => :open,
      "switch" => "bots.manage",
      "log_out" => "bots.manage",
      "revoke" => "bots.manage"
    },
    Admin.ApiKeysLive => %{
      "check" => :open,
      "hide_key" => :open,
      "make" => "api_keys.manage",
      "replace" => "api_keys.manage",
      "revoke" => "api_keys.manage"
    },
    Admin.CharacterDetailLive => %{
      "change_tab" => :open,
      "show_level_modal" => :open,
      "hide_level_modal" => :open,
      "show_teleport_modal" => :open,
      "hide_teleport_modal" => :open,
      "show_rename_modal" => :open,
      "hide_rename_modal" => :open,
      "show_currency_modal" => :open,
      "hide_currency_modal" => :open,
      "show_item_modal" => :open,
      "hide_item_modal" => :open,
      "set_level" => "characters.modify_level",
      "teleport" => "characters.teleport",
      "rename" => "characters.rename",
      "grant_currency" => "characters.modify_currency",
      "grant_item" => "characters.modify_items",
      "toggle_ignore_duels" => "characters.manage_duels",
      "clear_auras" => "characters.modify_spells",
      "delete_character" => "characters.delete",
      "restore_character" => "characters.restore"
    },
    Admin.EconomyLive => %{
      "change_tab" => :open,
      "send_gift" => "economy.grant_currency"
    },
    Admin.DuelsLive => %{
      "end_duel" => "characters.manage_duels"
    },
    Admin.InstancesLive => %{
      "select" => :open,
      "deselect" => :open,
      "kick" => "server.kick_players",
      "reset_instance" => "instances.close",
      "teleport_into" => "characters.teleport"
    },
    Admin.ChatLive => %{
      # The page shows only the tabs the account's keys allow, and refuses any other.
      "change_tab" => :open,
      "search" => "chat.view_logs",
      "mute" => "chat.mute",
      "lift" => "chat.mute",
      "release_held" => "chat.mute",
      "return_held" => "chat.mute",
      "close_channel" => "chat.mute",
      "gm_whisper" => "chat.whisper",
      "announce" => "events.broadcast_message",
      "delete_logs" => "chat.delete_logs"
    }
  }

  # The pages about one account, and the assign that holds it.
  @about_account %{Admin.UserDetailLive => :user}

  @holds_more "This account holds staff permissions you don't have, so you can't change it."

  for {_page, events} <- @events, {_event, key} <- events, key != :open, do: Registry.fetch!(key)

  @doc """
  What `event` on `view` needs: a permission key, `:open`, `:undeclared` (a listed page that does
  not handle it) or `:unlisted` (a page that checks its own actions).
  """
  @spec requirement(module(), String.t()) :: requirement() | :undeclared | :unlisted
  def requirement(view, event) do
    case Map.fetch(@events, view) do
      {:ok, events} -> Map.get(events, event, :undeclared)
      :error -> :unlisted
    end
  end

  @doc "Every listed page and its events: `{module, %{event => requirement}}`."
  @spec all() :: [{module(), %{String.t() => requirement()}}]
  def all, do: Map.to_list(@events)

  @doc """
  Whether `account` may send `event` to `view`: `:ok`, or `{:error, message}` for the flash. The
  key is read from the database on each event, so a role taken away while the page is open counts.
  `assigns` are the page's: a page about one account keeps that account there.
  """
  @spec check(module(), String.t(), map(), map()) :: :ok | {:error, String.t()}
  def check(view, event, account, assigns) do
    case requirement(view, event) do
      requirement when requirement in [:open, :unlisted] ->
        :ok

      :undeclared ->
        {:error, "That action is not available on this page."}

      key ->
        cond do
          not Authorization.has_permission?(account, key) ->
            {:error, "You don't have the #{key} permission."}

          not may_act?(view, account, assigns) ->
            {:error, @holds_more}

          true ->
            :ok
        end
    end
  end

  @doc "What a page about one account says when its account holds more than the staff member does."
  @spec holds_more_message() :: String.t()
  def holds_more_message, do: @holds_more

  defp may_act?(view, account, assigns) do
    case Map.fetch(@about_account, view) do
      {:ok, assign} -> Authorization.may_act_on?(account, Map.fetch!(assigns, assign))
      :error -> true
    end
  end
end
