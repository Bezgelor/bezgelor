defmodule BezgelorWorld.LogPlayer do
  @moduledoc """
  Names a player on the log lines of one message, in a process that works for many players (a zone, the guild
  manager).

  A bug report keeps the lines that carry its reporter's `character_id` (`BezgelorWorld.BugReport.LogBuffer`).
  `Logger.metadata/1` alone stays on the process, so every later line of the zone would carry the player of the
  last message that set it, whoever the line is about.
  """

  require Logger

  @doc "Runs `fun` with `metadata` on its log lines, and puts back what the process had before."
  @spec during(keyword(), (-> result)) :: result when result: term()
  def during(metadata, fun) do
    current = Logger.metadata()
    before = Enum.map(metadata, fn {key, _value} -> {key, current[key]} end)
    Logger.metadata(metadata)

    try do
      fun.()
    after
      # (nil takes a key off)
      Logger.metadata(before)
    end
  end
end
