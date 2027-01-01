defmodule BezgelorWorld.Quest.DayReset do
  @moduledoc """
  Gives the players who are online the new quest day at 10:00 UTC, without a relog.

  A client draws the day's rotating quests from the number it holds: ServerQuestInit's at login, replaced by a
  ServerQuestPeriodicReset (0x0362). Every 30 seconds each zone instance is told the day's number and which repeat
  periods began with that day (`Zone.Instance.quest_day/3`). A player whose log carries another number gets the packet,
  and the log and the session take the new one. So a player who was on a loading screen at 10:00 is caught by the next
  round, and a round with nothing new sends nothing.

  NexusForever does the same in `PeriodicQuestManager.Update` (4e99e69e). A test build starts no timer: its tests
  call `check/1`.
  """
  use GenServer

  import Bitwise

  alias BezgelorCore.WallClock
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Rewards.RotationEssence
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  require Logger

  @interval_ms 30_000
  @timer Mix.env() != :test

  @daily 1
  @weekly 2
  @monthly 4
  @yearly 8

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The repeat periods that began with the quest day of `now` (ServerQuestPeriodicReset's ResetFlags)."
  @spec flags(DateTime.t()) :: 1..15
  def flags(%DateTime{} = now) do
    day = RotationEssence.quest_day(now)

    @daily
    |> flag(Date.day_of_week(day) == QuestLog.weekly_reset_day(), @weekly)
    |> flag(day.day == 1, @monthly)
    |> flag(day.day == 1 and day.month == 1, @yearly)
  end

  defp flag(flags, true, bit), do: flags ||| bit
  defp flag(flags, false, _bit), do: flags

  @doc "Tell every zone instance the quest day of `now`."
  @spec check(DateTime.t()) :: :ok
  def check(now \\ WallClock.now()) do
    seed = QuestLog.daily_seed(now)

    for {_world_id, _instance_id, pid} <- InstanceSupervisor.list_instances(),
        do: Instance.quest_day(pid, seed, flags(now))

    :ok
  end

  @impl true
  def init(_opts) do
    if @timer, do: schedule()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:check, state) do
    try do
      check()
    rescue
      error -> Logger.error("[Quest] day check failed: #{Exception.format(:error, error, __STACKTRACE__)}")
    end

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :check, @interval_ms)
end
