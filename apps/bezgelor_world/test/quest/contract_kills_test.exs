defmodule BezgelorWorld.Quest.ContractKillsTest do
  @moduledoc """
  The contracts that ask for kills "anywhere you can find them" name a race, not creatures: TargetGroup type 12,
  alone, beside a faction (the Strain), or together with the factions that do not count (Marauders, Osun, Yeti).
  Prime Executioner (9940) names a rank. Each kill is one of the count, whatever the creature.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  # {contract, its TargetGroup, a creature of the race that stands in the world}
  @races [
    # Scarhide Butcher
    {9880, 12_511, 36_147},
    # Ghostpyre Boneslicer
    {9881, 12_516, 33_990},
    # Derelict Silo Maintenance Construct
    {9883, 12_522, 27_773},
    # Rotwind Skitter
    {9885, 12_529, 48_144},
    # Grimvoid Triggerman
    {9947, 14_333, 57_227},
    # Purewater Sentinel
    {9950, 12_831, 63_526},
    # Rime Hide Shaman
    {9952, 12_854, 33_972},
    # Ulgar Forger
    {10_102, 14_113, 38_066},
    # Glacial Abomination
    {10_103, 14_114, 33_985}
  ]

  @prime 9940
  # Ghostpyre Warden (Prime), Palehusk Devil (Superior), Dreadwatcher (Raid Prime).
  @warden 62_341
  @devil 35_998
  @dreadwatcher 55_019

  defp player(quest_id) do
    %{
      character: %{id: nil, level: 50, race: 1, class: 1, faction_id: 167},
      quests: QuestLog.new([%{id: quest_id, state: 1, flags: 2, objectives: [0], reset: nil}])
    }
  end

  defp kill(player, creature) do
    {player, _out} = PlayerQuests.creature_killed(player, creature)
    player
  end

  defp progress(player, quest_id), do: hd(player.quests.quests[quest_id].objectives)

  test "a kill of its race moves each contract by one, and no other race's does" do
    for {contract, group, creature} <- @races do
      {:ok, info} = Info.get(contract)
      assert [%{type: 8, data: ^group, count: 30}] = info.objectives

      for {_, _, other} <- @races do
        want = if other == creature, do: 1, else: 0
        got = contract |> player() |> kill(other) |> progress(contract)
        assert got == want, "#{contract}: a kill of #{other} counted #{got}"
      end
    end
  end

  test "a construct the Strain has taken is of both" do
    # Corrupted Protector: race 277, faction 978 (The Strain).
    for contract <- [9883, 9885],
        do: assert(contract |> player() |> kill(38_579) |> progress(contract) == 1)
  end

  test "the thirtieth kill finishes it" do
    {contract, _group, creature} = hd(@races)
    almost = Enum.reduce(1..29, player(contract), fn _, player -> kill(player, creature) end)
    assert progress(almost, contract) == 29
    assert QuestLog.quest_state(almost.quests, contract) == QuestLog.state(:accepted)

    done = kill(almost, creature)
    assert QuestLog.quest_state(done.quests, contract) == QuestLog.state(:achieved)
  end

  test "a Yeti that is friendly to all is none of the contract's" do
    yeti = fn faction? ->
      for %{unitRaceId: 99} = row <- Store.list(:creatures_full),
          faction?.(Map.get(row, :factionId)),
          do: Map.get(row, :ID) || Map.get(row, :id)
    end

    friendly = yeti.(&(&1 == 219))
    assert friendly != []
    for id <- friendly, do: refute(Relations.in_race_group?(14_114, id), "#{id}")

    wild = yeti.(&(&1 == 195))
    assert wild != []
    for id <- wild, do: assert(Relations.in_race_group?(14_114, id), "#{id}")
  end

  test "a list of creatures is not a race" do
    # Suicidal Smackdown's five.
    refute Relations.race_group?(14_108)
    refute Relations.in_race_group?(14_108, 36_147)
  end

  test "Prime Executioner counts Primes, those of raids too, and nothing below" do
    for {creature, want} <- [{@warden, 1}, {@dreadwatcher, 1}, {@devil, 0}] do
      assert @prime |> player() |> kill(creature) |> progress(@prime) == want, "#{creature}"
    end
  end
end
