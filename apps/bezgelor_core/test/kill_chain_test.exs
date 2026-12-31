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

  test "a Godly Kill is called again seven seconds after the last one, while the chain goes on" do
    from_godly =
      Enum.drop_while(calls(Enum.map(1..40, &(&1 * 1_000))), fn {kills, _} -> kills < 20 end)

    assert from_godly == [{20, {:step, 22}}, {27, {:again, 22}}, {34, {:again, 22}}]
  end

  test "it is the first kill seven seconds or more after the last Godly call, whatever its number" do
    godly = List.duplicate(0, 20)

    assert List.last(chain(godly ++ [6_999])) == {21, nil}
    assert List.last(chain(godly ++ [7_000])) == {21, {:again, 22}}

    # Silent at 6 s, called at 12 s; then the time runs from there: silent at 18 s, called at 19 s, once.
    later = Enum.drop(chain(godly ++ [6_000, 12_000, 18_000, 19_000, 19_000]), 20)
    assert later == [{21, nil}, {22, {:again, 22}}, {23, nil}, {24, {:again, 22}}, {25, nil}]
  end

  test "a chain that has ended calls no Godly Kill again; the next one has its own steps" do
    steps = [{2, 4}, {3, 5}, {5, 20}, {8, 7}, {12, 6}, {16, 21}, {20, 22}]

    next = calls(List.duplicate(0, 20) ++ List.duplicate(7_001, 21)) |> Enum.drop(7)
    assert next == for({kills, row} <- steps, do: {kills, {:step, row}})
  end
end
