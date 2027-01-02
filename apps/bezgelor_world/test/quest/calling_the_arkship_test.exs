defmodule BezgelorWorld.Quest.CallingTheArkshipTest do
  @moduledoc """
  "Calling the Arkship" (Quest2 4926, Galeras), step 1 "Speak with Technician Nanci" (QuestObjective 6960). A
  recording of the live game shows a scene: she answers, walks to the radio, a Dominion mortar kills her, and only
  then is the step done. It was done at once by talking to her. `BezgelorWorld.Scripts.CallingTheArkship` runs it.
  Sergeant Kara, who takes the quest, came alone and stood along the wall; she has her Granok Troopers now.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 51 on a loaded machine (`load_timeout`), and the scene's 16 to 46 s.
  @moduletag timeout: 300_000

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.CallingTheArkship

  @quest 4926
  @nanci 18_761
  @mortar 18_784
  @camera_shake 27_301
  @place {5245.442, -882.4587, -2349.449}
  # Target Dummies, the first pile on the way up (it gives "Target This", 4758).
  @dummies 20_228
  @pile {5286.8, -867.2, -2351.8}
  @kara 18_843
  @kara_at {5193.95, -885.577, -2318.95}
  @trooper 36_368
  @landing {5170.0, -888.3, -2302.0}
  @radio_place {5236.682, -883.254, -2355.228}
  @player_at {5243.4, -882.6, -2350.6}

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 867_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [
          {:map, :all, CallingTheArkship, nil},
          {:creature, [@dummies], CallingTheArkship.Dummies, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  test "Nanci says her lines, walks to the radio, dies there, and then the step is done", %{
    id: id,
    zone: zone
  } do
    guid = arrive(zone, id, [0, 0])
    world = world_nanci(zone)
    copy = own_nanci(zone, guid)
    assert world in hidden(zone, guid)

    Instance.entity_interact(zone, guid, copy.entity.guid)
    # (ServerUnitInUse: the talk mark and the prompt go)
    own = copy.entity.guid

    {:ok, w} =
      ServerUnitInUse.write(%ServerUnitInUse{unit_id: own, in_use: true}, PacketWriter.new())

    in_use = PacketWriter.to_binary(w)
    assert_receive {:sent, :server_unit_in_use, ^in_use, _}, 3_000
    assert objectives(id) == [0, 0], "the talk alone does not do the step"

    assert_action(zone, {:say, {:spawned, _}, {:text_id, 165_149}}, 8_000)

    assert_action(
      zone,
      {:say, {:spawned, _}, "Looks like I've got it workin' again!" <> _},
      9_000
    )

    assert distance(copy(zone, world).entity.position, @radio_place) < 0.5
    assert objectives(id) == [0, 0]

    assert_action(zone, {:cast, {:spawned, _}, 27_300, _, _}, 3_000)
    assert_action(zone, {:kill, {:spawned, _}}, 6_000)
    assert eventually(fn -> objectives(id) == [1, 0] end, 3_000), inspect(objectives(id))

    refute Enum.any?(actions(zone), fn {_, action} -> inspect(action) =~ "self.visual" end)

    # The camera shakes once, at the hit (4 s after the shot) and before she is dead.
    log = Instance.scripts(zone, :log)
    # She holds her gesture until the hit: it is sent a second time.
    [first, second] =
      for %{action: {:visual_effect, _, 1362}, at: at} <- Enum.reverse(log), do: at

    assert second - first > 3_000
    [shot] = for %{action: {:cast, _, 27_300, _, _}, at: at} <- log, do: at
    [shake] = for %{action: {:cast, _, @camera_shake, _, _}, at: at} <- log, do: at
    assert shake - shot > 3_000
    packets = collect_packets_for(1_000)

    assert [cast] =
             for(
               {:server_spell_start, <<cast::little-32, _::binary>> = data} <- packets,
               spell(data) == @camera_shake,
               do: cast
             )

    dead = copy.entity.guid

    shaken =
      Enum.find_index(packets, &match?({:server_spell_go, <<^cast::little-32, _::binary>>}, &1))

    died =
      Enum.find_index(
        packets,
        &match?({:server_entity_death_state, <<^dead::little-32, _::binary>>}, &1)
      )

    assert died, "no death packet"
    assert shaken < died
    assert alive?(zone, world), "the world's Nanci is not the one who dies"
    assert world in hidden(zone, guid), "she stays gone for who saw her die"

    # The scene clears up after itself; she stays gone for this player.
    clear = CallingTheArkship.timings().clear - CallingTheArkship.timings().credit
    assert eventually(fn -> creatures_of(zone, @mortar, @place, 40.0) == [] end, clear + 5_000)
    assert world in hidden(zone, guid)
    assert script_errors(zone) == []
  end

  test "another player in town is sent nothing of the scene", %{id: id, zone: zone} do
    guid = arrive(zone, id, [0, 0])
    world = world_nanci(zone)
    other = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    {:ok, heard} = Agent.start_link(fn -> [] end)
    listener = spawn_link(fn -> listen(heard) end)
    enter(zone, listener, id: other, position: @player_at, character: [level: 15])

    talk(zone, guid)
    assert_action(zone, {:visual_effect, {:spawned, _}, 1362}, 15_000)
    assert_receive {:sent, :server_cinematic_visual_effect_add, _, _}, 5_000
    refute listener in CreatureViewers.viewers(copy(zone, world).entity.guid)
    refute :server_cinematic_visual_effect_add in Agent.get(heard, & &1)

    # The shot that kills her is the player's own too.
    assert eventually(fn -> creatures_of(zone, @mortar, @place, 40.0) != [] end, 5_000)
    [mortar] = creatures_of(zone, @mortar, @place, 40.0)
    assert mortar.spawn_def[:only_for] == guid
    refute listener in CreatureViewers.viewers(mortar.entity.guid)
  end

  test "the scene is bound to Galeras" do
    assert {CallingTheArkship, nil} in BezgelorWorld.Script.Registry.lookup(:map, 51)
  end

  test "who leaves in the middle of the scene finds Nanci again and can start it anew", %{
    id: id,
    zone: zone
  } do
    guid = arrive(zone, id, [0, 0])
    talk(zone, guid)
    assert_action(zone, {:say, {:spawned, _}, {:text_id, 165_147}})

    Instance.leave(zone, guid)
    assert eventually(fn -> length(nancis(zone)) == 1 end, 3_000)
    guid = arrive(zone, id, [0, 0])
    talk(zone, guid)
    assert eventually(fn -> said(zone, 165_147) == 2 end, 3_000)
  end

  test "taking the quest gives the player a Nanci of their own", %{id: id, zone: zone} do
    guid = enter(zone, connection(), id: id, position: @player_at, character: [level: 15])
    world = world_nanci(zone)
    refute world in hidden(zone, guid)
    assert length(nancis(zone)) == 1

    Instance.quest_command(zone, guid, {:add, @quest})
    assert own_nanci(zone, guid)
    assert world in hidden(zone, guid)

    trigger(zone, "CallingTheArkship", :on_quest_state_change, [%{guid: guid}, @quest, 1, nil])
    assert length(nancis(zone)) == 2, "one copy, however often"
  end

  # The recording, 1:08: the mayor's call at the Target Dummies, once, on the way up only.
  test "Mayor Crofton calls about the Target Dummies on the way up the mountain", %{
    id: id,
    zone: zone
  } do
    guid = arrive(zone, id, [1, 0], 1, {5286.8, -867.2, -2300.0})
    Process.sleep(500)
    refute Enum.any?(actions(zone), &match?({_, {:talking_head, _, _}}, &1))

    for _ <- 1..2 do
      Instance.player_moved(zone, guid, @pile, nil)
      Process.sleep(600)
      Instance.player_moved(zone, guid, {5286.8, -867.2, -2300.0}, nil)
      Process.sleep(600)
    end

    assert [{_, {:talking_head, ^guid, {:text, 176_731, 17_553}}}] =
             Enum.filter(actions(zone), &match?({_, {:talking_head, _, _}}, &1))

    assert_receive {:sent, :server_story_text_communicator, _, _}, 1_000

    other = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    arrive(zone, other, [0, 0], 1, @pile)

    # Nor to who has the dummies' quest already.
    third = 79_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(third) end)
    MemoryStore.save_quest(third, %{id: 4758, state: 1, flags: 2, objectives: [0], reset: nil})
    arrive(zone, third, [1, 0], 1, @pile)
    Process.sleep(600)
    assert Enum.count(actions(zone), &match?({_, {:talking_head, _, _}}, &1)) == 1
  end

  # QuestState 7, Ignored: a dropped quest hidden in the quest log.
  test "who dropped the quest and hid it finds Nanci when they come back", %{id: id, zone: zone} do
    guid = arrive(zone, id, [1, 0], 7)
    world = world_nanci(zone)
    Process.sleep(500)
    refute world in hidden(zone, guid)
  end

  test "a second press during the scene starts nothing", %{id: id, zone: zone} do
    guid = arrive(zone, id, [0, 0])
    talk(zone, guid)
    assert_action(zone, {:say, {:spawned, _}, {:text_id, 165_147}})
    talk(zone, guid)
    Process.sleep(500)
    assert said(zone, 165_147) == 1
    assert length(nancis(zone)) == 2
  end

  test "dropping the quest ends the scene and brings Nanci back", %{id: id, zone: zone} do
    guid = arrive(zone, id, [0, 0])
    world = world_nanci(zone)
    talk(zone, guid)
    assert_action(zone, {:say, {:spawned, _}, {:text_id, 165_147}})

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> copy(zone, world) == nil end, 3_000)
    assert eventually(fn -> world not in hidden(zone, guid) end, 2_000)
    Process.sleep(CallingTheArkship.timings().finished)
    refute Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, 165_149}}}, &1))
  end

  test "who has done the step finds no Nanci; who has not has their own", %{id: id, zone: zone} do
    done = arrive(zone, id, [1, 0])
    world = world_nanci(zone)
    assert eventually(fn -> world in hidden(zone, done) end, 2_000)

    other = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    open = arrive(zone, other, [0, 0])
    assert own_nanci(zone, open)
    assert length(nancis(zone)) == 2
  end

  # Killed she comes back after a minute. Who entered meanwhile was not asked about her: the town had her again for them.
  test "who enters while the town's Nanci is dead does not see her come back", %{
    id: id,
    zone: zone
  } do
    world = world_nanci(zone)
    killer = enter(zone, connection(), position: @player_at, character: [level: 50])
    damage(zone, world, killer, 10_000_000)
    assert eventually(fn -> not alive?(zone, world) end, 3_000)

    done = arrive(zone, id, [1, 0])
    assert eventually(fn -> world in hidden(zone, done) end, 2_000)

    other = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(other) end)
    conn = connection()
    open = arrive(zone, other, [0, 0], 1, @player_at, conn)
    assert {x, y, z} = own_nanci(zone, open).entity.position
    assert distance({x, y, z}, @place) < 0.1

    {world_id, instance_id} = zone
    send(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), {:respawn_creature, world})
    assert eventually(fn -> alive?(zone, world) end, 3_000)
    assert world in hidden(zone, done) and world in hidden(zone, open)
    refute conn in CreatureViewers.viewers(world)
  end

  # Two recordings and Jabbithole's sightings show them: two beside Kara, two by the landing zone.
  test "Kara waits before the Chronicle House with her troopers once the arkship is called", %{
    id: id,
    zone: zone
  } do
    assert [kara] = creatures_of(zone, @kara, @kara_at, 3.0)
    assert distance(kara.entity.position, @kara_at) < 0.3
    beside = creatures_of(zone, @trooper, @kara_at, 4.0)
    landing = creatures_of(zone, @trooper, @landing, 6.0)
    assert {length(beside), length(landing)} == {2, 2}
    company = for c <- [kara | beside ++ landing], do: c.entity.guid

    open = arrive(zone, id, [1, 0])
    assert eventually(fn -> Enum.all?(company, &(&1 in gated(zone, open))) end, 2_000)

    called = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(called) end)
    guid = arrive(zone, called, [1, 1], 2)
    refute Enum.any?(company, &(&1 in gated(zone, guid)))
  end

  # ServerSpellStart: the cast's id (32 bits), then the Spell4 id (18 bits).
  defp spell(data) do
    {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
    spell4_id
  end

  # A connection that only notes the opcodes it is sent.
  defp listen(heard) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, _}} -> Agent.update(heard, &[opcode | &1])
      _ -> :ok
    end

    listen(heard)
  end

  defp arrive(zone, id, progress, state \\ 1, position \\ @player_at, conn \\ connection()) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: progress,
      reset: nil
    })

    enter(zone, conn, id: id, position: position, character: [level: 15])
  end

  defp own_nanci(zone, guid) do
    find = fn -> Enum.find(nancis(zone), &(&1.spawn_def[:only_for] == guid)) end
    assert eventually(fn -> find.() != nil end, 3_000)
    find.()
  end

  defp talk(zone, guid),
    do: Instance.entity_interact(zone, guid, own_nanci(zone, guid).entity.guid)

  defp said(zone, text),
    do: Enum.count(actions(zone), &match?({_, {:say, _, {:text_id, ^text}}}, &1))

  defp nancis(zone), do: creatures_of(zone, @nanci, @place, 40.0)

  defp world_nanci(zone) do
    assert [nanci] = Enum.reject(nancis(zone), &Map.has_key?(&1.spawn_def, :only_for))
    nanci.entity.guid
  end

  defp copy(zone, world), do: Enum.find(nancis(zone), &(&1.entity.guid != world))

  defp alive?(zone, guid),
    do: Enum.any?(nancis(zone), &(&1.entity.guid == guid and &1.ai.state != :dead))

  defp hidden(zone, guid), do: out_of_view(zone, guid, :script_hidden)
  defp gated(zone, guid), do: out_of_view(zone, guid, :gated_units)

  defp out_of_view({world_id, instance_id}, guid, kind) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    Map.get(state.player_info[guid], kind) || MapSet.new()
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
