defmodule BezgelorDb.Repo.Migrations.CharacterNamesOf30Characters do
  use Ecto.Migration

  # 29 letters and the space between the first and the last name. As in 20261226150000: the lock on
  # `characters` must not queue behind a long transaction, so the migration gives up after 5 s and can be run again.
  def up do
    execute("SET LOCAL lock_timeout TO '5s'")

    alter table(:characters) do
      modify(:name, :string, size: 30)
      modify(:original_name, :string, size: 30)
    end
  end

  # Fails, and changes nothing, while a character has a name of 30 characters.
  def down do
    execute("SET LOCAL lock_timeout TO '5s'")

    alter table(:characters) do
      modify(:name, :string, size: 29)
      modify(:original_name, :string, size: 29)
    end
  end
end
