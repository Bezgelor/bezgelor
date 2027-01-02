defmodule BezgelorWorld.Quest.SpilledLoftiteTest do
  @moduledoc """
  "Denser than Diamonds" (Fatalis Fields, Farside; 6184 Exile and 6545 Dominion), GitHub #4527, report 5003, on the world's
  own spawns (world 1421).

  "Collect spilled Loftite Crystals around the Dustrunner crash site" (VirtualCollect 9562 / 10160, count 14) names two
  units in its TargetGroup 8172: the Loftite Crystal 28229 and the Pure Loftite Crystal 28233. The client gives a player
  nothing to do to them: no activate spell, no prompt, Friendly To All, and no spell may be aimed at them (Creature2
  `flags` bit 0).
  A recording of the live game (https://www.youtube.com/watch?v=0TpuU-roO4M&t=1100, 18:20 to 19:41) shows how they are
  collected: the player goes into one, it shatters and counts one of the fourteen. One shatters before the quest is taken
  too (18:07).
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 1421 on a loaded machine (`load_timeout`).
  @moduletag timeout: 300_000

  alias BezgelorCore.AI
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, Respawn}

  @farside 1421
  @crystal 28_229
  @pure 28_233
  @group 8172
  @quests [{6184, 9562, 167}, {6545, 10_160, 166}]
  # CommunicatorMessages rows that deliver them: started by the server (flag 1), with no WorldZone.
  @calls %{6184 => 2827, 6545 => 2983}
  # The quests that a player must have taken for it (Prerequisite 17569 and 17570).
  @before %{6184 => 6178, 6545 => 6516}
  @fatalis_fields 1412

  # Two crystals, and the client's ground under them.
  @first {3490.0, -718.5, -5816.0}
  @first_ground -723.0
  @second {3438.0, -723.5, -5757.0}
  @second_ground -723.2
  @third {3354.0, -711.5, -5767.0}
  @third_ground -712.8
  # The client's model of the crystal hangs over its spawn point: at the scale of 28229, 0.8, from 2.3 m to 5.6 m.
  @tip 2.3
  @top 5.6
  @middle 4.0

  describe "on the crash site" do
    setup do
      instance_id = 845_000 + System.unique_integer([:positive])
      {:ok, zone: start_zone(world_id: @farside, instance_id: instance_id, load_timeout: 240_000)}
    end

    for {quest, objective, faction} <- @quests do
      test "#{quest}: a jump into a crystal counts one of the fourteen, once", %{zone: zone} do
        {quest, objective, faction} = {unquote(quest), unquote(objective), unquote(faction)}
        id = player(quest)
        guid = come(zone, id, faction, beside(@first, @first_ground))
        count = fn -> count(id, quest, objective) end

        walk(zone, guid, @first, @first_ground)
        assert count.() == 0, "walking along under the crystal took it"

        jump(zone, guid, @first, @first_ground)
        assert count.() == 1, "the jump into the crystal counted #{count.()}"

        jump(zone, guid, @first, @first_ground)
        assert count.() == 1, "the crystal counted again"

        jump(zone, guid, @second, @second_ground)
        assert count.() == 2, "two crystals counted #{count.()}"
        assert script_errors(zone) == []
      end
    end

    test "each of the crystals is taken where it hangs", %{zone: zone} do
      crystals = creatures_of(zone, @crystal, {3400.0, -715.0, -5760.0}, 300.0)
      assert length(crystals) >= 14

      for %{entity: %{position: {x, y, z}}} <- crystals do
        id = player(6545)
        guid = come(zone, id, 166, {x - 10.0, y + @middle, z})
        move(zone, guid, {x + 3.0, y + @middle, z})
        assert count(id, 6545, 10_160) == 1, "the crystal at #{inspect({x, y, z})}"
      end
    end

    # In the recording the rider flies over a crystal at 18:24.7 and it stays.
    test "who passes over, under or beside a crystal does not take it", %{zone: zone} do
      id = player(6545)
      {x, y, z} = @first
      guid = come(zone, id, 166, {x - 10.0, y, z})

      for {where, height, aside} <- [
            # (a player is 1.9 m tall)
            {"under", @tip - 2.2, 0.0},
            {"over", @top + 0.5, 0.0},
            {"beside", @middle, 2.5}
          ] do
        move(zone, guid, {x - 6.0, y + height, z + aside})
        move(zone, guid, {x + 6.0, y + height, z + aside})
        assert count(id, 6545, 10_160) == 0, "passing #{where} the crystal took it"
        # (back round it, not through it)
        move(zone, guid, {x, y + height, z + 20.0})
      end

      move(zone, guid, {x - 6.0, y + @middle, z})
      move(zone, guid, {x + 6.0, y + @middle, z})
      assert count(id, 6545, 10_160) == 1
    end

    # In the recording a crystal lights up at the touch and its pieces fly apart 0.25 s later (18:20.7 to 18:21.0), and one is
    # not back 85 s after (18:07 and 19:32). For whom it is gone is not seen there: designed, for everybody, as the crystals
    # of "A Purer Form" are.
    test "the crystal shatters for everybody, and counts again when it has come back", %{
      zone: zone
    } do
      [one, other] = for _ <- 1..2, do: player(6545)
      guid = come(zone, one, 166, beside(@first, @first_ground))
      other_guid = come(zone, other, 166, beside(@first, @first_ground))
      crystal = crystal_at(zone, @first)
      # A client that has the crystal in view.
      CreatureViewers.add(crystal, connection())

      jump(zone, guid, @first, @first_ground)
      assert await_unit(:server_entity_death_state, crystal) == 1, "the crystal does not die"
      died = System.monotonic_time(:millisecond)
      assert broken?(zone, crystal)

      # Nothing is left to take where it hung.
      jump(zone, other_guid, @first, @first_ground)
      assert count(other, 6545, 10_160) == 0, "a crystal that is gone was taken"

      # Its remains go when the shatter is over: the model's Default_Death lasts 1.5 s.
      assert await_unit(:server_entity_destroy, crystal), "the remains stay"
      assert System.monotonic_time(:millisecond) - died >= 1_500

      send(zone_pid(zone), {:respawn_creature, crystal})
      assert eventually(fn -> not broken?(zone, crystal) end, 5_000), "it did not come back"
      jump(zone, other_guid, @first, @first_ground)
      assert count(other, 6545, 10_160) == 1, "the crystal that came back counted nothing"

      send(zone_pid(zone), {:respawn_creature, crystal})
      assert eventually(fn -> not broken?(zone, crystal) end, 5_000), "it did not come back"
      jump(zone, guid, @first, @first_ground)

      assert count(one, 6545, 10_160) == 2,
             "the crystal that came back counted nothing for who had taken it before"
    end

    # Two crystals of the recording are not back 79 and 85 s after they were taken (18:20.9 to 19:39.5, 18:07 to 19:32).
    test "a crystal comes back after 90 s" do
      assert Respawn.for_creature(Respawn.placeholder_ms(), 2, @crystal) == 90_000
    end

    test "a touch shatters a crystal without the open step too, and counts nothing", %{zone: zone} do
      stranger = 79_000 + System.unique_integer([:positive])
      MemoryStore.reset(stranger)
      done = player(6545, 14)

      for {id, place, ground} <- [
            {stranger, @first, @first_ground},
            {done, @second, @second_ground}
          ] do
        crystal = crystal_at(zone, place)
        guid = come(zone, id, 166, beside(place, ground))
        jump(zone, guid, place, ground)
        assert broken?(zone, crystal), "the crystal at #{inspect(place)} stays"
      end

      assert count(done, 6545, 10_160) == 14
      assert Map.get(MemoryStore.dump(stranger), :quests, %{}) == %{}
    end

    # In the recording the quest is offered by a call that rings 0.15 s after the rider's first touch of a crystal (18:07.2).
    for {quest, objective, faction} <- @quests do
      test "#{quest}: the first touch rings the call that offers the quest", %{zone: zone} do
        {quest, objective, faction} = {unquote(quest), unquote(objective), unquote(faction)}
        id = 79_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)

        MemoryStore.save_quest(id, %{
          id: @before[quest],
          state: 3,
          flags: 0,
          objectives: [],
          reset: nil
        })

        # Another player who could take it stands by. (What their client is sent goes to a process of its own, which keeps it.)
        bystander = 79_000 + System.unique_integer([:positive])
        MemoryStore.reset(bystander)
        on_exit(fn -> MemoryStore.reset(bystander) end)

        MemoryStore.save_quest(bystander, %{
          id: @before[quest],
          state: 3,
          flags: 0,
          objectives: [],
          reset: nil
        })

        sink = spawn_link(fn -> keep([]) end)
        come(zone, bystander, faction, beside(@first, @first_ground), connection(sink))

        guid = come(zone, id, faction, beside(@first, @first_ground))
        walk(zone, guid, @first, @first_ground)
        assert calls(collect_packets_for(500)) == []

        jump(zone, guid, @first, @first_ground)
        assert call_id(await_packet(:server_communicator_message, 10_000)) == @calls[quest]
        send(sink, {:kept, self()})
        assert_receive {:kept, [_ | _] = sent}
        assert calls(sent) == [], "the call rang for who stands by"

        # Not again within `PlayerQuests.call_gap_ms/0`, and not for who has the quest.
        jump(zone, guid, @second, @second_ground)
        taken = player(quest)
        guid = come(zone, taken, faction, beside(@third, @third_ground))
        jump(zone, guid, @third, @third_ground)
        assert count(taken, quest, objective) == 1
        assert calls(collect_packets_for(500)) == []
      end
    end

    # The crystals hang up to 23 m over the ground, so their own height is sent with them, as a scene prop's is.
    test "a crystal is sent at the height it hangs at, and is no target", %{zone: zone} do
      for crystal <- creatures_of(zone, @crystal, {3400.0, -715.0, -5760.0}, 300.0) do
        packet = ServerEntityCreate.from_creature(crystal)
        assert packet.initial_commands == :explicit
        assert packet.position == crystal.spawn_position
        refute Unit.attackable?(Unit.from_creature(crystal))
      end
    end
  end

  describe "the call that offers the quest" do
    test "does not ring on entering the quest's zone" do
      for {quest, _objective, faction} <- @quests do
        info = %{
          character: %{id: 9, level: 32, race: 1, class: 1, faction_id: faction},
          quests: QuestLog.new([%{id: @before[quest], state: 3}])
        }

        player = %{
          level: 32,
          race: 1,
          class: 1,
          faction: faction,
          meets_prerequisite: fn _ -> true end,
          log: info.quests
        }

        refute @calls[quest] in Communicator.server_calls(@farside, [@fatalis_fields], player)
        assert {_info, [_ | _] = out} = PlayerQuests.touch_call(info, @calls[quest])
        assert calls(out) == [@calls[quest]]
      end
    end

    test "rings for nobody who has the quest, has done it or is of the other side" do
      before = for {_quest, id} <- @before, do: %{id: id, state: 3}

      for {quest, _objective, faction} <- @quests do
        ring = fn faction, quests ->
          character = %{id: 9, level: 32, race: 1, class: 1, faction_id: faction}
          info = %{character: character, quests: QuestLog.new(before ++ quests)}
          {_info, out} = PlayerQuests.touch_call(info, @calls[quest])
          calls(out)
        end

        assert ring.(faction, []) == [@calls[quest]]
        assert ring.(333 - faction, []) == []

        for state <- [1, 2, 3, 5] do
          assert ring.(faction, [%{id: quest, state: state}]) == [], "state #{state}"
        end
      end
    end
  end

  describe "the rule" do
    test "is for the units of a collection step that a player can only touch" do
      # The third is the Primal Air Anomaly of "Heartbreaker" (7770), whose heart a recording shows taken by a jump into it
      # (https://www.youtube.com/watch?v=8EfoXXA_Xxg&t=584), unless a script does that step.
      units = ObjectiveRules.touched_units()
      assert MapSet.subset?(MapSet.new([@crystal, @pure]), units)
      assert MapSet.difference(units, MapSet.new([@crystal, @pure, 59_392])) == MapSet.new()
      assert MapSet.member?(units, 59_392) == not Registry.owned_objective?(18_078)

      for {quest, objective, _faction} <- @quests, unit <- [@crystal, @pure] do
        {:ok, info} = Info.get(quest)
        step = Enum.find(info.objectives, &(&1.id == objective))
        assert ObjectiveRules.matches?(step, {:activate, unit}, [@group])
        refute ObjectiveRules.matches?(step, {:kill, unit}, [@group])
      end
    end

    test "leaves out what a player presses, aims at or fights" do
      # The Singed Page (pressed, 7192), the Aquaplasm Sample (a trigger of its own, 9374), the Mysterious Wisps (9001: the
      # client does not refuse spells at them), the Eldan Relic Fragment and the Essence of Primal Water (6930, 9016:
      # beside units that are killed), and two crystals of other steps.
      for unit <- [34_983, 59_003, 54_222, 54_328, 32_819, 53_479, 13_120, 35_884],
          do: refute(ObjectiveRules.touched_unit?(unit), "#{unit}")
    end

    test "nobody can hurt such a unit" do
      for unit <- ObjectiveRules.touched_units(), faction <- [166, 167] do
        refute Faction.kill_target?(unit), "#{unit}"
        player = %{type: :player, faction: faction, reputation: %{}}
        it = %{type: :creature, faction: 219, creature_id: unit, vendor?: false}
        refute Faction.units_hostile?(player, it), "#{unit}"
      end
    end
  end

  # A character with the quest under way.
  defp player(quest, count \\ 0) do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, info} = Info.get(quest)
    at = Enum.find_index(info.objectives, &(&1.type == 32))

    MemoryStore.save_quest(id, %{
      id: quest,
      state: if(count == 14, do: 2, else: 1),
      flags: 2,
      objectives: info.objectives |> Enum.map(fn _ -> 0 end) |> List.replace_at(at, count),
      reset: nil
    })

    id
  end

  defp come(zone, id, faction, position, connection \\ nil) do
    guid =
      enter(zone, connection || connection(),
        id: id,
        position: position,
        character: [level: 32, faction_id: faction],
        health: 1_000_000
      )

    move(zone, guid, position)
    guid
  end

  defp count(id, quest, objective) do
    {:ok, info} = Info.get(quest)

    MemoryStore.dump(id).quests[quest].objectives
    |> Enum.at(Enum.find_index(info.objectives, &(&1.id == objective)))
  end

  defp beside({x, _y, z}, ground), do: {x - 12.0, ground, z}

  # A client's way: a position every eighth of a second, 7 m/s across.
  @tick 0.125
  @speed 7.0
  # A jump in Farside's low gravity: up at the speed that reaches 2.5 m in gravity 32, down by a quarter of that gravity.
  @up :math.sqrt(2 * 32 * 2.5)
  @gravity 8.0

  defp walk(zone, guid, {x, _y, z}, ground) do
    for i <- -12..12, do: move(zone, guid, {x + i * @tick * @speed, ground, z})
    move(zone, guid, {x - 12.0, ground, z + 8.0})
    move(zone, guid, {x - 12.0, ground, z})
  end

  # The jump begins where its rise takes the feet through the crystal's middle.
  defp jump(zone, guid, {x, y, z}, ground) do
    rise = y + @middle - ground
    meets = (@up - :math.sqrt(@up * @up - 2 * @gravity * rise)) / @gravity

    for i <- 0..25, t = i * @tick do
      height = max(@up * t - @gravity * t * t / 2, 0.0)
      move(zone, guid, {x + (t - meets) * @speed, ground + height, z})
    end

    move(zone, guid, {x - 12.0, ground, z + 8.0})
    move(zone, guid, {x - 12.0, ground, z})
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp crystal_at(zone, place) do
    [crystal] = creatures_of(zone, @crystal, place, 1.0)
    crystal.entity.guid
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp broken?(zone, guid) do
    creatures = :sys.get_state(zone_pid(zone), 60_000).zone_creatures
    AI.dead?(Creatures.get(creatures, guid, System.monotonic_time(:millisecond)).ai)
  end

  # Keeps what it is sent, until it is asked for it.
  defp keep(messages) do
    receive do
      {:kept, from} ->
        send(from, {:kept, messages})
        keep(messages)

      message ->
        keep([message | messages])
    end
  end

  # The communicator calls among these packets (an id of 15 bits), as a client is sent them, as `collect_packets_for/1` or
  # as `PlayerQuests` gives them.
  defp calls(packets), do: for(packet <- packets, data = call_data(packet), do: call_id(data))

  defp call_data({:sent, :server_communicator_message, data, _verdict}), do: data
  defp call_data({:player, :server_communicator_message, data}), do: data
  defp call_data({:server_communicator_message, data}), do: data
  defp call_data(_packet), do: nil

  defp call_id(data) do
    {:ok, id, _reader} = PacketReader.read_bits(PacketReader.new(data), 15)
    id
  end

  # The byte after the unit in the next packet `opcode` of that unit, or nil.
  defp await_unit(opcode, unit) do
    receive do
      {:sent, ^opcode, <<^unit::little-32, rest::binary>>, _} ->
        if rest == "", do: true, else: :binary.first(rest)
    after
      10_000 -> nil
    end
  end
end
