defmodule BezgelorDb.Repo.Migrations.CreatePlayerReports do
  use Ecto.Migration

  # What players send with the client's Report Player window, for staff to look at (docs/design/player-reports.md).
  # Account and character ids carry no foreign key: a report outlives a deleted character. One new table only, so it
  # is safe on a running server: an older release does not read it, and rolling back drops it.
  def change do
    create table(:player_reports) do
      add(:realm_id, :integer, null: false)
      add(:reporter_account_id, :bigint, null: false)
      add(:reporter_character_id, :bigint)
      add(:reporter_name, :string)
      # nil when no character has the name that was typed
      add(:target_account_id, :bigint)
      add(:target_character_id, :bigint)
      add(:target_name, :string)
      # spam, bot, cheat, afk, unknown
      add(:reason, :string, null: false)
      # where the report was made from: default (a typed name), mail, chat, in_world, ...
      add(:source, :string, null: false)
      # what was reported, as the reporter's client sent it: the chat line, or the mail
      add(:text, :text)
      add(:mail_id, :bigint)
      # when the reported chat line was shown
      add(:happened_at, :utc_datetime_usec)
      add(:world_id, :integer)
      add(:zone_id, :integer)
      # how often the same report was sent while it was open
      add(:reports, :integer, null: false, default: 1)
      add(:last_reported_at, :utc_datetime_usec, null: false)
      # open, acted, dismissed
      add(:status, :string, null: false, default: "open")
      add(:note, :text)
      add(:handled_by, :bigint)
      add(:handled_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:player_reports, [:status]))
    create(index(:player_reports, [:target_account_id]))
    create(index(:player_reports, [:reporter_account_id, :inserted_at]))
  end
end
