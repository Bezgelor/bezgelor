defmodule Bezgelor.Runs.Repo.Migrations.CreateLines do
  use Ecto.Migration

  # The feed (Bezgelor.Runs.Outbox): one row is one line of it. Nothing here is worth a backup.
  def change do
    create table(:lines, primary_key: false) do
      add(:seq, :bigint, primary_key: true)
      # The line without its number: `"run":"...","n":0,"events":[...]`.
      add(:body, :text, null: false)
      add(:bytes, :integer, null: false)

      # The run it is a batch of or says public of, or the player it is about.
      add(:about, :uuid)

      # What every client has to be told, however long it was away: the name a player goes by now, and whether a
      # run is public.
      add(:forever, :boolean, null: false, default: false)

      # A run's first batch, and the last one of a run with a boss fight that no copy was made of yet
      # (Bezgelor.Runs.Copies). Set on writing, so that nobody has to look into the text for it.
      add(:first, :boolean, null: false, default: false)
      add(:last, :boolean, null: false, default: false)
      add(:written_at, :utc_datetime_usec, null: false, default: fragment("now()"))
    end

    create(index(:lines, [:seq], where: "forever", name: :lines_forever_index))
    create(index(:lines, [:about, :seq]))
    create(index(:lines, [:about], where: "first", name: :lines_first_index))
    create(index(:lines, [:seq], where: "last", name: :lines_last_index))
  end
end
