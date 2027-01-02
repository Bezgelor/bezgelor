defmodule BezgelorWorld.Tradeskills.Modifiers do
  @moduledoc """
  What a character's tradeskill bonuses do (TradeskillBonus rows), pure.

  The bonuses a character has come from three places: the talents it picked in
  the tech tree (`character_tradeskills.talents`, active tradeskills only), the
  bonus rows an achievement grants (`TradeskillBonus.achievementId`, completed
  achievements), and nothing else: the 100 remaining rows (specialisations
  from the pre-revamp circuit system) are not granted by any table we have.

  Each row has up to three effects (`BezgelorData.Tradeskills.bonus_entries/1`):
  a type (`tradeskillBonusEnum`, the index of the client's tradeskill
  property), the tradeskill, a secondary and a tertiary object, a float and an
  integer value. They are sent to the client (ServerProfessionModifiers: the
  client's circuit and grid previews read the same properties) and applied by
  the server in `BezgelorWorld.Crafting`.

  ## Types and what they do

  Labels: **reference** (the row's tooltip text and how the client's code uses
  the property), **derived** (reading across several rows), **guess** (little
  evidence; check in the client).

  | Type | Effect | Combine | Basis |
  |---|---|---|---|
  | 1 | circuit: mismatch penalty reduced by value/100 | sum | reference (client `FUN_1405a3e60`, `FUN_140591d80`) |
  | 2 | circuit: maximum failure chance + value/100 (int) | sum | reference (client) |
  | 3 | circuit: charge range + 1 step per point | sum | reference (client) |
  | 4 | summon a personal station | - | not applied (spell driven) |
  | 5 | XP from a successful craft x value (output type in secondary, 0 = any) | product | reference (tooltip) |
  | 6 | material of type `material_type_id` costs `value` less per craft (output type in secondary) | sum | reference (tooltip, client); a material saved whole is not needed |
  | 8 | circuit: failure chance reduced by value/100 | sum | reference (client) |
  | 9 | circuit: charge precision, one step finer per point | sum | reference (client) |
  | 10 | output count x value (output type in secondary) | product | reference (tooltip); rounded to nearest (guess) |
  | 11 | chance `value` that a craft costs no material of type `material_type_id` (0 = every material) | independent chances | derived from "chance to return ingredients" / "reduce omni-plasm costs to zero" |
  | 12 | circuit: socket group `item_type_id` never appears | set | reference (tooltip, client `GetAvailableProperties` groups) |
  | 13 | maker's mark on crafted items | any | reference; recorded on the item (`circuit.maker`), no known wire field shows it |
  | 14 | grid: additives on axis `material_type_id` (0 = all) cost x value | product | derived; the expected cost is applied as a chance to keep the additive (guess) |
  | 15 | grid: additives on that axis move the cursor x value | product | derived |
  | 16 | grid: x value below 1 shrinks the spread of additives on that axis; above 1 grows the targets on that axis | product | derived; the rows disagree on the direction, so the sign of value - 1 decides (guess) |
  | 17 | grid: all targets x value | product | reference (tooltip) |
  | 20 | grid: discoverable targets x value | product | reference (tooltip) |
  | 21 | circuit: Assault/Support split granularity, one doubling per point | sum | reference (client) |
  | 26 | grid: one more additive slot | sum | reference (tooltip) |
  | 27, 28 | additional cooking ingredients / catalyst | - | not applied (the grid has one catalyst) |
  | 55-65 | pre-revamp microchip system (overcharge costs, chip values) | - | 55, 57, 58 feed the circuit rules; the rest are not applied |

  Types 1, 2, 3, 8, 9, 12, 21, 55, 57, 58 are read by `BezgelorWorld.Crafting.Circuit`.
  """

  alias BezgelorData.Tradeskills, as: Data

  @type entry :: %{
          bonus_id: non_neg_integer(),
          type: non_neg_integer(),
          tradeskill_id: non_neg_integer(),
          item_type_id: non_neg_integer(),
          material_type_id: non_neg_integer(),
          value: float(),
          int: integer()
        }

  @doc """
  The bonus ids a character has: the picked talents of its active tradeskills
  (`tradeskills`: `Rules.tradeskill()` entries) and the achievement-granted
  bonuses of `completed` achievement ids. A talent picked in two tiers is there
  twice, and its effects add up: the client's ServerProfessionModifiers handler
  (`FUN_14079e250`) adds a repeated modifier's value to the one it holds.
  """
  @spec bonus_ids([map()], Enumerable.t()) :: [non_neg_integer()]
  def bonus_ids(tradeskills, completed \\ []) do
    picked = for t <- tradeskills, t.active, id <- t.talents, id != 0, do: id
    granted = for id <- completed, bonus <- Data.achievement_bonuses(id), do: bonus
    picked ++ Enum.uniq(granted)
  end

  @doc "The effects of a list of bonus ids."
  @spec entries([non_neg_integer()]) :: [entry()]
  def entries(bonus_ids), do: Enum.flat_map(bonus_ids, &Data.bonus_entries/1)

  @doc "The effects a character has (see `bonus_ids/2`)."
  @spec for_tradeskills([map()], Enumerable.t()) :: [entry()]
  def for_tradeskills(tradeskills, completed \\ []), do: tradeskills |> bonus_ids(completed) |> entries()

  # -- queries ------------------------------------------------------------------------

  @doc """
  The entries of `type` that apply: for `tradeskill_id` (or every tradeskill,
  object 0), and for the given `:item_type` (secondary object, 0 matches
  everything), `:material_type` (tertiary) when those options are given.
  """
  @spec select([entry()], non_neg_integer(), non_neg_integer(), keyword()) :: [entry()]
  def select(entries, type, tradeskill_id, opts \\ []) do
    Enum.filter(entries, fn e ->
      e.type == type and e.tradeskill_id in [0, tradeskill_id] and
        matches?(e.item_type_id, Keyword.get(opts, :item_type, :any)) and
        matches?(e.material_type_id, Keyword.get(opts, :material_type, :any))
    end)
  end

  defp matches?(_object, :any), do: true
  defp matches?(0, _wanted), do: true
  defp matches?(object, wanted), do: object == wanted

  @doc "Product of the values of the matching entries (1.0 for none)."
  @spec product([entry()], non_neg_integer(), non_neg_integer(), keyword()) :: float()
  def product(entries, type, tradeskill_id, opts \\ []) do
    entries |> select(type, tradeskill_id, opts) |> Enum.reduce(1.0, &(&1.value * &2))
  end

  @doc "Sum of the values of the matching entries (0.0 for none)."
  @spec sum([entry()], non_neg_integer(), non_neg_integer(), keyword()) :: float()
  def sum(entries, type, tradeskill_id, opts \\ []) do
    entries |> select(type, tradeskill_id, opts) |> Enum.reduce(0.0, &(&1.value + &2))
  end

  @doc "Sum of the integer values of the matching entries."
  @spec sum_int([entry()], non_neg_integer(), non_neg_integer(), keyword()) :: integer()
  def sum_int(entries, type, tradeskill_id, opts \\ []) do
    entries |> select(type, tradeskill_id, opts) |> Enum.reduce(0, &(&1.int + &2))
  end

  @doc "Does any matching entry of `type` exist?"
  @spec any?([entry()], non_neg_integer(), non_neg_integer(), keyword()) :: boolean()
  def any?(entries, type, tradeskill_id, opts \\ []), do: select(entries, type, tradeskill_id, opts) != []

  # -- crafting rules --------------------------------------------------------------------

  @doc """
  Experience multiplier for a successful craft (type 5), for an output of
  `item_type_id`. A failed craft uses type 65.
  """
  @spec xp_multiplier([entry()], non_neg_integer(), non_neg_integer(), :pass | :fail) :: float()
  def xp_multiplier(entries, tradeskill_id, item_type_id, :pass), do: product(entries, 5, tradeskill_id, item_type: item_type_id)
  def xp_multiplier(entries, tradeskill_id, item_type_id, :fail), do: product(entries, 65, tradeskill_id, item_type: item_type_id)

  @doc "XP after the multiplier, rounded to the nearest whole point."
  @spec scale_xp(non_neg_integer(), float()) :: non_neg_integer()
  def scale_xp(xp, multiplier), do: round(xp * multiplier)

  @doc """
  Output count after the type 10 multiplier (rounded to the nearest, never
  below the base count).
  """
  @spec output_count([entry()], non_neg_integer(), non_neg_integer(), pos_integer()) :: pos_integer()
  def output_count(entries, tradeskill_id, item_type_id, base) do
    max(base, round(base * product(entries, 10, tradeskill_id, item_type: item_type_id)))
  end

  @doc """
  The materials of one craft after the type 6 reductions: each `{item_id, n}`
  loses the sum of the matching reductions, and one whose reduction reaches its
  count is not needed at all (the client's CraftItem, 0x1405a1970, skips it).
  `material_type` maps an item id to its Item2Type id.
  """
  @spec reduce_materials([{non_neg_integer(), pos_integer()}], [entry()], non_neg_integer(), non_neg_integer(), (non_neg_integer() -> non_neg_integer())) ::
          [{non_neg_integer(), pos_integer()}]
  def reduce_materials(materials, entries, tradeskill_id, item_type_id, material_type) do
    for {item, n} <- materials,
        cut =
          entries
          |> sum(6, tradeskill_id, item_type: item_type_id, material_type: material_type.(item))
          |> trunc(),
        cut < n,
        do: {item, n - cut}
  end

  @doc """
  Which of a craft's materials are free this time (type 11): for each matching
  entry a roll of `value` (`rand` returns a float in [0, 1)); a hit frees every
  material of the entry's type (0: all of them). Returns the freed item ids.
  """
  @spec free_materials([{non_neg_integer(), pos_integer()}], [entry()], non_neg_integer(), non_neg_integer(), (non_neg_integer() -> non_neg_integer()), (-> float())) ::
          [non_neg_integer()]
  def free_materials(materials, entries, tradeskill_id, item_type_id, material_type, rand) do
    entries
    |> select(11, tradeskill_id, item_type: item_type_id)
    |> Enum.filter(&(rand.() < &1.value))
    |> Enum.flat_map(fn e ->
      for {item, _n} <- materials, e.material_type_id in [0, material_type.(item)], do: item
    end)
    |> Enum.uniq()
  end

  # -- grid rules ---------------------------------------------------------------------------

  @doc """
  The grid axis (1 east, 2 north, 3 west, 4 south: the client's
  `ktHitZoneToAxisId`; cooking: Spicy, Savory, Sour, Sweet) a vector lies on,
  by its dominant component; 0 at the centre.
  """
  @spec axis({number(), number()}) :: 0..4
  def axis({x, y}) when x == 0 and y == 0, do: 0
  def axis({x, y}) when abs(x) >= abs(y), do: if(x > 0, do: 1, else: 3)
  def axis({_x, y}), do: if(y > 0, do: 2, else: 4)

  @doc "The potency multiplier (type 15) for an additive on `axis`."
  def additive_potency(entries, tradeskill_id, axis), do: product(entries, 15, tradeskill_id, material_type: axis)

  @doc "Spread multiplier (type 16 below 1) for an additive on `axis`."
  def additive_spread(entries, tradeskill_id, axis) do
    entries |> select(16, tradeskill_id, material_type: axis) |> Enum.filter(&(&1.value < 1.0)) |> Enum.reduce(1.0, &(&1.value * &2))
  end

  @doc "Probability the additive on `axis` is actually used up (type 14: the cost multiplier)."
  def additive_cost(entries, tradeskill_id, axis), do: min(product(entries, 14, tradeskill_id, material_type: axis), 1.0)

  @doc """
  Radius multiplier of a variant target at `axis` (0 = off the axes): type 17
  (all targets), type 16 above 1 on its axis, and type 20 for a discoverable
  one.
  """
  def target_radius(entries, tradeskill_id, axis, discoverable?) do
    larger = entries |> select(16, tradeskill_id, material_type: axis) |> Enum.filter(&(&1.value > 1.0)) |> Enum.reduce(1.0, &(&1.value * &2))
    base = product(entries, 17, tradeskill_id) * larger
    if discoverable?, do: base * product(entries, 20, tradeskill_id), else: base
  end

  @doc "Extra additive slots (type 26)."
  def extra_additives(entries, tradeskill_id), do: entries |> sum(26, tradeskill_id) |> trunc()

  # -- the wire ------------------------------------------------------------------------------

  @doc """
  The entries as ServerProfessionModifiers modifiers
  (`%{type, tradeskill_id, item_type_id, item_material_id, coefficient,
  fixed_value}`).
  """
  @spec wire([entry()]) :: [map()]
  def wire(entries) do
    for e <- entries do
      %{
        type: e.type,
        tradeskill_id: e.tradeskill_id,
        item_type_id: e.item_type_id,
        item_material_id: e.material_type_id,
        coefficient: e.value,
        fixed_value: max(e.int, 0)
      }
    end
  end
end
