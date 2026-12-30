defmodule BezgelorWorld.Quest.MedicalStationTest do
  @moduledoc """
  "The Medical Station" (Quest2 4760, Exile, Kriton's Command Post in Galeras; GitHub #1325, reports 772, 1561, 3107): a
  wounded patient wants the Medspray Dispenser's spray, a critical one the Shock Paddles, and a patient used without what
  they need does not count: a panel says what it takes. Times are of a recording of the retail quest
  (https://www.youtube.com/watch?v=gj9uQrmWz50&t=2494s).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerStoryPanelCustomShow}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @quest 4_760
  @station {4550.0, -831.0, -2420.0}

  @dispenser 17_478
  @paddles 17_602
  @spray_tag 26_710
  @paddles_tag 26_711
  @wounded [17_589, 56_190]
  @critical [19_718, 56_191]

  @both_tools 170_666
  @needs_spray 170_507
  @needs_paddles 170_505

  setup_all do
    # `scripts: nil`: the world's own bindings, as on a live server. All of world 51 is a big load.
    {:ok,
     zone:
       start_zone(
         world_id: 51,
         instance_id: 47_600_000 + System.unique_integer([:positive]),
         scripts: nil,
         load_timeout: 240_000
       )}
  end

  # A player of the quest at the station, with `objectives` done and `checklist` the patients they treated.
  defp medic(zone, opts \\ []) do
    id = 476_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    if state = Keyword.get(opts, :state, 1),
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: state,
          flags: 2,
          objectives: [Keyword.get(opts, :done, 0)],
          checklist: %{0 => Keyword.get(opts, :checklist, 0)},
          reset: nil
        })

    guid =
      enter(zone, connection(),
        id: id,
        position: @station,
        character: [level: 15, faction_id: 167]
      )

    on_exit(fn -> Instance.leave(zone, guid) end)
    %{zone: zone, id: id, guid: guid}
  end

  defp quest(%{id: id}), do: MemoryStore.dump(id).quests[@quest]
  defp treated(player), do: hd(quest(player).objectives)

  defp auras(%{zone: zone, guid: guid}),
    do: for(aura <- (Instance.spell_state(zone, guid) || %{})[:auras] || [], do: aura.spell4_id)

  defp units(zone, ids),
    do:
      ids
      |> List.wrap()
      |> Enum.flat_map(&creatures_of(zone, &1, @station, 40.0))
      |> Enum.sort_by(&bit/1)

  defp bit(unit), do: ServerEntityCreate.from_creature(unit).quest_checklist_idx

  # Walk to the unit and use it, as the client offers it.
  defp use_unit(player, unit) do
    Instance.update_entity_position(player.zone, player.guid, unit.entity.position)
    ClientGate.assert_offered(player.zone, player.guid, unit)
    Instance.activate_unit(player.zone, player.guid, unit.entity.guid, :cast, 1)
  end

  defp take(player, tool, tag) do
    use_unit(player, hd(units(player.zone, tool)))
    assert eventually(fn -> tag in auras(player) end, 5_000), "#{tool} gave no #{tag}"
  end

  defp panels(packets),
    do: for({:server_story_panel_custom_show, data} <- packets, do: panel_text(data))

  defp panel_text(<<text::little-32, _::binary>>), do: text

  defp urgent(text) do
    {:ok, writer} =
      ServerStoryPanelCustomShow.write(
        ServerStoryPanelCustomShow.new(:urgent, text, duration_ms: 6_000),
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  # The use counts nothing (a treatment is a cast of 1 s) and a panel says what the patient needs.
  defp assert_refused(player, unit, text) do
    before = treated(player)
    collect_packets(50)
    use_unit(player, unit)

    refute eventually(fn -> treated(player) != before end, 1_500),
           "#{unit.entity.creature_id} counted: #{inspect(quest(player))}"

    assert await_packet(:server_story_panel_custom_show) == urgent(text)
  end

  defp assert_treated(player, unit, count) do
    use_unit(player, unit)

    assert eventually(fn -> treated(player) == count end, 5_000),
           "#{unit.entity.creature_id} did not count: #{inspect(quest(player))}"
  end

  test "the station: nine patients, four dispensers and two pairs of paddles", %{zone: zone} do
    assert Enum.map(units(zone, @wounded), &bit/1) == [0, 2, 5, 6, 8]
    assert Enum.map(units(zone, @critical), &bit/1) == [1, 3, 4, 7]
    assert length(units(zone, @dispenser)) == 4
    assert length(units(zone, @paddles)) == 2
  end

  describe "a patient used without what they need does not count, and a panel says what it takes" do
    test "without a tool", %{zone: zone} do
      player = medic(zone)
      for unit <- units(zone, @wounded), do: assert_refused(player, unit, @needs_spray)
      for unit <- units(zone, @critical), do: assert_refused(player, unit, @needs_paddles)
      assert %{state: 1, objectives: [0]} = quest(player)
    end

    test "with the other tool, which the player keeps", %{zone: zone} do
      player = medic(zone)
      take(player, @dispenser, @spray_tag)
      assert_refused(player, hd(units(zone, @critical)), @needs_paddles)
      assert @spray_tag in auras(player)
      assert_treated(player, hd(units(zone, @wounded)), 1)

      take(player, @paddles, @paddles_tag)
      assert_refused(player, List.last(units(zone, @wounded)), @needs_spray)
      assert @paddles_tag in auras(player)
      assert_treated(player, hd(units(zone, @critical)), 2)
    end
  end

  test "the step from start to end: one tool treats every patient it is for while it lasts", %{
    zone: zone
  } do
    player = medic(zone)
    [first, second, third | _] = units(zone, @wounded)
    [fourth, fifth | _] = units(zone, @critical)

    take(player, @dispenser, @spray_tag)
    assert_treated(player, first, 1)
    assert @spray_tag in auras(player), "a treatment used the spray up"
    assert_treated(player, second, 2)

    # The patients stay where they are, treated or not.
    refute MapSet.member?(Instance.hidden_units(zone, player.guid), first.entity.guid)
    ClientGate.refute_offered(zone, player.guid, first)

    # Ten seconds after it came, the spray is gone, and the dispenser gives it again.
    assert eventually(fn -> @spray_tag not in auras(player) end, 12_000)
    assert_refused(player, third, @needs_spray)
    take(player, @dispenser, @spray_tag)
    assert_treated(player, third, 3)

    # The paddles take the spray's place.
    take(player, @paddles, @paddles_tag)
    refute @spray_tag in auras(player)
    assert_treated(player, fourth, 4)
    assert_treated(player, fifth, 5)

    assert %{state: 2} = quest(player)
    # The step is done and the paddles go with it.
    assert eventually(fn -> @paddles_tag not in auras(player) end, 2_000)
    assert script_errors(zone) == []
  end

  test "two players at one patient: each one's tool is their own, and both treat them", %{
    zone: zone
  } do
    [one, two] = [medic(zone), medic(zone)]
    patient = hd(units(zone, @wounded))

    take(one, @dispenser, @spray_tag)
    assert_refused(two, patient, @needs_spray)
    assert_treated(one, patient, 1)

    take(two, @dispenser, @spray_tag)
    assert_treated(two, patient, 1)
    assert treated(one) == 1
  end

  test "a player who was at 3 of 5 finishes with the patients left", %{zone: zone} do
    # Bits 0, 2 and 5: three wounded patients.
    player = medic(zone, done: 3, checklist: 0b100101)
    assert_refused(player, List.last(units(zone, @wounded)), @needs_spray)
    take(player, @dispenser, @spray_tag)
    assert_treated(player, List.last(units(zone, @wounded)), 4)
    take(player, @paddles, @paddles_tag)
    assert_treated(player, hd(units(zone, @critical)), 5)
    assert %{state: 2} = quest(player)
  end

  test "taking the quest says which tool is for whom", %{zone: zone} do
    player = medic(zone, state: nil)
    collect_packets(300)
    leara = hd(creatures_of(zone, 17_564, @station, 60.0))
    Instance.update_entity_position(zone, player.guid, leara.entity.position)
    Instance.quest_accept(zone, player.guid, @quest)
    assert await_packet(:server_story_panel_custom_show, 5_000) == urgent(@both_tools)
    assert %{state: 1} = quest(player)

    # The quest is taken once: coming back to it says nothing more.
    assert panels(collect_packets(300)) == []
  end
end
