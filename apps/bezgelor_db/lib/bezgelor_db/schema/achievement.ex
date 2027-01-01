defmodule BezgelorDb.Schema.Achievement do
  @moduledoc """
  A character's progress on one achievement (NexusForever
  `CharacterAchievementModel`).

    * `data0` - the counter, or checklist flags 0-31 (bit = AchievementChecklist `bit`)
    * `data1` - checklist flags 32-63
    * `date_completed` - nil until the achievement is complete
    * `source` - "play" or "account" (given from another character of the account by a server module)

  These are exactly the fields of the client's Achievement structure
  (ServerAchievementInit / ServerAchievementUpdate). Points and rewards come
  from Achievement.tbl, not from the row.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "achievements" do
    belongs_to :character, BezgelorDb.Schema.Character
    field :achievement_id, :integer
    field :data0, :integer, default: 0
    field :data1, :integer, default: 0
    field :date_completed, :utc_datetime
    field :source, :string, default: "play"

    timestamps(type: :utc_datetime)
  end

  def changeset(achievement, attrs) do
    achievement
    |> cast(attrs, [:character_id, :achievement_id, :data0, :data1, :date_completed, :source])
    |> validate_required([:character_id, :achievement_id])
    |> validate_number(:data0, greater_than_or_equal_to: 0, less_than: 0x1_0000_0000)
    |> validate_number(:data1, greater_than_or_equal_to: 0, less_than: 0x1_0000_0000)
    |> foreign_key_constraint(:character_id)
    |> unique_constraint([:character_id, :achievement_id])
  end
end
