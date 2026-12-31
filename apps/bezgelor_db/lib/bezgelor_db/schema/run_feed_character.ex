defmodule BezgelorDb.Schema.RunFeedCharacter do
  @moduledoc """
  A character as the feed of runs knows it (docs/design/run-feed.md): `who` is an id made for it that means nothing
  outside this server and never changes. `name` is what it goes by there, its own name or, when
  `anonymous`, the one in `anonymous_name`, which is made once and stays. `told_name` is what readers
  of the feed last heard.
  """

  use Ecto.Schema

  @primary_key {:character_id, :integer, autogenerate: false}
  schema "run_feed_characters" do
    field(:account_id, :integer)
    field(:who, :string)
    field(:name, :string)
    field(:told_name, :string)
    field(:anonymous, :boolean, default: false)
    field(:anonymous_name, :string)
    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}
end
