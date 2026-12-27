defmodule BezgelorDb.Repo.Migrations.ExtendCharacterNames do
  use Ecto.Migration

  # Making a varchar longer does not rewrite the table; PostgreSQL rebuilds the indexes over the name under
  # an ACCESS EXCLUSIVE lock on `characters`. With the live node running, that lock must not queue behind a
  # long transaction (and hold up every query behind it): the migration gives up after 5 s and can be run again.
  def up do
    execute("SET LOCAL lock_timeout TO '5s'")

    alter table(:characters) do
      modify(:name, :string, size: 29)
      modify(:original_name, :string, size: 29)
    end
  end

  # Fails, and changes nothing, while a character has a name longer than 24 characters.
  def down do
    execute("SET LOCAL lock_timeout TO '5s'")

    alter table(:characters) do
      modify(:name, :string, size: 24)
      modify(:original_name, :string, size: 24)
    end
  end
end
