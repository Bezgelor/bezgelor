defmodule BezgelorPortal.SessionEnd do
  @moduledoc """
  A ban or suspension in force, or closing the account, disconnects the account's open website
  pages at once, as `BezgelorWorld.SuspensionKick` disconnects its game sessions.

  `BezgelorDb.Accounts.create_suspension/3` emits `[:bezgelor, :account, :suspended]` for a
  suspension in force, and `Accounts.soft_delete_account/1` emits `[:bezgelor, :account, :closed]`.
  This handler, attached when the portal starts, broadcasts `"disconnect"` on the account's live
  socket id (`BezgelorPortal.Auth.end_sessions/1`, the one a password reset uses). Phoenix PubSub
  carries it to every connected node. The pages reconnect to a session that no longer works
  (`BezgelorPortal.Auth.open_account/3`) and go to the sign-in page, which says why.

  Only the account's own sessions are named, so the admin who issued the ban keeps theirs. A
  password change on the settings page does not come through here: that page disconnects the
  account's other pages itself (`BezgelorPortal.Auth.end_other_sessions/2`), because a broadcast
  to all of them would also cut the page before it signs its own browser in again.

  An account that loses permissions is disconnected the same way: a role taken from it or deleted
  (`[:bezgelor, :account, :role_removed]`, `BezgelorDb.Authorization.remove_role/2` and
  `delete_role/1`), or a role it holds losing a permission (`[:bezgelor, :account,
  :permissions_removed]`, `Authorization.permissions_removed/1`). Its session still works, so its
  pages come straight back, through the mount check, which reads the roles again. Most admin pages
  check an action against the permissions they read when they opened; without the disconnect a
  page left open kept a role's powers until it was reloaded.
  """

  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.Auth

  @handler "bezgelor-portal-session-end"
  @events [
    [:bezgelor, :account, :suspended],
    [:bezgelor, :account, :closed],
    [:bezgelor, :account, :role_removed],
    [:bezgelor, :account, :permissions_removed]
  ]

  @doc "Attach the handler (portal application start). Idempotent."
  @spec attach() :: :ok
  def attach do
    :telemetry.detach(@handler)
    :ok = :telemetry.attach_many(@handler, @events, &__MODULE__.handle_event/4, nil)
  end

  @doc false
  # A role the account did not hold: nothing changed for it.
  def handle_event([:bezgelor, :account, :role_removed], %{count: 0}, _meta, _config), do: :ok

  def handle_event(_event, _measurements, %{account_id: account_id}, _config)
      when is_integer(account_id),
      do: Auth.end_sessions(%Account{id: account_id})

  def handle_event(_event, _measurements, _meta, _config), do: :ok
end
