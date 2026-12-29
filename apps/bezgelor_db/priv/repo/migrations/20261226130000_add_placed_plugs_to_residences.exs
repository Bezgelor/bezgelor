defmodule BezgelorDb.Repo.Migrations.AddPlacedPlugsToResidences do
  use Ecto.Migration

  # The different plugs an owner has placed (HousingPlugItem ids), each once: what the achievements about plugs and
  # houses count. A residence starts with those that stand on it now, but for the Construction Yard (531), which every
  # house plot has until a house is bought.
  def up do
    alter table(:residences) do
      add(:placed_plugs, {:array, :integer}, null: false, default: [])
    end

    execute("""
    UPDATE residences r SET placed_plugs = p.plugs
    FROM (SELECT residence_id, array_agg(DISTINCT plug_item_id) AS plugs FROM residence_plots
          WHERE plug_item_id NOT IN (0, 531) GROUP BY residence_id) p
    WHERE p.residence_id = r.id
    """)
  end

  def down do
    alter table(:residences) do
      remove(:placed_plugs)
    end
  end
end
