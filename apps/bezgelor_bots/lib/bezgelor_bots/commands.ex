defmodule BezgelorBots.Commands do
  @moduledoc """
  The staff's chat commands for player bots, through `BezgelorWorld.BotCommands`, which has checked the permission
  `bots.manage`; each is in the audit log as every staff command is.

      /c bots status              how many, where, and whether bots may enter
      /c bots why <name>          what a bot does, and what its program says about it
      /c bots kick <name>         log a bot out; `here`: those in your world; `all`: every one
      /c bots off | on            log every bot out and let none in; let them in again
  """

  @behaviour BezgelorWorld.BotCommands

  alias BezgelorDb.BotNames
  alias BezgelorWorld.BugReport.Context

  @usage "Usage: /c bots status | /c bots why <name> | /c bots kick <name>|here|all | /c bots off | /c bots on"
  @none "This server runs without bots."
  @worlds 5
  @traces 5

  @impl true
  def run(args, session) do
    answer(args, session)
  catch
    # The manager is at work (a long request, a restart): the staff member's connection must not end with it.
    :exit, _ -> ["The bots did not answer in time. Try again."]
  end

  defp answer(["status"], _session), do: with_bots(&status/1)
  defp answer(["kick", "all"], _session), do: with_bots(&kick(&1.online))

  defp answer(["kick", "here"], session),
    do:
      with_bots(fn %{online: bots} ->
        kick(Enum.filter(bots, &(&1.world == session[:world_id])))
      end)

  defp answer(["kick" | [_ | _] = name], _session), do: with_bot(name, &kick([&1]))
  defp answer(["why" | [_ | _] = name], _session), do: with_bot(name, &why/1)

  defp answer(["off"], _session) do
    case BezgelorBots.switch(false) do
      :ok ->
        [
          "Every bot is logging out. None may enter until /c bots on, or until the server restarts."
        ]

      {:error, :not_running} ->
        [@none]
    end
  end

  defp answer(["on"], _session) do
    case BezgelorBots.switch(true) do
      :ok -> ["Bots may enter again."]
      {:error, :not_running} -> [@none]
    end
  end

  defp answer(_args, _session), do: [@usage]

  defp with_bots(fun) do
    case BezgelorBots.status() do
      nil -> [@none]
      status -> fun.(status)
    end
  end

  # By the whole name, else by its start when that says which; with or without ` [bot]`.
  defp with_bot(words, fun) do
    with_bots(fn %{online: bots} ->
      asked = words |> Enum.join(" ") |> BotNames.bare() |> String.downcase()
      exact = Enum.filter(bots, &(String.downcase(&1.name) == asked))

      case if(exact == [], do: Enum.filter(bots, &starts?(&1, asked)), else: exact) do
        [bot] -> fun.(bot)
        [] -> ["No bot in the world has the name #{Enum.join(words, " ")}."]
        several -> ["Which one? #{several |> Enum.map(& &1.name) |> Enum.sort() |> listed()}"]
      end
    end)
  end

  defp starts?(bot, asked), do: bot.name |> String.downcase() |> String.starts_with?(asked)

  defp status(%{online: bots} = status) do
    tiers = Enum.frequencies_by(bots, & &1.tier)

    worlds =
      bots
      |> Enum.reject(&is_nil(&1.world))
      |> Enum.frequencies_by(& &1.world)
      |> Enum.sort_by(fn {world, n} -> {-n, world} end)
      |> Enum.map(fn {world, n} -> "#{world(world)} #{n}" end)

    [
      "Bots are #{if status.on, do: "on", else: "off: none may enter"}. In the world: #{length(bots)} of " <>
        "#{status.limits.total}; near people #{tiers["hot"] || 0}, awake alone #{tiers["warm"] || 0}, " <>
        "parked #{tiers["parked"] || 0}. Waiting to enter: #{status.waiting}. " <>
        "Programs: #{length(BezgelorBots.programs())}."
      | if(worlds == [], do: [], else: ["Where: #{listed(worlds)}"])
    ]
  end

  defp kick([]), do: ["No bot is there."]

  defp kick(bots) do
    :ok = BezgelorBots.kick(Enum.map(bots, & &1.character_id))
    who = bots |> Enum.map(& &1.name) |> Enum.sort() |> listed()
    ["Logging out: #{who}. A program may bring its bot back; /c bots off keeps them all out."]
  end

  defp why(bot) do
    detail = BezgelorBots.bot(bot.character_id)
    traces = Enum.take((detail && detail.traces) || [], @traces)

    program =
      if detail && detail.attached, do: "its program is connected", else: "its program is gone"

    [
      "#{bot.name}: level #{bot.level}, #{bot.doing}, in #{world(bot.world)}; #{bot.tier}, account #{bot.owner}, #{program}."
      | if(traces == [],
          do: ["Its program says nothing about it."],
          else: Enum.map(traces, &"  #{&1}")
        )
    ]
  end

  defp world(nil), do: "no world yet"
  defp world(id), do: Context.world_name(id, nil) || "world #{id}"

  defp listed(words) do
    {shown, rest} = Enum.split(words, @worlds)
    Enum.join(shown, ", ") <> if(rest == [], do: "", else: " and #{length(rest)} more")
  end
end
