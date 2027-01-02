defmodule BezgelorWorld.Zone.QuestCommands do
  @moduledoc """
  What the zone does for the tester command `/c quest` (`BezgelorWorld.QuestShortcuts` parses and words
  it): changes to a player's quest log that real play would take hours to make. Each goes through the
  same code as a normal change (`BezgelorWorld.Quest.QuestLog` and `BezgelorWorld.Zone.PlayerQuests.command/4`),
  so the state, objective and tracker packets are those of the normal path, the log is written to the
  store as it changes (it survives a relog), and the experience, items and objectives other quests take
  from a change follow.

    * `{:add, id}` - give the quest, whatever its prerequisites, level, faction or giver say
      (`QuestLog.force_accept/2`). The reply lists what was skipped, from `BezgelorWorld.Why.Quest`.
    * `{:prep, id}` - mark every quest of its chain done (`BezgelorWorld.Quest.Chain`, no rewards,
      `QuestLog.mark_completed/3`); the quest itself is left for the giver. Where the chain may go
      one of several ways, it goes the way the player's race, class, faction and path allow (the
      snapshot's unit): a Cassian prepping "5856" gets 6780, not the Mechari 5855. The
      communicator calls that the chain's skipped steps would have rung are counted as heard
      (`PlayerQuests.mention_missed_calls/3`): the quests they deliver are Mentioned, which a giver
      needs before it offers a quest with Quest2 flag 0x400 ("Skeech Incursion" 5960, from call 2624
      while objective 0 of 5959 is done).
    * `{:complete, id}` - fill the objectives (`QuestLog.achieve/2`): ready to hand in.
    * `{:finish, id}` - hand it in with its rewards (`PlayerQuests.finish/2`; the objectives are filled
      first when they are not). A quest with a choice of rewards gets none of the choices.
    * `{:step, id, index}` - put the quest at step `index` (0-based): given first if needed, the steps
      before it filled (`QuestLog.achieve_before/3`), the rest left to play; a quest already past that
      step is taken out and given again first.
    * `{:reset, id}` - forget the quest, log and history (`QuestLog.forget/2`).
    * `:list` - the active quests.

  `run/3` takes the request, the player's snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`) and the
  player's `info`, and returns `{info, outbound, reply}`; `outbound` is for the zone to send as for any
  quest change (`PlayerQuests`), `reply` is data the chat side words.
  """

  alias BezgelorWorld.Quest.{Chain, Info, QuestLog}
  alias BezgelorWorld.Why
  alias BezgelorWorld.Zone.PlayerQuests

  @type request ::
          {:add | :prep | :complete | :finish | :reset, non_neg_integer()}
          | {:step, non_neg_integer(), non_neg_integer()}
          | :list
  @type reply :: tuple()

  @accepted 1
  @achieved 2
  @completed 3

  @spec run(request(), map(), map()) :: {map(), PlayerQuests.outbound(), reply()}
  def run(request, snap, info)

  def run({:add, id}, snap, info) do
    skipped = skipped(id, snap)

    case QuestLog.force_accept(PlayerQuests.quest_log(info), id) do
      {:ok, _log, _events} = result ->
        {info, out} = PlayerQuests.command(info, :gm_add, id, result)
        {info, out, {:added, id, skipped}}

      {:error, :already_in_progress} ->
        {info, [], {:already_have, id}}

      {:error, reason} ->
        {info, [], {:error, reason}}
    end
  end

  def run({:prep, id}, snap, info) do
    case Chain.required(id, snap.unit) do
      {:ok, chain, truncated?} ->
        {info, out, done, mentioned} =
          Enum.reduce(chain, {info, [], [], []}, fn quest_id, {info, out, done, mentioned} ->
            {info, out, done} =
              case QuestLog.mark_completed(PlayerQuests.quest_log(info), quest_id) do
                {:ok, _log, []} ->
                  {info, out, done}

                {:ok, _log, _events} = result ->
                  {info, more} = PlayerQuests.command(info, :gm_prep, quest_id, result)
                  {info, out ++ more, [quest_id | done]}

                {:error, _} ->
                  {info, out, done}
              end

            # The calls its skipped steps would have rung (also for a quest done before, so a
            # second prep mends a chain the first one left without them).
            {info, more, heard} = PlayerQuests.mention_missed_calls(info, quest_id, snap.unit)
            {info, out ++ more, done, mentioned ++ heard}
          end)

        log = PlayerQuests.quest_log(info)
        after_snap = %{snap | log: log, unit: Map.put(snap.unit, :quests, log)}

        {info, out,
         {:prepped, id, Enum.reverse(done), truncated?, remaining(id, after_snap),
          standing(log, id), mentioned}}

      :error ->
        {info, [], {:error, :invalid_quest}}
    end
  end

  def run({:complete, id}, _snap, info) do
    case QuestLog.achieve(PlayerQuests.quest_log(info), id) do
      {:ok, _log, _events} = result ->
        {info, out} = PlayerQuests.command(info, :gm_complete, id, result)
        {info, out, {:ready, id}}

      {:error, :already_achieved} ->
        {info, [], {:already_ready, id}}

      {:error, _} ->
        {info, [], {:no_quest, id}}
    end
  end

  # `{:step, id, index}`: the quest at step `index` (given first when the player does not have it
  # Accepted), the steps before it filled (`QuestLog.achieve_before/3`), the rest left to play. A quest
  # already past that step (progress at or after it, or Achieved) is taken out first, as `{:reset, id}`
  # does, and given again: the client keeps a step it was told is done, and a unit tied to an open step
  # (Creature2 questAnimStateId, the Mark IX Rocket Bike of 4670) offers nothing to a player past it.
  def run({:step, id, index}, _snap, info) do
    {info, reopened} = reopen_past(info, id, index)

    {info, out} =
      case QuestLog.quest_state(PlayerQuests.quest_log(info), id) do
        @accepted ->
          {info, []}

        _ ->
          case QuestLog.force_accept(PlayerQuests.quest_log(info), id) do
            {:ok, _log, _events} = result -> PlayerQuests.command(info, :gm_add, id, result)
            {:error, _} -> {info, []}
          end
      end

    case QuestLog.achieve_before(PlayerQuests.quest_log(info), id, index) do
      {:ok, _log, _events} = result ->
        {info, more} = PlayerQuests.command(info, :gm_complete, id, result)
        {info, reopened ++ out ++ more, {:stepped, id, index}}

      {:error, :no_such_step} ->
        {info, reopened ++ out, {:no_step, id, index}}

      {:error, _} ->
        {info, reopened ++ out, {:no_quest, id}}
    end
  end

  def run({:finish, id}, _snap, info) do
    log = PlayerQuests.quest_log(info)

    case Map.get(log.quests, id) do
      %{state: @completed} ->
        {info, [], {:already_done, id}}

      %{state: state} when state in [@accepted, @achieved] ->
        {info, out} =
          case QuestLog.achieve(log, id) do
            {:ok, _log, _events} = result -> PlayerQuests.command(info, :gm_complete, id, result)
            {:error, _} -> {info, []}
          end

        {info, more} = PlayerQuests.finish(info, id)

        if QuestLog.quest_state(PlayerQuests.quest_log(info), id) == @completed,
          do: {info, out ++ more, {:finished, id, choice?(id)}},
          else: {info, out ++ more, {:error, :not_finished}}

      _ ->
        {info, [], {:no_quest, id}}
    end
  end

  def run({:reset, id}, _snap, info) do
    log = PlayerQuests.quest_log(info)

    case QuestLog.forget(log, id) do
      {:ok, _log, _events} = result ->
        was = QuestLog.known_state(log, id)
        {info, out} = PlayerQuests.command(info, :gm_reset, id, result)
        {info, out, {:reset, id, was}}

      {:error, _} ->
        {info, [], {:no_trace, id}}
    end
  end

  def run(:list, _snap, info) do
    quests =
      for quest <- info |> PlayerQuests.quest_log() |> QuestLog.active() |> Enum.sort_by(& &1.id) do
        {:ok, quest_info} = Info.get(quest.id)

        progress =
          for {objective, index} <- Enum.with_index(quest_info.objectives),
              not Info.optional?(objective) and not Info.hidden?(objective) do
            {Enum.at(quest.objectives, index, 0), Info.max_progress(objective)}
          end

        %{id: quest.id, state: quest.state, progress: progress}
      end

    {info, [], {:list, quests}}
  end

  # -- helpers -----------------------------------------------------------------------------

  defp reopen_past(info, id, index) do
    log = PlayerQuests.quest_log(info)

    with %{state: state, objectives: progress} when state in [@accepted, @achieved] <-
           Map.get(log.quests, id),
         {:ok, quest_info} <- Info.get(id),
         true <- index <= length(quest_info.objectives),
         true <- state == @achieved or Enum.any?(Enum.drop(progress, index), &(&1 > 0)),
         {:ok, _log, _events} = result <- QuestLog.forget(log, id) do
      PlayerQuests.command(info, :gm_reset, id, result)
    else
      _ -> {info, []}
    end
  end

  # What a normal accept would have refused, in words (`Why.Quest`), except where the quest stands.
  defp skipped(id, snap) do
    case Why.Quest.blockers(id, snap) do
      {:ok, reasons} -> for %{tag: tag, text: text} <- reasons, tag != :state, do: text
      :error -> []
    end
  end

  defp remaining(id, snap), do: skipped(id, snap)

  # Where the quest stands in the log after the prep: nil, or its state.
  defp standing(log, id) do
    case QuestLog.quest_state(log, id) do
      state when state in [@accepted, @achieved, @completed] -> state
      _ -> nil
    end
  end

  defp choice?(id) do
    case Info.get(id) do
      {:ok, info} -> Enum.any?(Map.values(info.rewards), &(Map.get(&1, :flags, 0) != 0))
      :error -> false
    end
  end
end
