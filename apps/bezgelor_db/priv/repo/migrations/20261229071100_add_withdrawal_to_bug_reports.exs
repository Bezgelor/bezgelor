defmodule BezgelorDb.Repo.Migrations.AddWithdrawalToBugReports do
  use Ecto.Migration

  # A player withdrew their own report (BezgelorDb.BugReports.withdraw/3): when, and the status it had, which an
  # undo gives back. Two columns that may be null, no rewrite of rows: safe on a running server. The release
  # before this one reads neither the columns nor the status `withdrawn`: were it started again, its sync would take
  # a withdrawn report for an open one.
  def change do
    # A migration that has to wait longer than this stops, with nothing changed, and is run again.
    execute("SET LOCAL lock_timeout TO '5s'", "SET LOCAL lock_timeout TO '5s'")

    alter table(:bug_reports) do
      add(:withdrawn_at, :utc_datetime_usec)
      add(:withdrawn_from, :string)
    end
  end
end
