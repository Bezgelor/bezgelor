defmodule BezgelorWorld.Quest.NothingToPressTest do
  @moduledoc """
  Quest steps above level 15 whose unit the client offers nothing on: no activate spell, prompt or gossip, and
  the step is an ActivateEntity (type 5), which the client's "Interact" does not cover (it reads ActivateEntity2,
  type 9). The client sent nothing for them, so the steps could not be done.

  Two are people to come up to (`ObjectiveRules.approach_unit?/1`, the listed steps):

    * "Meet Agent Lazilo by the docks" (The Black Hoods 5070, QuestObjective 7460, Agent Lazilo 19924; GitHub
      #2466);
    * "Listen to the priests recite the Litany of Korol" (Trial of Devotion 6342, 15974, the Vigilant Priests
      49414 and 49415).

  Four are done with a spell of the client that no table grants (`ZoneAbilities`, `@designed`):

    * "Place and detonate the munitions inside the Squirg Cave" (If You Can't Beat Them, Blow Them Up 5532 and
      5719, 8274 and 8531, the Bomb Marker 24343; GitHub #2480): Spell4 30716 "Plant Squirg Bomb";
    * "Encourage Dominion / Exile Soldiers" (Rallying the Troops 7709 and 8035, 14323 and 14528; GitHub #1162):
      Spell4 41204 "Rally";
    * "Use the bomb beacon to find Hidden Explosives" (Bomb Threat 8896, 15976, the Hidden Explosive 49672; GitHub
      #1227): Spell4 47427, the Bomb Beacon;
    * "Use the CSP Disruptor to learn which of the XAS Staff has the Exo-Lab Key" (Spurious Logic 4850, 6845, the
      nine XAS staff; GitHub #1644): Spell4 26955.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, ObjectiveRules, QuestLog, ZoneAbilities}

  @accepted 1
  @achieved 2
  # CastResult SpellPreRequisites: a press with none of the ability's units in reach.
  @prerequisites 0x11

  @black_hoods 5070
  @lazilo 19_924
  # designed_spawns.json, on the step's marker (WorldLocation2 15286), world 51.
  @lazilo_at {4531.357, -946.841, -630.253}
  # The marker of the step after it, "Meet Agent Zero on the hill" (8846, WorldLocation2 15284).
  @hill {4517.221, -880.464, -891.866}

  @trial_of_devotion 6342
  # creature_spawns.json, world 22.
  @visello {49_414, {1264.748, -723.71, -1907.282}}
  @servilia {49_415, {1275.591, -723.71, -1914.839}}

  @bomb_marker 24_343
  @plant_bomb 30_716
  # WorldLocation2 17938, the marker of the munitions step.
  @bomb_spot {3823.77, -1065.226, 811.093}

  @rally 41_204
  @bomb_beacon 47_427
  @hidden_explosive 49_672

  @csp_disruptor 26_955
  # TargetGroup 1775 (of 1781 and 1782): the XAS staff of Spurious Logic.
  @xas_staff [18_004, 18_005, 18_318, 18_319, 18_320, 18_321, 18_322, 18_323, 18_324]

  defp hold(quest, objectives) do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, entry(quest, objectives))
    id
  end

  defp entry(quest, objectives),
    do: %{id: quest, state: @accepted, flags: 2, objectives: objectives, reset: nil}

  defp log(quest, objectives), do: QuestLog.new([entry(quest, objectives)])

  defp quest(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: quest(id, quest)[:objectives]

  defp near({x, y, z}, dx), do: {x + dx, y, z}

  # Position updates 0.875 m apart (125 ms at 7 m/s).
  defp walk(zone, guid, {fx, fy, fz}, {tx, ty, tz}) do
    steps = max(1, ceil(:math.sqrt((tx - fx) ** 2 + (tz - fz) ** 2) / 0.875))

    for i <- 1..steps do
      t = i / steps
      at = {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)}
      Instance.player_moved(zone, guid, at, nil)
    end

    _ = Instance.info(zone)
    :ok
  end

  defp press(zone, guid, spell, cast_id, target_id \\ 0) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell,
      target_id: target_id,
      client_cast_id: cast_id
    })
  end

  defp cast_result(spell) do
    {:ok, _cast_id, r} =
      PacketReader.read_uint32(PacketReader.new(await_packet(:server_spell_cast_result)))

    {:ok, ^spell, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    result
  end

  describe "The Black Hoods (5070)" do
    test "coming up to Agent Lazilo does \"Meet Agent Lazilo by the docks\", and the hill ends the quest" do
      zone = start_zone(world_id: 51, instance_id: 860_000 + System.unique_integer([:positive]))
      assert [lazilo] = creatures_of(zone, @lazilo, @lazilo_at, 1.0)

      # As in the reports: the agents found, the hidden talk (7465) done, 7460 at 0/1.
      id = hold(@black_hoods, [2, 0, 0, 0, 0, 1])
      way_in = near(@lazilo_at, 14.0)

      guid =
        enter(zone, connection(),
          id: id,
          position: way_in,
          character: [level: 23],
          health: 100_000
        )

      collect_packets(200)

      # 8 m short of him: nothing yet.
      walk(zone, guid, way_in, near(@lazilo_at, 8.0))
      assert [2, _, 0, 0, _, 1] = objectives(id, @black_hoods)

      walk(zone, guid, near(@lazilo_at, 8.0), near(@lazilo_at, 2.0))

      assert [2, _, 1, 0, _, 1] = objectives(id, @black_hoods),
             "coming up to Agent Lazilo did not count"

      # He stays: his own quest, Bug Sweep (5074), starts and ends with him.
      lazilo_guid = lazilo.entity.guid
      refute_receive {:connection_message, {:hide_creature, ^lazilo_guid}}, 300

      Instance.player_moved(zone, guid, @hill, nil)

      assert eventually(fn -> quest(id, @black_hoods)[:state] == @achieved end, 5_000),
             inspect(quest(id, @black_hoods))

      assert script_errors(zone) == []
    end
  end

  describe "Trial of Devotion (6342)" do
    test "the litany is heard beside the priest of either statue, once the player has meditated" do
      zone = start_zone(world_id: 22, instance_id: 860_000 + System.unique_integer([:positive]))

      for {priest, at} <- [@visello, @servilia] do
        assert [_] = creatures_of(zone, priest, at, 1.0)
        assert is_float(ObjectiveRules.approach_radius(priest))

        for {before, heard} <- [{[0, 0], [0, 0]}, {[1, 0], [1, 1]}] do
          id = hold(@trial_of_devotion, before)

          guid =
            enter(zone, connection(),
              id: id,
              position: near(at, 30.0),
              character: [level: 35, faction_id: 166],
              health: 100_000
            )

          walk(zone, guid, near(at, 30.0), near(at, 1.5))

          assert objectives(id, @trial_of_devotion) == heard,
                 "priest #{priest} from #{inspect(before)}"
        end
      end

      assert script_errors(zone) == []
    end
  end

  describe "If You Can't Beat Them, Blow Them Up (5532, 5719)" do
    test "planting the bomb is on the tracker once the cave has been searched" do
      for {quest, objective} <- [{5532, 8_274}, {5719, 8_531}] do
        assert {@plant_bomb, objective} in Abilities.wanted(log(quest, [6, 1, 1, 0]))
        refute {@plant_bomb, objective} in Abilities.wanted(log(quest, [6, 1, 0, 0]))
        refute {@plant_bomb, objective} in Abilities.wanted(log(quest, [6, 1, 1, 1]))
      end

      # The Bomb Marker stands on the step's map marker.
      assert Enum.any?(DesignedSpawns.for_world(51), fn spawn ->
               spawn.creature_id == @bomb_marker and
                 distance(List.to_tuple(spawn.position), @bomb_spot) < 1.0
             end)
    end

    test "the bomb is refused away from the spot and, planted there, does the step on both sides" do
      for {quest, faction} <- [{5532, 167}, {5719, 166}] do
        id = hold(quest, [6, 1, 1, 0])
        {world_id, _} = zone = start_zone()

        spawn_creature(world_id, @bomb_spot,
          creature_id: @bomb_marker,
          faction: 219,
          entity_type: 10
        )

        guid =
          enter(zone, connection(),
            id: id,
            position: near(@bomb_spot, 20.0),
            character: [level: 25, faction_id: faction]
          )

        collect_packets(200)
        press(zone, guid, @plant_bomb, 7)
        assert cast_result(@plant_bomb) == @prerequisites
        assert objectives(id, quest) == [6, 1, 1, 0]

        Instance.player_moved(zone, guid, near(@bomb_spot, 6.0), nil)
        press(zone, guid, @plant_bomb, 8)

        # (a 5 s cast)
        assert eventually(fn -> quest(id, quest)[:state] == @achieved end, 12_000),
               "quest #{quest}: #{inspect(quest(id, quest))}"

        assert objectives(id, quest) == [6, 1, 1, 1]
        assert script_errors(zone) == []
      end
    end
  end

  describe "Rallying the Troops (7709, 8035)" do
    test "Rally encourages every soldier within 10 m, each of them once, and leaves them standing" do
      for {quest, objective, soldier, side, faction} <- [
            {7709, 14_323, 38_974, 170, 166},
            {8035, 14_528, 40_097, 171, 167}
          ] do
        assert {@rally, objective} in Abilities.wanted(log(quest, [0]))
        assert ZoneAbilities.radius(@rally) == 10.0

        id = hold(quest, [0])
        {world_id, _} = zone = start_zone()
        at = {100.0, 0.0, 100.0}

        # 4, 7 and 9 m from the player, and one 14 m away.
        [first | _] =
          soldiers =
          for dx <- [0.0, 3.0, 5.0, 10.0],
              do: spawn_creature(world_id, near(at, dx), creature_id: soldier, faction: side)

        guid =
          enter(zone, connection(),
            id: id,
            position: near(at, -4.0),
            character: [level: 46, faction_id: faction]
          )

        collect_packets(200)
        press(zone, guid, @rally, 7)

        # GitHub #3733: one press counted the nearest soldier only.
        assert eventually(fn -> objectives(id, quest) == [3] end, 6_000),
               "quest #{quest}, first: #{inspect(objectives(id, quest))}"

        # The fourth, from nearer, with a soldier targeted who has been encouraged already. (Its cooldown, 4 s: pressed
        # until it goes off.)
        Instance.player_moved(zone, guid, near(at, 2.0), nil)

        assert eventually(
                 fn ->
                   press(zone, guid, @rally, 8, first)
                   objectives(id, quest) == [4]
                 end,
                 15_000
               ),
               "quest #{quest}, second"

        for unit <- soldiers, do: refute_received({:connection_message, {:hide_creature, ^unit}})

        # All are encouraged: a third press has no one left.
        collect_packets(300)
        press(zone, guid, @rally, 9)
        assert cast_result(@rally) == @prerequisites
        assert script_errors(zone) == []
      end
    end
  end

  describe "Bomb Threat (8896)" do
    test "the Bomb Beacon finds a Hidden Explosive within 15 m" do
      assert {@bomb_beacon, 15_976} in Abilities.wanted(log(8896, [0]))

      id = hold(8896, [0])
      {world_id, _} = zone = start_zone()
      at = {100.0, 0.0, 100.0}
      spawn_creature(world_id, at, creature_id: @hidden_explosive, faction: 219, entity_type: 10)

      guid =
        enter(zone, connection(), id: id, position: near(at, 18.0), character: [level: 35])

      collect_packets(200)
      press(zone, guid, @bomb_beacon, 7)
      assert cast_result(@bomb_beacon) == @prerequisites

      Instance.player_moved(zone, guid, near(at, 12.0), nil)
      press(zone, guid, @bomb_beacon, 8)

      assert eventually(fn -> objectives(id, 8896) == [1] end, 8_000),
             inspect(objectives(id, 8896))

      assert script_errors(zone) == []
    end
  end

  describe "Bomb Threat (8896), away from the explosives" do
    @line "The scan finds nothing here: search near the middle of the marked area."

    # The line as the client gets it.
    defp chat(text) do
      {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
      PacketWriter.to_binary(writer)
    end

    test "a scan with none in reach says where to look" do
      id = hold(8896, [0])
      {world_id, _} = zone = start_zone()
      {x, y, z} = at = {100.0, 0.0, 100.0}
      spawn_creature(world_id, at, creature_id: @hidden_explosive, faction: 219, entity_type: 10)
      from = {x - 72.0, y, z + 72.0}
      guid = enter(zone, connection(), id: id, position: from, character: [level: 35])

      collect_packets(200)
      press(zone, guid, @bomb_beacon, 7)
      assert await_packet(:server_chat) == chat(@line)
      assert objectives(id, 8896) == [0]
      assert script_errors(zone) == []
    end

    test "no such line for another spell" do
      assert ZoneAbilities.hint(@bomb_beacon) == @line
      assert ZoneAbilities.hint(@rally) == nil
    end
  end

  describe "Spurious Logic (4850)" do
    test "each of the nine XAS staff has a place" do
      placed =
        for s <- DesignedSpawns.for_world(51), s.creature_id in @xas_staff, do: s.creature_id

      assert Enum.sort(placed) == @xas_staff
    end

    test "the CSP Disruptor finds the key on one of the staff within 10 m and ends the quest" do
      # The two steps after the first are hidden and optional (flags 0x28).
      assert {@csp_disruptor, 6845} in Abilities.wanted(log(4850, [0, 0, 0]))
      assert ZoneAbilities.radius(@csp_disruptor) == 10.0

      for staff <- [18_004, 18_324] do
        id = hold(4850, [0, 0, 0])
        {world_id, _} = zone = start_zone()
        at = {100.0, 0.0, 100.0}
        unit = spawn_creature(world_id, at, creature_id: staff, faction: 171)

        guid =
          enter(zone, connection(),
            id: id,
            position: near(at, 18.0),
            character: [level: 17, faction_id: 167]
          )

        collect_packets(200)
        press(zone, guid, @csp_disruptor, 7)
        assert cast_result(@csp_disruptor) == @prerequisites
        assert objectives(id, 4850) == [0, 0, 0]

        Instance.player_moved(zone, guid, near(at, 6.0), nil)
        press(zone, guid, @csp_disruptor, 8)

        assert eventually(fn -> hd(objectives(id, 4850) || [0]) == 1 end, 8_000),
               "staff #{staff}: #{inspect(quest(id, 4850))}"

        assert eventually(fn -> quest(id, 4850)[:state] == @achieved end, 2_000),
               "staff #{staff}: #{inspect(quest(id, 4850))}"

        refute_receive {:connection_message, {:hide_creature, ^unit}}
        assert script_errors(zone) == []
      end
    end
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
