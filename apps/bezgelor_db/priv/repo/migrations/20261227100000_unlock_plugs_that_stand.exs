defmodule BezgelorDb.Repo.Migrations.UnlockPlugsThatStand do
  use Ecto.Migration

  # Seventeen plugs ask for the achievement of their FABkit, an "item used" achievement with one checklist row (bit 0).
  # They were placed without it before the server asked for it: whose residence holds one when this runs has it, so
  # that the plug can be taken away and placed again. {plug, achievement}: the client's HousingPlugItem
  # `prerequisiteIdUnlock` and Prerequisite rows.
  @unlocks [
    {524, 6894},
    {534, 6767},
    {545, 6895},
    {547, 6903},
    {548, 6896},
    {549, 6897},
    {555, 6967},
    {564, 7076},
    {565, 7082},
    {567, 7098},
    {568, 7101},
    {571, 7159},
    {574, 7166},
    {575, 7167},
    {576, 7178},
    {577, 7179},
    {579, 7202}
  ]

  def unlocks, do: @unlocks

  def up, do: execute(sql())

  def sql do
    values =
      Enum.map_join(@unlocks, ", ", fn {plug, achievement} -> "(#{plug}, #{achievement})" end)

    now = "date_trunc('second', now() AT TIME ZONE 'utc')"

    """
    INSERT INTO achievements (character_id, achievement_id, data0, data1, date_completed, inserted_at, updated_at)
    SELECT DISTINCT r.owner_id, u.achievement_id, 1, 0, #{now}, #{now}, #{now}
    FROM residence_plots p
    JOIN residences r ON r.id = p.residence_id
    JOIN (VALUES #{values}) AS u (plug_item_id, achievement_id) ON u.plug_item_id = p.plug_item_id
    WHERE r.owner_id IS NOT NULL
    ON CONFLICT (character_id, achievement_id) DO UPDATE
      SET data0 = 1, date_completed = EXCLUDED.date_completed, updated_at = EXCLUDED.updated_at
      WHERE achievements.date_completed IS NULL
    """
  end

  # What this gave cannot be told from what a kit gave.
  def down, do: :ok
end
