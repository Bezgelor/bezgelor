defmodule BezgelorDb.Repo.Migrations.CreateModuleRewards do
  use Ecto.Migration

  # What a server module has paid a character by mail (`Bezgelor.Module.Api.mail_reward/3`): one row per reward,
  # written in the transaction that sends the mail. The primary key is what keeps a reward from being paid twice.
  def change do
    create table(:module_rewards, primary_key: false) do
      add(:module, :string, null: false, primary_key: true)
      add(:realm_id, :integer, null: false, primary_key: true)
      add(:character_id, :integer, null: false, primary_key: true)
      add(:key, :string, null: false, primary_key: true)
      add(:mail_id, :bigint)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create(index(:module_rewards, [:character_id]))
  end
end
