defmodule BezgelorWorld.Quest.LitanyOfKorolTest do
  @moduledoc """
  "Trial of Devotion" (6342, Fort Vigilance in Wilderrun): a player meditates at a Statue of Korol the Devout, and the priest
  beside it recites the litany. Coming up to a priest did "Listen to the priests recite the Litany of Korol" (15974), and nobody
  recited anything. Times are of a recording of the retail quest (https://www.youtube.com/watch?v=M-RlGqCQxyg&t=1305).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry

  @moduletag timeout: 300_000

  @quest 6342
  @statue 28_382
  # creature_spawns.json: each priest, the statue they stand at and the first of their five lines.
  @visello {49_414, {1260.86, -724.739, -1907.991}, 445_938}
  @servilia {49_415, {1275.225, -724.739, -1918.952}, 445_943}

  setup do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 634_200 + System.unique_integer([:positive]),
        scripts:
          for(
            {module, args} <- Registry.lookup(:creature, @statue),
            do: {:creature, [@statue], module, args}
          ),
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "each statue's priest recites five lines, 6 s apart, and the step is done after them", %{
    zone: zone
  } do
    # (the second one's log was saved between the two steps, with the use of this statue)
    elsewhere = spawn_link(fn -> Process.sleep(:infinity) end)

    players = [
      {player(zone, @servilia, [0, 0]), @servilia},
      {player(zone, @visello, [1, 0], 1, elsewhere), @visello}
    ]

    Process.sleep(1_500)

    for {c, _} <- players,
        do: assert(tl(objectives(c)) == [0], "coming up to the priest did the step")

    pressed = now()

    for {c, {_, at, _}} <- players do
      ClientGate.assert_offered(zone, c.guid, statue(zone, at))
      meditate(zone, c, at)
    end

    for {c, _} <- players, do: assert(eventually(fn -> hd(objectives(c)) == 1 end, 60_000))

    # (both are in the hearing of either player; the test reads the first one's packets)
    {[listened], lines} = Enum.split_with(sent(10, false), &is_integer/1)
    assert listened - pressed > 24_500, "done before the litany was over"

    for {_, {priest, _, text}} <- players do
      speaker = "Vigilant Priest " <> if(priest == 49_414, do: "Visello", else: "Servilia")

      assert for({^speaker, line} <- lines, do: line) ==
               for(id <- text..(text + 4), do: words(id))

      # When each is due, by the script's own order: the packets come later on a busy machine.
      due =
        for {_, {:timer, {:line, _}, ms, {_, id}}} <- actions(zone),
            id in text..(text + 4),
            do: {id, ms}

      assert due == for(i <- 0..4, do: {text + i, i * 6_000})
    end

    for {c, _} <- players, do: assert(eventually(fn -> objectives(c) == [1, 1] end, 60_000))
    assert script_errors(zone) == []
  end

  test "a log left between the two steps has the first one open again when it is loaded" do
    used = [{9_776, {@statue, 1}, 0}]

    saved = fn objectives, state ->
      %{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil, used_units: used}
    end

    for {objectives, state, loaded, kept} <- [{[1, 0], 1, [0, 0], nil}, {[1, 1], 2, [1, 1], used}] do
      quest = QuestLog.new([saved.(objectives, state)]).quests[@quest]
      assert quest.objectives == loaded
      assert quest[:used_units] == kept
    end
  end

  test "nobody recites for a player who has heard the litany or is not on the quest", %{
    zone: zone
  } do
    {_, at, _} = @servilia

    for c <- [player(zone, @servilia, [1, 1], 2), player(zone, @servilia, nil)] do
      meditate(zone, c, at)
      Process.sleep(4_000)
    end

    assert for({_, {:timer, {:line, _}, _, _} = timer} <- actions(zone), do: timer) == []
    assert script_errors(zone) == []
  end

  # A player who has walked up to the priest, within reach of the statue.
  defp player(zone, {priest, statue, _}, objectives, state \\ 1, packets_to \\ self()) do
    id = 63_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: state,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    [%{entity: %{position: {x, y, z}}}] = creatures_of(zone, priest, statue, 10.0)

    guid =
      enter(zone, connection(packets_to),
        id: id,
        position: {x + 7.0, y, z},
        character: [level: 35, faction_id: 166]
      )

    for i <- 7..0//-1, do: Instance.player_moved(zone, guid, {x + i * 0.875, y, z}, nil)
    %{id: id, guid: guid}
  end

  defp statue(zone, at) do
    [statue] = creatures_of(zone, @statue, at, 1.0)
    statue
  end

  defp meditate(zone, c, at),
    do: Instance.activate_unit(zone, c.guid, statue(zone, at).entity.guid, :cast, c.id)

  # What the first player is sent until `count` lines, `{who, text}`, and the end of the step, as the time it came, are there.
  defp sent(0, true), do: []

  defp sent(count, listened?) do
    receive do
      {:sent, op, data, :ok} when op in [:server_chat, :server_chat_npc] ->
        [chat(data) | sent(count - 1, listened?)]

      {:sent, :server_quest_objective_update, data, :ok} ->
        if step(data) == {@quest, 1, 1},
          do: [now() | sent(count, true)],
          else: sent(count, listened?)
    after
      120_000 -> flunk("#{count} lines are missing; the step is done: #{listened?}")
    end
  end

  defp step(data) do
    {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_bits(r, 32)
    {:ok, completed, _} = PacketReader.read_bits(r, 32)
    {quest, index, completed}
  end

  # ServerChat: channel, chat id, three flags, realm, sender, its name and realm, presence, text.
  defp chat(data) do
    {:ok, _, r} = PacketReader.read_bits(PacketReader.new(data), 14 + 64 + 3 + 14 + 64)
    {:ok, who, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    {who, text}
  end

  defp objectives(c), do: get_in(MemoryStore.dump(c.id), [:quests, @quest, :objectives])
  defp words(id), do: id |> BezgelorData.get_text() |> elem(1)
  defp now, do: System.monotonic_time(:millisecond)
end
