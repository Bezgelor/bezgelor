defmodule BezgelorDb.Repo.Migrations.AddWarplots do
  use Ecto.Migration

  # Warplots (BezgelorDb.Warplots). A warparty's warplot is a residence row of its own: `guild_owner_id` is the
  # warparty and there is no `owner_id`. `guild_owner_id` had neither an index nor a reference, and nothing wrote it.
  #
  # - one residence per warparty (a partial unique index: every character's residence has none);
  # - a disbanded guild keeps its row (it is only marked), so its residence stays with it, unreachable;
  # - a warparty starts with 500 War Coins (BezgelorWorld.Warplots.Rules.founding/1). Those that exist have 0, as
  #   nothing could give them any: they get the same.
  def change do
    create(unique_index(:residences, [:guild_owner_id], where: "guild_owner_id IS NOT NULL"))

    execute(
      """
      UPDATE guild_data SET war_coins = 500 FROM guilds
      WHERE guilds.id = guild_data.guild_id AND guilds.type = 3 AND guild_data.war_coins = 0
      """,
      ""
    )
  end
end
