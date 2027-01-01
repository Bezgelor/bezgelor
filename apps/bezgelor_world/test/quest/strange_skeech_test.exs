defmodule BezgelorWorld.Quest.StrangeSkeechTest do
  @moduledoc """
  "Strange Skeech" (7720, Exiles) and "The Prime Skeech" (7721, Dominion), Farside (report 3444, GitHub #2930). With the
  five Skeech Remains shielded and the camp reached, using the Operating Table counted nothing, so the quest could not be
  turned in.

  The five steps, in order (7720; 7721 has the same with ids of its own):

    * 14074, ActivateTargetGroupChecklist, count 5: "Place a decontamination shield around Skeech Remains";
    * 14078, EnterArea, sequential: "Return to the Cascade Cliffs";
    * 14170, Unknown10, hidden, count 5, with neither `data` nor TargetGroup nor marker;
    * 14079, ActivateEntity 38423, sequential: "Reassemble the Skeech Remains" on the Operating Table;
    * 14182, TalkTo Lucent, sequential.

  A sequential step waits for every required step before it, a hidden one too: the server (`QuestLog.can_update?/4`) and the
  client (WildStar64.exe 0x140553790) alike. The hidden step was one that finishes with the others (`Info.undriven?/1`), and
  the others waited for it. Its units are known: the Skeech Remains 38413 are in view while their bit of it is clear
  (prerequisite 14897).

  Lucent stands at the table only for a player who has used it, until he is met in the Progenitor's Hideaway ("He's Lost
  It", 7726 and 7727; GitHub #4908). He stood there from the start, and the Exiles' one on 16 more places of Farside.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{ChecklistIndex, Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.{PlayerQuests, VisibilityGates}

  @remains 38_413
  @table 38_423
  @farside 1421
  @checklist_bit 94
  @either 11
  # The steps' places in the quests.
  @shield 0
  @hidden 2

  @quests [
    # The camp is the marker of "Return to ..." (WorldLocation2 30472 and 30473), 1 m wide.
    %{
      id: 7720,
      hidden: 14_170,
      faction: 167,
      camp: {1094.78, -919.84, -1276.51},
      lucent: 37_899,
      table: {1101.0, -1261.0},
      last: 7726,
      receiver: 54_731
    },
    %{
      id: 7721,
      hidden: 14_169,
      faction: 166,
      camp: {1091.98, -918.19, -1821.43},
      lucent: 37_901,
      table: {1073.0, -1827.0},
      last: 7727,
      receiver: 37_895
    }
  ]

  defp player(character, %{id: id, faction: faction}, progress, extra \\ %{}) do
    saved = Map.merge(%{id: id, state: 1, flags: 2, objectives: progress, reset: nil}, extra)

    %{
      character: %{
        id: character.id,
        level: 31,
        total_xp: 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: faction
      },
      quests: QuestLog.new([saved]),
      guid: 1
    }
  end

  defp quest(info, %{id: id}), do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == id))
  defp progress(info, q), do: quest(info, q).objectives

  # The remains with the checklist indices `bits`, each used once.
  defp shield(info, bits) do
    Enum.reduce(bits, {info, []}, fn bit, {info, out} ->
      {info, more} = PlayerQuests.activated(info, @remains, 1_073_800_000 + bit, bit)
      {info, out ++ more}
    end)
  end

  # What the client is told of the quest's steps: `{index, progress}`.
  defp told(out, %{id: id}) do
    for {:player, :server_quest_objective_update, data} <- out,
        {:ok, ^id, r} = PacketReader.read_bits(PacketReader.new(data), 15),
        {:ok, index, r} = PacketReader.read_bits(r, 32),
        {:ok, progress, _} = PacketReader.read_bits(r, 32),
        do: {index, progress}
  end

  # The steps (quest, index) whose checklist bit a prerequisite reads.
  defp bits_read(id) do
    {:ok, row} = Store.get_prerequisite(id)

    Enum.flat_map(0..2, fn n ->
      object = Map.get(row, :"objectId#{n}")

      case Map.get(row, :"prerequisiteTypeId#{n}") do
        @checklist_bit -> [{object, Map.get(row, :"value#{n}")}]
        @either -> bits_read(object)
        _ -> []
      end
    end)
  end

  setup do
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  describe "the hidden step" do
    test "is the checklist the remains are shown by, of as many as the visible step" do
      {:ok, remains} = Store.get_creature_full(@remains)

      assert Enum.sort(bits_read(remains.prerequisiteIdVisibility)) ==
               for(q <- @quests, do: {q.id, @hidden})

      for q <- @quests do
        {:ok, %{objectives: objectives}} = Info.get(q.id)
        hidden = Enum.at(objectives, @hidden)
        assert hidden.id == q.hidden
        assert Info.hidden?(hidden) and Info.checklist?(hidden) and not Info.optional?(hidden)
        assert hidden.count == Enum.at(objectives, @shield).count
        assert ObjectiveRules.designed_use_units(q.hidden) == [@remains]
        refute Info.undriven?(hidden)
      end
    end

    test "each of the remains in Farside has a bit of its own" do
      {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@farside)
      remains = Enum.filter(spawns, &(&1.creature_id == @remains))
      bits = remains |> ChecklistIndex.assign() |> Enum.map(& &1.quest_checklist_idx)

      assert length(remains) >= 5
      assert Enum.sort(bits) == Enum.to_list(0..(length(remains) - 1))
    end
  end

  describe "Lucent" do
    test "stands once, at his side's Operating Table" do
      {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(@farside)
      spawns = captured ++ DesignedSpawns.for_world(@farside)

      for %{lucent: lucent, table: {x, z}} <- @quests do
        assert [[at_x, _, at_z]] =
                 for(%{creature_id: ^lucent, position: at} <- spawns, do: at)

        assert :math.sqrt((at_x - x) ** 2 + (at_z - z) ** 2) < 6.0
      end
    end

    test "is in view from the use of the table until he is met in the Hideaway" do
      for q <- @quests do
        gate = VisibilityGates.gate(q.lucent)
        sees = fn quests -> VisibilityGates.shown?(gate, QuestLog.new(quests)) end

        held = fn id, progress ->
          %{id: id, state: 1, flags: 2, objectives: progress, reset: nil}
        end

        done = %{id: q.id, state: 3, objectives: []}

        refute sees.([]), "#{q.id}: before the quest"
        refute sees.([held.(q.id, [5, 1, 5, 0, 0])]), "#{q.id}: before the table is used"
        assert sees.([held.(q.id, [5, 1, 5, 1, 0])]), "#{q.id}: after it"
        assert sees.([done]), "#{q.id}: handed in"
        assert sees.([done, held.(q.last, [1, 0, 0, 0, 0])]), "#{q.last}: on the way"
        refute sees.([done, held.(q.last, [1, 1, 0, 0, 0])]), "#{q.last}: met in the Hideaway"
        refute sees.([done, %{id: q.last, state: 3, objectives: []}]), "#{q.last}: handed in"
      end
    end
  end

  for q <- @quests do
    @q q

    test "#{q.id} is done from the first remains to the hand-in", %{character: c} do
      info = player(c, @q, [0, 0, 0, 0, 0])

      {info, out} = shield(info, [3])
      assert progress(info, @q) == [1, 0, 1, 0, 0]
      assert Enum.sort(told(out, @q)) == [{@shield, 0b1000}, {@hidden, 0b1000}]

      # The same remains again count nothing.
      {info, _out} = shield(info, [3])
      assert progress(info, @q) == [1, 0, 1, 0, 0]

      # The table waits for the rest.
      {info, _out} = PlayerQuests.activated(info, @table, 1_073_900_000, 0)
      assert progress(info, @q) == [1, 0, 1, 0, 0]

      {info, _out} = shield(info, [4, 7, 9, 12])
      assert progress(info, @q) == [5, 0, 5, 0, 0]

      {info, _out} = PlayerQuests.moved(info, @farside, @q.camp)
      assert progress(info, @q) == [5, 1, 5, 0, 0]

      {info, _out} = PlayerQuests.activated(info, @table, 1_073_900_000, 0)
      assert progress(info, @q) == [5, 1, 5, 1, 0]

      {info, _out} = PlayerQuests.interacted(info, @q.lucent, 1_073_900_001)
      assert quest(info, @q).state == QuestLog.state(:achieved)

      {info, _out} =
        PlayerQuests.complete(info, @q.id, 0, false, %{visible_creatures: [@q.receiver]})

      assert QuestLog.quest_state(info.quests, @q.id) == QuestLog.state(:completed)
    end

    test "#{q.id} saved before the hidden step was counted goes on", %{character: c} do
      bits = 0b1001010011000

      # At the table, as in the report: the remains were counted for the visible step alone.
      info = player(c, @q, [5, 1, 0, 0, 0], %{checklist: %{@shield => bits}})
      assert progress(info, @q) == [5, 1, 5, 0, 0]
      {:ok, %{objectives: objectives}} = Info.get(@q.id)

      assert QuestLog.wire_progress(quest(info, @q), Enum.at(objectives, @hidden), @hidden) ==
               bits

      {info, _out} = PlayerQuests.activated(info, @table, 1_073_900_000, 0)
      {info, _out} = PlayerQuests.interacted(info, @q.lucent, 1_073_900_001)
      assert quest(info, @q).state == QuestLog.state(:achieved)

      # Among the remains: two of five.
      info = player(c, @q, [2, 0, 0, 0, 0], %{checklist: %{@shield => 0b11}})
      assert progress(info, @q) == [2, 0, 2, 0, 0]
      {info, _out} = shield(info, [2, 3, 4])
      assert progress(info, @q) == [5, 0, 5, 0, 0]
    end
  end
end
