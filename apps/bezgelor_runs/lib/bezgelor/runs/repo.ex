defmodule Bezgelor.Runs.Repo do
  @moduledoc """
  The feed's own database (docs/design/run-feed.md), with a few connections of its own: neither the
  outbox nor a client that reads can take one from the game. Its settings are `config :bezgelor_runs,
  Bezgelor.Runs.Repo`; the outbox brings the tables up to date (`Bezgelor.Runs.Outbox`).
  """

  use Ecto.Repo, otp_app: :bezgelor_runs, adapter: Ecto.Adapters.Postgres

  @impl true
  def init(_type, config) do
    # A commit does not wait for the disk: what a power cut takes is a second of a run.
    {:ok,
     Keyword.merge(
       [parameters: [synchronous_commit: "off"], priv: "priv/repo", pool_size: 5, log: false],
       config
     )}
  end
end
