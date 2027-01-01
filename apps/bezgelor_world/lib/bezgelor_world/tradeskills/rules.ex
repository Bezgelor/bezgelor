defmodule BezgelorWorld.Tradeskills.Rules do
  @moduledoc """
  The tradeskill rules, pure (no process, no database): learning and swapping
  at a trainer, tiers and XP, and the profession entries the client is sent.

  A character's tradeskills are a list of `%{tradeskill_id, xp, active,
  talent_points, talents}`.

  ## Learning (client and designed)

    * At most **two primary tradeskills** are active (`TradeskillTrainer.lua`
      `knMaxTradeskills = 2`; it counts the active non-hobby tradeskills).
    * Tradeskills open at level 10 (`learn_level/0`; the client's "learn
      tradeskills at level 10" texts).
    * Hobbies (Tradeskill.flags 0x1: cooking, farming) and auto-learned
      tradeskills (0x10: runecrafting, farming) are not trained: a character
      is given them (`granted/1`): Farming at level 10 and Runecrafting at 15
      (the client's Tradeskill descriptions), Cooking from level 1 (designed:
      the client names no level and retail had it from a cooking trainer).
      Fishing (a hobby with no schematics or XP in the client tables; never
      released) is not granted. What a character already has is never taken.
    * Learning while fewer than two are active is free. At two, the client
      offers a **swap** (`CraftingLib.LearnTradeskill(id, dropped)`): the
      dropped tradeskill turns inactive and **keeps its XP**; relearning a
      tradeskill brings its progress back.
    * A swap costs `TradeskillTier.relearnCost` of the tier the incoming
      tradeskill has reached (0 at tier 1, up to 2,500,000 copper at tier 6;
      `CraftingLib.GetRelearnCost`), and starts the **relearn cooldown**
      (designed: 24 hours, sent as seconds remaining in
      ServerTradeskillRelearnCooldown). A character's first swap has no
      cooldown (designed, after retail accounts that the first switch was free).
  """

  alias BezgelorData.Tradeskills, as: Data

  @max_primary 2
  @relearn_cooldown_s 86_400
  # The level at which a tradeskill can be learned.
  @learn_level 10
  # Hobby and auto-learned tradeskills (not Fishing, 19) and the level that gives each.
  @granted [{2, 1}, {20, 10}, {22, 15}]

  @type tradeskill :: %{
          tradeskill_id: non_neg_integer(),
          xp: non_neg_integer(),
          active: boolean(),
          talent_points: non_neg_integer(),
          talents: [non_neg_integer()]
        }

  @doc "How many primary tradeskills may be active (2)."
  def max_primary, do: @max_primary

  @doc "The relearn cooldown after a swap, in seconds (designed: 24 hours)."
  def relearn_cooldown_s, do: @relearn_cooldown_s

  @doc "The level from which tradeskills can be learned (10)."
  def learn_level, do: @learn_level

  @doc "The tradeskills a character of `level` is given: cooking, farming (10), runecrafting (15)."
  def granted(level), do: for({id, from} <- @granted, level >= from, do: id)

  @doc "Is the tradeskill a primary one (not a hobby, not auto-learned)?"
  def primary?(id), do: not (Data.hobby?(id) or Data.always_known?(id))

  @doc "The active primary tradeskills."
  @spec active_primary([tradeskill()]) :: [tradeskill()]
  def active_primary(tradeskills), do: Enum.filter(tradeskills, &(&1.active and primary?(&1.tradeskill_id)))

  @doc "A tradeskill's tier from its XP (0 when unknown or the tradeskill has no tiers)."
  @spec tier(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def tier(tradeskill_id, xp) do
    case Data.tier_for_xp(tradeskill_id, xp) do
      %{tier: tier} -> tier
      nil -> 0
    end
  end

  @doc "The tier of a character's tradeskill, 0 when unknown or inactive."
  @spec known_tier([tradeskill()], non_neg_integer()) :: non_neg_integer()
  def known_tier(tradeskills, tradeskill_id) do
    case Enum.find(tradeskills, &(&1.tradeskill_id == tradeskill_id and &1.active)) do
      nil -> 0
      t -> tier(tradeskill_id, t.xp)
    end
  end

  @doc "`%{tradeskill_id => tier}` of the active tradeskills (for prerequisites)."
  @spec tiers([tradeskill()]) :: %{non_neg_integer() => non_neg_integer()}
  def tiers(tradeskills), do: for(t <- tradeskills, t.active, into: %{}, do: {t.tradeskill_id, tier(t.tradeskill_id, t.xp)})

  @doc """
  Decide a ClientTradeskillLearn: learn `learn_id`, dropping `drop_id` (0
  for none). `ctx` is `%{cooldown_remaining_s, relearn_count, credits,
  level}`; without a level (a quest teaching a tradeskill) none is asked for.

  Returns `{:ok, %{tradeskills, learned, dropped, cost, cooldown_s, relearn}}`
  (the new list, the tradeskill now active, the one dropped or nil, the
  credits to take, the cooldown to start in seconds or 0, whether the learned
  one had progress) or `{:error, reason}`.
  """
  @spec learn([tradeskill()], non_neg_integer(), non_neg_integer(), map()) :: {:ok, map()} | {:error, atom()}
  def learn(tradeskills, learn_id, drop_id, ctx) do
    existing = Enum.find(tradeskills, &(&1.tradeskill_id == learn_id))
    active = active_primary(tradeskills)

    cond do
      Data.tradeskill(learn_id) == nil -> {:error, :unknown_tradeskill}
      not primary?(learn_id) -> {:error, :not_trainable}
      is_integer(ctx[:level]) and ctx.level < @learn_level -> {:error, :level_too_low}
      existing && existing.active -> {:error, :already_known}
      drop_id == 0 and length(active) >= @max_primary -> {:error, :max_tradeskills}
      drop_id != 0 and not Enum.any?(active, &(&1.tradeskill_id == drop_id)) -> {:error, :invalid_drop}
      drop_id != 0 and Map.get(ctx, :cooldown_remaining_s, 0) > 0 -> {:error, :relearn_cooldown}
      true -> do_learn(tradeskills, existing, learn_id, drop_id, ctx)
    end
  end

  defp do_learn(tradeskills, existing, learn_id, drop_id, ctx) do
    xp = if existing, do: existing.xp, else: 0
    swap? = drop_id != 0
    cost = if swap?, do: relearn_cost(learn_id, xp), else: 0

    if cost > Map.get(ctx, :credits, 0) do
      {:error, :insufficient_funds}
    else
      learned = (existing || new(learn_id)) |> Map.put(:active, true)

      tradeskills =
        tradeskills
        |> Enum.reject(&(&1.tradeskill_id == learn_id))
        |> Enum.map(fn t -> if t.tradeskill_id == drop_id, do: %{t | active: false}, else: t end)
        |> Kernel.++([learned])
        |> Enum.sort_by(& &1.tradeskill_id)

      cooldown = if swap? and Map.get(ctx, :relearn_count, 0) > 0, do: @relearn_cooldown_s, else: 0

      {:ok,
       %{
         tradeskills: tradeskills,
         learned: learned,
         dropped: if(swap?, do: Enum.find(tradeskills, &(&1.tradeskill_id == drop_id))),
         cost: cost,
         cooldown_s: cooldown,
         swap: swap?,
         relearn: existing != nil
       }}
    end
  end

  @doc "A new tradeskill entry (XP 0, active)."
  def new(tradeskill_id), do: %{tradeskill_id: tradeskill_id, xp: 0, active: true, talent_points: 0, talents: []}

  @doc "Credits to (re)learn a tradeskill with `xp` in a swap: its tier's relearnCost (CraftingLib.GetRelearnCost)."
  @spec relearn_cost(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def relearn_cost(tradeskill_id, xp) do
    case Data.tier_for_xp(tradeskill_id, xp) do
      %{relearnCost: cost} -> cost
      nil -> 0
    end
  end

  @doc """
  The tradeskills a character of `level` is given and lacks (to add as new
  entries at world entry or a level up); ones it has are left alone.
  """
  @spec missing_granted([tradeskill()], pos_integer()) :: [tradeskill()]
  def missing_granted(tradeskills, level) do
    have = MapSet.new(tradeskills, & &1.tradeskill_id)
    for id <- granted(level), Data.tradeskill(id) != nil, not MapSet.member?(have, id), do: new(id)
  end

  # -- XP ------------------------------------------------------------------------

  @doc """
  The most XP a tradeskill holds: its last tier's requiredXp (designed cap, so
  the client's progress bar stops at the top tier).
  """
  @spec max_xp(non_neg_integer()) :: non_neg_integer()
  def max_xp(tradeskill_id) do
    case Data.tiers(tradeskill_id) do
      [] -> 0
      tiers -> tiers |> Enum.map(& &1.requiredXp) |> Enum.max()
    end
  end

  @doc """
  Add `amount` XP to a tradeskill entry, capped at `max_xp/1`: `{entry,
  gained, old_tier, new_tier}`.
  """
  @spec add_xp(tradeskill(), non_neg_integer()) :: {tradeskill(), non_neg_integer(), non_neg_integer(), non_neg_integer()}
  def add_xp(%{tradeskill_id: id, xp: xp} = entry, amount) do
    new_xp = min(xp + max(amount, 0), max(max_xp(id), xp))
    {%{entry | xp: new_xp}, new_xp - xp, tier(id, xp), tier(id, new_xp)}
  end

  @doc """
  XP for crafting a schematic (TradeskillTier of the schematic's tier and
  tradeskill): `craftXp` on success, `failXp` on a miss. Crafting below one's
  tier earns that lower tier's (smaller) XP; tier-0 schematics give tier 1's.
  """
  @spec craft_xp(map(), :pass | :fail) :: non_neg_integer()
  def craft_xp(%{tradeSkillId: ts, tier: tier}, result) do
    case Data.tier(ts, max(tier, 1)) do
      nil -> 0
      row when result == :fail -> row.failXp
      row -> row.craftXp
    end
  end

  @doc "XP for gathering a node of `tier` of a gathering tradeskill: that tier's craftXp (equal to its learn, first-craft and quest XP in the client tables)."
  @spec harvest_xp(non_neg_integer() | nil, non_neg_integer() | nil) :: non_neg_integer()
  def harvest_xp(nil, _tier), do: 0

  def harvest_xp(tradeskill_id, tier) do
    case Data.tier(tradeskill_id, tier || 1) do
      nil -> 0
      row -> row.craftXp
    end
  end

  # -- talents (the tech tree) ----------------------------------------------------

  @doc """
  ClientTradeskillPickTalent: pick TradeskillBonus `bonus_id` in talent tier
  `tier`, the client's number for it, counted from 0 in
  `BezgelorData.Tradeskills.talent_tiers/1` order. The tier must offer the
  bonus. The tier can't be told from the bonus: the four circuit tradeskills
  offer seven of theirs in two or three tiers each, a separate pick in every one.
  A tier unlocks when the tradeskill's talent points reach its
  `pointsToUnlock` (points are not spent, as the client's
  TradeskillTalents.lua compares them); one pick per tier, changed only by a
  reset. Returns `{:ok, entry}` or `{:error, reason}`.
  """
  @spec pick_talent(tradeskill(), non_neg_integer(), non_neg_integer()) :: {:ok, tradeskill()} | {:error, atom()}
  def pick_talent(%{tradeskill_id: ts} = entry, tier, bonus_id) do
    tiers = Data.talent_tiers(ts)
    row = Enum.at(tiers, tier)

    if row != nil and bonus_id in Data.tier_bonuses(row) do
      talents = pad(Map.get(entry, :talents, []), length(tiers))

      cond do
        not entry.active -> {:error, :not_active}
        Map.get(entry, :talent_points, 0) < row.pointsToUnlock -> {:error, :not_enough_points}
        Enum.at(talents, tier) != 0 -> {:error, :tier_already_picked}
        true -> {:ok, %{entry | talents: List.replace_at(talents, tier, bonus_id)}}
      end
    else
      {:error, :unknown_talent}
    end
  end

  @doc """
  ClientTradeskillResetTalents: clear every pick. Costs the `respecCost` of the
  highest talent tier picked (designed reading of
  `CraftingLib.GetTradeskillTalentRespecCost`); nothing to reset is refused.
  `{:ok, entry, cost}` or `{:error, reason}`.
  """
  @spec reset_talents(tradeskill(), non_neg_integer()) :: {:ok, tradeskill(), non_neg_integer()} | {:error, atom()}
  def reset_talents(%{tradeskill_id: ts} = entry, credits) do
    talents = Map.get(entry, :talents, [])
    tiers = Data.talent_tiers(ts)

    picked =
      for {bonus, i} <- Enum.with_index(talents), bonus != 0, tier = Enum.at(tiers, i), tier != nil, do: tier

    cost = picked |> Enum.map(& &1.respecCost) |> Enum.max(fn -> 0 end)

    cond do
      picked == [] -> {:error, :nothing_to_reset}
      cost > credits -> {:error, :insufficient_funds}
      true -> {:ok, %{entry | talents: []}, cost}
    end
  end

  defp pad(list, n), do: list |> Enum.concat(List.duplicate(0, n)) |> Enum.take(max(n, length(list)))

  # -- packets -------------------------------------------------------------------

  @doc "The profession map ServerProfessionsLoad / ServerProfessionUpdate carry for an entry."
  @spec profession(tradeskill()) :: map()
  def profession(t) do
    %{
      tradeskill_id: t.tradeskill_id,
      xp: t.xp,
      active: t.active,
      proficiency_flags: 0,
      talent_points: Map.get(t, :talent_points, 0),
      talents: Map.get(t, :talents, [])
    }
  end
end
