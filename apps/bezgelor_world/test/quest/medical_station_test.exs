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
  alias BezgelorWorld.Scripts.MedicalStation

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

    assert_panel(text)
  end

  # The panel before it is closed first, or the client closes this one when that one's time is up.
  defp assert_panel(text) do
    await_packet(:server_story_panel_hide, 5_000)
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
      for {tool, tag, right, wrong, text} <- [
            {@dispenser, @spray_tag, @wounded, @critical, @needs_paddles},
            {@paddles, @paddles_tag, @critical, @wounded, @needs_spray}
          ] do
        player = medic(zone)
        take(player, tool, tag)
        assert_refused(player, hd(units(zone, wrong)), text)
        assert tag in auras(player)
        assert_treated(player, hd(units(zone, right)), 1)
      end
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

    take(player, @paddles, @paddles_tag)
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
    assert_panel(@both_tools)
    assert %{state: 1} = quest(player)
  end

  describe "the patients' thanks" do
    test "two treatments in five, a second later, with the lines of their kind" do
      for {spell, lines} <- [
            {28_131, [170_798, 170_799, 170_800]},
            {28_132, [170_794, 170_795, 170_797]}
          ] do
        timers =
          for _ <- 1..2_000,
              [timer] <- [MedicalStation.Treatment.on_cast(7, spell, [9], nil)],
              do: timer

        assert length(timers) in 650..950
        assert Enum.all?(timers, &match?({:timer, {:thanks, 7, 9}, 1_000, _}, &1))
        assert timers |> Enum.map(&elem(&1, 3)) |> Enum.uniq() |> Enum.sort() == lines
      end
    end

    # (Up to 24 treatments, three with each spray: with two in five, one run in 200,000 hears none.)
    test "are said by the patient they treated, a second after the treatment", %{zone: zone} do
      patients = zone |> units(@wounded) |> Enum.take(3) |> Enum.with_index(1)

      thanked? =
        Enum.any?(1..8, fn _ ->
          player = medic(zone)
          take(player, @dispenser, @spray_tag)

          Enum.any?(patients, fn {patient, count} ->
            assert_treated(player, patient, count)
            eventually(fn -> thanked?(zone, patient.entity.guid) end, 1_500)
          end)
        end)

      assert thanked?
      assert script_errors(zone) == []
    end

    defp thanked?(zone, patient) do
      Enum.any?(
        actions(zone),
        &match?({_, {:say, ^patient, {:line, line}}} when line in 170_798..170_800, &1)
      )
    end
  end
end
