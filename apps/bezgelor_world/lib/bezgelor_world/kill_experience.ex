defmodule BezgelorWorld.KillExperience do
  @moduledoc """
  Experience for killing a creature.

  Neither NexusForever ("TODO: Reward XP" in `UnitEntity.OnDeath`) nor the
  client tables give the amount of a kill, so it is designed from what Carbine
  said and players measured (docs/research/2026-10-12-quest-audit.md):

      xp = (XP the player's level needs to reach the next) x 1%
           x the creature's XpMultiplier (UnitProperty2 131, from its
             Creature2Difficulty, Tier and ArcheType: Fodder 0.2, Minion 0.3,
             Grunt 0.5, Challenger 1.0, Superior 1.75, Prime 3.2, ..., or
             its own value in Creature2OverrideProperties when it has one:
             most named quest bosses, Superiors, have 0.4; not in an
             adventure, see `for_kill/4`)
           x level difference (creature level minus player level, the
             client's `GetLevelDifferential`): +10% per level above, up to
             +4 (the client's last band, "Superior"); -20% per level below
             (-3 is 40%, the client's "Minimal"); nothing at -4 or lower:
             the target frame's "Trivial" con, "No XP" (TargetFrame.lua
             `karConInfo`; LevelDifferentialAttribute.tbl has the nine bands
             -4..+4, -4 is "XP Award: None")

  Retail evidence: a Carbine developer ("CRB_Beepz", 2014): "Challengers are
  effectively the baseline for a solo creature ... A Fodder is worth about 20%
  of a regular creature, both in difficulty and XP reward ... Superiors are
  worth about 75% more XP than Challengers", and "a bit of a boost in XP for
  tackling higher level creatures, but the difficulty of the creature has far
  more of an impact": the XpMultiplier column matches exactly. Players measured
  about 1% of the bar for a level 15 creature at level 15 (1.2% for a level 19
  one) and 0.7-1.2% per kill at level 35, so the base is a flat 1% of the
  level's span.

  A Challenger of the player's level at level 3 is worth 12 (1% of 1,150).

  The Dreadwatcher (55019) has a weight of our own, 10 in place of a world boss's 100: it returns after an hour, a world
  boss after a day or two (designed, docs/design/designed-values.md). Only what a kill pays reads it (experience, and the
  guild's influence at the cap); quests, challenges and kill credit read the creature's own.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Instances.Rules

  # A Challenger's worth, as a share of the XP the player's level needs.
  @span_fraction 0.01
  # The client's nine bands (LevelDifferentialAttribute.tbl): -4 and below give no XP.
  @grey_diff -4
  @max_diff 4
  # The level cap: XpPerLevel's row after it is no level to reach.
  @max_level 50
  # UnitProperty2 131
  @xp_multiplier 131
  # What a kill pays by where a weight of ours stands in for the client's: %{creature => weight}.
  @designed_weights %{55_019 => 10.0}

  @doc """
  Experience a player at `player_level` earns for killing `creature_id` at `creature_level` in `world_id`.

  In an adventure a creature's own XpMultiplier does not count, only its rank's: most adventure enemies have one far
  below their rank's, and no recording shows what a kill paid there (designed, docs/design/designed-values.md).
  """
  @spec for_kill(non_neg_integer() | nil, pos_integer(), pos_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def for_kill(creature_id, creature_level, player_level, world_id \\ nil),
    do: worth(creature_id, creature_level - player_level, creature_level, level_span(player_level), world_id)

  @doc """
  What a kill by a player at the level cap counts as for the guild's influence. The cap has no next
  level to take a share of, so the span of the level before it (49) stands in: a creature of the
  player's level is worth what one is at level 49. In an adventure too the creature's own
  XpMultiplier counts here, unlike for the player's experience. Our own choice
  (docs/design/designed-values.md). Only the guild counts it: `for_kill/4` stays 0 at the cap.
  """
  @spec for_guild(non_neg_integer() | nil, pos_integer(), pos_integer()) :: non_neg_integer()
  def for_guild(creature_id, creature_level, player_level) do
    span = level_span(min(player_level, @max_level - 1))
    worth(creature_id, creature_level - player_level, creature_level, span, nil)
  end

  @doc """
  Does a kill of this creature give experience to a player of `player_level` in `world_id`? At the level cap
  the span of level 49's stands in, as `for_guild/3` does.
  """
  @spec gives?(non_neg_integer() | nil, pos_integer(), pos_integer(), non_neg_integer() | nil) :: boolean()
  def gives?(creature_id, creature_level, player_level, world_id) do
    span = level_span(min(player_level, @max_level - 1))
    worth(creature_id, creature_level - player_level, creature_level, span, world_id) > 0
  end

  @doc """
  Elder Points a player at the level cap earns for a kill in `world_id` (`BezgelorWorld.ElderPoints`): what
  `for_kill/4` gives others, by the same rules (in an adventure the creature's rank counts, not its own
  XpMultiplier, unlike in `for_guild/3`), with the span of level 49 for the next level the cap has not.
  """
  @spec for_elder_points(non_neg_integer() | nil, pos_integer(), pos_integer(), non_neg_integer() | nil) ::
          non_neg_integer()
  def for_elder_points(creature_id, creature_level, player_level, world_id) do
    span = level_span(min(player_level, @max_level - 1))
    worth(creature_id, creature_level - player_level, creature_level, span, world_id)
  end

  @doc "Is `level` the level cap, where nothing gives experience any more?"
  @spec capped?(pos_integer()) :: boolean()
  def capped?(level), do: level >= @max_level

  defp worth(nil, _diff, _creature_level, _span, _world_id), do: 0

  defp worth(creature_id, diff, creature_level, span, world_id) do
    with true <- diff > @grey_diff and span > 0,
         weight when weight > 0 <- xp_weight(creature_id, creature_level, Rules.kind(world_id)) do
      round(span * @span_fraction * weight * level_modifier(diff))
    else
      _ -> 0
    end
  end

  @doc false
  # +10% per level above (to the client's last band, +4), -20% per level below.
  def level_modifier(diff) when diff >= 0, do: 1.0 + 0.1 * min(diff, @max_diff)
  def level_modifier(diff), do: max(1.0 + 0.2 * diff, 0.0)

  @doc "Does a kill at this level difference (creature minus player) give no XP (the client's grey con)?"
  @spec grey?(integer()) :: boolean()
  def grey?(diff), do: diff <= @grey_diff

  @doc "The XP a level needs to reach the next (XpPerLevel.MinXpForLevel); 0 at the cap (50)."
  @spec level_span(pos_integer()) :: non_neg_integer()
  def level_span(level) when level >= @max_level, do: 0

  def level_span(level) do
    with {:ok, this} <- Store.get_xp_per_level(level),
         {:ok, next} <- Store.get_xp_per_level(level + 1) do
      max(next.minXpForLevel - this.minXpForLevel, 0)
    else
      _ -> 0
    end
  end

  # The creature's XpMultiplier (its own, else Creature2Difficulty x Tier x ArcheType; in an adventure
  # always the latter); 0 when the creature is unknown (nothing to kill).
  defp xp_weight(creature_id, _level, _kind) when is_map_key(@designed_weights, creature_id),
    do: Map.fetch!(@designed_weights, creature_id)

  defp xp_weight(creature_id, level, kind) do
    case Store.get(:creatures, creature_id) do
      {:ok, _} when kind == :adventure -> CreatureProperties.table_value(creature_id, level, @xp_multiplier)
      {:ok, _} -> CreatureProperties.property(creature_id, level, @xp_multiplier)
      _ -> 0.0
    end
  end
end
