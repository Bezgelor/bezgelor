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

  test "the steps are the client's CombatReward rows, each reached once in a chain" do
    assert Enum.map(1..10, &KillChain.reward/1) == [nil, 4, 5, 6, 20, 7, 21, 22, 22, 22]
    assert Enum.map(1..10, &KillChain.reached/1) == [nil, 4, 5, 6, 20, 7, 21, 22, nil, nil]
  end
end
