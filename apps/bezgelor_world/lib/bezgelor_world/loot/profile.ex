defmodule BezgelorWorld.Loot.Profile do
  @moduledoc """
  What a creature is, for loot: its family and body type (from its model,
  `BezgelorData.Loot`), level, Creature2Difficulty (rank and group size, the
  credits weight `clusterContributionValueDifficulty`), the rank tier
  (`BezgelorWorld.Loot.Config`) and whether the first attacker tags it. `place` is
  where it is killed (`BezgelorWorld.Loot.Place`), which caps its gear's item level. `dungeon` is the
  world of the dungeon whose own items it gives each player in place of world gear
  (`BezgelorData.DungeonLoot`), nil for every other creature. `adventure` is the
  world of the veteran adventure it is a fight of (`Place.adventure_fight/3`), nil for every other creature.

  ## Difficulty rows

  Creature2Difficulty has 24 rows: six ranks (Fodder, Minion, Grunt,
  Challenger, Superior, Prime; `rankValue` -3..2) for each group size (solo,
  group 5, raid 20, raid 40; `groupValue` 0/5/20/40), in that order: rank =
  (id - 1) rem 6, group = (id - 1) div 6.

  ## Tagging (the client's `Unit:IsSoftKill`)

  The client decides whether a creature is "soft kill" (open tagging: anyone
  who fights it gets credit, and nameplates don't grey out) in FUN_14045bd30:
  hard-tagged when its difficulty is above GameFormula 957 (6, the solo
  ranks) or flagged; soft otherwise. So solo-rank creatures share their loot
  with every contributor, and group and raid creatures belong to whoever
  tagged them first. (The flag bit and a creation-type check the client also
  makes come from a creature struct whose source table isn't identified; they
  aren't modelled.)
  """

  alias BezgelorData.Loot
  alias BezgelorData.Store

  @ranks ~w(fodder minion grunt challenger superior prime)a
  @groups ~w(solo group raid20 raid40)a

  defstruct creature_id: nil,
            name: nil,
            level: 1,
            difficulty_id: 0,
            rank: nil,
            group: nil,
            tier: nil,
            weight: 0.0,
            family: nil,
            body: nil,
            hard_tag: false,
            place: :world,
            dungeon: nil,
            adventure: nil

  @type t :: %__MODULE__{}

  @doc "The profile of `creature_id` at `level`; nil for an unknown creature."
  @spec for_creature(non_neg_integer() | nil, pos_integer(), map()) :: t() | nil
  def for_creature(creature_id, level, config \\ %{})
  def for_creature(nil, _level, _config), do: nil

  def for_creature(creature_id, level, config) do
    case Store.get(:creatures, creature_id) do
      {:ok, creature} ->
        difficulty_id = Map.get(creature, :difficulty_id) || 0
        {rank, group} = rank_group(difficulty_id)
        family = Loot.family_for_model(Map.get(creature, :model_info_id)) || fallback_family(creature, rank)

        body =
          cond do
            family == "humanoid" -> "humanoid"
            family -> get_in(Loot.family(family) || %{}, [:body])
            true -> nil
          end

        %__MODULE__{
          creature_id: creature_id,
          name: name(creature),
          level: max(level || 1, 1),
          difficulty_id: difficulty_id,
          rank: rank,
          group: group,
          tier: tier(rank, group),
          weight: weight(difficulty_id),
          family: family,
          body: body,
          hard_tag: difficulty_id > Map.get(config, :soft_kill_max_difficulty, 6)
        }

      _ ->
        nil
    end
  end

  # Designed: a ranked creature whose Creature2 row names no model (model_info_id 0: the Torine
  # sisters of the Sanctuary of the Swordmaiden, Shallaos, Rayna, Selene, Torian, Moldjaw, the
  # swordmaidens) is a humanoid for loot, so that dungeon bosses and trash drop something;
  # objects (no rank) still drop nothing. docs/design/designed-values.md ("Loot").
  defp fallback_family(creature, rank) when rank != nil do
    if Map.get(creature, :model_info_id) in [nil, 0], do: "humanoid"
  end

  defp fallback_family(_creature, _rank), do: nil

  @doc "`{rank, group}` of a Creature2Difficulty id, `{nil, nil}` for 0 or unknown."
  @spec rank_group(non_neg_integer()) :: {atom() | nil, atom() | nil}
  def rank_group(id) when is_integer(id) and id in 1..24,
    do: {Enum.at(@ranks, rem(id - 1, 6)), Enum.at(@groups, div(id - 1, 6))}

  def rank_group(_id), do: {nil, nil}

  @doc "The loot tier of a rank and group size (see `BezgelorWorld.Loot.Config`)."
  @spec tier(atom() | nil, atom() | nil) :: atom() | nil
  def tier(nil, _group), do: nil
  def tier(rank, :solo) when rank in [:fodder, :minion], do: :minor
  def tier(rank, :solo) when rank in [:grunt, :challenger], do: :standard
  def tier(:superior, :solo), do: :elite
  def tier(:prime, :solo), do: :prime
  def tier(:prime, :group), do: :group_boss
  def tier(:superior, :group), do: :group_elite
  def tier(_rank, :group), do: :group_trash
  def tier(:prime, _raid), do: :raid_boss
  def tier(_rank, _raid), do: :raid_trash

  @doc "Does the creature drop anything at all (a known family and a difficulty)?"
  @spec lootable?(t() | nil) :: boolean()
  def lootable?(%__MODULE__{family: family, tier: tier}) when is_binary(family) and tier != nil, do: true
  def lootable?(_profile), do: false

  @doc "The cluster contribution weight of a Creature2Difficulty id (0.0 when unknown)."
  def weight(difficulty_id) do
    case Store.get(:creature_difficulties, difficulty_id) do
      {:ok, d} -> Map.get(d, :clusterContributionValueDifficulty) || 0.0
      _ -> 0.0
    end
  end

  defp name(creature) do
    case BezgelorData.get_text(Map.get(creature, :name_text_id) || 0) do
      {:ok, name} -> name
      _ -> nil
    end
  end
end
