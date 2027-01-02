defmodule BezgelorWorld.Quest.QuestLog do
  @moduledoc """
  A player's quests, ported from NexusForever `QuestManager`, `Quest` and
  `QuestObjective`. Pure: every operation returns the new log and a list of
  events for the owner (the zone instance, see `BezgelorWorld.Zone.PlayerQuests`)
  to carry out, in order:

    * `{:send, packet}` - a packet struct for the player
    * `{:save, quest}` / `{:delete, quest_id}` / `{:complete, quest}` - persistence
    * `{:xp, amount, reason}` - grant experience (ExpReason)
    * `{:currency, currency_type, amount}` - add currency (CurrencyType, 1 = Credits)
    * `{:item, item_id, count}` - reward an item
    * `{:push_item, item_id, count}` / `{:take_item, item_id, count}` - quest items
      given on accept and reclaimed on completion
    * `{:hand_in_item, item_id, count}` - the items a work order asked for, taken at its hand-in; all
      of them or the hand-in is undone
    * `{:reopened, packet}` - a ready work order whose items are gone is Accepted again
      (`recount_order/3`), or a quest that was set aside is back (`take_up/2`): the state packet, without
      what an accept sets off
    * `{:return_item, item_id, 1}` - the starter item an abandoned quest gives back
      (`Quest.StarterItems`; mailed when the bags are full)
    * `{:supply_item, item_id, count}` - a quest-gated item nothing else supplies,
      given on accept when the player doesn't have it (see `Store.quest_activation_items/1`)

  Failures that NexusForever raises as `QuestException` (a client that can only
  get there by cheating, so nothing is sent back) are `{:error, reason}`.

  ## Deviations from NexusForever

    * Dynamic (per mille) kill objectives complete on the `count`-th kill.
      NexusForever adds `(uint)(1/count * 1000)` per kill, which never reaches
      1000 when 1000 isn't a multiple of `count` (3 kills: 333, 666, 999).
      A kill of a creature with an XpMultiplier adds by that weight instead
      (`BezgelorWorld.Quest.KillCredit`: tougher creatures advance the objective
      more, as on retail).
    * A quest without objectives is Achieved as soon as it's accepted.
      NexusForever accepts it and achieves it on the player's next objective
      event of any kind.
    * Communicator calls follow the client (see `BezgelorWorld.Quest.Communicator`):
      Mentioned comes from ClientCommunicatorAction, not from server-side
      triggers on state changes (the client runs those itself). The one
      exception is the tester command `/c quest prep`, whose skipped steps
      ring no calls (`BezgelorWorld.Zone.PlayerQuests.mention_missed_calls/3`).
    * Quest timers (MaxTimeAllowedMS) aren't run here. A script can fail a quest with `fail/2`
      (`BezgelorWorld.Scripts.SunkenTemple`).
  """

  import Bitwise

  alias BezgelorProtocol.Packets.World.{
    ServerQuestList,
    ServerQuestObjectiveUpdate,
    ServerQuestStateChange
  }

  alias BezgelorWorld.Scripts.{BlackHoods, NotOnMyWatch, OnToSylvanGlade}

  alias BezgelorWorld.Quest.{
    Communicator,
    DesignedCalls,
    HolidayDailies,
    Info,
    KillCredit,
    LiveEventGivers,
    ObjectiveRules,
    Relations,
    StarterItems,
    TempleCircuit
  }

  alias BezgelorData.Store
  alias BezgelorWorld.Progress.Reputation
  alias BezgelorWorld.Quest.{PeriodicLimit, TaskHandIn, UncountedSteps, UnservedDailies}
  alias BezgelorWorld.Rewards.RotationEssence
  alias BezgelorWorld.Tradeskills.WorkOrders

  # QuestState
  @unknown 0
  @accepted 1
  @achieved 2
  @completed 3
  @botched 4
  @mentioned 5
  @abandoned 6
  @ignored 7

  # QuestStateFlags
  @tracked 0x02

  # Faction
  @dominion 166
  @exile 167

  # ExpReason / CurrencyType / QuestRewardType
  @exp_reason_quest 3
  @currency_credits 1
  @reward_item 1
  @reward_money 3
  # Tradeskill experience: objectId = a TradeskillTier (its tradeskill gets the XP), objectAmount = the XP
  # (the 681 tradeskill quests, "work orders", carry it)
  @reward_tradeskill_xp 4
  # Reputation rewards (type 2) are folded into Info.reward_reputations/1 with the Quest2 columns
  @reward_reputation 2
  # Account currency (the client's Quest2RewardType_AccountCurrency, NexusForever AccountCurrency):
  # objectId = an AccountCurrencyType (6 OmniBits, 15-18 the Primal Matrix essences), objectAmount = the amount
  @reward_account_currency 7
  # Teaches a tradeskill (the client's Quest2RewardType_GrantTradeskill): objectId = Tradeskill id
  @reward_grant_tradeskill 5
  # The day's rotating essence (Quest2RewardType_RotationEssence): objectId 0, objectAmount = how many
  # (the currency comes from `Rewards.RotationEssence`)
  @reward_rotation_essence 10

  @active_states [@accepted, @achieved]
  @inactive_states [@botched, @mentioned, @ignored]

  @type quest :: %{
          optional(:drawn) => non_neg_integer(),
          id: non_neg_integer(),
          state: non_neg_integer(),
          flags: non_neg_integer(),
          objectives: [non_neg_integer()],
          reset: DateTime.t() | nil
        }

  # `seed`: the number the player's client drew the day's rotating quests from, sent at login (`seed/2`).
  # `unread`: the quests that are saved and could not be read, with the reason; `:all` stands for the whole log
  # (`loaded?/2`).
  # `set_aside`: the open quests the player does not have for now, as they were (`set_aside/2`).
  @type t :: %__MODULE__{
          quests: %{non_neg_integer() => quest()},
          seed: non_neg_integer() | nil,
          unread: %{(non_neg_integer() | :all) => String.t()},
          set_aside: %{non_neg_integer() => quest()}
        }

  defstruct quests: %{}, seed: nil, unread: %{}, set_aside: %{}

  @type event :: tuple()
  @type result :: {:ok, t(), [event()]} | {:error, atom()}

  @doc "QuestState values, by name."
  def state(:accepted), do: @accepted
  def state(:achieved), do: @achieved
  def state(:completed), do: @completed
  def state(:botched), do: @botched
  def state(:mentioned), do: @mentioned
  def state(:abandoned), do: @abandoned
  def state(:ignored), do: @ignored

  @doc "QuestStateFlags Tracked."
  def tracked_flag, do: @tracked

  @doc """
  Build a log from persisted quests (see `BezgelorWorld.Quest.Store`). Quests
  whose Quest2 entry no longer exists are dropped, like NexusForever. One that
  could not be read is not in the log and marked so (`loaded?/2`).
  """
  @spec new([quest() | %{id: non_neg_integer() | :all, unread: String.t()}]) :: t()
  def new(quests \\ []) do
    {unread, quests} = Enum.split_with(quests, &is_map_key(&1, :unread))

    quests =
      for %{id: id} = quest <- quests, {:ok, info} <- [Info.get(id)], into: %{} do
        count = length(info.objectives)

        saved =
          quest
          |> Map.get(:objectives, [])
          |> Enum.take(count)
          |> then(&(&1 ++ List.duplicate(0, count - length(&1))))
          |> reopen_checklist_followers(quest.state, info.objectives)
          |> reopen_black_hoods(id, quest.state)
          |> reopen_rescue(id, quest.state)
          |> TempleCircuit.mend(id, quest.state)
          |> reopen_kurg(id, quest.state)

        objectives = fill_alternatives(saved, info.objectives)

        normalised = %{
          id: id,
          state: quest.state,
          flags: Map.get(quest, :flags, 0),
          objectives: objectives,
          reset: Map.get(quest, :reset)
        }

        # The units that advanced its objectives (`objective_update_by_unit/4`).
        normalised =
          case Map.get(quest, :used_units) do
            [_ | _] = used -> Map.put(normalised, :used_units, used)
            _ -> normalised
          end

        # The checklist bits of the units that advanced them (`wire_progress/3`).
        normalised =
          case Map.get(quest, :checklist) do
            %{} = checklist when map_size(checklist) > 0 ->
              Map.put(normalised, :checklist, checklist)

            _ ->
              normalised
          end

        normalised = mend_counted_with(normalised, info)

        # (Units done before the player left, or in a save from before the tally was kept.)
        {normalised, _moved} = fill_tallies(normalised, info)

        normalised =
          if quest.state in @active_states,
            do: mend_order(normalised, info, Map.get(quest, :drawn)),
            else: normalised

        {id, if(objectives == saved, do: normalised, else: finish_filled(normalised, info))}
      end

    %__MODULE__{
      quests: Map.new(quests, fn {id, quest} -> {id, mend_agent(quest, quests)} end),
      unread: Map.new(unread, &{&1.id, &1.unread})
    }
  end

  # A save from before a hidden step counted the units of a visible one (`ObjectiveRules.counted_with/1`): it takes that
  # step's count and bits. Without them the steps after it waited for good (Strange Skeech 7720).
  defp mend_counted_with(%{state: @accepted} = quest, info) do
    info.objectives
    |> Enum.with_index()
    |> Enum.reduce(quest, fn {o, index}, quest ->
      step = ObjectiveRules.counted_with(o.id)
      from = step && Enum.find_index(info.objectives, &(&1.id == step))

      if from && Enum.at(quest.objectives, from) > Enum.at(quest.objectives, index),
        do: copy_step(quest, from, index),
        else: quest
    end)
  end

  defp mend_counted_with(quest, _info), do: quest

  defp copy_step(quest, from, to) do
    count = Enum.at(quest.objectives, from)
    quest = %{quest | objectives: List.replace_at(quest.objectives, to, count)}

    case Map.get(quest, :checklist) do
      %{^from => bits} = checklist -> %{quest | checklist: Map.put(checklist, to, bits)}
      _ -> quest
    end
  end

  @doc """
  Is what the log says of the quest what is saved? False for a quest whose save could not be read: the player has it in
  some state nobody knows, so it is not offered, taken, or written (`:not_loaded`) until a later read succeeds.
  """
  @spec loaded?(t(), non_neg_integer()) :: boolean()
  def loaded?(%__MODULE__{unread: unread}, quest_id),
    do: not is_map_key(unread, quest_id) and not is_map_key(unread, :all)

  defp check_loaded(log, quest_id), do: if(loaded?(log, quest_id), do: :ok, else: {:error, :not_loaded})

  # A save from before the accept did the steps of the other openers (`other_openers/3`).
  defp mend_agent(%{state: @accepted} = quest, quests) do
    {:ok, info} = Info.get(quest.id)
    info |> other_openers(quests, quest) |> Enum.reduce(quest, &fill_step(&2, info, &1))
  end

  defp mend_agent(quest, _quests), do: quest

  # Of the steps that stand for each other (`ObjectiveRules.alternatives/1`) those that are not the player's: all but the step
  # of a quest they completed of those that lead to one. Of several the one whose step is open, so that a quest completed
  # after the accept changes nothing, else the first in the order of the steps. [] when they completed none (a quest given by
  # a command): any of the steps will do then.
  defp other_openers(info, quests, quest) do
    steps =
      for {o, index} <- Enum.with_index(info.objectives),
          opener = ObjectiveRules.alternative_opener(o.id),
          opener != nil,
          do: {index, opener}

    mine = for {index, opener} <- steps, match?(%{state: @completed}, quests[opener]), do: index

    case Enum.find(mine, List.first(mine), &(Enum.at(quest.objectives, &1) == 0)) do
      nil -> []
      mine -> for {index, _} <- steps, index != mine, do: index
    end
  end

  defp fill_step(quest, info, index) do
    max = info.objectives |> Enum.at(index) |> Info.max_progress()
    %{quest | objectives: List.replace_at(quest.objectives, index, max)}
  end

  # A work order saved before its row was drawn: it names one now, and one that was ready at the count its
  # objective had then (1) is Accepted again until it has the row's count.
  defp mend_order(quest, info, kept) do
    case put_drawn(quest, WorkOrders.drawn(info, kept)) do
      %{drawn: _, state: @achieved} = order ->
        if all_complete?(order, info), do: order, else: %{order | state: @accepted}

      quest ->
        quest
    end
  end

  # The QuestObjective row a work order names (`Tradeskills.WorkOrders`); other quests have none.
  defp put_drawn(quest, nil), do: quest
  defp put_drawn(quest, row), do: Map.put(quest, :drawn, row)

  @doc "Has an accepted quest of the log a tally (`Info.tally?/1`) that lacks bits of the checklist before it?"
  @spec tally_due?(t()) :: boolean()
  def tally_due?(log) do
    Enum.any?(active(log), fn quest ->
      case Info.get(quest.id) do
        {:ok, info} -> match?({_, [_ | _]}, fill_tallies(quest, info))
        :error -> false
      end
    end)
  end

  @doc "Give every tally (`Info.tally?/1`) of the accepted quests the bits of the checklist before it."
  @spec tally(t()) :: {:ok, t(), [event()]}
  def tally(log) do
    update_active(log, fn quest, info ->
      case fill_tallies(quest, info) do
        {quest, []} ->
          {quest, []}

        {quest, moved} ->
          {quest,
           Enum.map(moved, fn {o, i} -> objective_packet(quest, o, i) end) ++ [{:save, quest}]}
      end
    end)
  end

  # `{quest, [{objective, index}]}`: the quest with its tallies filled, and those that moved.
  defp fill_tallies(%{state: @accepted} = quest, info) do
    for {o, i} <- Enum.with_index(info.objectives),
        i > 0 and Info.tally?(o),
        reduce: {quest, []} do
      {quest, moved} ->
        checklist = Map.get(quest, :checklist, %{})
        had = Map.get(checklist, i, 0)
        bits = had ||| Map.get(checklist, i - 1, 0)

        if bits == had do
          {quest, moved}
        else
          count = min(popcount(bits), Info.max_progress(o))

          quest =
            %{quest | objectives: List.replace_at(quest.objectives, i, count)}
            |> Map.put(:checklist, Map.put(checklist, i, bits))

          {quest, moved ++ [{o, i}]}
        end
    end
  end

  defp fill_tallies(quest, _info), do: {quest, []}

  # Older saves could finish the visible objective on the first unit (Survey Says).
  # Reopen it only while its own hidden checklist still has units left.
  defp reopen_checklist_followers(progress, @accepted, objectives) do
    pairs = Enum.zip(objectives, progress)
    unfinished = for {o, value} <- pairs, not complete?(o, value), do: o

    for {o, value} <- pairs do
      if complete?(o, value) and Info.checklist_follower?(o, unfinished), do: 0, else: value
    end
  end

  defp reopen_checklist_followers(progress, _state, _objectives), do: progress

  # Older saves of Not On My Watch: a talk finished its first and its hidden step, standing at the station the one between.
  # The client offers the talk only while the first and the hidden step are open, and `BezgelorWorld.Scripts.NotOnMyWatch`
  # finishes the first with the last arrival, so an open quest goes on with both open and one arrival left at least.
  defp reopen_rescue(progress, id, @accepted) do
    case Enum.find(NotOnMyWatch.missions(), &(&1.quest == id)) do
      nil ->
        progress

      %{index: lead, count: count} ->
        for {value, index} <- Enum.with_index(progress),
            do: if(index == lead, do: min(value, count - 1), else: 0)
    end
  end

  defp reopen_rescue(progress, _id, _state), do: progress

  # On to Sylvan Glade (7006): the dealer's talk is done and the glade not reached, so the ride is owed (saves from before
  # the talk asked, or a ride cut short). The client offers the talk only while its step is open
  # (`BezgelorWorld.Scripts.OnToSylvanGlade`).
  defp reopen_kurg(progress, id, @accepted), do: OnToSylvanGlade.owed_ride(id, progress)
  defp reopen_kurg(progress, _id, _state), do: progress

  # Older saves of The Black Hoods: ordinary patrons counted as the agents (`BezgelorWorld.Scripts.BlackHoods`).
  defp reopen_black_hoods(progress, id, @accepted), do: BlackHoods.mend(id, progress)
  defp reopen_black_hoods(progress, _id, _state), do: progress

  @doc "A quest's state, or nil."
  @spec quest_state(t(), non_neg_integer()) :: non_neg_integer() | nil
  def quest_state(%__MODULE__{quests: quests}, quest_id) do
    case Map.get(quests, quest_id) do
      nil -> nil
      quest -> quest.state
    end
  end

  @doc "The state of a quest in the log or set aside (`set_aside/2`), or nil when the player has no trace of it."
  @spec known_state(t(), non_neg_integer()) :: non_neg_integer() | nil
  def known_state(log, quest_id) do
    case known_quest(log, quest_id) do
      nil -> nil
      quest -> quest.state
    end
  end

  @doc """
  Is objective `index` of the quest one the player can advance now: the quest is Accepted,
  the objective unfinished and not waiting on a sequential step before it?
  """
  @spec objective_active?(t(), non_neg_integer(), non_neg_integer()) :: boolean()
  def objective_active?(%__MODULE__{quests: quests}, quest_id, index) do
    with %{state: @accepted} = quest <- Map.get(quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index) do
      not complete?(objective, Enum.at(quest.objectives, index, 0)) and
        can_update?(quest, info, objective, index)
    else
      _ -> false
    end
  end

  @doc """
  Is objective `index` of the quest complete, as the client's QuestObjective prerequisite (type 68)
  reads it (FUN_1405510d0): a Completed quest has every objective complete; an Accepted or Achieved
  quest has the objective's progress at its goal; a quest the player does not have, or an index the
  quest does not have, is not complete.
  """
  @spec objective_complete?(t(), non_neg_integer(), non_neg_integer()) :: boolean()
  def objective_complete?(%__MODULE__{quests: quests}, quest_id, index) do
    with %{state: state} = quest when state in [@accepted, @achieved, @completed] <-
           Map.get(quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index) do
      state == @completed or complete?(objective, Enum.at(quest.objectives, index, 0))
    else
      _ -> false
    end
  end

  @doc """
  The progress of objective `index` of the quest as the client's QuestObjective0-5 prerequisites (types
  22, 23, 33-36) read it (FUN_14049f4d0): the objective's goal once the quest is Completed (FUN_140551840),
  else its current progress; 0 for a quest the player does not have or an index the quest does not have.
  """
  @spec objective_progress(t(), non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def objective_progress(%__MODULE__{quests: quests}, quest_id, index) do
    with %{state: state} = quest when state in [@accepted, @achieved, @completed] <-
           Map.get(quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index) do
      if state == @completed,
        do: Info.max_progress(objective),
        else: Enum.at(quest.objectives, index, 0)
    else
      _ -> 0
    end
  end

  @doc """
  The log as it stood, step by step, while the quest was being done: the quest Accepted with no
  progress, then with its objectives done one by one in their order, then Achieved; the other quests
  as in `log`. For a quest completed without those steps (the tester command `/c quest prep`):
  `BezgelorWorld.Quest.Communicator.in_progress_deliveries/3` asks which calls they would have rung.
  """
  @spec progress_views(t(), non_neg_integer()) :: [t()]
  def progress_views(log, quest_id) do
    case Info.get(quest_id) do
      {:ok, info} ->
        goals = Enum.map(info.objectives, &Info.max_progress/1)
        count = length(goals)

        view = fn state, progress ->
          put_quest(log, %{id: quest_id, state: state, flags: 0, objectives: progress, reset: nil})
        end

        for(
          done <- 0..count,
          do: view.(@accepted, Enum.take(goals, done) ++ List.duplicate(0, count - done))
        ) ++
          [view.(@achieved, goals)]

      :error ->
        []
    end
  end

  @doc "Active (Accepted or Achieved) quests."
  def active(%__MODULE__{quests: quests}),
    do: quests |> Map.values() |> Enum.filter(&(&1.state in @active_states))

  @complete_event 25

  @doc """
  Whether an active quest waits for public event `event_id`: it has a CompleteEvent (25) objective naming it, or
  a step the event's success does (`ObjectiveRules.event_success_objectives/0`), that is not complete yet.
  `BezgelorWorld.Zone.PublicEvents` starts such an event for the player who needs it even while the event rests after
  another run.
  """
  @spec waiting_for_event?(t() | nil, non_neg_integer()) :: boolean()
  def waiting_for_event?(%__MODULE__{} = log, event_id) do
    successes = ObjectiveRules.event_success_objectives()

    Enum.any?(active(log), fn quest ->
      case Info.get(quest.id) do
        {:ok, info} ->
          info.objectives
          |> Enum.with_index()
          |> Enum.any?(fn {o, i} ->
            ((o.type == @complete_event and o.data == event_id and
                not BezgelorData.QuestHoldouts.holdout?(o.id)) or
               Map.get(successes, o.id) == event_id) and
              not complete?(o, Enum.at(quest.objectives, i))
          end)

        :error ->
          false
      end
    end)
  end

  def waiting_for_event?(_log, _event_id), do: false

  # ---------------------------------------------------------------------------
  # Accept (QuestManager.QuestAdd)
  # ---------------------------------------------------------------------------

  @doc """
  Accept a quest (NexusForever `QuestAdd(questId, item)`).

  `ctx`:
    * `:visible_creatures` - creature ids the player can see (quest givers)
    * `:level`, `:race`, `:class`, `:faction` - the player
    * `:meets_prerequisite` - `fn prerequisite_id -> boolean end`
    * `:item` - the item the quest was started from (`%{quest2_id_activation: id}`), or nil
    * `:holds_item?` - `fn item_id -> boolean end`: whether the player holds the item in the bags. A
      quest with starter items (`Info.starter_items/1`) is accepted while one of them is held, with
      no giver near
    * `:shared` - accepted from another player's share (no quest giver needed)
    * `:now` - `DateTime`
  """
  @spec accept(t(), non_neg_integer(), map()) :: result()
  def accept(log, quest_id, ctx) do
    with {:ok, info} <- info(quest_id) do
      # (one that is set aside is in progress: a shared quest would start it from the beginning)
      quest = known_quest(log, quest_id)

      # Mentioned counts only for a quest a call offers (`call_quest?/1`).
      ctx =
        Map.merge(ctx, %{
          mentioned?: match?(%{state: @mentioned}, quest) and call_quest?(quest_id),
          called_before?: called_before?(quest, info),
          held: log
        })

      with :ok <- check_loaded(log, quest_id),
           :ok <- check_not_in_progress(quest),
           :ok <- check_live_event(info, ctx),
           :ok <- check_contract(info),
           :ok <- check_daily_served(info),
           :ok <- check_work_order(info),
           :ok <- check_steps_counted(info),
           :ok <- check_hand_in(quest, info),
           :ok <- check_repeatable(quest, info, now(ctx)),
           :ok <- check_offered_today(log, info, ctx),
           :ok <- check_periodic_limit(log, info, ctx),
           :ok <- check_starter(info, ctx),
           :ok <- check_prerequisites(log, info, ctx) do
        add(log, info, now(ctx))
      end
    end
  end

  defp check_not_in_progress(%{state: state}) when state in @active_states,
    do: {:error, :already_in_progress}

  defp check_not_in_progress(_), do: :ok

  # A live event's quest is accepted only while the event is on (`BezgelorWorld.Quest.LiveEventGivers`),
  # whoever offers it. This does not rest on the giver being gone: one can stand while the event is off.
  defp check_live_event(info, ctx) do
    case LiveEventGivers.event_of(info.id) do
      nil -> :ok
      event -> if live_event_on?(event, ctx), do: :ok, else: {:error, :event_closed}
    end
  end

  defp live_event_on?(event, ctx) do
    case Map.get(ctx, :live_event_on) do
      fun when is_function(fun, 1) -> fun.(event)
      _ -> BezgelorWorld.LiveEvents.active?(event)
    end
  end

  # No creature gives a contract, so the refusal used to be :no_quest_giver, which sends the player looking for one.
  # The Contract Board shows contracts by itself, whatever the server does, so the player is told.
  defp check_contract(info),
    do: if(Info.contract?(info), do: {:error, :contracts_not_available}, else: :ok)

  # A rotating daily or a story quest that could never be finished here (Quest.UnservedDailies).
  defp check_daily_served(info) do
    cond do
      UnservedDailies.unserved?(info.id) -> {:error, :daily_not_served}
      UnservedDailies.unserved_story?(info.id) -> {:error, :quest_not_served}
      true -> :ok
    end
  end

  # A work order that could never be finished: we cannot name its set of items, or nobody can learn to
  # craft them (Tradeskills.WorkOrders).
  defp check_work_order(info) do
    case WorkOrders.refusal(info) do
      nil -> :ok
      reason -> {:error, reason}
    end
  end

  # A quest with a required step that nothing counts would have no end (Quest.UncountedSteps).
  defp check_steps_counted(info),
    do: if(UncountedSteps.offered?(info), do: :ok, else: {:error, :step_not_counted})

  # A task that nobody would take back (Quest.TaskHandIn). One the player failed is in the log already, and may be
  # started again.
  defp check_hand_in(%{state: @botched}, _info), do: :ok

  defp check_hand_in(_quest, info),
    do: if(TaskHandIn.offered?(info), do: :ok, else: {:error, :no_hand_in})

  defp check_repeatable(%{state: @completed} = quest, info, now) do
    cond do
      not Info.take_again?(info) -> {:error, :already_completed}
      quest.reset != nil and DateTime.compare(now, quest.reset) == :lt -> {:error, :not_reset}
      true -> :ok
    end
  end

  defp check_repeatable(_, _, _), do: :ok

  # A holiday daily the day's rotation does not offer (BezgelorWorld.Quest.HolidayDailies): one of
  # another side, one of the set the day leaves out, or any of them while the event is off. A client
  # could ask for one whatever its giver shows.
  defp check_offered_today(log, info, ctx) do
    if HolidayDailies.available?(info.id, Map.get(ctx, :faction), now(ctx), log),
      do: :ok,
      else: {:error, :not_offered_today}
  end

  # Enough of its rotating group taken this period (Quest.PeriodicLimit): one Weekly Elder Gem bonus a week.
  defp check_periodic_limit(log, info, ctx) do
    if PeriodicLimit.reached?(info.id, log.quests, now(ctx)),
      do: {:error, :periodic_limit},
      else: :ok
  end

  defp check_starter(info, %{item: %{} = item}) do
    if Map.get(item, :quest2_id_activation) == info.id,
      do: :ok,
      else: {:error, :invalid_item}
  end

  # Shared by another player (BezgelorWorld.Group.QuestShare): no giver needed.
  defp check_starter(_info, %{shared: true}), do: :ok

  # A quest started by an item (Item2 `quest2IdActivation`, `Info.starter_items/1`) has no
  # Creature2 giver: the player who holds the item has it (`ctx.holds_item?`, the bags). The
  # client opens the quest dialog itself when the item is used (`ItemUseHandler` answers
  # `:quest_item`) and then sends ClientQuestAccept; the prerequisites still gate it below.
  defp check_starter(%{__struct__: Info} = info, ctx) do
    if starter_held?(info, ctx), do: :ok, else: check_giver(info, ctx)
  end

  defp check_starter(info, ctx), do: check_giver(info, ctx)

  defp starter_held?(info, ctx) do
    holds? = Map.get(ctx, :holds_item?, fn _ -> false end)
    Enum.any?(Info.starter_items(info), fn {item_id, _count} -> holds?.(item_id) end)
  end

  # A quest of a communicator call that the player dismissed (Ignored) or failed (Botched), or a daily or weekly
  # one whose period is over (`check_repeatable/3` has let it through). The client's quest log has a button to call the
  # contact back for a quest in state Ignored or Botched (QuestLog.lua `ktValidCallButtonStats`, QuestRestartBtn)
  # and then sends ClientQuestAccept. `offers?/2` cannot answer it: a call is for a quest not in the log.
  #
  # Not one that can be taken again at once (Quest2 flag 0x20, no period): "Chosen of the Eldan" (9201, 9202)
  # has no step and pays a choice of Legendary gauntlets, and its call rows (8181 to 8183) ask for "not
  # completed" (Prerequisite 44544, 44545), so no call offers it twice.
  defp called_before?(%{state: state}, info) when state in [@ignored, @botched, @completed] do
    (state != @completed or Info.repeat_period(info) != 0) and
      (Communicator.delivered?(info.id) or DesignedCalls.quest?(info.id))
  end

  defp called_before?(_quest, _info), do: false

  # The player must see a quest giver, or have been offered the quest by a
  # communicator call (NexusForever: "in range of a quest giver or eligible for
  # a communicator message that starts the quest"): the quest is Mentioned, or
  # `ctx.communicator_offers?` says a delivering call meets the player.
  # A task quest (type 11) is shown by the client's own zone UI (the map's
  # task list, from the quest's WorldZone and QuestDirection data), never by
  # a giver conversation: 533 of the 1,578 tasks have no Creature2 giver and
  # no communicator call delivers them ("The Dominion Legions" 8928, Mondo's
  # Beachhead; bez-996), so the client's direct ClientQuestAccept was refused
  # with :no_quest_giver. The prerequisites still gate it (a task shown greyed
  # out isn't acceptable; meets_prerequisites? runs after this).
  defp check_giver(%{__struct__: Info} = info, ctx) do
    visible = Map.get(ctx, :visible_creatures, MapSet.new())
    offers? = Map.get(ctx, :communicator_offers?, fn _ -> false end)

    cond do
      Enum.any?(Relations.givers(info.id), &(&1 in visible)) -> :ok
      Map.get(ctx, :mentioned?, false) -> :ok
      Map.get(ctx, :called_before?, false) -> :ok
      offers?.(info.id) -> :ok
      Info.field(info, :type) == 11 and Info.starter_items(info) == [] -> :ok
      Communicator.delivered?(info.id) -> no_call(info, ctx)
      true -> {:error, :no_quest_giver}
    end
  end

  # A call's quest with nobody in view: what keeps it away. The level, faction, earlier quests or the full
  # log (`:prerequisites`, whose words name it), else its giver, or the call itself for a quest with none and
  # for one already finished.
  defp no_call(info, ctx) do
    log = Map.get(ctx, :held) || new()

    with :ok <- check_prerequisites(log, info, ctx) do
      if Relations.givers(info.id) == [] or quest_state(log, info.id) == @completed,
        do: {:error, :no_call},
        else: {:error, :no_quest_giver}
    end
  end

  # The client runs the same checks, so failing here means a cheating client and
  # no error is sent (NexusForever MeetsPrerequisites).
  defp check_prerequisites(log, info, ctx) do
    cond do
      not exclusions_loaded?(log, info) -> {:error, :not_loaded}
      meets_prerequisites?(log, info, ctx) -> :ok
      true -> {:error, :prerequisites}
    end
  end

  # Whether an alternative shuts the quest out is known only when the alternative's save was read.
  defp exclusions_loaded?(log, info), do: Enum.all?(Info.exclusions(info), &loaded?(log, &1))

  @doc """
  Is the quest one this player could ever take: their faction, race, class and level (`ctx`
  `:faction`, `:race`, `:class`, `:level`), whatever else the quest asks for?
  """
  @spec suits?(Info.t(), map()) :: boolean()
  def suits?(info, ctx), do: identity_suits?(info, ctx) and level_met?(info, ctx)

  defp identity_suits?(info, ctx) do
    faction = Map.get(ctx, :faction)
    faction_enum = Info.field(info, :questPlayerFactionEnum)
    race = Info.field(info, :preq_race)
    class = Info.field(info, :preq_class)

    cond do
      faction_enum == 0 and faction != @exile -> false
      faction_enum == 1 and faction != @dominion -> false
      race != 0 and Map.get(ctx, :race) != race -> false
      class != 0 and Map.get(ctx, :class) != class -> false
      true -> true
    end
  end

  defp level_met?(info, ctx), do: Map.get(ctx, :level, 1) >= Info.field(info, :preq_level)

  @doc """
  Does the quest's Quest2 `preq_flags` have bit 1 (value 2): its level *or* its previous quests
  suffice? The client's quest check (FUN_140552550) fails the level only when the player is below
  `preq_level` and the previous quests (FUN_140552a70) are not met; without the bit the two are
  separate checks. "Ghost Intel" (6981): level 11, or "Caretaker Showdown" (6972) done.
  """
  @spec level_or_previous_quests?(Info.t()) :: boolean()
  def level_or_previous_quests?(info), do: (Info.field(info, :preq_flags) &&& 2) != 0

  @doc false
  def meets_prerequisites?(log, info, ctx) do
    cond do
      not identity_suits?(info, ctx) -> false
      not level_and_previous_met?(log, info, ctx) -> false
      not exclusions_loaded?(log, info) -> false
      shut_out_by(log, info, now(ctx)) != [] -> false
      not prerequisite_met?(info, ctx) -> false
      not Info.contract?(info) and counted_active(log) >= max_active_quests() -> false
      true -> true
    end
  end

  @doc """
  The quests in the log that shut `info` out at `now`: Quest2 questIdExclusionPreq0-2, alternatives that
  shut each other out ("From the Wreckage" 3479 and "Reporting for Duty" 3480: the two ways into the same
  chain). A quest is refused while one of its exclusions is in the log, in progress or completed; an
  abandoned one doesn't exclude. NexusForever and the earlier port ignored the columns (136 of the 427
  quests the Exile 1-15 path offers have one), so both alternatives could be taken and paid.

  A work order of an earlier quest day shuts nothing out (`past_order?/2`).
  """
  @spec shut_out_by(t(), Info.t(), DateTime.t()) :: [non_neg_integer()]
  def shut_out_by(log, info, now \\ BezgelorCore.WallClock.now()) do
    for other <- Info.exclusions(info),
        %{state: state} = quest <- [Map.get(log.quests, other)],
        state in [@accepted, @achieved, @completed],
        not past_order?(quest, now),
        do: other
  end

  # A daily work order handed in on an earlier quest day. The same order of two towns names the other town's
  # as its exclusion, and three name themselves (10308, 10368, 10378): held for ever, the first hand-in would
  # end the order for good (docs/design/designed-values.md, "Work orders").
  defp past_order?(%{state: @completed} = quest, now) do
    with false <- completed_today?(quest, now),
         {:ok, info} <- Info.get(quest.id) do
      WorkOrders.order?(info)
    else
      _ -> false
    end
  end

  defp past_order?(_quest, _now), do: false

  defp completed_today?(quest, now),
    do: quest.reset != nil and DateTime.compare(now, quest.reset) == :lt

  defp level_and_previous_met?(log, info, ctx) do
    if level_or_previous_quests?(info),
      do: level_met?(info, ctx) or prerequisite_quests_met?(log, info),
      else: level_met?(info, ctx) and prerequisite_quests_met?(log, info)
  end

  defp prerequisite_quests_met?(_log, %Info{prerequisite_quests: []}), do: true

  defp prerequisite_quests_met?(log, info) do
    completed? = &(quest_state(log, &1) == @completed)

    if (Info.field(info, :preq_flags) &&& 1) != 0,
      do: Enum.any?(info.prerequisite_quests, completed?),
      else: Enum.all?(info.prerequisite_quests, completed?)
  end

  defp prerequisite_met?(info, ctx) do
    case Info.field(info, :prerequisiteId) do
      0 -> true
      id -> Map.get(ctx, :meets_prerequisite, fn _ -> false end).(id)
    end
  end

  @doc """
  The active quests that count against the quest log's limit: every one but
  contracts ("Contracts no longer count against the player's maximum active
  quest limit", Carbine patch notes 05/19/2015).
  """
  @spec counted_active(t()) :: non_neg_integer()
  def counted_active(log) do
    Enum.count(active(log), fn quest ->
      case Info.get(quest.id) do
        {:ok, info} -> not Info.contract?(info)
        :error -> true
      end
    end)
  end

  @doc "The most quests a log can hold (GameFormula 655; the client hard codes 40 without it)."
  @spec max_active() :: pos_integer()
  def max_active, do: max_active_quests()

  # GameFormula 655 (the client also hard codes 40 if it doesn't exist).
  defp max_active_quests do
    case Store.get_game_formula(655) do
      {:ok, %{dataint0: n}} -> n
      _ -> 40
    end
  end

  @doc """
  A quest the server starts (a tutorial step, a script; NexusForever
  `QuestAdd(info)` from a script): no quest giver is needed, but the quest must
  not be in progress or done, and the player must meet its prerequisites
  (faction, race, class, level, previous quests).
  """
  @spec push(t(), non_neg_integer(), map()) :: result()
  def push(log, quest_id, ctx) do
    with {:ok, info} <- info(quest_id) do
      # (one that is set aside keeps its progress: `take_up/2` brings it back)
      quest = known_quest(log, quest_id)

      with :ok <- check_loaded(log, quest_id),
           :ok <- check_not_in_progress(quest),
           :ok <- check_live_event(info, ctx),
           :ok <- check_repeatable(quest, info, now(ctx)),
           :ok <- check_prerequisites(log, info, ctx) do
        add(log, info, now(ctx))
      end
    end
  end

  @doc """
  Add a quest without any checks (NexusForever `QuestAdd(info)`): push its
  items, track it and set it Accepted. A work order draws the item it names from the day of `now`.
  """
  @spec add(t(), Info.t(), DateTime.t()) :: {:ok, t(), [event()]}
  def add(log, %Info{} = info, now \\ BezgelorCore.WallClock.now()) do
    # TODO(inventory): NexusForever refuses with GenericError ItemInventoryFull
    # when there's no room for the pushed items; the inventory isn't visible here.
    pushed = for {item_id, count} <- Info.pushed_items(info), do: {:push_item, item_id, count}

    # A quest-gated item nothing else supplies is given on accept (a design, see
    # docs/design/designed-values.md, Quests): an item whose Item2
    # quest2IdActivationRequired is this quest, which casts a spell when used, and
    # which no quest pushes or rewards and no CollectItem objective asks for. The
    # zone gives it only when the player doesn't have it already.
    supplied =
      for item_id <- Store.quest_activation_items(info.id), do: {:supply_item, item_id, 1}

    previous = Map.get(log.quests, info.id)

    quest = %{
      id: info.id,
      state: @accepted,
      flags: if(previous, do: previous.flags, else: 0) ||| @tracked,
      objectives: List.duplicate(0, length(info.objectives)),
      reset: nil
    }

    quest = put_drawn(quest, WorkOrders.draw(info, daily_seed(now)))

    # A starter item the quest's own units ask the player not to hold is used up by the accept
    # (`Quest.StarterItems`); the take is a no-op for a quest taken without the item.
    used = for item_id <- StarterItems.items(info.id), do: {:take_item, item_id, 1}

    events = pushed ++ supplied ++ used ++ [state_change(quest)]

    # The steps of the other quests that lead to this one are done with the accept.
    {quest, events} =
      Enum.reduce(other_openers(info, log.quests, quest), {quest, events}, fn index, {quest, events} ->
        quest = fill_step(quest, info, index)
        {quest, events ++ [objective_packet(quest, Enum.at(info.objectives, index), index)]}
      end)

    # Deviation: a quest without objectives is Achieved straight away (and so
    # is one whose objectives are all optional or undriven, once they're filled).
    {quest, events} =
      if Enum.all?(info.objectives, &(Info.optional?(&1) or Info.undriven?(&1))) do
        {quest, events} = complete_optional_objectives(quest, info, events)
        quest = %{quest | state: @achieved}
        {quest, events ++ [state_change(quest)]}
      else
        {quest, events}
      end

    {:ok, put_quest(log, quest), events ++ [{:save, quest}]}
  end

  # ---------------------------------------------------------------------------
  # Objectives (QuestManager.ObjectiveUpdate / Quest.ObjectiveUpdate)
  # ---------------------------------------------------------------------------

  @doc """
  Progress every active quest objective of QuestObjectiveType `type` whose data
  is `data` by `progress`.
  """
  @spec objective_update(t(), non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, t(), [event()]}
  def objective_update(log, type, data, progress) do
    objective_update_matching(
      log,
      fn _quest_id, o -> o.type == type and o.data == data end,
      progress
    )
  end

  @typedoc """
  What an update adds: a number of units, or `{:kill, creature_id}`, a kill, which is one unit
  except on a dynamic kill objective, where the creature's difficulty sets its per mille
  (`BezgelorWorld.Quest.KillCredit`), or `{:pieces, n}`, a used or broken unit that counts `n` for a step that counts what a
  unit holds (`ObjectiveRules.counts_pieces?/1`; `n`: `ObjectiveRules.pieces/1`,
  `BezgelorWorld.Quest.KillDrops.collected_pieces/2`) and one for any other objective.
  """
  @type progress :: integer() | {:kill, non_neg_integer()} | {:pieces, pos_integer()}

  @doc """
  Progress every active quest objective for which `match?.(quest_id, objective)`
  is true by `progress`, at most once per objective (NexusForever
  `ObjectiveUpdate(type, data)` generalised to the rules in
  `BezgelorWorld.Quest.ObjectiveRules`, and `ObjectiveUpdate(id, progress)`).
  """
  @spec objective_update_matching(t(), (non_neg_integer(), map() -> boolean()), progress()) ::
          {:ok, t(), [event()]}
  def objective_update_matching(log, match?, progress) do
    update_active(log, fn quest, info ->
      quest_objective_update(
        quest,
        info,
        &match?.(quest.id, &1),
        &apply_progress(&1, &2, progress)
      )
    end)
  end

  @doc """
  `objective_update_matching/3` for a kill of the unit `unit_key`: an objective that this unit
  already advanced for the player (an activation of it, `quest.used_units`) is skipped, so a unit
  that is both used and killed (the Murgh a Rocket Barrage hits: its Activate effect, then its
  death, both count for the ActivateEntity objective "Use the rockets to kill Murgh") counts once.
  The unit is not recorded: it dies once a life.

  `checklist_bit` is the unit's QuestChecklistIdx, recorded as by `objective_update_by_unit/5`: a checklist objective
  (`Info.checklist?/1`) counts the unit of one index once, also when that unit stands again. Of the checklist objectives a
  kill does only those of type 10 with `data` 0 ("Destroy the Power Cores", 6972: two cores, which come back within seconds).
  """
  @spec objective_update_unless_used(
          t(),
          (non_neg_integer(), map() -> boolean()),
          progress(),
          term(),
          non_neg_integer() | nil
        ) :: {:ok, t(), [event()]}
  def objective_update_unless_used(log, match?, progress, unit_key, checklist_bit \\ nil)

  def objective_update_unless_used(log, match?, progress, nil, nil),
    do: objective_update_matching(log, match?, progress)

  def objective_update_unless_used(log, match?, progress, unit_key, checklist_bit) do
    update_active(log, fn quest, info ->
      done? = fn o ->
        index = Enum.find_index(info.objectives, &(&1.id == o.id))
        checklist_bit?(quest, o, index, checklist_bit)
      end

      quest_objective_update(
        quest,
        info,
        fn o ->
          match?.(quest.id, o) and not (unit_key != nil and unit_used?(quest, o.id, unit_key)) and
            not done?.(o)
        end,
        &apply_progress(&1, &2, progress),
        nil,
        checklist_bit
      )
    end)
  end

  @doc """
  `objective_update_matching/3` for an activation of the unit `unit_key`: an
  objective that this unit already advanced for the player (`quest.used_units`)
  is skipped, unless the step counts its unit again (`Info.counts_again?/1`,
  the designed list), and every objective that moves records the unit, so pressing one
  unit N times credits an N-count objective once while a later objective of the
  same quest (Veggie Cannon, quest 2716: four steps on one unit) can still use
  it. The record is part of the quest map, so it is saved with the progress and
  goes with the quest when it is completed or abandoned.

  `checklist_bit` is the unit's QuestChecklistIdx: a checklist objective
  (`Info.checklist?/1`) that moves records it (`quest.checklist`), so the client sees
  that unit done (`wire_progress/3`). Two units that share an index (spawn data
  without indices, a script's spawn) still count apart: the count is the server's,
  and the mask carries it with one more bit.
  """
  @spec objective_update_by_unit(
          t(),
          (non_neg_integer(), map() -> boolean()),
          progress(),
          term(),
          non_neg_integer() | nil
        ) :: {:ok, t(), [event()]}
  def objective_update_by_unit(log, match?, progress, unit_key, checklist_bit \\ nil) do
    update_active(log, fn quest, info ->
      quest_objective_update(
        quest,
        info,
        fn o ->
          match?.(quest.id, o) and
            (Info.counts_again?(o) or not unit_used?(quest, o.id, unit_key))
        end,
        &apply_progress(&1, &2, progress),
        unit_key,
        checklist_bit
      )
    end)
  end

  @doc """
  Record the use of the unit `unit_key` for every active objective for which `match?.(quest_id, objective)` is true,
  without progress: the use left the step's item as loot, and the pickup is the progress
  (`BezgelorWorld.Quest.KillDrops.use_leaves?/2`).
  """
  @spec record_use(t(), (non_neg_integer(), map() -> boolean()), term()) :: {:ok, t(), [event()]}
  def record_use(log, match?, unit_key) do
    update_active(log, fn quest, info ->
      used =
        for {o, index} <- Enum.with_index(info.objectives),
            objective_active?(log, quest.id, index),
            match?.(quest.id, o),
            do: o.id

      case used do
        [] ->
          {quest, []}

        ids ->
          quest = Enum.reduce(ids, quest, &use_unit(&2, &1, unit_key))
          {quest, [{:save, quest}]}
      end
    end)
  end

  @doc """
  The progress of objective `index` (`objective`, its info) as the client reads it: the
  count for most objectives, a bitmask for a checklist (`Info.checklist?/1`). The mask
  holds the bits of the units that advanced it (their QuestChecklistIdx, `quest.checklist`)
  and, for progress that came without such a unit (a script, an objective completed with
  the quest, a unit without an index), as many more bits from bit 31 down as the count
  needs, so the client counts the same number and the units' own low bits stay clear.

  A step that is done (a required one: an optional or undriven one can be completed with the quest, its units never
  used) takes them from bit 0 up instead: none of its units is left to do, and most checklists number them from 0. The
  red standards of "Striking Morale" (4805), whose gates read the bit and the quest's state, stood beside the blue
  ones, whose gates read the bit or the step, for a character whose step was done without the bits (`/c quest step`, a
  save from before 2026-10-17).
  """
  @spec wire_progress(map(), Info.objective(), non_neg_integer()) :: non_neg_integer()
  def wire_progress(quest, objective, index) do
    progress = Enum.at(quest.objectives, index) || 0

    if Info.checklist?(objective) do
      recorded = quest |> Map.get(:checklist, %{}) |> Map.get(index, 0)

      if popcount(recorded) < progress and progress >= Info.max_progress(objective) and
           not Info.optional?(objective) and not Info.undriven?(objective),
         do: done_mask(recorded, progress),
         else: checklist_mask(recorded, progress)
    else
      progress
    end
  end

  @doc "A checklist mask holding `recorded` and `count` set bits in all (the rest from bit 31 down)."
  @spec checklist_mask(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def checklist_mask(recorded, count), do: fill_mask(recorded, 31, count - popcount(recorded))

  # The same with the rest from bit 0 up.
  defp done_mask(recorded, count) do
    Enum.reduce_while(0..31, recorded, fn bit, mask ->
      if popcount(mask) >= count, do: {:halt, mask}, else: {:cont, mask ||| 1 <<< bit}
    end)
  end

  defp fill_mask(mask, _bit, missing) when missing <= 0, do: mask
  defp fill_mask(mask, bit, _missing) when bit < 0, do: mask

  defp fill_mask(mask, bit, missing) do
    if (mask &&& 1 <<< bit) != 0,
      do: fill_mask(mask, bit - 1, missing),
      else: fill_mask(mask ||| 1 <<< bit, bit - 1, missing - 1)
  end

  defp popcount(0), do: 0
  defp popcount(n), do: (n &&& 1) + popcount(n >>> 1)

  @doc """
  Is the checklist bit `bit` of objective `index` of `quest` set, as the client sees it
  (`wire_progress/3`)? False for an objective that is no checklist and for a unit without
  an index (nil, or 32 and up: the spawn data's 255 is "none", -1 to the client).
  """
  @spec checklist_bit?(map(), Info.objective(), non_neg_integer(), term()) :: boolean()
  def checklist_bit?(quest, objective, index, bit) do
    valid_bit?(bit) and Info.checklist?(objective) and
      (wire_progress(quest, objective, index) &&& 1 <<< bit) != 0
  end

  defp valid_bit?(bit), do: is_integer(bit) and bit >= 0 and bit < 32

  defp record_checklist_bit(quest, objective, index, bit) do
    if valid_bit?(bit) and Info.checklist?(objective) do
      checklist = Map.get(quest, :checklist, %{})
      Map.put(quest, :checklist, Map.update(checklist, index, 1 <<< bit, &(&1 ||| 1 <<< bit)))
    else
      quest
    end
  end

  @doc "Is `ref` recorded as used for objective `objective_id` of `quest`, not longer ago than its period?"
  @spec unit_used?(map(), non_neg_integer(), term()) :: boolean()
  def unit_used?(quest, objective_id, ref) do
    key = ref_key(ref)
    now = System.system_time(:millisecond)

    Enum.any?(Map.get(quest, :used_units, []), fn {o, k, at} ->
      o == objective_id and k == key and live?(at, ref_period(ref), now)
    end)
  end

  @doc "Does any record of `quest` hold `ref` (any objective), still within its period?"
  @spec unit_recorded?(map(), term()) :: boolean()
  def unit_recorded?(quest, ref) do
    key = ref_key(ref)
    now = System.system_time(:millisecond)

    Enum.any?(Map.get(quest, :used_units, []), fn {_o, k, at} ->
      k == key and live?(at, ref_period(ref), now)
    end)
  end

  @doc "ms until the earliest live record of `ref` in `quest` runs out, or nil."
  @spec unit_expires_in(map(), term()) :: non_neg_integer() | nil
  def unit_expires_in(quest, ref) do
    key = ref_key(ref)
    now = System.system_time(:millisecond)
    period = ref_period(ref)

    times =
      for {_o, k, at} <- Map.get(quest, :used_units, []),
          k == key and period != :infinity and live?(at, period, now),
          do: at + period - now

    Enum.min(times, fn -> nil end)
  end

  # A unit reference is its key, or `{key, period_ms}`: a record holds for the unit's
  # respawn period from the moment it was made (wall-clock ms, saved with the quest), then
  # the unit counts again, as in retail where a used-up unit goes and comes back.
  defp ref_key({key, period}) when is_integer(period), do: key
  defp ref_key(key), do: key
  defp ref_period({_key, period}) when is_integer(period), do: period
  defp ref_period(_key), do: :infinity
  defp live?(_at, :infinity, _now), do: true
  defp live?(at, period, now), do: now - at < period

  @doc """
  Set the progress of every matching active objective to `value` (capped at its
  count; it can go down while the quest is Accepted). For objectives that track
  something the player has, such as CollectItem's items in the inventory.
  """
  @spec objective_set(t(), (non_neg_integer(), map() -> boolean()), non_neg_integer()) ::
          {:ok, t(), [event()]}
  def objective_set(log, match?, value) do
    update_active(log, fn quest, info ->
      quest_objective_update(quest, info, &match?.(quest.id, &1), fn o, _current ->
        min(value, Info.max_progress(o))
      end)
    end)
  end

  @doc """
  Take objective `index` of quest `quest_id` back to 0 while the quest is Accepted, and forget the units used for it,
  so they can be used again: a script's step that a failed public event undoes (Exo-Lab 14's Avatar Control Panel,
  whose use starts "Security Avatar Shutdown"). Nothing changes for an achieved or absent quest, or a step at 0.
  """
  @spec objective_reset(t(), non_neg_integer(), non_neg_integer()) :: {:ok, t(), [event()]}
  def objective_reset(%__MODULE__{quests: quests} = log, quest_id, index) do
    with %{state: @accepted} = quest <- Map.get(quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         %{} = objective <- Enum.at(info.objectives, index),
         current when is_integer(current) and current > 0 <- Enum.at(quest.objectives, index) do
      used = Enum.reject(Map.get(quest, :used_units) || [], fn {o, _k, _at} -> o == objective.id end)

      quest =
        %{quest | objectives: List.replace_at(quest.objectives, index, 0)}
        |> Map.put(:used_units, used)

      {:ok, put_quest(log, quest), [objective_packet(quest, objective, index), {:save, quest}]}
    else
      _ -> {:ok, log, []}
    end
  end

  @doc """
  An Accepted quest fails: a step's time is up (QuestObjective maxTimeAllowedMS; only a script says so, see the
  moduledoc). It is Botched with nothing done of it and no unit used, so the next accept (ClientQuestRetry, or its giver,
  who offers an inactive quest again) begins it anew, also after a relog. A quest in any other state does not change.
  """
  @spec fail(t(), non_neg_integer()) :: {:ok, t(), [event()]}
  def fail(%__MODULE__{quests: quests} = log, quest_id) do
    case Map.get(quests, quest_id) do
      %{state: @accepted} = quest ->
        quest =
          quest
          |> Map.merge(%{state: @botched, objectives: Enum.map(quest.objectives, fn _ -> 0 end)})
          |> Map.drop([:checklist, :used_units])

        {:ok, put_quest(log, quest), [state_change(quest), {:save, quest}]}

      _ ->
        {:ok, log, []}
    end
  end

  @doc """
  A ready work order whose items are not all in the bags any more (sold, lost, or taken by the hand-in of
  another order that asks for the same) is Accepted again with the count they hold, so that it can be
  filled again. `held` counts an item in the bags. An order that has its items is unchanged.
  """
  @spec recount_order(t(), non_neg_integer(), (non_neg_integer() -> non_neg_integer())) ::
          {:ok, t(), [event()]}
  def recount_order(log, quest_id, held) do
    with %{state: @achieved} = quest <- Map.get(log.quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         [_ | _] = items <- WorkOrders.hand_in(info, quest),
         false <- held_all?(items, held) do
      counted =
        for {o, i} <- Enum.with_index(info.objectives), item = WorkOrders.item(o, quest) do
          {o, i, min(held.(item), Info.max_progress(o))}
        end

      objectives =
        Enum.reduce(counted, quest.objectives, fn {_o, i, n}, all ->
          List.replace_at(all, i, n)
        end)

      quest = %{quest | state: @accepted, objectives: objectives}
      {:send, packet} = state_change(quest)
      updates = for {o, i, _n} <- counted, do: objective_packet(quest, o, i)
      {:ok, put_quest(log, quest), [{:reopened, packet}] ++ updates ++ [{:save, quest}]}
    else
      _ -> {:ok, log, []}
    end
  end

  defp held_all?(items, held), do: Enum.all?(items, fn {item, n} -> held.(item) >= n end)

  defp update_active(log, fun) do
    log
    |> active()
    |> Enum.sort_by(& &1.id)
    |> Enum.reduce({log, []}, fn quest, {log, events} ->
      case Info.get(quest.id) do
        {:ok, info} ->
          {quest, new_events} = fun.(quest, info)
          {put_quest(log, quest), events ++ new_events}

        :error ->
          {log, events}
      end
    end)
    |> then(fn {log, events} -> {:ok, log, events} end)
  end

  defp quest_objective_update(
         quest,
         info,
         match?,
         progress_fun,
         unit_key \\ nil,
         checklist_bit \\ nil
       )

  defp quest_objective_update(
         %{state: @accepted} = quest,
         info,
         match?,
         progress_fun,
         unit_key,
         checklist_bit
       ) do
    objectives = Enum.with_index(info.objectives)

    # Reverse index order, so that sequential steps aren't completed by the same action.
    matching =
      objectives
      |> Enum.filter(fn {o, _i} ->
        match?.(o) and not Info.checklist_follower?(o, info.objectives)
      end)
      |> Enum.sort_by(fn {_o, i} -> i end, :desc)

    {quest, events} =
      Enum.reduce(matching, {quest, []}, fn {objective, index}, {quest, events} ->
        current = Enum.at(quest.objectives, index)
        new = progress_fun.(objective, current)

        cond do
          new == current ->
            {quest, events}

          # Progress only moves forward on finished or locked objectives.
          new > current and
              (complete?(objective, current) or not can_update?(quest, info, objective, index)) ->
            {quest, events}

          true ->
            quest = %{quest | objectives: List.replace_at(quest.objectives, index, new)}
            quest = if unit_key == nil, do: quest, else: use_unit(quest, objective.id, unit_key)
            quest = record_checklist_bit(quest, objective, index, checklist_bit)
            {quest, events ++ [objective_packet(quest, objective, index)]}
        end
      end)

    {quest, events} = complete_alternatives(quest, info, events)
    {quest, events} = complete_optional_objectives(quest, info, events)
    {quest, events} = complete_paired_events(quest, info, events)

    # A step that followed the one before may leave only optional or undriven ones ("The New Plague" 5618).
    {quest, events} = complete_optional_objectives(quest, info, events)

    {quest, events} =
      if all_complete?(quest, info) do
        quest = %{quest | state: @achieved}
        {quest, events ++ [state_change(quest)]}
      else
        {quest, events}
      end

    if events == [], do: {quest, []}, else: {quest, events ++ [{:save, quest}]}
  end

  # Achieved quests don't progress.
  defp quest_objective_update(quest, _info, _match?, _progress_fun, _unit_key, _checklist_bit),
    do: {quest, []}

  defp use_unit(quest, objective_id, ref) do
    key = ref_key(ref)
    entry = {objective_id, key, System.system_time(:millisecond)}

    Map.update(quest, :used_units, [entry], fn used ->
      Enum.reject(used, fn {o, k, _at} -> o == objective_id and k == key end) ++ [entry]
    end)
  end

  @doc """
  Whether objective `index` can progress: a sequential objective waits for the
  required objectives before it. NexusForever waits for every earlier one, but an
  optional objective is one the player may skip ("Join Rogum as he gives you a
  tour" ahead of "Use the Woodhaven Taxi Stand", Touring Woodhaven 9087), so an
  unfinished optional objective doesn't hold the next steps back (designed;
  docs/design/designed-values.md, Quests). A reading of a Progress Panel also waits
  for the reagent of the reading before it (`ObjectiveRules.waits_for_step/3`).
  """
  def can_update?(quest, info, objective, index) do
    current = Enum.at(quest.objectives, index) || 0

    is_nil(ObjectiveRules.waits_for_step(Map.get(objective, :id), current, quest.objectives)) and
      earlier_steps_done?(quest, info, objective, index)
  end

  defp earlier_steps_done?(quest, info, objective, index) do
    if Info.sequential?(objective) do
      info.objectives
      |> Enum.take(index)
      |> Enum.with_index()
      |> Enum.all?(fn {o, i} ->
        Info.optional?(o) or complete?(o, Enum.at(quest.objectives, i))
      end)
    else
      true
    end
  end

  # One of several steps that stand for each other is done: the others are done with it. So is a hidden step of the same act.
  defp complete_alternatives(quest, info, events) do
    filled = fill_alternatives(quest.objectives, info.objectives)
    done = %{quest | objectives: filled}

    updates =
      for {o, i} <- Enum.with_index(info.objectives),
          Enum.at(filled, i) != Enum.at(quest.objectives, i),
          do: objective_packet(done, o, i)

    {done, events ++ updates}
  end

  # The progress with every step done that one of its alternatives has done
  # (`ObjectiveRules.alternatives/1`). Asked on loading a log too: one saved with one agent of
  # The Emissary (5263) spoken with goes on to Avra, and its tracker shows no open agent. One step that is open alone is
  # not filled here: the accept leaves the player's own so (`other_openers/3`). A hidden step done by the act that does
  # another one is done with that one (`ObjectiveRules.done_with/1`).
  defp fill_alternatives(progress, objectives) do
    done = for {o, value} <- Enum.zip(objectives, progress), complete?(o, value), do: o.id

    for {o, value} <- Enum.zip(objectives, progress) do
      others = ObjectiveRules.alternatives(o.id)
      stood_for? = Enum.any?(others, &(&1 in done)) and not Enum.all?(others, &(&1 in done))

      if not complete?(o, value) and (stood_for? or ObjectiveRules.done_with(o.id) in done),
        do: Info.max_progress(o),
        else: value
    end
  end

  # A step filled on loading (`fill_alternatives/2`) can be the last one the save waited for: no event would come to make the
  # quest Achieved, so it is here ("If It Ain't Broke, Break It" 4908, saved with every anomaly dispersed; GitHub #2409).
  defp finish_filled(%{state: @accepted} = quest, info) do
    {quest, _events} = complete_optional_objectives(quest, info, [])
    if all_complete?(quest, info), do: %{quest | state: @achieved}, else: quest
  end

  defp finish_filled(quest, _info), do: quest

  # When every required objective is done, the optional ones are completed too,
  # and so are hidden objectives nothing can drive (see `Info.undriven?/1`) and the visible
  # face of a hidden checklist (`Info.checklist_follower?/2`). Not one that records what may not have happened
  # (`ObjectiveRules.by_chance?/1`), which the quest is done without.
  defp complete_optional_objectives(quest, info, events) do
    follows? = fn o ->
      Info.optional?(o) or Info.undriven?(o) or Info.checklist_follower?(o, info.objectives)
    end

    required_done? =
      info.objectives
      |> Enum.with_index()
      |> Enum.reject(fn {o, _} -> follows?.(o) end)
      |> Enum.all?(fn {o, i} -> complete?(o, Enum.at(quest.objectives, i)) end)

    if required_done? do
      info.objectives
      |> Enum.with_index()
      |> Enum.reduce({quest, events}, fn {o, i}, {quest, events} ->
        if follows?.(o) and not ObjectiveRules.by_chance?(o) and
             not complete?(o, Enum.at(quest.objectives, i)) do
          max = Info.max_progress(o)
          quest = %{quest | objectives: List.replace_at(quest.objectives, i, max)}
          {quest, events ++ [objective_packet(quest, o, i)]}
        else
          {quest, events}
        end
      end)
    else
      {quest, events}
    end
  end

  # A CompleteEvent objective with no event to run and no map marker
  # ("Defeat the Osun Echoes", The Iceblood Barrow 10435) follows
  # the objective before it: the step that starts the fight ("Open the
  # tomb") completes it too (a designed stand-in, see
  # `BezgelorWorld.Quest.ObjectiveRules.paired_event?/1`). So does the designed
  # stand-in of audit class `follow_up` ("The cure worked!" after "Use I.V. units
  # to cure prisoners", The New Plague 5618; `ObjectiveRules.follow_up_stand_in?/1`,
  # our design, not retail evidence; bez-83i0), once its sequential wait is over,
  # and the hidden step of Capture the Mercenary 5607 after the fight
  # (`ObjectiveRules.hidden_follow_up?/1`, also our design), and the hidden tallies
  # of Sylvan Test of Heart 7025 (`ObjectiveRules.delivery_tally?/1`, ours too) and the Augmentor
  # tally of Into the Wild 5633 (`ObjectiveRules.scouting_tally?/1`), the message of the hacked relay
  # of Cracking the Code 6269 (`ObjectiveRules.communique_step?/1`), and the reunion that follows the
  # lure of An All-Consuming Passion 8806 and 8818 (`ObjectiveRules.lure_reunion?/1`), and the capacitors
  # the shards of Tresayne's Late Arrival 7759 charge (`ObjectiveRules.shard_charge?/1`).
  defp complete_paired_events(quest, info, events) do
    info.objectives
    |> Enum.with_index()
    |> Enum.reduce({quest, events}, fn {o, i}, {quest, events} ->
      previous_done? =
        i > 0 and complete?(Enum.at(info.objectives, i - 1), Enum.at(quest.objectives, i - 1))

      follows? =
        ObjectiveRules.follows_previous?(o) and
          (not (ObjectiveRules.follow_up_stand_in?(o) or ObjectiveRules.hidden_follow_up?(o)) or
             can_update?(quest, info, o, i))

      if previous_done? and follows? and not complete?(o, Enum.at(quest.objectives, i)) do
        max = Info.max_progress(o)
        quest = %{quest | objectives: List.replace_at(quest.objectives, i, max)}
        {quest, events ++ [objective_packet(quest, o, i)]}
      else
        {quest, events}
      end
    end)
  end

  defp all_complete?(quest, info) do
    info.objectives
    |> Enum.with_index()
    |> Enum.all?(fn {o, i} ->
      ObjectiveRules.by_chance?(o) or complete?(o, Enum.at(quest.objectives, i))
    end)
  end

  defp complete?(objective, progress), do: progress >= Info.max_progress(objective)

  # A kill of `creature_id`: a dynamic objective adds the kill's weight in per mille
  # (`KillCredit.permille/2`, tougher creatures more); otherwise it is one unit.
  defp apply_progress(objective, current, {:kill, creature_id}) do
    case Info.dynamic?(objective) and KillCredit.permille(objective, creature_id) do
      permille when is_integer(permille) -> min(current + permille, 1000)
      _ -> apply_progress(objective, current, 1)
    end
  end

  defp apply_progress(objective, current, {:pieces, n}),
    do: apply_progress(objective, current, if(ObjectiveRules.counts_pieces?(objective), do: n, else: 1))

  # Dynamic objectives are per mille of `count` (see the moduledoc deviation).
  defp apply_progress(objective, current, update) do
    if Info.dynamic?(objective) do
      count = objective.count
      done = div(current * count + 500, 1000) + update
      if done >= count, do: 1000, else: div(done * 1000, count)
    else
      min(current + update, objective.count)
    end
  end

  # ---------------------------------------------------------------------------
  # Abandon (QuestManager.QuestAbandon)
  # ---------------------------------------------------------------------------

  @doc "Abandon an active or failed quest."
  @spec abandon(t(), non_neg_integer()) :: result()
  def abandon(log, quest_id) do
    with {:ok, info} <- info(quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: state} = quest when state in @active_states or state in @inactive_states ->
          if can_abandon?(quest, info) do
            # The quest's items go with it, as they do on completion: pushed on accept, gathered
            # for it, its starter item, a supplied activation item. A quest that was only mentioned
            # or ignored holds none.
            reclaim = reclaim_events(info, quest)

            quest =
              %{quest | objectives: Enum.map(quest.objectives, fn _ -> 0 end)}
              |> Map.drop([:used_units, :checklist])

            # A quest a communicator call delivers goes back to Mentioned, so
            # it can be accepted again from the call (NexusForever QuestAbandon); not one of a live
            # event that is over, whose call is over too.
            if Communicator.delivered?(quest_id) and LiveEventGivers.offerable?(quest_id) do
              quest = %{quest | state: @mentioned, flags: 0}
              {:ok, put_quest(log, quest), reclaim ++ [state_change(quest), {:save, quest}]}
            else
              {:ok, %{log | quests: Map.delete(log.quests, quest_id)},
               reclaim ++ [state_change(%{quest | state: @abandoned}), {:delete, quest_id}]}
            end
          else
            {:error, :cannot_abandon}
          end

        _ ->
          {:error, :not_found}
      end
    end
  end

  defp can_abandon?(quest, info) do
    cond do
      quest.state != @botched and Info.cannot_abandon?(info) -> false
      quest.state == @achieved and Info.cannot_abandon_when_achieved?(info) -> false
      true -> true
    end
  end

  # ---------------------------------------------------------------------------
  # Communicator (ClientCommunicatorAction; NexusForever QuestMention)
  # ---------------------------------------------------------------------------

  @doc """
  A communicator call offered the quest (ClientCommunicatorAction Engaged):
  an unknown or abandoned quest becomes Mentioned (an inactive quest the
  client lists as a missed call). Quests the player has in any other state
  don't change. Only a quest a call offers (`call_quest?/1`) becomes Mentioned, and one of a live event
  only while the event is on (`:event_closed`).
  """
  @spec mention(t(), non_neg_integer()) :: result()
  def mention(log, quest_id) do
    with {:ok, info} <- info(quest_id),
         :ok <- check_loaded(log, quest_id),
         :ok <- check_call_quest(quest_id),
         :ok <- check_live_event(info, %{}) do
      case Map.get(log.quests, quest_id) do
        nil ->
          quest = %{
            id: quest_id,
            state: @mentioned,
            flags: 0,
            objectives: List.duplicate(0, length(info.objectives)),
            reset: nil
          }

          {:ok, put_quest(log, quest), [state_change(quest), {:save, quest}]}

        _ ->
          {:ok, log, []}
      end
    end
  end

  @doc """
  The client withdrew a call's offer (ClientCommunicatorAction not Engaged):
  a Mentioned quest is forgotten (the client already did so; nothing is sent).
  """
  @spec unmention(t(), non_neg_integer()) :: result()
  def unmention(log, quest_id) do
    case Map.get(log.quests, quest_id) do
      %{state: @mentioned} ->
        {:ok, %{log | quests: Map.delete(log.quests, quest_id)}, [{:delete, quest_id}]}

      _ ->
        {:ok, log, []}
    end
  end

  @doc """
  Take back the calls of live events that are off: a Mentioned quest of one leaves the log, and the
  client is told it is Abandoned, so it leaves Recent Calls. The stored row stays: the call is there
  again when the event is (`BezgelorWorld.Zone.PlayerQuests.load/1` reads the log through this too). A
  quest in any other state is the player's own and is not touched.
  """
  @spec withdraw_closed_calls(t()) :: {:ok, t(), [event()]}
  def withdraw_closed_calls(log) do
    closed =
      for {id, %{state: @mentioned} = quest} <- log.quests,
          not LiveEventGivers.offerable?(id),
          do: quest

    {:ok, %{log | quests: Map.drop(log.quests, Enum.map(closed, & &1.id))},
     Enum.map(closed, &state_change(%{&1 | state: @abandoned}))}
  end

  @doc """
  Take an open quest out of the log without losing it: an imbuement quest whose item is no longer worn. `take_up/2` puts
  it back as it was. What is saved stays as it is. The client is told Unknown, not Abandoned: with 0 it drops its record
  of the quest, with 6 it goes on listing it as an abandoned one (ServerQuestStateChange handler 0x1405fbdc0).
  """
  @spec set_aside(t(), non_neg_integer()) :: result()
  def set_aside(log, quest_id) do
    case log.quests do
      %{^quest_id => %{state: state} = quest} when state in @active_states ->
        quests = Map.delete(log.quests, quest_id)
        set_aside = Map.put(log.set_aside, quest_id, quest)

        {:ok, %{log | quests: quests, set_aside: set_aside},
         [state_change(%{quest | state: @unknown})]}

      _ ->
        {:error, :not_found}
    end
  end

  @doc """
  Put a quest that was set aside (`set_aside/2`) back in the log. The client makes a new record of it, without progress,
  so it is told the progress after the state. The quest is not accepted anew: nothing an accept sets off happens again
  (`{:reopened, packet}`).
  """
  @spec take_up(t(), non_neg_integer()) :: result()
  def take_up(log, quest_id) do
    with %{^quest_id => quest} <- log.set_aside,
         {:ok, info} <- info(quest_id) do
      {:send, packet} = state_change(quest)

      progress =
        for {objective, index} <- Enum.with_index(info.objectives),
            Enum.at(quest.objectives, index, 0) > 0,
            do: objective_packet(quest, objective, index)

      {:ok, put_quest(log, quest), [{:reopened, packet} | progress]}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  ClientQuestSetIgnore (NexusForever `QuestManager.QuestIgnore`): the red X on a call in the Datachron's
  Recent Calls, or Hide in the quest log, sets a Mentioned quest, or one the player does not have (the
  client's Abandoned: the quest log keeps an abandoned quest and offers Hide), Ignored. Unignore
  (`ignored` false) sets an Ignored quest Mentioned again only when a call delivers it
  (`call_quest?/1`); any other Ignored quest is removed, the state it had before it was hidden. The
  client changes nothing itself: it sends the message (0x1405fcad0) and waits for the
  ServerQuestStateChange to redraw (Datachron.lua: "OnQuestStateChanged will do redrawing"). An Ignored
  quest stays out of Recent Calls, and no call offers it again (`Communicator`: a quest the player has
  is not deliverable). A quest in progress (set aside or not), Completed or Botched is left alone (`:not_found`).
  """
  @spec set_ignored(t(), non_neg_integer(), boolean()) :: result()
  def set_ignored(log, quest_id, ignored) do
    with {:ok, info} <- info(quest_id),
         :ok <- check_loaded(log, quest_id) do
      case {known_quest(log, quest_id), ignored} do
        {nil, true} ->
          quest = %{
            id: quest_id,
            state: @ignored,
            flags: 0,
            objectives: List.duplicate(0, length(info.objectives)),
            reset: nil
          }

          {:ok, put_quest(log, quest), [state_change(quest), {:save, quest}]}

        {%{state: @mentioned} = quest, true} ->
          quest = %{quest | state: @ignored}
          {:ok, put_quest(log, quest), [state_change(quest), {:save, quest}]}

        {%{state: @ignored} = quest, false} ->
          if call_quest?(quest_id) and LiveEventGivers.offerable?(quest_id) do
            quest = %{quest | state: @mentioned}
            {:ok, put_quest(log, quest), [state_change(quest), {:save, quest}]}
          else
            {:ok, %{log | quests: Map.delete(log.quests, quest_id)},
             [state_change(%{quest | state: @abandoned}), {:delete, quest_id}]}
          end

        {%{state: @ignored}, true} ->
          {:ok, log, []}

        {%{state: @mentioned}, false} ->
          {:ok, log, []}

        _ ->
          {:error, :not_found}
      end
    end
  end

  @doc """
  Whether a call can offer `quest_id`: a communicator call delivers it (`Communicator.delivered?/1`,
  NexusForever `IsQuestMentioned`) or a designed call starts it (`DesignedCalls.quest?/1`). Only such
  a quest is Mentioned (`mention/2`, `set_ignored/3`).
  """
  @spec call_quest?(non_neg_integer()) :: boolean()
  def call_quest?(quest_id),
    do: Communicator.delivered?(quest_id) or DesignedCalls.quest?(quest_id)

  defp check_call_quest(quest_id),
    do: if(call_quest?(quest_id), do: :ok, else: {:error, :not_offered})

  # ---------------------------------------------------------------------------
  # Complete (QuestManager.QuestComplete / RewardQuest)
  # ---------------------------------------------------------------------------

  @doc """
  Turn in an achieved quest, choosing Quest2Reward `reward` (0 for none).
  `communicator`: completed from the communicator rather than at a receiver.

  `ctx` as for `accept/3` (`:visible_creatures` must include a receiver unless
  `communicator`), and `:item_count`, `fn item_id -> count end`, the items in the
  bags: a work order is handed in only with all it asks for.
  """
  @spec complete(t(), non_neg_integer(), non_neg_integer(), boolean(), map()) :: result()
  def complete(log, quest_id, reward, communicator, ctx) do
    log_before = log

    with {:ok, info} <- info(quest_id),
         {:ok, log, quest, pre_events} <- quest_to_complete(log, info, ctx),
         :ok <- check_achieved(quest),
         :ok <- check_receiver(info, communicator, ctx),
         :ok <- check_order_items(info, quest, ctx),
         {:ok, reward_events} <- rewards(info, reward, ctx) do
      # Pushed items, and the items CollectItem objectives gathered for the
      # receiver (a design: NexusForever doesn't take them; quests ask for them
      # to be brought, and they're quest items).
      reclaim = quest_item_events(info) ++ order_item_events(info, quest)

      quest =
        %{quest | state: @completed, reset: next_reset(Info.repeat_period(info), now(ctx))}
        |> Map.delete(:used_units)
        |> count_click(log_before, info)

      {:ok, put_quest(log, quest),
       pre_events ++ reclaim ++ reward_events ++ [state_change(quest), {:complete, quest}]}
    end
  end

  # A quest that is only a click goes from Completed to Completed with each one: the count (`:clicks`, not stored) is
  # what shows the scripts that it was done again (`completed_again?/2`).
  defp count_click(quest, %{quests: quests}, info) do
    if Info.one_click?(info),
      do: Map.put(quest, :clicks, clicks(quests[info.id]) + 1),
      else: quest
  end

  defp clicks(quest), do: Map.get(quest || %{}, :clicks, 0)

  @doc "Was a quest that was Completed in `old` completed once more in `new` (`Info.one_click?/1`)?"
  @spec completed_again?(map() | nil, map() | nil) :: boolean()
  def completed_again?(old, new),
    do: match?(%{state: @completed}, old) and match?(%{state: @completed}, new) and clicks(new) > clicks(old)

  # `{:take_item, item_id, count}` for every item a quest holds in the bags: pushed on accept, gathered
  # for the receiver (a design: NexusForever doesn't take them; quests ask for them to be brought, and
  # they're quest items), the starter item and a supplied activation item.
  defp quest_item_events(info) do
    collected =
      for o <- info.objectives, item = Info.collect_item(o), item != nil, do: {item, o.count}

    supplied = for item_id <- Store.quest_activation_items(info.id), do: {item_id, 1}

    # A starter item used up on accept is not held any more (`Quest.StarterItems`).
    used = StarterItems.items(info.id)
    starters = Enum.reject(Info.starter_items(info), fn {item_id, _count} -> item_id in used end)

    for {item_id, count} <- Info.pushed_items(info) ++ collected ++ starters ++ supplied,
        do: {:take_item, item_id, count}
  end

  # What the hand-in of a work order takes. An abandoned order takes nothing: they are the player's own
  # crafts.
  defp order_item_events(info, quest),
    do:
      for(
        {item_id, count} <- WorkOrders.hand_in(info, quest),
        do: {:hand_in_item, item_id, count}
      )

  # An abandoned quest gives back the starter item its accept used up, so it can be started again.
  defp reclaim_events(info, %{state: state}) when state in @active_states or state == @botched,
    do:
      quest_item_events(info) ++
        for(item_id <- StarterItems.items(info.id), do: {:return_item, item_id, 1})

  defp reclaim_events(_info, _quest), do: []

  defp quest_to_complete(log, info, ctx) do
    case Map.get(log.quests, info.id) do
      %{state: state} = quest when state in @active_states ->
        {:ok, log, quest, []}

      # A turn-in is not a take: a Completed quest that may be taken again (flag 0x20) is not
      # accepted again by its own turn-in (vm1, 2026-12-10 19:50: quest_history count 1, 2, 3).
      # Unless the quest is nothing but the click (`Info.one_click?/1`).
      %{state: @completed} ->
        if Info.one_click?(info), do: complete_unaccepted(log, info, ctx), else: {:error, :already_completed}

      _ ->
        complete_unaccepted(log, info, ctx)
    end
  end

  defp complete_unaccepted(log, info, ctx) do
    # Auto-complete quests can be completed without being accepted first.
    if Info.auto_complete?(info) do
      with {:ok, log, events} <- accept(log, info.id, ctx) do
        case Map.fetch!(log.quests, info.id) do
          # (Quests without objectives are already Achieved on accept.) A quest that is only a click is never told
          # as Accepted: on film the chat says "Quest Completed" alone.
          %{state: @achieved} = quest ->
            {:ok, log, quest, if(Info.one_click?(info), do: Enum.reject(events, &state_told?/1), else: events)}

          quest ->
            quest = %{quest | state: @achieved}
            {:ok, put_quest(log, quest), quest, events ++ [state_change(quest)]}
        end
      end
    else
      {:error, :not_found}
    end
  end

  defp state_told?({:send, %ServerQuestStateChange{}}), do: true
  defp state_told?(_event), do: false

  defp check_achieved(%{state: @achieved}), do: :ok
  defp check_achieved(_), do: {:error, :not_achieved}

  # A work order's items may have left the bags since it was ready (`recount_order/3`).
  defp check_order_items(info, quest, ctx) do
    held = Map.get(ctx, :item_count, fn _item_id -> 0 end)

    if info |> WorkOrders.hand_in(quest) |> held_all?(held),
      do: :ok,
      else: {:error, :work_order_items}
  end

  # By communicator: Quest2 flag 0x8 (NexusForever), or flag 0x10000, the call that closes the quest
  # (`Info.call_turn_in?/1`: the client sends this hand-in only from such a call).
  defp check_receiver(info, true, _ctx) do
    if Info.communicator_received?(info) or Info.call_turn_in?(info),
      do: :ok,
      else: {:error, :no_communicator}
  end

  # The server completing a quest itself (a tutorial step with no receiver).
  defp check_receiver(_info, false, %{scripted: true}), do: :ok

  defp check_receiver(info, false, ctx) do
    visible = Map.get(ctx, :visible_creatures, MapSet.new())

    if Enum.any?(Relations.receivers(info.id), &(&1 in visible)),
      do: :ok,
      else: {:error, :no_quest_receiver}
  end

  # Unchosen rewards (Flags 0) always, the chosen one if any, then experience
  # and money (NexusForever RewardQuest). A turn-in that names an unchosen reward has made no choice.
  defp rewards(info, reward, ctx) do
    fixed =
      info.rewards
      |> Map.values()
      |> Enum.filter(&(Map.get(&1, :flags, 0) == 0))
      |> Enum.sort_by(& &1.id)

    chosen =
      cond do
        reward == 0 or Enum.any?(fixed, &(&1.id == reward)) -> {:ok, []}
        Map.has_key?(info.rewards, reward) -> {:ok, [Map.fetch!(info.rewards, reward)]}
        true -> {:error, :invalid_reward}
      end

    with {:ok, chosen} <- chosen do
      entries = Enum.flat_map(fixed ++ chosen, &reward_entry(&1, info.id))
      xp = Info.reward_experience(info)
      money = Info.reward_money(info)
      side = Map.get(ctx, :faction)

      reputations =
        info |> Info.reward_reputations() |> Reputation.own_side(side) |> Reputation.with_main_share(side)

      {:ok,
       entries ++
         if(xp != 0, do: [{:xp, xp, @exp_reason_quest}], else: []) ++
         if(money != 0, do: [{:currency, @currency_credits, money}], else: []) ++
         for({faction, amount} <- reputations, do: {:reputation, faction, amount})}
    end
  end

  defp reward_entry(entry, quest_id) do
    case Map.get(entry, :quest2RewardTypeId) do
      @reward_item ->
        [{:item, entry.objectId, entry.objectAmount}]

      @reward_money ->
        [{:currency, entry.objectId, entry.objectAmount}]

      @reward_tradeskill_xp ->
        [{:tradeskill_xp, entry.objectId, entry.objectAmount}]

      @reward_reputation ->
        []

      @reward_account_currency ->
        [{:account_currency, entry.objectId, entry.objectAmount, quest_id}]

      @reward_grant_tradeskill ->
        [{:grant_tradeskill, entry.objectId, quest_id}]

      @reward_rotation_essence ->
        [{:rotation_essence, entry.objectAmount, quest_id}]

      other ->
        [{:unhandled_reward, other, entry.id}]
    end
  end

  @doc """
  Reset time for a completed quest with QuestRepeatPeriod `period`: daily at
  10:00 UTC, weekly on Wednesday 10:00 UTC (NexusForever
  `PeriodicQuestRotation.Initialise`; the raids' day too, `Instances.Rules`), monthly on the 1st and yearly on
  1 January, at the same hour (the days are ours, docs/design/designed-values.md);
  nil for a quest with no period.
  """
  @spec next_reset(non_neg_integer(), DateTime.t()) :: DateTime.t() | nil
  def next_reset(1, now), do: next_at(now, fn date -> date end, 1)
  def next_reset(2, now), do: next_at(now, &next_weekly/1, 7)

  def next_reset(3, now) do
    first = now |> DateTime.to_date() |> Date.beginning_of_month()
    first_reset_after(now, [first, first |> Date.end_of_month() |> Date.add(1)])
  end

  def next_reset(4, now),
    do: first_reset_after(now, [Date.new!(now.year, 1, 1), Date.new!(now.year + 1, 1, 1)])

  def next_reset(_, _now), do: nil

  # The first of `dates`, in order, whose 10:00 UTC lies after `now`.
  defp first_reset_after(now, dates) do
    dates
    |> Enum.map(&reset_on/1)
    |> Enum.find(&(DateTime.compare(&1, now) == :gt))
  end

  defp reset_on(date), do: DateTime.new!(date, ~T[10:00:00], "Etc/UTC")

  defp next_at(now, first, step) do
    candidate = now |> DateTime.to_date() |> first.() |> reset_on()

    if DateTime.compare(candidate, now) == :gt,
      do: candidate,
      else: DateTime.add(candidate, step * 86_400, :second)
  end

  @weekly_reset_day 3

  @doc "The day of the week the weekly quests reset on (1 Monday to 7 Sunday): Wednesday."
  @spec weekly_reset_day() :: 1..7
  def weekly_reset_day, do: @weekly_reset_day

  defp next_weekly(date) do
    days = rem(@weekly_reset_day - Date.day_of_week(date) + 7, 7)
    Date.add(date, days)
  end

  # ---------------------------------------------------------------------------
  # Tester commands (`/c quest`, BezgelorWorld.QuestShortcuts)
  # ---------------------------------------------------------------------------

  @doc """
  Give a quest whatever its prerequisites, level, faction or giver say (the tester command `/c quest add`):
  the same `add/2` that ends `accept/3`, so the pushed items, the tracked flag and the state packet are
  those of a real accept. A quest in progress is refused (`:already_in_progress`); a finished one is first
  forgotten, history included (a `{:forget, quest_id}` event), so it can be taken again.
  """
  @spec force_accept(t(), non_neg_integer()) :: result()
  def force_accept(log, quest_id) do
    with {:ok, info} <- info(quest_id),
         :ok <- check_loaded(log, quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: state} when state in @active_states ->
          {:error, :already_in_progress}

        %{state: @completed} ->
          {:ok, log, events} = add(%{log | quests: Map.delete(log.quests, quest_id)}, info)
          {:ok, log, [{:forget, quest_id} | events]}

        _ ->
          add(log, info)
      end
    end
  end

  @doc """
  Fill every objective of an Accepted quest (the tester command `/c quest complete`): the quest becomes
  Achieved, ready to hand in, with the objective and state packets of real progress. Sequential objectives
  are filled in order, one round each. `:already_achieved` for a quest that is ready, `:not_found` for one
  the player does not have in progress.
  """
  @spec achieve(t(), non_neg_integer()) :: result()
  def achieve(log, quest_id) do
    with {:ok, info} <- info(quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: @accepted} = quest ->
          {quest, events} = achieve_rounds(quest, info, [], length(info.objectives) + 1)
          {:ok, put_quest(log, quest), events}

        %{state: @achieved} ->
          {:error, :already_achieved}

        _ ->
          {:error, :not_found}
      end
    end
  end

  @doc """
  Fill the objectives before step `index` (0-based, in the quest's order) of an Accepted quest and leave
  the rest as they are: the tester command `/c quest step` puts a quest at one step, so a test (the
  teleporter drill over the network, bez-8ta3) plays that step as a player who has done the ones before.
  The fill goes through the normal objective update, a round per step, so sequential steps open in order.
  """
  @spec achieve_before(t(), non_neg_integer(), non_neg_integer()) ::
          {:ok, t(), list()} | {:error, atom()}
  def achieve_before(log, quest_id, index) when is_integer(index) and index >= 0 do
    with {:ok, info} <- info(quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: @accepted} = quest when index <= length(info.objectives) ->
          before = info.objectives |> Enum.take(index) |> MapSet.new(& &1.id)

          {quest, events} =
            achieve_rounds(quest, info, [], index + 1, &MapSet.member?(before, &1.id))

          {:ok, put_quest(log, quest), events}

        %{state: @accepted} ->
          {:error, :no_such_step}

        _ ->
          {:error, :not_found}
      end
    end
  end

  defp achieve_rounds(quest, info, events, rounds, select) do
    {quest, more} =
      quest_objective_update(quest, info, select, fn o, _current -> Info.max_progress(o) end)

    if more == [] or quest.state == @achieved or rounds <= 1,
      do: {quest, events ++ more},
      else: achieve_rounds(quest, info, events ++ more, rounds - 1, select)
  end

  defp achieve_rounds(quest, _info, events, 0), do: {quest, events}

  defp achieve_rounds(quest, info, events, rounds) do
    {quest, more} =
      quest_objective_update(quest, info, fn _o -> true end, fn o, _current ->
        Info.max_progress(o)
      end)

    if more == [] or quest.state == @achieved,
      do: {quest, events ++ more},
      else: achieve_rounds(quest, info, events ++ more, rounds - 1)
  end

  @doc """
  Mark a quest completed with no rewards, items or objectives (the tester command `/c quest prep`, for the
  quests before the one being tested). The client is told the steps it has not seen (Accepted, Achieved,
  Completed) so its quest list agrees; the completion is stored as a real turn-in is. A quest already
  completed changes nothing.
  """
  @spec mark_completed(t(), non_neg_integer(), DateTime.t()) :: result()
  def mark_completed(log, quest_id, now \\ DateTime.utc_now()) do
    with {:ok, info} <- info(quest_id),
         :ok <- check_loaded(log, quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: @completed} ->
          {:ok, log, []}

        existing ->
          unseen =
            case existing && existing.state do
              @accepted -> [@achieved]
              @achieved -> []
              _ -> [@accepted, @achieved]
            end

          quest = %{
            id: quest_id,
            state: @completed,
            flags: 0,
            objectives: [],
            reset: next_reset(Info.repeat_period(info), now)
          }

          steps =
            for state <- unseen,
                do: {:send, %ServerQuestStateChange{quest_id: quest_id, state: state}}

          {:ok, put_quest(log, quest), steps ++ [state_change(quest), {:complete, quest}]}
      end
    end
  end

  @doc """
  Take a quest out of the log and the history (the tester command `/c quest reset`), so it can be taken
  again. The client is told the quest was abandoned. `:not_found` when the player has no trace of it.
  """
  @spec forget(t(), non_neg_integer()) :: result()
  def forget(log, quest_id) do
    case known_quest(log, quest_id) do
      nil ->
        {:error, :not_found}

      quest ->
        quests = Map.delete(log.quests, quest_id)
        set_aside = Map.delete(log.set_aside, quest_id)

        {:ok, %{log | quests: quests, set_aside: set_aside},
         [state_change(%{quest | state: @abandoned}), {:forget, quest_id}]}
    end
  end

  # ---------------------------------------------------------------------------
  # Tracking (QuestManager.QuestTrack)
  # ---------------------------------------------------------------------------

  @doc "Track or hide an active quest."
  @spec track(t(), non_neg_integer(), boolean()) :: result()
  def track(log, quest_id, tracked) do
    with {:ok, _info} <- info(quest_id) do
      case Map.get(log.quests, quest_id) do
        %{state: state} = quest when state in @active_states ->
          flags = if tracked, do: quest.flags ||| @tracked, else: quest.flags &&& bnot(@tracked)
          quest = %{quest | flags: flags}
          {:ok, put_quest(log, quest), [{:save, quest}]}

        _ ->
          {:error, :not_found}
      end
    end
  end

  # ---------------------------------------------------------------------------
  # ServerQuestInit (QuestManager.SendInitialPackets)
  # ---------------------------------------------------------------------------

  @doc """
  The number the client draws the day's rotating quests from (ServerQuestInit's DailyRandomSeed, client
  0x14048a676): which of a PeriodicQuestGroup's quests a giver or the Contract Board offers. The client adds the
  group's id to it, so the day number itself would give one group tomorrow what its neighbour had today: the day is
  hashed. The same for everyone, and a new one with each quest day (10:00 UTC).
  """
  @spec daily_seed(DateTime.t()) :: non_neg_integer()
  def daily_seed(%DateTime{} = now \\ BezgelorCore.WallClock.now()) do
    now |> RotationEssence.quest_day() |> Date.to_gregorian_days() |> :erlang.phash2(0x1_0000_0000)
  end

  @doc """
  The number this player's client draws the rotating quests from. The client keeps the one it got at login until a
  ServerQuestPeriodicReset gives it the new day's (`Quest.DayReset`, within half a minute of 10:00 UTC), so the log
  carries that number (`PlayerQuests.load/1`, from the session). Without one, the number of the day of `now`.
  """
  @spec seed(t(), DateTime.t()) :: non_neg_integer()
  def seed(log, now \\ BezgelorCore.WallClock.now())
  def seed(%__MODULE__{seed: seed}, _now) when is_integer(seed), do: seed
  def seed(%__MODULE__{}, now), do: daily_seed(now)

  @doc """
  The ServerQuestInit (0x035F) packet for the log.

  A work order of an earlier quest day is left out. The client keeps every quest of `completed` as Completed,
  whatever `completed_today` says (0x1405fb350), and its own check of the exclusions (0x140552c80) then hides
  the same order of the other town, and an order that names itself.
  """
  @spec init_packet(t(), DateTime.t()) :: ServerQuestList.t()
  def init_packet(%__MODULE__{quests: quests} = log, now \\ BezgelorCore.WallClock.now()) do
    sorted = quests |> Map.values() |> Enum.sort_by(& &1.id)

    %ServerQuestList{
      completed:
        for q <- sorted, q.state == @completed, not past_order?(q, now) do
          %{quest_id: q.id, completed_today: completed_today?(q, now)}
        end,
      inactive:
        for(q <- sorted, q.state in @inactive_states, do: %{quest_id: q.id, state: q.state}),
      active:
        for q <- sorted, q.state in @active_states do
          %{
            quest_id: q.id,
            state: q.state,
            quest_objective_id: Map.get(q, :drawn, 0),
            flags: init_flags(q),
            objectives: wire_objectives(q),
            timer: 0
          }
        end,
      daily_random_seed: seed(log, now)
    }
  end

  @doc """
  What tells a client that lost quest `quest_id` where it stands: its state, then the progress of each
  objective that has any. Nothing for a quest that is not Accepted or Achieved. The state comes first:
  the client fails an objective update for a quest that is not among its active ones (0x1405fb830).
  """
  @spec standing(t(), non_neg_integer()) :: [event()]
  def standing(log, quest_id) do
    with %{state: state} = quest when state in @active_states <- Map.get(log.quests, quest_id),
         {:ok, info} <- Info.get(quest_id) do
      progress =
        for {objective, index} <- Enum.with_index(info.objectives),
            wire_progress(quest, objective, index) != 0,
            do: objective_packet(quest, objective, index)

      [state_change(quest) | progress]
    else
      _ -> []
    end
  end

  # QuestStateFlags as ServerQuestInit sends them: the quest's own (Tracked) and an
  # ObjectiveNComplete bit (0x04 << N, objectives 0-5) for each objective that is done.
  # The client takes Flags as its record's completion mask as it stands (ServerQuestInit
  # handler 0x1405fb350, `record+0x44 = Flags`) and derives the bits from the progress only
  # when a ServerQuestObjectiveUpdate arrives (0x1406115a0). That mask is what it asks
  # whether an objective is done (0x1405510d0): with the bit clear, the objective's targets
  # keep their quest marker (Unit reward info 0x140655100) after a relog, though its
  # progress is full. NexusForever never sets these bits.
  defp init_flags(quest) do
    case Info.get(quest.id) do
      {:ok, info} ->
        info.objectives
        |> Enum.with_index()
        |> Enum.take(6)
        |> Enum.reduce(quest.flags || 0, fn {o, i}, flags ->
          if complete?(o, Enum.at(quest.objectives, i) || 0),
            do: flags ||| 0x04 <<< i,
            else: flags
        end)

      :error ->
        quest.flags || 0
    end
  end

  # ---------------------------------------------------------------------------

  defp info(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} -> {:ok, info}
      :error -> {:error, :invalid_quest}
    end
  end

  # The quest as the player has it, in the log or set aside (`set_aside/2`), or nil.
  defp known_quest(log, quest_id),
    do: Map.get(log.quests, quest_id) || Map.get(log.set_aside, quest_id)

  # (a quest in the log is not set aside as well, whatever put it there)
  defp put_quest(log, quest) do
    quests = Map.put(log.quests, quest.id, quest)
    %{log | quests: quests, set_aside: Map.delete(log.set_aside, quest.id)}
  end

  defp now(ctx), do: Map.get(ctx, :now) || BezgelorCore.WallClock.now()

  # The row a work order names goes with every state it is in the log with: the client shows it in the
  # objective's place (`Tradeskills.WorkOrders`).
  defp state_change(quest) do
    drawn = if quest.state in @active_states, do: Map.get(quest, :drawn, 0), else: 0

    {:send,
     %ServerQuestStateChange{quest_id: quest.id, state: quest.state, quest_objective_id: drawn}}
  end

  # The progress the client reads (a checklist's is a bitmask, `wire_progress/3`).
  defp objective_packet(quest, objective, index),
    do:
      {:send,
       %ServerQuestObjectiveUpdate{
         quest_id: quest.id,
         objective_index: index,
         completed: wire_progress(quest, objective, index)
       }}

  defp wire_objectives(quest) do
    case Info.get(quest.id) do
      {:ok, info} ->
        quest.objectives
        |> Enum.with_index()
        |> Enum.map(fn {progress, index} ->
          case Enum.at(info.objectives, index) do
            nil -> progress
            objective -> wire_progress(quest, objective, index)
          end
        end)

      :error ->
        quest.objectives
    end
  end
end
