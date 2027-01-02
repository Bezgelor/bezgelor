defmodule BezgelorDb.Schema.CharacterPathMission do
  @moduledoc """
  A path mission the character has unlocked (PathMission.tbl id), with the
  progress the client is sent (ServerPathMissionUpdate): completed, objective
  completion flags (a count or a checklist bitmask, by mission type) and state
  flags (bit 0: started; bit 30: a started scavenger hunt). The state flags are
  a bigint and the client is sent the low 32 bits: a Settler hub's mission keeps
  the player's three avenues above them, ten bits each from bit 32.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "character_path_missions" do
    belongs_to :character, BezgelorDb.Schema.Character
    field :mission_id, :integer
    field :completed, :boolean, default: false
    field :objective_flags, :integer, default: 0
    field :state_flags, :integer, default: 0

    timestamps(type: :utc_datetime)
  end

  def changeset(mission, attrs) do
    mission
    |> cast(attrs, [:character_id, :mission_id, :completed, :objective_flags, :state_flags])
    |> validate_required([:character_id, :mission_id])
    |> unique_constraint([:character_id, :mission_id])
  end
end
