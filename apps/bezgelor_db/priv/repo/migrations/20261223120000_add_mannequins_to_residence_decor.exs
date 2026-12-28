defmodule BezgelorDb.Repo.Migrations.AddMannequinsToResidenceDecor do
  use Ecto.Migration

  # What a mannequin decor wears and how it stands. Null for every other decor, and for a
  # mannequin nobody has dressed or posed yet. The items and dyes are the seven costume
  # slots in order; the mask and the dyes are unsigned 32-bit values.
  def change do
    alter table(:residence_decor) do
      add(:mannequin_pose, :integer)
      add(:mannequin_mask, :bigint)
      add(:mannequin_items, {:array, :integer})
      add(:mannequin_dyes, {:array, :bigint})
    end
  end
end
