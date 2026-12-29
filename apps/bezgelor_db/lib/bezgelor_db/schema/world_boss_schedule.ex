defmodule BezgelorDb.Schema.WorldBossSchedule do
  @moduledoc """
  When a world boss arrives, and until when he stays (`BezgelorDb.WorldBosses`): one row per boss
  (its slug in `world-bosses.json`) and world. `leaves_at` is set while the boss is up.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "world_boss_schedules" do
    field :boss, :string
    field :world_id, :integer
    field :arrives_at, :utc_datetime_usec
    field :leaves_at, :utc_datetime_usec

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{}

  def changeset(schedule, attrs) do
    schedule
    |> cast(attrs, [:boss, :world_id, :arrives_at, :leaves_at])
    |> validate_required([:boss, :world_id, :arrives_at])
    |> unique_constraint([:world_id, :boss])
  end
end
