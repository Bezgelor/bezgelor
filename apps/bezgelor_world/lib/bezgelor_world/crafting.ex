defmodule BezgelorWorld.Crafting do
  @moduledoc """
  Crafting: work orders that turn materials into items, at a crafting station.
  NexusForever has none; the flow is the client's (decompiled
  `CraftingLib.CraftItem` / `CompleteCraft`, `docs/research/2026-10-11-crafting.md`):

  | Schematic | Client sends | Server |
  |---|---|---|
  | auto-craft (flag 0x8) or runecrafting | ClientCraftingCraftItemAutoCraft (spellcast id, station, schematic, count) after its cast | crafts `count` at once (`auto_craft/2`) |
  | coordinate tradeskill (flag 0x8 on the tradeskill) | ClientCraftingCraftItem (station, schematic, catalyst) | starts a grid craft and takes its materials and catalyst: the bag messages, ServerCraftingCurrentCraft (`start/2`) |
  | | ClientCraftingAdditive per additive (bought in the window) | moves the cursor, ServerCraftingCurrentCraft (`add_additive/2`) |
  | | ClientCraftingSimpleCraft (CompleteCraft) | crafts what the cursor landed on: ServerCraftingFinish (`complete/3`) |
  | circuit tradeskill (gear, flag 0x4) | ClientCraftingCraftItemAutoCraft with spellcast id 0 | starts a circuit craft (`start/2`) |
  | | ClientCraftingComplexCraft (CompleteCraft with the power core and charges) | evaluates the circuit (`Crafting.Circuit`), rolls the failure chance and crafts the item with the chosen properties or its fail output (`complete/3`) |
  | any | ClientCraftingAbandon | forgets the craft in progress |

  Every craft is one **work order**, atomic in Postgres: in one transaction
  (the character's row locked, so two crafts of one character never
  interleave) the materials (satchel first, then bags, then the bank) and the catalyst are
  taken, the additives paid for, the output is created, and the inventory,
  satchel and credits are written; when anything fails (missing material,
  full bags, too few credits) nothing changes. XP, the events and the logs
  follow the commit.

  **Additives are bought, not owned.** The coordinate window (CraftingGrid.lua)
  is an additive store: it lists `CraftingLib.GetAvailableAdditives` with each
  item's buy price, colours what the player cannot afford, and sends
  ClientCraftingAdditive for the one clicked, whether or not the player has
  it. The server charges the additive's buy price in credits (`Vendor.buy_price/1`,
  the client's `GetBuyPrice`) when the craft completes, for each additive the
  craft uses up (`used_additives/3`).

  The craft in progress is stored (`character_crafting_state.current_craft`),
  so it survives a relog (the client's CraftingResume asks to pick it up).
  """

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Repo
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.Crafting.{Circuit, Grid, Materials, QuestMaterials}
  alias BezgelorWorld.{EconomyEvents, Interaction, Inventory, SupplySatchel, Tradeskills}
  alias BezgelorWorld.Tradeskills.{Modifiers, Rules}
  alias Bezgelor.Events

  require Logger

  @max_count 100
  # CurrencyType 1
  @credits 1

  @typedoc "The player: `%{character: %{id, name}, session: session map}` (the session gives the zone and position for the station check)."
  @type ctx :: %{character: map(), session: map()}

  # -- auto-craft --------------------------------------------------------------------

  @doc """
  ClientCraftingCraftItemAutoCraft: an auto-craft schematic crafted `count`
  times, or (spellcast id 0, a circuit schematic) the start of a circuit craft.
  Returns `{:ok, packets}` or `{:error, reason}`.
  """
  @spec auto_craft(ctx(), map()) :: {:ok, [struct()]} | {:error, atom()}
  def auto_craft(ctx, %{schematic_id: schematic_id} = request) do
    schematic = Data.schematic(schematic_id)

    cond do
      schematic == nil ->
        refuse(ctx, schematic_id, :unknown_schematic)

      not (Data.auto_craft?(schematic) or schematic.tradeSkillId == Data.id(:runecrafting)) ->
        start(ctx, request)

      true ->
        count = request |> Map.get(:count, 1) |> max(1) |> min(@max_count)

        with :ok <- check(ctx, schematic, request.station_unit_id),
             :ok <- quest_materials(ctx, schematic, count) do
          work_order(ctx, %{schematic: schematic, base: schematic, count: count, extras: [], kind: :auto})
        else
          {:error, reason} -> refuse(ctx, schematic_id, reason)
        end
    end
  end

  defp quest_materials(%{character: %{id: cid}, session: session}, schematic, count) do
    if schematic.tradeSkillId == Data.id(:runecrafting) do
      told? = session[:quest_materials_warned] == cid

      case QuestMaterials.decide(cid, schematic, count, told?) do
        :ok -> :ok
        {:error, reason} -> {:error, reason}
        {:warn, reason} -> {:error, reason}
      end
    else
      :ok
    end
  end

  # -- start a grid or circuit craft ----------------------------------------------------

  @doc """
  Start a grid (coordinate) or circuit craft: checks the schematic, the
  station and the materials, stores the craft and returns
  ServerCraftingCurrentCraft. A grid craft's materials and catalyst are taken
  now (`spend_at_start/3`, with the bag messages before the craft); a circuit
  craft's when it completes. While a paid craft runs, a start of the same
  recipe hands it back and takes nothing; another recipe is refused
  (`:craft_in_progress`, designed). The materials it asks for are those the
  character's talents leave (`per_craft/2`), as the client's own check and the
  completion count them. What a refusal sends: `refused_start/2`.
  """
  @spec start(ctx(), map()) :: {:ok, [struct()]} | {:error, atom()}
  def start(%{character: %{id: cid}} = ctx, %{schematic_id: schematic_id} = request) do
    case Db.crafting_state(cid).current_craft do
      %{"paid" => true, "schematic_id" => ^schematic_id} = running -> {:ok, [current_packet(running)]}
      %{"paid" => true} -> refuse(ctx, schematic_id, :craft_in_progress)
      _ -> start_new(ctx, request)
    end
  end

  defp start_new(%{character: %{id: cid}} = ctx, %{schematic_id: schematic_id} = request) do
    schematic = Data.schematic(schematic_id)

    with %{} <- schematic || {:error, :unknown_schematic},
         false <- Data.variant?(schematic) && {:error, :variant},
         :ok <- check(ctx, schematic, request.station_unit_id),
         :ok <- materials_available(cid, Materials.needs(per_craft(ctx, schematic), 1)),
         :ok <- catalyst_ok(cid, schematic, Map.get(request, :catalyst_item_id, 0)) do
      kind = if Data.coordinate?(schematic.tradeSkillId), do: :grid, else: :circuit
      ensure_discoveries(cid, schematic)

      craft = %{
        "schematic_id" => schematic_id,
        "station_unit_id" => request.station_unit_id,
        "kind" => Atom.to_string(kind),
        "x" => 0.0,
        "y" => 0.0,
        "additives" => [],
        "catalyst_item_id" => Map.get(request, :catalyst_item_id, 0)
      }

      case begin_craft(ctx, kind, schematic, craft) do
        {:ok, craft, packets} ->
          Logger.info("[Crafting] #{ctx.character[:name] || cid} started a #{kind} craft of schematic #{schematic_id}", character_id: cid)
          :telemetry.execute([:bezgelor, :craft, :started], %{count: 1}, %{kind: kind, tradeskill_id: schematic.tradeSkillId})
          {:ok, packets ++ [current_packet(craft)]}

        {:error, reason} ->
          refuse(ctx, schematic_id, reason)
      end
    else
      {:error, reason} -> refuse(ctx, schematic_id, reason)
    end
  end

  @doc """
  The reply to a refused start. The client begins the craft on its own side as it sends the
  request (WildStar64 `0x1405a1970`, `0x1405e65f0`), with no crafting group for any socket, and
  its circuit window fails on such a craft (Crafting.lua:770). So it always gets the craft the
  server has: the one in progress, else none (an empty ServerCraftingCurrentCraft, as for an
  abandon), and the reason as a chat line. (Designed.)
  """
  @spec refused_start(integer(), atom()) :: [struct()]
  def refused_start(cid, reason) do
    kept =
      case resume(cid) do
        [] -> [%P.ServerCraftingCurrentCraft{}]
        running -> running
      end

    kept ++ [refused_start_line(reason)]
  end

  defp refused_start_line(:timeout), do: BezgelorWorld.Handler.InventoryHandler.still_saving()
  defp refused_start_line(reason), do: ServerChat.system(refused_start_text(reason))

  defp refused_start_text(:missing_materials), do: "You don't have all the materials for this."
  defp refused_start_text(:missing_catalyst), do: "You don't have the catalyst for this."
  defp refused_start_text(:no_station), do: "You need to be at a crafting station to make this."

  defp refused_start_text(:craft_in_progress),
    do: "Finish or abandon the item you are crafting first."

  defp refused_start_text(:unknown_schematic), do: "You don't know this schematic."
  defp refused_start_text(_reason), do: "This can't be crafted right now."

  # A grid craft is paid for now; a circuit craft still takes its materials when
  # it completes (unchanged).
  defp begin_craft(ctx, :grid, schematic, craft), do: spend_at_start(ctx, schematic, craft)

  defp begin_craft(%{character: %{id: cid}} = ctx, :circuit, schematic, craft) do
    craft = put_groups(ctx, schematic, craft)
    Db.put_current_craft(cid, craft)
    {:ok, craft, []}
  end

  # A circuit craft: the server picks each socket's crafting group (stored with
  # the craft, sent in GlyphData).
  defp put_groups(ctx, schematic, craft) do
    case Circuit.item(schematic.item2IdOutput) do
      nil ->
        craft

      info ->
        groups = Circuit.pick_groups(info, modifiers(ctx), schematic.tradeSkillId, rand01(ctx))
        Map.put(craft, "groups", groups)
    end
  end

  # -- additives -------------------------------------------------------------------

  @doc """
  ClientCraftingAdditive: move the grid cursor by an additive bought from the
  window: the character must afford it and the additives already chosen (paid
  when the craft completes). Client rules: the tradeskill crafts on the grid,
  the additive's tier is at most the schematic's (`max(tier, 1)`), and no
  more than the schematic's `maxAdditives` (else the tradeskill's) are used.
  """
  @spec add_additive(ctx(), map()) :: {:ok, [struct()]} | {:error, atom()}
  def add_additive(%{character: %{id: cid}} = ctx, %{additive_item_id: item_id}) do
    with %{"kind" => "grid"} = craft <- Db.crafting_state(cid).current_craft || {:error, :no_craft},
         schematic = Data.schematic(craft["schematic_id"]),
         %{} = additive <- Data.additive_for_item(item_id) || {:error, :not_an_additive},
         mods = modifiers(ctx),
         :ok <- additive_allowed(schematic, additive, craft, Modifiers.extra_additives(mods, schematic.tradeSkillId)),
         :ok <- affordable(cid, additives_price([item_id | craft["additives"]])) do
      {x, y} = Grid.apply_additive({craft["x"], craft["y"]}, talent_additive(additive, mods, schematic.tradeSkillId), rand(ctx))
      changed = %{craft | "x" => x, "y" => y, "additives" => craft["additives"] ++ [item_id]}

      case change_craft(cid, craft, changed) do
        :ok ->
          Logger.debug("[Crafting] Character #{cid} added additive #{item_id}: cursor (#{Float.round(x, 2)}, #{Float.round(y, 2)})")
          {:ok, [current_packet(changed)]}

        {:error, reason} ->
          refuse(ctx, schematic.id, reason)
      end
    else
      %{} -> refuse(ctx, 0, :not_a_grid_craft)
      {:error, reason} -> refuse(ctx, 0, reason)
    end
  end

  # The stored craft changes only while it is still `craft`: one that has been finished in the meantime
  # must not be written back.
  defp change_craft(cid, craft, changed) do
    result =
      Repo.transaction(fn ->
        Db.lock_character!(cid)

        case still_running(cid, craft) do
          :ok -> Db.put_current_craft(cid, changed)
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    with {:ok, :ok} <- result, do: :ok
  end

  # Under the character's lock: is `craft` still the one stored? (nil: a work order, which has none.)
  defp still_running(_cid, nil), do: :ok

  defp still_running(cid, craft) do
    if Db.crafting_state(cid).current_craft == craft, do: :ok, else: {:error, :no_craft}
  end

  # The additive as the character's talents change it: its vector x potency
  # (type 15), its spread x the spread bonuses (type 16 below 1), both for the
  # grid axis it lies on.
  defp talent_additive(additive, mods, tradeskill_id) do
    axis = Modifiers.axis({additive.vectorX, additive.vectorY})
    potency = Modifiers.additive_potency(mods, tradeskill_id, axis)
    spread = Modifiers.additive_spread(mods, tradeskill_id, axis)

    %{additive | vectorX: additive.vectorX * potency, vectorY: additive.vectorY * potency, radius: additive.radius * spread}
  end

  defp additive_allowed(schematic, additive, craft, extra_slots) do
    max_additives =
      extra_slots +
        case schematic.maxAdditives do
          0 -> (Data.tradeskill(schematic.tradeSkillId) || %{}) |> Map.get(:maxAdditives, 0)
          n -> n
        end

    cond do
      additive.tradeSkillId != schematic.tradeSkillId -> {:error, :wrong_tradeskill}
      additive.tier > max(schematic.tier, 1) -> {:error, :additive_tier}
      length(craft["additives"]) >= max_additives -> {:error, :additive_limit}
      true -> :ok
    end
  end

  # -- complete --------------------------------------------------------------------

  @doc """
  Complete the craft in progress: `:grid` (ClientCraftingSimpleCraft) crafts
  what the cursor landed on, `:circuit` (ClientCraftingComplexCraft) the base
  item. Returns `{:ok, packets}` (ending with ServerCraftingFinish) or
  `{:error, reason}`.
  """
  @spec complete(ctx(), :grid | :circuit, map()) :: {:ok, [struct()]} | {:error, atom()}
  def complete(%{character: %{id: cid}} = ctx, kind, request) do
    craft = Db.crafting_state(cid).current_craft

    with %{"schematic_id" => schematic_id} <- craft || {:error, :no_craft},
         true <- craft["kind"] == Atom.to_string(kind) || {:error, :wrong_craft_kind},
         true <- request.schematic_id in [0, schematic_id] || {:error, :schematic_mismatch},
         base = Data.schematic(schematic_id),
         :ok <- check(ctx, base, request.station_unit_id || craft["station_unit_id"]) do
      with {:ok, plan} <- plan_completion(ctx, kind, base, craft, request) do
        order =
          %{base: base, count: 1, kind: kind, craft: craft}
          |> Map.merge(plan)
          |> Map.merge(paid_order(craft))

        work_order(ctx, order)
      else
        {:error, reason} -> refuse(ctx, schematic_id, reason)
      end
    else
      {:error, reason} -> refuse(ctx, Map.get(request, :schematic_id, 0), reason)
    end
  end

  # A craft paid for at its start: nothing more to take (its catalyst went then too).
  defp paid_order(%{"paid" => true} = craft),
    do: %{paid: true, extras: [], returned: craft["returned"] || [], materials: craft["materials"]}

  defp paid_order(_craft), do: %{}

  # What a completion makes: the schematic crafted (a grid variant, the fail
  # output of a failed circuit), the extras taken (additives, catalyst, power
  # core), the item state (circuit choices) and how it ended.
  defp plan_completion(ctx, :grid, base, craft, _request) do
    {crafted, finish} = outcome(ctx.character.id, base, craft, :grid, modifiers(ctx))

    used = used_additives(ctx, base, craft["additives"])

    {:ok,
     %{
       schematic: crafted,
       extras: catalyst_extra(craft["catalyst_item_id"]),
       catalyst_item_id: craft["catalyst_item_id"] || 0,
       additives: used,
       credits: additives_price(used),
       finish: finish,
       result: :pass,
       attrs: %{}
     }}
  end

  defp plan_completion(ctx, :circuit, base, craft, request) do
    finish = %{hot_or_cold: Grid.success(), direction: 0, discovered: nil}
    core_id = Map.get(request, :power_core_item_id, 0)

    case Circuit.item(base.item2IdOutput) do
      nil ->
        # An output without sockets: the base item (a power core is taken if offered)
        {:ok, %{schematic: base, extras: power_core_extra(ctx.character.id, core_id), finish: finish, result: :pass, attrs: %{}}}

      info ->
        circuit_completion(ctx, base, info, craft, request, finish)
    end
  end

  defp circuit_completion(ctx, base, info, craft, request, finish) do
    cid = ctx.character.id
    mods = modifiers(ctx)
    ts = base.tradeSkillId
    universal? = Data.one_use?(base) and base.tier == 0

    with {:ok, core_id} <- check_core(cid, core_item(request), universal?) do
      {quality, level} = if core_id == 0, do: {0, 0}, else: Circuit.core_stats(core_id)

      spec = %{
        info: info,
        mods: mods,
        tradeskill_id: ts,
        groups: craft["groups"] || [],
        props: props_from_stats(request.temp),
        charges: Enum.map(request.charge_counts, &signed32/1),
        apsp: request.ap_sp_split_delta,
        core_quality: quality,
        universal?: universal?
      }

      with {:ok, result} <- Circuit.evaluate(spec) do
        failed? = Circuit.fails?(result.fail_chance, rand(ctx))

        Logger.info(
          "[Crafting] circuit craft of schematic #{base.id} by #{ctx.character[:name] || cid}: " <>
            "crafted/budget #{Float.round(result.crafted / result.budget, 3)}, " <>
            "fail chance #{Float.round(result.fail_chance * 100, 1)}% (cap #{Float.round(result.fail_cap * 100, 1)}%), " <>
            "#{if failed?, do: "FAILED", else: "ok"}, core #{core_id} (quality #{quality}, level #{level})",
          character_id: cid
        )

        extras = if core_id == 0, do: [], else: [{core_id, 1}]

        if failed? do
          fail_item = %{base | item2IdOutput: base.item2IdOutputFail, outputCount: 1}
          {:ok, %{schematic: fail_item, extras: extras, finish: finish, result: :fail, attrs: %{}, circuit: result}}
        else
          maker = if Modifiers.any?(mods, 13, ts), do: ctx.character[:name]
          data = Circuit.crafted_data(spec, result, core: core_id, level: level, maker: maker)
          {:ok, %{schematic: base, extras: extras, finish: finish, result: :pass, attrs: %{circuit: data}, circuit: result}}
        end
      end
    end
  end

  defp core_item(request), do: Map.get(request, :power_core_item_id, 0)

  # A power core is needed except for universal schematics; it must be one the
  # character owns.
  defp check_core(_cid, 0, true), do: {:ok, 0}
  defp check_core(_cid, 0, false), do: {:error, :no_power_core}

  defp check_core(cid, core_id, _universal?) do
    cond do
      not Circuit.power_core?(core_id) -> {:error, :not_a_power_core}
      materials_available(cid, [{core_id, 1}]) != :ok -> {:error, :missing_power_core}
      true -> {:ok, core_id}
    end
  end

  @doc """
  The properties chosen in a circuit craft, from ClientCraftingComplexCraft's
  CraftStats (the client's 64-bit "temp"): bytes 0-4, one per socket, each the
  UnitProperty2 id **plus one** (0 = no property). The client fills them from
  the Crafting addon's `arStats[n].eProperty` and adds one before it packs the
  byte (WildStar64 `0x14059d660`, `inc al` at `0x14059de7c`). Returns five ids,
  0 for none.
  """
  @spec props_from_stats(non_neg_integer()) :: [non_neg_integer()]
  def props_from_stats(stats) do
    for i <- 0..4 do
      case Bitwise.band(Bitwise.bsr(stats, 8 * i), 0xFF) do
        0 -> 0
        byte -> byte - 1
      end
    end
  end

  defp signed32(n) when n >= 0x80000000, do: n - 0x100000000
  defp signed32(n), do: n

  # The additives a grid craft pays for: all of them, except that a talent that
  # lowers an additive's cost (type 14, a multiplier below 1) makes it free with
  # the complementary chance (designed reading: the cost is the expected use).
  defp used_additives(ctx, base, additives) do
    mods = modifiers(ctx)
    rand = rand(ctx)

    for item <- additives,
        additive = Data.additive_for_item(item),
        keep = 1.0 - Modifiers.additive_cost(mods, base.tradeSkillId, Modifiers.axis({additive.vectorX, additive.vectorY})),
        keep <= 0.0 or rand.() > keep,
        do: item
  end

  @doc """
  What additives cost in credits (copper): the sum of their buy prices, the
  client's `GetBuyPrice` that the coordinate window shows (`Vendor.buy_price/1`).
  """
  @spec additives_price([non_neg_integer()]) :: non_neg_integer()
  def additives_price(items), do: items |> Enum.map(&additive_price/1) |> Enum.sum()

  # An additive's buy price in credits (Item2 prices are credits for every additive item).
  defp additive_price(item_id) do
    case BezgelorWorld.Vendor.buy_price(item_id) do
      [{@credits, amount} | _] -> amount
      _ -> 0
    end
  end

  defp affordable(_cid, 0), do: :ok

  defp affordable(cid, price) do
    if BezgelorDb.Inventory.get_currency(cid, :gold) >= price, do: :ok, else: {:error, :insufficient_funds}
  end

  # Pays a work order's credits in its transaction: `{:ok, packets, balance}`.
  defp pay(_cid, 0), do: {:ok, [], nil}

  defp pay(cid, credits) do
    case BezgelorDb.Inventory.modify_currency(cid, :gold, -credits) do
      {:ok, currency} -> {:ok, [ServerCombatReward.currency(@credits, currency.gold)], currency.gold}
      {:error, _} -> {:error, :insufficient_funds}
    end
  end

  # What a grid craft lands on (and the discovery it makes).
  defp outcome(cid, base, craft, :grid, mods) do
    tradeskills = Tradeskills.list(cid)
    stored = Db.list_schematics(cid)
    children = Data.variants(base.id)
    coords = Map.new(stored, &{&1.schematic_id, {&1.discovery_x, &1.discovery_y}})

    centre = fn child ->
      if Data.discoverable?(child) do
        case Map.get(coords, child.id) do
          {x, y} when is_number(x) and is_number(y) -> {x, y}
          _ -> nil
        end
      else
        {child.vectorX, child.vectorY}
      end
    end

    known? = &Tradeskills.knows?(tradeskills, stored, &1)
    cursor = {craft["x"], craft["y"]}

    # Talents change the targets' size (types 16, 17, 20)
    children =
      Enum.map(children, fn child ->
        axis = if c = centre.(child), do: Modifiers.axis(c), else: 0
        %{child | radius: child.radius * Modifiers.target_radius(mods, base.tradeSkillId, axis, Data.discoverable?(child))}
      end)

    case Grid.result(cursor, children, known?, centre) do
      {:known, child} ->
        {child, %{hot_or_cold: Grid.success(), direction: 0, discovered: nil}}

      {:discovered, child} ->
        {child, %{hot_or_cold: Grid.success(), direction: 0, discovered: child}}

      :miss ->
        targets = for c <- children, Data.discoverable?(c), not known?.(c), xy = centre.(c), xy != nil, do: {c, xy}
        {heat, dir} = Grid.hot_cold(cursor, targets)
        {base, %{hot_or_cold: if(targets == [], do: Grid.success(), else: heat), direction: dir, discovered: nil}}
    end
  end

  # -- abandon ---------------------------------------------------------------------

  @doc """
  ClientCraftingAbandon: forget the craft in progress. A grid craft's materials
  went at its start and are lost, as the client warns (text 581643).
  """
  @spec abandon(ctx()) :: {:ok, [struct()]}
  def abandon(%{character: %{id: cid}}) do
    # The empty CurrentCraft is sent even when the server keeps no craft: the client may
    # still show one it was never told is gone (a refused rune craft, report 2462).
    if Db.crafting_state(cid).current_craft do
      Db.put_current_craft(cid, nil)
      Logger.info("[Crafting] Character #{cid} abandoned a craft", character_id: cid)
    end

    {:ok, [%P.ServerCraftingCurrentCraft{}]}
  end

  @doc """
  The reply to a refused completion. The client's window waits for
  ServerCraftingFinish, so a fail (no item, no XP) always goes. A craft paid for
  at its start is kept and handed back to the client (ServerCraftingCurrentCraft),
  so the player can press Craft again (after making room in the bags, going back
  to the station...) without losing the materials; an unpaid one is forgotten, unless
  the player's earlier changes were still being saved: then nothing was decided, and
  the craft goes on with what it had. Full bags also get the client's inventory-full
  error; the wait for the saving, and what a circuit craft no longer finds when it
  takes its materials, a chat line. (Designed.)
  """
  @spec refused_completion(integer(), non_neg_integer(), atom()) :: [struct()]
  def refused_completion(cid, schematic_id, reason) do
    finish = %P.ServerCraftingFinish{pass: false, schematic_id: schematic_id}

    error = refusal_told(reason) ++ gone_told(reason)

    case Db.crafting_state(cid).current_craft do
      %{"paid" => true} = craft ->
        error ++ [finish, current_packet(craft)]

      %{} = craft when reason == :timeout ->
        error ++ [finish, current_packet(craft)]

      _ ->
        Db.put_current_craft(cid, nil)
        error ++ [finish]
    end
  end

  defp refusal_told(:item_inventory_full),
    do: [%BezgelorProtocol.Packets.World.ServerItemError{item_guid: 0, error_code: :item_inventory_full}]

  defp refusal_told(:timeout), do: [BezgelorWorld.Handler.InventoryHandler.still_saving()]

  # The stack it was to take from changed at the same moment.
  defp refusal_told(reason) when reason in [:stale_stack, :stale_item],
    do: [
      ServerChat.system(
        "Your items changed while this was being made. Nothing was taken. Please try again."
      )
    ]

  defp refusal_told(_reason), do: []

  # What a circuit craft was started with and no longer finds when it takes its materials.
  defp gone_told(reason) when reason in [:missing_materials, :missing_catalyst],
    do: [ServerChat.system(refused_start_text(reason) <> " Nothing was taken.")]

  defp gone_told(:missing_power_core),
    do: [ServerChat.system("You don't have the power core for this. Nothing was taken.")]

  defp gone_told(_reason), do: []

  @doc """
  Is the schematic a work order (an auto-craft or runecrafting schematic, made by
  `auto_craft/2` in one step)? Its client craft ends when the server refuses it, so
  the refusal is answered with ServerCraftingFinish (`refused_auto_craft/3`).
  """
  @spec work_order?(non_neg_integer()) :: boolean()
  def work_order?(schematic_id) do
    case Data.schematic(schematic_id) do
      nil -> false
      schematic -> Data.auto_craft?(schematic) or schematic.tradeSkillId == Data.id(:runecrafting)
    end
  end

  @doc """
  The reply to a refused work order (reports 2463, 2462): the client's craft waits
  for ServerCraftingFinish, so a fail always goes, as for a refused completion. Nothing
  is taken and the server keeps no craft, so none is cleared. Full bags also get the
  client's inventory-full error, earlier changes still being saved a chat line. Materials an open quest step needs, or one that can
  still come (`QuestMaterials.decide/4`), also get a chat line.
  """
  @spec refused_auto_craft(non_neg_integer(), atom()) :: [struct()]
  def refused_auto_craft(schematic_id, reason) do
    [%P.ServerCraftingFinish{pass: false, schematic_id: schematic_id}] ++ refusal_told(reason) ++ quest_error(reason)
  end

  defp quest_error(:quest_materials), do: [BezgelorProtocol.Packets.World.Chat.ServerChat.system(QuestMaterials.message())]

  defp quest_error(:quest_materials_warning),
    do: [BezgelorProtocol.Packets.World.Chat.ServerChat.system(QuestMaterials.warning())]

  defp quest_error(_reason), do: []

  @doc "At world entry: the craft in progress, if any (ServerCraftingCurrentCraft)."
  @spec resume(integer()) :: [struct()]
  def resume(cid) do
    case Db.crafting_state(cid).current_craft do
      %{"schematic_id" => _} = craft -> [current_packet(craft)]
      _ -> []
    end
  rescue
    _ -> []
  end

  # -- the work order ----------------------------------------------------------------

  # One atomic craft. `order`: schematic (what is made), base (whose materials),
  # count, extras ([{item_id, n}] taken once; `catalyst_item_id` the one of them that never comes from the bank), kind, finish (grid result info),
  # credits (paid once: the additives bought, with their item ids in `additives`), craft (the stored craft it
  # finishes: it goes in the same transaction as the item comes, so one craft is never finished twice).
  defp work_order(%{character: %{id: cid}} = ctx, order) do
    output_item = order.schematic.item2IdOutput
    ts = order.base.tradeSkillId
    mods = modifiers(ctx)
    item_type = Data.item_type(output_item)

    # A grid craft paid for at its start (`spend_at_start/3`) takes nothing more;
    # talents give more output (type 10).
    {needs, returned} = if order[:paid], do: {[], order.returned}, else: roll_materials(ctx, order.base, order.count)
    order = Map.put(order, :returned, returned)
    output_count = Modifiers.output_count(mods, ts, item_type, max(order.schematic.outputCount, 1)) * order.count
    all_needs = merge_needs(needs, order.extras)

    result =
      BezgelorDb.WriteBehind.transaction(cid, fn ->
        Db.lock_character!(cid)
        model = Inventory.load(cid)
        satchel = SupplySatchel.load(cid)

        with :ok <- still_running(cid, order[:craft]),
             {:ok, plan} <- plan(model, satchel, all_needs, Map.get(order, :catalyst_item_id, 0)),
             {:ok, satchel2} <- take_satchel(satchel, plan.satchel),
             model = take_items(model, plan),
             {:ok, model} <- create_output(model, output_item, output_count, Map.get(order, :attrs, %{})),
             {:ok, currency_packets, balance} <- pay(cid, Map.get(order, :credits, 0)),
             {:ok, packets} <- Inventory.commit(model, emit: false) do
          satchel_packets = SupplySatchel.save(cid, satchel, satchel2)
          if order[:craft], do: Db.put_current_craft(cid, nil)
          %{model: model, plan: plan, balance: balance, packets: currency_packets ++ packets ++ satchel_packets}
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, %{model: model, plan: plan, balance: balance, packets: packets}} ->
        credits = Map.get(order, :credits, 0)
        EconomyEvents.currency(cid, @credits, -credits, balance, :craft, %{schematic_id: order.base.id})
        after_commit(ctx, order, model, plan, packets, output_item, output_count, all_needs)

      {:error, reason} ->
        refuse(ctx, order.schematic.id, normalise(reason))
    end
  end

  # Talents: cheaper materials (type 6) and a chance a craft costs nothing of a
  # type (11), decided per craft, once: `{needs, returned item ids}`.
  defp roll_materials(ctx, base, count) do
    mods = modifiers(ctx)
    ts = base.tradeSkillId
    item_type = Data.item_type(base.item2IdOutput)
    per_craft = per_craft(ctx, base)

    {needs, returned} =
      Enum.reduce(1..count, {[], []}, fn _, {needs, returned} ->
        free = Modifiers.free_materials(per_craft, mods, ts, item_type, &Data.item_type/1, rand(ctx))
        {needs ++ Enum.reject(per_craft, fn {item, _} -> item in free end), returned ++ free}
      end)

    {Materials.needs(needs, 1), returned}
  end

  # The materials of one craft as the character's talents leave them (type 6).
  defp per_craft(ctx, base) do
    Modifiers.reduce_materials(
      Data.materials(base),
      modifiers(ctx),
      base.tradeSkillId,
      Data.item_type(base.item2IdOutput),
      &Data.item_type/1
    )
  end

  # A grid craft's materials and catalyst go when it starts: the client's texts
  # 729059 and 581643 say materials are spent when a craft begins and lost on an
  # abandon; client-derived, not from a capture. They are taken and the craft
  # stored in one transaction; the craft records what it took, the talent's free
  # materials ("returned", named in the finish) and that it is paid. Its
  # completion then changes the bag only by the item made, so the client's
  # throttled UpdateInventory (the first change at once, later ones up to 200 ms
  # after) redraws the grid before ServerCraftingFinish clears the craft, not
  # after it, and no Preview banner is drawn over the Crafting Result.
  defp spend_at_start(%{character: %{id: cid}} = ctx, schematic, craft) do
    {needs, returned} = roll_materials(ctx, schematic, 1)
    all_needs = merge_needs(needs, catalyst_extra(craft["catalyst_item_id"]))

    craft =
      Map.merge(craft, %{
        "paid" => true,
        "returned" => Enum.uniq(returned),
        "materials" => Enum.map(all_needs, fn {item, n} -> [item, n] end)
      })

    result =
      BezgelorDb.WriteBehind.transaction(cid, fn ->
        Db.lock_character!(cid)
        model = Inventory.load(cid)
        satchel = SupplySatchel.load(cid)

        with :ok <- none_paid(cid),
             {:ok, plan} <- plan(model, satchel, all_needs, craft["catalyst_item_id"] || 0),
             {:ok, satchel2} <- take_satchel(satchel, plan.satchel),
             model = take_items(model, plan),
             {:ok, packets} <- Inventory.commit(model, emit: false) do
          satchel_packets = SupplySatchel.save(cid, satchel, satchel2)
          :ok = Db.put_current_craft(cid, craft)
          %{model: model, plan: plan, packets: packets ++ satchel_packets}
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, %{model: model, plan: plan, packets: packets}} ->
        satchel_deltas = for {material, n} <- plan.satchel, do: {material_item(material), -n}
        EconomyEvents.items(cid, merge_deltas(Inventory.item_deltas(model) ++ satchel_deltas), :craft)
        {:ok, craft, packets}

      {:error, reason} ->
        {:error, normalise(reason)}
    end
  end

  # `start/2` looked before the lock: a craft paid for since then is not written over.
  defp none_paid(cid) do
    if match?(%{"paid" => true}, Db.crafting_state(cid).current_craft), do: {:error, :craft_in_progress}, else: :ok
  end

  defp after_commit(%{character: %{id: cid}} = ctx, order, model, plan, packets, output_item, output_count, needs) do
    satchel_deltas = for {material, n} <- plan.satchel, do: {material_item(material), -n}
    EconomyEvents.items(cid, merge_deltas(Inventory.item_deltas(model) ++ satchel_deltas), :craft)

    result = Map.get(order, :result, :pass)

    if output_item != 0 and result == :pass do
      # Tradeskill quests (CraftSchematic, ObtainSchematic, CollectItem objectives)
      BezgelorWorld.Tradeskills.QuestHooks.crafted(Map.get(ctx, :session, %{}), order.base.id, order.schematic.id, order.count)
    end

    finish = Map.get(order, :finish)
    discovery_packets = discover(cid, finish)
    ts = order.base.tradeSkillId
    mods = modifiers(ctx)
    xp_mult = Modifiers.xp_multiplier(mods, ts, Data.item_type(order.base.item2IdOutput), result)
    base_xp = Rules.craft_xp(order.base, result) * order.count
    {xp, xp_packets} = Tradeskills.award_xp(cid, ts, Modifiers.scale_xp(base_xp, xp_mult), if(result == :fail, do: :fail, else: :craft))

    # Crafts count for the tradeskill achievements (types 35, 76, 40): "crafting 2 sets of ..." is two
    # crafts, however many items one craft makes (a schematic makes 5 Spirovine Extracts). A failed
    # craft's scrap does not count. After the XP: an achievement may give a talent point, and the
    # message about that point holds the XP as it is stored. The tracker tells the XP last, so the
    # last message of two crafts in quick succession is right too.
    if output_item != 0 and result == :pass,
      do: BezgelorWorld.Progress.publish(cid, {:craft, output_item, order.count})

    if xp > 0, do: BezgelorWorld.Progress.publish(cid, {:tradeskill_changed, ts})

    event_fields = %{
      character_id: cid,
      schematic_id: order.base.id,
      tradeskill_id: ts,
      item_id: output_item,
      count: output_count,
      materials: Map.get(order, :materials) || Enum.map(needs, fn {item, n} -> [item, n] end),
      xp: xp,
      additives: Map.get(order, :additives, []) ++ Enum.flat_map(order.extras, fn {item, _} -> [item] end),
      returned: Map.get(order, :returned, [])
    }

    case result do
      :pass ->
        Events.emit(:craft_completed, Map.put(event_fields, :variant_schematic_id, if(order.schematic.id != order.base.id, do: order.schematic.id)))

      :fail ->
        circuit = Map.get(order, :circuit, %{})
        Events.emit(:craft_failed, Map.merge(event_fields, %{kind: order.kind, fail_chance: Map.get(circuit, :fail_chance)}))
    end

    if result == :pass do
      :telemetry.execute([:bezgelor, :craft, :completed], %{count: order.count, xp: xp}, %{kind: order.kind, tradeskill_id: ts})
    else
      :telemetry.execute([:bezgelor, :craft, :failed], %{count: order.count, xp: xp}, %{kind: order.kind, tradeskill_id: ts})
    end

    Logger.info(
      "[Crafting] #{ctx.character[:name] || cid} #{if result == :pass, do: "crafted", else: "FAILED a craft, got"} #{output_count} x item #{output_item} " <>
        "(schematic #{order.schematic.id}, #{order.kind}), #{xp} XP",
      character_id: cid
    )

    {hot_or_cold, direction} =
      if order.kind in [:grid, :circuit], do: {finish.hot_or_cold, finish.direction}, else: {Grid.success(), 0}

    finish_packet = %P.ServerCraftingFinish{
      pass: result == :pass,
      schematic_id: order.schematic.id,
      item_id: output_item,
      hot_or_cold: hot_or_cold,
      direction: direction,
      earned_xp: xp,
      materials_returned: Enum.uniq(Map.get(order, :returned, []))
    }

    {:ok, packets ++ discovery_packets ++ xp_packets ++ [finish_packet]}
  end

  defp discover(_cid, nil), do: []
  defp discover(_cid, %{discovered: nil}), do: []

  defp discover(cid, %{discovered: child}) do
    Events.emit(:craft_discovered, %{
      character_id: cid,
      schematic_id: child.id,
      tradeskill_id: child.tradeSkillId,
      parent_schematic_id: child.tradeskillSchematic2IdParent
    })

    case Tradeskills.teach_schematic(cid, child.id, :discovered) do
      {:ok, packets} -> packets
      _ -> []
    end
  end

  # -- checks ----------------------------------------------------------------------

  # The schematic is known, its tradeskill active, and the station serves it.
  # (`ctx.station_check`, a `(session, schematic, unit_id -> boolean)`, replaces
  # the station test in unit tests.)
  defp check(%{character: %{id: cid}, session: session} = ctx, schematic, station_unit_id) do
    station_ok? = Map.get(ctx, :station_check, &station_ok?/3)

    cond do
      not Tradeskills.knows?(cid, schematic) -> {:error, :unknown_schematic}
      not station_ok?.(session, schematic, station_unit_id) -> {:error, :no_station}
      true -> :ok
    end
  end

  # A station creature that serves the schematic (`station_serves?/2`) within
  # reach (BezgelorWorld.Interaction).
  defp station_ok?(session, schematic, unit_id) when is_integer(unit_id) and unit_id > 0 do
    case Interaction.unit(session, unit_id) do
      {:ok, %{creature_id: creature_id, position: position}} ->
        station_serves?(creature_id, schematic) and Interaction.in_range?(session, position)

      :error ->
        false
    end
  end

  defp station_ok?(_session, _schematic, _unit_id), do: false

  # Creature2.activationFlags 0x400000: the Runecrafting Stations (the global one, the
  # Dorian one and the personal one; no other creature has it).
  @engraving_station_flag 0x400000

  @doc """
  Does the station creature serve the schematic? A runecrafting schematic is
  made at an engraving station (Creature2 `activationFlags` 0x400000): the
  client names the unit of its engraving interaction in the craft message
  (`CraftingLib.CraftItem`, WildStar64 `0x1405a1970`: interaction 0x4F for
  tradeskill 22, 0x2C for the others). A crafting station is also accepted for
  runes (designed, as before). Every other schematic takes a station creature
  that serves its tradeskill (Creature2.tradeSkillIdStation, 0xFFFFFFFF for
  every one); the Master Craftsman a universal schematic (flag 0x4, tier 0)
  wants in the client is not spawned, so those take a crafting station too.
  """
  @spec station_serves?(non_neg_integer() | nil, map()) :: boolean()
  def station_serves?(creature_id, schematic) when is_integer(creature_id) do
    if schematic.tradeSkillId == Data.id(:runecrafting) do
      engraving_station?(creature_id) or Data.station(creature_id) != nil
    else
      Data.station_serves?(creature_id, schematic.tradeSkillId)
    end
  end

  def station_serves?(_creature_id, _schematic), do: false

  defp engraving_station?(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) -> Bitwise.band(flags, @engraving_station_flag) != 0
      _ -> false
    end
  end

  defp materials_available(cid, needs, catalyst_item_id \\ 0) do
    case plan(Inventory.load(cid), SupplySatchel.load(cid), needs, catalyst_item_id) do
      {:ok, _} -> :ok
      {:error, {:missing, _, _}} -> {:error, :missing_materials}
    end
  end

  # Where the needed items come from: the supply satchel, the bags, the bank. The client counts a material and a power
  # core in all three (WildStar64 `0x1405a1970`, `0x14059c630`: item locations 0x406), and offers the craft from anywhere;
  # a catalyst it counts in the bags and the satchel alone, so `catalyst_item_id` is not taken from the bank.
  defp plan(model, satchel, needs, catalyst_item_id) do
    bags = for {item, _} <- needs, into: %{}, do: {item, Inventory.item_count(model, item)}

    bank =
      for {item, _} <- needs,
          item != catalyst_item_id,
          into: %{},
          do: {item, Inventory.bank_count(model, item)}

    Materials.plan(needs, bags, satchel, &SupplySatchel.material_id/1, bank)
  end

  defp take_items(model, plan) do
    model =
      Enum.reduce(plan.bags, model, fn {item, n}, m ->
        Inventory.remove_count(m, item, n, :craft)
      end)

    Enum.reduce(plan.bank, model, fn {item, n}, m ->
      Inventory.remove_from_bank(m, item, n, :craft)
    end)
  end

  defp catalyst_ok(_cid, _schematic, 0), do: :ok

  defp catalyst_ok(cid, _schematic, item_id) do
    cond do
      Data.catalyst_for_item(item_id) == nil -> {:error, :not_a_catalyst}
      materials_available(cid, [{item_id, 1}], item_id) != :ok -> {:error, :missing_catalyst}
      true -> :ok
    end
  end

  # Grid crafts: every discoverable variant gets the character's coordinate
  # when its parent is first crafted (the server needs it to test hits).
  defp ensure_discoveries(cid, schematic) do
    for child <- Data.variants(schematic.id), Data.discoverable?(child) do
      Db.ensure_discovery(cid, child.id, child.tradeSkillId, Grid.discovery_point(child))
    end

    :ok
  end

  # -- helpers ---------------------------------------------------------------------

  # The character's tradeskill bonuses (tests put `modifiers:` in the ctx) and the
  # random source for the rolls (`rand:` in the ctx, a float in (0, 1]).
  defp modifiers(%{modifiers: mods}), do: mods
  defp modifiers(%{character: %{id: cid}}), do: Tradeskills.modifiers(cid)
  defp rand(ctx), do: Map.get(ctx, :rand, &:rand.uniform/0)
  # A float in [0, 1) for picks.
  defp rand01(ctx), do: Map.get(ctx, :rand01, &:rand.uniform/0)

  defp catalyst_extra(id) when is_integer(id) and id > 0, do: [{id, 1}]
  defp catalyst_extra(_), do: []

  # A power core is taken when the player has one (the circuit UI makes it optional).
  defp power_core_extra(_cid, 0), do: []
  defp power_core_extra(cid, item_id), do: if(materials_available(cid, [{item_id, 1}]) == :ok, do: [{item_id, 1}], else: [])

  defp merge_needs(needs, extras) do
    (needs ++ extras)
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n, &(&1 + n)) end)
    |> Enum.sort()
  end

  defp merge_deltas(deltas) do
    deltas
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n, &(&1 + n)) end)
    |> Enum.reject(fn {_, n} -> n == 0 end)
  end

  defp take_satchel(satchel, takes) do
    Enum.reduce_while(takes, {:ok, satchel}, fn {material, n}, {:ok, s} ->
      case SupplySatchel.take(s, material, n) do
        {:ok, s} -> {:cont, {:ok, s}}
        error -> {:halt, error}
      end
    end)
  end

  defp create_output(model, 0, _count, _attrs), do: {:ok, model}
  defp create_output(model, item_id, count, attrs), do: Inventory.create(model, item_id, count, :craft, attrs: attrs)

  defp material_item(material_id) do
    case Data.material(material_id) do
      %{item2IdStatRevolution: item} -> item
      _ -> 0
    end
  end

  defp normalise({:missing, _, _}), do: :missing_materials
  defp normalise(:not_enough), do: :missing_materials
  defp normalise(reason) when is_atom(reason), do: reason
  defp normalise(_), do: :craft_failed

  defp current_packet(craft) do
    %P.ServerCraftingCurrentCraft{
      schematic_id: craft["schematic_id"],
      schematic_count: 1,
      additive_count: length(craft["additives"]),
      item_id: craft["catalyst_item_id"] || 0,
      glyph_data: if(craft["groups"], do: Circuit.glyph_data(craft["groups"]), else: 0),
      discovery_x: craft["x"] * 1.0,
      discovery_y: craft["y"] * 1.0
    }
  end

  defp refuse(%{character: %{id: cid} = character}, schematic_id, reason) do
    Logger.warning("[Crafting] #{character[:name] || cid} craft of schematic #{schematic_id} refused: #{reason}", character_id: cid)
    Events.emit(:craft_refused, %{character_id: cid, schematic_id: schematic_id, reason: reason})
    :telemetry.execute([:bezgelor, :craft, :refused], %{count: 1}, %{reason: reason})
    {:error, reason}
  end
end
