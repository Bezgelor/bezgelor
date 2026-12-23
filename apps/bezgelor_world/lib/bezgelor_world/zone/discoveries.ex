defmodule BezgelorWorld.Zone.Discoveries do
  @moduledoc """
  Discoveries: the glinting "Discovery - Tier N - Indicator" units of the open world (Creature2
  11254 Tier 1, 11255 Tier 2, 11256 Tier 3, 11257 Tier 4; about 250 captured). Uncovering one
  ("Uncovering Discovery", Spell4 7105, or "Uncovering Tier 2 Discovery", 83956, a 2 s cast) turns
  up a Discovery Stash, which the player opens for the loot. Production report 12 (bez-wb66):
  "Interacting with a discovery does nothing".

  The activate spells only Activate, modify path XP (PathXpModify, under prerequisite 35845: an
  Explorer), play a 30 s Fluff and, for Tier 2, despawn the indicator 6 s later; nothing in them
  summons a container, and none of the containers has a captured spawn, so retail placed it
  server-side.

  The container is the client's "Discovery Stash" (Creature2 72341-72351, "Discovery Stash -
  Discovery - Micro Loot - Levels 06-09" to "Levels 50-50"): CreationTypeEnum 8 (CollectableUnit),
  activate spell 83883 "Discovery - Looting chest or pet" (a 2 s "Opening Chest" whose one effect is
  Activate, 2 m), faction 219 and the flags of the retail Secret Stashes (23111 and others, model 151),
  which were captured as CollectableUnits (EntityType 8). Which container retail used is not
  recorded; this one is the client's discovery loot container that can be opened. Players reported
  the earlier stand-in, the Generic Discovery Chest (18021, CreationTypeEnum 1, no activate spell):
  it stood for 2 minutes and could not be opened, the loot having dropped when the indicator was
  used.

  Designed (docs/design/designed-values.md, Loot, "Discoveries"; a guess at the retail rules):

    * the stash of the player's level band (`stash/1`; between bands or below the first, the nearest)
      appears at the indicator for `chest_ms/0` (2 minutes), as a CollectableUnit, for the uncovering
      player alone: no other player is sent it, near it when it appears or coming in or up while it
      stands (`CreatureView.shown_to?/2`; whether retail showed it to others is not verified; shown to
      all, it stood there for them and only its owner could open it);
    * the uncovering player opens it: its "Opening Chest" succeeds, their loot drops at it as a
      creature's does (`Zone.Loot.harvested/4`), rolled then as a solo Challenger humanoid of the
      player's level for Tier 1 and a solo Superior for Tiers 2 to 4 (`profile/2`), and the stash
      goes; another player's opening gives nothing;
    * an Explorer gets path XP when uncovering, `path_xp/1` by tier (besides the 1 of the spell's own
      PathXpModify, dataBits00);
    * a spot is one discovery: where two indicators of different tiers stand at the same point (14 of
      the 232 captured points), uncovering either spends both for the player (`same_spot?/2`); the
      stash and the path XP are those of the higher tier, whichever was pressed;
    * an uncovered indicator is spent for the player for `spent_ms/0` (an hour; whether retail renewed
      an indicator for a player at all, and how often, is not verified), across logouts and trips to
      other zones while the zone runs (`uncovered?/3`): it leaves their view as the stash appears and
      stays out of it, also when it respawns or they come back, and their presses on it cast nothing.
      Left in view, it stood over the stash and took the clicks meant for it, and each cast of the
      uncovering spell gave its 1 path XP again; a player's set that lasted only their session let a
      logout turn up a new stash at once.

  Logs `[Discovery]`.
  """

  require Logger

  alias BezgelorWorld.Loot.{Config, Profile, Roller}

  @indicators %{11_254 => 1, 11_255 => 2, 11_256 => 3, 11_257 => 4}
  # Discovery Stash - Discovery - Micro Loot - Levels LO-HI (Creature2 descriptions), lowest band first.
  @stashes [
    {72_341, 6, 9},
    {72_342, 9, 12},
    {72_343, 14, 16},
    {72_344, 16, 18},
    {72_345, 18, 20},
    {72_346, 24, 26},
    {72_351, 26, 29},
    {72_347, 29, 32},
    {72_348, 46, 48},
    {72_349, 48, 50},
    {72_350, 50, 50}
  ]
  @stash_ids MapSet.new(@stashes, &elem(&1, 0))
  # EntityType CollectableUnit (ServerEntityCreate): the client offers the stash's activate spell.
  @collectable_unit 8
  @chest_ms 120_000
  # Indicators this near each other are one spot (m). The captured pairs share their exact position and
  # the next nearest two of a world are 38 m apart, so any distance between would choose the same.
  @same_spot 1.0
  # An uncovered indicator is spent for its player for an hour (designed: whether retail renewed an
  # indicator for a player at all, and after how long, is not verified).
  @spent_ms 3_600_000
  @explorer 3
  @path_xp %{1 => 100, 2 => 200, 3 => 300, 4 => 400}
  # Creature2Difficulty: 4 is a solo Challenger, 5 a solo Superior (`Profile.rank_group/1`).
  @challenger 4
  @superior 5

  @doc "The tier of a discovery indicator (Creature2 id), or nil."
  @spec tier(non_neg_integer()) :: 1..4 | nil
  def tier(creature_id), do: Map.get(@indicators, creature_id)

  @doc "The Creature2 ids of the discovery indicators, lowest tier first."
  @spec indicators() :: [pos_integer()]
  def indicators, do: @indicators |> Map.keys() |> Enum.sort()

  @doc "Do indicators at `a` and `b` mark the same spot?"
  @spec same_spot?({number(), number(), number()}, {number(), number(), number()}) :: boolean()
  def same_spot?({ax, ay, az}, {bx, by, bz}) do
    {dx, dy, dz} = {ax - bx, ay - by, az - bz}
    dx * dx + dy * dy + dz * dz <= @same_spot * @same_spot
  end

  @doc """
  The Discovery Stash (Creature2 id) for a player of `level`: the highest band that holds the level
  (bands share their ends, and level 50 has a band of its own), else the nearest band (the lower one
  on a tie).
  """
  @spec stash(pos_integer() | nil) :: pos_integer()
  def stash(level) do
    level = max(level || 1, 1)

    {id, _, _} =
      @stashes |> Enum.filter(fn {_, lo, hi} -> level in lo..hi end) |> List.last() ||
        Enum.min_by(@stashes, fn {_, lo, hi} -> max(lo - level, level - hi) end)

    id
  end

  @doc "Is `creature_id` a Discovery Stash?"
  def stash?(creature_id), do: MapSet.member?(@stash_ids, creature_id)

  @doc "The entity type a stash is placed as (CollectableUnit)."
  def entity_type, do: @collectable_unit

  @doc "How long the stash stays unopened (ms)."
  def chest_ms, do: @chest_ms

  @doc "Path XP an Explorer gets for uncovering a discovery of `tier`."
  def path_xp(tier), do: Map.get(@path_xp, tier, 0)

  @doc "Is `path` (a character's active path) the Explorer?"
  def explorer?(path), do: path == @explorer

  @doc "How long an uncovered indicator stays spent for the player who uncovered it (ms)."
  def spent_ms, do: @spent_ms

  @doc """
  Is the indicator `unit_id` spent for a player at `now`? `uncovered` is the zone's record of what the
  player uncovered, `%{unit_id => expires_at}` (ms, on `now`'s clock), kept by their character: a
  logout or a trip to another zone does not renew an indicator. While spent it is out of their view
  and their presses on it cast nothing.
  """
  def uncovered?(uncovered, unit_id, now), do: left_ms(uncovered, unit_id, now) > 0

  @doc "ms until the indicator `unit_id` is no longer spent for the player (0: it is not)."
  def left_ms(uncovered, unit_id, now), do: max(Map.get(uncovered || %{}, unit_id, now) - now, 0)

  @doc """
  The player's record with the indicators `unit_ids` (one, or those of a spot) uncovered at `now`; the
  expired entries are dropped.
  """
  def uncover(uncovered, unit_ids, now) do
    left = for({id, at} <- uncovered || %{}, at > now, into: %{}, do: {id, at})
    unit_ids |> List.wrap() |> Enum.reduce(left, &Map.put(&2, &1, now + @spent_ms))
  end

  @doc """
  The zone's record of uncovered indicators, `%{player_guid => %{unit_id => expires_at}}`, without
  what is no longer spent at `now`: a player whose hours are all up, gone since or not, has no place
  in it.
  """
  def prune(by_player, now) do
    for {guid, uncovered} <- by_player || %{},
        spent = for({id, at} <- uncovered, at > now, into: %{}, do: {id, at}),
        spent != %{},
        into: %{},
        do: {guid, spent}
  end

  @doc "The loot profile of a tier's stash for a player of `level`."
  @spec profile(1..4, pos_integer()) :: Profile.t()
  def profile(tier, level) do
    difficulty = if tier == 1, do: @challenger, else: @superior
    {rank, group} = Profile.rank_group(difficulty)
    weight = Profile.weight(difficulty)
    level = max(level || 1, 1)

    %Profile{
      creature_id: stash(level),
      name: "Discovery Stash",
      level: level,
      difficulty_id: difficulty,
      rank: rank,
      group: group,
      tier: Profile.tier(rank, group),
      weight: weight,
      family: "humanoid",
      body: "humanoid"
    }
  end

  @doc "The stash's drops for a player of `level`, `looter` being `Loot.Roller.looter/1` or a class id."
  @spec roll(1..4, pos_integer(), BezgelorData.Loot.looter()) :: [map()]
  def roll(tier, level, looter) do
    Roller.roll(profile(tier, level), config: Config.get(), classes: List.wrap(looter))
  end
end
