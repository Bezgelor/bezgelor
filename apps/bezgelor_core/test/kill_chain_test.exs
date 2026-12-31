defmodule BezgelorCore.KillChainTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.KillChain

  # The length of the chain at each kill, and what the kill calls.
  defp chain(times) do
    {kills, _chain} =
      Enum.map_reduce(times, nil, fn at, chain ->
        {chain, call} = KillChain.kill(chain, at)
        {{elem(chain, 0), call}, chain}
      end)

    kills
  end

  defp lengths(times), do: times |> chain() |> Enum.map(&elem(&1, 0))
  defp calls(times), do: Enum.reject(chain(times), &match?({_kills, nil}, &1))

  test "kills at once or within the window make a chain; the window runs from the last one" do
    window = KillChain.window_ms()

    assert lengths([7, 7, 7]) == [1, 2, 3]
    assert lengths([0, window, 2 * window]) == [1, 2, 3]
    assert lengths([0, 1, window + 2]) == [1, 2, 1]
  end

  test "a gap of seven seconds goes on with the chain, a longer one ends it" do
    assert KillChain.window_ms() == 7_000

    assert lengths([0, 7_000, 14_000]) == [1, 2, 3]
    assert lengths([0, 7_001]) == [1, 1]
  end

  test "a call comes at 2, 3, 5, 8, 12, 16 and 20 kills in a chain, and at no other" do
    # Double, Triple, Super, Uber, Mega, Epic, Godly
    steps = [{2, 4}, {3, 5}, {5, 20}, {8, 7}, {12, 6}, {16, 21}, {20, 22}]
    assert calls(List.duplicate(0, 30)) == for({kills, row} <- steps, do: {kills, {:step, row}})
  end

  test "nothing after a Godly Kill until the chain has ended; the next one starts with a Double Kill" do
    godly = Enum.map(1..25, &(&1 * 200))
    next = List.last(godly) + KillChain.window_ms() + 1

    assert Enum.take(calls(godly ++ [next, next]), -2) == [{20, {:step, 22}}, {2, {:step, 4}}]
  end
end
