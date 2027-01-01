defmodule BezgelorDb.Schema.BugReport do
  @moduledoc """
  A bug report a player filed from the game (`/c bug`, the client's Report a Bug window or the Field
  Kit addon's bug wizard, `source` chat, client_window or field_kit), an error the Field Kit
  caught in itself (`field_kit_error`, the details in `context["addon_error"]`), or a crash the game
  client uploaded (`client_crash`, the details in `context["client_crash"]`); see
  `BezgelorDb.BugReports` and docs/design/bug-reports.md.

  A crash upload names no player: the client sends it before or without a login. Its report is
  filed by the client's system identity, `account_id` `client_account_id/0`, which no real account
  has, and with no character.

  `status` is the player-facing state: `received` (stored, not yet in the tracker), `filed` (a
  bead exists), then what staff decided: `confirmed`, `fixed`, `wont_fix`, `duplicate`, `closed`.
  While it is open (`open_statuses/0`) the player may withdraw it: `withdrawn`, with `withdrawn_at` and
  `withdrawn_from`, the status it had, for the undo (`BezgelorDb.BugReports.withdraw/3`).

  `realm_id` is the server instance it was filed on (docs/design/instances.md), set to this node's
  realm when a report is created; reports from before the column read as this node's (`realm_id/1`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @sources ~w(chat client_window field_kit field_kit_error client_crash)
  @statuses ~w(received filed confirmed fixed wont_fix duplicate closed withdrawn)
  @open_statuses ~w(received filed confirmed)
  # The longest description the client's own window accepts (ErrorDialog.lua: > 500 disables the button).
  @max_description 500

  schema "bug_reports" do
    field :realm_id, :integer
    field :account_id, :integer
    field :character_id, :integer
    field :character_name, :string
    field :source, :string
    field :area, :string
    field :issue, :string
    field :subcategory_id, :integer
    field :quest_id, :integer
    field :target_creature_id, :integer
    field :ability_id, :integer
    field :description, :string, default: ""
    field :world_id, :integer
    field :zone_id, :integer
    field :context, :map, default: %{}
    field :status, :string, default: "received"
    field :bead_id, :string
    field :bead_status, :string
    field :reply_note, :string
    field :notified_status, :string
    field :notified_at, :utc_datetime_usec
    field :synced_at, :utc_datetime_usec
    field :fixed_at, :utc_datetime_usec
    field :fix_commit, :string
    field :player_verdict, :string
    field :player_note, :string
    field :verdict_at, :utc_datetime_usec
    field :verdict_synced_at, :utc_datetime_usec
    field :withdrawn_at, :utc_datetime_usec
    field :withdrawn_from, :string

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @create ~w(realm_id account_id character_id character_name source area issue subcategory_id quest_id
             target_creature_id ability_id description world_id zone_id context)a
  @update ~w(status bead_id bead_status reply_note notified_status notified_at synced_at fixed_at
             fix_commit verdict_synced_at)a
  @verdicts ~w(works still_broken)
  # The longest note a player adds when a fix did not work for them.
  @max_note 300

  def sources, do: @sources

  @doc """
  The account id of reports the game client files itself (`client_crash`): its system identity.
  Account ids start at 1, so 0 is never a player's.
  """
  @spec client_account_id() :: 0
  def client_account_id, do: 0
  def statuses, do: @statuses

  @doc "The statuses of a report still open: nobody has decided about it, and its player may withdraw it."
  @spec open_statuses() :: [String.t()]
  def open_statuses, do: @open_statuses
  def max_description, do: @max_description
  def verdicts, do: @verdicts
  def max_note, do: @max_note

  @doc "A status in plain words, for players (the `/c bug status` line and the portal)."
  @spec status_text(String.t()) :: String.t()
  def status_text("received"), do: "received"
  def status_text("filed"), do: "with the developers"
  def status_text("confirmed"), do: "confirmed, we are on it"
  def status_text("fixed"), do: "fixed"
  def status_text("wont_fix"), do: "closed, we will not change this"
  def status_text("duplicate"), do: "joined with a similar report"
  def status_text("closed"), do: "closed"
  def status_text("withdrawn"), do: "withdrawn by you"
  def status_text(other), do: other

  def changeset(report, attrs) do
    report
    |> cast(attrs, @create)
    |> put_realm()
    |> validate_required([:realm_id, :account_id, :source, :area])
    |> validate_inclusion(:source, @sources)
    |> validate_length(:description, max: @max_description)
  end

  defp put_realm(changeset) do
    if get_field(changeset, :realm_id),
      do: changeset,
      else: put_change(changeset, :realm_id, BezgelorCore.Realm.id())
  end

  @doc "The realm a report was filed on; a report from before the column is this node's."
  @spec realm_id(t()) :: pos_integer()
  def realm_id(%__MODULE__{realm_id: id}) when is_integer(id), do: id
  def realm_id(%__MODULE__{}), do: BezgelorCore.Realm.id()

  def update_changeset(report, attrs) do
    report
    |> cast(attrs, @update)
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:bead_id, name: :bug_reports_bead)
  end

  @doc """
  The player's check of a fix (`BezgelorWorld.BugReport.Retest`): `player_verdict` `works` or
  `still_broken`, `player_note` (their words, needed for `still_broken`), `verdict_at`. The sync
  job takes it to the tracker and sets `verdict_synced_at`, so a new verdict clears that.
  """
  def verdict_changeset(report, attrs) do
    report
    |> cast(attrs, [:player_verdict, :player_note, :verdict_at])
    |> validate_required([:player_verdict, :verdict_at])
    |> validate_inclusion(:player_verdict, @verdicts)
    |> validate_length(:player_note, max: @max_note)
    |> put_change(:verdict_synced_at, nil)
  end
end
