defmodule BezgelorWorld.Group.QuestShare do
  @moduledoc """
  Quest sharing (ClientQuestShare / ClientQuestShareResult), run by the zone
  instance that owns the quest logs. NexusForever's QuestManager.QuestShare
  checks the quest (`Quest.CanShare`: Quest2 `questShareEnum` non-zero, state
  Accepted, Achieved or Completed) and stops at a TODO; the rest is designed:

    * Recipients: the sharer's group members in the same zone instance; not
      grouped, the sharer's target if it is a player (NexusForever looks at the
      target). Players who already have the quest active or completed are
      skipped.
    * Each recipient gets ServerQuestShared (sharer unit, quest), which opens
      the client's "X wants to share Y" dialog (QuestLog `Dialog_QuestShare`).
    * The offer is remembered (5 minutes); ClientQuestShareResult accepting it
      accepts the quest like a quest giver would, except that no quest giver
      needs to be in sight (`:shared` in the accept checks). Prerequisites
      (level, faction, earlier quests) still apply.

  The sharer is told how it went with ServerQuestShareResult (audience 1, the
  sharer's table). The results and their texts are the client's (handler
  0x140603610, the tables it fills at 0x14079f070); which result is sent when is
  designed:

    * 26 "$1n was offered the quest $2n.": for each player offered it.
    * 23 "$1n is currently on this quest." / 24 "$1n has completed this quest.":
      for a group member who has it active or has completed it.
    * 20 "You must be in a group to share quests.": not grouped and no player
      targeted.
    * 25 "The quest $2n cannot be shared.": the quest is the sharer's but its
      `questShareEnum` is 0, it belongs to a live event that is off
      (`BezgelorWorld.Quest.LiveEventGivers`), it is withdrawn (`shareable?/1`: nobody could accept it), or it is
      no longer handed out (`Quest.UncountedSteps`).
    * 28 "$1n accepts your quest." / 27 "$1n rejects your quest.": the answer,
      28 only once the quest is in the recipient's log.

  The packet names the friend by its unit, and the client only knows the units in view: for any other it puts the
  sharer's own name in the line. A friend who is out of view (`Zone.PlayerViews`) is named in a System chat line
  instead, with the client's own text and the friend's name (`told/5`, #3714).

  Not sent yet (each needs the accept checks run for the recipient at share time):
  3 (level), 7/8/11/12 (prerequisites), 30 (quest log full), 19 (waiting to
  accept another quest), 31 (too far away), nor anything to the recipient
  (audience 2).

  Offers live in the zone state under `:quest_shares`
  (`%{recipient_guid => %{quest_id => {sharer_guid, expires_ms}}}`).
  """

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerQuestShared, ServerQuestShareResult}
  alias BezgelorWorld.Group.Manager

  alias BezgelorWorld.Quest.{
    Info,
    LiveEventGivers,
    QuestLog,
    TaskHandIn,
    UncountedSteps,
    UnservedDailies
  }

  alias BezgelorWorld.Zone.PlayerViews

  @offer_ms 5 * 60 * 1000

  # ServerQuestShareResult audience: the sharer's result table.
  @sharer 1

  # ServerQuestShareResult results (the client's ids, see the moduledoc).
  @not_grouped 20
  @on_quest 23
  @completed 24
  @cannot_share 25
  @offered 26
  @rejected 27
  @accepted 28

  # The texts of the results that name the friend (the client's sharer table, 0x14079f070), for a friend its client
  # does not have.
  @texts %{
    @on_quest => 99_851,
    @completed => 99_854,
    @offered => 99_905,
    @rejected => 99_890,
    @accepted => 99_849
  }

  @doc "The result ids sent, by name (tests and diagnostics)."
  def results do
    %{
      not_grouped: @not_grouped,
      on_quest: @on_quest,
      completed: @completed,
      cannot_share: @cannot_share,
      offered: @offered,
      rejected: @rejected,
      accepted: @accepted
    }
  end

  @doc """
  A player shares `quest_id`. Returns the new zone state and the
  `{player_guid, packet}` list to send (offers to the recipients, results to the sharer).
  """
  def share(state, guid, quest_id, now_ms) do
    with %{quests: %QuestLog{} = log} = info <- state.player_info[guid],
         true <- QuestLog.quest_state(log, quest_id) in [1, 2, 3] do
      if shareable?(quest_id) do
        case recipients(state, guid, info) do
          :not_grouped -> {state, [{guid, result(quest_id, @not_grouped, 0)}]}
          players -> offer(state, guid, quest_id, players, now_ms)
        end
      else
        {state, [{guid, result(quest_id, @cannot_share, 0)}]}
      end
    else
      _ -> {state, []}
    end
  end

  defp offer(state, guid, quest_id, players, now_ms) do
    {recipients, skipped} =
      Enum.split_with(players, &(holds(state, &1, quest_id) == :no))

    shares =
      Enum.reduce(recipients, Map.get(state, :quest_shares, %{}), fn recipient, shares ->
        Map.update(
          shares,
          recipient,
          %{quest_id => {guid, now_ms + @offer_ms}},
          &Map.put(&1, quest_id, {guid, now_ms + @offer_ms})
        )
      end)

    offers = %ServerQuestShared{sharer_unit_id: guid, quest_id: quest_id}

    told =
      for player <- skipped, held = holds(state, player, quest_id), held != :unknown do
        told(state, guid, quest_id, if(held == :active, do: @on_quest, else: @completed), player)
      end

    out =
      Enum.flat_map(recipients, &[{&1, offers}, told(state, guid, quest_id, @offered, &1)]) ++
        told

    {Map.put(state, :quest_shares, shares), out}
  end

  @doc """
  A player answered a share. `{:accept, quest_id, sharer, state}` when it accepted a
  standing offer (the zone then accepts that quest and calls `accepted/4`),
  `{:reject, quest_id, sharer, state}` when it declined one, otherwise `{:ignore, state}`
  (no offer, or it ran out).

  The real client sends QuestId 0 in ClientQuestShareResult (captured
  2026-12-06: accept `0080`, decline `0000`, after a ServerQuestShared for
  quest 4847), so quest 0 answers the player's latest offer.
  """
  def answer(state, guid, quest_id, accept?, now_ms) do
    shares = Map.get(state, :quest_shares, %{})
    offers = Map.get(shares, guid, %{})

    quest_id =
      if quest_id == 0 and offers != %{},
        do: offers |> Enum.max_by(fn {_id, {_sharer, expires}} -> expires end) |> elem(0),
        else: quest_id

    case offers[quest_id] do
      {sharer, expires} ->
        offers = Map.delete(offers, quest_id)

        shares =
          if offers == %{}, do: Map.delete(shares, guid), else: Map.put(shares, guid, offers)

        state = Map.put(state, :quest_shares, shares)

        cond do
          expires <= now_ms -> {:ignore, state}
          accept? -> {:accept, quest_id, sharer, state}
          true -> {:reject, quest_id, sharer, state}
        end

      nil ->
        {:ignore, state}
    end
  end

  @doc """
  After an accepted share: what to tell the sharer. 28 once the quest is in the
  recipient's log (a failed accept already told the recipient why), nothing otherwise.
  """
  def accepted(state, sharer, guid, quest_id) do
    if holds(state, guid, quest_id) == :active,
      do: [told(state, sharer, quest_id, @accepted, guid)],
      else: []
  end

  @doc "After a declined share: 27 to the sharer."
  def rejected(state, sharer, guid, quest_id),
    do: [told(state, sharer, quest_id, @rejected, guid)]

  @doc """
  Quest.CanShare: shareable quest (questShareEnum, and its live event on if it has one) the player has
  accepted, achieved or completed.
  """
  def can_share?(log, quest_id),
    do: QuestLog.quest_state(log, quest_id) in [1, 2, 3] and shareable?(quest_id)

  # Not a quest nobody takes in (`Info.unreceived?/1`, "Torine Battlecall" 6558 alone): it is withdrawn, its giver
  # not placed, and a shared quest needs no giver, so a player who still holds it could pass it on (#3001). Nor a task
  # or a quest that is not handed out any more (`Quest.TaskHandIn`, `Quest.UnservedDailies`): the other player's
  # accept would be refused.
  defp shareable?(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} ->
        Info.field(info, :questShareEnum) != 0 and LiveEventGivers.offerable?(quest_id) and
          not Info.unreceived?(info) and TaskHandIn.offered?(info) and
          UncountedSteps.offered?(info) and
          not UnservedDailies.unserved?(quest_id) and
          not UnservedDailies.unserved_story?(quest_id)

      _ -> false
    end
  end

  # What the sharer is told about `friend`: the client's result packet when its client has the friend, else the same
  # line with the friend's name in it.
  defp told(state, sharer, quest_id, result, friend) do
    with false <- in_view?(state, sharer, friend),
         %{character: %{name: name}} when is_binary(name) <- state.player_info[friend],
         text when is_binary(text) <- BezgelorData.text_or_nil(@texts[result]) do
      {sharer, ServerChat.system(line(text, name, quest_id))}
    else
      _ -> {sharer, result(quest_id, result, friend)}
    end
  end

  defp line(text, name, quest_id) do
    title =
      case BezgelorData.get_quest_with_title(quest_id) do
        {:ok, %{title: title}} -> title
        _ -> ""
      end

    text |> String.replace("$1n", name) |> String.replace("$2n", title)
  end

  # With the view range off, every client has every player of the zone.
  defp in_view?(state, sharer, friend) do
    PlayerViews.settings() == nil or
      MapSet.member?(PlayerViews.seen(Map.get(state, :player_views, %{}), sharer), friend)
  end

  defp result(quest_id, result, unit_id),
    do: %ServerQuestShareResult{
      quest_id: quest_id,
      audience: @sharer,
      result: result,
      unit_id: unit_id
    }

  # The group members in this zone instance; not grouped, the targeted player, or :not_grouped.
  defp recipients(state, guid, info) do
    case info.character do
      %{id: cid} when is_integer(cid) ->
        case Manager.members(cid) do
          [] ->
            target = info[:target]

            if is_integer(target) and target != guid and Map.has_key?(state.player_info, target),
              do: [target],
              else: :not_grouped

          members ->
            for member <- members,
                member != cid,
                member_guid = EntityId.player(member),
                Map.has_key?(state.player_info, member_guid),
                do: member_guid
        end

      _ ->
        []
    end
  end

  # Whether a player has the quest: :active (also one that is set aside, `QuestLog.set_aside/2`), :completed, :no, or
  # :unknown (no quest log, or it could not be read).
  defp holds(state, guid, quest_id) do
    case state.player_info[guid] do
      %{quests: %QuestLog{} = log} ->
        case QuestLog.known_state(log, quest_id) do
          quest_state when quest_state in [1, 2] -> :active
          3 -> :completed
          _ -> if QuestLog.loaded?(log, quest_id), do: :no, else: :unknown
        end

      _ ->
        :unknown
    end
  end
end
