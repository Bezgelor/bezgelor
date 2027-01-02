defmodule BezgelorWorld.Housing.Buffs do
  @moduledoc """
  The buffs a residence's decor gives to the people in the residence (pure).

  HousingDecorInfo.`spell4IdInteriorBuff` names a Spell4 for 506 decor. They
  are 15 spells in five categories (Comfort, Lighting, Aroma, Ambience, Pride)
  and three sizes (Small, Medium, Large; "Housing Decor - Tier 1"), each with
  one effect of type 109, **RestedXpDecorBonus**, whose data is a float: 0.2,
  0.4 and 0.6. So the interior buff is a *rested bonus*: at home, a character's
  rested experience builds faster the better the decor. "Interior" is the column's
  name only: a recording of the live game from December 2016
  (https://www.youtube.com/watch?v=5ncio6YInD8, 2:07, 4:43 and 4:57) has the
  buffs of decor placed outside, on a player standing outside, the moment it is placed.

  Designed (no client table gives the rates; docs/design/designed-values.md,
  "Housing"):

    * every placed decor counts (the tables don't say which decor is "inside");
      the spells of the placed decor are taken once each;
    * per category only the best spell counts (and is the buff a player gets), so the five categories add up
      to at most 5 x 0.6 = 3.0;
    * in the residence a character's rested pool grows at the offline rate
      (`BezgelorProtocol.RestedXp`: 5% of the level's experience span per hour)
      times `1 + bonus`.

  There are no plug buffs to apply: HousingPlugItem's provided and
  prerequisite resources (`housingResourceIdProvided00..04`, `...Prerequisite..`)
  are 0 on every row, and the 6 HousingResource rows (Water, Feed, Fertilizer,
  Power, Shadow, Style) belong to no plug.
  """

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store

  @rested_xp_decor_bonus 109
  @no_spell 0xFFFF_FFFF

  @doc "The interior buff spells of a residence's placed decor (distinct, sorted)."
  @spec interior_spells(map()) :: [non_neg_integer()]
  def interior_spells(%{decor: decor}) do
    # Interior wallpaper (type 3) holds a HousingWallpaperInfo id, not a decor row.
    for {_id, %{decor_type: type, decor_info_id: info_id}} <- decor,
        type not in [0, 3],
        %{spell4IdInteriorBuff: spell} <- [Data.decor(info_id)],
        is_integer(spell) and spell > 0 and spell != @no_spell,
        value(spell) > 0,
        uniq: true,
        do: spell
  end

  def interior_spells(_), do: []

  @doc "The best spell of each category (sorted): the buffs a player has. The three of a category share a Spell4StackGroup of one."
  @spec best([non_neg_integer()]) :: [non_neg_integer()]
  def best(spells) do
    spells
    |> Enum.group_by(&category/1)
    |> Enum.map(fn {_category, spells} -> Enum.max_by(spells, &value/1) end)
    |> Enum.sort()
  end

  @doc "The rested bonus (0.0 and up) of a set of interior spells: the best of each category, added."
  @spec rested_bonus([non_neg_integer()]) :: float()
  def rested_bonus(spells), do: spells |> best() |> Enum.map(&value/1) |> Enum.sum()

  @doc "A buff spell's category (\"Comfort\", ...) from its description (\"Comfort - Small - Housing Decor - Tier 1\")."
  @spec category(non_neg_integer()) :: String.t()
  def category(spell) do
    case BezgelorData.get_spell(spell) do
      {:ok, %{description: text}} when is_binary(text) -> text |> String.split(" - ") |> hd()
      _ -> "spell #{spell}"
    end
  end

  @doc "The RestedXpDecorBonus value of a spell (the float of its effect 109), 0.0 without one."
  @spec value(non_neg_integer()) :: float()
  def value(spell) do
    for effect <- Store.get_spell4_effects(spell),
        Map.get(effect, :effectType, 0) == @rested_xp_decor_bonus,
        reduce: 0.0 do
      acc -> acc + float(Map.get(effect, :dataBits00, 0))
    end
  end

  defp float(bits) when is_integer(bits) do
    <<f::float-32>> = <<bits::unsigned-32>>
    f
  end
end
