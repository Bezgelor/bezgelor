defmodule Bezgelor.EventsHoldTest do
  @moduledoc "What a transaction announces is kept back until it is stored (`Bezgelor.Events.hold/1`)."
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Bezgelor.Events

  defp say(what) do
    test = self()
    Events.defer(fn -> send(test, what) end)
  end

  test "outside it is said at once" do
    say(:now)
    assert_received :now
  end

  test "inside it waits, in order, and is not said at all when nobody announces it" do
    {result, announce} =
      Events.hold(fn ->
        say(1)
        say(2)
        :done
      end)

    assert result == :done
    refute_received _
    announce.()
    assert {:messages, [1, 2]} = Process.info(self(), :messages)
  end

  test "one that fails does not stop the others" do
    {_, announce} =
      Events.hold(fn ->
        Events.defer(fn -> raise "broken" end)
        say(:next)
      end)

    capture_log(announce)
    assert_received :next
  end

  test "after a failure inside, what comes later is said at once again" do
    assert_raise RuntimeError, fn -> Events.hold(fn -> say(:lost) && raise("rolled back") end) end
    refute_received :lost
    say(:later)
    assert_received :later
  end
end
