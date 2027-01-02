defmodule BezgelorWorld.Zone.AbductionBeamsTest do
  @moduledoc """
  GitHub #1070 (player reports 1595, 1778, 2279, 2360): "Abduction Junction" (5833,
  Whitevale), QuestObjective 8842 (type 5 ActivateEntity, data 0, count 8, TargetGroup
  6309 = the Protostar Employee 26138): "Move through abduction beams to break their hold
  on Protostar Employees". Each employee floats in an Ikthian Abduction Beam (26137,
  captured 5 m below it or at its spot) under an Ikthian Abductor Ship (26136).

  Moving through a beam did nothing, and the employees could be fought and their kill
  counted: the employee has no activate spell and no prompt, but its model (Creature2ModelInfo
  375) has the humanoid auto attack (Spell4 5960), so it was not inert scenery and so no
  pass-through unit; and as an ActivateEntity target it was a kill target, which made a
  Protostar (Faction2 255) unit fightable. The Trapped Field Researcher 49405 ("Free the
  ... trapped in rift stasis ... by jump through the rift", 15973) is the same shape.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.Instance

  @employee 26_138
  @beam 26_137
  @researcher 49_405

  # A Protostar Employee spawn in Whitevale (creature_spawns.json, world 51, spawn 5003) and
  # its beam, 5 m below it.
  @beam_foot {3037.136, -1051.955, 1207.952}
  @far {3087.0, -1051.955, 1207.952}

  setup_all do
    # Build the zone script registry once (about 6 s), not inside the first zone's load.
    _ = BezgelorWorld.Script.Registry.all()
    :ok
  end

  describe "which units are passed through" do
    test "the employees and the rift researcher are; the combatants of other move-through steps are not" do
      assert ObjectiveRules.pass_through_text?(8842)

      for creature_id <- [@employee, @researcher],
          do: assert(ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}")

      # Windyburrow critters (TargetGroup 2190 of 7140, "Gain a jump boost by moving through an
      # Eldan Power Converter"), the Roseguard of 17798, Halonzoa of 9757: hostile combatants.
      for creature_id <- [17_094, 17_097, 17_098, 17_099, 54_653, 29_592, 27_512],
          do: refute(ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}")
    end

    test "a player cannot fight an employee; its rescue is by moving through it" do
      refute Faction.kill_target?(@employee)

      employee = %{type: :creature, faction: 255, creature_id: @employee}

      for player_faction <- [166, 167] do
        player = %{type: :player, faction: player_faction, reputation: %{}}
        refute Faction.units_hostile?(player, employee), "player faction #{player_faction}"
      end
    end
  end

  describe "in Whitevale" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      for i <- [id, id + 1], do: MemoryStore.reset(i)
      on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)
      # Quest 5833 accepted: objective 8842 at 0/8.
      MemoryStore.save_quest(id, %{id: 5833, state: 1, flags: 2, objectives: [0], reset: nil})

      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
      {:ok, id: id, zone: zone}
    end

    test "moving through a beam saves its employee, once", %{id: id, zone: zone} do
      guid =
        enter(zone, connection(),
          id: id,
          position: @far,
          character: [level: 28, faction_id: 166],
          health: 1_000
        )

      collect_packets(200)

      Instance.player_moved(zone, guid, @far, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [0]

      Instance.player_moved(zone, guid, @beam_foot, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1], "moving through the beam did not save the employee"

      Instance.player_moved(zone, guid, @far, nil)
      Instance.player_moved(zone, guid, @beam_foot, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [1]
    end

    # GitHub #3162: the step counted, but the employee kept floating in its beam.
    test "a saved employee cheers, then it and its beam leave the player's view; the others stay",
         %{id: id, zone: zone} do
      {x, y, z} = @beam_foot
      # One employee hangs 5 m above its beam's foot, another stands at the foot of its own.
      for {foot, height} <- [{@beam_foot, 5.0}, {{3185.6, -1048.1, 1133.5}, 0.0}] do
        {fx, fy, fz} = foot
        [employee] = creatures_of(zone, @employee, {fx, fy + height, fz}, 1.0)
        [beam] = creatures_of(zone, @beam, foot, 1.0)
        id = if foot == @beam_foot, do: id, else: id + 1

        MemoryStore.save_quest(id, %{id: 5833, state: 1, flags: 2, objectives: [0], reset: nil})
        away = {fx + 50.0, fy, fz}

        guid =
          enter(zone, connection(),
            id: id,
            position: away,
            character: [level: 28, faction_id: 166],
            health: 1_000
          )

        flush()

        Instance.player_moved(zone, guid, away, nil)
        Instance.player_moved(zone, guid, foot, nil)

        reader = PacketReader.new(await_packet(:server_emote))
        {:ok, 28, reader} = PacketReader.read_bits(reader, 14)
        {:ok, _seed, reader} = PacketReader.read_bits(reader, 32)
        {:ok, source, _reader} = PacketReader.read_bits(reader, 32)
        assert source == employee.entity.guid

        assert Enum.sort(hidden(3_000)) == Enum.sort([employee.entity.guid, beam.entity.guid])
      end

      # The ship above it stays, and the units are still there for everyone else.
      assert [_ | _] = creatures_of(zone, 26_136, {x, y + 10.0, z}, 1.0)
      assert [_] = creatures_of(zone, @employee, {x, y + 5.0, z}, 1.0)
    end
  end

  # GitHub #3162: two employees float in the beam near (3113, -1053, 1174), one at its foot and one 5 m above. The
  # player's way through reaches both, but with 7 of 8 saved only one of them counts and leaves. A saved employee is
  # back after its respawn time, and the beam with the first of them.
  test "a beam that still holds a second employee stays; with both saved it goes too, and it is back with the first" do
    {world_id, instance_id} =
      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

    {x, y, z} = foot = {3113.4, -1053.1, 1173.9}
    [low] = creatures_of(zone, @employee, foot, 1.0)
    [high] = creatures_of(zone, @employee, {x, y + 5.0, z}, 1.0)
    [beam] = creatures_of(zone, @beam, foot, 1.0)
    both = Enum.sort([low.entity.guid, high.entity.guid])

    gone = fn saved ->
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: 5833, state: 1, flags: 2, objectives: [saved], reset: nil})
      away = {x + 50.0, y, z}

      guid =
        enter(zone, connection(),
          id: id,
          position: away,
          character: [level: 28, faction_id: 166],
          health: 1_000
        )

      flush()
      Instance.player_moved(zone, guid, away, nil)
      Instance.player_moved(zone, guid, foot, nil)
      {guid, hidden(3_000)}
    end

    assert {_, [last]} = gone.(7)
    assert last in both
    {guid, units} = gone.(0)
    assert Enum.sort(units) == Enum.sort([beam.entity.guid | both])

    # The first saved comes back while the second is still away.
    instance = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    second = :sys.get_state(instance).player_info[guid].held_units[beam.entity.guid]
    [first] = Enum.reject([low, high], &(&1.entity.guid == second))
    height = first.entity.position |> elem(1) |> Float.round(1)

    :sys.replace_state(instance, fn state ->
      update_in(state.player_info[guid].quests.quests[5833].used_units, fn used ->
        kept = Enum.reject(used, fn {_, {@employee, [_x, at | _]}, _} -> at == height end)
        assert length(kept) == length(used) - 1
        kept
      end)
    end)

    send(instance, {:recheck_hidden, guid})
    beam_guid = beam.entity.guid
    assert_receive {:connection_message, {:unhide_creature, ^beam_guid}}, 1_000
    away = Instance.hidden_units(zone, guid)
    assert Enum.filter([beam_guid | both], &(&1 in away)) == [second]
  end

  defp flush do
    receive do
      _ -> flush()
    after
      300 -> :ok
    end
  end

  # The units hidden from the player, until `ms` pass without one.
  defp hidden(ms) do
    receive do
      {:connection_message, {:hide_creature, guid}} -> [guid | hidden(ms)]
    after
      ms -> []
    end
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, 5833]) || %{})[:objectives]
end
