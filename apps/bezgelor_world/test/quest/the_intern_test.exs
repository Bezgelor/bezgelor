defmodule BezgelorWorld.Quest.TheInternTest do
  @moduledoc """
  "The Intern" (Quest2 5832, Whitevale; GitHub #1791; reports 2359, 2410 and 3572): the Game Show Host said
  nothing, and a press of each of three hosts counted "Answer the Game Show Host's questions" (QuestObjective
  8872, 3). The quiz is in the client tables: three question spells that show a bar of three answers each, nine
  answer spells, and the host's lines (`BezgelorWorld.Scripts.TheIntern`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.TheIntern

  @quest 5832
  @host 26_210
  # The captured Game Show Host, on the objective's marker (WorldLocation2 45805).
  @host_at {3102.278, -1031.269, 775.091}
  @by_host {3101.6, -1031.3, 773.5}
  # 60 m from him, on the same street.
  @away {3042.0, -1031.3, 773.5}
  # {question spell, its bar, the line before it, the question}
  @first {31_717, 245, 224_128, 224_093}
  @second {32_252, 252, 224_250, 224_094}
  @third {32_253, 253, 224_251, 224_095}
  @lines [224_128, 224_250, 224_251, 224_093, 224_094, 224_095]

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 874_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, TheIntern, nil},
          {:creature, [@host], TheIntern.Host, nil},
          {:spell, Map.keys(TheIntern.replies()), TheIntern.Answers, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  test "one host stands at Prosperity Junction", %{zone: zone} do
    assert [_one] = creatures_of(zone, @host, @host_at, 60.0)
  end

  test "the answers are the script's to count, and every question has its three in the client's bars" do
    assert BezgelorWorld.Script.Registry.owned_objective?(8872)

    for {{_, bar, _, _}, index} <- Enum.with_index([@first, @second, @third]) do
      buttons = for i <- 0..2, do: Store.action_bar_shortcut(bar, i)
      answers = for {spell, {^index, _}} <- TheIntern.replies(), do: {6, spell}
      assert Enum.sort(buttons) == Enum.sort(answers)
    end

    # Each reply is a row the server may play, spoken by the host.
    replies = for {_, {_, reply}} <- TheIntern.replies(), do: reply
    assert length(Enum.uniq(replies)) == 9

    for reply <- replies do
      assert {:ok, %{creatureId: @host, flags: 1}} = Store.get_communicator_message(reply)
    end
  end

  test "three talks, three questions, three answers; then the quest can be handed in", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0])

    for {{question, answer, reply}, n} <-
          Enum.with_index([
            {@first, 31_719, 2662},
            {@second, 32_248, 2666},
            {@third, 32_249, 2583}
          ]) do
      {_, bar, lead, text} = question
      talk(zone, guid)
      assert line(3_000) == lead
      assert bar(5_000) == {7, bar}
      assert answered(id) == n, "a talk is not an answer"
      assert line(5_000) == text

      cast(zone, guid, answer)
      assert reply(5_000) == reply
      assert eventually(fn -> answered(id) == n + 1 end, 3_000), inspect(objectives(id))
      assert eventually(fn -> not question_up?(zone, guid) end, 2_000), "the bar goes"
    end

    assert %{state: 2} = id |> MemoryStore.dump() |> get_in([:quests, @quest])

    # The quiz is over: he asks nothing more.
    talk(zone, guid)
    assert line(1_000) == nil
    refute question_up?(zone, guid)
    assert script_errors(zone) == []
  end

  # The press as the client sends it (ClientGameCommand: bar slot and button, no target).
  test "a press of a button of the bar is the answer", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0])
    talk(zone, guid)
    assert bar(5_000) == {7, 245}
    button = Enum.find(0..2, &(Store.action_bar_shortcut(245, &1) == {6, 31_719}))

    press = %{set: 7, index: button, target: 0, position: nil, client_cast_id: 91}
    assert Instance.bar_button(zone, guid, press) == :cast
    assert reply(5_000) == 2662
    assert eventually(fn -> answered(id) == 1 end, 3_000), inspect(objectives(id))
    assert eventually(fn -> not question_up?(zone, guid) end, 2_000), "the bar goes"
    assert script_errors(zone) == []
  end

  test "a player who counted two hosts before is asked the last question", %{id: id, zone: zone} do
    guid = at(zone, id, [2, 2])
    {_, bar, lead, _} = @third
    talk(zone, guid)
    assert line(3_000) == lead
    assert bar(5_000) == {7, bar}
  end

  test "one question has one answer; answered before it was spoken, it is not asked any more", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0])
    talk(zone, guid)
    assert eventually(fn -> question_up?(zone, guid) end, 3_000)

    cast(zone, guid, 31_718)
    assert eventually(fn -> answered(id) == 1 end, 3_000)
    cast(zone, guid, 31_720)
    Process.sleep(1_500)
    assert answered(id) == 1

    assert line(500) == 224_128
    assert line(TheIntern.question_ms()) == nil
    assert script_errors(zone) == []
  end

  test "another question's answer counts nothing", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0])
    talk(zone, guid)
    assert eventually(fn -> question_up?(zone, guid) end, 3_000)
    cast(zone, guid, 32_246)
    Process.sleep(1_500)
    assert answered(id) == 0
    assert question_up?(zone, guid)
  end

  test "an answer without a question counts nothing", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0])
    cast(zone, guid, 31_718)
    Process.sleep(1_500)
    assert answered(id) == 0
  end

  # His hidden count of talks (8857) records him as used; a used unit with nothing left to count goes from the
  # player's view (`Zone.Instance.unit_done?/4`), and he has two more questions.
  test "the host stays before the player after a talk, and asks again while the bar is up", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0])
    talk(zone, guid)
    assert line(3_000) == 224_128
    assert line(5_000) == 224_093
    Process.sleep(2_500)
    refute host(zone) in (info(zone, guid)[:hidden_units] || [])

    talk(zone, guid)
    assert line(2_000) == 224_093
    assert answered(id) == 0
  end

  test "walking away takes the bar; a talk brings the same question back", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 1])
    talk(zone, guid)
    assert eventually(fn -> question_up?(zone, guid) end, 3_000)

    Instance.player_moved(zone, guid, @away, nil)
    assert eventually(fn -> not question_up?(zone, guid) end, 3_000)
    assert answered(id) == 1

    Instance.player_moved(zone, guid, @by_host, nil)
    Process.sleep(500)
    talk(zone, guid)
    assert eventually(fn -> question_up?(zone, guid) end, 3_000)
    cast(zone, guid, 32_247)
    assert eventually(fn -> answered(id) == 2 end, 3_000)
  end

  test "giving the quest up takes the bar", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0])
    talk(zone, guid)
    assert eventually(fn -> question_up?(zone, guid) end, 3_000)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> not question_up?(zone, guid) end, 3_000)
  end

  test "a player without the quest is asked nothing", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @by_host, character: [level: 26])
    Instance.player_moved(zone, guid, @by_host, nil)
    talk(zone, guid)
    assert line(1_500) == nil
    refute question_up?(zone, guid)
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp at(zone, id, progress) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @by_host, character: [level: 26])
    Instance.player_moved(zone, guid, @by_host, nil)
    # (the creature tick, 250 ms, sees the player in the host's range before they can leave it)
    Process.sleep(600)
    guid
  end

  defp host(zone), do: hd(creatures_of(zone, @host, @host_at, 5.0)).entity.guid

  defp talk(zone, guid), do: Instance.entity_interact(zone, guid, host(zone))

  defp cast(zone, guid, spell) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell,
      target_id: guid,
      client_cast_id: System.unique_integer([:positive])
    })

    # The answers share the global cooldown.
    Process.sleep(1_600)
  end

  defp question_up?(zone, guid) do
    spells = for {spell, _, _} <- TheIntern.questions(), do: spell

    Enum.any?(info(zone, guid)[:auras] || %{}, fn {_, aura} ->
      Map.get(aura, :spell4_id) in spells
    end)
  end

  defp info(zone, guid) do
    {w, i} = zone
    :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp answered(id), do: Enum.at(objectives(id), 1)

  # The next of the host's lines said (ServerChat NPC Say, its text read back to its id), or nil.
  defp line(timeout) do
    receive do
      {:sent, :server_chat, data, _} ->
        text = chat_text(data)
        Enum.find(@lines, &(BezgelorData.get_text(&1) == {:ok, text})) || line(timeout)
    after
      timeout -> nil
    end
  end

  # ServerChat's text (`BezgelorProtocol.Packets.World.ServerChat.write/2`): channel 14 bits, chat id 64, three
  # flags, the sender's realm 14 and id 64, name and realm (wide strings), presence 3, then the text.
  defp chat_text(data) do
    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  # The next bar shown, {ShortcutSet slot, ActionBarShortcutSet} (a bar taken away is set 0), or nil.
  defp bar(timeout) do
    receive do
      {:sent, :server_show_action_bar, data, _} ->
        {:ok, slot, r} = data |> PacketReader.new() |> PacketReader.read_bits(4)
        {:ok, set, _} = PacketReader.read_bits(r, 14)
        if set == 0, do: bar(timeout), else: {slot, set}
    after
      timeout -> nil
    end
  end

  # The next CommunicatorMessages row played (ServerCommunicatorMessage), or nil.
  defp reply(timeout) do
    receive do
      {:sent, :server_communicator_message, data, _} ->
        {:ok, id, _} = data |> PacketReader.new() |> PacketReader.read_bits(15)
        id
    after
      timeout -> nil
    end
  end
end
