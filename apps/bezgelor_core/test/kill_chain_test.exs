defmodule BezgelorCore.KillChainTest do
  use ExUnit.Case, async: true

  alias BezgelorCore.KillChain

  defp chains(times), do: Enum.scan(times, nil, &KillChain.kill(&2, &1))

  test "kills at once or within the window make a chain; the window runs from the last one" do
    window = KillChain.window_ms()

    assert chains([7, 7, 7]) == [{1, 7}, {2, 7}, {3, 7}]
    assert chains([0, window, 2 * window]) == [{1, 0}, {2, window}, {3, 2 * window}]
    assert chains([0, 1, window + 2]) == [{1, 0}, {2, 1}, {1, window + 2}]
  end

  test "a gap of seven seconds goes on with the chain, a longer one ends it" do
    assert KillChain.window_ms() == 7_000

    assert chains([0, 7_000, 14_000]) == [{1, 0}, {2, 7_000}, {3, 14_000}]
    assert chains([0, 7_001]) == [{1, 0}, {1, 7_001}]
  end

  test "a call comes at 2, 3, 5, 8, 12, 16 and 20 kills in a chain, and at no other" do
    calls = for kills <- 1..30, row = KillChain.reward(kills), do: {kills, row}

    # Double, Triple, Super, Uber, Mega, Epic, Godly
    assert calls == [{2, 4}, {3, 5}, {5, 20}, {8, 7}, {12, 6}, {16, 21}, {20, 22}]
  end

  test "nothing after a Godly Kill until the chain has ended; the next one starts with a Double Kill" do
    last = 25 * 1_000
    gap = last + KillChain.window_ms() + 1

    called =
      for {kills, at} <- chains(Enum.map(1..25, &(&1 * 1_000)) ++ [gap, gap]),
          row = KillChain.reward(kills),
          at >= 20_000,
          do: {at, kills, row}

    assert called == [{20_000, 20, 22}, {gap, 2, 4}]
  end
end
