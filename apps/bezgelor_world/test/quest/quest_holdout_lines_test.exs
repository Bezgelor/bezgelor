defmodule BezgelorWorld.Quest.QuestHoldoutLinesTest do
  @moduledoc """
  The lines of a quest's holdout (`BezgelorData.QuestHoldouts`, a record's `lines`; said by
  `BezgelorWorld.Scripts.PathHoldout`): each is said at its time, also when another line of the same text is due in the
  same wave, and a line can be a Datachron call (a CommunicatorMessages row) or a story panel to the players who take
  part. The record here is the test's own: a step of the client's tables, played in an empty zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PathHoldout

  defmodule Starter do
    @moduledoc false
    use BezgelorWorld.Script, name: "LinesTestStarter"

    @impl true
    def on_signal({:run, plan, players}, _data, _ctx),
      do: [
        {:start_script, {:quest_holdout, plan.objective_id}, PathHoldout,
         %{plan: plan, participants: players, position: plan.position, beacon: nil}}
      ]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # A step of the client's tables of a Defend event with three waves (581): "Brawn and Brains" (9183), its first step.
  @quest 9183
  @step 17_859
  @place {100.0, 0.0, 100.0}
  @attacker 62_741
  # Two Epsilon Squad scientists, a line of theirs, and Professor Stephanus' Datachron call (CommunicatorMessages)
  @first 57_218
  @second 57_220
  @assistance 596_925
  @call 7_189
  # "The delicious scent of the provisions attracts hungry wildlife. ..." (6606): a text without a speaker
  @panel 281_168

  @patience 30_000

  setup do
    id = 99_000 + 10 * System.unique_integer([:positive])
    for i <- 0..1, do: MemoryStore.reset(id + i)
    on_exit(fn -> for i <- 0..1, do: MemoryStore.reset(id + i) end)
    world_id = 975_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Starter, nil}])
    Application.put_env(:bezgelor_world, :holdout_time_scale, 0.05)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
    {:ok, id: id, zone: zone}
  end

  test "a line names a creature's text, a CommunicatorMessages row, or the text of a story panel" do
    plan = QuestHoldouts.from_record(record())

    assert [
             %{on: :start, message: @call, creature_id: nil, text_id: nil, panel: nil},
             %{on: :start, panel: @panel, creature_id: nil, text_id: nil, message: nil},
             %{on: {:wave, 0}, creature_id: @first, text_id: @assistance, message: nil},
             %{on: {:wave, 0}, creature_id: @second, text_id: @assistance, message: nil}
           ] = plan.lines
  end

  test "two lines of one text due in the same wave are both said, each by its speaker", %{
    id: id,
    zone: zone
  } do
    guid = ready(zone, id)
    run(zone, record(), [guid])

    for speaker <- [@first, @second] do
      assert eventually(fn -> said?(zone, speaker, @assistance) end, @patience), "#{speaker}"
    end
  end

  test "a CommunicatorMessages row is the Datachron call to who takes part", %{id: id, zone: zone} do
    both = Enum.sort([ready(zone, id), ready(zone, id + 1)])
    run(zone, record(), both)
    assert await_call(@call)
    assert [to] = for({_, {:talking_head, to, {:message, @call}}} <- actions(zone), do: to)
    assert Enum.sort(to) == both
  end

  test "a story panel is shown to who takes part, for 5 s", %{id: id, zone: zone} do
    both = Enum.sort([ready(zone, id), ready(zone, id + 1)])
    run(zone, record(), both)
    reader = PacketReader.new(await_packet(:server_story_panel_custom_show, @patience))

    # the text, a random line, no actors, a sound; then the window (1: Default), its time and its style
    {fields, _} =
      Enum.map_reduce([32, 32, 8, 32, 32, 32, 32], reader, fn bits, reader ->
        {:ok, value, reader} = PacketReader.read_bits(reader, bits)
        {value, reader}
      end)

    assert fields == [@panel, 0, 0, 0, 1, 5_000, 0]

    assert [to] = for({_, {:packet, to, %{text_id: @panel}}} <- actions(zone), do: to)
    assert Enum.sort(to) == both
  end

  # (3 is a level the attacker's row cannot give: that has 50 alone)
  for {given, level, whose} <- [{[3, 3], 3, "the record's"}, {nil, 50, "their rows'"}] do
    test "the attackers come at #{whose} levels, #{inspect(given)} being given", %{
      id: id,
      zone: zone
    } do
      {x, y, z} = @place
      # one without a point, one with a point on the ground and one with a height of its own
      record =
        Map.merge(record(), %{
          "levels" => unquote(given),
          "points" => %{"ground" => [x + 9.0, z], "height" => [x, y, z + 9.0]},
          "waves" => [[[@attacker, 1], [@attacker, 1, "ground"], [@attacker, 1, "height"]]]
        })

      run(zone, record, [ready(zone, id)])

      came = fn ->
        levels = for c <- creatures_of(zone, @attacker, @place), do: c.entity.level
        if length(levels) == 3, do: levels
      end

      assert eventually(came, @patience) == List.duplicate(unquote(level), 3)
    end
  end

  defp record do
    {x, y, z} = @place

    %{
      "objective_id" => @step,
      "quest_id" => @quest,
      "name" => "test",
      "place" => [x, y, z],
      "start" => %{"on" => "use", "creature_id" => 56_101},
      "clear_pause_ms" => 1_000,
      "waves" => [[[@attacker, 1]], [[@attacker, 1]], [[@attacker, 1]]],
      "lines" => [
        %{"message" => @call, "at_ms" => 0},
        %{"panel" => @panel, "at_ms" => 0},
        %{
          "on" => "wave",
          "wave" => 1,
          "creature_id" => @first,
          "text_id" => @assistance,
          "at_ms" => 1_000
        },
        %{
          "on" => "wave",
          "wave" => 1,
          "creature_id" => @second,
          "text_id" => @assistance,
          "at_ms" => 2_000
        }
      ]
    }
  end

  # A level 50 player at the place, on the step.
  defp ready(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      checklist: %{},
      reset: nil
    })

    {x, y, z} = @place

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 6.0, y, z + 6.0},
        character: [level: 50, faction_id: 166],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp run(zone, record, guids) do
    [%{id: starter}] = for s <- script_list(zone), s.name == "LinesTestStarter", do: s

    Instance.scripts(
      zone,
      {:trigger, starter, :on_signal, [{:run, QuestHoldouts.from_record(record), guids}, nil]}
    )

    assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
  end

  defp said?(zone, creature_id, text_id),
    do:
      Enum.any?(
        actions(zone),
        &match?({_, {:say, {:creature_id, ^creature_id}, {_, ^text_id}}}, &1)
      )

  # A ServerCommunicatorMessage of the row (15 bits, then whether the client checks its conditions).
  defp await_call(id) do
    {:ok, row, _} =
      PacketReader.read_bits(
        PacketReader.new(await_packet(:server_communicator_message, @patience)),
        15
      )

    row == id or await_call(id)
  end
end
