defmodule BezgelorDb.Repo.Migrations.AddElderPointsToCharacterCurrencies do
  use Ecto.Migration

  # A character's Elder Points (BezgelorDb.Inventory.add_elder_points/4): the progress towards the next
  # Elder Gem, and what was earned in the week that began at elder_points_week. They sit next to
  # elder_gems, so points and the gems they pay are written in one update. Constant defaults, no rewrite
  # of rows: safe on a running server, an older release does not read them, and rolling back drops them.
  def change do
    alter table(:character_currencies) do
      add(:elder_points, :integer, null: false, default: 0)
      add(:elder_points_week, :utc_datetime)
      add(:elder_points_week_count, :integer, null: false, default: 0)
    end
  end
end
