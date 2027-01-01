defmodule BezgelorWorld.Crafting.Circuit do
  @moduledoc """
  Circuit-board crafting (Weaponsmith, Armorer, Outfitter, Tailor), pure.

  NexusForever has no crafting. The rules here are the client's own, read from
  its decompiled circuit code and Lua (`docs/research/2026-10-11-crafting.md`,
  section 9): the Crafting addon sends the player's choices
  (ClientCraftingComplexCraft) and previews the result with native code that
  reads GameFormula rows 1229, 1246, 1247 and 1253, the output item's
  ItemStat/ItemBudget rows and the tradeskill bonuses; the server repeats the
  same arithmetic so what the client previews is what it gets.

  ## What the client's circuit window is

  The output item's `ItemStat` row has up to five stat slots. A slot of type 4
  (UnlockedGroup) is a **socket**: the player picks which unit property it
  gives. The server picks each socket's **crafting group** at the start of a
  craft (Air 1, Water 2, Earth 3, Fire 4, Logic 5, Life 6, Fusion 7; the
  allowed ones are the bits of the slot's `data`) and sends them in
  ServerCraftingCurrentCraft.GlyphData (a low byte, then 3 bits per socket). A
  property belongs to a group by `UnitProperty2.itemCraftingGroupFlagBitMask`;
  a property from another group is a **mismatch** (the budget it uses is
  raised by the mismatch penalty). Each socket also takes a **charge** (a signed
  number of steps, up and down): a stat's share of the item's budget goes up
  or down. An **Assault/Support split** moves the item's power between the two
  ratings. A **power core** is required (not for universal schematics); its
  quality lowers the failure chance.

  ## The arithmetic (reference unless marked)

    * `ratio_i` = `ItemBudget.budgets[i]` / sum of the slots' budgets.
    * Charge increment = `max(1, 32 >> precision)` (GameFormula 1229 int 0;
      precision = tradeskill bonus type 9); charge cap = `min(512, 128 + 32 x
      range)` (1229 ints 1-3; range = type 3); a socket's charge is limited to
      cap / increment steps either way.
    * Charge multiplier `m = max(1/512, 1 + clamp(steps x increment, -cap, cap) / 512)`
      (1229 int 1 x float 0 = 512).
    * Mismatch penalty = `max(0.05, 0.25 - type 1 / 100)` (1246 floats 0, 3).
    * Crafted budget `C = sum(ratio_i x m_i x (1 + penalty if mismatched))`;
      expected budget `B = sum(ratio_i)` = 1.
    * Failure chance = `0` below `C/B < 1.1` (GameFormula 1253), else `clamp(
      (C/B - 1) x 5 x core x (1 - type 8 / 100), 0, 1) x type 58` where `core
      = 1 - 0.05 x (quality - 2)` for a power core of quality 3 or better
      (1247), else 1.
    * Failure cap = `min(0.8, 0.3 + type 2 / 100) x (1 - type 8 / 100) x type 58`
      (1246 floats 1, 2). The craft is valid when the chance does not exceed
      the cap (a universal schematic accepts no chance at all).
    * Assault/Support: `ratio = delta / 2^granularity` (granularity = type 21)
      must lie in [0, 1]; the item's support power is `(2 ratio - 1) x |Item2
      support power|`.

  Derived from the code but unverified in the client (labelled in the
  research doc): the denominator of `C/B`, the effect of the item's
  `required level` and the exact meaning of the first byte of GlyphData.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Tradeskills.Modifiers

  @max_slots 5
  @choice 4
  @fusion 7
  @power_core_types [206, 390, 527]

  # UnitProperty2.flags
  @prop_budgeted 0x4
  @prop_craftable 0x200

  # GameFormula rows read by the client's circuit code (0x4cd, 0x4de, 0x4df, 0x4e5)
  @f_charge 1229
  @f_fail 1246
  @f_core 1247
  @f_free 1253

  @type info :: %{
          item_id: non_neg_integer(),
          type_id: non_neg_integer(),
          power_level: non_neg_integer(),
          stat: map(),
          budget: map(),
          support_cap: float()
        }

  # -- item info ------------------------------------------------------------------------

  @doc "What the circuit rules need of a schematic's output item, or nil when it is not a circuit item."
  @spec item(non_neg_integer()) :: info() | nil
  def item(item_id) do
    with {:ok, item} <- Store.get(:items, item_id),
         {:ok, stat} <- Store.get(:item_stats, Map.get(item, :stat_id, 0)),
         {:ok, budget} <- Store.get(:item_budgets, Map.get(item, :budget_id, 0)),
         true <- @choice in stat.types do
      %{
        item_id: item_id,
        type_id: item.type_id,
        power_level: item.power_level || 0,
        stat: stat,
        budget: budget,
        support_cap: abs(support_power(item_id))
      }
    else
      _ -> nil
    end
  end

  defp support_power(item_id) do
    case Store.get(:item_support_power, item_id) do
      {:ok, %{supportPowerPercentage: s}} -> s / 1
      _ -> 0.0
    end
  end

  @doc """
  The stat slots of an item (up to five, until the first empty one):
  `%{index, type, data, budget, ratio}`; `ratio` is the slot's share of the
  total budget.
  """
  @spec slots(info()) :: [map()]
  def slots(%{stat: stat, budget: budget}) do
    raw =
      [stat.types, stat.data, budget.budgets]
      |> Enum.zip()
      |> Enum.with_index()
      |> Enum.take_while(fn {{type, _, _}, _} -> type != 0 end)
      |> Enum.take(@max_slots)

    total = raw |> Enum.map(fn {{_, _, b}, _} -> b end) |> Enum.sum()

    for {{type, data, b}, i} <- raw do
      %{index: i, type: type, data: data, budget: b, ratio: if(total > 0, do: b / total, else: 0.0)}
    end
  end

  @doc "The sockets (slots the player fills)."
  @spec sockets([map()]) :: [map()]
  def sockets(slots), do: Enum.filter(slots, &(&1.type == @choice))

  # -- groups and properties --------------------------------------------------------------

  @doc "Crafting group names by index, for logs and the portal."
  def group_name(g), do: Enum.at(~w(none air water earth fire logic life fusion), g, "?")

  @doc """
  The crafting group (1-7) the server gives each socket for one craft: a
  random one of the slot's allowed groups, without the groups the character's
  talents removed (bonus type 12, group in the secondary object; kept if that
  would leave none). Returns five entries, 0 for a slot that is not a socket.
  `rand` returns a float in [0, 1).
  """
  @spec pick_groups(info(), [Modifiers.entry()], non_neg_integer(), (-> float())) :: [0..7]
  def pick_groups(info, mods, tradeskill_id, rand) do
    removed = mods |> Modifiers.select(12, tradeskill_id) |> Enum.map(& &1.item_type_id) |> Enum.reject(&(&1 == 0))
    slots = slots(info)

    Enum.map(0..(@max_slots - 1), fn i ->
      case Enum.at(slots, i) do
        %{type: @choice, data: mask} ->
          allowed = for g <- 1..@fusion, (mask &&& bsl(1, g - 1)) != 0, do: g
          kept = Enum.reject(allowed, &(&1 in removed))
          pool = if kept == [], do: allowed, else: kept
          if pool == [], do: 0, else: Enum.at(pool, min(trunc(rand.() * length(pool)), length(pool) - 1))

        _ ->
          0
      end
    end)
  end

  @doc "GlyphData for ServerCraftingCurrentCraft: a low byte of 1, then 3 bits per socket's group (client `FUN_1405e6830`)."
  @spec glyph_data([0..7]) :: non_neg_integer()
  def glyph_data(groups) do
    groups |> Enum.with_index() |> Enum.reduce(1, fn {g, i}, acc -> acc ||| bsl(g &&& 7, 8 + 3 * i) end)
  end

  @doc "The groups in a GlyphData value (inverse of `glyph_data/1`)."
  @spec groups_from_glyph_data(non_neg_integer()) :: [0..7]
  def groups_from_glyph_data(glyph), do: for(i <- 0..(@max_slots - 1), do: glyph >>> (8 + 3 * i) &&& 7)

  @doc "The flag mask a group index stands for (a socket's accepted properties); fusion accepts every group."
  @spec group_mask(0..7) :: non_neg_integer()
  def group_mask(0), do: 0
  def group_mask(@fusion), do: 0x7F
  def group_mask(g), do: bsl(1, g - 1)

  @doc """
  Can the unit property be chosen in a circuit? A budgeted, craftable property with a crafting
  group: the stats the client offers (WildStar64.exe `0x442a8d`) and those its item calculation
  takes from a socket (`0x40f120`), the same ten.
  """
  @spec craftable_property?(non_neg_integer()) :: boolean()
  def craftable_property?(property_id), do: property_in_group?(property_id, @fusion)

  @doc "Every craftable property id."
  @spec craftable_properties() :: [non_neg_integer()]
  def craftable_properties do
    for p <- Store.list(:unit_properties), craftable_property?(p.id), do: p.id
  end

  @doc """
  Does the property sit in the socket's group (client `FUN_14040f160`)? It
  needs both the budgeted and the craftable flag and a group in common.
  """
  @spec property_in_group?(non_neg_integer(), 0..7) :: boolean()
  def property_in_group?(property_id, group) do
    case Store.get(:unit_properties, property_id) do
      {:ok, p} ->
        (p.flags &&& (@prop_budgeted ||| @prop_craftable)) == (@prop_budgeted ||| @prop_craftable) and
          (Map.get(p, :itemCraftingGroupFlagBitMask, 0) &&& group_mask(group)) != 0

      _ ->
        false
    end
  end

  @doc "Is the item a power core (Item2Type 206, 390 or 527)?"
  @spec power_core?(non_neg_integer()) :: boolean()
  def power_core?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, %{type_id: t}} -> t in @power_core_types
      _ -> false
    end
  end

  @doc "A power core's item quality and power level: `{quality, power_level}`."
  @spec core_stats(non_neg_integer()) :: {non_neg_integer(), non_neg_integer()}
  def core_stats(item_id) do
    case Store.get(:items, item_id) do
      {:ok, i} -> {i.quality_id || 0, i.power_level || 0}
      _ -> {0, 0}
    end
  end

  # -- settings --------------------------------------------------------------------------

  @doc """
  The craft's settings (what the client lists as `tSettings`/`tResult` caps):
  charge increment, cap and maximum steps, the mismatch penalty, the failure
  cap, the Assault/Support granularity.
  """
  @spec settings(info(), [Modifiers.entry()], non_neg_integer()) :: map()
  def settings(info, mods, tradeskill_id) do
    f_charge = formula(@f_charge)
    f_fail = formula(@f_fail)
    sum = fn type -> mods |> Modifiers.sum(type, tradeskill_id, item_type: info.type_id) |> trunc() end
    f58 = Modifiers.product(mods, 58, tradeskill_id, item_type: info.type_id)

    inc = max(1, f_charge.dataint0 >>> sum.(9))
    cap = min(f_charge.dataint03, f_charge.dataint01 + f_charge.dataint02 * sum.(3))
    reduce = sum.(8) / 100
    fail_cap = min(f_fail.datafloat02, f_fail.datafloat01 + sum.(2) / 100) * (1 - reduce) * f58

    %{
      charge_increment: inc,
      charge_cap: cap,
      charge_max_steps: div(cap, inc),
      charge_scale: f_charge.dataint01 * f_charge.datafloat0,
      mismatch_penalty: max(f_fail.datafloat03, f_fail.datafloat0 - sum.(1) / 100),
      failure_reduction: reduce,
      failure_multiplier: f58,
      fail_cap: max(fail_cap, 0.0),
      apsp_granularity: sum.(21),
      apsp_max: bsl(1, sum.(21))
    }
  end

  @doc "A charge multiplier: `max(1/scale, 1 + clamp(steps x increment, -cap, cap) / scale)`."
  @spec charge_multiplier(integer(), map()) :: float()
  def charge_multiplier(steps, %{charge_increment: inc, charge_cap: cap, charge_scale: scale}) do
    amount = steps |> Kernel.*(inc) |> min(cap) |> max(-cap)
    max(1.0 / scale, 1.0 + amount / scale)
  end

  # -- evaluate --------------------------------------------------------------------------

  @doc """
  Evaluate a circuit craft. `spec`:

    * `:info`, `:mods`, `:tradeskill_id`;
    * `:groups` the sockets' groups (`pick_groups/4`, stored at the start);
    * `:props` the property chosen per slot (5 entries, 0 = none), `:charges`
      signed steps per slot, `:apsp` the Assault/Support delta;
    * `:core_quality` the power core's item quality (0 without one);
    * `:universal?` for a universal schematic (no core, no failure allowed).

  Returns `{:ok, result}` or `{:error, reason}` (`:bad_property`,
  `:charge_range`, `:apsp_range`, `:over_cap`). The result: `mults` (charge
  multiplier per slot), `mismatches`, `crafted`, `budget`, `fail_chance`,
  `fail_cap`, `support` (the item's Assault/Support value), `settings`.
  """
  @spec evaluate(map()) :: {:ok, map()} | {:error, atom()}
  def evaluate(%{info: info} = spec) do
    slots = slots(info)
    settings = settings(info, spec.mods, spec.tradeskill_id)
    props = pad(spec.props, @max_slots, 0)
    charges = pad(spec.charges, @max_slots, 0)
    groups = pad(spec.groups, @max_slots, 0)

    with :ok <- check_props(slots, props),
         :ok <- check_charges(slots, charges, settings),
         :ok <- check_apsp(spec.apsp, settings) do
      mults =
        Enum.map(slots, fn
          %{type: @choice, index: i} -> charge_multiplier(Enum.at(charges, i), settings)
          _ -> 1.0
        end)

      mismatches =
        Enum.map(slots, fn
          %{type: @choice, index: i} -> not property_in_group?(Enum.at(props, i), Enum.at(groups, i))
          _ -> false
        end)

      budget = slots |> Enum.map(& &1.ratio) |> Enum.sum()

      crafted =
        [slots, mults, mismatches]
        |> Enum.zip()
        |> Enum.map(fn {s, m, mis} -> s.ratio * m * (1.0 + if(mis, do: settings.mismatch_penalty, else: 0.0)) end)
        |> Enum.sum()

      chance = fail_chance(crafted, budget, spec.core_quality, settings)
      valid? = if spec[:universal?], do: chance == 0.0, else: chance <= settings.fail_cap

      if valid? do
        r = apsp_ratio(spec.apsp, settings)

        {:ok,
         %{
           mults: mults,
           mismatches: mismatches,
           crafted: crafted,
           budget: budget,
           fail_chance: chance,
           fail_cap: settings.fail_cap,
           support: (2 * r - 1) * info.support_cap,
           settings: settings
         }}
      else
        {:error, :over_cap}
      end
    end
  end

  defp pad(list, n, fill), do: Enum.take(list ++ List.duplicate(fill, n), n)

  defp check_props(slots, props) do
    chosen = for %{type: @choice, index: i} <- slots, do: Enum.at(props, i)

    cond do
      Enum.any?(chosen, &(&1 == 0 or not craftable_property?(&1))) -> {:error, :bad_property}
      length(Enum.uniq(chosen)) != length(chosen) -> {:error, :bad_property}
      true -> :ok
    end
  end

  defp check_charges(slots, charges, settings) do
    ok? = for(%{type: @choice, index: i} <- slots, do: abs(Enum.at(charges, i)) <= settings.charge_max_steps) |> Enum.all?()
    if ok?, do: :ok, else: {:error, :charge_range}
  end

  defp check_apsp(delta, settings), do: if(delta >= 0 and delta <= settings.apsp_max, do: :ok, else: {:error, :apsp_range})

  @doc "The Assault/Support ratio, 0 (all Assault) to 1 (all Support)."
  def apsp_ratio(delta, %{apsp_max: max}), do: delta / max

  @doc """
  The failure chance for a crafted/expected budget ratio (client `FUN_140592140`):
  zero below the free ratio, else grows by 5 per point over 1, scaled by the
  power core's quality and the character's reductions.
  """
  @spec fail_chance(float(), float(), non_neg_integer(), map()) :: float()
  def fail_chance(_crafted, budget, _quality, _settings) when budget <= 0, do: 0.0

  def fail_chance(crafted, budget, quality, settings) do
    f_fail = formula(@f_fail)
    f_free = formula(@f_free)
    ratio = crafted / budget

    if ratio < f_free.datafloat0 do
      0.0
    else
      raw = (ratio - 1.0) * f_fail.datafloat04 * core_factor(quality) * (1.0 - settings.failure_reduction)
      min(max(raw, 0.0), 1.0) * settings.failure_multiplier |> min(1.0) |> max(0.0)
    end
  end

  @doc "A power core's effect on the failure chance (GameFormula 1247): 5% less per quality step from good (3)."
  @spec core_factor(non_neg_integer()) :: float()
  def core_factor(quality) do
    f = formula(@f_core)
    if quality >= f.dataint0, do: 1.0 - f.datafloat0 * (quality - f.dataint0 + 1), else: 1.0
  end

  @doc "Does the roll fail the craft? `rand` returns a float in [0, 1)."
  @spec fails?(float(), (-> float())) :: boolean()
  def fails?(chance, rand), do: chance > 0.0 and rand.() < chance

  # -- the crafted item --------------------------------------------------------------------

  @doc """
  What a crafted item stores (`inventory_items.circuit`, string keys):
  `props`, `groups`, `charges`, `mults`, `apsp` (delta) and `apsp_max`,
  `core` (item id) and `level` (the core's power level, which the item takes),
  and the maker's name when a mark applies.
  """
  @spec crafted_data(map(), map(), keyword()) :: map()
  def crafted_data(spec, result, opts \\ []) do
    %{
      "props" => pad(spec.props, @max_slots, 0),
      "groups" => pad(spec.groups, @max_slots, 0),
      "charges" => pad(spec.charges, @max_slots, 0),
      "mults" => result.mults,
      "apsp" => spec.apsp,
      "apsp_max" => result.settings.apsp_max,
      "core" => Keyword.get(opts, :core, 0),
      "level" => Keyword.get(opts, :level, 0),
      "maker" => Keyword.get(opts, :maker)
    }
  end

  @doc """
  The stat budgets of a crafted item as `%{property => amount}` (what
  `BezgelorWorld.ItemProperties` multiplies by the item's power): each socket
  gives its chosen property its budget share times its charge multiplier.
  Fixed slots (type 1) keep theirs.
  """
  @spec stat_budgets(info(), map()) :: %{non_neg_integer() => float()}
  def stat_budgets(info, %{"props" => props, "mults" => mults}) do
    for %{index: i, type: type, data: data, budget: budget} <- slots(info), reduce: %{} do
      acc ->
        case type do
          @choice -> add_budget(acc, Enum.at(props, i), budget * (Enum.at(mults, i) || 1.0))
          1 -> add_budget(acc, data, budget)
          _ -> acc
        end
    end
  end

  defp add_budget(acc, property, _amount) when property in [nil, 0], do: acc
  defp add_budget(acc, property, amount), do: Map.update(acc, property, amount, &(&1 + amount))

  @doc "The item's Assault/Support power, `-1` (all Assault) to `1` (all Support) times the item's cap."
  @spec support(info(), map()) :: float()
  def support(info, %{"apsp" => delta} = data) do
    max = max(Map.get(data, "apsp_max", 1), 1)
    (2 * (delta / max) - 1) * info.support_cap
  end

  defp formula(id) do
    {:ok, f} = Store.get_game_formula(id)
    f
  end
end
