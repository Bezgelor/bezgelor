defmodule BezgelorDb.Schema.PublicEventRun do
  @moduledoc "A finished public event (`BezgelorWorld.Zone.PublicEvents`): result, length, participants, objectives."
  use Ecto.Schema
  import Ecto.Changeset

  @results ~w(success failure reset stopped)

  schema "public_event_runs" do
    field :event_id, :integer
    field :world_id, :integer
    field :instance_id, :integer, default: 1
    field :result, :string
    field :started_by, :string, default: "script"
    field :started_at, :utc_datetime_usec
    field :finished_at, :utc_datetime_usec
    field :duration_ms, :integer, default: 0
    field :participants, :integer, default: 0
    field :objectives, :map, default: %{}

    has_many :participations, BezgelorDb.Schema.PublicEventParticipation, foreign_key: :run_id

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @type t :: %__MODULE__{}

  @fields ~w(event_id world_id instance_id result started_by started_at finished_at duration_ms
             participants objectives)a

  def changeset(run, attrs) do
    run
    |> cast(attrs, @fields)
    |> validate_required([:event_id, :world_id, :result, :started_at, :finished_at])
    |> validate_inclusion(:result, @results)
  end
end

defmodule BezgelorDb.Schema.PublicEventParticipation do
  @moduledoc "A character's part in a finished public event: result, reward tier, contribution and stats."
  use Ecto.Schema
  import Ecto.Changeset

  schema "public_event_participations" do
    field :run_id, :integer
    field :character_id, :integer
    field :event_id, :integer
    field :result, :string
    field :tier, :integer, default: 0
    field :contribution, :integer, default: 0
    field :stats, :map, default: %{}
    field :finished_at, :utc_datetime_usec

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @type t :: %__MODULE__{}

  @fields ~w(run_id character_id event_id result tier contribution stats finished_at)a

  def changeset(p, attrs) do
    p
    |> cast(attrs, @fields)
    |> validate_required([:run_id, :character_id, :event_id, :result, :finished_at])
    |> validate_number(:tier, greater_than_or_equal_to: 0, less_than_or_equal_to: 3)
    |> foreign_key_constraint(:character_id)
  end
end

defmodule BezgelorDb.Schema.CharacterChallenge do
  @moduledoc """
  A character's record of one challenge (`BezgelorWorld.Zone.PlayerChallenges`):
  when it was unlocked, completions and failures, the best and last tier
  (tiers achieved, 0-3), challenge reward points earned, the cooldown and when the
  character first gave a run of it up.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "character_challenges" do
    field :character_id, :integer
    field :challenge_id, :integer
    field :unlocked_at, :utc_datetime_usec
    field :completion_count, :integer, default: 0
    field :failure_count, :integer, default: 0
    field :best_tier, :integer, default: 0
    field :last_tier, :integer, default: 0
    field :reward_points, :integer, default: 0
    field :last_completed_at, :utc_datetime_usec
    field :cooldown_until, :utc_datetime_usec
    field :dismissed_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @fields ~w(character_id challenge_id unlocked_at completion_count failure_count best_tier last_tier
             reward_points last_completed_at cooldown_until dismissed_at)a

  def changeset(c, attrs) do
    c
    |> cast(attrs, @fields)
    |> validate_required([:character_id, :challenge_id])
    |> validate_number(:best_tier, greater_than_or_equal_to: 0, less_than_or_equal_to: 3)
    |> unique_constraint([:character_id, :challenge_id])
    |> foreign_key_constraint(:character_id)
  end
end
