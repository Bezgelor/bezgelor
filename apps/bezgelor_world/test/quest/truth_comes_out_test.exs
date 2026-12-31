defmodule BezgelorWorld.Quest.TruthComesOutTest do
  @moduledoc """
  "The Truth Comes Out" (Quest2 3753, Dominion, Hycrest in Auroria; GitHub #1461) as two recordings of the retail quest
  show it (docs/design/designed-values.md, "The prisoner of The Truth Comes Out"): one Prisoner Rodaeus lies on the
  interrogation table, and each interrogation of him counts. A window that is passed counts three, one that is failed
  counts one, and he lies there to the end.
  """
  use BezgelorWorld.ScriptCase, async: false

  # World 22 loads thousands of spawns.
  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context

  @quest 3753
  @prisoner 25_337
  @governor 25_394
  # WorldLocation2 18851, the only place the quest's direction names for the step, at the height of the table's plate.
  @on_the_table {-2476.168, -925.352, -1845.891}
  # "Q3753 - Interrogation Table", where the capture has it.
  @table 25_328
  @table_at {-2476.034, -927.2639, -1846.051}
  @beside {-2478.0, -927.3, -1845.9}
  @metronome 31_121

  # The client's window: 3 it is open, 1 passed, 0 failed, 2 closed.
  @open 3
  @passed 1
  @failed 0
  @closed 2

  # LocalizedText. The prisoner's lines by the tally they come with, and the Governor's.
  @excruciating 214_919
  @they_will_kill_me 214_945
  @okay 507_434
  @governor_lines [214_759, 214_760, 214_761, 214_762, 214_764]

  setup do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 914_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "one prisoner lies on the interrogation table", %{zone: zone} do
    assert [prisoner] = creatures_of(zone, @prisoner, @on_the_table, 60.0)
    assert Context.distance(prisoner.entity.position, @on_the_table) < 0.1
    assert_in_delta elem(prisoner.entity.rotation, 0), :math.pi() / 2, 0.01

    # A client that is sent him before the table would set him down on the planks under it.
    assert prisoner.spawn_def[:keep_height], "the client may lower him under the table"
  end

  test "his table is there, and the client sets it down on the trestle", %{zone: zone} do
    assert [table] = creatures_of(zone, @table, @table_at, 60.0)
    assert Context.distance(table.entity.position, @table_at) < 0.1
    assert table.spawn_def.entity_type == 11
    refute table.spawn_def[:keep_height], "the table stays inside the trestle"
  end

  test "three passed interrogations of the one prisoner do the step", %{zone: zone} do
    c = player(zone, [1, 1, 0])

    for {tally, line} <- [{3, @excruciating}, {6, @they_will_kill_me}, {9, @okay}] do
      interrogate(c, @passed)
      assert_tally(c, tally)
      assert_said(c, line)
      assert prisoner_in_view?(c), "the prisoner is gone at #{tally} of 9"
    end

    assert state(c.id) == 2, inspect(quest(c.id))
    hand_in(c)
    assert prisoner_in_view?(c), "the prisoner is gone after the hand-in"
    assert script_errors(zone) == []
  end

  test "the last words are in the chat too, the others only over his head", %{zone: zone} do
    c = player(zone, [1, 1, 3])
    interrogate(c, @passed)
    assert_tally(c, 6)
    assert {[], [_, _]} = said(c)

    interrogate(c, @passed)
    assert_tally(c, 9)
    {:ok, okay} = BezgelorData.get_text(@okay)
    assert {[^okay], [{governor, _}]} = said(c)
    assert governor == unit(zone, @governor)
  end

  test "a failed interrogation counts one, and only the Governor has something to say", %{
    zone: zone
  } do
    c = player(zone, [1, 1, 0])
    interrogate(c, @failed)
    assert_tally(c, 1)
    governor = unit(zone, @governor)
    assert {[], [{^governor, line}]} = said(c)
    assert line in @governor_lines

    # One and three: the prisoner's first line comes with the use that passes three.
    interrogate(c, @passed)
    assert_tally(c, 4)
    assert_said(c, @excruciating)
  end

  test "a window that is closed counts nothing", %{zone: zone} do
    c = player(zone, [1, 1, 0])
    interrogate(c, @closed)
    settle(c)
    assert tally(c) == 0
    assert said(c) == {[], []}

    interrogate(c, @passed)
    assert_tally(c, 3)
  end

  test "a use without the window (ClientActivateUnit) counts nothing", %{zone: zone} do
    c = player(zone, [1, 1, 0])
    Instance.activate_unit(zone, c.guid, unit(zone, @prisoner), :plain)
    settle(c)
    assert tally(c) == 0
    assert said(c) == {[], []}
  end

  test "a quest saved half done, with units of the old nine used, goes on to the end", %{
    zone: zone
  } do
    # Five of the nine that stood round the table, as their uses were recorded (`Creatures.unit_ref/2`).
    now = System.system_time(:millisecond)

    used =
      for {x, z} <- [
            {-2473.2, -1845.9},
            {-2473.9, -1844.0},
            {-2475.6, -1842.9},
            {-2477.7, -1843.3},
            {-2479.0, -1844.9}
          ],
          do: {4822, {@prisoner, [x, -926.4, z, 23_691]}, now}

    c = player(zone, [1, 1, 5], %{used_units: used})
    assert prisoner_in_view?(c)

    interrogate(c, @passed)
    assert_tally(c, 8)
    assert_said(c, @they_will_kill_me)
    interrogate(c, @failed)
    assert_tally(c, 9)
    assert_said(c, @okay)
    hand_in(c)
  end

  test "each player has a tally of their own, and the prisoner stays for both", %{zone: zone} do
    one = player(zone, [1, 1, 0])
    other = player(zone, [1, 1, 0])

    interrogate(one, @passed)
    assert_tally(one, 3)
    assert tally(other) == 0
    assert prisoner_in_view?(one) and prisoner_in_view?(other)

    interrogate(other, @failed)
    assert_tally(other, 1)
    assert tally(one) == 3
  end

  test "nothing counts before its step or after the quest", %{zone: zone} do
    early = player(zone, [1, 0, 0])
    use_him(early, @passed)
    settle(early)
    assert quest(early.id).objectives == [1, 0, 0]
    assert said(early) == {[], []}

    late = player(zone, [1, 1, 9], %{state: 2})
    use_him(late, @passed)
    settle(late)
    assert quest(late.id).objectives == [1, 1, 9]
    assert said(late) == {[], []}
  end

  # -- helpers --------------------------------------------------------------------------------

  defp player(zone, objectives, more \\ %{}) do
    id = 91_400 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    quest = %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}
    MemoryStore.save_quest(id, Map.merge(quest, more))

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 14, faction_id: 166]
      )

    c = %{zone: zone, id: id, guid: guid}
    # (what they are sent as they come in: the Governor greets nobody here)
    packets_so_far(zone, guid)
    c
  end

  # The use of the prisoner, and the client's answer to its window.
  defp interrogate(c, answer), do: assert(use_him(c, answer), "no window to answer")

  defp use_him(c, answer) do
    # The nearest, as a player would press.
    prisoner = unit(c.zone, @prisoner)
    Instance.activate_unit(c.zone, c.guid, prisoner, :cast, 1)

    if cast = window(c) do
      Instance.client_side_interaction(c.zone, c.guid, cast, @open)
      Instance.client_side_interaction(c.zone, c.guid, cast, answer)
      true
    end
  end

  # The cast of his spell the client was told of (ServerSpellStart: cast 32 bits, Spell4 18), or nil.
  defp window(c) do
    casts =
      for {:server_spell_start, data} <- packets_so_far(c.zone, c.guid),
          {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(data), 32),
          {:ok, @metronome, _} <- [PacketReader.read_bits(r, 18)],
          do: cast

    List.last(casts)
  end

  defp unit(zone, creature) do
    assert [_ | _] = units = creatures_of(zone, creature, @beside, 40.0)
    Enum.min_by(units, &Context.distance(&1.entity.position, @beside)).entity.guid
  end

  defp prisoner_in_view?(c),
    do: not MapSet.member?(Instance.hidden_units(c.zone, c.guid), unit(c.zone, @prisoner))

  defp hand_in(c) do
    Instance.quest_complete(c.zone, c.guid, @quest, 0, false)
    assert eventually(fn -> state(c.id) == 3 end, 5_000), "not handed in: #{inspect(quest(c.id))}"
  end

  # Time for a use that must not count to count all the same.
  defp settle(c) do
    Process.sleep(700)
    Instance.info(c.zone)
  end

  defp assert_tally(c, n),
    do:
      assert(eventually(fn -> tally(c) == n end, 6_000), "#{n} expected: #{inspect(quest(c.id))}")

  # The use's words: the prisoner's `line`, and one of the Governor's.
  defp assert_said(c, line) do
    {chat, bubbles} = said(c)
    {:ok, text} = BezgelorData.get_text(line)
    {his, governors} = Enum.split_with(bubbles, fn {who, _} -> who == unit(c.zone, @prisoner) end)

    assert text in chat or Enum.any?(his, &match?({_, ^line}, &1)),
           "no #{line} (#{text}): #{inspect({chat, bubbles})}"

    assert [{governor, his_line}] = governors
    assert governor == unit(c.zone, @governor)
    assert his_line in @governor_lines
  end

  # What was said to the player since the last look: `{lines in the chat, [{unit, text id} over a head]}`.
  defp said(c) do
    packets = packets_so_far(c.zone, c.guid)

    {for({op, data} when op in [:server_chat, :server_chat_npc] <- packets, do: chat(data)),
     for({:server_story_text_unit, data} <- packets, do: bubble(data))}
  end

  # ServerStoryTextUnit: the text 32 bits, a random line 32, the actors 8 (none), the unit 32.
  defp bubble(data) do
    {:ok, text_id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, _, r} = PacketReader.read_bits(r, 40)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    {unit, text_id}
  end

  # ServerChat: channel, chat id, three flags, realm, sender, its name and realm, presence, text.
  defp chat(data) do
    {:ok, _, r} = PacketReader.read_bits(PacketReader.new(data), 14 + 64 + 3 + 14 + 64)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  defp tally(c), do: c.id |> quest() |> Map.fetch!(:objectives) |> Enum.at(2)
  defp state(id), do: quest(id)[:state]
  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])
end
