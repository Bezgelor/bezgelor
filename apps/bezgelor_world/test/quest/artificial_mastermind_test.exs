defmodule BezgelorWorld.Quest.ArtificialMastermindTest do
  @moduledoc """
  "Artificial Mastermind" (Quest2 7212, Malgrave, the Wreck of the Novus; GitHub #3586, report 3949): RIX, the
  AI the quest is about, was nowhere in the wreck, and its reformed copy stood in Shinysand Oasis before the quest.

  What three recordings of the retail quest show (https://www.youtube.com/watch?v=PsMPumgQ570&t=525 and two more, see
  docs/design/designed-values.md, Quests): a hologram by the terminal of the step, its lines, and its end.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Communicator, MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.ArtificialMastermind, as: Script

  @moduletag timeout: 400_000

  @before 7211
  @quest 7212
  @terminals [34_786, 34_787, 34_788, 34_789]
  @alpha 42_366
  @beta 42_367
  @delta 42_368
  @sector_4 34_774
  @reformed 34_791
  @unplugged 42_369
  @dead 42_100
  @holograms [@alpha, @beta, @delta, @sector_4, @reformed, @dead]

  @far_off {1930.0, -1041.0, 4004.0}

  setup_all do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 935_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, 34_786, Script, nil},
          {:creature, 34_787, Script, nil},
          {:creature, @delta, Script.Delta, nil},
          {:quest, @quest, Script.End, nil}
        ],
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "each hologram stands where its step is", %{zone: zone} do
    for {hologram, terminal, reach} <- [
          {@alpha, 34_786, 7.0},
          {@beta, 34_787, 6.0},
          {@delta, 34_789, 28.0}
        ] do
      [stands] = units(zone, hologram)
      [at] = units(zone, terminal)
      assert distance(stands.entity.position, at.entity.position) < reach
    end

    assert [_] = units(zone, @sector_4)
  end

  test "who stands there changes with the quest", %{zone: zone} do
    # The dead RIX lies on its cushion throughout, as in the recordings.
    assert seen(zone, []) == [@sector_4, @dead]
    assert seen(zone, [{@before, :accepted, [0]}]) == [@alpha, @sector_4, @dead]
    done = {@before, :completed, [1]}
    assert seen(zone, [done]) == [@alpha, @sector_4, @dead]
    assert seen(zone, [done, {@quest, :accepted, [0, 0, 0, 0]}]) == [@alpha, @sector_4, @dead]
    assert seen(zone, [done, {@quest, :accepted, [1, 0, 0, 0]}]) == [@beta, @sector_4, @dead]
    assert seen(zone, [done, {@quest, :accepted, [1, 1, 0, 0]}]) == [@delta, @sector_4, @dead]
    assert seen(zone, [done, {@quest, :accepted, [1, 1, 1, 0]}]) == [@sector_4, @dead]
    assert seen(zone, [done, {@quest, :achieved, [1, 1, 1, 1]}]) == [@reformed, @dead]
    # Also for a player who did the quest before.
    assert seen(zone, [done, {@quest, :completed, [1, 1, 1, 1]}]) == [@reformed, @dead]
    assert seen(zone, [{@quest, :completed, []}]) == [@reformed, @dead]
  end

  test "the four terminals do the four steps in turn, and RIX ends with the last", %{zone: zone} do
    id = character([{@before, :completed, [1]}, {@quest, :accepted, [0, 0, 0, 0]}])
    guid = enter(zone, connection(), id: id, position: @far_off, character: [level: 41])

    for {terminal, step} <- Enum.with_index(@terminals) do
      [%{entity: %{guid: unit, position: at}}] = units(zone, terminal)
      Instance.update_entity_position(zone, guid, at)
      Instance.activate_unit(zone, guid, unit)

      want = List.duplicate(1, step + 1) ++ List.duplicate(0, 3 - step)

      assert eventually(fn -> objectives(id) == want end, 8_000),
             inspect({terminal, objectives(id)})
    end

    assert eventually(fn -> state(id) == QuestLog.state(:achieved) end, 5_000)
    assert eventually(fn -> unplugged(zone) != [] end, 3_000)
    [%{entity: %{guid: rix, position: {x, _, z}}} = creature] = unplugged(zone)
    assert {Float.round(x, 1), Float.round(z, 1)} == {2052.5, 4095.1}
    assert creature.spawn_def[:only_for] == guid
    assert await_line(rix) == 440_708
    assert eventually(fn -> unplugged(zone) == [] end, 15_000)
  end

  test "RIX speaks up at the terminal of the step only", %{zone: zone} do
    [%{entity: %{guid: alpha}}] = units(zone, @alpha)
    [%{entity: %{guid: beta}}] = units(zone, @beta)
    [%{entity: %{position: by_alpha}}] = units(zone, 34_786)
    [%{entity: %{position: by_beta}}] = units(zone, 34_787)
    speaks_again(zone)

    player(zone, [{@before, :accepted, [0]}], by_alpha)
    refute_line(alpha)
    player(zone, [{@quest, :accepted, [0, 0, 0, 0]}], by_alpha)
    assert await_line(alpha) == 389_760
    player(zone, [{@quest, :accepted, [1, 0, 0, 0]}], by_beta)
    assert await_line(beta) == 389_761

    # Who comes up in the 15 s after a line starts no second one.
    player(zone, [{@quest, :accepted, [1, 0, 0, 0]}], by_beta)
    refute_line(beta)
    assert_action(zone, {:timer, :spoken, 15_000})
    speaks_again(zone)
    player(zone, [{@quest, :accepted, [1, 0, 0, 0]}], by_beta)
    assert await_line(beta) == 389_761
  end

  test "three lines, one after another, as a player comes into sector 5", %{zone: zone} do
    [%{entity: %{guid: delta, position: {x, y, z}}}] = units(zone, @delta)

    comes_in = fn conn ->
      enter_at(zone, conn, [{@quest, :accepted, [1, 1, 0, 0]}], {x, y, z - 10.0})
    end

    since = System.monotonic_time(:millisecond)

    comes_in.(connection())
    assert await_line(delta, 15_000) == 389_763
    # Who comes in while it speaks hears the rest: it does not start again.
    comes_in.(silent())
    assert await_line(delta, 15_000) == 389_767
    assert await_line(delta, 15_000) == 390_476
    # And who comes in after its last line hears all three.
    comes_in.(silent())
    assert for(_ <- 1..3, do: await_line(delta, 15_000)) == Script.Delta.lines()
    refute_line(delta, 6_000)

    # (The pause as the zone kept it: a packet can reach the test late.)
    said =
      for %{at: at, action: {:say, :self, {:line, _}}} <-
            Enum.reverse(Instance.scripts(zone, :log)),
          at >= since,
          do: at

    assert [first, second, third | _] = said
    assert second - first >= 4_300 and third - second >= 4_300
    assert_action(zone, {:timer, :line, 4_400, _})
  end

  test "all its lines are the client's" do
    for id <- [389_760, 389_761, 440_708 | Script.Delta.lines()],
        do: assert({:ok, <<_, _::binary>>} = BezgelorData.get_text(id))
  end

  test "the scripts are bound" do
    for terminal <- [34_786, 34_787],
        do: assert([{Script, _}] = Registry.lookup(:creature, terminal))

    assert [{Script.Delta, _}] = Registry.lookup(:creature, @delta)
    assert Enum.any?(Registry.lookup(:quest, @quest), &match?({Script.End, _}, &1))
  end

  test "Sheriff Steambolt's call to the main controls waits on the third terminal" do
    log = fn objectives -> QuestLog.new([%{id: @quest, state: 1, objectives: objectives}]) end
    # CommunicatorMessages 4319: quest 7212, state 7. The client rings it by itself.
    refute Communicator.quest_condition?(log.([1, 1, 0, 0]), @quest, 7)
    assert Communicator.quest_condition?(log.([1, 1, 1, 0]), @quest, 7)
  end

  # The pause after a line is over at both terminals.
  defp speaks_again(zone) do
    for %{module: Script, id: id} <- script_list(zone),
        do: :ok = Instance.scripts(zone, {:trigger, id, :on_timer, [:spoken, nil]})
  end

  defp units(zone, creature_id),
    do: creatures_of(zone, creature_id, {1900.0, -1000.0, 4080.0}, 420.0)

  defp unplugged(zone), do: units(zone, @unplugged)

  defp seen(zone, quests) do
    guid = player(zone, quests, @far_off)
    hidden = Instance.hidden_units(zone, guid)

    for id <- @holograms,
        unit <- units(zone, id),
        not MapSet.member?(hidden, unit.entity.guid),
        do: id
  end

  defp player(zone, quests, at), do: enter_at(zone, connection(), quests, at)

  defp enter_at(zone, conn, quests, at),
    do: enter(zone, conn, id: character(quests), position: at, character: [level: 41])

  # A connection that tells the test nothing.
  defp silent, do: spawn_link(fn -> Process.sleep(:infinity) end)

  defp character(quests) do
    id = 93_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {quest, state, done} <- quests do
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
  defp objectives(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives])

  defp distance({a, _, b}, {c, _, d}), do: :math.sqrt((a - c) ** 2 + (b - d) ** 2)

  # The next bubble of `unit`: its text.
  defp await_line(unit, timeout \\ 5_000) do
    receive do
      {:sent, :server_story_text_unit, data, _} ->
        case line(data) do
          {^unit, text_id} -> text_id
          _ -> await_line(unit, timeout)
        end
    after
      timeout -> flunk("no line within #{timeout} ms")
    end
  end

  defp refute_line(unit, timeout \\ 1_500) do
    receive do
      {:sent, :server_story_text_unit, data, _} ->
        case line(data) do
          {^unit, text_id} -> flunk("said #{text_id}")
          _ -> refute_line(unit, timeout)
        end
    after
      timeout -> :ok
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
