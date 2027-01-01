defmodule BezgelorDb.Schema.RunFeedGuild do
  @moduledoc "A guild's lasting id in the feed of runs (docs/design/run-feed.md)."

  use Ecto.Schema

  @primary_key {:guild_id, :integer, autogenerate: false}
  schema "run_feed_guilds" do
    field(:who, :string)
    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}
end
