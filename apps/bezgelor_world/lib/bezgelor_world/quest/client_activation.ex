defmodule BezgelorWorld.Quest.ClientActivation do
  @moduledoc """
  Whether the client lets a player talk to a creature for a quest: the quest
  side of the client's own rule, so the server and the tests know which talks a
  real player can start.

  A right-click (or the interact key) on a unit runs FUN_14039d2c0: it takes the
  unit's chosen activation (unit+0x1908, picked by FUN_14047a060 from the 0x66
  activation entries at unit+0x1910, filled by FUN_140479560) and returns
  0x80004005, sending nothing, when that activation is not active or has no
  handler (the static table at 0x140c48150, 0x48 bytes per type, handler at
  +0x40). A unit in combat, or with unit+0x1e4 set, gets "Busy", which has no
  handler. The quest activations with a handler, all opening the dialog
  (FUN_14039d5d0, ClientEntityInteract type 0x25, the dialog range 6.0 at
  0x140c48160 + 0x25 * 0x48), come from:

    * the creature's Creature2 `questIdGiven`: a quest in the player's log as
      Accepted or Achieved ("QuestGiving"), or one the player may take
      ("QuestNew"); a given quest the player can't take yet is
      "QuestNewSoon", an overhead icon with no handler (FUN_1405a8d40),
      and one with Quest2 flag 0x400 that no call has offered yet
      (`Info.needs_mention?/1`) shows nothing at all;
    * its Creature2 `questIdReceive`: a quest in the log as Accepted or
      Achieved (FUN_1405a8d40);
    * an unfinished TalkTo (3) objective naming the creature, or a
      TalkToTargetGroup (18) naming a group it is in (FUN_1405fc800 ->
      FUN_140553110).

  An unfinished ActivateEntity2 (9) objective naming it gives "Interact"
  (FUN_1405fc900 -> FUN_140553230), whose handler sends ClientActivateUnit.

  Not on the server's path (dead code as far as a player goes): nothing in `lib/` calls `dialog/3`,
  `dialog?/3` or `interact/2`. A player accepts a daily through ClientQuestAccept, which goes to
  `QuestLog.accept/3` (`Zone.Instance.quest_accept` -> `Zone.PlayerQuests.accept/5`); that refuses a
  rotation daily the day does not offer (`:not_offered_today`), an unserved one (`:daily_not_served`, `:quest_not_served`),
  and any quest with a step that nothing counts (`:step_not_counted`).
  The client shows its own dialog from its own draw, so this module is the server's model for tests only.
  A SucceedCSI (12) objective gives nothing to use: it only marks the unit as a
  quest target (FUN_1405a92c0 -> FUN_140550c50, objectives with flag 0x80),
  and that activation has no handler; the CSI comes from the unit's activate
  spell. So a SucceedCSI objective on an NPC with no activate spell (the NPE
  guides) can't be done by the client.

  "May take" is read here as: not in the log (or Mentioned, Botched or
  Ignored; a flag-0x400 quest only so), every prerequisite quest completed, and
  none of its exclusive alternatives in the log (`Info.exclusions/1`: Quest2
  `questIdExclusionPreq0`-`2`, which `QuestLog.shut_out_by/3` refuses the accept
  for). The client's own check (FUN_140552550) also reads level, faction,
  race and class; the NPE and the quest chains the tests use don't depend on
  those.
  """

  alias BezgelorData.Store

  alias BezgelorWorld.Quest.{
    HolidayDailies,
    Info,
    LiveEventGivers,
    Relations,
    UncountedSteps,
    UnservedDailies
  }

  @accepted 1
  @achieved 2
  @completed 3
  # Botched, Mentioned, Ignored: the inactive quests the server keeps
  @inactive [4, 5, 7]
  # The states of an exclusive alternative that shut a quest out (an abandoned one doesn't;
  # `QuestLog.shut_out_by/3` reads the same three).
  @excluded_states [@accepted, @achieved, @completed]
  # QuestObjectiveType
  @talk_to 3
  @activate_entity2 9
  @talk_to_target_group 18

  @receiver_keys for i <- 0..24,
                     do: :"questIdReceive#{String.pad_leading(Integer.to_string(i), 2, "0")}"

  @type quests :: %{non_neg_integer() => {non_neg_integer(), [non_neg_integer()]}}

  @doc """
  The reasons the client gives this player a dialog on the creature, as
  `{:gives | :new | :receives | :talk_to, quest_id}`; empty when a right-click
  on it sends nothing for its quests. `quests` is the player's quest log,
  `%{quest_id => {state, progress}}` (states 1 Accepted, 2 Achieved, 3
  Completed). A rotating daily the day's draw does not offer, and an unserved one (`UnservedDailies`, which
  the accept refuses), is not offered.
  """
  @spec dialog(non_neg_integer(), quests()) :: [{atom(), non_neg_integer()}]
  def dialog(creature_id, quests) do
    gives =
      for q <- Relations.given_by(creature_id),
          reason = give_reason(q, quests),
          do: {reason, q}

    receives =
      for q <- received_by(creature_id),
          state(quests, q) in [@accepted, @achieved],
          do: {:receives, q}

    gives ++
      receives ++ objectives(creature_id, quests, [@talk_to, @talk_to_target_group], :talk_to)
  end

  @doc "Whether a right-click on the creature opens its dialog for this player."
  @spec dialog?(non_neg_integer(), quests()) :: boolean()
  def dialog?(creature_id, quests), do: dialog(creature_id, quests) != []

  @doc """
  The unfinished ActivateEntity2 (9) objectives naming the creature: the
  client's "Interact" activation, used with ClientActivateUnit.
  """
  @spec interact(non_neg_integer(), quests()) :: [{:activate, non_neg_integer()}]
  def interact(creature_id, quests),
    do: objectives(creature_id, quests, [@activate_entity2], :activate)

  defp give_reason(quest_id, quests) do
    case state(quests, quest_id) do
      s when s in [@accepted, @achieved] -> :gives
      s when s in [nil | @inactive] -> if may_take?(quest_id, s, quests), do: :new
      _ -> nil
    end
  end

  # A quest with Quest2 flag 0x400 needs a call's offer first (`Info.needs_mention?/1`): the client
  # offers it only from its map of inactive quests (Botched, Mentioned, Ignored here). A quest one of
  # whose exclusive alternatives the player has taken or done is not one to offer either
  # (`Info.exclusions/1`, the columns `QuestLog.shut_out_by/3` refuses the accept for). A holiday
  # daily is offered only on a day its set's rotation draws it, and only while the event is on
  # (`BezgelorWorld.Quest.HolidayDailies`); the side is not read here, as the client's faction
  # check is not either, and the accept refuses the other side's quest anyway.
  defp may_take?(quest_id, state, quests) do
    case Info.get(quest_id) do
      {:ok, info} ->
        (state != nil or not Info.needs_mention?(info)) and
          LiveEventGivers.offerable?(quest_id) and
          Enum.all?(info.prerequisite_quests, &(state(quests, &1) == @completed)) and
          not Enum.any?(Info.exclusions(info), &(state(quests, &1) in @excluded_states)) and
          HolidayDailies.offered?(quest_id, BezgelorCore.WallClock.now()) and
          not UnservedDailies.unserved?(quest_id) and
          not UnservedDailies.unserved_story?(quest_id) and
          UncountedSteps.offered?(info)

      _ ->
        false
    end
  end

  # Quest-log entries whose unfinished objective of one of `types` names the
  # creature (TalkToTargetGroup: a group the creature is in).
  defp objectives(creature_id, quests, types, tag) do
    groups = Relations.target_groups(creature_id)

    for {quest_id, {@accepted, progress}} <- quests,
        {:ok, info} <- [Info.get(quest_id)],
        {o, i} <- Enum.with_index(info.objectives),
        o.type in types,
        names?(o, creature_id, groups),
        Enum.at(progress, i, 0) < Info.max_progress(o),
        uniq: true,
        do: {tag, quest_id}
  end

  defp names?(%{type: @talk_to_target_group, data: group}, _creature_id, groups),
    do: group in groups

  defp names?(%{data: data}, creature_id, _groups), do: data == creature_id

  defp received_by(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        for key <- @receiver_keys, (id = Map.get(creature, key)) not in [nil, 0], do: id

      _ ->
        []
    end
  end

  defp state(quests, quest_id) do
    case Map.get(quests, quest_id) do
      {state, _} -> state
      nil -> nil
    end
  end
end
