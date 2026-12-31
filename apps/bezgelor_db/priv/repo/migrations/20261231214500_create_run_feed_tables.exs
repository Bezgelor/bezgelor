defmodule BezgelorDb.Repo.Migrations.CreateRunFeedTables do
  use Ecto.Migration

  # The feed of runs (docs/design/run-feed.md): the lasting ids of characters and guilds that mean nothing outside
  # this server, who is anonymous, and who was in which run. Three new tables and nothing else. They name accounts, characters and
  # guilds without a foreign key, so creating them takes no lock on those tables; both are never deleted, only marked
  # (BezgelorDb.RunFeed.sweep/0). An older release does not know them, and rolling back drops them.
  def change do
    create table(:run_feed_characters, primary_key: false) do
      add(:character_id, :bigint, primary_key: true)
      add(:account_id, :bigint, null: false)
      add(:who, :text, null: false)
      add(:name, :text, null: false)
      # What readers of the feed last heard.
      add(:told_name, :text, null: false)
      add(:anonymous, :boolean, null: false, default: false)
      add(:anonymous_name, :text)
      timestamps(type: :utc_datetime)
    end

    create(index(:run_feed_characters, [:account_id]))
    create(unique_index(:run_feed_characters, [:who]))
    create(unique_index(:run_feed_characters, [:anonymous_name]))

    create(
      index(:run_feed_characters, [:character_id],
        where: "name <> told_name",
        name: :run_feed_characters_untold_index
      )
    )

    create table(:run_feed_guilds, primary_key: false) do
      add(:guild_id, :bigint, primary_key: true)
      add(:who, :text, null: false)
      timestamps(type: :utc_datetime)
    end

    create(unique_index(:run_feed_guilds, [:who]))

    create table(:run_feed_runs, primary_key: false) do
      add(:id, :uuid, primary_key: true)
      add(:world_id, :integer, null: false)
      add(:place, :text, null: false)
      add(:difficulty, :text, null: false)
      add(:started_at, :utc_datetime, null: false)
      add(:leader_account_id, :bigint)
      add(:account_ids, {:array, :bigint}, null: false, default: [])
      add(:public, :boolean, null: false, default: false)
      timestamps(type: :utc_datetime)
    end

    create(index(:run_feed_runs, [:account_ids], using: :gin))
  end
end
