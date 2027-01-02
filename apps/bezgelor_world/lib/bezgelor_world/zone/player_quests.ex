defmodule BezgelorWorld.Zone.PlayerQuests do
  @moduledoc """
  The quest side of a player owned by a zone instance (NexusForever
  `Player.QuestManager` and `Player.XpManager`): runs `BezgelorWorld.Quest.QuestLog`
  operations on the player's zone `info` and carries out the resulting events -
  packets, persistence (`BezgelorWorld.Quest.Store`), experience and level ups,
  currency and item rewards.

  Every function takes the player's `info` (from `Zone.Instance` player_info)
  and returns `{info, outbound}`, where outbound is a list of
  `{:player, opcode, payload}` (for the player) and `{:all, opcode, payload}`
  (for everyone in the zone) for the instance to send.
  """

  alias BezgelorDb.WriteBehind.Receipts
  alias BezgelorProtocol.PacketWriter

  alias BezgelorProtocol.Packets.World.{
    LootItem,
    ServerChannelUpdateLoot,
    ServerCombatReward,
    ServerCommunicatorMessage,
    ServerEntityStatUpdateInteger,
    ServerExperienceGained,
    ServerGenericError,
    ServerLootGrant,
    ServerQuestPeriodicReset,
    ServerQuestStateChange
  }

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{ElderPoints, Imbuements}
  alias BezgelorWorld.{Inventory, SupplySatchel}

  alias BezgelorWorld.Quest.{
    Abilities,
    Communicator,
    DesignedCalls,
    EarlyCalls,
    Experience,
    FinishedQuestSteps,
    Foes,
    Info,
    KillClusters,
    KillDrops,
    LiveEventGivers,
    ObjectiveRules,
    PrimalLifeEnergy,
    QuestLog,
    Relations,
    ResidenceSteps,
    ScanSteps,
    StarterItems,
    StepPlaces,
    Store,
    TempleCircuit,
    UncountedSteps
  }

  alias BezgelorWorld.Spell.{PlayerProperties, Prerequisite, Unit}
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.QuestRefusal
  alias BezgelorWorld.Zone.PendingSaves
  alias BezgelorWorld.Zone.Stored

  require Logger

  # QuestObjectiveType (NexusForever)
  @collect_item 4
  @enter_zone 17
  @complete_quest 24
  @spell_success_types [11, 13, 35, 36]

  @no_item 300
  # QuestState Mentioned.
  @mentioned_state 5

  # The operations whose refusal the player is told about (`refusal/5`).
  @told_ops [:accept, :complete, :finish]
  # A refusal of the same quest is said in chat once in this many milliseconds (a double click, a bot).
  @refusal_gap_ms 3_000

  @doc "ClientQuestAccept location meaning the quest wasn't started from an item."
  def no_item, do: @no_item

  @type outbound :: [{:player | :all, atom(), binary()}]

  @doc """
  The quest log for a character entering a zone, from the store. The character's `:daily_seed` is the number its
  client got at login (`QuestLog.seed/2`). A call of a live event that is over is left out
  (`QuestLog.withdraw_closed_calls/1`), and an imbuement quest whose item is not worn is set aside
  (`imbuements_changed/1`).
  """
  @spec load(map()) :: QuestLog.t()
  def load(%{id: id} = character) when is_integer(id) do
    {:ok, log, _events} =
      id |> Store.impl().load() |> QuestLog.new() |> QuestLog.withdraw_closed_calls()

    %{set_aside_unworn(log, id) | seed: Map.get(character, :daily_seed)}
  end

  def load(_character), do: QuestLog.new()

  @doc """
  The one log line for the quests of an arriving character that are saved and could not be read (`QuestLog.loaded?/2`),
  so that somebody repairs them: the character plays without them until then.
  """
  @spec report_unread(QuestLog.t(), integer() | nil) :: :ok
  def report_unread(%QuestLog{unread: unread}, _character_id) when unread == %{}, do: :ok

  def report_unread(%QuestLog{unread: unread}, character_id) do
    quests =
      Enum.map_join(unread, "; ", fn
        {:all, reason} -> "the whole log (#{reason})"
        {id, reason} -> "#{id} (#{reason})"
      end)

    Logger.error("[Quest] ALARM: saved quests of character #{character_id} not loaded, to be repaired: #{quests}",
      character_id: character_id
    )
  end

  @doc """
  The quest log for a character entering the world, with the communicator
  actions the client sent before it (`BezgelorWorld.Quest.EarlyCalls`) applied
  and stored (the zone loads the same log from the store). Returns the log and
  the ServerQuestStateChange packets (`{opcode, payload}`) for the quests that
  changed, which the entry sends: the client already has its quest list.
  """
  @spec load(map(), [{non_neg_integer(), boolean()}]) :: {QuestLog.t(), [{atom(), binary()}]}
  def load(character, []), do: {load(character), []}

  def load(character, pending) do
    {log, events} = EarlyCalls.apply_to(load(character), pending)

    with id when is_integer(id) <- Map.get(character, :id) do
      for event <- events do
        case event do
          {:save, quest} -> Store.impl().save_quest(id, quest)
          {:delete, quest_id} -> Store.impl().delete_quest(id, quest_id)
          _ -> :ok
        end
      end
    end

    {log,
     for(
       {:send, %ServerQuestStateChange{} = packet} <- events,
       do: {packet.__struct__.opcode(), encode(packet)}
     )}
  end

  @doc """
  `load/2` for a connection whose character is about to enter a zone, or `{:error, :unavailable}` when the database
  cannot answer (`Zone.Stored`). What is still being written is waited for here: the zone reads the same again.
  """
  @spec load_stored(map(), [{non_neg_integer(), boolean()}]) ::
          {:ok, {QuestLog.t(), [{atom(), binary()}]}} | {:error, :unavailable}
  def load_stored(character, pending) do
    id = Map.get(character, :id)

    read = fn ->
      BezgelorDb.WriteBehind.flush!(id, [:quests, :paths], Stored.flush_ms())
      load(character, pending)
    end

    Stored.arrive(fn -> Stored.read("quests and paths", id, read, pause: false) end)
  end

  @doc """
  ClientQuestAccept. `ctx` has `:visible_creatures` (creature ids the player can
  see) and `:unit` (the player as a spell unit, for Prerequisite.tbl checks).

  `location` is the packet's ItemLocation (`bag_index` its index): 300 means the
  quest is offered by a quest giver or a communicator call. Any other location
  is a quest started from an item (Item2 `quest2IdActivation`, NexusForever
  `QuestManager.QuestAdd(questId, item)`): the item must be in the player's bags
  (inventory, location 1) at that index and name this quest; no giver has to be
  near, and the quest's other prerequisites are checked as for any accept.
  A refusal sends nothing, as the client runs the same checks (a cheating
  client, or an item that moved since the dialog opened).

  The item is kept on accept and taken on completion (`Quest.QuestLog.complete/5`
  reclaims it with the quest's other items): NexusForever leaves "consume
  charge" as a TODO, every item of this kind has one stack of one and no
  charges (`Inventory.ItemUse` treats that as a reusable quest item), and keeping
  it lets a player who abandons the quest start it again. (A designed reading:
  the client tables do not say.) The exception is an item some unit of the quest is offered only
  without (`Quest.StarterItems`): the accept takes it and an abandon gives it back.
  """
  @spec accept(map(), non_neg_integer(), non_neg_integer(), map(), non_neg_integer()) ::
          {map(), outbound()}
  def accept(info, quest_id, location, ctx, bag_index \\ 0)

  def accept(info, quest_id, @no_item, ctx, _bag_index),
    do:
      accept_run(info, quest_id, QuestLog.accept(log(info), quest_id, check_ctx(info, ctx)), ctx)

  def accept(info, quest_id, location, ctx, bag_index) do
    case starter_item(info, location, bag_index) do
      %{item_id: item_id} ->
        item = %{
          item_id: item_id,
          quest2_id_activation: BezgelorData.Store.item_quest_activation(item_id)
        }

        check = info |> check_ctx(ctx) |> Map.put(:item, item)
        accept_run(info, quest_id, QuestLog.accept(log(info), quest_id, check), ctx)

      nil ->
        Logger.warning(
          "[Quest] Character #{character_id(info)} tried to start quest #{quest_id} from an item that isn't at " <>
            "location #{location} index #{bag_index}"
        )

        {info, []}
    end
  end

  # The item at the packet's location, from the player's saved bags.
  defp starter_item(info, location, bag_index) do
    with id when is_integer(id) <- character_id(info),
         1 <- location do
      Inventory.get_item(Inventory.load(id), location, bag_index)
    else
      _ -> nil
    end
  end

  @doc """
  The server starts `quest_id` for the player (no quest giver; prerequisites
  checked): a tutorial step or a script (`{:quest_push, player, quest_id}`).
  """
  @spec push(map(), non_neg_integer(), map()) :: {map(), outbound()}
  def push(info, quest_id, ctx \\ %{}),
    do: run(info, :push, quest_id, QuestLog.push(log(info), quest_id, check_ctx(info, ctx)))

  @doc """
  The server completes an Achieved `quest_id` with its rewards and no receiver:
  quests nobody takes the turn-in of (the New Player Experience's "Navigating
  Nexus"; `{:quest_finish, player, quest_id}`).

  Here and now: the caller waits for the database. Only a tester's command does; the zone's own go through
  `finish_beside/2`.
  """
  @spec finish(map(), non_neg_integer()) :: {map(), outbound()}
  def finish(info, quest_id) do
    ctx = server_ctx(info)
    result = QuestLog.complete(log(info), quest_id, 0, false, ctx)
    # (Before the hand-in: which worn items ask for it.)
    items = if Imbuements.quest?(quest_id), do: Map.get(Imbuements.wanted(worn(info)), quest_id, []), else: []

    turn_in(info, quest_id, :finish, result, ctx, fn {done, out} ->
      # The items advance only once the quest is completed (a reward that does not fit
      # the bags refuses it, and it stays ready).
      if items != [] and QuestLog.quest_state(log(done), quest_id) == QuestLog.state(:completed) do
        Enum.each(items, &advance_imbuement(done, &1))
        {Map.put(done, :imbued, true), out}
      else
        {done, out}
      end
    end)
  end

  @doc """
  `finish/2` without waiting for the database: in a zone, which gives the player an empty `:due` list
  (`Zone.Instance`), the quest is put on it, and the zone hands it in as soon as it is done with this change
  (`hand_in_by_server/2`). Anywhere else it is `finish/2`.
  """
  @spec finish_beside(map(), non_neg_integer()) :: {map(), outbound()}
  def finish_beside(%{due: due} = info, quest_id), do: {%{info | due: Enum.uniq(due ++ [quest_id])}, []}
  def finish_beside(info, quest_id), do: finish(info, quest_id)

  defp server_ctx(info), do: info |> check_ctx(%{}) |> Map.put(:scripted, true)

  @doc """
  The Achieved quests the client has no way to hand in (`Info.unreceived?/1`: over the datachron, with no
  creature to call) are handed in by the server. Asked after every change of the log and on entering a
  zone (`entered/1`), so a player who already has one Achieved is done with it at the next login.
  """
  @spec hand_in_unreceived(map()) :: {map(), outbound()}
  def hand_in_unreceived(info) do
    achieved = QuestLog.state(:achieved)

    for {quest_id, %{state: ^achieved}} <- log(info).quests,
        {:ok, quest_info} <- [Info.get(quest_id)],
        Info.unreceived?(quest_info),
        reduce: {info, []} do
      {info, out} ->
        {info, more} = finish_beside(info, quest_id)
        {info, out ++ more}
    end
  end

  @doc """
  Carry out a change a tester command made to the log (`BezgelorWorld.Zone.QuestCommands`: the results of
  `QuestLog.force_accept/2`, `achieve/2`, `mark_completed/3` and `forget/2`) as every change is: the
  packets, the store, the experience and items, the objectives other quests take from it.
  """
  @spec command(map(), atom(), non_neg_integer(), QuestLog.result()) :: {map(), outbound()}
  def command(info, op, quest_id, result), do: run(info, op, quest_id, result)

  @doc "The player's quest log."
  @spec quest_log(map()) :: QuestLog.t()
  def quest_log(info), do: log(info)

  @doc "ClientQuestAbandon."
  @spec abandon(map(), non_neg_integer()) :: {map(), outbound()}
  def abandon(info, quest_id),
    do: run(info, :abandon, quest_id, QuestLog.abandon(log(info), quest_id))

  @doc "ClientQuestRetry. Like NexusForever QuestRetry, only a Botched quest can be accepted again."
  @spec retry(map(), non_neg_integer(), map()) :: {map(), outbound()}
  def retry(info, quest_id, ctx) do
    if QuestLog.quest_state(log(info), quest_id) == QuestLog.state(:botched),
      do: accept(info, quest_id, @no_item, ctx),
      else: {info, []}
  end

  @doc "ClientQuestComplete (`ctx` as for `accept/4`)."
  @spec complete(map(), non_neg_integer(), non_neg_integer(), boolean(), map()) ::
          {map(), outbound()}
  def complete(info, quest_id, reward, communicator, ctx) do
    result = QuestLog.complete(log(info), quest_id, reward, communicator, check_ctx(info, ctx))
    turn_in(info, quest_id, :complete, result, ctx)
  end

  @doc """
  ClientQuestComplete, for a zone that must not wait for the database: `{:now, {info, outbound}}` when nothing has to be
  stored first (a refusal; a store without a database; write-behind off, where it is stored here and now), else
  `{:save, work}`. `work` is the hand-in as one write for `BezgelorWorld.Zone.PendingSaves`; its result is
  `{:ok, {{info, outbound}, announce}}`, and `saved/3` brings that `info` back to the player.
  """
  @spec hand_in(map(), non_neg_integer(), non_neg_integer(), boolean(), map()) ::
          {:now, {map(), outbound()}} | {:save, (-> {:ok, term()})}
  def hand_in(info, quest_id, reward, communicator, ctx) do
    result = QuestLog.complete(log(info), quest_id, reward, communicator, check_ctx(info, ctx))

    if ready?(info, result) do
      # The work is copied to the writer: without the unit's look at the zone's creatures, which holds all of them.
      ctx = Map.update(ctx, :unit, %{}, &BezgelorWorld.Spell.Unit.storable/1)
      {:save, fn -> as_one(info, fn -> turn_in(info, quest_id, :complete, result, ctx) end) end}
    else
      {:now, turn_in(info, quest_id, :complete, result, ctx)}
    end
  end

  @doc "The same for a quest the server hands in (`finish_beside/2`)."
  @spec hand_in_by_server(map(), non_neg_integer()) ::
          {:now, {map(), outbound()}} | {:save, (-> {:ok, {{map(), outbound()}, (-> :ok)}})}
  def hand_in_by_server(info, quest_id) do
    result = QuestLog.complete(log(info), quest_id, 0, false, server_ctx(info))

    if ready?(info, result),
      do: {:save, fn -> as_one(info, fn -> finish(info, quest_id) end) end},
      else: {:now, finish(info, quest_id)}
  end

  # Something to store, and a writer to store it.
  defp ready?(info, result), do: match?({:ok, _, _}, result) and beside?(info)

  @doc "Are this player's hand-ins stored by their writer (`BezgelorWorld.Zone.PendingSaves`)?"
  @spec beside?(map()) :: boolean()
  def beside?(info), do: PendingSaves.available?(character_id(info)) and transactional?()

  @doc """
  The player after a stored hand-in: `current` with what the hand-in changed. `saved` was worked out from `before`; what
  else happened to the player meanwhile stays. The quest log and the experience are the hand-in's alone until it is over
  (`Zone.PendingSaves`): something that changed them all the same is logged as an error, because it is lost here.
  """
  @spec saved(map(), map(), map()) :: map()
  def saved(current, before, saved) do
    slipped =
      [quests: &Map.get(&1, :quests), experience: &Map.take(&1.character, [:level, :total_xp, :rest_bonus_xp])]
      |> Enum.filter(fn {_what, read} -> read.(current) != read.(before) end)
      |> Keyword.keys()

    if slipped != [] do
      Logger.error("[Quest] Character #{character_id(current)}: #{inspect(slipped)} changed while a hand-in was being saved")
      :telemetry.execute([:bezgelor, :quest, :changed_while_saving], %{count: 1}, %{what: slipped})
    end

    # (The zone works the properties out itself on a new level: gear can have changed since.)
    current
    |> Map.merge(changed(before, Map.drop(saved, [:character, :properties])))
    |> Map.put(:character, Map.merge(current.character, changed(before.character, saved.character)))
  end

  defp changed(before, after_), do: Map.filter(after_, fn {k, v} -> Map.fetch(before, k) != {:ok, v} end)

  @doc """
  A hand-in that could not be stored: nothing was given or taken, and the player is told. `by`: who handed it in, the
  player, or the server (`hand_in_by_server/2`), which does so again at the next change of the log or the next login.
  """
  @spec not_saved(map(), non_neg_integer(), term(), :player | :server) :: {map(), outbound()}
  def not_saved(info, quest_id, reason, by) do
    {info, []} = rolled_back(info, quest_id, reason)

    next =
      case by do
        :player -> "please hand it in again."
        :server -> "it will be tried again."
      end

    text = "The server could not save this quest. Nothing was given and nothing was taken: " <> next
    {info, [player(ServerChat.system(text))]}
  end

  # The client never checks the bags before it sends ClientQuestComplete (its only check is a
  # tradeskill reward the character already has: WildStar64.exe 0x140557000), so the server refuses
  # a turn-in whose item rewards do not fit: ServerGenericError ItemInventoryFull, which the client
  # shows as "Your inventory is full". Nothing is given or taken and the quest stays Achieved.
  # `also`: what else is stored with it, given what the hand-in came to.
  defp turn_in(info, quest_id, op, result, ctx, also \\ &Function.identity/1)

  defp turn_in(info, quest_id, op, {:ok, _log, events} = result, ctx, also) do
    if rewards_fit?(info, events) do
      Process.put(:quest_turn_in, true)

      try do
        atomically(info, quest_id, op, fn -> info |> run(op, quest_id, result, ctx) |> also.() end)
      after
        Process.delete(:quest_turn_in)
      end
    else
      refused_full(info, quest_id, op, ctx)
    end
  end

  # A work order whose items left the bags after it was ready: back to what they hold, and the player is told.
  defp turn_in(info, quest_id, op, {:error, :work_order_items} = result, ctx, _also) do
    recounted = QuestLog.recount_order(log(info), quest_id, &item_count(info, &1))
    {info, out} = run(info, :recount, quest_id, recounted)
    {info, said} = run(info, op, quest_id, result, ctx)
    {info, out ++ said}
  end

  # Refused: nothing to store, so no transaction (it would wait for the player's queued writes).
  defp turn_in(info, quest_id, op, result, ctx, _also), do: run(info, op, quest_id, result, ctx)

  # The same for an accept: the items it pushes and supplies must fit (QuestLog.add cannot see the
  # bags). Refused, the quest is not taken; accepted anyway, the quest would be missing the item
  # its objectives need (bez-d1b: quest 4951 accepted with the bags full, item 12635 never given).
  defp accept_run(info, quest_id, {:ok, _log, events} = result, ctx) do
    if rewards_fit?(info, events) do
      for item_id <- StarterItems.items(quest_id) do
        Logger.info(
          "[Quest] Character #{character_id(info)} quest #{quest_id}: " <>
            "starter item #{item_id} used up on accept"
        )
      end

      run(info, :accept, quest_id, result, ctx)
    else
      refused_full(info, quest_id, :accept, ctx)
    end
  end

  # The client offers no quest it has in progress, so one that asks for a quest the log holds has lost it: it was
  # told Mentioned after Accepted, say, and lists the quest as a missed call for good (GitHub #3152). It is told
  # again where the quest stands, and why the accept did nothing.
  defp accept_run(info, quest_id, {:error, :already_in_progress} = result, ctx) do
    {info, said} = run(info, :accept, quest_id, result, ctx)
    standing = for {:send, packet} <- QuestLog.standing(log(info), quest_id), do: player(packet)
    {info, standing ++ said}
  end

  defp accept_run(info, quest_id, result, ctx), do: run(info, :accept, quest_id, result, ctx)

  # Whether the bags hold every item the turn-in gives: what it takes back (the pushed quest items)
  # leaves first, then each item reward goes in, stacking onto existing stacks before it takes a
  # free slot, as the real grants will (`Quest.ItemRewards`).
  defp rewards_fit?(info, events) do
    id = character_id(info)

    if is_integer(id) and Enum.any?(events, &item_event?/1) do
      model =
        Enum.reduce_while(events, Inventory.load(id), fn
          {kind, item_id, count}, model when kind in [:take_item, :hand_in_item] and count > 0 ->
            {:cont, Inventory.remove_count(model, item_id, count, :quest)}

          {kind, item_id, count}, model when kind in [:item, :push_item] and count > 0 ->
            fit_create(model, item_id, count)

          # A supplied item is given only when the player does not hold one (ItemRewards).
          {:supply_item, item_id, count}, model when count > 0 ->
            if Inventory.item_count(model, item_id) > 0,
              do: {:cont, model},
              else: fit_create(model, item_id, count)

          _event, model ->
            {:cont, model}
        end)

      model != :full
    else
      true
    end
  rescue
    error ->
      Logger.warning("[Quest] bag check for a turn-in failed: #{Exception.message(error)}")
      true
  end

  defp fit_create(model, item_id, count) do
    case Inventory.create(model, item_id, count, :quest) do
      {:ok, model} -> {:cont, model}
      {:error, :item_inventory_full} -> {:halt, :full}
    end
  end

  defp item_event?({kind, _item_id, count}) when kind in [:item, :push_item, :supply_item],
    do: count > 0

  defp item_event?(_event), do: false

  defp refused_full(info, quest_id, op, ctx) do
    :telemetry.execute([:bezgelor, :quest, :turn_in_refused], %{count: 1}, %{quest_id: quest_id})
    emit(info, :quest_turn_in_refused, %{quest_id: quest_id, reason: "inventory_full"})
    {info, said} = refusal(info, op, quest_id, :inventory_full, ctx)

    {info, [player(%ServerGenericError{error: ServerGenericError.item_inventory_full()}) | said]}
  end

  # Everything a refused accept or turn-in tells: the server log line (a warning, see `QuestRefusal.log_line/4`),
  # the `quest.refused` event, and one System chat line naming the reason. The chat line is sent at most once
  # per quest in `@refusal_gap_ms`, so a double click or a bot cannot flood it; the log line and the event are
  # not limited. The line is written from `QuestRefusal.text/4` over the player's current log.
  defp refusal(info, op, quest_id, reason, ctx) do
    Logger.warning(QuestRefusal.log_line(op, quest_id, reason, character_id(info)))

    emit(info, :quest_refused, %{
      quest_id: quest_id,
      op: QuestRefusal.op_name(op),
      reason: QuestRefusal.reason_name(reason)
    })

    now = System.monotonic_time(:millisecond)
    sent = Map.get(info, :quest_refusals_at, %{})

    case Map.get(sent, quest_id) do
      at when is_integer(at) and now - at < @refusal_gap_ms ->
        {info, []}

      _ ->
        text = refusal_text(op, reason, quest_id, info, ctx)
        info = Map.put(info, :quest_refusals_at, Map.put(sent, quest_id, now))
        {info, [player(ServerChat.system(text))]}
    end
  end

  # The words for a refusal. A failure in them must not take the zone down: the player gets the general line.
  defp refusal_text(op, reason, quest_id, info, ctx) do
    QuestRefusal.text(op, reason, quest_id, refusal_snap(info, ctx))
  rescue
    error ->
      Logger.error(
        "[Quest] refusal words for quest #{quest_id} failed: #{Exception.message(error)}"
      )

      "The game did not accept this. Type /c why quest #{quest_id} for details."
  end

  # What QuestRefusal reads: the log, the character, the level, the player as a spell unit and the creatures
  # the player can see (`ctx`, as the accept or turn-in was given it).
  defp refusal_snap(info, ctx) do
    %{
      log: log(info),
      character: info.character,
      level: Map.get(info.character, :level) || 1,
      unit: quest_unit(info, Map.get(ctx, :unit, %{})),
      visible: MapSet.new(Map.get(ctx, :visible_creatures, []))
    }
  end

  # A turn-in is one unit: the completion record, the experience, the credits
  # and the items are written in one database transaction, so a crash or a failed
  # write half way leaves the quest Achieved and nothing granted (the player can
  # turn it in again), and a finished turn-in can't be repeated: the rewards are
  # granted exactly once (designed; docs/design/designed-values.md, "Quests").
  # With the in-memory store (tests, no database) there is nothing to roll back.
  # A zone has it done by the character's writer (`hand_in/5`), which is in the transaction already.
  defp atomically(info, quest_id, op, fun) do
    if transactional?() and Process.get(:quest_tx) == nil do
      try do
        # The character's queued writes (quest progress, experience, loot) first:
        # the turn-in's transaction must not wait on them while holding its locks.
        case BezgelorDb.WriteBehind.transaction(character_id(info), fn -> as_one(info, fun) end) do
          {:ok, {:ok, {result, announce}}} ->
            announce.()
            result

          {:error, reason} ->
            not_saved(info, quest_id, reason, by(op))
        end
      rescue
        error -> not_saved(info, quest_id, Exception.message(error), by(op))
      end
    else
      fun.()
    end
  end

  defp by(:finish), do: :server
  defp by(_op), do: :player

  defp transactional? do
    impl = Store.impl()
    Code.ensure_loaded?(impl) and function_exported?(impl, :transactional?, 0) and impl.transactional?()
  end

  # Inside the transaction that is open: every write of `fun` belongs to it, and what `fun` announces (the event stream
  # and with it the achievements, the guild's share of the experience) is kept back for after the commit. The reputation
  # is the progress tracker's to add up: what it is owed is stored here, and the tracker takes it off when it has added
  # it, so it is given once whatever ends in between (`Progress.Tracker`).
  defp as_one(info, fun) do
    Process.put(:quest_tx, true)
    id = character_id(info)

    # The character's row first, as every other request does, then its items and its wallet.
    if is_integer(id), do: BezgelorDb.Characters.lock_for_write(id)

    {result, announce} =
      Bezgelor.Events.hold(fn ->
        result = fun.()

        case Enum.reverse(Process.get(:quest_owed, [])) do
          [_ | _] = gains when is_integer(id) ->
            ref = Ecto.UUID.generate()
            :ok = Receipts.owe(id, ref, BezgelorWorld.Progress.Owed.entry(gains))
            BezgelorWorld.Progress.publish(id, {:owed, ref, gains})

          _ ->
            :ok
        end

        result
      end)

    {:ok, {result, announce}}
  after
    Process.delete(:quest_tx)
    Process.delete(:quest_owed)
  end

  defp rolled_back(info, quest_id, reason) do
    Logger.error(
      "[Quest] Character #{Map.get(info.character, :id)} turn-in of #{quest_id} rolled back: #{inspect(reason)}; nothing was granted"
    )

    :telemetry.execute([:bezgelor, :quest, :turn_in_rolled_back], %{count: 1}, %{
      quest_id: quest_id
    })

    emit(info, :quest_turn_in_rolled_back, %{quest_id: quest_id, reason: inspect(reason)})
    {info, []}
  end

  @doc "ClientQuestSetTracked."
  @spec track(map(), non_neg_integer(), boolean()) :: {map(), outbound()}
  def track(info, quest_id, tracked),
    do: run(info, :track, quest_id, QuestLog.track(log(info), quest_id, tracked))

  @doc "ClientQuestSetIgnore: ignore a call's quest, or take it back (`QuestLog.set_ignored/3`)."
  @spec set_ignored(map(), non_neg_integer(), boolean()) :: {map(), outbound()}
  def set_ignored(info, quest_id, ignored),
    do: run(info, :ignore, quest_id, QuestLog.set_ignored(log(info), quest_id, ignored))

  @doc """
  Progress objectives of QuestObjectiveType `type` with `data`. A public event's success (CompleteEvent 25,
  `data` the event) also does the in-instance expedition quests' steps that event stands for
  (`ObjectiveRules.event_success_objectives/0`), and not a step whose `data` is a holdout of the same
  number (`BezgelorData.QuestHoldouts`).
  """
  @spec objective(map(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {map(), outbound()}
  def objective(info, type, data, progress \\ 1)

  def objective(info, 25 = type, data, progress) do
    events = ObjectiveRules.event_success_objectives()

    match? = fn _quest_id, o ->
      (o.type == type and o.data == data and not BezgelorData.QuestHoldouts.holdout?(o.id)) or
        Map.get(events, o.id) == data
    end

    run(info, :objective, type, QuestLog.objective_update_matching(log(info), match?, progress))
  end

  def objective(info, type, data, progress),
    do: run(info, :objective, type, QuestLog.objective_update(log(info), type, data, progress))

  @doc """
  The player killed (got credit for) creature `creature_id` (NexusForever
  `UnitEntity.RewardKiller`: KillCreature, KillCreature2, KillTargetGroup(s)),
  plus the kill rules of `BezgelorWorld.Quest.ObjectiveRules` (ActivateEntity by
  TargetGroup, a hidden VirtualCollect, ...) and the creature's quest item drops
  (`quest_drops/2`). A VirtualCollect whose item the kill leaves as loot moves at the
  pickup (`kill_drops/3`, `virtual_looted/4`).
  """
  # `unit_key` (the zone's key of the unit killed, or nil): an objective its activation already
  # advanced for the player does not count its death too (`QuestLog.objective_update_unless_used/5`).
  # `standing`: the units of its kill cluster that still live (`Zone.KillClusters.standing/3`), which leave a
  # cluster step open. `checklist_bit`: its QuestChecklistIdx, which a checklist step counts once.
  @spec creature_killed(map(), non_neg_integer(), term(), [non_neg_integer()], non_neg_integer() | nil) ::
          {map(), outbound()}
  def creature_killed(info, creature_id, unit_key \\ nil, standing \\ [], checklist_bit \\ nil) do
    before = log(info)
    {info, out} = kill_event(info, creature_id, unit_key, standing, checklist_bit)
    {info, imbued} = complete_imbuements(info)
    {info, drops} = give_drops(info, creature_id, nil, before)
    {info, out ++ imbued ++ drops}
  end

  @doc """
  Give the imbuement quests the worn items ask for and the log does not have, and
  finish any that is ready (`BezgelorWorld.Imbuements`). A quest done before for
  another item is taken again: the progress is each item's own.

  An open imbuement quest is in the log only while an item that asks for it is worn. Without one it could not move
  (`imbuement_worn?/2`), so it is set aside (`QuestLog.set_aside/2`), and it is back as it was when such an item is worn
  again.
  """
  @spec imbuements_changed(map()) :: {map(), outbound()}
  def imbuements_changed(info) do
    # This runs in the zone for every looted item, so it looks at what is worn in memory, and the equipment is read only
    # when a quest is to be given or finished.
    case known_worn(character_id(info)) do
      {:ok, items} ->
        {info, moved} = follow_worn(info, items)

        {info, given} =
          if quest_due?(log(info), items), do: give_and_complete(info), else: {info, []}

        {info, moved ++ given}

      :error ->
        {info, []}
    end
  end

  # Does an item ask for an imbuement quest on offer that is not under way?
  defp quest_due?(log, items) do
    accepted = QuestLog.state(:accepted)

    Enum.any?(items, fn item ->
      quest_id = Imbuements.next_quest(item)
      quest_id != nil and QuestLog.quest_state(log, quest_id) != accepted
    end)
  end

  defp follow_worn(info, items) do
    case move_imbuements(log(info), items) do
      {_log, []} -> {info, []}
      {log, events} -> run(info, :imbuements, 0, {:ok, log, events})
    end
  end

  # The log with the open imbuement quests that no worn item asks for set aside, and those set aside that one asks for
  # taken up again. An item asks for its next quest whether it is broken or not and whether the quest is on offer or not.
  defp move_imbuements(log, items) do
    asked = Imbuements.next(items)

    off =
      for id <- open_imbuements(log),
          not is_map_key(asked, id),
          do: &QuestLog.set_aside(&1, id)

    on = for {id, _quest} <- log.set_aside, is_map_key(asked, id), do: &QuestLog.take_up(&1, id)

    Enum.reduce(off ++ on, {log, []}, fn move, {log, events} ->
      {:ok, log, more} = move.(log)
      {log, events ++ more}
    end)
  end

  defp open_imbuements(log),
    do: for(%{id: id} <- QuestLog.active(log), Imbuements.quest?(id), do: id)

  # A log just loaded, as `imbuements_changed/1` would have it. Most have no such quest, and nothing is read for them.
  defp set_aside_unworn(log, character_id) do
    with [_ | _] <- open_imbuements(log),
         {:ok, items} <- known_worn(character_id) do
      log |> move_imbuements(items) |> elem(0)
    else
      _ -> log
    end
  end

  defp give_and_complete(info) do
    {info, given} =
      info
      |> worn()
      |> Imbuements.wanted()
      |> Map.keys()
      |> Enum.reduce({info, []}, fn quest_id, {info, out} ->
        {info, more} = give_imbuement(info, quest_id)
        {info, out ++ more}
      end)

    {info, done} = complete_imbuements(info)
    {info, given ++ done}
  end

  defp give_imbuement(info, quest_id) do
    log = log(info)
    completed = QuestLog.state(:completed)

    case QuestLog.quest_state(log, quest_id) do
      state when state == nil or state == completed ->
        # A completed one leaves the history first.
        forgotten = %{log | quests: Map.delete(log.quests, quest_id)}

        case QuestLog.push(forgotten, quest_id, check_ctx(info, %{})) do
          {:ok, new_log, events} ->
            events = if state == nil, do: events, else: [{:forget, quest_id} | events]
            run(info, :push, quest_id, {:ok, new_log, events})

          {:error, _reason} ->
            {info, []}
        end

      _ ->
        {info, []}
    end
  end

  # An Achieved imbuement quest counts for every worn item that asks for it, and the
  # server completes it (it has no receiver). With no such item worn it stays.
  defp complete_imbuements(info) do
    achieved = QuestLog.state(:achieved)

    ready =
      for {quest_id, %{state: ^achieved}} <- log(info).quests,
          Imbuements.quest?(quest_id),
          do: quest_id

    wanted = if ready == [], do: %{}, else: Imbuements.wanted(worn(info))

    ready
    |> Enum.filter(&Map.has_key?(wanted, &1))
    |> Enum.reduce({info, []}, fn quest_id, {info, out} ->
      {info, more} = finish_beside(info, quest_id)
      {info, out ++ more}
    end)
  end

  defp advance_imbuement(info, item) do
    progress = (item.imbuement_progress || 0) + 1

    case BezgelorDb.Inventory.set_imbuement_progress(item.id, progress) do
      {:ok, _} ->
        Logger.info(
          "[Imbuement] Character #{character_id(info)} item #{item.item_id}: imbuement #{progress} done"
        )

      error ->
        Logger.error("[Imbuement] Could not save item #{item.id}: #{inspect(error)}")
    end
  end

  defp worn(info) do
    case character_id(info) do
      id when is_integer(id) -> BezgelorWorld.Spell.PlayerProperties.equipped_items(%{id: id})
      _ -> []
    end
  end

  # The Item2 ids worn (`worn_items/1`).
  defp worn_item_ids(info), do: Enum.map(worn_items(info), & &1.item_id)

  # What is worn, from `BezgelorDb.WornCache`; [] without a character or on error, as `worn/1`.
  defp worn_items(info) do
    case known_worn(character_id(info)) do
      {:ok, items} -> items
      :error -> []
    end
  end

  # The same, where nothing worn is not the same as not known.
  defp known_worn(id) when is_integer(id) do
    {:ok, BezgelorDb.WornCache.equipped(id)}
  rescue
    error ->
      Logger.debug("No equipment for character #{id}: #{Exception.message(error)}")
      :error
  catch
    :exit, reason ->
      Logger.debug("No equipment for character #{id}: #{inspect(reason)}")
      :error
  end

  defp known_worn(_id), do: :error

  # A step of an imbuement quest counts only while an item asking for it next is worn.
  defp imbuement_worn?(info, quest_id),
    do: not Imbuements.quest?(quest_id) or Map.has_key?(Imbuements.next(worn(info)), quest_id)

  # `owner`: the guid of the unit the items were collected from (an activation), nil for a kill.
  # `before`: the quest log before the kill or use was counted (`quest_drops/3`).
  defp give_drops(info, creature_id, owner, before) do
    info
    |> quest_drops(creature_id, before)
    |> Enum.reduce({info, []}, fn {item_id, count}, {info, acc} ->
      {info, more} = perform(info, {:quest_drop, item_id, count})
      {info, acc ++ more ++ collected_flight(info, owner, item_id, count, more)}
    end)
  end

  # A quest item collected from a unit flies from the unit to the player (issue 1666): the
  # client draws the flight in its ServerLootGrant handler (WildStar64.exe 0x1403db050, which
  # calls 0x1403dab40 with the owner unit and the looter). When no unit has the grant's
  # LootUnitId it flies a Spell4ClientMissile from the owner to the looter: 3956
  # (Icon_Missle_Collectable, a VisualEffect with sounds) for a CollectableUnit (EntityType 8),
  # else 3898 carrying the item's LootPinataInfo model. The LootUnitId is a fresh object id that
  # no unit has: a unit with that id would be destroyed by the client. The handler also fires
  # LootTakenBy for that id, which the stock LootConfirm ignores (no such row), and the item
  # itself still arrives by ServerItemAdd. Sent only when the item went in (no ServerItemError).
  defp collected_flight(info, owner, item_id, count, packets)
       when is_integer(owner) and owner > 0 do
    with looter when is_integer(looter) <- Map.get(info, :guid),
         false <- Enum.any?(packets, &match?({:player, :server_item_error, _}, &1)),
         true <- packets != [] do
      [
        player(%ServerLootGrant{
          owner_unit_id: owner,
          looter_unit_id: looter,
          item: %LootItem{
            loot_unit_id: BezgelorWorld.WorldManager.generate_guid(:object),
            type: :static_item,
            item_id: item_id,
            amount: count
          }
        })
      ]
    else
      _ -> []
    end
  end

  defp collected_flight(_info, _owner, _item_id, _count, _packets), do: []

  # The same flight for the virtual items a use counted (VirtualCollect, 32): the pile of Mudcrawler Bones of "Moodoo
  # Voodoo" (6667) goes, and a gold orb flies from it to the player just after the tracker has moved
  # (https://www.youtube.com/watch?v=RY8AU5eXZic&t=79). Only from a CollectableUnit (Creature2 CreationTypeEnum 8),
  # as the pile is: the client flies the orb from no other unit. From another it can fly a model it finds for the
  # virtual item, or a generic one (0x1403da850); sending nothing then is our choice. A hidden step's count stays unseen.
  @collectable_unit 8
  defp virtual_flights(%{guid: looter} = info, creature_id, owner, before)
       when is_integer(owner) and owner > 0 and is_integer(looter) do
    with [_ | _] = counted <- virtual_counted(before, log(info)),
         {:ok, %{CreationTypeEnum: @collectable_unit}} <-
           BezgelorData.Store.get_creature_full(creature_id) do
      for {virtual_id, count} <- counted do
        player(%ServerLootGrant{
          owner_unit_id: owner,
          looter_unit_id: looter,
          item: %LootItem{
            loot_unit_id: BezgelorWorld.WorldManager.generate_guid(:object),
            type: :virtual_item,
            item_id: virtual_id,
            amount: count
          }
        })
      end
    else
      _ -> []
    end
  end

  defp virtual_flights(_info, _creature_id, _owner, _before), do: []

  # What the shown VirtualCollect steps of the accepted quests gained between two logs, `{virtual item, pieces}`, once
  # for an item.
  defp virtual_counted(before, now) do
    gained =
      for {quest, info_q} <- accepted_quests(before),
          %{objectives: counts} <- [Map.get(now.quests, quest.id)],
          {%{type: 32} = o, index} <- Enum.with_index(info_q.objectives),
          not Info.hidden?(o),
          n = Enum.at(counts, index, 0) - Enum.at(quest.objectives, index, 0),
          n > 0,
          do: {o.data, n}

    Enum.uniq_by(gained, &elem(&1, 0))
  end

  @doc """
  The player interacted with a visible creature (NexusForever
  `ClientEntityInteractionHandler`: ActivateEntity, TalkTo, TalkToTargetGroup),
  with the TargetGroup rules of `BezgelorWorld.Quest.ObjectiveRules`.
  `unit_guid` (the used unit's guid) makes an ActivateEntity objective count
  the unit once per player (bez-n4e, see `activated/3`).
  """
  @spec interacted(map(), non_neg_integer(), term(), non_neg_integer() | nil) ::
          {map(), outbound()}
  def interacted(info, creature_id, unit_guid \\ nil, checklist_bit \\ nil) do
    {info, out} = creature_event(info, {:interact, creature_id}, unit_guid, checklist_bit)
    {info, handed} = hand_in_designed(info, creature_id)
    {info, out ++ handed}
  end

  # The quests a designed call started (`designed_calls/2`) that the creature receives and the player has
  # Achieved: completed as a talk to the receiver does. The client's own hand-in dialog is not offered for
  # them (Prerequisite 6232 on the quest and its M.A.C.; the M.A.C. answers as a Trainer, type 0x2A), and
  # the interaction reaches the zone whatever its type. A call taken out keeps this for the players who
  # already hold its quest (`DesignedCalls.retired_quest_ids/0`: 8944, started in 1.2.1 and 1.2.2).
  defp hand_in_designed(info, creature_id) do
    for quest_id <- DesignedCalls.quest_ids() ++ DesignedCalls.retired_quest_ids(),
        creature_id in Relations.receivers(quest_id),
        QuestLog.quest_state(log(info), quest_id) == QuestLog.state(:achieved),
        reduce: {info, []} do
      {info, out} ->
        {info, more} = finish_beside(info, quest_id)
        {info, out ++ more}
    end
  end

  @doc """
  The player activated (used) a visible creature, e.g. freed a Trapped
  Survivor (ClientActivateUnitCast). NexusForever's ClientActivateUnitCastHandler
  updates ActivateEntity and ActivateTargetGroup; this adds ActivateEntity2,
  SucceedCSI ("interacting with object after succeeding a ClientSideInteraction
  event", data = the creature, the second most common objective type, which
  NexusForever never updates), ActivateTargetGroupChecklist, VirtualCollect
  and the other rules of `BezgelorWorld.Quest.ObjectiveRules`.

  An ActivateEntity objective counts the unit `unit_guid` once per player
  (bez-n4e: "Disarm $m(creature=24251)", quest 5593 objective 8247, credited
  the same mine on every press): the guid is spent for each objective it
  progressed, in `info.used_units`, and a further activation of the same unit
  credits nothing. `unit_guid` nil (a caller without a unit, a test) keeps the
  old every-activation-counts behaviour, and so do kills (`creature_killed/2`).

  `checklist_bit` is the unit's QuestChecklistIdx (its spawn's, sent in ServerEntityCreate):
  a checklist objective (`Info.checklist?/1`) records that bit, which is how the client
  knows this unit is done (`QuestLog.wire_progress/3`), and a unit whose bit is set
  credits it nothing more.
  """
  @spec activated(
          map(),
          non_neg_integer(),
          term(),
          non_neg_integer() | nil,
          non_neg_integer() | nil
        ) ::
          {map(), outbound()}
  def activated(info, creature_id, unit_guid \\ nil, checklist_bit \\ nil, owner \\ nil) do
    before = log(info)
    {info, out} = creature_event(info, {:activate, creature_id}, unit_guid, checklist_bit)
    out = out ++ virtual_flights(info, creature_id, owner, before)
    {info, ordered} = ordered_activation(info, creature_id)
    {info, imbued} = complete_imbuements(info)
    # Collecting from a source is also a way to get its quest item: the
    # Loftite Crystals of "By Leaps and Bounds" (faction 219, not attackable)
    # are collected "by jumping through" them, never killed. `owner`, the used
    # unit's guid, is where the item flies from (`collected_flight/5`).
    {info, drops} = give_drops(info, creature_id, owner, before)
    {info, out ++ ordered ++ imbued ++ drops}
  end

  @doc """
  The player's scanbot scanned a unit of `creature_id`: the steps done by scanning it count it
  (`BezgelorWorld.Quest.ScanSteps`), once per unit, as `activated/5` does a used one.
  """
  @spec scanned(map(), non_neg_integer(), term(), non_neg_integer() | nil) :: {map(), outbound()}
  def scanned(info, creature_id, unit_key, checklist_bit) do
    match? = fn quest_id, o -> ScanSteps.counts?(quest_id, o.id, creature_id) end
    credit_unit(info, :scan, creature_id, match?, unit_key, checklist_bit)
  end

  @doc """
  The player did a home's quest action: used, at residence `residence` (`%{id, owner_id}`, nil when
  unknown), the prop of creature `creature_id` (`BezgelorWorld.Quest.ResidenceSteps`: the caroling
  microphone of Commercial Caroling 10459/10460, the candy bowl of Trick or Treat 9732/9772).

  A home's step counts once per home and not at the player's own home ("around the properties of your
  fellows"). The home is the unit the step counts: its residence id keys the record
  (`QuestLog.objective_update_by_unit/5`), so singing at the same home again counts nothing, and its
  bit in the step's mask is the home's own (`ResidenceSteps.bit/1`), which the client reads to retire
  that home's prop. `residence` nil (a prop whose home the zone does not know) counts as a plain
  unit, once per run of the server, as an activation without a unit does.

  The step is not credited by `activated/5` (`ObjectiveRules.matches?/3` leaves a housing step out);
  `BezgelorWorld.Zone.Instance` calls this after a successful activation of a placed prop.
  """
  @spec residence_acted(map(), non_neg_integer(), map() | nil) :: {map(), outbound()}
  def residence_acted(info, creature_id, residence) do
    player = character_id(info)

    if is_integer(player) and is_integer(Map.get(residence || %{}, :owner_id)) and
         Map.get(residence, :owner_id) == player do
      {info, []}
    else
      groups = MapSet.new(Relations.target_groups(creature_id))
      bit = ResidenceSteps.bit(Map.get(residence || %{}, :id))

      # Three elements: a `{key, period_ms}` pair would read the home's id as a period
      # (`QuestLog.ref_key/1`), so every home would be one unit and only the first would count.
      unit_key =
        case Map.get(residence || %{}, :id) do
          id when is_integer(id) -> {:residence, id, :visited}
          _ -> creature_id
        end

      match? = fn _quest_id, o ->
        ResidenceSteps.housing_step?(o) and Map.get(o, :data, 0) in groups
      end

      result = QuestLog.objective_update_by_unit(log(info), match?, 1, unit_key, bit)
      run(info, :activate, creature_id, result)
    end
  end

  # An objective whose units are used in the order its text gives (`ObjectiveRules.activation_order/1`:
  # "... in this order: 4, 2, 5, 1, 3", Bug Zapper 6891, #1447). How far the player is along the order is
  # kept in `info.activation_orders` (objective id => units used in order so far, for the zone's life
  # of the player), and the objective counts once its last unit is used. A unit out of order starts
  # the order again, at its second step when that unit is the first (designed: docs/design/designed-values.md,
  # Quests, "Units used in a set order").
  defp ordered_activation(info, creature_id) do
    log = log(info)

    steps =
      for {quest, info_q} <- accepted_quests(log),
          {o, index} <- Enum.with_index(info_q.objectives),
          order = ObjectiveRules.activation_order(o),
          is_list(order) and creature_id in order,
          QuestLog.objective_active?(log, quest.id, index),
          do: {o.id, order}

    Enum.reduce(steps, {info, []}, fn {objective_id, order}, {info, out} ->
      orders = Map.get(info, :activation_orders, %{})

      done =
        cond do
          Enum.at(order, Map.get(orders, objective_id, 0)) == creature_id ->
            Map.get(orders, objective_id, 0) + 1

          hd(order) == creature_id ->
            1

          true ->
            0
        end

      if done == length(order) do
        info = Map.put(info, :activation_orders, Map.delete(orders, objective_id))
        match? = fn _quest_id, o -> o.id == objective_id end
        result = QuestLog.objective_update_matching(log(info), match?, 1)
        {info, more} = run(info, :activate, creature_id, result)
        {info, out ++ more}
      else
        {Map.put(info, :activation_orders, Map.put(orders, objective_id, done)), out}
      end
    end)
  end

  @doc """
  The player played emote `emote_id` (ClientEmote, an Emotes id) at a visible creature, or near
  one: every objective whose text names that emote and that names the creature
  (`BezgelorWorld.Quest.ObjectiveRules.emote_matches?/4`) counts it, once per unit and player as
  an activation does (`activated/4`, bez-n4e). "Shout at Tempest Refuge Citizens" (7562),
  "Perform a /kneel before the Spectre of Despair" (18563), "Bribe the Kastwagen (/makeitrain)"
  (21529): every emote objective, whatever its quest.
  """
  @spec emoted(map(), non_neg_integer(), non_neg_integer(), term(), non_neg_integer() | nil) ::
          {map(), outbound()}
  def emoted(info, creature_id, emote_id, unit_key \\ nil, checklist_bit \\ nil) do
    groups = MapSet.new(Relations.target_groups(creature_id))

    match? = fn _quest_id, o ->
      ObjectiveRules.emote_matches?(o, creature_id, emote_id, groups)
    end

    credit_unit(info, :emote, creature_id, match?, unit_key, checklist_bit)
  end

  @doc """
  Would emote `emote_id` at creature `creature_id` (the unit `unit_key`) advance an objective of
  the player's quests that the unit has not been counted for yet? The zone uses it to pick, for
  an emote with no target, the nearest unit that would be credited.
  """
  @spec emote_credits?(map(), non_neg_integer(), non_neg_integer(), term()) :: boolean()
  def emote_credits?(info, creature_id, emote_id, unit_key) do
    groups = MapSet.new(Relations.target_groups(creature_id))

    Enum.any?(accepted_quests(log(info)), fn {quest, info_q} ->
      info_q.objectives
      |> Enum.with_index()
      |> Enum.any?(fn {o, index} ->
        Enum.at(quest.objectives, index, 0) < Info.max_progress(o) and
          (Info.counts_again?(o) or not QuestLog.unit_used?(quest, o.id, unit_key)) and
          ObjectiveRules.emote_matches?(o, creature_id, emote_id, groups)
      end)
    end)
  end

  @doc """
  The player bought Item2 `item_id` from vendor creature `vendor_creature_id`: VirtualCollect
  objectives whose TargetGroup holds the vendor and whose virtual item is the item's twin,
  or scripted objectives that name the exact vendor and item
  (`BezgelorWorld.Quest.ObjectiveRules.purchase_matches?/4`).
  """
  @spec purchased(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def purchased(info, vendor_creature_id, item_id) do
    groups = MapSet.new(Relations.target_groups(vendor_creature_id))

    match? = fn _quest_id, o ->
      ObjectiveRules.purchase_matches?(o, item_id, groups, vendor_creature_id)
    end

    run(
      info,
      :purchase,
      vendor_creature_id,
      QuestLog.objective_update_matching(log(info), match?, 1)
    )
  end

  @doc """
  The player took Item2 `item_id` from the account inventory into the character (ClientAccountItemTake,
  `BezgelorWorld.Account.Items.take/2`): the objectives that send the player to the In-Game Store for that
  item (`Purchase "Title: Smart Shopper" ... and redeem it to your character inventory`, Learning to Shop
  10510; `BezgelorWorld.Quest.ObjectiveRules.redeem_matches?/2`). A designed stand-in, not retail evidence
  (bez-5n9o).
  """
  @spec redeemed(map(), non_neg_integer()) :: {map(), outbound()}
  def redeemed(info, item_id) do
    match? = fn _quest_id, o -> ObjectiveRules.redeem_matches?(o, item_id) end
    run(info, :redeem, item_id, QuestLog.objective_update_matching(log(info), match?, 1))
  end

  @doc """
  The player has Item2 `item_ids` equipped: the objectives whose text asks to equip one of them ("Equip the
  $(item=12631)", the Novice's Laser Pickaxe of Celestion Mining Expedition 9031;
  `BezgelorWorld.Quest.ObjectiveRules.equips?/2`) are done. Pure; `equipment_changed/1` reads the equipment.
  """
  @spec equipped(map(), [non_neg_integer()]) :: {map(), outbound()}
  def equipped(info, item_ids) do
    match? = fn _quest_id, o -> ObjectiveRules.equips?(o, item_ids) end

    run(info, :equip, 0, QuestLog.objective_update_matching(log(info), match?, 1))
  end

  @doc """
  The player's equipment may have changed (an inventory operation, a quest accepted): `equipped/2` with what the
  character has equipped. The equipment is read only when an accepted quest asks to equip an item.
  """
  @spec equipment_changed(map()) :: {map(), outbound()}
  def equipment_changed(info) do
    wanted? =
      Enum.any?(accepted_quests(log(info)), fn {_quest, info_q} ->
        Enum.any?(info_q.objectives, &ObjectiveRules.equip_item/1)
      end)

    case {wanted?, character_id(info)} do
      {true, id} when is_integer(id) ->
        equipped(info, worn_item_ids(info))

      _ ->
        {info, []}
    end
  end

  # An activation or interaction counts a unit once per player and objective
  # (bez-n4e; every objective type since the unit-use rework: VirtualCollect,
  # the target-group checklists and GatherResource could all be completed by
  # pressing one unit N times). The unit is recorded in the quest
  # (`QuestLog.objective_update_by_unit/4`, `quest.used_units`) and saved with
  # its progress, so it holds across a relog or a zone change for the life of
  # the quest. An objective records the unit when it moves, or when the use left
  # its item as loot (`use_dropped/3`), so sequential steps
  # sharing a unit ("Use Prototype Veggie Cannon 2.0 ... 5.0", quest 2716) still
  # chain on the same unit. `unit_key` nil (a caller without a unit, a test)
  # keeps the every-activation-counts behaviour, and so do kills.
  defp creature_event(info, {kind, creature_id} = event, unit_key, checklist_bit) do
    groups = MapSet.new(Relations.target_groups(creature_id))

    # (A step whose item the use leaves as loot moves at the pickup: `use_drops/3`, `virtual_looted/4`.)
    match? = fn quest_id, o ->
      ObjectiveRules.matches?(o, event, groups) and imbuement_worn?(info, quest_id) and
        not (kind == :activate and KillDrops.use_leaves?(o, creature_id)) and
        not StepPlaces.elsewhere?(o.id, unit_key) and
        TempleCircuit.counts?(o, log(info).quests[quest_id], creature_id, checklist_bit)
    end

    {info, out} = credit_unit(info, kind, creature_id, match?, unit_key, checklist_bit)

    # In A Meeting in Darkness, the successful totem activation opens the demonstration.
    # Give it the existing totem credit even if the player stands still after the cast.
    if event == {:activate, 33_624} and out != [] do
      demonstration? = fn quest_id, objective ->
        quest_id == 5925 and objective.id == 12_905 and match?.(quest_id, objective)
      end

      {info, follow_up} =
        credit_unit(info, kind, creature_id, demonstration?, unit_key, checklist_bit)

      {info, out ++ follow_up}
    else
      {info, out}
    end
  end

  defp kill_event(info, creature_id, unit_key, standing, checklist_bit) do
    groups = MapSet.new(Relations.target_groups(creature_id))

    # (A step whose item the kill leaves as loot moves at the pickup: `kill_drops/3`, `virtual_looted/4`.)
    match? = fn quest_id, o ->
      not KillDrops.drops?(o) and ObjectiveRules.matches?(o, {:kill, creature_id}, groups) and
        not KillClusters.unfinished?(o, creature_id, standing) and
        imbuement_worn?(info, quest_id)
    end

    # A kill carries its creature, so a dynamic kill objective weighs it (`credit_unit/6`); a primal crystal gives
    # all its fragments as it breaks (`ObjectiveRules.crystal_item/1`).
    progress =
      if ObjectiveRules.crystal_item(creature_id),
        do: use_progress(creature_id),
        else: {:kill, creature_id}

    result = QuestLog.objective_update_unless_used(log(info), match?, progress, unit_key, checklist_bit)
    {info, out} = run(info, :kill, creature_id, result)

    # A step the kill itself opened and that the same kill does too ("Destroy Trilius Pates" after a "Check on" he did not live to give,
    # `ObjectiveRules.follow_on_kill?/1`): offered the kill once more.
    if ObjectiveRules.follow_on_unit?(creature_id) do
      follow_on? = fn quest_id, o -> ObjectiveRules.follow_on_kill?(o.id) and match?.(quest_id, o) end
      {info, more} = run(info, :kill, creature_id, QuestLog.objective_update_matching(log(info), follow_on?, {:kill, creature_id}))
      {info, out ++ more}
    else
      {info, out}
    end
  end

  defp use_progress(creature_id) do
    case KillDrops.collected_pieces(creature_id) || ObjectiveRules.pieces(creature_id) do
      1 -> 1
      n -> {:pieces, n}
    end
  end

  defp credit_unit(info, kind, creature_id, match?, unit_key, checklist_bit) do
    # A kill carries its creature: a dynamic kill objective weighs it by the creature's
    # rank, its XpMultiplier (`BezgelorWorld.Quest.KillCredit`); everything else counts it as 1, but for a used
    # object that holds several (`ObjectiveRules.pieces/1`, `KillDrops.collected_pieces/2`).
    progress = if kind == :kill, do: {:kill, creature_id}, else: use_progress(creature_id)

    result =
      if unit_key == nil,
        do: QuestLog.objective_update_matching(log(info), match?, progress),
        else: QuestLog.objective_update_by_unit(log(info), match?, progress, unit_key, checklist_bit)

    run(info, kind, creature_id, result)
  end

  @doc """
  Quest items a kill of `creature_id` drops for the player: one of each
  CollectItem objective's item whose targetGroupIdRewardPane holds the
  creature, while the objective is short of items ("Collect Pure Loftite
  Fragments" from Loftite Crystals, TargetGroup 7534; "Tooth of Chompy" from
  Chompy the Devourer). No client table or NexusForever data says what drops
  quest items or how often, so this is a design: every kill or activation of
  a named source gives one until the objective has its count. Tougher
  creatures give more ("Tougher enemies now drop additional quest items for
  faster quest progression", Carbine patch 02/03/2015): the creature's
  XpMultiplier rounded (a Superior 2, a Prime 3), never more than the
  objective still needs.

  The same goes for the creatures an archived page saw dropping the objective's
  quest item beyond its TargetGroup (`BezgelorData.Store.collect_drops/1`: the
  Shoveljaw Boulderbacks and Crushers for the Pure Loftite Fragments of "By Leaps
  and Bounds", a designed value, docs/design/designed-values.md, "Collect item
  drops").

  A kill also drops a quest's starter item when the creature is one of its
  droppers (`BezgelorData.Store.quest_starter_drops/1`): the item that starts a
  quest with no giver is a trophy the creature carries (a designed value,
  docs/design/designed-values.md, "Quest starter drops"). It drops once, only
  while the player has neither the item in the bags nor the quest in the log
  (a Completed quest counts as in the log unless it is repeatable), and only
  when the quest's own condition on other quests was met before this kill
  (`starter_open?/2`, read in `before`, the log of that moment) and no
  alternative of the quest is taken or done: the kill a bounty asks for does not
  also drop the trophy of the bounty's twin.
  """
  @spec quest_drops(map(), non_neg_integer(), QuestLog.t() | nil) :: [{non_neg_integer(), pos_integer()}]
  def quest_drops(info, creature_id, before \\ nil) do
    groups = Relations.target_groups(creature_id)

    designed =
      MapSet.new(BezgelorData.Store.collect_drops(creature_id), &{&1.quest_id, &1.objective_id})

    collect =
      for {quest, info_q} <- accepted_quests(log(info)),
          {o, index} <- Enum.with_index(info_q.objectives),
          o.type == @collect_item,
          (o.target_group != 0 and o.target_group in groups) or
            MapSet.member?(designed, {info_q.id, o.id}),
          Enum.at(quest.objectives, index, 0) < o.count,
          uniq: true,
          do:
            {o.data, min(drop_count(creature_id), o.count - Enum.at(quest.objectives, index, 0))}

    Enum.uniq(collect ++ starter_drops(info, creature_id, before || log(info)) ++ item_drops(info, creature_id))
  end

  # The items a creature drops that no table names (`BezgelorData.Store.creature_item_drops/1`): the
  # Humanoid Skull the pikes of the Bloodfire Blood Ritual ask for, from the Deadwind and Shadeleaf
  # humanoids that an archived page saw dropping it, and the Animal Skull they take as well, from the
  # animals of Deradune (a guess). A kill rolls the entry's chance and
  # gives one, only while the player holds none (a designed value, docs/design/designed-values.md,
  # "Creature item drops").
  defp item_drops(info, creature_id) do
    case BezgelorData.Store.creature_item_drops(creature_id) do
      [] ->
        []

      drops ->
        for {:ok, held} <- [held_items(info)],
            %{item_id: item_id, chance: chance} <- drops,
            not MapSet.member?(held, item_id),
            :rand.uniform() < chance,
            do: {item_id, 1}
    end
  end

  # The starter items of the quests creature `creature_id` drops (one of each).
  defp starter_drops(info, creature_id, before) do
    case BezgelorData.Store.quest_starter_drops(creature_id) do
      [] ->
        []

      starter ->
        log = log(info)

        for {:ok, held} <- [held_items(info)],
            {quest_id, item_id} <- starter,
            starter_wanted?(log, quest_id),
            starter_suits?(info, quest_id),
            starter_open?(quest_id, before),
            not MapSet.member?(held, item_id),
            do: {item_id, 1}
    end
  end

  # The player is of the faction, race and class the quest asks for (not its level: the item waits
  # in the bags until the player is ready). The item of a quest the character can never take would
  # sit in the bags for good, costing a slot for nothing. A character record without these facts
  # (a test's) passes.
  defp starter_suits?(info, quest_id) do
    character = info.character

    with {:ok, info_q} <- Info.get(quest_id),
         faction when not is_nil(faction) <- Map.get(character, :faction_id),
         race when not is_nil(race) <- Map.get(character, :race),
         class when not is_nil(class) <- Map.get(character, :class) do
      QuestLog.suits?(info_q, %{faction: faction, race: race, class: class, level: 100})
    else
      :error -> false
      nil -> true
    end
  end

  # The quest's Prerequisite entry, when it asks only for the state of other quests, is met in `before`.
  # "WANTED: The Crazed Zubblehead" is two quests: 9041 from the wanted board, and 9042 from the tooth the
  # Zubblehead drops, whose entry asks that 9041 is not Accepted. Read after the kill, 9041 is Achieved, the
  # tooth dropped, and the same bounty was handed in twice (GitHub #2350). 5477, 5939, 6510 and 7026 are the
  # item's half of such a pair too; 7349 waits for an earlier quest. Any other kind of condition is left to
  # the accept.
  #
  # The halves of other bounties name each other as alternatives instead ("Topple the Colossus": 5160 from
  # Thermock Hold's board, 8958 from Hagus's rib, #233): while one is in the log or done, the accept refuses the other
  # (`QuestLog.shut_out_by/3`), and its trophy would only lie in the bags.
  defp starter_open?(quest_id, before) do
    case Info.get(quest_id) do
      {:ok, info_q} ->
        QuestLog.shut_out_by(before, info_q) == [] and quest_states_met?(info_q, before)

      :error ->
        true
    end
  end

  defp quest_states_met?(info_q, before) do
    with id when is_integer(id) and id > 0 <- Info.field(info_q, :prerequisiteId),
         {:ok, row} <- BezgelorData.Store.get_prerequisite(id),
         true <- only_quest_states?(row) do
      Prerequisite.met?(id, %{quests: before})
    else
      _ -> true
    end
  end

  @prerequisite_quest_state 6
  defp only_quest_states?(row) do
    types = for key <- [:prerequisiteTypeId0, :prerequisiteTypeId1, :prerequisiteTypeId2], do: Map.get(row, key) || 0
    Enum.any?(types, &(&1 != 0)) and Enum.all?(types, &(&1 in [0, @prerequisite_quest_state]))
  end

  # The player can still take the quest: it is not in the log (nor saved and unread), or it is Completed and repeatable.
  defp starter_wanted?(log, quest_id) do
    case QuestLog.quest_state(log, quest_id) do
      nil ->
        QuestLog.loaded?(log, quest_id)

      state ->
        state == QuestLog.state(:completed) and repeatable?(quest_id)
    end
  end

  defp repeatable?(quest_id) do
    case Info.get(quest_id) do
      {:ok, info_q} -> Info.take_again?(info_q)
      :error -> false
    end
  end

  # 1 for creatures of ordinary rank, more for the tougher ones (see `quest_drops/2`).
  defp drop_count(creature_id) do
    max(1, round(BezgelorWorld.CreatureProperties.property(creature_id, 1, 131)))
  end

  # Whether the player holds `item_id` in the bags (read only when an accept asks: a quest with a
  # starter item, `QuestLog.check_starter/2`).
  defp holds_item?(info, item_id), do: item_count(info, item_id) > 0

  defp item_count(info, item_id) do
    case character_id(info) do
      nil -> 0
      id -> Inventory.item_count(Inventory.load(id), item_id)
    end
  end

  # The item ids in the player's bags, or that they could not be read (`Zone.Stored`): what is asked of them is then
  # not known, so a kill drops nothing the player might hold.
  defp held_items(info) do
    case character_id(info) do
      nil -> {:ok, MapSet.new()}
      id -> Stored.read("bags", id, fn -> id |> Inventory.load() |> Inventory.items() |> MapSet.new(& &1.item_id) end)
    end
  end

  @doc """
  Items in the player's bags changed (`item_ids`, or `:all`) outside a quest change (an inventory
  message, mail, an item used up, a command): CollectItem objectives for them track how many the
  player has (they go down again if items are lost before the quest is Achieved), and a supplied
  quest item an Accepted quest is missing is given now if the bags have room (`resupply/1`).
  """
  @spec items_changed(map(), [non_neg_integer()] | :all) :: {map(), outbound()}
  def items_changed(info, item_ids) do
    {info, out} = collected_changed(info, item_ids)
    {info, more} = resupply(info)
    {info, used} = release_starters(info)
    {info, out ++ more ++ used}
  end

  # A starter item the quest's units ask the player not to hold (`Quest.StarterItems`), still held
  # with the quest taken: the accept before the rule kept it, and the quest's units were never
  # offered (Motherly Love 4975, reports 2152, 2243, 2311, 2333). Taken when the bags change and
  # on a zone change, as the supply above is given.
  defp release_starters(info) do
    wanted =
      for {quest, _info_q} <- accepted_quests(log(info)),
          item_id <- StarterItems.items(quest.id),
          uniq: true,
          do: item_id

    with [_ | _] <- wanted,
         id when is_integer(id) <- character_id(info) do
      model = Inventory.load(id)
      held =
        for item_id <- wanted,
            Inventory.item_count(model, item_id) > 0,
            do: {:take_item, item_id, 1}

      if held == [] do
        {info, []}
      else
        Logger.info(
          "[Quest] Character #{id} still holds starter items its quests use up: " <>
            inspect(wanted)
        )
        run(info, :resupply, id, {:ok, log(info), held})
      end
    else
      _ -> {info, []}
    end
  rescue
    error ->
      Logger.warning("[Quest] taking used-up starter items failed: #{Exception.message(error)}")
      {info, []}
  end

  # A quest-gated item the server supplies on accept (`QuestLog.add/2`, `{:supply_item, ...}`) that an
  # Accepted quest needs and the bags do not hold, given again once it fits (a design,
  # docs/design/designed-values.md, Quests). The accept is refused when the item does not fit
  # (`accept_run/3`), but a quest taken before that refusal existed, one a tester command or a script
  # added with the bags full, or one whose item was destroyed has no other way to get it: the quest
  # could never progress (bez-d1b: "Up, Up, and Away" 3769 and "Fiery Vengeance" 4743 were left
  # Accepted without items 6938 and 12444). Checked when the bags change and on a zone change; with
  # the bags still full nothing is given and nothing is sent, so a full bag does not repeat an error.
  # Supplied items are reusable clickies the quest takes back on completion or abandon, so giving one
  # again gives nothing extra.
  defp resupply(info) do
    wanted =
      for {_quest, info_q} <- accepted_quests(log(info)),
          item_id <- Info.activation_items(info_q),
          uniq: true,
          do: item_id

    with [_ | _] <- wanted,
         id when is_integer(id) <- character_id(info) do
      {_model, events} =
        Enum.reduce(wanted, {Inventory.load(id), []}, fn item_id, {model, events} ->
          if Inventory.item_count(model, item_id) > 0 do
            {model, events}
          else
            case Inventory.create(model, item_id, 1, :quest) do
              {:ok, model} -> {model, events ++ [{:supply_item, item_id, 1}]}
              {:error, _reason} -> {model, events}
            end
          end
        end)

      if events == [] do
        {info, []}
      else
        items = for {_, item_id, _} <- events, do: item_id

        Logger.info(
          "[Quest] Character #{id} given the supplied quest items it was missing: #{inspect(items)}"
        )

        run(info, :resupply, id, {:ok, log(info), events})
      end
    else
      _ -> {info, []}
    end
  rescue
    error ->
      Logger.warning("[Quest] supplying missing quest items failed: #{Exception.message(error)}")
      {info, []}
  end

  # CollectItem objectives recount `item_ids` (or `:all`) from the bags and, for crafting
  # materials, the supply satchel (gathered and looted materials go there). Bags or a satchel that could
  # not be read say nothing about the objectives: they stay as they are and all are counted a little later.
  defp collected_changed(%{recount_due: true} = info, :all),
    do: info |> Map.delete(:recount_due) |> collected_changed(:all)

  defp collected_changed(info, item_ids) do
    wanted =
      for {quest, info_q} <- accepted_quests(log(info)),
          o <- info_q.objectives,
          item = WorkOrders.item(o, quest),
          item != nil and (item_ids == :all or item in item_ids),
          uniq: true,
          do: item

    case {wanted, character_id(info)} do
      {[], _} ->
        {info, []}

      {_, nil} ->
        {info, []}

      {wanted, id} ->
        satchel? = Enum.any?(wanted, &SupplySatchel.material_id/1)
        read = fn -> {Inventory.load(id), if(satchel?, do: SupplySatchel.load(id), else: %{})} end

        # (In a hand-in the read belongs to its transaction: a failed one ends it, and nothing is stored.)
        case if(Process.get(:quest_tx), do: {:ok, read.()}, else: Stored.read("bags", id, read)) do
          {:ok, {model, satchel}} ->
            Enum.reduce(wanted, {info, []}, fn item_id, {info, out} ->
              count = Inventory.item_count(model, item_id) + SupplySatchel.count(satchel, item_id)
              quests = log(info).quests
              match? = fn quest_id, o -> WorkOrders.item(o, quests[quest_id]) == item_id end

              {info, more} =
                run(info, :collect, item_id, QuestLog.objective_set(log(info), match?, count))

              {info, out ++ more}
            end)

          {:error, :unavailable} ->
            {recount_later(info), []}
        end
    end
  end

  # Once per failed read, not once per item (the zone's own process: `Zone.Instance`).
  defp recount_later(%{recount_due: true} = info), do: info

  defp recount_later(info) do
    Process.send_after(self(), {:recount_items, Map.get(info, :guid)}, Stored.retry_ms())
    Map.put(info, :recount_due, true)
  end

  @doc """
  The player is at `position` in world `world_id`: location objectives
  (EnterArea, ActivateEntity with only a map marker; see
  `BezgelorWorld.Quest.ObjectiveRules.location_objective?/1`) whose marker it
  is inside are done, and so are EnterZone objectives whose WorldZone
  (`ObjectiveRules.destination_zone/1`) the player is in already (the zone of its
  last ClientZoneChange, or one inside it): a quest taken, or a step reached, in the
  zone it asks to enter. An optional step the player skipped is done at its designed place
  (`ObjectiveRules.skipped_at?/3`). Cheap when the player has none.
  """
  @spec moved(map(), non_neg_integer(), {number(), number(), number()}) :: {map(), outbound()}
  def moved(info, world_id, position), do: moved(info, world_id, position, [], 8)

  # A sequential objective waits for the one before it, and one action completes one step (the reverse
  # order of QuestLog), so a marker shared by consecutive steps ("Use Prototype Veggie Cannon 2.0 ... 5.0
  # on the Target", QuestObjective 10594 to 10597, one marker) would need the player to move again for
  # each step. Standing in the marker is the whole stand-in, so the steps it unlocks are credited too, in
  # order, until the log stops changing (at most `rounds` times).
  defp moved(info, _world_id, _position, out, 0), do: {info, out}

  defp moved(info, world_id, position, out, rounds) do
    {info, watch} = location_watch(info)
    zones = if watch == [], do: [], else: zone_and_parents(Map.get(info, :world_zone_id) || 0)

    reached =
      for {quest_id, o} <- watch,
          arrived?(o, zones, world_id, position),
          do: {quest_id, o}

    reached = MapSet.new(one_skipped(reached), fn {quest_id, o} -> {quest_id, o.id} end)

    if MapSet.size(reached) == 0 do
      {info, out}
    else
      before = log(info)
      match? = fn quest_id, o -> MapSet.member?(reached, {quest_id, o.id}) end

      {info, more} =
        run(info, :location, world_id, QuestLog.objective_update_matching(before, match?, 1))

      if log(info) == before,
        do: {info, out ++ more},
        else: moved(info, world_id, position, out ++ more, rounds - 1)
    end
  end

  @doc """
  The player collected Primal Life Energy (`BezgelorWorld.Quest.PrimalLifeEnergy`): its collection step is
  done.
  """
  @spec energy_collected(map()) :: {map(), outbound()}
  def energy_collected(info),
    do: run(info, :location, PrimalLifeEnergy.quest_id(), PrimalLifeEnergy.collect(log(info)))

  @doc "The player delivered the Primal Life Energy it carried at the roots: one delivery."
  @spec energy_delivered(map()) :: {map(), outbound()}
  def energy_delivered(info),
    do: run(info, :location, PrimalLifeEnergy.quest_id(), PrimalLifeEnergy.deliver(log(info)))

  # Of a quest's skipped steps one a round, in their order, as retail announced them: "Speak to a friendly Protostar
  # Housing Representative (Completed)", then "Take the Protostar Tram (Completed)". (One update goes from the last
  # step to the first.)
  defp one_skipped(reached) do
    {skipped, others} = Enum.split_with(reached, fn {_quest_id, o} -> is_map_key(o, :skipped_at) end)
    others ++ Enum.uniq_by(skipped, &elem(&1, 0))
  end

  # A step completed for a player who skipped it: at its designed place, not at its own markers.
  defp arrived?(%{skipped_at: _} = objective, _zones, world_id, position),
    do: ObjectiveRules.skipped_at?(objective, world_id, position)

  # A marker objective that a designed zone also completes (`Quest.DesignedAreas`, `"also": true`) is
  # done anywhere in that zone, as an EnterZone is: a step reached in the zone it asks for (#1609).
  defp arrived?(objective, zones, world_id, position) do
    case ObjectiveRules.destination_zone(objective) do
      nil ->
        ObjectiveRules.at_location?(objective, world_id, position) or
          ObjectiveRules.zone_area?(objective, zones)

      zone_id ->
        zone_id in zones
    end
  end

  # The player's incomplete location and EnterZone objectives, cached in its info until
  # the quest log changes.
  defp location_watch(%{location_watch: {log, watch}} = info) do
    if log == log(info),
      do: {info, watch},
      else: location_watch(Map.delete(info, :location_watch))
  end

  defp location_watch(info) do
    log = log(info)

    watch =
      for {quest, info_q} <- accepted_quests(log),
          {o, index} <- Enum.with_index(info_q.objectives),
          is_map_key(o, :skipped_at) or ObjectiveRules.location_objective?(o) or
            ObjectiveRules.destination_zone(o) != nil,
          Enum.at(quest.objectives, index, 0) < Info.max_progress(o),
          do: {quest.id, o}

    {Map.put(info, :location_watch, {log, watch}), watch}
  end

  @doc """
  The player entered WorldZone `zone_id` of world `world_id` (ClientZoneChange):

    * EnterZone (17) objectives for it and for the zones it is part of
      (WorldZone parentZoneId), since being in a sub-zone is being in its
      parent too (NexusForever `Player.OnZoneUpdate` sends only the map grid's
      zone);
    * server-started communicator calls for those zones
      (`BezgelorWorld.Quest.Communicator.server_calls/3`): ServerCommunicatorMessage;
    * a supplied quest item an Accepted quest is missing, if the bags have room
      (`items_changed/2`), so a log loaded without one mends at the next zone change;
    * the scripted achievements a quest step already done holds
      (`Progress.ScriptedAwards.for_quest_log/1`), which the client reads to offer some units.

  `ctx` may carry `:unit` (Prerequisite.tbl checks).
  """
  @spec zone_entered(map(), non_neg_integer(), non_neg_integer(), map()) :: {map(), outbound()}
  def zone_entered(info, world_id, zone_id, ctx \\ %{}) do
    # The zone and world the player is in (`zone_calls/2` checks the calls of them after a quest change).
    info = info |> Map.put(:world_id, world_id) |> Map.put(:world_zone_id, zone_id)
    zones = zone_and_parents(zone_id)
    zone_set = MapSet.new(zones)

    match? = fn _q, o ->
      (o.type == @enter_zone and o.data in zone_set) or ObjectiveRules.zone_area?(o, zone_set)
    end

    {info, out} =
      run(info, :enter_zone, zone_id, QuestLog.objective_update_matching(log(info), match?, 1))

    {info, supplied} = resupply(info)
    out = out ++ supplied
    held_awards(info)
    owed_reputations(info)

    emit(info, :zone_entered, %{
      world_id: world_id,
      world_zone_id: zone_id,
      parents: Enum.drop(zones, 1)
    })

    player = communicator_player(info, Map.get(ctx, :unit, %{}))
    {info, calls} = ring_server_calls(info, world_id, zone_id, zones, player, Map.get(ctx, :now))

    {info, mentions} =
      designed_calls(Map.put(info, :world_zone_id, zone_id), Map.get(ctx, :unit, %{}))

    {info, out ++ calls ++ mentions}
  end

  # Rings at most one server-started call of the zones `zones` the player meets and has not had rung
  # this session (`rung_calls`), none within `call_gap_ms/0` of the last. Shared by a zone entry and
  # a quest change (`zone_calls/2`).
  defp ring_server_calls(info, world_id, zone_id, zones, player, now_ms) do
    # Each call rings once per stay in the zone instance: the client answers a
    # call it plays with ClientCommunicatorAction (the quest becomes Mentioned
    # and stops being deliverable), so a call it did not engage on would ring
    # again at every ClientZoneChange between sub-zones (dev log 2026-10-14: 2099
    # five times in 45 minutes).
    rung = Map.get(info, :rung_calls, MapSet.new())

    # One call at a time: the client plays a call as it arrives, and the Datachron shows only the
    # latest (Communicator_ShowQuestMsg replaces an incoming call from another creature; a row with
    # a delay arrives after the others), so calls sent together hide each other (round 12: Deadstar
    # Annihilation's delayed call hid Yeti Extermination's). A zone entry rings at most one, and none
    # within `call_gap_ms/0` of the last; the others ring at later zone entries of the stay.
    now = now_ms || System.monotonic_time(:millisecond)
    last = Map.get(info, :last_call_at)

    ids =
      if last != nil and now - last < call_gap_ms() do
        []
      else
        Communicator.server_calls(world_id, zones, player)
        |> Enum.reject(&MapSet.member?(rung, &1))
        |> Enum.take(1)
      end

    calls =
      for id <- ids do
        Logger.info("[Quest] Character #{Map.get(info.character, :id)} communicator call #{id}")
        emit(info, :communicator_call, %{call_id: id, world_zone_id: zone_id})
        player(%ServerCommunicatorMessage{communicator_messages_id: id, check_conditions: true})
      end

    info = Map.put(info, :rung_calls, MapSet.union(rung, MapSet.new(ids)))
    info = if ids == [], do: info, else: Map.put(info, :last_call_at, now)
    {info, calls}
  end

  @doc """
  Server-started calls (`Communicator.server_calls/3`) for the zone the player is in, checked after a
  quest change or a level up, as `designed_calls/2` is. Call 2596 (Caretaker, WorldZone 1310) delivers
  "Automated Repairs" (5860) once "Seizing Control" (5859) is done: a player who finishes it inside the
  zone never met the call at a zone entry, so it never rang. A call is rung once per session (the
  `rung_calls` set), so a call already sent or answered does not ring again.
  """
  @spec zone_calls(map(), map()) :: {map(), outbound()}
  def zone_calls(info, ctx \\ %{}) do
    with zone when is_integer(zone) and zone > 0 <- Map.get(info, :world_zone_id),
         world_id when is_integer(world_id) and world_id > 0 <- Map.get(info, :world_id),
         zones = zone_and_parents(zone),
         # Cost guard: the player's facts are built only when a server-started row is in the zone.
         true <- Communicator.server_rows_in?(zones) do
      player = communicator_player(info, Map.get(ctx, :unit, %{}))
      ring_server_calls(info, world_id, zone, zones, player, Map.get(ctx, :now))
    else
      _ -> {info, []}
    end
  end

  @doc """
  The player touched a unit that rings server-started call `call_id` (`Zone.SpeedPads`, `call_id`): it is
  sent when the player meets its conditions (`Communicator.touch_call?/2`: the quest it delivers can be
  taken and is not Mentioned yet) and no call rang within `call_gap_ms/0`. A call the client did not answer
  rings again at a later touch.
  """
  @spec touch_call(map(), non_neg_integer(), map()) :: {map(), outbound()}
  def touch_call(info, call_id, ctx \\ %{}) do
    now = Map.get(ctx, :now) || System.monotonic_time(:millisecond)
    last = Map.get(info, :last_call_at)
    player = communicator_player(info, Map.get(ctx, :unit, %{}))

    if (last == nil or now - last >= call_gap_ms()) and Communicator.touch_call?(call_id, player) do
      Logger.info("[Quest] Character #{Map.get(info.character, :id)} communicator call #{call_id}")
      emit(info, :communicator_call, %{call_id: call_id, world_zone_id: Map.get(info, :world_zone_id)})
      call = player(%ServerCommunicatorMessage{communicator_messages_id: call_id, check_conditions: true})
      {Map.put(info, :last_call_at, now), [call]}
    else
      {info, []}
    end
  end

  @doc """
  The zone's server-started calls (`zone_calls/2`), but only when a quest's state changed since
  `old_log` (accept, achieve, complete, abandon, and Mentioned or Ignored): an objective tick or a
  kill credit changes no state, so it checks nothing. A call held back by the call gap waits for
  the next state change or zone entry (no timer).
  """
  @spec quest_changed(map(), QuestLog.t() | nil, map()) :: {map(), outbound()}
  def quest_changed(info, old_log, ctx \\ %{}) do
    if states_changed?(old_log, Map.get(info, :quests)),
      do: zone_calls(info, ctx),
      else: {info, []}
  end

  defp states_changed?(old_log, new_log), do: quest_states(old_log) != quest_states(new_log)

  defp quest_states(%{quests: quests}) when is_map(quests),
    do: Map.new(quests, fn {id, quest} -> {id, Map.get(quest, :state)} end)

  defp quest_states(_log), do: %{}

  @doc """
  Ring the designed calls (`BezgelorWorld.Quest.DesignedCalls`) the player now meets: each quest they
  deliver is started (`QuestLog.push/3`: Accepted, and Achieved at once when it has no objectives),
  stored and sent as ServerQuestStateChange. The client cannot offer these quests (they carry
  Prerequisite 6232, "Level < 1", and so do their givers), so a Mention would never become an offer;
  the receiver's talk hands them in (`interacted/4`). A quest an earlier build left Mentioned is
  started too; one the player ignored, abandoned, has or finished is not. The player's WorldZone is the
  one the last ClientZoneChange set (`:world_zone_id`). Checked on zone entry, and after every quest
  change and level up; once started the record's own quest condition fails, so a call rings once, and
  the client's ClientCommunicatorAction for it changes nothing. `unit` is the player's spell unit (the
  delivered quests' prerequisites read it).
  """
  @spec designed_calls(map(), map()) :: {map(), outbound()}
  def designed_calls(info, unit \\ %{}) do
    case Map.get(info, :world_zone_id) do
      zone when is_integer(zone) and zone > 0 ->
        zones = zone_and_parents(zone)

        Enum.reduce(DesignedCalls.all(), {info, []}, fn call, {info, out} ->
          # Cheap checks first: this runs after every quest change of every player.
          player =
            if QuestLog.quest_state(log(info), call.questIdDelivered) in [nil, @mentioned_state],
              do: info |> designed_player(unit) |> Map.put(:zones, zones)

          if player && Communicator.meets?(call, player) &&
               UncountedSteps.offerable?(call.questIdDelivered) do
            quest_id = call.questIdDelivered
            ctx = check_ctx(info, %{unit: unit})
            {info, more} = run(info, :push, quest_id, QuestLog.push(log(info), quest_id, ctx))

            Logger.info(
              "[Quest] Character #{Map.get(info.character, :id)} designed call #{call.id}: #{quest_id} started"
            )

            emit(info, :communicator_call, %{call_id: call.id, world_zone_id: zone})
            {info, out ++ more}
          else
            {info, out}
          end
        end)

      _ ->
        {info, []}
    end
  end

  @doc """
  A live event started or ended (`BezgelorWorld.LiveEvents`): the calls of one that ended are taken back
  (`QuestLog.withdraw_closed_calls/1`), and a call of one that started rings where the player stands
  (`zone_calls/2`), without waiting for the next zone entry.
  """
  @spec live_events_changed(map(), map()) :: {map(), outbound()}
  def live_events_changed(info, ctx \\ %{}) do
    {info, withdrawn} =
      run(info, :withdraw_calls, 0, QuestLog.withdraw_closed_calls(log(info)))

    {info, calls} = zone_calls(info, ctx)
    {info, withdrawn ++ calls}
  end

  @doc """
  The quest day whose number is `seed` (`Quest.DayReset`): a client that draws from another one gets it with the
  repeat periods that began (`flags`), and the log takes it. Nothing for a client that has it already, or for a log
  without a number (no client drew from one).
  """
  @spec quest_day(map(), non_neg_integer(), 0..15) :: {map(), outbound()}
  def quest_day(info, seed, flags) do
    case log(info) do
      %{seed: old} = log when is_integer(old) and old != seed ->
        packet = %ServerQuestPeriodicReset{daily_random_seed: seed, reset_flags: flags}
        {Map.put(info, :quests, %{log | seed: seed}), [{:player, :server_quest_periodic_reset, encode(packet)}]}

      _ ->
        {info, []}
    end
  end

  @doc """
  ClientCommunicatorAction: the client showed a call offering `quest_id`
  (`engaged`: the quest is Mentioned) or withdrew the offer.
  """
  @spec communicator_action(map(), non_neg_integer(), boolean()) :: {map(), outbound()}
  def communicator_action(info, quest_id, true),
    do: run(info, :mention, quest_id, QuestLog.mention(log(info), quest_id))

  def communicator_action(info, quest_id, false),
    do: run(info, :unmention, quest_id, QuestLog.unmention(log(info), quest_id))

  @doc """
  Count as heard the communicator calls that would have rung while `quest_id` was in progress, for a
  quest completed without its steps (the tester command `/c quest prep`;
  `BezgelorWorld.Quest.Communicator.in_progress_deliveries/3`): each quest they deliver is Mentioned
  as a ClientCommunicatorAction would make it (`QuestLog.mention/2`: stored, and sent as
  ServerQuestStateChange), so its giver offers it now and after a relog (ServerQuestInit's inactive
  list). `unit` is the player's spell unit (the delivered quests' prerequisites read it). Returns the
  info, the packets and the quests Mentioned.
  """
  @spec mention_missed_calls(map(), non_neg_integer(), map()) ::
          {map(), outbound(), [non_neg_integer()]}
  def mention_missed_calls(info, quest_id, unit \\ %{}) do
    player_for = fn view ->
      communicator_player(Map.put(info, :quests, view), Map.put(unit, :quests, view))
    end

    Enum.reduce(
      Communicator.in_progress_deliveries(quest_id, log(info), player_for),
      {info, [], []},
      fn
        delivered, {info, out, mentioned} ->
          {info, more} = run(info, :mention, delivered, QuestLog.mention(log(info), delivered))

          if QuestLog.quest_state(log(info), delivered) == QuestLog.state(:mentioned) do
            Logger.info(
              "[Quest] Character #{Map.get(info.character, :id)} #{delivered} Mentioned (a call that waits on #{quest_id})"
            )

            {info, out ++ more, mentioned ++ [delivered]}
          else
            {info, out ++ more, mentioned}
          end
      end
    )
  end

  # The least time between two server-started calls (designed: a call plays for about 8 to 10 s,
  # CommunicatorMessages displayDuration 8000 and the Datachron's 9.5 s default).
  defp call_gap_ms, do: Application.get_env(:bezgelor_world, :communicator_call_gap_ms, 10_000)

  defp zone_and_parents(zone_id, depth \\ 0)
  defp zone_and_parents(0, _depth), do: []
  defp zone_and_parents(_zone_id, 16), do: []

  defp zone_and_parents(zone_id, depth) do
    case BezgelorData.Store.get(:zones, zone_id) do
      {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
        [zone_id | zone_and_parents(parent, depth + 1)]

      _ ->
        [zone_id]
    end
  end

  @doc """
  The player's spell `spell4_id` executed (Caster), hitting `target_creature_ids`:
  SpellSuccess (11), SpellSuccess2 (13), SpellSuccess3 (35), SpellSuccess4 (36),
  whose data is the Spell4 id. When the objective has a TargetGroup, a target
  must be in it ("Shoot the Glop at ..."); otherwise the cast alone counts. A
  TargetGroup of type FactionIdGroup (3) holds the target's faction or an
  ancestor of it ("Use Migisi's stinkbombs on Redmoon Marauders", 8221: group
  2591 = faction 390, the Marauders' faction 656 is its child), as for a kill.

  A target given as `{creature_id, unit_key, checklist_bit}` (the zone, which knows the
  unit) counts once per unit and objective, as an activation does (`activated/4`): the
  Decloaking Grenade of "Flush the Ambush" (6625, objective 12521, Spell4 34684 on the
  Suspicious Bushes of TargetGroup 3570) searched the same bush five times. The unit is
  recorded in the quest (`quest.used_units`), so the zone can take it out of the player's
  view once it has nothing left for them (`unit_spent?/3`). Objectives without a
  TargetGroup still count the cast once.

  A step done by a pad's launch (`ObjectiveRules.launch_step?/2`: "Jump on the Airshroom") counts the launch's own
  cast, which hits only the player.
  """
  @spec spell_succeeded(map(), non_neg_integer(), [
          non_neg_integer() | {non_neg_integer(), term(), non_neg_integer() | nil}
        ]) :: {map(), outbound()}
  def spell_succeeded(info, spell4_id, targets \\ [])

  def spell_succeeded(info, spell4_id, [{_, _, _} | _] = units) do
    if has_spell_objective?(info, spell4_id) do
      cast_only? = fn _q, o ->
        (cast_step?(o, spell4_id) and o.target_group == 0) or
          ObjectiveRules.launch_step?(o, spell4_id)
      end

      first =
        run(info, :spell, spell4_id, QuestLog.objective_update_matching(log(info), cast_only?, 1))

      Enum.reduce(units, first, fn {creature_id, unit_key, checklist_bit}, {info, out} ->
        groups =
          MapSet.new(
            Relations.target_groups(creature_id) ++ Relations.faction_groups(creature_id)
          )

        on_unit? = fn _q, o ->
          cast_step?(o, spell4_id) and o.target_group != 0 and o.target_group in groups
        end

        {info, more} = credit_unit(info, :spell, creature_id, on_unit?, unit_key, checklist_bit)
        {info, out ++ more}
      end)
    else
      {info, []}
    end
  end

  def spell_succeeded(info, spell4_id, target_creature_ids) do
    groups =
      target_creature_ids
      |> Enum.flat_map(&(Relations.target_groups(&1) ++ Relations.faction_groups(&1)))
      |> MapSet.new()

    match? = fn _q, o ->
      (cast_step?(o, spell4_id) and (o.target_group == 0 or o.target_group in groups)) or
        ObjectiveRules.launch_step?(o, spell4_id)
    end

    if has_spell_objective?(info, spell4_id),
      do: run(info, :spell, spell4_id, QuestLog.objective_update_matching(log(info), match?, 1)),
      else: {info, []}
  end

  @doc "The hidden tallies of the player's checklists take the units done since (`QuestLog.tally/1`)."
  @spec tally(map()) :: {map(), outbound()}
  def tally(info), do: run(info, :tally, 0, QuestLog.tally(log(info)))

  @doc "Does an accepted quest of the player have a SpellSuccess objective, or a launch step, for Spell4 `spell4_id`?"
  @spec has_spell_objective?(map(), non_neg_integer()) :: boolean()
  def has_spell_objective?(info, spell4_id) do
    Enum.any?(accepted_quests(log(info)), fn {_q, info_q} ->
      Enum.any?(
        info_q.objectives,
        &(cast_step?(&1, spell4_id) or ObjectiveRules.launch_step?(&1, spell4_id))
      )
    end)
  end

  # A step the cast of `spell4_id` does; not one a script does itself (the Sense of Sylvan Test of Spirit 7023).
  defp cast_step?(o, spell4_id),
    do:
      o.type in @spell_success_types and o.data == spell4_id and
        not BezgelorWorld.Script.Registry.owned_objective?(o.id)

  @doc """
  The player's standing with `faction` is `amount` (BezgelorWorld.Progress):
  reputation objectives ("Raise your Reputation with the Algoroc Accord", 1000)
  are the standing itself, capped at their count; see
  `BezgelorWorld.Quest.ObjectiveRules.reputation_objective?/1`.
  """
  @spec reputation_standing(map(), non_neg_integer(), number()) :: {map(), outbound()}
  def reputation_standing(info, faction, amount) do
    match? = fn _q, o ->
      ObjectiveRules.reputation_objective?(o) and o.reputation_faction == faction
    end

    if Enum.any?(accepted_quests(log(info)), fn {_q, info_q} ->
         Enum.any?(info_q.objectives, &match?.(nil, &1))
       end),
       do:
         run(
           info,
           :reputation,
           faction,
           QuestLog.objective_set(log(info), match?, max(trunc(amount), 0))
         ),
       else: {info, []}
  end

  @doc """
  A script advances QuestObjective `objective_id` by `amount` (NexusForever
  `QuestManager.ObjectiveUpdate(id, progress)`; the spell effect names a quest and an objective
  index instead, see `objective_advanced/4`).
  """
  @spec objective_advanced(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def objective_advanced(info, objective_id, amount) do
    match? = fn quest_id, o -> o.id == objective_id and imbuement_worn?(info, quest_id) end

    result = QuestLog.objective_update_matching(log(info), match?, max(amount, 1))
    {info, out} = run(info, :advance, objective_id, result)
    {info, imbued} = complete_imbuements(info)
    {info, out ++ imbued}
  end

  @doc """
  A script takes objective `index` of quest `quest_id` back to 0 (`QuestLog.objective_reset/3`): the step's units can
  be used again.
  """
  @spec objective_reset(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def objective_reset(info, quest_id, index),
    do: run(info, :reset, quest_id, QuestLog.objective_reset(log(info), quest_id, index))

  @doc "A script's `{:fail_quest, player, quest_id}`: see `QuestLog.fail/2`."
  @spec fail(map(), non_neg_integer()) :: {map(), outbound()}
  def fail(info, quest_id), do: run(info, :fail, quest_id, QuestLog.fail(log(info), quest_id))

  @doc """
  A QuestAdvanceObjective spell effect (SpellEffectType 0x2A) hit the player: `dataBits00` is the
  Quest2 id, `dataBits01` the 0-based index of the objective in the quest's list, `dataBits02` the
  amount. 248 of the 251 rows have an amount of 1; the quest column names a Quest2 row in every row
  with a value of 100 or more, and the spells' own names say it ("Q5920 obj 1" has dataBits01 = 1,
  "Q6275 Plant Explosives" runs once per objective with 0, 1, 2 and 3; spell 76789 "Q6612 - Knockback
  + Advance" advances the Mix-O-Matic step (index 3) and the Boil-O-Matic step (4)). The spell's
  Prerequisite on the target (`prerequisiteIdTargetApply`) picks the step the quest is at.
  """
  @spec objective_advanced(
          map(),
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          term(),
          term()
        ) ::
          {map(), outbound()}
  def objective_advanced(info, quest_id, index, amount, unit_key \\ nil, checklist_bit \\ nil) do
    objective_ids =
      with {:ok, info_q} <- Info.get(quest_id),
           %{id: id} <- Enum.at(info_q.objectives, index) do
        [id]
      else
        _ -> []
      end

    match? = fn q, o -> q == quest_id and o.id in objective_ids end

    # A step taken on behalf of an activation (the activate spell of a unit that also
    # advances the quest itself, a mine's Disarm) counts that unit once, like the
    # activation's own credit does.
    result =
      if unit_key == nil,
        do: QuestLog.objective_update_matching(log(info), match?, max(amount, 1)),
        else:
          QuestLog.objective_update_by_unit(
            log(info),
            match?,
            max(amount, 1),
            unit_key,
            checklist_bit
          )

    run(info, :advance, quest_id, result)
  end

  # Accepted quests with their Info.
  defp accepted_quests(log) do
    for quest <- QuestLog.active(log),
        quest.state == QuestLog.state(:accepted),
        {:ok, info_q} <- [Info.get(quest.id)],
        do: {quest, info_q}
  end

  # A quest changed state (ServerQuestStateChange was sent).
  #   * Accepted: CollectItem objectives count the items already in the bags,
  #     and CompleteQuest objectives for quests already completed are done.
  #   * Completed: CompleteQuest (24) objectives naming it progress.
  defp state_changed(info, quest_id, state) do
    cond do
      state == QuestLog.state(:accepted) ->
        emit(info, :quest_accepted, %{quest_id: quest_id})
        quest_accepted(info, quest_id)

      state == QuestLog.state(:completed) ->
        # Achievements count it through the stream (Progress.Feed).
        emit(info, :quest_completed, %{quest_id: quest_id})
        objective(info, @complete_quest, quest_id, 1)

      state == QuestLog.state(:abandoned) ->
        emit(info, :quest_abandoned, %{quest_id: quest_id})
        {info, []}

      true ->
        {info, []}
    end
  end

  defp quest_accepted(info, quest_id) do
    case Info.get(quest_id) do
      {:ok, info_q} ->
        quest = log(info).quests[quest_id]

        items =
          for o <- info_q.objectives, item = WorkOrders.item(o, quest), item != nil, do: item

        {info, out} = if items == [], do: {info, []}, else: collected_changed(info, items)

        # "Equip the $(item=...)" objectives are done at once when the item is equipped already.
        {info, equipped} =
          if Enum.any?(info_q.objectives, &ObjectiveRules.equip_item/1),
            do: equipment_changed(info),
            else: {info, []}

        out = out ++ equipped

        # A store item the quest sends the player to redeem, which the character already has.
        {info, owned} = store_items_owned(info, info_q)
        out = out ++ owned

        # Reputation objectives start at the standing the player already has:
        # BezgelorWorld.Progress answers with the zone's reputation_standing.
        for o <- info_q.objectives,
            ObjectiveRules.reputation_objective?(o),
            do: publish(info, {:reputation_sync, o.reputation_faction})

        # Achievements the retail scripts awarded with this quest (Progress.ScriptedAwards).
        for id <- BezgelorWorld.Progress.ScriptedAwards.for_quest_accepted(quest_id),
            do: publish(info, {:scripted_grant, id})

        # Learning to Shop: the account's first OmniBit, if it never had one (designed).
        out = out ++ learning_to_shop(info, quest_id)

        # CompleteQuest objectives are credited by `credit_completed_quests/1`
        # once the accept is in the log, as for every other change.
        {info, out}

      :error ->
        {info, []}
    end
  end

  # The store steps of an accepted quest (`ObjectiveRules.store_stand_in?/1`: "Purchase "Title: Smart
  # Shopper" ... and redeem it to your character inventory", Learning to Shop 10510) whose item the
  # character already has are done at once: the item is in the bags, or it was used and the title it
  # teaches is the character's. Redeeming credits only a step that waits for it (`redeemed/2`), so an
  # item bought before the quest was taken, or taken again after abandoning it, never counted, and the
  # account's one free OmniBit was spent (report 1283). Designed (docs/design/designed-values.md).
  defp store_items_owned(info, info_q) do
    with [_ | _] = steps <- Enum.filter(info_q.objectives, &ObjectiveRules.store_stand_in?/1),
         id when is_integer(id) <- character_id(info),
         {:ok, held} <- held_items(info),
         {:ok, titles} <- Stored.read("titles", id, fn -> owned_titles(id) end) do
      done =
        for o <- steps,
            Enum.any?(
              ObjectiveRules.store_items(o),
              &(MapSet.member?(held, &1) or MapSet.member?(titles, item_title(&1)))
            ),
            do: o.id

      match? = fn quest_id, o -> quest_id == info_q.id and o.id in done end

      if done == [],
        do: {info, []},
        else:
          run(info, :redeem, info_q.id, QuestLog.objective_update_matching(log(info), match?, 1))
    else
      _ -> {info, []}
    end
  end

  # The titles the character holds (CharacterTitle ids, not revoked).
  defp owned_titles(character_id) do
    for %{title_id: title, revoked: false} <- BezgelorDb.Titles.list(character_id),
        into: MapSet.new(),
        do: title
  rescue
    _ -> MapSet.new()
  end

  # The CharacterTitle a title item teaches when used: its ItemSpecial's spell has a TitleGrant
  # effect (0x42, dataBits00 the title; "Right-click to gain the Smart Shopper title."), else nil.
  defp item_title(item_id) do
    with %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 <-
           BezgelorData.Store.get_item_special(item_id),
         %{} = effect <-
           Enum.find(
             BezgelorData.Store.get_spell4_effects(spell),
             &(Map.get(&1, :effectType, 0) == 0x42 and Map.get(&1, :dataBits00, 0) > 0)
           ) do
      Map.get(effect, :dataBits00)
    else
      _ -> nil
    end
  end

  # BezgelorWorld.Storefront.LearningToShop: accepting 10510 gives the account its first OmniBit.
  defp learning_to_shop(info, quest_id) do
    if quest_id == BezgelorWorld.Storefront.LearningToShop.quest_id() do
      info.character
      |> Map.get(:account_id)
      |> BezgelorWorld.Storefront.LearningToShop.grant(character_id(info))
      |> Enum.map(&player/1)
    else
      []
    end
  end

  @doc """
  The player bound their recall point at the terminal of bind point `bind_point_id`: it is the
  character's bind point from now on (`credit_bound_terminal/1` reads it), so a quest step that
  asks for that terminal and is still waiting on the steps before it counts once they are done.
  """
  @spec bound(map(), non_neg_integer()) :: {map(), outbound()}
  def bound(info, bind_point_id) do
    character = Map.put(info.character, :bind_point_id, bind_point_id)
    info = Map.put(info, :character, character)
    run(info, :bound, bind_point_id, {:ok, log(info), []})
  end

  @doc """
  The player entered the zone: what every change of the log would credit is credited now, so a
  log saved short of it (a step whose terminal the player is bound to already,
  `credit_bound_terminal/1`) is mended at the next login or zone change. So are the counts of items: a work
  order saved before it named its item starts from what the bags hold, and a count that waited for the
  database (`recount_later/1`) when the player left is made here.
  """
  @spec entered(map()) :: {map(), outbound()}
  def entered(info) do
    {info, out} = run(info, :entered, 0, {:ok, log(info), []})
    {info, imbued} = imbuements_changed(info)
    {info, counted} = collected_changed(info, :all)
    {info, handed} = hand_in_unreceived(info)
    {info, out ++ imbued ++ counted ++ handed}
  end

  # A step that asks the player to use a Transmat Terminal ("Select the Woodhaven Transmat Terminal",
  # Touring Woodhaven 9087's objective 16461; "Select the Bloodfire Village Transmat Terminal", 18910
  # of 9875) is done by binding there (BindHandler, which credits the bind as the terminal's
  # activation). A player bound there already, before the quest was taken or before the step's
  # sequential wait was over (the bind came while the steps before it were open, and that credit was
  # refused), has nothing left to do at the terminal: the step counts as soon as it can progress.
  # The terminal is the one placed for the character's bind point (`BindPoint.get/1`), matched as
  # its activation would be (`ObjectiveRules.matches?/3`). Only single-count steps: a bind point is
  # one terminal, so it is never more than one unit's use. Every change of the log re-offers it, with
  # `credit_completed_quests/1` (designed; docs/design/designed-values.md, Services).
  defp credit_bound_terminal(info) do
    with %{} = character <- Map.get(info, :character),
         id when is_integer(id) and id > 0 <- Map.get(character, :bind_point_id),
         %{creature_id: creature_id} <- BezgelorWorld.BindPoint.get(id) do
      groups = MapSet.new(Relations.target_groups(creature_id))
      log = log(info)

      match? = fn _quest_id, o ->
        Info.max_progress(o) == 1 and ObjectiveRules.matches?(o, {:activate, creature_id}, groups)
      end

      case QuestLog.objective_update_matching(log, match?, 1) do
        {:ok, ^log, []} ->
          {info, []}

        {:ok, new_log, events} ->
          Logger.info(
            "[Quest] Character #{Map.get(character, :id)} credited for the terminal of bind point #{id}, " <>
              "where it is bound already"
          )

          info = Map.put(info, :quests, new_log)

          Enum.reduce(events, {info, []}, fn event, {info, out} ->
            {info, more} = perform(info, event)
            {info, out ++ more}
          end)

        {:error, _reason} ->
          {info, []}
      end
    else
      _ -> {info, []}
    end
  end

  @doc """
  Rewards from another system (public events, challenges): `{:xp, amount,
  reason}`, `{:currency, type, amount}`, `{:item, item_id, count}`, carried
  out as quest rewards are. `{:item, item_id, count, attrs}` gives a copy with a level of its own
  (`BezgelorData.ScaledItems`).
  """
  @spec reward(map(), [tuple()]) :: {map(), outbound()}
  def reward(info, actions) do
    # Currency from script rewards (public events, challenges) is `source: :reward`.
    {info, out} =
      Enum.reduce(actions, {Map.put(info, :reward_source, :reward), []}, fn action, {info, out} ->
        {info, more} = perform(info, action)
        {info, out ++ more}
      end)

    {Map.delete(info, :reward_source), out}
  end

  # An account currency's grant names its source in the ledger: a run's (`{:public_event, id}`) or a quest's.
  defp account_currency_details({:public_event, event_id}),
    do: %{reason: "public_event", public_event_id: event_id}

  defp account_currency_details(quest_id), do: %{reason: "quest", quest_id: quest_id}

  # The telemetry's metadata: a quest's grant keeps its quest_id; a run's names the event.
  defp account_currency_meta({:public_event, event_id}), do: %{public_event_id: event_id}
  defp account_currency_meta(quest_id), do: %{quest_id: quest_id}

  defp source_label({:public_event, event_id}), do: "public event #{event_id}"
  defp source_label(quest_id), do: "quest #{quest_id}"

  # The chat line of the money a quest pays, "You receive 74 Silver, 84 Copper", which the client writes for looted
  # money too (ServerChannelUpdateLoot). Not for what public events, challenges and matches pay (`reward/2`) nor for
  # another currency: no recording of their lines was found.
  @credits 1
  defp paid_line(info, @credits, amount) when amount > 0 do
    if Map.get(info, :reward_source, :quest) == :quest,
      do: [player(%ServerChannelUpdateLoot{currency_id: @credits, amount: amount})],
      else: []
  end

  defp paid_line(_info, _currency_type, _amount), do: []

  # A run's ColdCash (`Run.payout/2`): a Signature account gets a quarter more, rounded down (20 -> 25, 30 -> 37,
  # as the recordings show); every other account gets the amount.
  defp run_amount(account_id, amount) when is_integer(account_id) do
    if BezgelorWorld.Account.Tier.of(account_id) == 1,
      do: BezgelorWorld.PublicEvent.Run.signature(amount),
      else: amount
  end

  defp run_amount(_account_id, amount), do: amount

  # RewardProperty 1 (experience).
  @reward_property_xp 1

  # The XP bonus of the player's RewardPropertyModifier auras, those of its entitlement buffs left
  # out (they are in `xp_bonus`).
  defp aura_xp_bonus(info) do
    entitlement = Map.get(info, :entitlement_buffs, [])

    for %{reward_bonus: {@reward_property_xp, bonus}, spell4_id: spell} <-
          Map.values(Map.get(info, :auras) || %{}),
        spell not in entitlement,
        reduce: 0.0 do
      acc -> acc + bonus
    end
  end

  @max_level 50
  # ExpReason.Cheat: GM grants are not boosted.
  @xp_reason_cheat 1
  # ExpReason.KillCreature: the only experience, or Elder Points, that drops OmniBits.
  @xp_reason_kill_creature 2

  @doc """
  Grant experience (NexusForever `XpManager.GrantXp`), with level ups and the entitlement XP bonus, and
  the OmniBits a creature kill drops (`BezgelorWorld.Account.OmniBits`).
  """
  @spec grant_xp(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def grant_xp(info, amount, reason) do
    {info, out} = grant_experience(info, amount, reason)

    # (by what the kill is worth, not by `out`: a level 50 player whom the zone scales down is told later)
    if reason == @xp_reason_kill_creature, do: {info, out ++ omnibits(info, amount)}, else: {info, out}
  end

  # The OmniBits of a kill worth `amount` experience or Elder Points: none when it is worth nothing. Past the
  # weekly limit of Elder Points they still drop, up to their own.
  defp omnibits(info, amount) when amount > 0 do
    Map.get(info.character, :account_id)
    |> BezgelorWorld.Account.OmniBits.earn(Map.get(info, :guid))
    |> Enum.map(&player/1)
  end

  defp omnibits(_info, _amount), do: []

  @doc """
  Experience that counts for the guild's influence only: a kill by a player at the level cap
  (`KillExperience.for_guild/3`). The player gains nothing by it and is told nothing: their Elder Points
  are `kill_elder_points/2`.
  """
  @spec guild_experience(map(), non_neg_integer(), non_neg_integer()) :: {map(), outbound()}
  def guild_experience(info, amount, reason) do
    earn_influence(info, with_bonus(info, amount, reason), reason)
    {info, []}
  end

  @doc """
  The Elder Points of a kill by a player at the level cap (`KillExperience.for_elder_points/4`), with the
  bonuses to experience. They are saved behind the fight, and the client is told once they are. With them
  the OmniBits the kill drops, as in `grant_xp/3`.
  """
  @spec kill_elder_points(map(), non_neg_integer()) :: {map(), outbound()}
  def kill_elder_points(info, amount) do
    level = Map.get(info.character, :level) || 1
    amount = with_bonus(info, amount, @xp_reason_kill_creature)
    {info, earn_elder_points(info, level, amount, @xp_reason_kill_creature) ++ omnibits(info, amount)}
  end

  # The XP bonus of an entitlement buff (2-Step Verification: +5%), except for GM grants
  # (reason 1, Cheat).
  # and the XP bonus of its RewardPropertyModifier auras (the Settler's Experience Stations).
  defp with_bonus(_info, amount, @xp_reason_cheat), do: amount

  defp with_bonus(info, amount, _reason),
    do:
      BezgelorWorld.Account.EntitlementEffects.apply_xp(
        amount,
        Map.get(info, :xp_bonus, 0.0) + aura_xp_bonus(info)
      )

  defp grant_experience(info, amount, reason) do
    amount = with_bonus(info, amount, reason)
    character = info.character
    level = Map.get(character, :level) || 1
    total = Map.get(character, :total_xp) || 0

    rest_pool = Map.get(character, :rest_bonus_xp) || 0

    case Experience.grant(level, total, amount, reason, rest_pool) do
      # No experience: nothing given, or the level cap, where it is Elder Points and the guild still counts
      # it. The rested pool is not spent at the cap, so it adds nothing.
      %{packet: nil} ->
        earn_influence(info, amount, reason)
        {info, earn_elder_points(info, level, amount, reason)}

      %{
        packet: packet,
        level: new_level,
        total_xp: new_total,
        levels_gained: levels,
        rest_used: used
      } ->
        character =
          character
          |> Map.put(:level, new_level)
          |> Map.put(:total_xp, new_total)
          |> Map.put(:rest_bonus_xp, rest_pool - used)

        info = %{info | character: character}

        if is_integer(Map.get(character, :id)),
          do: Store.impl().save_experience(character.id, new_total, new_level, rest_pool - used)

        earn_influence(info, packet.total_xp_gained, reason)
        {info, level_out} = levels_gained(info, levels)
        {info, [player(packet) | level_out]}
    end
  end

  # Elder Points instead of experience at the level cap (`BezgelorWorld.ElderPoints`), not for a GM's grant.
  # A kill's are queued on the character's writer, as a fight must not wait for the database: nothing to send yet.
  # (It comes from `kill_elder_points/2`, or from `grant_xp/3` where the zone scales a level 50 player down.)
  defp earn_elder_points(info, level, amount, @xp_reason_kill_creature) when level >= @max_level and amount > 0 do
    with id when is_integer(id) <- character_id(info),
         %{} = rules <- ElderPoints.rules() do
      told = &ElderPoints.told(id, Map.get(info, :connection), &1)
      Store.impl().queue_elder_points(id, amount, ElderPoints.week_start(), rules, told)
    end

    []
  end

  defp earn_elder_points(info, level, amount, reason)
       when level >= @max_level and amount > 0 and reason != @xp_reason_cheat do
    with id when is_integer(id) <- character_id(info),
         %{} = rules <- ElderPoints.rules() do
      case Store.impl().add_elder_points(id, amount, ElderPoints.week_start(), rules) do
        {:ok, earned} ->
          if earned.gems > 0 do
            emit(info, :currency_changed, %{
              currency_type: ElderPoints.elder_gems(),
              amount: earned.gems,
              balance: earned.elder_gems,
              source: Map.get(info, :reward_source, :quest)
            })
          end

          earned |> ElderPoints.packets() |> Enum.map(&player/1)

        {:error, reason} ->
          Logger.warning("[Quest] Elder Points x#{amount} not added: #{inspect(reason)}")

          # Inside a turn-in the whole turn-in is undone (`atomically/4`).
          if Process.get(:quest_tx), do: raise("Elder Points x#{amount} not added: #{inspect(reason)}")
          []
      end
    else
      _ -> []
    end
  end

  defp earn_elder_points(_info, _level, _amount, _reason), do: []

  # Experience earned in a guild group is influence for the guild (`Guild.Manager.earned_experience/2`).
  # Not a GM's grant, and nothing in a battleground or arena (`:pvp_team`).
  defp earn_influence(info, gained, reason) do
    id = Map.get(info.character, :id)

    if is_integer(id) and gained > 0 and reason != @xp_reason_cheat and Map.get(info, :pvp_team) == nil,
      # (Of a hand-in: once it is stored.)
      do: Bezgelor.Events.defer(fn -> BezgelorWorld.Guild.Manager.earned_experience(id, gained) end),
      else: :ok
  end

  @doc """
  A ModifyRestedXP spell effect: `levels` levels' worth of rest experience for the player's pool, up
  to its cap (`BezgelorProtocol.RestedXp.modify/3`), saved and told to the client.
  """
  @spec modify_rested_xp(map(), float()) :: {map(), outbound()}
  def modify_rested_xp(%{character: character} = info, levels) do
    level = Map.get(character, :level) || 1
    pool = Map.get(character, :rest_bonus_xp) || 0

    case BezgelorProtocol.RestedXp.modify(pool, level, levels) do
      ^pool ->
        {info, []}

      new_pool ->
        total = Map.get(character, :total_xp) || 0

        if is_integer(Map.get(character, :id)),
          do: Store.impl().save_experience(character.id, total, level, new_pool)

        {%{info | character: Map.put(character, :rest_bonus_xp, new_pool)},
         [player(ServerExperienceGained.rest_gained(new_pool - pool))]}
    end
  end

  # NexusForever GrantLevel: Stat Level to everyone who sees the player, and the
  # player's properties recalculated for the new level.
  defp levels_gained(info, []), do: {info, []}

  defp levels_gained(info, levels) do
    level = List.last(levels)
    guid = Map.get(info, :guid, 0)

    info =
      if Map.has_key?(info, :properties),
        do: %{info | properties: PlayerProperties.for_character(info.character)},
        else: info

    # TODO: ServerEntityPropertiesUpdate for the recalculated properties, and
    # SpellManager.GrantSpells (new abilities for the level) - both need packets
    # and the Ability inventory that aren't ported yet.
    Logger.info("[Quest] Character #{Map.get(info.character, :id)} reached level #{level}")
    emit(info, :character_level_up, %{level: level, from: level - length(levels)})
    housing = housing_on_level(info.character, level - length(levels), level)

    stat =
      for l <- levels do
        all(%ServerEntityStatUpdateInteger{
          unit_id: guid,
          stat: ServerEntityStatUpdateInteger.stat_level(),
          value: l
        })
      end

    {info, housing ++ stat}
  end

  # A residence is made when the character reaches the housing level; without the basics
  # packet the client keeps no residence until the next login (no teleport home, no crate).
  defp housing_on_level(character, from, level) do
    min = BezgelorWorld.Housing.min_level()

    with true <- from < min and level >= min and is_integer(Map.get(character, :id)),
         %{id: id, privacy_level: privacy} <- BezgelorWorld.Housing.login_residence(character) do
      [
        player(%BezgelorProtocol.Packets.World.Housing.ServerHousingBasics{
          residence_id: id,
          privacy_flags: BezgelorWorld.Housing.Rules.privacy_flags(privacy || 0)
        })
      ]
    else
      _ -> []
    end
  end

  # ---------------------------------------------------------------------------

  defp log(info), do: Map.get(info, :quests) || QuestLog.new()

  defp check_ctx(info, ctx) do
    character = info.character
    # (Quest-state prerequisites, e.g. 3560 on "The Tower", read the log.)
    unit = quest_unit(info, Map.get(ctx, :unit, %{}))

    %{
      visible_creatures: MapSet.new(Map.get(ctx, :visible_creatures, [])),
      level: Map.get(character, :level) || 1,
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      faction: Map.get(character, :faction_id),
      meets_prerequisite: &Prerequisite.met?(&1, unit),
      communicator_offers?: &Communicator.offers?(&1, communicator_player(info, unit)),
      # Whether the player holds an item in the bags: a quest started by an item is accepted with it held.
      holds_item?: &holds_item?(info, &1),
      # How many of an item the bags hold: a work order is handed in only with all it asks for.
      item_count: &item_count(info, &1),
      item: nil,
      # Accepted from another player's share (no quest giver needed).
      shared: Map.get(ctx, :shared, false),
      # The day the accept is judged on: the caller's (a test picks the day the holiday rotation
      # offers the quest, `Quest.HolidayDailies`), else the wall clock (the real time outside a test build).
      now: Map.get(ctx, :now) || BezgelorCore.WallClock.now()
    }
  end

  # The player's spell unit with what quest prerequisites (Prerequisite.tbl)
  # also read: race, class, the quest log, the path, achievements and titles.
  # A full zone-built unit (`Spell.Unit.from_player/6`) already carries them;
  # this fills in what a pure/test-built unit is missing, so a clause never
  # falls through for want of data (the path- and achievement-gated quests).
  @doc "A player's spell unit with what Prerequisite.tbl also reads (race, class, path, quest log, achievements, titles)."
  def prerequisite_unit(info, unit), do: quest_unit(info, unit)

  # The player facts fill in what a unit built without a character record (a
  # test) is missing; a full zone unit wins (it knows the zone's world and
  # public events).
  defp quest_unit(info, unit), do: Map.merge(player_facts(info), unit)

  defp player_facts(info) do
    character = Map.get(info, :character, %{})

    Unit.player_facts(character, %{
      # The zone's quest log, and the active path it tracks (Path's state).
      quests: log(info),
      path: get_in(info, [:path, :active]) || Map.get(character, :active_path) || 0
    })
  end

  # The player as `BezgelorWorld.Quest.Communicator` checks it. A delivered
  # quest is deliverable when the player doesn't have it and meets its
  # prerequisites (faction, race, class, level, prerequisite quests).
  defp communicator_player(info, unit) do
    character = info.character
    log = log(info)
    unit = quest_unit(info, unit)

    player = %{
      level: Map.get(character, :level) || 1,
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      faction: Map.get(character, :faction_id),
      log: log,
      meets_prerequisite: &Prerequisite.met?(&1, unit)
    }

    deliverable? = fn quest_id ->
      with nil <- QuestLog.quest_state(log, quest_id),
           true <- QuestLog.loaded?(log, quest_id),
           true <- LiveEventGivers.offerable?(quest_id),
           {:ok, info_q} <- Info.get(quest_id) do
        QuestLog.meets_prerequisites?(log, info_q, player)
      else
        _ -> false
      end
    end

    Map.put(player, :deliverable?, deliverable?)
  end

  # The player for a designed call. The delivered quest's own Prerequisite row is not read: a
  # Mentioned quest is taken without it (`QuestLog.accept/3`), and the quest a call exists for may carry
  # one no player meets (8944's 6232 reads "level < 1"); its faction, race, class, level, prerequisite
  # quests and exclusions still are.
  defp designed_player(info, unit) do
    player = communicator_player(info, unit)
    log = log(info)
    open = %{player | meets_prerequisite: fn _ -> true end}

    deliverable? = fn quest_id ->
      with state when state in [nil, @mentioned_state] <- QuestLog.quest_state(log, quest_id),
           true <- QuestLog.loaded?(log, quest_id),
           {:ok, info_q} <- Info.get(quest_id) do
        QuestLog.meets_prerequisites?(log, info_q, open)
      else
        _ -> false
      end
    end

    Map.put(player, :deliverable?, deliverable?)
  end

  defp run(info, op, id, result), do: run(info, op, id, result, %{})

  # A refused accept or turn-in: the server log names it (`[Quest] refused`, a warning, so the day-one bot
  # reports it with its logs) and the player is told why in chat (`refusal/5`). A refusal of any other
  # operation is an info line, and nothing is sent: NexusForever raises a QuestException for it.
  defp run(info, op, id, {:error, reason}, ctx) when op in @told_ops,
    do: refusal(info, op, id, reason, ctx)

  defp run(info, op, id, {:error, reason}, _ctx) do
    # NexusForever raises a QuestException: nothing is sent back.
    Logger.info(
      "[Quest] Character #{Map.get(info.character, :id)} #{op} #{id} refused: #{inspect(reason)}"
    )

    {info, []}
  end

  defp run(info, _op, _id, {:ok, log, events}, _ctx) do
    # The quest abilities the client has been told about (`Abilities`): what
    # the log called for before this change, unless an earlier change of this
    # player already recorded it.
    shown = Map.get(info, :quest_spells) || Abilities.wanted(log(info))
    info = info |> Map.put(:quest_spells, shown) |> Map.put(:quests, log)

    {info, out} = carry_out(info, events)
    {info, counted} = count_finished_quests(info, events)
    {info, credited} = credit_completed_quests(info)
    {info, {removals, additions}} = sync_quest_abilities(info)
    held_awards(info)
    # Shortcuts that go are sent before the updates, those that come after them: the stock
    # QuestLog redraws the selected quest on each objective update, and an objective it lists
    # as done while the client still holds its shortcut gives a spell row with no text above
    # it, which QuestLog.lua's ResizeRight cannot measure (#1954, Unnatural Selection 6918).
    {info, removals ++ out ++ counted ++ credited ++ additions}
  end

  # The events in their order. At a hand-in the player is told the quest is completed before they are told of its
  # rewards, as on retail: the chat has "Quest Completed", then the experience, then the money. Only that packet goes
  # ahead: what follows from the state change here comes after the rewards, where its event is.
  @reward_events ~w(item xp currency reputation tradeskill_xp account_currency grant_tradeskill rotation_essence)a
  defp carry_out(info, events) do
    completed = QuestLog.state(:completed)

    {info, out, _rewards_at} =
      Enum.reduce(events, {info, [], nil}, fn event, {info, out, rewards_at} ->
        {info, more} = perform(info, event)

        case event do
          {:send, %ServerQuestStateChange{state: ^completed}} when is_integer(rewards_at) ->
            [told | follows] = more
            {info, List.insert_at(out, rewards_at, told) ++ follows, rewards_at}

          _ ->
            rewards_at = rewards_at || if(elem(event, 0) in @reward_events, do: length(out))
            {info, out ++ more, rewards_at}
        end
      end)

    {info, out}
  end

  # A quest handed in moves the steps of other quests that count finished quests
  # (`Quest.FinishedQuestSteps`), in the same transaction as the turn-in.
  defp count_finished_quests(info, events) do
    for {:complete, %{id: id}} <- events, {:ok, finished} <- [Info.get(id)], reduce: {info, []} do
      {info, out} ->
        match? = fn _quest_id, o -> FinishedQuestSteps.counts?(o, finished) end

        case QuestLog.objective_update_matching(log(info), match?, 1) do
          {:ok, log, events} -> perform_all(Map.put(info, :quests, log), events, out)
          {:error, _reason} -> {info, out}
        end
    end
  end

  defp perform_all(info, events, out) do
    Enum.reduce(events, {info, out}, fn event, {info, out} ->
      {info, more} = perform(info, event)
      {info, out ++ more}
    end)
  end

  # Achievements the retail scripts awarded for a quest step the log shows done
  # (`Progress.ScriptedAwards.for_quest_log/1`). Granting one the character has does nothing, so
  # every quest change and zone change asks again: a grant dropped while the tracker was not up is
  # made at the next one.
  defp held_awards(info) do
    for id <- BezgelorWorld.Progress.ScriptedAwards.for_quest_log(log(info)),
        do: publish(info, {:scripted_grant, id})

    :ok
  end

  # The reputations of quests completed before the server gave them (`Info.unlisted_reputations/1`). Only at a zone
  # change, so the hand-in itself never gives them twice; the tracker gives one to a character without any amount.
  defp owed_reputations(info) do
    held = BezgelorWorld.Progress.ReputationCache.get(character_id(info))

    for {quest_id, reputations} <- Info.unlisted_reputations(),
        QuestLog.quest_state(log(info), quest_id) == QuestLog.state(:completed),
        {faction, amount} <- reputations,
        not Map.has_key?(held, faction),
        do: publish(info, {:reputation_owed, faction, amount})

    :ok
  end

  # CompleteQuest (24) objectives of an Accepted quest whose quest is already
  # Completed. A sequential one waits for the steps before it, which may finish
  # after the accept ("All In Good Faith" 6587: the trust of one Pell was gained
  # before the quest was taken). Every change of the log re-offers them, so one
  # that is or became updateable is credited, and QuestLog's own checks keep the
  # others back.
  defp credit_completed_quests(info) do
    # With them, the terminal steps of a player bound there already (credit_bound_terminal/1).
    {info, bound} = credit_bound_terminal(info)
    {info, completed} = credit_completed_quest_objectives(info)
    {info, bound ++ completed}
  end

  defp credit_completed_quest_objectives(info) do
    log = log(info)

    match? = fn _quest_id, o ->
      o.type == @complete_quest and
        QuestLog.quest_state(log, o.data) == QuestLog.state(:completed)
    end

    case QuestLog.objective_update_matching(log, match?, 1) do
      {:ok, ^log, []} ->
        {info, []}

      {:ok, new_log, events} ->
        info = Map.put(info, :quests, new_log)

        {info, credited} =
          Enum.reduce(events, {info, []}, fn event, {info, out} ->
            {info, more} = perform(info, event)
            {info, out ++ more}
          end)

        {info, credited}

      {:error, _reason} ->
        {info, []}
    end
  end

  # ServerQuestSpellShortcut for the change in the quest abilities the log
  # calls for, as `{removals, additions}`. Nested runs (a state change that updates objectives) update
  # `:quest_spells` first, so nothing is sent twice.
  defp sync_quest_abilities(info) do
    shown = Map.get(info, :quest_spells) || MapSet.new()
    wanted = Abilities.wanted(log(info))

    if MapSet.equal?(shown, wanted) do
      {info, {[], []}}
    else
      for {spell, objective} <- MapSet.difference(wanted, shown) do
        Logger.info(
          "[Quest] Character #{Map.get(info.character, :id)} quest ability #{spell} for objective #{objective}"
        )

        emit(info, :quest_ability_granted, %{spell4_id: spell, objective_id: objective})
      end

      {Map.put(info, :quest_spells, wanted), Abilities.split_packets(shown, wanted)}
    end
  end

  @doc """
  Whether `spell4_id` is a quest shortcut the player has now.
  """
  @spec quest_ability?(map(), non_neg_integer()) :: boolean()
  def quest_ability?(info, spell4_id), do: Abilities.allowed?(log(info), spell4_id)

  @doc "The cast source of an open quest shortcut."
  def quest_cast_source(info, spell4_id), do: Abilities.cast_source(log(info), spell4_id)

  # A state change also runs what follows from it (`state_changed/3`).
  defp perform(info, {:send, %ServerQuestStateChange{quest_id: id, state: state} = packet}) do
    {info, more} = state_changed(info, id, state)
    {info, [player(packet) | more]}
  end

  # A work order Accepted again (`QuestLog.recount_order/3`): no new accept, so nothing it sets off.
  defp perform(info, {:reopened, packet}), do: {info, [player(packet)]}

  defp perform(info, {:send, packet}), do: {info, [player(packet)]}

  # A quest's stored state is always the log's current one: the events a change
  # emits carry the log as it was when they were built, and a later change in
  # the same run (an accept credits the quest's CollectItem objectives from the
  # bag) must not be overwritten by an older snapshot. A Completed quest is
  # history, not a row, so its save is skipped.
  defp perform(info, {:save, quest}) do
    case Map.get(log(info).quests, quest.id) do
      # Not in the log (abandoned in this run): store the event's copy.
      nil ->
        store(info, &Store.impl().save_quest(&1, quest))

      %{state: state} = current ->
        if state == QuestLog.state(:completed),
          do: {info, []},
          else: store(info, &Store.impl().save_quest(&1, current))
    end
  end

  defp perform(info, {:delete, quest_id}),
    do: store(info, &Store.impl().delete_quest(&1, quest_id))

  defp perform(info, {:complete, quest}), do: store(info, &Store.impl().complete_quest(&1, quest))

  # A tester command took the quest out of the log and the history.
  defp perform(info, {:forget, quest_id}) do
    impl = Store.impl()

    store(info, fn character_id ->
      if Code.ensure_loaded?(impl) and function_exported?(impl, :forget_quests, 2),
        do: impl.forget_quests(character_id, [quest_id]),
        else: impl.delete_quest(character_id, quest_id)
    end)
  end

  defp perform(info, {:xp, amount, reason}), do: grant_xp(info, amount, reason)

  # A run's ColdCash (`Run.payout/2`): a Signature account gets a quarter more, rounded down (20 -> 25, 30 -> 37,
  # as the recordings show); every other account gets the amount. Quest and store ColdCash are not raised.
  defp perform(info, {:run_currency, currency_type, amount}) do
    amount = run_amount(Map.get(info.character, :account_id), amount)
    perform(info, {:currency, currency_type, amount})
  end

  defp perform(info, {:currency, currency_type, amount}) do
    case character_id(info) do
      nil ->
        {info, []}

      id ->
        case Store.impl().add_currency(id, currency_type, amount) do
          {:ok, total} ->
            emit(info, :currency_changed, %{
              currency_type: currency_type,
              amount: amount,
              balance: total,
              source: Map.get(info, :reward_source, :quest)
            })

            {info,
             paid_line(info, currency_type, amount) ++
               [
                 player(%ServerCombatReward{
                   stat: ServerCombatReward.currency_stat(currency_type),
                   new_value: total
                 })
               ]}

          {:error, reason} ->
            Logger.warning(
              "[Quest] Currency #{currency_type} x#{amount} not added: #{inspect(reason)}"
            )

            # Inside a turn-in the whole turn-in is undone (`atomically/3`).
            if Process.get(:quest_tx),
              do: raise("currency #{currency_type} x#{amount} not added: #{inspect(reason)}")

            {info, []}
        end
    end
  end

  defp perform(info, {kind, item_id, count})
       when kind in [
              :item,
              :push_item,
              :take_item,
              :hand_in_item,
              :quest_drop,
              :supply_item,
              :return_item
            ] do
    packets = BezgelorWorld.Quest.ItemRewards.handle(kind, character_id(info), item_id, count)
    {info, more} = collected_changed(info, [item_id])
    {info, Enum.map(packets, &player/1) ++ more}
  end

  # A copy with a level of its own (a veteran expedition's item).
  defp perform(info, {:item, item_id, count, attrs}) do
    packets =
      BezgelorWorld.Quest.ItemRewards.handle(:item, character_id(info), item_id, count, attrs)

    {info, more} = collected_changed(info, [item_id])
    {info, Enum.map(packets, &player/1) ++ more}
  end

  # Tradeskill XP (a work order's reward): the tier's tradeskill gets it when the character has it active.
  defp perform(info, {:tradeskill_xp, tier_id, amount}) do
    with id when is_integer(id) <- character_id(info),
         %{tradeSkillId: tradeskill_id} <- BezgelorData.Tradeskills.tier_row(tier_id) do
      {_gained, packets} = BezgelorWorld.Tradeskills.award_xp(id, tradeskill_id, amount, :quest)
      {info, Enum.map(packets, &player/1)}
    else
      _ -> {info, []}
    end
  end

  # A quest's reputations (`QuestLog.rewards/3`): the tracker applies them.
  # One no table has makes a hostile faction neutral, once: a second hand-in (a tester's `/c quest reset`) adds nothing.
  defp perform(info, {:reputation, faction, amount}) do
    if Enum.any?(Info.unlisted_reputations(), fn {_quest, given} -> {faction, amount} in given end),
      do: publish(info, {:reputation_owed, faction, amount}),
      else: publish(info, {:reputation_gain, faction, amount, :quest})

    {info, []}
  end

  # Account currency reward (Quest2Reward type 7: OmniBits, the Primal Matrix essences).
  # The balance belongs to the account; the client learns of it by ServerAccountCurrencyGrant.
  defp perform(info, {:account_currency, currency_id, amount, source}) do
    case Map.get(info.character, :account_id) do
      account_id when is_integer(account_id) ->
        case Store.impl().add_account_currency(
               account_id,
               currency_id,
               amount,
               account_currency_details(source)
             ) do
          {:ok, balance, packets} ->
            Logger.info(
              "[Quest] Character #{Map.get(info.character, :id)} received #{amount} of account currency #{currency_id} for #{source_label(source)}, balance #{balance}"
            )

            :telemetry.execute(
              [:bezgelor, :quest, :account_currency_reward],
              %{amount: amount},
              Map.put(account_currency_meta(source), :currency_id, currency_id)
            )

            {info, Enum.map(packets, &player/1)}

          {:error, reason} ->
            Logger.warning(
              "[Quest] Account currency #{currency_id} x#{amount} (#{source_label(source)}) not added: #{inspect(reason)}"
            )

            # Inside a turn-in the whole turn-in is undone (`atomically/3`).
            if Process.get(:quest_tx),
              do:
                raise("account currency #{currency_id} x#{amount} not added: #{inspect(reason)}")

            {info, []}
        end

      _ ->
        Logger.warning(
          "[Quest] Character #{Map.get(info.character, :id)} has no account; account currency #{currency_id} x#{amount} (#{source_label(source)}) not added"
        )

        {info, []}
    end
  end

  # Rotation essence reward (Quest2Reward type 10, the level 50 dailies): the amount is the
  # quest's, the essence is the day's (`Rewards.RotationEssence`), paid like any account currency.
  defp perform(info, {:rotation_essence, amount, quest_id}) do
    rows = BezgelorData.Store.list(:reward_rotation_essences)
    level = Map.get(info.character, :level) || 1

    case BezgelorWorld.Rewards.RotationEssence.currency(rows, level, DateTime.utc_now()) do
      {:ok, currency_id} ->
        perform(info, {:account_currency, currency_id, amount, quest_id})

      :none ->
        Logger.warning(
          "[Quest] No rotation essence for level #{level}; quest #{quest_id}'s #{amount} essence not paid"
        )

        {info, []}
    end
  end

  # Teaches a tradeskill (Quest2Reward type 5). Both slots taken or already known: the quest
  # still completes, nothing is taught (the log says why).
  defp perform(info, {:grant_tradeskill, tradeskill_id, quest_id}) do
    case character_id(info) do
      id when is_integer(id) ->
        character = %{id: id, name: Map.get(info.character, :name)}

        case BezgelorWorld.Tradeskills.grant(character, tradeskill_id, :quest) do
          {:ok, packets} ->
            Logger.info(
              "[Quest] Quest #{quest_id} taught character #{id} tradeskill #{tradeskill_id}"
            )

            :telemetry.execute([:bezgelor, :quest, :tradeskill_reward], %{count: 1}, %{
              quest_id: quest_id,
              tradeskill_id: tradeskill_id
            })

            {info, Enum.map(packets, &player/1)}

          {:error, _reason} ->
            {info, []}
        end

      _ ->
        {info, []}
    end
  end

  defp perform(info, {:unhandled_reward, type, reward_id}) do
    Logger.warning("[Quest] Unhandled quest reward type #{type} (Quest2Reward #{reward_id})")
    {info, []}
  end

  defp store(info, fun) do
    if id = character_id(info), do: fun.(id)
    {info, []}
  end

  defp character_id(info) do
    case Map.get(info.character, :id) do
      id when is_integer(id) -> id
      _ -> nil
    end
  end

  # A reward command for BezgelorWorld.Progress. The reputation of a hand-in is stored with it as owed (`as_one/2`).
  defp publish(info, {kind, _, _} = event) when kind == :reputation_owed, do: reputation(info, event)
  defp publish(info, {:reputation_gain, _, _, :quest} = event), do: reputation(info, event)
  defp publish(info, event), do: BezgelorWorld.Progress.publish(character_id(info), event)

  defp reputation(info, event) do
    if Process.get(:quest_tx) do
      Process.put(:quest_owed, [event | Process.get(:quest_owed, [])])
      :ok
    else
      BezgelorWorld.Progress.publish(character_id(info), event)
    end
  end

  # A stream event (Bezgelor.Events) for this character; Progress.Feed passes
  # the ones that count on to achievements.
  defp emit(info, name, attrs) do
    if id = character_id(info), do: Bezgelor.Events.emit(name, Map.put(attrs, :character_id, id))
    :ok
  end

  @doc """
  bez-n4e: whether the unit `unit_key` (a creature `creature_id`) is spent for
  this player: it advanced an objective of an active quest
  (`quest.used_units`, set by `activated/3` and `interacted/3`) and no
  objective still unfinished could use it again (a later step of the same
  quest, Veggie Cannon 2716, keeps the cannon; a ride not yet over keeps its quest
  vehicle, bez-yvb). The zone hides a spent unit
  from the player that used it, so its interaction prompt goes (bez-g3x); it
  weighs the public events' use of the unit too (`unit_recorded?/2`,
  `unit_usable?/3` and its own record, `Zone.Instance`).
  """
  @spec unit_spent?(map(), non_neg_integer(), term()) :: boolean()
  def unit_spent?(info, creature_id, unit_key),
    do: unit_recorded?(info, unit_key) and not unit_usable?(info, creature_id, unit_key)

  @doc """
  Does the client stop offering the unit by itself, its checklist bit `checklist_bit` being set: its `prerequisiteIdAnimState`,
  followed through the type 11 references it holds, has a type 94 condition (the unit's bit in the progress of a quest's
  objective), and the bit is set in the objective that condition names? The Signal Flare of "Lighting the Way" (26016) does,
  through 11686. A unit whose gate does not read its bit (a Trapped Scanbot, 25036, whose gate 8509 is a quest state) is
  offered as it was before the bit was set, so a unit spent by its own use is not kept in view by the bit (#1324). Nor is one
  whose gate reads another objective than the one that counts it: Gizmo's parts (70247 to 70249, "All Broke Up" 9958) count
  for the third step and their gate 37306 reads the sixth, a hidden one (#3491).
  """
  @spec interaction_shut_by_bit?(map(), non_neg_integer(), term()) :: boolean()
  def interaction_shut_by_bit?(info, creature_id, checklist_bit) do
    with {:ok, creature} <- BezgelorData.Store.get_creature_full(creature_id),
         id when is_integer(id) and id > 0 <- Map.get(creature, :prerequisiteIdAnimState) do
      Enum.any?(checklist_conditions(id, 4), fn {quest_id, index} ->
        with %{} = quest <- Map.get(log(info).quests, quest_id),
             {:ok, info_q} <- Info.get(quest_id),
             %{} = objective <- Enum.at(info_q.objectives, index) do
          QuestLog.checklist_bit?(quest, objective, index, checklist_bit)
        else
          _ -> false
        end
      end)
    else
      _ -> false
    end
  end

  # The Eldan Power Controller and the Eldan Fail-Safe of "Terminated!" (5696); the Molecular Reconstructor and the
  # Mutagenic Deconstructor of "Symptoms May Include" (7754); the Eldan Control Panel, the Eldan Switch, the Eldan Circuit and the
  # Caretaker of "Closing the Circuit" (4825); the controllers and the energizer of "The Sunken Temple" (6794).
  @kept_when_used [24_931, 24_934, 39_272, 39_273, 19_368, 19_369, 19_379, 23_593, 31_416, 31_518, 31_558]

  @doc """
  Does the unit stay in the view of the player who has used it and has nothing left to do with it? The two consoles of
  "Terminated!" (5696) do in the recording of the quest: the client draws each done by a gate of its own (Creature2
  `prerequisiteIdPriority00`: 8346, the first step of 5696; 12091, the quest achieved), and it offers no use of them.
  So do the two panels of "Symptoms May Include" (7754) in the recording of that quest, until after the hand-in, and the
  switch, the circuit, the panel and the Caretaker of "Closing the Circuit" (4825) in that of theirs (7031, 7032 and 7846),
  the Caretaker with its last line over it. The pieces of the circuit of "The Sunken Temple" (6794) stay lit over all tries in
  the recording of that quest; a lit one can be used again and does not count (`Quest.TempleCircuit.counts?/4`).
  """
  @spec kept_when_used?(non_neg_integer()) :: boolean()
  # The Snowshadow Energy Cages of "Freedom at Snowshadow" (5315): in the recording of the quest a hacked cage stays, its
  # field out (its first Creature2 animation priority reads its bit). Without the unit the client drew the map's own, shut.
  def kept_when_used?(20_427), do: true
  # The Psionic Portal Dynamos of "Psychic Rescue in Progress" (9063, 9122): in the recording of the quest the console stays
  # beside the couch, before and after the way through the portal it opens.
  @psionic_dynamos [60_192, 60_193]
  def kept_when_used?(creature_id) when creature_id in @psionic_dynamos, do: true

  # The four test animals of "Some Testing Required" (5057): in the recording of the quest they stay before Vikmos once
  # fed, the two that died too, until the hand-in.
  def kept_when_used?(creature_id) when creature_id in [20_478, 20_479, 20_480, 20_481], do: true

  # The Matrix Defense Consoles of "Defeat the Custodian" (7922) and "Face the Custodian" (7997): in the recording of the
  # quest the used console's screen turns red and stays so. The client draws that by the unit's own gates (Creature2
  # `prerequisiteIdPriority00` 24154, 24155: the step done); without the unit it drew the map's prop, its screen green.
  @defense_consoles [45_364, 45_365]
  def kept_when_used?(creature_id) when creature_id in @defense_consoles, do: true

  # What the player burned stands there and burns (`Quest.BurnedUnits`): in the recordings of 5609 and 4743 the tent
  # and the shack stay, after the hand-in too.
  @burned_units BezgelorWorld.Quest.BurnedUnits.units()
  def kept_when_used?(creature_id) when creature_id in @burned_units, do: true

  # The Fence Control Panels and Kendra's cage of "Leave No Man Behind" (4799): in the recording of the quest the used
  # panels stay lit at their pens and the cage stays, open (its Creature2 animation priorities read the step).
  def kept_when_used?(creature_id) when creature_id in [22_429, 17_917], do: true

  # The ordinary patrons of "The Black Hoods" (5070): in the recording of the quest one who was asked loses his marker and
  # stays where he is.
  def kept_when_used?(creature_id) when creature_id in [20_527, 20_554, 20_555, 21_517], do: true

  # Corporal Maxog of "No Man Left For Dead" (5530) and Lieutenant Jareus, his Dominion twin (5717): the dead owners of the
  # flamethrower. In two recordings of the quest Maxog still lies there after his use and after the hand-in.
  @flamethrower_owners [24_572, 25_031]
  def kept_when_used?(creature_id) when creature_id in @flamethrower_owners, do: true

  # The Cargo Lifter of "Swapping Troubles" (7003): in a recording of the quest it still floats there, empty, once the eggs
  # are picked up.
  def kept_when_used?(33_699), do: true

  # The Info Column of "Escape from Junction Snowshadow" (5112): in two recordings of the quest it stays as it is once the code
  # has been entered. The chopper on the roof stays too (ours), for a player who comes back to it from the middle of its scene.
  def kept_when_used?(creature_id) when creature_id in [20_626, 52_811], do: true

  # Arvine Moonleaf's grave marker of "In Memory" (8813): the flowers the client shows once the step is done (46635,
  # prerequisite 18875) lie at it.
  def kept_when_used?(46_632), do: true

  # And a unit whose own activate condition reads the step its use has done (`ObjectiveRules.steps_shut_by_use/1`: the Soul
  # Sprouts of "The Cries of the Forest", 5118): the client stops offering it, and in the recording of the quest the plant
  # still stands there without its glow.
  def kept_when_used?(creature_id),
    do: creature_id in @kept_when_used or ObjectiveRules.steps_shut_by_use(creature_id) != []

  @doc """
  Does the client give the unit of `creature_id` a look of its own once its checklist bit is set:
  one of its Creature2 animation priorities (`prerequisiteIdPriority00` to `04`) reads the bit?
  The Trapped Scanbot (25036) stands up: Default_Stand (ModelSequence 150) under 22665, the bit
  set, in place of its base pose (210, Default_BasePose).
  """
  @spec done_look?(non_neg_integer()) :: boolean()
  # The Fallen Crewmen of "Nobody Left Behind" (5254): their script has them stand up (`BezgelorWorld.Scripts.FallenCrewmen`).
  def done_look?(21_511), do: true

  def done_look?(creature_id) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        Enum.any?(0..4, fn i ->
          case Map.get(creature, :"prerequisiteIdPriority0#{i}") do
            id when is_integer(id) and id > 0 -> prerequisite_reads_bit?(id, 4)
            _ -> false
          end
        end)

      _ ->
        false
    end
  end

  @doc """
  Does the client show the unit of `creature_id` done for this player by itself, from their quest
  log? Both must hold:

    * it no longer offers the unit: its activation gate (`prerequisiteIdAnimState`) fails, or the
      quest step the row names (`questAnimStateId`, `questAnimObjectiveIndex`) is not the one the
      player is on. The client reads that step before it offers a unit (0x1405a8b30: the quest
      Accepted and the objective active, 0x140550c00; index 0xFFFFFFFF asks for the quest alone);
    * the look it draws (the first animation priority that has a sequence and whose condition holds)
      is another than the one it drew before the quest's steps were done, so the unit's look tells
      the player it is done.

  The Shadeleaf Weavers of quest 5796 (10137, #1434) lie wounded (State_Wounded_Ground_03 under
  30182) in place of kneeling, the Circuit Switches of Servicing Circuitry (73498, 74745, 74746,
  #1861) play AP_State0_Idle in place of AP_State3_Idle. A look that reads the checklist bit alone
  is not one of these (`done_look?/1`, the Trapped Scanbot 25036), nor is a vehicle's: the player
  leaves in it (the Stinger 20169).
  """
  @spec done_look_shown?(map(), non_neg_integer()) :: boolean()
  def done_look_shown?(info, creature_id) do
    with {:ok, creature} <- BezgelorData.Store.get_creature_full(creature_id),
         true <- Map.get(creature, :unitVehicleId) in [0, nil],
         log = log(info),
         true <- closed_by_client?(creature, log),
         [_ | _] = steps <- look_steps(creature) do
      drawn_look(creature, log) != drawn_look(creature, reopened(log, steps))
    else
      _ -> false
    end
  end

  @any_objective 0xFFFFFFFF

  # The client's own check of the row before it offers the unit (`done_look_shown?/2`). A gate the
  # server cannot decide (the checklist bit) does not close it.
  defp closed_by_client?(creature, log) do
    gate = Map.get(creature, :prerequisiteIdAnimState)
    quest_id = Map.get(creature, :questAnimStateId) || 0

    Prerequisite.decide(gate, %{quests: log}) == false or
      (quest_id > 0 and
         case Map.get(creature, :questAnimObjectiveIndex) do
           @any_objective -> QuestLog.quest_state(log, quest_id) != QuestLog.state(:accepted)
           index -> not QuestLog.objective_active?(log, quest_id, index)
         end)
  end

  # The sequence the client's animation priorities give the unit for this quest log.
  defp drawn_look(creature, log) do
    Enum.find_value(0..4, fn i ->
      sequence = Map.get(creature, :"modelSequenceIdAnimationPriority0#{i}") || 0

      if sequence > 0 and
           Prerequisite.met?(Map.get(creature, :"prerequisiteIdPriority0#{i}"), %{quests: log}),
         do: sequence
    end)
  end

  # What of the quest log the unit's look reads: `{quest, nil}` for a quest's state (type 6),
  # `{quest, index}` for one of its steps (43 active, 68 complete).
  defp look_steps(creature) do
    0..4
    |> Enum.flat_map(&prerequisite_steps(Map.get(creature, :"prerequisiteIdPriority0#{&1}"), 4))
    |> Enum.uniq()
  end

  defp prerequisite_steps(id, depth) when id in [0, nil] or depth == 0, do: []

  defp prerequisite_steps(id, depth) do
    case BezgelorData.Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          object = Map.get(row, :"objectId#{i}")

          case Map.get(row, :"prerequisiteTypeId#{i}") do
            6 -> [{object, nil}]
            type when type in [43, 68] -> [{object, Map.get(row, :"value#{i}")}]
            11 -> prerequisite_steps(object, depth - 1)
            _ -> []
          end
        end)

      _ ->
        []
    end
  end

  # The log as it was before these steps were done: their quests Accepted, the steps at nothing.
  defp reopened(log, steps) do
    Enum.reduce(steps, log, fn {quest_id, index}, log ->
      case log.quests do
        %{^quest_id => quest} ->
          objectives =
            if index, do: List.replace_at(quest.objectives, index, 0), else: quest.objectives

          quest = %{quest | state: QuestLog.state(:accepted), objectives: objectives}
          %{log | quests: Map.put(log.quests, quest_id, quest)}

        _ ->
          log
      end
    end)
  end

  defp prerequisite_reads_bit?(id, depth), do: checklist_conditions(id, depth) != []

  # The `{quest, objective index}` of the type 94 conditions of prerequisite `id` and of those it refers to.
  defp checklist_conditions(_id, 0), do: []

  defp checklist_conditions(id, depth) do
    case BezgelorData.Store.get_prerequisite(id) do
      {:ok, row} ->
        Enum.flat_map(0..2, fn i ->
          case Map.get(row, :"prerequisiteTypeId#{i}") do
            94 -> [{Map.get(row, :"objectId#{i}"), Map.get(row, :"value#{i}") || 0}]
            11 -> checklist_conditions(Map.get(row, :"objectId#{i}"), depth - 1)
            _ -> []
          end
        end)

      _ ->
        []
    end
  end

  @doc """
  Has the unit `unit_key` a live record in any quest of the player's log (`quest.used_units`), or is it the unit of a
  step's own place whose step is done (`StepPlaces.done?/2`: a journal of "A Rose Forgotten", also for who joined its
  wave defence without reading it)?
  """
  @spec unit_recorded?(map(), term()) :: boolean()
  def unit_recorded?(info, unit_key),
    do:
      Enum.any?(log(info).quests, fn {_id, quest} -> QuestLog.unit_recorded?(quest, unit_key) end) or
        StepPlaces.done?(log(info), unit_key)

  @doc """
  The virtual items using `creature_id` drops for the player: those of the active steps of their
  accepted quests that the unit stands in for and whose item is looted
  (`ObjectiveRules.looted?/1`). Picking one up is the step's progress
  (`BezgelorWorld.Zone.Loot.virtual_dropped/4`).
  """
  @spec virtual_drops(map(), non_neg_integer()) :: [non_neg_integer()]
  def virtual_drops(info, creature_id) do
    log = log(info)

    for {quest, info_q} <- accepted_quests(log),
        {o, index} <- Enum.with_index(info_q.objectives),
        ObjectiveRules.looted?(o),
        ObjectiveRules.anim_stand_in?(o, creature_id),
        QuestLog.objective_active?(log, quest.id, index),
        uniq: true,
        do: o.data
  end

  @doc """
  What the kill of the unit (`creature_id`, `unit_key`) leaves for the player to pick up, `{virtual item, pieces}` a
  bag: for each active step of their accepted quests that the kill serves and whose item is loot
  (`BezgelorWorld.Quest.KillDrops`). An item two steps want is left once, the pickup counts for both. As for a step the
  kill counts for, a unit whose use already did the step leaves nothing. Bags still on the ground are not looked at:
  recordings show more of them than the step needs.
  """
  @spec kill_drops(map(), non_neg_integer(), term()) :: [{non_neg_integer(), pos_integer()}]
  def kill_drops(info, creature_id, unit_key) do
    for o <- wanted_drops(info, creature_id, unit_key),
        pieces <- KillDrops.bags(o, creature_id),
        do: {o.data, pieces}
  end

  @doc """
  What falls off `unit` for the player to pick up as a hit takes it down to `health`, for the steps its kill would leave
  something for (`kill_drops/3`), when it is mined (`KillDrops.mined?/1`).
  """
  @spec mined_drops(map(), map(), number(), term()) :: [{non_neg_integer(), pos_integer()}]
  def mined_drops(info, %{creature_id: creature_id} = unit, health, unit_key) do
    with [_ | _] = bags <- KillDrops.mined_bags(unit, unit.health, health) do
      for o <- wanted_drops(info, creature_id, unit_key), pieces <- bags, do: {o.data, pieces}
    end
  end

  # The steps, one for each item, that a kill of the unit leaves something for.
  defp wanted_drops(info, creature_id, unit_key) do
    log = log(info)
    groups = MapSet.new(Relations.target_groups(creature_id))

    wanted =
      for {quest, info_q} <- accepted_quests(log),
          {o, index} <- Enum.with_index(info_q.objectives),
          KillDrops.drops?(o),
          QuestLog.objective_active?(log, quest.id, index),
          not (unit_key != nil and QuestLog.unit_used?(quest, o.id, unit_key)),
          ObjectiveRules.matches?(o, {:kill, creature_id}, groups),
          imbuement_worn?(info, quest.id),
          do: o

    Enum.uniq_by(wanted, & &1.data)
  end

  @doc "Does an active step of the player's accepted quests collect virtual item `virtual_id`?"
  @spec collecting?(map(), non_neg_integer()) :: boolean()
  def collecting?(info, virtual_id) do
    log = log(info)

    Enum.any?(accepted_quests(log), fn {quest, info_q} ->
      info_q.objectives
      |> Enum.with_index()
      |> Enum.any?(fn {o, index} ->
        o.type == 32 and o.data == virtual_id and QuestLog.objective_active?(log, quest.id, index)
      end)
    end)
  end

  @doc """
  What the use of the unit (`creature_id`, `unit_key`) leaves for the player to pick up, `{virtual item, pieces}` a bag:
  for each active step of their accepted quests whose item that unit holds (`KillDrops.use_leaves?/2`) and that has not
  had this unit yet. `use_dropped/3` records the use.
  """
  @spec use_drops(map(), non_neg_integer(), term()) :: [{non_neg_integer(), pos_integer()}]
  def use_drops(info, creature_id, unit_key) do
    log = log(info)

    wanted =
      for {quest, info_q} <- accepted_quests(log),
          {o, index} <- Enum.with_index(info_q.objectives),
          KillDrops.use_leaves?(o, creature_id),
          QuestLog.objective_active?(log, quest.id, index),
          not (unit_key != nil and QuestLog.unit_used?(quest, o.id, unit_key)),
          do: o

    for o <- Enum.uniq_by(wanted, & &1.data),
        pieces = KillDrops.use_bag(o, creature_id),
        pieces > 0,
        do: {o.data, pieces}
  end

  @doc "The unit has left its bag (`use_drops/3`): it is used for the steps it did so for, which have not moved yet."
  @spec use_dropped(map(), non_neg_integer(), term()) :: {map(), outbound()}
  def use_dropped(info, creature_id, unit_key) do
    match? = fn _quest_id, o -> KillDrops.use_leaves?(o, creature_id) end
    run(info, :activate, creature_id, QuestLog.record_use(log(info), match?, unit_key))
  end

  @doc """
  The player picked up `count` of virtual item `virtual_id`: the VirtualCollect (32) steps that collect it progress. What
  a kill left (`source` `:kill`) counts only for the steps that are done this way: a hidden step of the same item (the
  tallies of "Scrolls of Flamedancer Lore", 7380) has counted the kill already. An imbuement's item is worn for the
  pickup too, and the last one finishes the imbuement ("Waste Not, Want Not", 9281). A fragment that fell off a primal
  crystal (`:mined`, `BezgelorWorld.Zone.QuestCrystals`) counts for nothing: the crystal's break does the step.
  """
  @spec virtual_looted(map(), non_neg_integer(), pos_integer(), atom()) :: {map(), outbound()}
  def virtual_looted(info, _virtual_id, _count, :mined), do: {info, []}

  def virtual_looted(info, virtual_id, count, source) do
    match? = fn quest_id, o ->
      o.type == 32 and o.data == virtual_id and (source != :kill or KillDrops.drops?(o)) and
        imbuement_worn?(info, quest_id)
    end

    {info, out} = run(info, :objective, 32, QuestLog.objective_update_matching(log(info), match?, count))
    {info, imbued} = complete_imbuements(info)
    {info, out ++ imbued}
  end

  @doc """
  Can the unit (`creature_id`, `unit_key`) still advance an objective of an accepted quest
  for the player: an unfinished activation objective it has not counted for, a kill
  objective wanted now, or an unfinished holdout that starts with it (`BezgelorData.QuestHoldouts`: the
  recordings show the charge of "Ravenous Dusk" and the consoles of "Last One In, Shut the Door" there all
  through the fight, and a lost one starts again with them)?
  """
  @spec unit_usable?(map(), non_neg_integer(), term()) :: boolean()
  def unit_usable?(info, creature_id, unit_key) do
    groups = MapSet.new(Relations.target_groups(creature_id))
    quests = accepted_quests(log(info))

    Enum.any?(quests, fn {quest, info_q} ->
      ride_kept?(quest, info_q, creature_id, unit_key) or
        info_q.objectives
        |> Enum.with_index()
        |> Enum.any?(fn {o, index} ->
          Enum.at(quest.objectives, index, 0) < Info.max_progress(o) and
            not Info.checklist_follower?(o, info_q.objectives) and
            not StepPlaces.elsewhere?(o.id, unit_key) and
            (((Info.counts_again?(o) or not QuestLog.unit_used?(quest, o.id, unit_key)) and
                (ObjectiveRules.matches?(o, {:activate, creature_id}, groups) or
                   BezgelorWorld.Escorts.ride_vehicle(o.id) == creature_id)) or
               BezgelorData.QuestHoldouts.starter(BezgelorData.QuestHoldouts.get(o.id)) == creature_id or
               kill_wanted_now?(log(info), quest.id, index, o, creature_id))
        end)
    end)
  end

  # SummonVehicle (Spell4Effects effectType 6).
  @effect_summon_vehicle 0x06

  # A unit that gives the player a vehicle stays usable while the quest it served is unfinished:
  # the quest's other steps are done from the vehicle, so a pilot who left it (or was put off it)
  # takes it again. The Mark IX Rocket Bike of "Storm the Gates" (17195, activate spell 39310, a
  # SummonVehicle of 22404) counts for "Get on the bike" (6492) only; the rockets that kill the Murgh
  # (6424) and destroy the huts (6540) are its own, and once spent the bike went out of view for good
  # (#1093, #1735). Designed (docs/design/designed-values.md, "A quest unit that gives a vehicle").
  #
  # The Delivery Worker's Uniforms of Dicey Deliveries (9758, 9759) likewise: the gifts are the buttons
  # of the uniform's bar, and one use counts both of its steps (21177 and 18733 / 21178 and 18730), so a
  # player who took it off or left the zone had no uniform to put on for five minutes (#2937).
  @delivery_uniforms [67_652, 67_866]
  # The Snowblower Power Suits of Snowblower Stoppage (10034, 10035) too: the jumpstarts are a button of the suit's bar,
  # and the quest has a step of its own for it, "Re-equip the Snowblower Power Suit ... if it's removed" (the optional
  # 19133 and 21155). The suit belongs to the city's quest and stays there (`Scripts.SnowblowerSuitCity`, #3059).
  # And the Anti-Primal Custodial Suit and its Charger of Anti-Primal Antics (10014): the suit comes off by its button or by a
  # death, and the client shows both units through the collecting (`Scripts.AntiPrimalAntics`, #3872).
  @power_suits [70_902, 72_523, 70_436, 70_437]
  # And the polymorph potions of Crafty Critter (8910): the polymorph ends when the player enters combat, and the step
  # after says "Drink Viscous Polymorph Potion, then trigger Explosives". The client offers each while its own step or
  # the next is active and the player is not under it (Creature2 `prerequisiteIdAnimState` 27923, 27925).
  @polymorph_potions [50_364, 50_369]
  # And the Projectionbot Supplies of 6346 and 6440: every later step is done with the bot
  # (`BezgelorWorld.Quest.RemoteProbes`). And the Flank Tanks of 7664 and 8054, for who comes back without one
  # (`BezgelorWorld.Quest.FlankTanks`). And the panel of a colour game: its own step is the first of the quest, and a
  # session that ran out of time is begun again there (`BezgelorWorld.Scripts.DataMining`).

  # So does a vehicle to board with an ability for its rider (`Mounts.vehicle_bar/1`): boarding the Deadrock Patrol
  # Copter (37464) does "Hop onto a Deadrock Patrol Copter" (8132), and the 30 inmates of the next step are gassed
  # from its seat, on as many flights as it takes (#1384).
  defp ride_kept?(quest, info_q, creature_id, unit_key) do
    (creature_id in @delivery_uniforms or creature_id in @power_suits or
       BezgelorWorld.Quest.RemoteProbes.supply?(creature_id) or BezgelorWorld.Quest.FlankTanks.activator?(creature_id) or
       BezgelorWorld.Scripts.DataMining.panel?(creature_id) or creature_id in @polymorph_potions or
       vehicle_unit?(creature_id) or BezgelorWorld.Zone.Mounts.vehicle_bar(%{creature_id: creature_id}) != nil) and
      Enum.any?(info_q.objectives, &QuestLog.unit_used?(quest, &1.id, unit_key)) and
      info_q.objectives
      |> Enum.with_index()
      |> Enum.any?(fn {o, index} -> Enum.at(quest.objectives, index, 0) < Info.max_progress(o) end)
  end

  defp vehicle_unit?(creature_id) do
    with {:ok, creature} <- BezgelorData.Store.get_creature_full(creature_id) do
      Enum.any?(0..3, fn i ->
        case Map.get(creature, :"spell4IdActivate0#{i}") do
          id when is_integer(id) and id > 0 ->
            id
            |> BezgelorData.Store.get_spell4_effects()
            |> Enum.any?(&(Map.get(&1, :effectType) == @effect_summon_vehicle))

          _ ->
            false
        end
      end)
    else
      _ -> false
    end
  end

  # A kill objective that counts the unit and can be advanced now keeps the unit in the player's
  # view, however the unit was used before: the confrontation of 6591 spends Pyrius Octavian (51440)
  # by an activation, and the kill of him is the step after it (bez-wcfo).
  defp kill_wanted_now?(log, quest_id, index, objective, creature_id) do
    creature_id in Foes.targets(objective) and QuestLog.objective_active?(log, quest_id, index)
  end

  @doc """
  Does the client show the unit (a `creature_id` with checklist index `checklist_bit`) as
  done for this player by itself: a checklist objective of an active quest that the
  creature serves has the unit's bit set (`QuestLog.checklist_bit?/4`)? The client reads that
  bit (prerequisite type 94) for the unit's look and its interaction: the Signal Flare of
  "Lighting the Way" (26016) plays its lit sequence (modelSequenceIdAnimationPriority00
  1122 under prerequisiteIdPriority00 11689) and stops offering itself
  (prerequisiteIdAnimState 11686 needs the bit clear).
  """
  @spec checklist_shown?(map(), non_neg_integer(), term()) :: boolean()
  def checklist_shown?(info, creature_id, checklist_bit) do
    groups = MapSet.new(Relations.target_groups(creature_id))

    Enum.any?(log(info).quests, fn {_id, quest} ->
      quest.state in [QuestLog.state(:accepted), QuestLog.state(:achieved)] and
        case Info.get(quest.id) do
          {:ok, info_q} ->
            info_q.objectives
            |> Enum.with_index()
            |> Enum.any?(fn {o, index} ->
              Info.checklist?(o) and QuestLog.checklist_bit?(quest, o, index, checklist_bit) and
                (ObjectiveRules.matches?(o, {:activate, creature_id}, groups) or
                   ObjectiveRules.matches?(o, {:interact, creature_id}, groups))
            end)

          :error ->
            false
        end
    end)
  end

  @doc "ms until the player's earliest live record of the unit `unit_ref` runs out (nil: none)."
  @spec unit_expires_in(map(), term()) :: non_neg_integer() | nil
  def unit_expires_in(info, unit_ref) do
    log(info).quests
    |> Enum.map(fn {_id, quest} -> QuestLog.unit_expires_in(quest, unit_ref) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  @doc "Is `unit_key` recorded for objective `objective_id` of quest `quest_id`?"
  @spec unit_used?(map(), non_neg_integer(), non_neg_integer(), term()) :: boolean()
  def unit_used?(info, quest_id, objective_id, unit_key) do
    case Map.get(log(info).quests, quest_id) do
      nil -> false
      quest -> QuestLog.unit_used?(quest, objective_id, unit_key)
    end
  end

  defp player(%module{} = packet), do: {:player, module.opcode(), encode(packet)}
  defp all(%module{} = packet), do: {:all, module.opcode(), encode(packet)}

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
