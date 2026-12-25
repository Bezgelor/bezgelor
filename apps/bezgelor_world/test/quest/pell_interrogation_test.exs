defmodule BezgelorWorld.Quest.PellInterrogationTest do
  @moduledoc """
  "Pell Interrogation" (Quest2 5500, Exile, Galeras, XAS Forward Camp; GitHub #3443, report 3812): the captive was in no
  cage, and the giver, the cage itself (Creature2 16838), stood 21 m from the captured one, beside Armin.

  What a recording of the retail quest shows (https://www.youtube.com/watch?v=zleXBuwP5eE&t=343): one cage, empty until
  "Taken Away" (4508) is achieved, then lit with the captive in it, before, on and after 5500; one Armin.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CaptivePell

  @moduletag timeout: 300_000

  @taken_away 4508
  @quest 5500
  @empty_cage 16_853
  @cage 16_838
  @captive 16_600
  @armin 16_594
  @later_armin 16_814
  @units [@empty_cage, @cage, @captive, @armin, @later_armin]
  # Where the player of report 3812 stood.
  @reporter {5615.9, -1013.0, -2432.0}
  @at_the_cage {5622.0, -1012.9, -2453.4}

  setup_all do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 934_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, @captive, CaptivePell, nil},
          {:quest, @quest, CaptivePell.Taken, nil}
        ],
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "one cage and one Armin place, whichever copy a player sees", %{zone: zone} do
    [empty] = units(zone, @empty_cage)
    [cage] = units(zone, @cage)
    [captive] = units(zone, @captive)
    [armin] = units(zone, @armin)
    [later] = units(zone, @later_armin)

    assert cage.entity.position == empty.entity.position
    assert cage.entity.rotation == empty.entity.rotation
    # Both are Platforms, as the capture has the empty one, and stay at their height.
    assert {empty.spawn_def.entity_type, cage.spawn_def.entity_type} == {11, 11}
    assert empty.spawn_def.keep_height and cage.spawn_def.keep_height

    {x, y, z} = cage.entity.position
    assert {^x, floor, ^z} = captive.entity.position
    assert_in_delta floor - y, 0.65, 0.3
    assert captive.spawn_def.keep_height

    assert later.entity.position == armin.entity.position
    assert later.entity.rotation == armin.entity.rotation
    # A Dominion player can kill him, and the other copy is hidden from who needs him.
    assert later.spawn_def.respawn_time_ms > 0
  end

  test "the camp changes as Taken Away is achieved, and stays so", %{zone: zone} do
    before = [@empty_cage, @armin]
    from_then_on = [@cage, @captive, @later_armin]

    assert seen(zone, player(zone, [])) == Enum.sort(before)
    assert seen(zone, player(zone, [{@taken_away, :accepted}])) == Enum.sort(before)
    assert seen(zone, player(zone, [{@taken_away, :achieved}])) == Enum.sort(from_then_on)
    assert seen(zone, player(zone, [{@taken_away, :completed}])) == Enum.sort(from_then_on)

    after_both = [{@taken_away, :completed}, {@quest, :completed}]
    assert seen(zone, player(zone, after_both)) == Enum.sort(from_then_on)
  end

  test "the cage gives the quest, achieved at once, and the later Armin takes it in", %{
    zone: zone
  } do
    id = character([{@taken_away, :completed}])
    guid = enter(zone, connection(), id: id, position: @reporter, character: [level: 19])

    Instance.quest_accept(zone, guid, @quest)
    assert eventually(fn -> state(id) == QuestLog.state(:achieved) end, 5_000), inspect(state(id))
    assert seen(zone, guid) == Enum.sort([@cage, @captive, @later_armin])

    Instance.quest_complete(zone, guid, @quest, 0, false)

    assert eventually(fn -> state(id) == QuestLog.state(:completed) end, 5_000),
           inspect(state(id))

    assert seen(zone, guid) == Enum.sort([@cage, @captive, @later_armin])
  end

  test "a line every 15 s, in a bubble, for those who see the captive", %{zone: zone} do
    every = {:timer, :rant, 15_000}
    assert CaptivePell.on_load(nil) == [every]
    assert [{:say, :self, {:line, id}}, ^every] = CaptivePell.on_timer(:rant, nil, nil)
    assert id in CaptivePell.lines()

    captive = quiet(zone)
    player(zone, [{@taken_away, :completed}])
    # Another player at the same place, whose cage is still empty.
    test = self()
    other = connection(spawn_link(fn -> relay(test, captive) end))
    enter(zone, other, id: character([]), position: @reporter, character: [level: 19])

    trigger(zone, "CaptivePell", :on_timer, [:rant, nil])
    assert await_line(captive) in CaptivePell.lines()
    refute_receive :heard_by_the_other, 1_000
  end

  test "it answers a player who takes the quest at the cage, and nobody farther off", %{
    zone: zone
  } do
    captive = quiet(zone)
    id = character([{@taken_away, :completed}])
    guid = enter(zone, connection(), id: id, position: @at_the_cage, character: [level: 19])
    Instance.quest_accept(zone, guid, @quest)
    assert await_line(captive) in CaptivePell.lines()

    # The zone lets the quest be taken from farther off too (a group member's share has no place at all).
    far = character([{@taken_away, :completed}])
    guid = enter(zone, connection(), id: far, position: @reporter, character: [level: 19])
    Instance.quest_accept(zone, guid, @quest)

    assert eventually(fn -> state(far) == QuestLog.state(:achieved) end, 5_000),
           inspect(state(far))

    refute_receive {:sent, :server_story_text_unit, _, _}, 1_000
  end

  test "both scripts are bound" do
    assert [{CaptivePell, _}] = Registry.lookup(:creature, @captive)
    assert Enum.any?(Registry.lookup(:quest, @quest), &match?({CaptivePell.Taken, _}, &1))
  end

  test "its three lines are texts of the client, and three different ones" do
    texts = for id <- CaptivePell.lines(), {:ok, text} <- [BezgelorData.get_text(id)], do: text

    assert [_, _, _] = Enum.uniq(texts)
    assert Enum.all?(texts, &(&1 != ""))
  end

  # The captive's id, its own timer held: it speaks when the test has it speak.
  defp quiet(zone) do
    %{id: script} = script(zone, "CaptivePell")
    # (0: also one that is about to fire)
    hold_timers(zone, script, 0)
    [%{entity: %{guid: captive}}] = units(zone, @captive)
    captive
  end

  defp units(zone, creature_id), do: creatures_of(zone, creature_id, @reporter, 60.0)

  defp seen(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    Enum.sort(
      for id <- @units,
          unit <- units(zone, id),
          not MapSet.member?(hidden, unit.entity.guid),
          do: id
    )
  end

  defp player(zone, quests),
    do:
      enter(zone, connection(),
        id: character(quests),
        position: @reporter,
        character: [level: 19]
      )

  defp character(quests) do
    id = 93_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {quest, state} <- quests do
      done = if quest == @taken_away and state != :accepted, do: [1, 1, 1, 1, 1, 1], else: []

      MemoryStore.save_quest(id, %{
        id: quest,
        state: QuestLog.state(state),
        flags: 2,
        objectives: done,
        reset: nil
      })
    end

    id
  end

  defp state(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :state])

  # The next bubble of `unit`: its text.
  defp await_line(unit) do
    receive do
      {:sent, :server_story_text_unit, data, _} ->
        case line(data) do
          {^unit, text_id} -> text_id
          _ -> await_line(unit)
        end
    after
      5_000 -> flunk("no line within 5 s")
    end
  end

  defp relay(test, unit) do
    receive do
      {:sent, :server_story_text_unit, data, _} ->
        if match?({^unit, _}, line(data)), do: send(test, :heard_by_the_other)
        relay(test, unit)

      _ ->
        relay(test, unit)
    end
  end

  defp line(data) do
    {:ok, text_id, reader} = PacketReader.read_bits(PacketReader.new(data), 32)
    # (a RandomTextLine id and 8 bits)
    {:ok, _, reader} = PacketReader.read_bits(reader, 40)
    {:ok, unit, _} = PacketReader.read_bits(reader, 32)
    {unit, text_id}
  end
end
