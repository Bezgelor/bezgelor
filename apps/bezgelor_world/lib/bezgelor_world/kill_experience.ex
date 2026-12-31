defmodule BezgelorWorld.KillExperience do
  @moduledoc """
  Experience for killing a creature, as retail gave it (NexusForever 9e17d3b1, "Initial
  implementation of creature xp rewards": "Experience base and differential multiplers are
  based off network sniffs", i.e. retail's ServerExperienceGained):

      xp = trunc(base(creature level)
                 x the creature's XpMultiplier (UnitProperty2 131, from its
                   Creature2Difficulty, Tier and ArcheType: Fodder 0.2, Minion 0.3,
                   Grunt 0.5, Challenger 1.0, Superior 1.75, Prime 3.2, ...)
                 x differential(creature level minus player level, clamped to -4..+4))

    * `base` is a Challenger's worth at each creature level (38 at level 1, 278 at 15,
      1,495 at 30, 6,078 at 50: `@base`);
    * the XpMultiplier is the creature's own value in Creature2OverrideProperties when it has
      one (most named quest bosses, Superiors, have 0.4), but not in an adventure, see
      `for_kill/4`;
    * the differential is 0.5 / 0.7 / 0.9 below (-3 / -2 / -1), 1.0 even, 1.02 / 1.04 /
      1.07 / 1.10 above (+1..+4, and +4's for anything higher), and nothing at -4 or
      lower: the target frame's "Trivial" con, "No XP" (TargetFrame.lua `karConInfo`;
      LevelDifferentialAttribute.tbl has the nine bands -4..+4, -4 is "XP Award: None").

  A retail recording of November 2018 agrees to the point
  (docs/research/2026-12-22-creature-xp-overrides.md): a level 8 player's kills of level 6
  creatures, two levels below, showed 120 for a Challenger and 48 for a Superior with 0.4 of its
  own, at twice the plain award, so 60 and 24: 86 x 0.7 and 86 x 0.4 x 0.7.

  It also agrees with what players measured: a level 15 Challenger at level 15
  is 278 of the level's 30,290 (0.92%, "about 1% of the bar"), and a Carbine developer's
  "a bit of a boost in XP for tackling higher level creatures, but the difficulty of the
  creature has far more of an impact" (2014): +2% to +10% against the XpMultiplier's 0.2 to
  3.2. It replaces a design of 1% of the player's level span x +10% / -20% per level, which
  gave three times retail's XP from level 25 on (11,294 for a level 40 Challenger, retail
  3,839).

  There is no kill XP at the level cap here (the bar is Elder Points there): `for_kill/4`
  is 0 for a level 50 player. Their guild counts the kill (`for_guild/3`).

  The Dreadwatcher (55019) has a weight of our own, 10 in place of a world boss's 100: it returns after an hour, a world
  boss after a day or two (designed, docs/design/designed-values.md). Only what a kill pays reads it (experience, and the
  guild's influence at the cap); quests, challenges and kill credit read the creature's own.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Instances.Rules

  # A Challenger's kill XP at each creature level (retail sniffs, NexusForever experience_base).
  @base %{
    1 => 38, 2 => 40, 3 => 45, 4 => 51, 5 => 60, 6 => 86, 7 => 98, 8 => 113, 9 => 131, 10 => 150,
    11 => 172, 12 => 195, 13 => 221, 14 => 248, 15 => 278, 16 => 311, 17 => 345, 18 => 382, 19 => 420, 20 => 461,
    21 => 503, 22 => 548, 23 => 596, 24 => 645, 25 => 751, 26 => 869, 27 => 1003, 28 => 1149, 29 => 1314, 30 => 1495,
    31 => 1694, 32 => 1913, 33 => 2155, 34 => 2415, 35 => 2701, 36 => 3012, 37 => 3349, 38 => 3502, 39 => 3668,
    40 => 3839, 41 => 4022, 42 => 4214, 43 => 4415, 44 => 4624, 45 => 4846, 46 => 5073, 47 => 5313, 48 => 5561,
    49 => 5820, 50 => 6078
  }
  # The level difference's multiplier (retail sniffs, NexusForever experience_differential): the
  # client's nine bands (LevelDifferentialAttribute.tbl), -4 and below give no XP.
  @differential %{-4 => 0.0, -3 => 0.5, -2 => 0.7, -1 => 0.9, 0 => 1.0, 1 => 1.02, 2 => 1.04, 3 => 1.07, 4 => 1.1}
  @grey_diff -4
  @max_diff 4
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
  def for_kill(creature_id, creature_level, player_level, world_id \\ nil)
  def for_kill(_creature_id, _creature_level, player_level, _world_id) when player_level >= @max_level, do: 0

  def for_kill(creature_id, creature_level, player_level, world_id),
    do: worth(creature_id, creature_level, creature_level - player_level, world_id)

  @doc """
  What a kill by a player at the level cap counts as for the guild's influence: the same formula, whose
  base has a value for level 50 creatures too (6,078). In an adventure too the creature's own
  XpMultiplier counts here, unlike for the player's experience: our own choice
  (docs/design/designed-values.md). Only the guild counts it: `for_kill/4` stays 0 at the cap.
  """
  @spec for_guild(non_neg_integer() | nil, pos_integer(), pos_integer()) :: non_neg_integer()
  def for_guild(creature_id, creature_level, player_level),
    do: worth(creature_id, creature_level, creature_level - player_level, nil)

  @doc """
  Does a kill of this creature give experience to a player of `player_level` in `world_id`? At the level cap
  too, as `for_guild/3` counts it.
  """
  @spec gives?(non_neg_integer() | nil, pos_integer(), pos_integer(), non_neg_integer() | nil) :: boolean()
  def gives?(creature_id, creature_level, player_level, world_id),
    do: worth(creature_id, creature_level, creature_level - player_level, world_id) > 0

  @doc "Is `level` the level cap, where nothing gives experience any more?"
  @spec capped?(pos_integer()) :: boolean()
  def capped?(level), do: level >= @max_level

  defp worth(nil, _creature_level, _diff, _world_id), do: 0

  defp worth(creature_id, creature_level, diff, world_id) do
    with true <- diff > @grey_diff,
         base when base > 0 <- base(creature_level),
         weight when weight > 0 <- xp_weight(creature_id, creature_level, Rules.kind(world_id)) do
      trunc(f32(f32(base * weight) * level_modifier(diff)))
    else
      _ -> 0
    end
  end

  @doc """
  A Challenger's kill XP at creature level `level`. The sniffs end at 50: a creature above it (bosses of
  veteran instances) counts as one of level 50, our own choice, so a guild and a group still gain from it.
  """
  @spec base(integer()) :: non_neg_integer()
  def base(level), do: Map.get(@base, min(level, @max_level), 0)

  @doc false
  # The differential's multiplier, clamped to the client's bands -4..+4.
  def level_modifier(diff), do: Map.fetch!(@differential, diff |> max(@grey_diff) |> min(@max_diff))

  # NexusForever computes in single precision and casts to uint.
  defp f32(x), do: <<x::float-32>> |> then(fn <<y::float-32>> -> y end)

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
