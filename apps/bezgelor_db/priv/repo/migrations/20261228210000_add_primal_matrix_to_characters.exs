defmodule BezgelorDb.Repo.Migrations.AddPrimalMatrixToCharacters do
  use Ecto.Migration

  # The Primal Matrix nodes the character bought: PrimalMatrixNode id => times (BezgelorData.PrimalMatrix).
  def change do
    alter table(:characters) do
      add(:primal_matrix, :map, null: false, default: %{})
    end
  end
end
