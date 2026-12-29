defmodule BezgelorDb.Repo.Migrations.CreateWriteReceipts do
  use Ecto.Migration

  # How far each writer got, in the transaction of its writes (BezgelorDb.WriteBehind.Receipts). One new table only:
  # safe on a running server, an older release does not read it, and rolling back drops it. `writer_id` is a
  # character, or a negative world id (a world boss timer), so it refers to no table.
  def change do
    create table(:write_receipts, primary_key: false) do
      add(:writer_id, :bigint, primary_key: true)
      add(:run, :text, null: false, default: "")
      add(:last_job, :bigint, null: false, default: 0)
      add(:owed, :map, null: false, default: %{})
    end
  end
end
