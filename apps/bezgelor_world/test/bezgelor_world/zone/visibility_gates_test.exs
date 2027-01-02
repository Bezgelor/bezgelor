defmodule BezgelorWorld.Zone.VisibilityGatesTest do
  @moduledoc """
  Report 52 (bez-95d): "There are 5 artemis zins in front of me" (Zala, the Levian Bay Exo-Lab, with
  "Unlocking Knowledge" 5861 ready to hand in and "The Elder Cube" 8826 not taken). Two copies of
  her belong there: 26072 until 8826, 50949 ("Post Q8826", visibility prerequisite 19189: 8826
  achieved, completed or its objective done) from then on. The other three were designed spawns of
  her Deradune and Ellevar copies (`tools/designed_spawns/generate.py`, `receiver_for`). A player
  sees only the copy their quest state shows (`BezgelorWorld.Zone.VisibilityGates`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Names
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  @exo_lab {-2710.4, -1326.3, -5985.6}
  @artemis 26_072
  @artemis_after_the_cube 50_949
  @unlocking_knowledge 5861
  @the_elder_cube 8826

  test "a gate is applied when the quest log alone decides it" do
    assert VisibilityGates.gate(@artemis_after_the_cube) == 19_189
    # Tempest Refuge Citizen 21135: prerequisite 6863 is a level condition, which the gate does not read.
    assert VisibilityGates.gate(21_135) == nil
    # The Dominion Soldiers in the Crimson Isle stasis fields: 19523, objective active (43) or
    # another prerequisite (11) of quest conditions.
    assert VisibilityGates.gate(47_687) == 19_523
  end

  # The Thayd Vinds (53365: 1004 runs), the Surveillance Bot TX-22 (31408: 455 does not), M.A.C. (54658: a level).
  test "a gate that asks only whether a challenge runs reads the player's challenges" do
    creatures =
      for {unit, id} <- [{1, 53_365}, {2, 31_408}, {3, 54_658}, {4, @artemis}], into: %{} do
        {unit, %{entity: %{creature_id: id}, spawn_def: %{}}}
      end

    gates = VisibilityGates.challenge_index(%{creatures: creatures})
    assert gates == %{1 => 23_653, 2 => 11_429}

    hidden = fn running ->
      VisibilityGates.challenge_hidden(gates, %{challenges_activated: MapSet.new(running)})
    end

    assert hidden.([]) == MapSet.new([1])
    assert hidden.([1004]) == MapSet.new()
    assert hidden.([455]) == MapSet.new([1, 2])
  end

  # Sergeant Kormak 16664 stands until "He's the Brains" 3765 is achieved, and gives other quests too.
  test "a saved quest that could not be read hides nobody who stands before it" do
    gate = VisibilityGates.gate(16_664)
    assert gate != nil
    assert VisibilityGates.shown?(gate, QuestLog.new())

    for unread <- [%{3765 => "a row"}, %{all: "all rows"}] do
      assert VisibilityGates.shown?(gate, %{QuestLog.new() | unread: unread})
    end
  end

  test "Artemis Zin after The Elder Cube is shown once it is achieved, not before" do
    zala = log(@unlocking_knowledge, :achieved)
    refute VisibilityGates.shown?(19_189, zala)

    {:ok, accepted, _} = QuestLog.force_accept(zala, @the_elder_cube)
    refute VisibilityGates.shown?(19_189, accepted)

    {:ok, achieved, _} = QuestLog.achieve(accepted, @the_elder_cube)
    assert VisibilityGates.shown?(19_189, achieved)
  end

  # The Exo-Lab Artemis Zin has two copies at one spot: 26072 (the earlier copy, the giver of The
  # Elder Cube and the receiver of "Unlocking Knowledge") and 50949. 26072 is shown until the copy
  # that replaces it is (19189), then hidden. Its gate is the negation of 50949's, so a player sees
  # one Artemis Zin: before 8826 only 26072 (8826 needs 5861 completed, so 5861 can be handed in
  # there); from 8826 achieved on, only 50949.
  test "the earlier Artemis Zin is hidden once the later copy's gate is met" do
    assert VisibilityGates.gate(@artemis) == {:not, 19_189}
    assert VisibilityGates.gate(@artemis_after_the_cube) == 19_189

    before = log(@unlocking_knowledge, :completed)
    {:ok, accepted, _} = QuestLog.force_accept(before, @the_elder_cube)
    assert VisibilityGates.shown?(VisibilityGates.gate(@artemis), accepted)
    refute VisibilityGates.shown?(19_189, accepted)

    {:ok, achieved, _} = QuestLog.achieve(accepted, @the_elder_cube)
    refute VisibilityGates.shown?(VisibilityGates.gate(@artemis), achieved)

    zone = zone_of([@artemis, @artemis_after_the_cube])
    gates = %{@artemis => {:not, 19_189}, @artemis_after_the_cube => 19_189}
    assert VisibilityGates.hidden(zone, gates, achieved) == MapSet.new([0])
    assert VisibilityGates.hidden(zone, gates, accepted) == MapSet.new([1])
  end

  describe "a copy the zone does not have" do
    # Sergeant Kormak of Tremor Ridge: 16664 until "He's the Brains" (3765) is achieved (gate
    # 6904: 3765 not taken or accepted), then 21263 (6910: achieved or completed), who takes it in
    # too. The captured world has no spawn of 21263 (designed_scenery.json has him, #1626).
    @kormak 16_664
    @kormak_after 21_263
    @hes_the_brains 3765

    test "the copy the zone has stands in for the hand-in" do
      zone = zone_of([@kormak])
      gates = %{@kormak => 6904}

      refute MapSet.member?(
               VisibilityGates.hidden(zone, gates, log(@hes_the_brains, :achieved)),
               0
             )

      # Handed in: nobody needs him, and his gate hides him.
      assert MapSet.member?(
               VisibilityGates.hidden(zone, gates, log(@hes_the_brains, :completed)),
               0
             )
    end

    test "with both copies in the zone, the gate decides" do
      zone = zone_of([@kormak, @kormak_after])
      gates = %{@kormak => 6904, @kormak_after => 6910}

      assert VisibilityGates.hidden(zone, gates, log(@hes_the_brains, :achieved)) ==
               MapSet.new([0])
    end

    # Conservationist Caius: 26119 is hidden while "Delivering the Bad News" (5914) is accepted and
    # its objective 1 ("Eavesdrop on Caius's conversation", TargetGroup 8159 = 26119) is not done;
    # 26997, his vignette copy, is shown then (12252). Objective 1 follows objective 0 (sequential).
    test "an open objective's only target stands in, a later one's does not" do
      zone = zone_of([26_119, 26_997])
      gates = %{26_119 => 12_251, 26_997 => 12_252}
      {:ok, accepted, _} = QuestLog.force_accept(QuestLog.new(), 5914)

      # On objective 0 ("Report to Caius", the vignette copy): 26119 is not needed yet.
      assert VisibilityGates.hidden(zone, gates, accepted) == MapSet.new([0])

      on_objective_1 = progress(accepted, 5914, [1, 0, 0, 0, 0])
      assert VisibilityGates.hidden(zone, gates, on_objective_1) == MapSet.new()
    end

    test "the chain /c quest prep completes reaches the step a giver is shown at" do
      # Arwick Redleaf (27732), the only giver of "Arwick's Revenge" (6310), is shown once
      # "Everything You Ever Wanted to Know" (8784) is achieved or completed (10009).
      assert {:ok, chain, false} = BezgelorWorld.Quest.Chain.required(6310)
      assert 8784 in chain
      refute VisibilityGates.shown?(10_009, QuestLog.new([]))

      assert VisibilityGates.shown?(
               10_009,
               QuestLog.new(for id <- chain, do: %{id: id, state: 3, objectives: []})
             )
    end
  end

  describe "at the Exo-Lab" do
    setup do
      id = 72_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      # Zala's quest state at the report: 5861 ready to hand in, 8826 not taken.
      MemoryStore.save_quest(id, %{
        id: @unlocking_knowledge,
        state: 2,
        flags: 2,
        objectives: [],
        reset: nil
      })

      zone = start_zone(world_id: 1387, instance_id: 830_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "one Artemis Zin stands there for a player in Zala's quest state", %{id: id, zone: zone} do
      artemis = artemis_zins(zone)

      assert Enum.sort(Enum.map(artemis, & &1.entity.creature_id)) == [
               @artemis,
               @artemis_after_the_cube
             ]

      guid =
        enter(zone, connection(),
          id: id,
          position: @exo_lab,
          character: [level: 5, faction_id: 166]
        )

      hidden = Instance.hidden_units(zone, guid)

      assert [@artemis] =
               for(
                 c <- artemis,
                 not MapSet.member?(hidden, c.entity.guid),
                 do: c.entity.creature_id
               )
    end

    test "the copy after The Elder Cube takes over once it is achieved", %{id: id, zone: zone} do
      [after_the_cube] = creatures_of(zone, @artemis_after_the_cube, @exo_lab, 10.0)
      conn = connection()
      guid = enter(zone, conn, id: id, position: @exo_lab, character: [level: 5, faction_id: 166])
      assert MapSet.member?(Instance.hidden_units(zone, guid), after_the_cube.entity.guid)

      {:ok, _} = Instance.quest_command(zone, guid, {:add, @the_elder_cube})
      assert MapSet.member?(Instance.hidden_units(zone, guid), after_the_cube.entity.guid)

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @the_elder_cube})
      refute MapSet.member?(Instance.hidden_units(zone, guid), after_the_cube.entity.guid)
      unit = after_the_cube.entity.guid
      assert_receive {:connection_message, {:unhide_creature, ^unit}}, 1_000
    end

    test "the copy a player's quest state hides stays out of their view when it respawns",
         %{id: id, zone: {world_id, instance_id} = zone} do
      [after_the_cube] = creatures_of(zone, @artemis_after_the_cube, @exo_lab, 10.0)
      unit = after_the_cube.entity.guid

      guid =
        enter(zone, connection(),
          id: id,
          position: @exo_lab,
          character: [level: 5, faction_id: 166]
        )

      assert MapSet.member?(Instance.hidden_units(zone, guid), unit)
      collect_packets(200)

      # Its next life is not sent to the player its gate keeps it from; the zone sent the
      # respawned unit to every player in range.
      send(
        GenServer.whereis(Instance.via_tuple(world_id, instance_id)),
        {:respawn_creature, unit}
      )

      _ = Instance.info(zone)
      refute Enum.any?(collect_packets(500), &created?(&1, unit))
      assert MapSet.member?(Instance.hidden_units(zone, guid), unit)
    end
  end

  defp created?({:server_entity_create, <<unit::little-32, _::bits>>}, guid), do: unit == guid
  defp created?(_packet, _guid), do: false

  test "Decontamination shows an occupant only in each player's untreated cages" do
    zone = start_zone(world_id: 51, instance_id: 830_000 + System.unique_integer([:positive]))
    camp = {3163.6, -927.7, -2860.7}

    spawns_by_bit = fn creature_id ->
      units = creatures_of(zone, creature_id, camp, 45.0)
      assert length(units) == 5
      Map.new(units, &{&1.spawn_def.quest_checklist_idx, &1})
    end

    cages = spawns_by_bit.(32_752)
    occupants = spawns_by_bit.(33_019)
    assert Enum.sort(Map.keys(cages)) == Enum.to_list(0..4)
    assert Enum.sort(Map.keys(occupants)) == Enum.to_list(0..4)

    for {bit, occupant} <- occupants do
      assert occupant.entity.position == cages[bit].entity.position
      assert occupant.entity.faction == 171
      assert occupant.entity.display_info > 0
      assert occupant.entity.outfit_info == 8898
      assert occupant.spawn_def.scene_prop
      refute occupant.spawn_def[:active_prop_id]
    end

    owner = System.unique_integer([:positive])
    other = System.unique_integer([:positive])

    for {id, progress, mask} <- [{owner, 2, 0b00011}, {other, 0, 0}] do
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: 6897,
        state: 1,
        flags: 0,
        objectives: [progress, 1],
        checklist: %{0 => mask},
        reset: nil
      })
    end

    player = enter(zone, connection(), id: owner, position: camp, character: [level: 16])
    neighbour = enter(zone, connection(), id: other, position: camp, character: [level: 16])
    visitor = enter(zone, connection(), id: System.unique_integer([:positive]), position: camp)

    hidden_bits = fn guid ->
      hidden = Instance.hidden_units(zone, guid)

      for {bit, unit} <- Enum.sort(occupants), MapSet.member?(hidden, unit.entity.guid), do: bit
    end

    assert hidden_bits.(player) == [0, 1]
    assert hidden_bits.(neighbour) == []
    assert hidden_bits.(visitor) == [0, 1, 2, 3, 4]

    Instance.credit_activation(zone, player, cages[2].entity.guid)

    assert hidden_bits.(player) == [0, 1, 2]
    assert hidden_bits.(neighbour) == []

    assert [%{objectives: [3, 1], checklist: %{0 => 0b00111}}] = MemoryStore.load(owner)
  end

  defp artemis_zins(zone) do
    zone
    |> Instance.creatures_in_range(@exo_lab, 10.0, true)
    |> Enum.filter(&(Names.name(:creature, &1.entity.creature_id) == "Artemis Zin"))
  end

  # (5861 has no objectives: it is achieved as it is taken.)
  defp log(quest_id, state) when state in [:achieved, :completed] do
    {:ok, info} = BezgelorWorld.Quest.Info.get(quest_id)
    goals = Enum.map(info.objectives, &BezgelorWorld.Quest.Info.max_progress/1)

    QuestLog.new([
      %{id: quest_id, state: QuestLog.state(state), flags: 2, objectives: goals, reset: nil}
    ])
  end

  defp progress(log, quest_id, objectives) do
    quest = Map.fetch!(log.quests, quest_id)
    QuestLog.new([%{quest | objectives: objectives}])
  end

  # A zone of one unit per creature, unit ids from 0.
  defp zone_of(creature_ids),
    do: %{
      creatures:
        Map.new(Enum.with_index(creature_ids), fn {id, i} ->
          {i, %{entity: %{creature_id: id}}}
        end)
    }

  test "a path gate is applied to the targets of the scan mission it names, not to others (path_index/1)" do
    # 47898 is a target of 3071, 53027 of 3156, 53417 of 3178; the merchant 24370 only goes with 1103 (8411).
    creatures =
      for {id, unit} <- [{47_898, 1}, {53_027, 2}, {53_417, 3}, {24_370, 4}],
          into: %{},
          do: {unit, %{entity: %{creature_id: id}, spawn_def: %{quest_checklist_idx: 5}}}

    assert BezgelorWorld.Zone.VisibilityGates.path_index(%{creatures: creatures}) ==
             %{1 => {19_584, 5}, 2 => {23_245, 5}, 3 => {23_587, 5}}
  end
end
