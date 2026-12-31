defmodule BezgelorDb.Schema.RunFeedRun do
  @moduledoc """
  A run that was in the feed, for "My runs" on the website (docs/design/run-feed.md). `account_ids`: the
  players in it. `leader_account_id`: who may make it public (nil at a world boss).
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "run_feed_runs" do
    field(:world_id, :integer)
    field(:place, :string)
    field(:difficulty, :string)
    field(:started_at, :utc_datetime)
    field(:leader_account_id, :integer)
    field(:account_ids, {:array, :integer}, default: [])
    field(:public, :boolean, default: false)
    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}
end
