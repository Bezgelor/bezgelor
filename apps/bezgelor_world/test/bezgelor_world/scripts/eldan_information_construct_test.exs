defmodule BezgelorWorld.Scripts.EldanInformationConstructTest do
  @moduledoc """
  The Eldan Information Construct of Exo-Lab 71 (Everstar Grove, Creature2 25040): no mission of the
  zone names it, so a Scientist's scanbot never scanned it and its report and achievements were never
  given. It is now a lore target (`BezgelorWorld.Path.LoreScans`): the scanbot scans it, the scan
  awards achievements 5459 and 5361 (`Progress.ScriptedAwards.for_scan/2`) and the Caretaker reads
  the lab's report in the chat (`BezgelorWorld.Scripts.EldanInformationConstruct`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{LoreScans, MemoryStore}
  alias BezgelorWorld.Progress.ScriptedAwards
  alias BezgelorWorld.Scripts.EldanInformationConstruct

  @everstar 990
  @construct 25_040
  # The construct's captured spawn in Exo-Lab 71 (zone 1415)
  @construct_at {-207.77, -1118.85, -3028.27}
  @beside {-204.0, -1118.85, -3028.0}

  test "the Exo-Lab 71 construct is a lore target whose scan awards 5459 and 5361" do
    assert %{creature_info: 762} = LoreScans.target(@everstar, @construct)
    assert ScriptedAwards.for_scan(@everstar, @construct) == [5459, 5361]
    assert 5459 in ScriptedAwards.achievement_ids() and 5361 in ScriptedAwards.achievement_ids()

    # Only the labs with a report: the same creature in the other Exo-Labs has another one.
    refute LoreScans.target?(22, @construct)
    assert ScriptedAwards.for_scan(22, @construct) == []
  end

  test "the Exo-Lab 729 construct reads the Stratospire's report and awards 5459 and 3363" do
    assert %{creature_info: 762} = LoreScans.target(426, @construct)
    assert ScriptedAwards.for_scan(426, @construct) == [5459, 3363]
    assert 3363 in ScriptedAwards.achievement_ids()

    assert {:ok, %{achievementTypeId: 12, worldZoneId: 590}} =
             BezgelorData.Store.get_achievement(3363)

    texts =
      for {id, _} <- EldanInformationConstruct.report(426) do
        {:ok, text} = BezgelorData.get_text(id)
        EldanInformationConstruct.line_text(text)
      end

    assert Enum.at(texts, 1) =~ "729"
    assert length(texts) == 5 and Enum.all?(texts, &(&1 != "" and not String.contains?(&1, "$(")))
  end

  test "the report's lines are client texts, and the gesture tags are taken out" do
    for {text_id, pause} <- EldanInformationConstruct.report() do
      assert {:ok, text} = BezgelorData.get_text(text_id), "text #{text_id}"
      line = EldanInformationConstruct.line_text(text)
      assert line != "" and not String.contains?(line, "$("), "text #{text_id}: #{inspect(line)}"
      assert pause > 0
    end

    assert EldanInformationConstruct.line_text("$(self.visual=17002)A made-up report line") ==
             "A made-up report line"
  end

  test "the script is bound to the construct" do
    assert {EldanInformationConstruct, nil} in BezgelorWorld.Script.Registry.lookup(
             :creature,
             @construct
           )
  end

  describe "a Scientist in Exo-Lab 71" do
    setup do
      id = 9_201_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @everstar,
          instance_id: 902_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@construct], EldanInformationConstruct, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: @beside,
          character: [active_path: 2, world_zone_id: 1415]
        )

      _ = collect_packets(300)
      {:ok, zone: zone, guid: guid}
    end

    test "the scanbot scans the construct and the Caretaker reads the report to the player", %{
      zone: zone,
      guid: guid
    } do
      assert [construct | _] = creatures_of(zone, @construct, @construct_at, 2.0)

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
      Instance.set_target(zone, guid, construct.entity.guid)
      hold_scan(zone, guid)

      lines = chat_lines(length(EldanInformationConstruct.report()), 60_000)

      expected =
        for {text_id, _} <- EldanInformationConstruct.report() do
          {:ok, text} = BezgelorData.get_text(text_id)
          EldanInformationConstruct.line_text(text)
        end

      assert Enum.map(lines, & &1.text) == expected

      assert Enum.all?(
               lines,
               &(&1.channel == 20 and &1.from == "The Caretaker" and
                   &1.unit == construct.entity.guid)
             )
    end
  end

  describe "a Scientist in Exo-Lab 729" do
    test "the scanbot scans the construct: the Stratospire's report, and the Caretaker Archive",
         _ do
      id = 9_207_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

      zone =
        start_zone(
          world_id: 426,
          instance_id: 910_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@construct], EldanInformationConstruct, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: {4112.5, -686.07, -5991.0},
          character: [active_path: 2, world_zone_id: 729]
        )

      _ = collect_packets(300)

      assert [construct | _] =
               creatures_of(zone, @construct, {4115.83, -686.0682, -5991.889}, 2.0)

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
      Instance.set_target(zone, guid, construct.entity.guid)
      hold_scan(zone, guid)

      lines = chat_lines(length(EldanInformationConstruct.report(426)), 60_000)

      expected =
        for {text_id, _} <- EldanInformationConstruct.report(426) do
          {:ok, text} = BezgelorData.get_text(text_id)
          EldanInformationConstruct.line_text(text)
        end

      assert Enum.map(lines, & &1.text) == expected
      assert_receive {:progress, {:scripted_grant, 3363}}, 5_000
    end
  end

  # The NPCSay lines that arrive within `timeout`, oldest first, until `count` of them.
  defp chat_lines(count, timeout, acc \\ []) do
    if length(acc) == count do
      Enum.reverse(acc)
    else
      payload = await_packet(:server_chat, timeout)
      line = chat(payload)
      acc = if line.channel == 20, do: [line | acc], else: acc
      chat_lines(count, timeout, acc)
    end
  end

  defp chat(payload) do
    {:ok, channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, from, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    {:ok, formats, r} = PacketReader.read_bits(r, 5)
    0 = formats
    {:ok, _cross_faction, r} = PacketReader.read_bits(r, 1)
    {:ok, _message_id, r} = PacketReader.read_bits(r, 16)
    {:ok, unit, _r} = PacketReader.read_bits(r, 32)
    %{channel: channel, from: from, text: text, unit: unit}
  end
end
