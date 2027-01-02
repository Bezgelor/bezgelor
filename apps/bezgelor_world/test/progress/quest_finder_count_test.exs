defmodule BezgelorWorld.Progress.QuestFinderCountTest do
  @moduledoc """
  The "Quest Finder" achievements ("You found and completed 15 quests in Celestion", type 45) on the wire (#4377).

  The server keeps a bit per quest, so no quest counts twice. The client reads the row's first number as the count for this
  type, and as bits for the checklist types; it showed "526334/15" for eleven quests.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.AchievementIndex
  alias BezgelorProtocol.Packets.World.{ServerAchievementList, ServerAchievementUpdate}
  alias BezgelorWorld.Progress.{Achievements, Engine}

  @celestion 3574
  @now ~U[2026-12-30 12:00:00Z]

  # The client's switch over the achievement types (0x1406428d0): 1 and 5 are read as bits (`GetNumCompleted`,
  # 0x14048c3d0), every other kind as a number.
  @client_bits [5, 6, 7, 8, 9, 16, 28, 80, 101, 104, 121, 140, 141] ++
                 [13, 38, 39, 40, 44, 47, 49, 51]

  defp engine(rows \\ []) do
    character = %{
      id: 4377,
      name: "Finder",
      level: 17,
      race: 1,
      class: 3,
      faction_id: 167,
      active_path: 0,
      world_id: 51,
      world_zone_id: 0
    }

    Engine.new(1, "Finder", character, %{
      achievements: rows,
      titles: [],
      active_title: 0,
      reputations: %{}
    })
  end

  defp quests, do: Enum.map(AchievementIndex.definition(@celestion).checklist, & &1.object_id)

  defp hand_in(state, quest_id) do
    {state, effects} = Engine.handle(state, {:quest_complete, quest_id}, @now)

    told =
      for {:send, %ServerAchievementUpdate{achievements: rows}} <- effects,
          %{achievement_id: @celestion} = row <- rows,
          do: row

    saved =
      for {:save_achievements, rows} <- effects,
          %{achievement_id: @celestion} = row <- rows,
          do: row

    {state, told, saved}
  end

  test "each quest is one more for the client, and its own bit in the database" do
    # (the third, the first, and the second row: the number does not depend on which)
    [first, second, third | _] = quests()

    {state, [told], [saved]} = hand_in(engine(), third)
    assert {told.data0, saved.data0} == {1, 0b100}
    {state, [told], [saved]} = hand_in(state, first)
    assert {told.data0, saved.data0} == {2, 0b101}
    # the same quest again is nothing new
    assert {^state, [], []} = hand_in(state, first)
    {state, [told], [saved]} = hand_in(state, second)
    assert {told.data0, told.data1, saved.data0} == {3, 0, 0b111}

    # a later login: the bits come back from the database, and the list has the count
    again = engine([Map.take(saved, [:achievement_id, :data0, :data1, :date_completed])])

    assert %{data0: 3} =
             Enum.find(
               Achievements.client_entries(again.achievements),
               &(&1.achievement_id == @celestion)
             )

    assert Achievements.rows(again.achievements) ==
             Achievements.rows(state.achievements)
             |> Enum.filter(&(&1.achievement_id == @celestion))
  end

  test "the fifteenth quest completes it, and the count goes no higher" do
    {state, last} =
      quests()
      |> Enum.take(15)
      |> Enum.reduce({engine(), nil}, fn quest, {state, _} ->
        {state, [told], _} = hand_in(state, quest)
        {state, told}
      end)

    assert last.data0 == 15
    assert last.date_completed == @now
    assert Achievements.completed?(state.achievements, @celestion)
  end

  test "whatever the client reads as a number is told as a number, whatever it reads as bits as bits" do
    wrong =
      for %{style: :checklist} = d <- AchievementIndex.all(),
          full = %{data0: bits(d, 0), data1: bits(d, 32), completed_at: nil},
          told = Achievements.client_entry(d.id, full),
          number = min(length(d.checklist), Achievements.needed(d)),
          expected =
            if(d.type_id in @client_bits, do: {full.data0, full.data1}, else: {number, 0}),
          {told.data0, told.data1} != expected,
          do: {d.type_id, d.id}

    assert wrong == []
  end

  test "the login list carries it" do
    [first | _] = quests()
    {state, _, _} = hand_in(engine(), first)
    list = %ServerAchievementList{achievements: Achievements.client_entries(state.achievements)}
    assert %{data0: 1} = Enum.find(list.achievements, &(&1.achievement_id == @celestion))
  end

  defp bits(definition, from) do
    for %{bit: bit} when bit in from..(from + 31) <- definition.checklist, reduce: 0 do
      acc -> Bitwise.bor(acc, Bitwise.bsl(1, bit - from))
    end
  end
end
