defmodule BezgelorWorld.Progress.Commands do
  @moduledoc """
  The GM chat commands for achievements, titles and reputation (NexusForever
  `TitleCommandCategory` / `AchievementCommandCategory` / `ReputationCommandCategory`;
  `ClientChatHandler` checks the permission and sends the reply):

      /c achievement grant <id> | revoke <id> | progress <id> <n> | info | list
      /c title add <id> | revoke <id> | set <id> | clear | all | none | list
      /c reputation add <factionId> <amount> | set <factionId> <amount> | reset <factionId> | list

  Each returns the text for the reply (one chat line).
  """

  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, Reputation, Titles}

  @spec run(String.t(), [String.t()], integer() | nil) :: String.t()
  def run(_category, _args, nil), do: "No character."

  def run("achievement", ["grant", id], cid), do: with_int(id, "achievement", &result(Progress.command(cid, {:grant_achievement, &1}), "Granted achievement #{&1}."))
  def run("achievement", ["revoke", id], cid), do: with_int(id, "achievement", &result(Progress.command(cid, {:revoke_achievement, &1}), "Revoked achievement #{&1}."))

  def run("achievement", ["progress", id, n], cid) do
    with {a, ""} <- Integer.parse(id), {count, ""} <- Integer.parse(n) do
      result(Progress.command(cid, {:set_achievement_progress, a, count}), "Achievement #{a} progress set to #{count}.")
    else
      _ -> achievement_usage()
    end
  end

  def run("achievement", ["info"], cid), do: achievement_info(cid)
  def run("achievement", ["list"], cid), do: achievement_info(cid)
  def run("achievement", _, _cid), do: achievement_usage()

  def run("title", ["add", id], cid), do: with_int(id, "title", &result(Progress.command(cid, {:grant_title, &1}), "Granted title #{&1}."))
  def run("title", ["revoke", id], cid), do: with_int(id, "title", &result(Progress.command(cid, {:revoke_title, &1}), "Revoked title #{&1}."))
  def run("title", ["set", id], cid), do: with_int(id, "title", &result(Progress.command(cid, {:set_active_title, &1}), "Active title is #{&1}."))
  def run("title", ["clear"], cid), do: result(Progress.command(cid, {:set_active_title, 0}), "Active title cleared.")
  def run("title", ["all"], cid), do: result(Progress.command(cid, {:grant_all_titles}), "Granted every title.")
  def run("title", ["none"], cid), do: result(Progress.command(cid, {:revoke_all_titles}), "Revoked every title.")

  def run("title", ["list"], cid) do
    case Progress.state(cid) do
      {:ok, s} ->
        ids = Titles.owned_ids(s.titles)
        "Titles (#{length(ids)}): #{ids |> Enum.take(40) |> Enum.join(", ")}#{if length(ids) > 40, do: ", ...", else: ""}. Active: #{s.titles.active}."

      _ ->
        "No character."
    end
  end

  def run("title", _, _cid),
    do: "Usage: /c title add <id> | revoke <id> | set <id> | clear | all | none | list"

  def run("reputation", [action, faction, amount], cid) when action in ["add", "set"] do
    with {f, ""} <- Integer.parse(faction), {a, ""} <- Integer.parse(amount) do
      command = if action == "add", do: {:add_reputation, f, a}, else: {:set_reputation, f, a}
      result(Progress.command(cid, command), "Reputation with #{Reputation.name(f)} (#{f}): #{action} #{a}.")
    else
      _ -> reputation_usage()
    end
  end

  def run("reputation", ["reset", faction], cid),
    do: with_int(faction, "faction", &result(Progress.command(cid, {:reset_reputation, &1}), "Reset reputation with #{&1}."))

  def run("reputation", ["list"], cid) do
    case Progress.state(cid) do
      {:ok, %{reputation: reps}} when map_size(reps) > 0 ->
        reps
        |> Enum.sort()
        |> Enum.map_join("; ", fn {f, a} -> "#{Reputation.name(f)} (#{f}) #{round(a)} #{Reputation.level_name(Reputation.level(a))}" end)

      {:ok, _} ->
        "No reputation yet."

      _ ->
        "No character."
    end
  end

  def run("reputation", _, _cid), do: reputation_usage()

  defp achievement_info(cid) do
    case Progress.state(cid) do
      {:ok, s} ->
        done = Achievements.completed_ids(s.achievements)

        "Achievements: #{length(done)} complete, #{Achievements.points(s.achievements)} points, " <>
          "#{map_size(s.achievements.rows) - length(done)} in progress."

      _ ->
        "No character."
    end
  end

  defp achievement_usage,
    do: "Usage: /c achievement grant <id> | revoke <id> | progress <id> <n> | info"

  defp reputation_usage,
    do: "Usage: /c reputation add|set <factionId> <amount> | reset <factionId> | list"

  defp with_int(text, what, fun) do
    case Integer.parse(text) do
      {n, ""} when n >= 0 -> fun.(n)
      _ -> "#{what} id must be a number."
    end
  end

  defp result(:ok, text), do: text
  defp result({:error, reason}, _text), do: "Refused: #{reason_text(reason)}"

  defp reason_text(:unknown), do: "no such achievement"
  defp reason_text(:already_complete), do: "already complete"
  defp reason_text(:unknown_title), do: "no such title"
  defp reason_text(:not_owned), do: "the character doesn't own that title"
  defp reason_text(:not_found), do: "nothing to remove"

  defp reason_text(:reputation_cap),
    do: "reputation is only gained up to 32000 (Beloved); use set for more"

  defp reason_text(:untracked_faction),
    do: "the client doesn't track that faction (Faction2 flag or no name)"

  defp reason_text(other), do: inspect(other)
end
