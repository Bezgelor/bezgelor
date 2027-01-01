defmodule BezgelorDb.Schema.PlayerReport do
  @moduledoc """
  A report about another player, sent with the client's Report Player window
  (docs/design/player-reports.md). It holds what a player wrote, in `text`, so it is shown only to
  staff with `reports.view` and never written to a log.

  `status`: `open` (nobody has decided), `acted` (staff did something about it) and `dismissed`
  (nothing to do). The server takes no action of its own on a report.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(open acted dismissed)
  @reasons ~w(spam bot cheat afk unknown)
  # A mail's subject and text fit; the client cuts neither.
  @max_text 4000
  @max_name 100
  @max_note 2000

  schema "player_reports" do
    field :realm_id, :integer
    field :reporter_account_id, :integer
    field :reporter_character_id, :integer
    field :reporter_name, :string
    field :target_account_id, :integer
    field :target_character_id, :integer
    field :target_name, :string
    field :reason, :string
    field :source, :string
    field :text, :string
    field :mail_id, :integer
    field :happened_at, :utc_datetime_usec
    field :world_id, :integer
    field :zone_id, :integer
    field :reports, :integer, default: 1
    field :last_reported_at, :utc_datetime_usec
    field :status, :string, default: "open"
    field :note, :string
    field :handled_by, :integer
    field :handled_at, :utc_datetime_usec

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @create ~w(realm_id reporter_account_id reporter_character_id reporter_name target_account_id
             target_character_id target_name reason source text mail_id happened_at world_id zone_id
             last_reported_at)a

  @doc "The statuses of a report."
  def statuses, do: @statuses

  @doc "The reasons the window offers, and `unknown`."
  def reasons, do: @reasons

  @doc "The longest reported text that is kept; the rest is cut."
  def max_text, do: @max_text

  @doc "The longest name that is kept; the rest is cut."
  def max_name, do: @max_name

  @doc false
  def changeset(report, attrs) do
    report
    |> cast(attrs, @create)
    |> validate_required([:realm_id, :reporter_account_id, :reason, :source, :last_reported_at])
    |> validate_inclusion(:reason, @reasons)
    |> validate_length(:text, max: @max_text)
    |> validate_length(:target_name, max: @max_name)
  end

  @doc false
  def handle_changeset(report, attrs) do
    report
    |> cast(attrs, [:status, :note, :handled_by, :handled_at])
    |> validate_required([:status, :handled_by, :handled_at])
    |> validate_inclusion(:status, @statuses)
    |> validate_length(:note, max: @max_note)
  end
end
