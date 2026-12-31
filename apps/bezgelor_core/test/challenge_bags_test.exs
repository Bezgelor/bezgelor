defmodule BezgelorCore.ChallengeBagsTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.ChallengeBags

  defp roll(id, value), do: ChallengeBags.roll(ChallengeBags.rule(id), fn -> value end)

  test "each crafting draw picks its own quality and family and repeated items stack" do
    # Five draws: good ore, excellent leather, superb cloth, good ore, excellent ore.
    values = [1.0, 0.699, 0.0, 0.70, 0.5, 0.95, 1.0, 0.0, 0.0, 0.949, 0.0]
    source = start_supervised!({Agent, fn -> values end})
    rand = fn -> Agent.get_and_update(source, fn [h | t] -> {h, t} end) end

    assert ChallengeBags.roll(ChallengeBags.rule(84_758), rand) ==
             [{81_821, 2}, {81_822, 1}, {81_825, 1}, {81_829, 1}]
  end

  test "hoards give one or two of one rare material, equally split across three families" do
    for {id, rare} <- [
          {84_698, 81_823},
          {84_722, 81_832},
          {84_726, 81_841},
          {84_734, 81_850},
          {84_738, 81_859}
        ] do
      assert roll(id, 0.0) == [{rare, 1}]
      assert roll(id, 0.4) == [{rare + 3, 1}]
      assert roll(id, 0.6) == [{rare + 3, 2}]
      assert roll(id, 1.0) == [{rare + 6, 2}]
    end
  end

  test "runecrafting counts cap at each tier's maximum and Fusion starts at Greater" do
    for {signs, i} <- Enum.with_index([4, 5, 6, 8, 10, 12]) do
      sign = if i < 2, do: 78_094, else: 78_095
      assert Enum.sort(roll(83_755 + i, 1.0)) == [{sign, signs}, {78_096 + i, i + 3}]
    end
  end

  test "a bag of signs draws each sign for itself, a bag of fragments gives one stack" do
    signs = {:signs, 24..30, 78_089..78_095}
    assert ChallengeBags.roll(signs, fn -> 0.0 end) == [{78_089, 24}]
    assert ChallengeBags.roll(signs, fn -> 1.0 end) == [{78_095, 30}]

    fragments = {:fragments, 78_102, 10..12}

    for {value, n} <- [{0.0, 10}, {0.5, 11}, {1.0, 12}],
        do: assert(ChallengeBags.roll(fragments, fn -> value end) == [{78_102, n}])
  end

  # Eight Divine bags of a retail recording: fragments, signs of all kinds. Two held a Set Focus.
  @recorded [{13, 12}, {15, 10}, {12, 10}, {12, 15}, {12, 20}, {14, 12}, {13, 13}, {14, 12}]

  test "a Divine bag gives what the eight recorded ones held, from the least to the most" do
    {fragments, signs} = Enum.unzip(@recorded)

    assert roll(83_762, 0.0) == [
             {78_103, Enum.min(fragments)},
             {78_089, Enum.min(signs)},
             {78_109, 1}
           ]

    assert Enum.sort(roll(83_762, 1.0)) == [
             {78_095, Enum.max(signs)},
             {78_103, Enum.max(fragments)}
           ]
  end

  # A basic Pure rune costs 10 fragments and 20 signs, a Divine one 12 and 24 (TradeskillSchematic2).
  test "a Pure bag gives the Divine bag's shares of one basic rune of its tier" do
    {_, 78_103, fragments, signs, _} = ChallengeBags.rule(83_762)

    assert {:runecrafting, 78_102, 10..12, 8..17, _} = ChallengeBags.rule(83_761)
    assert {10, 12} == {div(fragments.first * 10, 12), div(fragments.last * 10, 12)}
    assert {8, 17} == {round(signs.first * 20 / 24), round(signs.last * 20 / 24)}
    assert roll(83_761, 0.0) == [{78_102, 10}, {78_089, 8}, {78_108, 1}]
  end

  test "one Pure or Divine bag in four holds a Set Focus, Minor or Major alike, and no other bag does" do
    for bag <- 83_755..83_762 do
      foci = ChallengeBags.set_foci()[78_096 + bag - 83_755] || []
      assert foci != [] == bag in [83_761, 83_762]
      {_, fragment, _, signs, pool} = rule = ChallengeBags.rule(bag)

      # the draws after the fragments and the signs: whether there is one, and which
      with_last = fn last ->
        draws = List.duplicate(0.0, 2 + signs.first) ++ last
        source = start_supervised!({Agent, fn -> draws end}, id: make_ref())

        rolled =
          ChallengeBags.roll(rule, fn ->
            Agent.get_and_update(source, fn [h | t] -> {h, t} end)
          end)

        assert [{^fragment, _}, {sign, _} | focus] = rolled
        assert sign == Enum.at(pool, 0)
        focus
      end

      if foci == [] do
        assert with_last.([]) == []
      else
        [minor, major] = foci
        assert with_last.([0.249, 0.0]) == [{minor, 1}]
        assert with_last.([0.249, 0.5]) == [{major, 1}]
        assert with_last.([0.25]) == []
      end
    end
  end

  test "the Gladiator's Superb and Runecrafting Starter bags roll as the Superb and Lesser bags" do
    assert ChallengeBags.rule(85_146) == ChallengeBags.rule(83_760)
    assert ChallengeBags.rule(29_663) == ChallengeBags.rule(83_755)
  end

  test "each cache can give every rune in its tier, including both Fusion blocks" do
    for {id, ranges} <- [
          {84_699, [78_240..78_255]},
          {84_727, [80_982..80_990, 81_204..81_208]},
          {84_735, [80_991..81_009, 81_209..81_213]},
          {84_739, [81_010..81_036, 81_214..81_219]}
        ] do
      pool = for range <- ranges, rune <- range, do: rune

      for {rune, i} <- Enum.with_index(pool) do
        assert roll(id, (i + 0.5) / length(pool)) == [{rune, 1}]
      end
    end
  end

  test "the Normal Rune Cache, duplicate Novice bag and ordinary supply bags keep their old rules" do
    for id <- [84_723, 85_077, 14_695], do: refute(ChallengeBags.rule(id))
  end
end
