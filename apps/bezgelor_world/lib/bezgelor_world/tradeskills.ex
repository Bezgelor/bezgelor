defmodule BezgelorWorld.Tradeskills do
  @moduledoc """
  Tradeskills: learning at a trainer, tiers and XP, schematics, and what the
  client is told about them. NexusForever has none of this; the design is from
  the client (`docs/research/2026-10-11-crafting.md`): the rules are in
  `BezgelorWorld.Tradeskills.Rules` (pure), the rows in `BezgelorDb.Tradeskills`.

  The database is the source of truth: every operation loads what it needs,
  writes, and returns the server packets for the caller to send (a handler in
  the player's connection process, or the zone for a harvest). One character's
  operations run in its connection process or its zone, so they don't race;
  crafts also lock the character row (`BezgelorWorld.Crafting`).

  What the client is sent:

    * ServerProfessionsLoad at world entry: every tradeskill (XP, active,
      talents), the schematics it was taught or discovered (auto-learned ones
      are added by the client itself from the tier), the discovered variants'
      grid centres and the relearn cooldown in seconds;
    * ServerProfessionUpdate after XP or a learn/drop (the client shows the
      floaters, fires `TradeSkills_Learned` and learns the auto-learn
      schematics of a new tier itself);
    * ServerSchematicAddLearned when a schematic is taught or discovered;
    * ServerTradeskillRelearnCooldown when a swap starts the cooldown.
  """

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.Tradeskills.{Modifiers, Rules}
  alias Bezgelor.Events

  require Logger

  @currency_credits 1
  @currency_vouchers 4

  # -- reads -----------------------------------------------------------------------

  @doc "A character's tradeskills (`Rules.tradeskill()` entries)."
  @spec list(integer()) :: [Rules.tradeskill()]
  def list(character_id), do: Db.list_tradeskills(character_id)

  @doc "`%{tradeskill_id => tier}` of a character's active tradeskills."
  @spec tiers(integer()) :: %{non_neg_integer() => non_neg_integer()}
  def tiers(character_id), do: character_id |> list() |> Rules.tiers()

  @doc "Seconds left on the relearn cooldown (0 when none)."
  @spec cooldown_remaining(integer(), DateTime.t()) :: non_neg_integer()
  def cooldown_remaining(character_id, now \\ DateTime.utc_now()) do
    character_id |> Db.crafting_state() |> remaining(now)
  end

  defp remaining(%{relearn_cooldown_until: nil}, _now), do: 0
  defp remaining(%{relearn_cooldown_until: until}, now), do: max(DateTime.diff(until, now, :second), 0)

  @doc """
  Does the character know a schematic: taught or discovered (stored, learned),
  or auto-learned at its tradeskill's current tier?
  """
  @spec knows?(integer(), map() | non_neg_integer()) :: boolean()
  def knows?(character_id, %{} = schematic), do: knows?(list(character_id), Db.list_schematics(character_id), schematic)
  def knows?(character_id, schematic_id), do: knows?(character_id, Data.schematic(schematic_id) || %{id: schematic_id, tradeSkillId: 0})

  @doc "As `knows?/2`, from loaded tradeskills and stored schematics."
  def knows?(tradeskills, stored, %{id: id, tradeSkillId: ts} = schematic) do
    tier = Rules.known_tier(tradeskills, ts)

    cond do
      tier == 0 -> false
      Enum.any?(stored, &(&1.schematic_id == id and &1.learned)) -> true
      Data.auto_learn?(schematic) and schematic.tier <= tier -> true
      true -> false
    end
  end

  # -- world entry -------------------------------------------------------------------

  @doc """
  At world entry: give the character the tradeskills its level brings (cooking,
  farming at 10, runecrafting at 15; `Rules.granted/1`) if it lacks them, and
  return ServerProfessionsLoad.
  """
  @spec enter_world(integer(), pos_integer()) :: [struct()]
  def enter_world(character_id, level) do
    give_granted(character_id, level)

    [professions_load(character_id), modifiers_packet(character_id)]
  rescue
    error ->
      Logger.error("[Tradeskill] ProfessionsLoad for character #{character_id} failed: #{Exception.message(error)}")
      []
  end

  @doc """
  A character reached `level` in play (from `old_level`): give what that level
  brings. Returns a ServerProfessionUpdate for each tradeskill given.
  """
  @spec level_up(integer(), pos_integer(), pos_integer()) :: [struct()]
  def level_up(character_id, old_level, level) do
    if Rules.granted(level) == Rules.granted(old_level) do
      []
    else
      for t <- give_granted(character_id, level), do: %P.ServerProfessionUpdate{profession: Rules.profession(t)}
    end
  rescue
    error ->
      Logger.error("[Tradeskill] level #{level} grant for character #{character_id} failed: #{Exception.message(error)}")
      []
  end

  # Stores the tradeskills the level brings that the character lacks, and returns them.
  defp give_granted(character_id, level) do
    missing = character_id |> list() |> Rules.missing_granted(level)

    for t <- missing do
      Db.put_tradeskill(character_id, t.tradeskill_id, Map.take(t, [:xp, :active]))
    end

    # The tracker may have started (and read the tiers) before these were granted.
    if missing != [], do: refresh_tiers(character_id)

    missing
  end

  @doc "ServerProfessionsLoad for a character."
  @spec professions_load(integer()) :: struct()
  def professions_load(character_id) do
    tradeskills = list(character_id)
    stored = Db.list_schematics(character_id)
    learned = Enum.filter(stored, & &1.learned)

    # LearnedSchematicDiscoveredFlags: a bitset of u32 words parallel to the
    # learned list, bit i set when learned schematic i is a discovered variant.
    flags =
      learned
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {s, i}, acc ->
        if s.discovery_x != nil,
          do: Map.update(acc, div(i, 32), Bitwise.bsl(1, rem(i, 32)), &Bitwise.bor(&1, Bitwise.bsl(1, rem(i, 32)))),
          else: acc
      end)

    words = if learned == [], do: 0, else: div(length(learned) - 1, 32) + 1

    %P.ServerProfessionsLoad{
      professions: Enum.map(tradeskills, &Rules.profession/1),
      learned: Enum.map(learned, & &1.schematic_id),
      discovered: for(s <- learned, s.discovery_x != nil, do: {s.schematic_id, s.discovery_x, s.discovery_y}),
      discovered_flags: for(w <- 0..(words - 1)//1, do: Map.get(flags, w, 0)),
      relearn_cooldown: cooldown_remaining(character_id)
    }
  end

  # -- bonuses ---------------------------------------------------------------------

  @doc """
  The effects of a character's tradeskill bonuses (`Modifiers.entry()`): the
  talents picked in its active tradeskills and the bonuses its completed
  achievements grant.
  """
  @spec modifiers(integer()) :: [Modifiers.entry()]
  def modifiers(character_id) do
    granting = MapSet.new(Data.achievement_bonus_rows(), & &1.achievementId)

    completed =
      for a <- BezgelorDb.Achievements.list(character_id),
          a.date_completed != nil,
          MapSet.member?(granting, a.achievement_id),
          do: a.achievement_id

    character_id |> list() |> Modifiers.for_tradeskills(completed)
  end

  @doc "ServerProfessionModifiers for a character's bonuses."
  @spec modifiers_packet(integer()) :: struct()
  def modifiers_packet(character_id) do
    %P.ServerProfessionModifiers{modifiers: character_id |> modifiers() |> Modifiers.wire()}
  end

  # -- learning ----------------------------------------------------------------------

  @doc """
  ClientTradeskillLearn: learn `learn_id`, dropping `drop_id` (0 for none).
  `character` is `%{id, name, level}`; below `Rules.learn_level/0` it is refused
  (`:level_too_low`). Returns `{:ok, packets}` or `{:error, reason}`.
  """
  @spec learn(map(), non_neg_integer(), non_neg_integer()) :: {:ok, [struct()]} | {:error, atom()}
  def learn(%{id: cid} = character, learn_id, drop_id) do
    tradeskills = list(cid)
    state = Db.crafting_state(cid)

    ctx = %{
      cooldown_remaining_s: remaining(state, DateTime.utc_now()),
      relearn_count: state.relearn_count,
      credits: BezgelorDb.Inventory.get_currency(cid, :gold),
      level: character[:level]
    }

    with {:ok, result} <- Rules.learn(tradeskills, learn_id, drop_id, ctx),
         {:ok, currency_packets} <- pay(cid, result.cost) do
      Db.put_tradeskill(cid, learn_id, Map.take(result.learned, [:xp, :active, :talent_points, :talents]))

      cooldown_packets =
        if result.dropped do
          Db.put_tradeskill(cid, drop_id, %{active: false})
          until = if result.cooldown_s > 0, do: DateTime.add(DateTime.utc_now(), result.cooldown_s, :second)
          Db.put_relearn_cooldown(cid, until, state.relearn_count + 1)
          Events.emit(:tradeskill_dropped, %{character_id: cid, tradeskill_id: drop_id})
          [%P.ServerTradeskillRelearnCooldown{cooldown: result.cooldown_s}]
        else
          []
        end

      Events.emit(:tradeskill_learned, %{
        character_id: cid,
        tradeskill_id: learn_id,
        dropped_tradeskill_id: if(result.dropped, do: drop_id),
        cost: result.cost,
        relearn: result.relearn
      })

      :telemetry.execute([:bezgelor, :tradeskill, :learned], %{count: 1, cost: result.cost}, %{tradeskill_id: learn_id, swap: result.swap})

      Logger.info(
        "[Tradeskill] #{character[:name] || cid} learned #{Data.name(learn_id)}" <>
          if(result.dropped, do: ", dropping #{Data.name(drop_id)} (cost #{result.cost}, cooldown #{result.cooldown_s}s)", else: ""),
        character_id: cid
      )

      updates =
        for t <- result.tradeskills, t.tradeskill_id in [learn_id, drop_id],
            do: %P.ServerProfessionUpdate{profession: Rules.profession(t)}

      # "You became a Weaponsmith" and the tiers it already has (achievement type 37)
      publish_tiers(cid, learn_id, 1, Rules.tier(learn_id, result.learned.xp))

      # The Novice tool of a gathering tradeskill (BezgelorWorld.Harvest.StarterTools)
      tool_packets = BezgelorWorld.Harvest.StarterTools.grant(cid, learn_id)

      {:ok, currency_packets ++ updates ++ cooldown_packets ++ tool_packets}
    else
      {:error, reason} = error ->
        Logger.warning("[Tradeskill] #{character[:name] || cid} can't learn #{learn_id} (drop #{drop_id}): #{reason}", character_id: cid)
        Events.emit(:tradeskill_refused, %{character_id: cid, reason: reason, tradeskill_id: learn_id})
        error
    end
  end

  @doc """
  Teach a tradeskill without a trainer or a fee (a quest reward, Quest2RewardType_GrantTradeskill).
  `character` is `%{id, name}`. It takes a free slot; a character with both primary
  slots taken is refused (`:max_tradeskills`: the quest cannot choose which to drop),
  and so is one that already has it (`:already_known`), which callers treat as nothing to do.
  Returns `{:ok, packets}` (ServerProfessionUpdate and the novice tool) or `{:error, reason}`.
  """
  @spec grant(map(), non_neg_integer(), atom()) :: {:ok, [struct()]} | {:error, atom()}
  def grant(%{id: cid} = character, tradeskill_id, source) do
    case Rules.learn(list(cid), tradeskill_id, 0, %{credits: 0}) do
      {:ok, result} ->
        Db.put_tradeskill(cid, tradeskill_id, Map.take(result.learned, [:xp, :active, :talent_points, :talents]))
        refresh_tiers(cid)

        Events.emit(:tradeskill_learned, %{
          character_id: cid,
          tradeskill_id: tradeskill_id,
          dropped_tradeskill_id: nil,
          cost: 0,
          relearn: result.relearn,
          source: source
        })

        :telemetry.execute([:bezgelor, :tradeskill, :granted], %{count: 1}, %{tradeskill_id: tradeskill_id, source: source})
        Logger.info("[Tradeskill] #{character[:name] || cid} was taught #{Data.name(tradeskill_id)} (#{source})", character_id: cid)

        publish_tiers(cid, tradeskill_id, 1, Rules.tier(tradeskill_id, result.learned.xp))

        update = %P.ServerProfessionUpdate{profession: Rules.profession(result.learned)}
        {:ok, [update | BezgelorWorld.Harvest.StarterTools.grant(cid, tradeskill_id)]}

      {:error, reason} = error ->
        Logger.warning(
          "[Tradeskill] #{character[:name] || cid} not taught #{Data.name(tradeskill_id)} (#{source}): #{reason}",
          character_id: cid
        )

        error
    end
  end

  # Pay in credits (:gold, CurrencyType 1) or crafting vouchers (CurrencyType 4).
  defp pay(cid, cost, reason \\ :tradeskill_relearn, field \\ :gold, currency_type \\ @currency_credits)
  defp pay(_cid, 0, _reason, _field, _type), do: {:ok, []}

  defp pay(cid, cost, reason, field, currency_type) do
    case BezgelorDb.Inventory.modify_currency(cid, field, -cost) do
      {:ok, currency} ->
        balance = Map.fetch!(currency, field)
        BezgelorWorld.EconomyEvents.currency(cid, currency_type, -cost, balance, reason)
        {:ok, [ServerCombatReward.currency(currency_type, balance)]}

      {:error, :insufficient_funds} ->
        {:error, :insufficient_funds}

      {:error, _} ->
        {:error, :payment_failed}
    end
  end

  # -- XP --------------------------------------------------------------------------

  @doc """
  Give `amount` XP to a known, active tradeskill. `source` is `:craft`,
  `:fail` or `:harvest`. Returns `{gained, packets}` (ServerProfessionUpdate
  when it changed).
  """
  @spec award_xp(integer(), non_neg_integer(), non_neg_integer(), atom()) :: {non_neg_integer(), [struct()]}
  def award_xp(_cid, _ts, amount, _source) when amount <= 0, do: {0, []}

  def award_xp(cid, tradeskill_id, amount, source) do
    case Enum.find(list(cid), &(&1.tradeskill_id == tradeskill_id and &1.active)) do
      nil ->
        {0, []}

      entry ->
        {entry, gained, old_tier, new_tier} = Rules.add_xp(entry, amount)

        if gained > 0 do
          Db.put_tradeskill(cid, tradeskill_id, %{xp: entry.xp})
          Events.emit(:tradeskill_xp_gained, %{character_id: cid, tradeskill_id: tradeskill_id, amount: gained, source: source})
          :telemetry.execute([:bezgelor, :tradeskill, :xp], %{amount: gained}, %{tradeskill_id: tradeskill_id, source: source})

          if new_tier > old_tier do
            publish_tiers(cid, tradeskill_id, old_tier + 1, new_tier)
            Events.emit(:tradeskill_tier_reached, %{character_id: cid, tradeskill_id: tradeskill_id, tier: new_tier, xp: entry.xp})
            Logger.info("[Tradeskill] Character #{cid} reached #{Data.name(tradeskill_id)} tier #{new_tier}", character_id: cid)
          end

          {gained, [%P.ServerProfessionUpdate{profession: Rules.profession(entry)}]}
        else
          {0, []}
        end
    end
  end

  @doc """
  Tell the client of XP a zone has given (the `packets` of `award_xp/4`). A tier it reached may give a
  talent point, which the tracker stores and tells: so the tracker tells the XP too, after that.
  Without one, `send` gets the packets.
  """
  @spec tell_xp(integer(), non_neg_integer() | nil, [struct()], (struct() -> term())) :: :ok
  def tell_xp(cid, tradeskill_id, packets, send) do
    if packets != [] and BezgelorWorld.Progress.whereis(cid) != nil,
      do: BezgelorWorld.Progress.publish(cid, {:tradeskill_changed, tradeskill_id}),
      else: Enum.each(packets, send)
  end

  @doc "ServerProfessionUpdate for a tradeskill as it is stored now; none when the character lacks it."
  @spec update_packets(integer(), non_neg_integer()) :: [struct()]
  def update_packets(cid, tradeskill_id) do
    for %{tradeskill_id: ^tradeskill_id} = t <- list(cid),
        do: %P.ServerProfessionUpdate{profession: Rules.profession(t)}
  end

  # Tiers reached go to the progression feed (TradeskillTier ids), and the character's tiers to its
  # player facts (`refresh_tiers/1`).
  defp publish_tiers(cid, tradeskill_id, from, to) do
    for tier <- Data.tiers(tradeskill_id), tier.tier >= from and tier.tier <= to,
        do: BezgelorWorld.Progress.publish(cid, {:tradeskill_tier, tier.id})

    refresh_tiers(cid)
  end

  @doc """
  Hand the character's tradeskill tiers (`tiers/1`) to its progression tracker. It keeps them in
  its player facts (`BezgelorWorld.Progress.PlayerCache`) for the Prerequisite type 19 checks, and counts
  every tier they reach as a TradeskillTier reached (achievement type 37), so a tier the character
  already holds completes its achievement (`BezgelorWorld.Progress.Engine`). A quest
  accept reads them there. "Beginner Tailor Materials" (10296, Tailor Wildspring in Thayd) needs
  Tailor tier 1 (prerequisite 8860, TradeskillTier 66). Before this ran at world entry and after a
  tradeskill was learned, granted or gained a tier, the facts held no tiers (only a salvage sent
  them), so the accept was refused and the materials never came.
  """
  @spec refresh_tiers(integer()) :: :ok
  def refresh_tiers(cid), do: BezgelorWorld.Progress.publish(cid, {:tradeskill_tiers, tiers(cid)})

  # -- talents ---------------------------------------------------------------------

  @doc """
  ClientTradeskillPickTalent: `{:ok, packets}` (ServerProfessionUpdate) or
  `{:error, reason}`. `tier` counts from 0, as the message does.
  """
  @spec pick_talent(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) :: {:ok, [struct()]} | {:error, atom()}
  def pick_talent(%{id: cid}, tradeskill_id, tier, bonus_id) do
    with %{} = entry <- Enum.find(list(cid), &(&1.tradeskill_id == tradeskill_id)) || {:error, :not_known},
         {:ok, entry} <- Rules.pick_talent(entry, tier, bonus_id) do
      Db.put_tradeskill(cid, tradeskill_id, %{talents: entry.talents})
      Logger.info("[Tradeskill] Character #{cid} picked talent #{bonus_id} in tier #{tier} of #{Data.name(tradeskill_id)}", character_id: cid)
      :telemetry.execute([:bezgelor, :tradeskill, :talent], %{count: 1}, %{tradeskill_id: tradeskill_id})
      Events.emit(:tradeskill_talent_picked, %{character_id: cid, tradeskill_id: tradeskill_id, bonus_id: bonus_id})
      {:ok, [%P.ServerProfessionUpdate{profession: Rules.profession(entry)}, modifiers_packet(cid)]}
    else
      {:error, reason} = error ->
        Logger.warning("[Tradeskill] Character #{cid} talent #{bonus_id} in tier #{tier} of #{tradeskill_id} refused: #{reason}", character_id: cid)
        Events.emit(:tradeskill_refused, %{character_id: cid, reason: reason, tradeskill_id: tradeskill_id})
        error
    end
  end

  @doc """
  ClientTradeskillResetTalents: `{:ok, packets}` or `{:error, reason}`. A reset
  costs the highest picked tier's `respecCost` in **crafting vouchers** (the
  client's work order text: "crafting vouchers are used to reset tradeskill
  talents"; work orders give them).
  """
  @spec reset_talents(map(), non_neg_integer()) :: {:ok, [struct()]} | {:error, atom()}
  def reset_talents(%{id: cid}, tradeskill_id) do
    with %{} = entry <- Enum.find(list(cid), &(&1.tradeskill_id == tradeskill_id)) || {:error, :not_known},
         {:ok, entry, cost} <- Rules.reset_talents(entry, BezgelorDb.Inventory.get_currency(cid, :crafting_vouchers)),
         {:ok, currency_packets} <- pay(cid, cost, :tradeskill_respec, :crafting_vouchers, @currency_vouchers) do
      Db.put_tradeskill(cid, tradeskill_id, %{talents: []})
      Logger.info("[Tradeskill] Character #{cid} reset #{Data.name(tradeskill_id)} talents (#{cost} vouchers)", character_id: cid)
      Events.emit(:tradeskill_talents_reset, %{character_id: cid, tradeskill_id: tradeskill_id, cost: cost})
      {:ok, currency_packets ++ [%P.ServerProfessionUpdate{profession: Rules.profession(entry)}, modifiers_packet(cid)]}
    else
      {:error, reason} = error ->
        Logger.warning("[Tradeskill] Character #{cid} talent reset in #{tradeskill_id} refused: #{reason}", character_id: cid)
        Events.emit(:tradeskill_refused, %{character_id: cid, reason: reason, tradeskill_id: tradeskill_id})
        error
    end
  end

  @doc """
  A tradeskill achievement completed (the progression feed's effect): its
  TradeskillAchievementReward talent points go to its tradeskill and its
  schematics are taught. Returns the packets for the client.
  """
  @spec achievement_reward(integer(), non_neg_integer()) :: [struct()]
  def achievement_reward(cid, achievement_id) do
    case Data.achievement_reward(achievement_id) do
      nil ->
        []

      reward ->
        points_packets =
          with ts when is_integer(ts) <- reward.tradeskill_id,
               true <- reward.talent_points > 0,
               %{} = entry <- Enum.find(list(cid), &(&1.tradeskill_id == ts)) do
            entry = %{entry | talent_points: entry.talent_points + reward.talent_points}
            Db.put_tradeskill(cid, ts, %{talent_points: entry.talent_points})
            Logger.info("[Tradeskill] Character #{cid} earned #{reward.talent_points} #{Data.name(ts)} talent point(s)", character_id: cid)
            [%P.ServerProfessionUpdate{profession: Rules.profession(entry)}]
          else
            _ -> []
          end

        schematic_packets =
          Enum.flat_map(reward.schematics, fn s ->
            case teach_schematic(cid, s, :achievement) do
              {:ok, packets} -> packets
              _ -> []
            end
          end)

        points_packets ++ schematic_packets
    end
  rescue
    error ->
      Logger.error("[Tradeskill] Achievement #{achievement_id} reward for #{cid} failed: #{Exception.message(error)}")
      []
  end

  # -- schematics ------------------------------------------------------------------

  @doc """
  Teach a character a schematic (a GiveSchematic spell, a discovery, an
  admin). Returns the packets (ServerSchematicAddLearned when it is new).
  """
  @spec teach_schematic(integer(), non_neg_integer(), atom()) :: {:ok, [struct()]} | {:error, atom()}
  def teach_schematic(cid, schematic_id, how) do
    case Data.schematic(schematic_id) do
      nil ->
        {:error, :unknown_schematic}

      %{tradeSkillId: ts} ->
        if Db.learn_schematic(cid, schematic_id, ts) do
          {x, y} = discovery_of(cid, schematic_id)
          Events.emit(:tradeskill_schematic_learned, %{character_id: cid, schematic_id: schematic_id, tradeskill_id: ts, how: how})
          # "learned every schematic of ..." achievements (type 44)
          BezgelorWorld.Progress.publish(cid, {:schematic_learned, schematic_id})
          Logger.info("[Tradeskill] Character #{cid} learned schematic #{schematic_id} (#{how})", character_id: cid)
          {:ok, [%P.ServerSchematicAddLearned{tradeskill_id: ts, schematic_id: schematic_id, discovery_x: x || 0.0, discovery_y: y || 0.0}]}
        else
          {:ok, []}
        end
    end
  end

  defp discovery_of(cid, schematic_id) do
    case Enum.find(Db.list_schematics(cid), &(&1.schematic_id == schematic_id)) do
      %{discovery_x: x, discovery_y: y} -> {x, y}
      nil -> {nil, nil}
    end
  end

  # -- admin -----------------------------------------------------------------------

  @doc "Admin: set a tradeskill's XP (and make it known). Returns the profession entry."
  @spec admin_set_xp(integer(), non_neg_integer(), non_neg_integer()) :: :ok | {:error, atom()}
  def admin_set_xp(cid, tradeskill_id, xp) do
    if Data.tradeskill(tradeskill_id) do
      xp = min(max(xp, 0), max(Rules.max_xp(tradeskill_id), 0))
      Db.put_tradeskill(cid, tradeskill_id, %{xp: xp, active: true})
      refresh_tiers(cid)
    else
      {:error, :unknown_tradeskill}
    end
  end

  @doc "Admin: clear the relearn cooldown."
  def admin_clear_cooldown(cid) do
    state = Db.crafting_state(cid)
    Db.put_relearn_cooldown(cid, nil, state.relearn_count)
  end
end
