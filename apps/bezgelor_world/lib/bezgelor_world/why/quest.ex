defmodule BezgelorWorld.Why.Quest do
  @moduledoc """
  Why a quest cannot be taken, or cannot be handed in (`/c why`, docs/design/player-commands.md).

  Pure over the zone snapshot (`BezgelorWorld.Zone.CommandHooks.snapshot/3`). It uses the
  server's own rules and invents none:

    * `blockers/2` walks the checks of `BezgelorWorld.Quest.QuestLog.accept/3` in their order
      (already in the log or done, its live event, not served here, faction, race, class, level, the previous quests,
      quests that
      exclude each other, the quest's Prerequisite.tbl entry through
      `BezgelorWorld.Why.Prereq`, the size of the quest log) and says in words what fails.
      It then asks the server's own verdict (`QuestLog.meets_prerequisites?/3`): if the server
      refuses and nothing above explains it, the answer is "a condition we don't fully understand
      yet", never silence.
    * `hand_in/2` explains why a quest of the log cannot be handed in: which objectives are
      unfinished, or where the receiver is.

  A reason is `%{kind: :known | :unknown, tag: nil | :state | :identity | :place | :wait, text: String.t()}`.
  `:state` reasons say where the quest stands (already in the log, already done), `:identity`
  ones are about who the player is (faction, race, class), `:place` is about where to stand.
  """

  import Bitwise

  alias BezgelorWorld.BugReport.Context
  alias BezgelorWorld.LiveEvents

  alias BezgelorWorld.Quest.{
    Info,
    LiveEventGivers,
    ObjectiveRules,
    QuestLog,
    Relations,
    TaskHandIn,
    UncountedSteps,
    UnservedDailies
  }

  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.{Hidden, Prereq}

  @accepted 1
  @achieved 2
  @completed 3
  @botched 4
  @exile 167
  @dominion 166

  @type reason :: %{kind: :known | :unknown, tag: atom() | nil, text: String.t()}

  # -- taking ------------------------------------------------------------------------------

  @doc """
  Why the player cannot take `quest_id` now: `{:ok, [reason]}` (`[]`: nothing in the way), or
  `:error` for a quest the game does not know.
  """
  @spec blockers(non_neg_integer(), map()) :: {:ok, [reason()]} | :error
  def blockers(quest_id, snap) do
    with {:ok, info} <- Info.get(quest_id) do
      log = snap.log
      quest = Map.get(log.quests, quest_id)
      character = snap.character

      state =
        if QuestLog.loaded?(log, quest_id),
          do: state_reasons(quest, info),
          else: [reason(:state, "your saved progress on it could not be loaded")]

      rest =
        if state == [] or match?([%{tag: :wait}], state) do
          found =
            live_event(info) ++
              not_served(info) ++
              work_order(info) ++
              uncounted_step(info) ++
              hand_in_missing(quest, info) ++
              identity(info, character) ++
              level_and_previous(log, info, snap) ++
              exclusions(log, info) ++
              prerequisite(info, snap) ++ log_full(log, info)

          # The server refuses, but none of the checks above found the reason: say so.
          # (A quest that names itself as its exclusion only has to wait for its reset.)
          if found == [] and info.id not in QuestLog.shut_out_by(log, info) and
               not server_meets?(log, info, snap),
            do: [%{kind: :unknown, tag: nil, text: "a condition we don't fully understand yet"}],
            else: found
        else
          []
        end

      {:ok, state ++ rest}
    end
  end

  @doc "Do the reasons contain something the player could change (not just where the quest stands)?"
  @spec blocked?([reason()]) :: boolean()
  def blocked?(reasons), do: Enum.any?(reasons, &(&1.tag not in [:state, :place]))

  @doc "Is the player prevented for good by who they are (faction, race, class) and nothing else?"
  @spec identity_only?([reason()]) :: boolean()
  def identity_only?(reasons), do: reasons != [] and Enum.all?(reasons, &(&1.tag == :identity))

  defp state_reasons(nil, _info), do: []

  defp state_reasons(%{state: state}, _info) when state in [@accepted, @achieved],
    do: [reason(:state, "you already have this quest")]

  defp state_reasons(%{state: @completed} = quest, info) do
    if not Info.take_again?(info) do
      [reason(:state, "you have already finished it")]
    else
      case quest.reset do
        %DateTime{} = reset ->
          if DateTime.compare(reset, DateTime.utc_now()) == :gt,
            do: [reason(:wait, "you can do it again later (about #{Calendar.strftime(reset, "%b %-d, %H:%M")} UTC)")],
            else: []

        _ ->
          []
      end
    end
  end

  defp state_reasons(_, _info), do: []

  defp live_event(info) do
    if LiveEventGivers.offerable?(info.id) do
      []
    else
      %{name: name} = info.id |> LiveEventGivers.event_of() |> LiveEvents.get()

      [
        reason(
          nil,
          "it is offered only while its event (#{name}) is running, and it is not running now"
        )
      ]
    end
  end

  # `QuestLog.accept/3` refuses it: a rotating daily or a story quest that has no end here (`Quest.UnservedDailies`).
  defp not_served(info) do
    if UnservedDailies.unserved?(info.id) or UnservedDailies.unserved_story?(info.id),
      do: [reason(nil, "it is not offered yet: it cannot be completed on this server")],
      else: []
  end

  defp work_order(info) do
    case WorkOrders.refusal(info) do
      nil ->
        []

      :work_order_unlearnable ->
        [
          reason(
            nil,
            "this work order is not offered yet: nobody can learn to craft the items it asks for"
          )
        ]

      _ ->
        [
          reason(
            nil,
            "this work order is not offered yet: we do not know which items it asks for"
          )
        ]
    end
  end

  defp uncounted_step(info) do
    if UncountedSteps.offered?(info),
      do: [],
      else: [reason(nil, "it is not offered yet: one of its steps cannot be done on this server")]
  end

  # One the player failed can be started again (`QuestLog.accept/3`).
  defp hand_in_missing(%{state: @botched}, _info), do: []

  defp hand_in_missing(_quest, info) do
    if TaskHandIn.offered?(info),
      do: [],
      else: [
        reason(nil, "it is not offered yet: there is nobody on this server to hand it in to")
      ]
  end

  defp identity(info, character) do
    faction = Map.get(character, :faction_id)

    faction_reason =
      case Info.field(info, :questPlayerFactionEnum) do
        0 when faction != @exile -> [reason(:identity, "Exile only")]
        1 when faction != @dominion -> [reason(:identity, "Dominion only")]
        _ -> []
      end

    race = Info.field(info, :preq_race)
    class = Info.field(info, :preq_class)

    race_reason = if race != 0 and Map.get(character, :race) != race, do: [reason(:identity, "#{Prereq.race_name(race)} only")], else: []
    class_reason = if class != 0 and Map.get(character, :class) != class, do: [reason(:identity, "#{Prereq.class_name(class)} only")], else: []

    faction_reason ++ race_reason ++ class_reason
  end

  defp level(info, snap) do
    need = Info.field(info, :preq_level)
    have = snap.level || Map.get(snap.character, :level) || 1
    if have < need, do: [reason(nil, "needs level #{need} (you are level #{have})")], else: []
  end

  # Quest2 preq_flags 2: the level or the previous quests suffice (`QuestLog.level_or_previous_quests?/1`).
  defp level_and_previous(log, info, snap) do
    level = level(info, snap)
    previous = previous(log, info)

    cond do
      not QuestLog.level_or_previous_quests?(info) -> level ++ previous
      level == [] or previous == [] -> []
      true -> [reason(nil, Enum.map_join(level, & &1.text) <> ", or " <> Enum.map_join(previous, " and ", & &1.text))]
    end
  end

  defp previous(_log, %Info{prerequisite_quests: []}), do: []

  defp previous(log, info) do
    pending = Enum.reject(info.prerequisite_quests, &(QuestLog.quest_state(log, &1) == @completed))
    any? = (Info.field(info, :preq_flags) &&& 1) != 0

    cond do
      pending == [] -> []
      any? and length(pending) < length(info.prerequisite_quests) -> []
      any? -> [reason(nil, "finish one of these first: " <> Enum.map_join(pending, ", ", &quote_title/1))]
      true -> for id <- pending, do: reason(nil, "finish #{quote_title(id)} first" <> in_progress_note(log, id))
    end
  end

  defp in_progress_note(log, id) do
    case QuestLog.quest_state(log, id) do
      s when s in [@accepted, @achieved] -> " (you have it, but have not handed it in)"
      _ -> ""
    end
  end

  defp exclusions(log, info) do
    for other <- QuestLog.shut_out_by(log, info), other != info.id do
      reason(nil, excluded_by(other, QuestLog.quest_state(log, other), WorkOrders.order?(info)))
    end
  end

  # A work order excludes the same order of another town, under the same title and for the day only.
  defp excluded_by(_other, @completed, true),
    do:
      "you did this order in another town today; you can take it again after the daily reset (10:00 UTC)"

  defp excluded_by(_other, _state, true), do: "you have this order from another town already"

  defp excluded_by(other, _state, false),
    do: "you took #{quote_title(other)} instead, and the two exclude each other"

  defp prerequisite(info, snap) do
    case Info.field(info, :prerequisiteId) do
      0 -> []
      id -> Prereq.explain(id, snap.unit) |> Enum.map(&Map.put(&1, :tag, nil))
    end
  end

  defp log_full(log, info) do
    max = QuestLog.max_active()

    if not Info.contract?(info) and QuestLog.counted_active(log) >= max,
      do: [reason(nil, "your quest log is full (#{max} quests); abandon one first")],
      else: []
  end

  defp server_meets?(log, info, snap) do
    character = snap.character

    QuestLog.meets_prerequisites?(log, info, %{
      faction: Map.get(character, :faction_id),
      race: Map.get(character, :race),
      class: Map.get(character, :class),
      level: snap.level || Map.get(character, :level) || 1,
      meets_prerequisite: &Prerequisite.met?(&1, snap.unit)
    })
  end

  # -- handing in --------------------------------------------------------------------------

  @doc """
  Why the quest in the log cannot be handed in now. `{:ok, result}`: `result`
  `:handed_in` (already done), `{:ready, receivers}` (nothing is wrong; `receivers` names where),
  `{:objectives, [text]}` (what is still to do), `{:far, receivers}` (done, but the receiver is
  not nearby), `:communicator` (done, and handed in from the communicator, not to a person) or `:nobody` (done, and
  nobody on this server takes it: a quest from before `Quest.TaskHandIn` or `Quest.UnservedDailies` refused it);
  `:error` when the player has no such quest.
  """
  @spec hand_in(non_neg_integer(), map()) ::
          {:ok,
           :handed_in
           | :nobody
           | :communicator
           | {:ready, [String.t()]}
           | {:objectives, [String.t()]}
           | {:far, [String.t()]}}
          | :error
  def hand_in(quest_id, snap) do
    with %{state: state} = quest <- Map.get(snap.log.quests, quest_id),
         {:ok, info} <- Info.get(quest_id) do
      receivers = Relations.receivers(quest_id)
      near = Enum.filter(receivers, &(&1 in snap.visible))

      case state do
        @completed ->
          {:ok, :handed_in}

        @achieved ->
          cond do
            Info.auto_complete?(info) or near != [] ->
              {:ok, {:ready, names(if near == [], do: receivers, else: near)}}

            nobody_takes?(info) ->
              {:ok, :nobody}

            receivers == [] and by_communicator?(info) ->
              {:ok, :communicator}

            true ->
              {:ok, {:far, names(receivers)}}
          end

        _ ->
          {:ok, {:objectives, unfinished(quest, info)}}
      end
    else
      _ -> :error
    end
  end

  # The two rules that refuse a quest because nobody would take it back.
  defp nobody_takes?(info) do
    not TaskHandIn.offered?(info) or
      match?({:no_receiver, _}, Map.get(UnservedDailies.all(), info.id))
  end

  defp by_communicator?(info), do: Info.communicator_received?(info) or Info.call_turn_in?(info)

  @doc """
  The objectives still to do: `["Kill 3 Yetis (1 of 3)"]`. A hidden one, whose text is a note of the developers, is named
  only when nothing the player sees is left.
  """
  @spec unfinished(map(), Info.t()) :: [String.t()]
  def unfinished(quest, info) do
    open =
      for {o, i} <- Enum.with_index(info.objectives),
          progress = Enum.at(quest.objectives, i, 0),
          progress < Info.max_progress(o) and not Info.optional?(o) and not Info.undriven?(o),
          do: {o, i, progress}

    shown = Enum.reject(open, fn {o, _, _} -> Info.hidden?(o) end)

    for {o, i, progress} <- if(shown == [], do: open, else: shown) do
      max = Info.max_progress(o)
      text = Context.objective_text(WorkOrders.shown_row(o, quest))
      text = if text, do: Hidden.plain(text), else: "Objective #{i + 1}"
      text = if(max > 1 and max < 1000, do: "#{text} (#{progress} of #{max})", else: text)
      text <> emote_hint(o, text)
    end
  end

  # A step done with an emote names its command, unless its text already does ("Perform a /kneel ...").
  defp emote_hint(objective, text) do
    case ObjectiveRules.emote_command(objective) do
      nil -> ""
      command -> if String.contains?(String.downcase(text), "/" <> command), do: "", else: " (type /#{command} at them)"
    end
  end

  # -- helpers -----------------------------------------------------------------------------

  @doc "A quest's title in quotes, or `a quest`."
  @spec quote_title(non_neg_integer()) :: String.t()
  def quote_title(quest_id) do
    case Context.quest_title(quest_id) do
      nil -> "a quest"
      title -> "'#{title}'"
    end
  end

  defp names(creature_ids) do
    creature_ids
    |> Enum.map(fn id ->
      case BezgelorData.get_creature_with_name(id) do
        {:ok, %{name: name}} when name != "" -> name
        _ -> nil
      end
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.take(3)
  end

  defp reason(tag, text), do: %{kind: :known, tag: tag, text: text}
end
