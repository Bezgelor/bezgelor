defmodule BezgelorDb.Repo.Migrations.AddZoneIdToResidenceDecor do
  use Ecto.Migration

  # The room (WorldZone id) an interior option (decor_type 3) was bought for. 0 for all other decor, and for
  # the interior options bought before the room was kept: the client finds those in no room.
  def change do
    alter table(:residence_decor) do
      add(:zone_id, :integer, null: false, default: 0)
    end
  end
end
