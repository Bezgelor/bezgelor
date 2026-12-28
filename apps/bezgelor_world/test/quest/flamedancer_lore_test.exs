defmodule BezgelorWorld.Quest.FlamedancerLoreTest do
  @moduledoc """
  "Scrolls of Flamedancer Lore" (Dominion 7380, GitHub 1041): after the twelve Flamedancer Scrolls the quest
  showed no objective and was never Achieved.

  Its objectives are the visible "Collect Flamedancer Scrolls from Flamedancer Pell" (13678, VirtualCollect,
  virtual item 387, count 12, TargetGroup 4447 = TargetGroups 10405 and 10406, the Flamedancer Pell), then four hidden
  VirtualCollects of the same virtual item, "Collect 3/6/9/12 Scrap (Hidden, Comm Only)" (13839-13842, flags 9,
  counts 3, 6, 8 and 10, no TargetGroup, no map marker). Nothing names a unit for the four: they complete with the
  visible one (`BezgelorWorld.Quest.Info.undriven?/1`, since "Complete a hidden VirtualCollect that names no unit
  with the quest's other steps"). Both reports came from builds before that rule and show 13839-13841 at 0.

  The second report's position is a Singed Page (34983) of "The Burned Journal" (7192, QuestObjective 13192,
  TargetGroup 8632), not a unit of 7380: no objective of 7380 names it.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 7380
  @visible 13_678
  @comm_only [13_839, 13_840, 13_841, 13_842]
  # Flamedancer Acolyte, of TargetGroup 10405
  @acolyte 35_914
  @singed_page 34_983

  defp quest_info(objectives),
    do: %{
      character: %{id: nil, level: 43},
      guid: 1,
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    }

  defp quest(info), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == @quest))

  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  # A kill, and the scroll it left (virtual item 387) picked up.
  defp kill(info) do
    [visible | tallies] = quest(info).objectives
    {info, killed} = PlayerQuests.creature_killed(info, @acolyte)
    # The hidden tallies count the kill, the visible step waits for the pickup.
    assert [^visible | counted] = quest(info).objectives
    if visible < 12, do: assert(Enum.zip_with(counted, tallies, &(&1 > &2)) |> Enum.all?())

    {info, looted} = PlayerQuests.virtual_looted(info, 387, 1, :kill)
    {info, killed ++ looted}
  end

  test "the visible step is 13678 and the four Comm Only tallies finish by themselves" do
    {:ok, info} = Info.get(@quest)
    assert Enum.map(info.objectives, & &1.id) == [@visible | @comm_only]

    [visible | tallies] = info.objectives
    refute Info.hidden?(visible) or Info.undriven?(visible)
    assert Enum.all?(tallies, &(Info.hidden?(&1) and Info.undriven?(&1)))
  end

  test "the twelfth Flamedancer achieves the quest" do
    info = quest_info([11, 0, 0, 0, 0])

    {info, out} = kill(info)

    assert quest(info).objectives == [12, 3, 6, 8, 10]
    assert quest(info).state == QuestLog.state(:achieved)
    assert {@quest, QuestLog.state(:achieved)} in states(out)
  end

  # The units Jabbithole recorded for the tallies' virtual item are the Flamedancers (`virtual_collect_reference.json`, PR
  # #878, which PR #2010 reads as a source), so each kill adds one to every tally that is not full, while the visible
  # step moves when the loot of the kill is picked up. What a tally still lacks is filled in when that step is done.
  test "the tallies count the kills, and the quest waits for the visible step" do
    info = quest_info([5, 0, 0, 0, 0])

    {info, _out} = kill(info)

    assert quest(info).objectives == [6, 1, 1, 1, 1]
    assert quest(info).state == QuestLog.state(:accepted)
  end

  test "a log saved by an older build at 12 of 12 with the tallies at 0 finishes on the next kill" do
    info = quest_info([12, 0, 0, 0, 0])

    {info, out} = kill(info)

    assert quest(info).objectives == [12, 3, 6, 8, 10]
    assert {@quest, QuestLog.state(:achieved)} in states(out)
  end

  test "the Singed Page is not a unit of this quest" do
    info = quest_info([0, 0, 0, 0, 0])

    {info, _out} = PlayerQuests.activated(info, @singed_page, 1_073_816_201)

    assert quest(info).objectives == [0, 0, 0, 0, 0]
  end
end
