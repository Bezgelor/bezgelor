defmodule BezgelorWorld.Why.QuestRefusal do
  @moduledoc """
  What the player is told when the server refuses a quest accept or turn-in (`BezgelorWorld.Zone.PlayerQuests`).

  The server used to send nothing: the client shows no error for these, so a refused quest looked
  like a broken giver. `text/4` gives one plain sentence per refusal reason that `BezgelorWorld.Quest.QuestLog`
  `accept/3` and `complete/5` can return, plus the bags-full refusal of a turn-in or accept. The
  objective and prerequisite wording is that of `/c why` (`BezgelorWorld.Why.Quest`), so the two agree.

  `log_line/4` is the server log line for the same refusal: `[Quest]` tag, operation, quest id and the
  reason atom, in a fixed order so that a report can grep it.

  Pure: the zone builds the snapshot (`snap`, see `BezgelorWorld.Why.Quest`: `log`, `character`, `level`,
  `unit`, `visible`).
  """

  alias BezgelorWorld.Quest.Info
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.{Hidden, Item}
  alias BezgelorWorld.Why.Quest, as: WhyQuest

  @type op :: :accept | :complete | :finish
  @type snap :: map()

  @doc "The sentence for a refusal of `op` (`:accept`, `:complete`, `:finish`) for `reason`."
  @spec text(op(), term(), non_neg_integer(), snap()) :: String.t()
  def text(op, reason, quest_id, snap)

  # -- both ways into the log ----------------------------------------------------------------

  def text(_op, :invalid_quest, _quest_id, _snap), do: "The game has no quest with that number."

  def text(_op, :not_loaded, _quest_id, _snap),
    do:
      "Your saved progress on this quest could not be loaded. " <>
        "It is kept as it is, and the quest is back in your log once it is repaired."

  def text(_op, :inventory_full, _quest_id, _snap),
    do: "Your bags are full. Free a slot for each item the quest gives, then try again."

  # -- taking a quest ------------------------------------------------------------------------

  def text(:accept, :already_in_progress, _quest_id, _snap), do: "You already have this quest."

  def text(:accept, :work_order_unknown, _quest_id, _snap),
    do: "This work order cannot be offered yet: we do not know which items it asks for."

  def text(:accept, :work_order_unlearnable, _quest_id, _snap),
    do: "This work order cannot be offered yet: nobody can learn to craft the items it asks for."

  def text(:accept, :step_not_counted, _quest_id, _snap),
    do: "This quest is not offered yet: one of its steps cannot be done on this server."

  def text(:accept, :no_hand_in, _quest_id, _snap),
    do: "This quest is not offered yet: there is nobody on this server to hand it in to."

  def text(:accept, :already_completed, _quest_id, _snap),
    do: "You have already finished this quest."

  def text(:accept, :not_offered_today, _quest_id, _snap),
    do: "This quest is not offered today. The holiday's dailies change every day."

  def text(:accept, :periodic_limit, _quest_id, _snap),
    do: "You have already taken all the quests of this group you may take before it resets."

  def text(:accept, :not_reset, quest_id, snap) do
    case snap.log.quests |> Map.get(quest_id, %{}) |> Map.get(:reset) do
      %DateTime{} = reset -> "You can take this quest again after #{when_text(reset)} UTC."
      _ -> "You can take this quest again later."
    end
  end

  def text(:accept, :invalid_item, _quest_id, _snap),
    do: "The item you used does not start this quest."

  def text(:accept, :no_quest_giver, _quest_id, _snap),
    do: "The quest giver is not nearby. Move closer to them and try again."

  def text(:accept, :no_call, _quest_id, _snap),
    do: "This quest comes by a communicator call, and that call is not open to you right now."

  def text(op, :no_contract_board, _quest_id, _snap) when op in [:accept, :complete],
    do: "Contracts are taken and handed in at a Contract Board. Move closer to one and try again."

  def text(:accept, :contract_not_counted, _quest_id, _snap),
    do: "This contract cannot be completed on this server yet. Please choose another one."

  def text(:accept, :too_many_contracts, _quest_id, _snap),
    do: "You already have as many contracts as you can hold. Finish or abandon one first."

  def text(:accept, :daily_not_served, _quest_id, _snap),
    do: "This daily quest cannot be completed on this server yet. Please choose another one."

  def text(:accept, :quest_not_served, _quest_id, _snap),
    do: "This quest cannot be completed on this server yet, so it is not offered."

  def text(:accept, :prerequisites, quest_id, snap), do: prerequisites_text(quest_id, snap)

  def text(:accept, :event_closed, _quest_id, _snap),
    do: "This quest is not available right now: its event is closed."

  # -- handing a quest in --------------------------------------------------------------------

  def text(:complete, :not_found, quest_id, snap) do
    case snap.log.quests |> Map.get(quest_id, %{}) |> Map.get(:state) do
      3 -> "You have already finished this quest."
      _ -> "You do not have this quest in progress."
    end
  end

  def text(:complete, :not_achieved, quest_id, snap) do
    case WhyQuest.hand_in(quest_id, snap) do
      {:ok, {:objectives, [_ | _] = todo}} ->
        "This quest is not finished yet. Still to do: #{Enum.join(todo, "; ")}."

      _ ->
        "This quest is not finished yet."
    end
  end

  # The log has the order as `QuestLog.recount_order/3` left it: Accepted, with the count in the bags.
  def text(:complete, :work_order_items, quest_id, snap) do
    with %{objectives: [held | _]} = quest <- Map.get(snap.log.quests, quest_id),
         {:ok, info} <- Info.get(quest_id),
         [{item, count} | _] <- WorkOrders.hand_in(info, quest) do
      "This work order takes #{count} of #{Item.name(item) || "the item it names"} from your bags, and you " <>
        "have #{min(held, count)}. Get the rest, then hand it in."
    else
      _ -> "The items this work order asks for are not in your bags."
    end
  end

  def text(:complete, :no_communicator, quest_id, snap) do
    case WhyQuest.hand_in(quest_id, snap) do
      {:ok, :nobody} -> nobody_text()
      _ -> "This quest cannot be handed in by communicator. Hand it in to its receiver."
    end
  end

  def text(:complete, :no_quest_receiver, quest_id, snap) do
    case WhyQuest.hand_in(quest_id, snap) do
      {:ok, {:far, [_ | _] = names}} ->
        "The receiver of this quest is not nearby. Go to #{Enum.join(names, " or ")} to hand it in."

      {:ok, :nobody} ->
        nobody_text()

      {:ok, :communicator} ->
        "This quest is handed in from your communicator."

      _ ->
        "The receiver of this quest is not nearby. Go to them to hand it in."
    end
  end

  def text(:complete, :invalid_reward, _quest_id, _snap),
    do: "That reward is not one this quest offers."

  # A turn-in can also start the quest (an auto-complete quest is taken first), so the taking reasons apply.
  def text(:finish, reason, quest_id, snap), do: text(:complete, reason, quest_id, snap)

  def text(:complete, reason, quest_id, snap)
      when reason in [
             :already_in_progress,
             :already_completed,
             :not_reset,
             :daily_not_served,
             :step_not_counted,
             :quest_not_served,
             :no_hand_in,
             :invalid_item,
             :no_quest_giver,
             :no_call,
             :not_offered_today,
             :periodic_limit,
             :prerequisites
           ],
      do: text(:accept, reason, quest_id, snap)

  def text(_op, _reason, _quest_id, _snap),
    do: "The game did not accept this. Type /c why quest <quest id> for details."

  @doc """
  The server log line for a refusal: `[Quest] refused op=accept|turn_in quest=<id> reason=<reason> character=<id>`.
  `character_id` may be nil.
  """
  @spec log_line(op(), non_neg_integer(), term(), term()) :: String.t()
  def log_line(op, quest_id, reason, character_id) do
    "[Quest] refused op=#{op_name(op)} quest=#{quest_id} reason=#{reason_name(reason)} character=#{character_id || "none"}"
  end

  @doc "The name of an operation in the log line and the event: `accept` or `turn_in`."
  @spec op_name(op()) :: String.t()
  def op_name(:accept), do: "accept"
  def op_name(_), do: "turn_in"

  @doc "The reason atom as it is written in the log line."
  @spec reason_name(term()) :: String.t()
  def reason_name(reason) when is_atom(reason), do: Atom.to_string(reason)
  def reason_name(reason), do: inspect(reason)

  # The prerequisites the player does not meet, in `/c why` words. The log-full check is one of them.
  defp prerequisites_text(quest_id, snap) do
    case WhyQuest.blockers(quest_id, snap) do
      {:ok, reasons} ->
        case for(%{tag: tag, text: text} when tag != :state <- reasons, do: Hidden.plain(text)) do
          [] ->
            "You do not meet the requirements for this quest. Type /c why quest #{quest_id} for details."

          texts ->
            "You cannot take this quest yet: " <> Enum.join(texts, "; ") <> "."
        end

      :error ->
        "You do not meet the requirements for this quest."
    end
  end

  defp nobody_text,
    do: "There is nobody on this server to hand this quest in to. You can abandon it."

  defp when_text(%DateTime{} = reset), do: Calendar.strftime(reset, "%b %-d, %H:%M")
end
