defmodule BezgelorDb.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    opts = [strategy: :one_for_one, name: BezgelorDb.Supervisor]
    Supervisor.start_link(children(), opts)
  end

  @doc false
  # The children in start order. The test world's guard rails (BezgelorDb.DisposableGuard) come
  # right after the Repo, before anything that writes (Authorization.Sync rewrites role
  # permissions): a test world on live's database stops here.
  def children do
    children = [
      BezgelorDb.Repo,
      BezgelorDb.DisposableGuard,
      # Encrypted TOTP secrets, used by the portal and the auth server
      BezgelorDb.Vault,
      # What characters wear, in memory
      BezgelorDb.WornCache,
      # The bots' names, in memory: every name sent to a client is looked up there
      BezgelorDb.BotNames,
      # The API keys that work, in memory: requests are checked there
      BezgelorDb.ApiKeys
    ]

    # Per-character write-behind, after the Repo: it stops first and writes what is queued.
    children = children ++ BezgelorDb.WriteBehind.children()

    # The permission registry and role rules into the database (BezgelorDb.Authorization.Sync).
    children =
      if Application.get_env(:bezgelor_db, :sync_permissions_at_boot, true),
        do: children ++ [BezgelorDb.Authorization.Sync],
        else: children

    children
  end
end
