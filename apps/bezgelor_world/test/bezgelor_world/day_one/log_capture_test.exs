defmodule BezgelorWorld.DayOne.LogCaptureTest do
  @moduledoc """
  Two simulated bots in one VM (DAY_ONE_PARALLEL): each reads only the server lines that carry its own
  identity (the logger metadata the connection and the handlers set), plus the lines that name nobody.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  require Logger
  alias BezgelorWorld.DayOne.LogCapture

  setup do
    previous = LogCapture.attach()
    on_exit(fn -> LogCapture.detach(previous) end)
    :ok
  end

  # A log event as the :logger handler receives it.
  defp event(level, text, meta), do: LogCapture.log(%{level: level, msg: {:string, text}, meta: meta}, %{})

  # Run `fun` as a bot: a process bound to the given identity.
  defp as_bot(identity, fun) do
    Task.async(fn ->
      LogCapture.bind(identity)
      fun.()
    end)
    |> Task.await()
  end

  test "a bot's problems hold its own warnings, not the other bot's" do
    mark = LogCapture.mark()
    event(:warning, "[Quest] refused 1111 for Alpha", %{account: "alpha@test.com", char: "Alpha", character_id: 1})
    event(:error, "[Combat] bad hit for Beta", %{account: "beta@test.com", char: "Beta", character_id: 2})
    event(:warning, "[Zone] tick overrun 80 ms", %{})

    a = as_bot([account: "alpha@test.com", char: "Alpha", character_id: 1], fn -> LogCapture.problems(mark) end)
    b = as_bot([account: "beta@test.com", char: "Beta", character_id: 2], fn -> LogCapture.problems(mark) end)

    assert a == ["[Quest] refused 1111 for Alpha", "[Zone] tick overrun 80 ms"]
    assert b == ["[Combat] bad hit for Beta", "[Zone] tick overrun 80 ms"]
  end

  test "a line is the bot's by any one of its identity values, and a foreign tag hides it" do
    mark = LogCapture.mark()
    # Only the character id (a zone process knows the player by id).
    event(:warning, "[Spell] cast refused", %{character_id: 7})
    event(:warning, "[Spell] cast refused (other)", %{character_id: 8})
    # Only the account.
    event(:warning, "[Auth] odd packet", %{account: "alpha@test.com"})

    own = as_bot([account: "alpha@test.com", char: "Alpha", character_id: 7], fn -> LogCapture.problems(mark) end)
    assert own == ["[Spell] cast refused", "[Auth] odd packet"]
  end

  test "an untagged line that names a bot goes to that bot only" do
    mark = LogCapture.mark()
    event(:warning, "[Zone] player Alpha left the instance badly", %{})

    parent = self()

    a =
      Task.async(fn ->
        LogCapture.bind(account: "alpha@test.com", char: "Alpha")
        send(parent, :a_bound)
        receive do: (:go -> LogCapture.problems(mark))
      end)

    assert_receive :a_bound

    b =
      as_bot([account: "beta@test.com", char: "Beta"], fn -> LogCapture.problems(mark) end)

    send(a.pid, :go)
    assert Task.await(a) == ["[Zone] player Alpha left the instance badly"]
    assert b == []
  end

  test "a process that never bound sees every line, and marks still cut the list" do
    event(:warning, "before", %{account: "alpha@test.com"})
    mark = LogCapture.mark()
    event(:warning, "after alpha", %{account: "alpha@test.com"})
    event(:info, "info line", %{account: "beta@test.com"})
    event(:warning, "after beta", %{account: "beta@test.com"})

    assert LogCapture.problems(mark) == ["after alpha", "after beta"]
    assert [{_, :info, "info line"}] = Enum.filter(LogCapture.since(mark), fn {_, level, _} -> level == :info end)
  end

  test "unbind makes a bot see every line again" do
    mark = LogCapture.mark()
    event(:warning, "alpha line", %{account: "alpha@test.com"})
    event(:warning, "beta line", %{account: "beta@test.com"})

    LogCapture.bind(account: "alpha@test.com")
    assert LogCapture.problems(mark) == ["alpha line"]
    LogCapture.unbind()
    assert LogCapture.problems(mark) == ["alpha line", "beta line"]
  end

  test "through the real logger: metadata set in each bot's session process attributes the line" do
    mark = LogCapture.mark()

    log_as = fn account, char, id, text ->
      Task.async(fn ->
        Logger.metadata(account: account, char: char, character_id: id)
        Logger.warning(text)
      end)
      |> Task.await()
    end

    ExUnit.CaptureLog.capture_log(fn ->
      log_as.("alpha@test.com", "Alpha", 1, "[Quest] alpha trouble")
      log_as.("beta@test.com", "Beta", 2, "[Quest] beta trouble")
    end)

    # A line no bot's process wrote counts for every bot, so a warning of the server's own background work (the mail
    # delivery pass) can stand between these: only the two lines of this test are compared.
    ours = fn who -> who |> as_bot(fn -> LogCapture.problems(mark) end) |> Enum.filter(&(&1 =~ "trouble")) end

    assert ours.(account: "alpha@test.com", char: "Alpha", character_id: 1) == ["[Quest] alpha trouble"]
    assert ours.(account: "beta@test.com", char: "Beta", character_id: 2) == ["[Quest] beta trouble"]
  end

  test "tags_of reads the identity keys of the metadata" do
    assert LogCapture.tags_of(%{account: "a@b.c", character_id: 12, mfa: {X, :y, 1}, other: 1}) == ["a@b.c", "12"]
    assert LogCapture.tags_of(%{}) == []
  end
end
