defmodule BezgelorWorld.Quest.ContractsTest do
  @moduledoc """
  Report 2860: at the Contract Board in Thayd the player chose Troubleshooter (9894) and the server refused it with
  `no_quest_giver`: no creature gives a contract, the board (Creature2 69721) only shows them.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Contracts, Info, QuestLog, Relations}

  @board 69_721
  @exile 167
  @troubleshooter 9894

  # What a run of some content does: Troubleshooter, Going On an Adventure! and Dungeon Delver.
  @content [9894, 9910, 9929]
  # Collecting from a creature list, and Frosty Souls, whose creatures are named by faction.
  @collect [9895, 9911, 9913, 9914, 9939, 9951, 10_104, 10_514]
  # Kills: Suicidal Smackdown names five creatures, Prime Executioner a rank, the others a race.
  @races [9880, 9881, 9883, 9885, 9947, 9950, 9952, 10_102, 10_103]
  @kills [9940, 10_107 | @races]
  # World Renowned, Time Out, Triple Threat, Multiplicity, Five by Five, Choose Your Own Adventure, Guarding the Grove.
  @deeds [9935, 9936, 9937, 9938, 9890, 9948, 9893]
  @counted Enum.sort(@content ++ @collect ++ @kills ++ @deeds)

  defp ctx(visible, level \\ 50) do
    %{
      visible_creatures: MapSet.new(visible),
      level: level,
      race: 1,
      class: 1,
      faction: @exile,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-20 12:00:00Z]
    }
  end

  defp contracts do
    for %{type: 13} = row <- Store.list(:quests), do: Map.get(row, :id) || Map.get(row, :ID)
  end

  defp achieved(id) do
    {:ok, info} = Info.get(id)
    done = for o <- info.objectives, do: Info.max_progress(o)
    %QuestLog{quests: %{id => %{id: id, state: 2, flags: 0, objectives: done, reset: nil}}}
  end

  test "no creature gives or receives a contract" do
    ids = contracts()
    assert length(ids) == 55

    for id <- ids do
      {:ok, info} = Info.get(id)
      assert Info.contract?(info), "#{id}"
      assert Relations.givers(id) == [] and Relations.receivers(id) == [], "#{id}"
    end
  end

  test "Troubleshooter is taken at the board and nowhere else" do
    assert {:ok, log, _events} = QuestLog.accept(QuestLog.new(), @troubleshooter, ctx([@board]))
    assert %{state: 1} = log.quests[@troubleshooter]

    assert {:error, :no_contract_board} =
             QuestLog.accept(QuestLog.new(), @troubleshooter, ctx([72_177]))

    assert {:error, :prerequisites} =
             QuestLog.accept(QuestLog.new(), @troubleshooter, ctx([@board], 49))
  end

  test "it is handed in at the board, pays its bag, and comes back the next day" do
    log = achieved(@troubleshooter)

    assert {:error, :no_contract_board} =
             QuestLog.complete(log, @troubleshooter, 0, false, ctx([72_177]))

    assert {:ok, log, events} = QuestLog.complete(log, @troubleshooter, 0, false, ctx([@board]))
    assert {:item, 92_282, 1} in events
    assert {:error, :not_reset} = QuestLog.accept(log, @troubleshooter, ctx([@board]))

    later = %{ctx([@board]) | now: ~U[2026-12-22 12:00:00Z]}
    assert {:ok, _log, _events} = QuestLog.accept(log, @troubleshooter, later)
  end

  test "only contracts whose step the server counts are given out" do
    {yes, no} =
      Enum.split_with(
        contracts(),
        &match?({:ok, _, _}, QuestLog.accept(QuestLog.new(), &1, ctx([@board])))
      )

    assert Enum.sort(yes) == @counted

    for id <- no do
      assert {:error, :contract_not_counted} =
               QuestLog.accept(QuestLog.new(), id, ctx([@board])),
             "#{id}"
    end
  end

  test "a fifth contract is refused, and contracts do not fill the quest log" do
    {four, [fifth | _]} = Enum.split(@counted, Contracts.max_active())

    log =
      Enum.reduce(four, QuestLog.new(), fn id, log ->
        {:ok, log, _} = QuestLog.accept(log, id, ctx([@board]))
        log
      end)

    assert QuestLog.counted_active(log) == 0
    assert {:error, :too_many_contracts} = QuestLog.accept(log, fifth, ctx([@board]))
  end

  test "an ordinary quest is not taken at the board" do
    assert {:error, :no_quest_giver} = QuestLog.accept(QuestLog.new(), 3886, ctx([@board]))
  end
end
