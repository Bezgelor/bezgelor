defmodule BezgelorWorld.Quest.TrialOfJusticeTest do
  @moduledoc """
  Trial of Justice (6343, Wilderrun; GitHub #1525). The accused
  and Gallus said nothing, and a no on a Judgment Panel counted for nothing. Driven as the player does it: talk to the
  accused, use the panel, answer its question.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Scripts.TrialOfJustice

  @moduletag timeout: 300_000

  @quest 6343
  @at {1330.4, -720.3, -1856.5}
  @panels [48_653, 48_654, 48_655]
  @started 3
  @yes 1
  @no 0

  setup do
    id = 63_430 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 865_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TrialOfJustice, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  defp start(%{zone: zone, id: id}, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 0,
      objectives: objectives,
      reset: nil
    })

    enter(zone, connection(), id: id, position: @at, character: [level: 35], health: 100_000)
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp unit(zone, creature_id) do
    [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, @at, 30.0)
    guid
  end

  # The panel's window opens and the client answers.
  defp judge(zone, player, n, answer) do
    %{question: spell4_id} = Enum.at(TrialOfJustice.cases(), n)
    Instance.activate_unit(zone, player, unit(zone, Enum.at(@panels, n)))

    {:ok, cast_id, _} =
      spell4_id |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, player, cast_id, @started)
    Instance.client_side_interaction(zone, player, cast_id, answer)
  end

  defp said(zone),
    do: for({_, {:say, {:creature_id, who}, {:text_id, id}}} <- actions(zone), do: {who, id})

  defp announced(zone),
    do:
      for({_, {:packet, _, %ServerChat{channel_type: 23, text: text}}} <- actions(zone), do: text)

  defp text(id) do
    {:ok, text} = BezgelorData.get_text(id)
    text
  end

  test "the cases are the quest's steps and the client's questions" do
    {:ok, info} = Info.get(@quest)
    ids = Enum.map(info.objectives, & &1.id)

    for {c, csi} <- Enum.zip(TrialOfJustice.cases(), 867..869) do
      assert Enum.at(ids, c.verdict) == c.objective
      assert Enum.at(info.objectives, c.talk).data == c.accused
      {:ok, spell4} = Store.get(:spells, c.question)

      assert %{id: ^csi, interactionType: 4} =
               BezgelorWorld.Zone.ClientSideInteractions.row(spell4)
    end
  end

  test "a yes, a no and a yes judge the three cases, and each is answered",
       %{zone: zone, id: id} = c do
    player = start(c, [0, 0, 0, 0, 0, 0])

    for {the_case, answer} <- Enum.zip(TrialOfJustice.cases(), [@yes, @no, @yes]) do
      n = div(the_case.talk, 2)
      Instance.entity_interact(zone, player, unit(zone, the_case.accused))

      assert eventually(fn -> Enum.at(quest(id).objectives, the_case.talk) > 0 end, 3_000)

      for line <- the_case.lines,
          do: assert(eventually(fn -> {the_case.accused, line} in said(zone) end, 6_000))

      judge(zone, player, n, answer)
      assert eventually(fn -> Enum.at(quest(id).objectives, the_case.verdict) > 0 end, 3_000)

      {{gallus, accused}, {other, _}} =
        if answer == @yes, do: {the_case.yes, the_case.no}, else: {the_case.no, the_case.yes}

      assert eventually(fn -> {the_case.accused, accused} in said(zone) end, 6_000)
      assert {28_225, gallus} in said(zone)
      refute {28_225, other} in said(zone)
    end

    assert %{state: 2} = quest(id)
    assert eventually(fn -> text(442_867) in announced(zone) end, 6_000)
    assert announced(zone) == [text(442_866), text(442_867)]
    assert script_errors(zone) == []
  end

  test "a window the player walked away from is no judgment", %{zone: zone, id: id} = c do
    player = start(c, [1, 0, 0, 0, 0, 0])
    %{question: spell4_id} = hd(TrialOfJustice.cases())
    Instance.activate_unit(zone, player, unit(zone, hd(@panels)))

    {:ok, cast_id, _} =
      spell4_id |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, player, cast_id, @started)
    {x, y, z} = @at
    Instance.player_moved(zone, player, {x - 8.0, y, z}, nil)
    Instance.client_side_interaction(zone, player, cast_id, @no)
    _ = Instance.info(zone)

    assert %{objectives: [1, 0 | _]} = quest(id)
    assert said(zone) == []
  end

  test "the first case is announced as the quest is taken", %{zone: zone} = c do
    player = start(c, [0, 0, 0, 0, 0, 0])
    trigger(zone, "TrialOfJustice", :on_quest_state_change, [%{guid: player}, @quest, 1, nil])
    assert eventually(fn -> announced(zone) == [text(442_864)] end, 3_000)
  end
end
