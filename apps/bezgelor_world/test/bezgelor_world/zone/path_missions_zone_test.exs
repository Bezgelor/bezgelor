defmodule BezgelorWorld.Zone.PathMissionsZoneTest do
  @moduledoc """
  The remaining path mission types driven through a real zone instance
  (`BezgelorWorld.Zone.PathHooks`): Soldier holdouts on the scripting layer
  (win, timed win, leaving), Explorer nodes (movement and the client's
  report), cartography, Scientist scanbot scans, and the progress feed.
  Every packet is checked by the client oracle (ScriptCase).
  """
  use BezgelorWorld.ScriptCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.BossWire
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "PathTestSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # Northern Wilds (subzone of 35): Soldier episode 8, Explorer 9, Scientist 28.
  @northern_wilds 35
  # Galeras (zone 29, world 51): Exile Soldier episode 51.
  @galeras 29
  # The client's quest test island (world 625), zone of its Soldier episode 46.
  @test_island 642
  @holdout_yeti 156
  @holdout_timed 34
  @vista 35
  @survey 1254
  @survey_map 1
  # Vista 35's node: WorldLocation2 8912
  @vista_node {4469.2, -701.6, -5516.5}
  @scan_vitalium 160
  @vitalium_crystal 15_888

  # Levian Bay (world 1387, zone 1304): Dominion Soldier episode 226. HOLDOUT:
  # Fray in the Fog (1261, PathSoldierEvent 183) at WorldLocation2 19380,
  # beacon 26129; its attackers are level 3 in Creature2. Fire in the Sky's
  # beacon 26715 is level 4 there.
  @levian_bay 1304
  @dominion 166
  @fray_in_the_fog 1261
  @fray_place {-3613.92, -981.22, -6242.2}
  @fray_beacon 26_129
  @sky_beacon 26_715

  # Ellevar (zone 37): Dominion Scientist episode 251. Experimentation mission 1808 is
  # PathScientistExperimentation 8, at the Collegium Microscope (Creature2 33072); its patterns are
  # PathScientistExperimentationPattern 22, 23, 24 and 29.
  @ellevar 37
  @primal_engineering 1808
  @collegium_microscope 33_072
  @experiment_8_patterns [22, 23, 24, 29]

  setup do
    previous = Application.get_env(:bezgelor_world, :holdout_time_scale)
    Application.put_env(:bezgelor_world, :holdout_time_scale, 0.02)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :holdout_time_scale, previous),
        else: Application.delete_env(:bezgelor_world, :holdout_time_scale)
    end)

    :ok
  end

  # A holdout beacon unit at a holdout's place (the Yeti holdout's by default), at `level`.
  defp spawn_beacon(zone, creature_id, position \\ {4157.45, -744.21, -5536.05}, level \\ 1) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: creature_id,
            health: 100,
            position: position,
            level: level
        }

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 171, faction2: 171, entity_type: 10})
      end)

    guid
  end

  defp start(path, id, world_zone_id \\ @northern_wilds, opts \\ []) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    world_id = opts[:world_id] || 961_000 + System.unique_integer([:positive])
    scripts = [{:map, [world_id], Spawner, nil} | Keyword.get(opts, :scripts, [])]
    zone = start_zone(world_id: world_id, scripts: scripts)
    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: Keyword.get(opts, :position, {4157.0, -744.0, -5536.0}),
        character:
          [active_path: path, world_zone_id: world_zone_id] ++
            Keyword.take(opts, [:faction_id, :level])
      )

    _ = collect_packets(300)
    {zone, guid}
  end

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, state, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags, state: state}
  end

  # ServerQuestSpellShortcut: spell 18, reason 3, source 32, add 1
  defp shortcut(data) do
    r = PacketReader.new(data)
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source, r} = PacketReader.read_bits(r, 32)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    %{spell: spell, reason: reason, source: source, add: add == 1}
  end

  # The client oracle checks every packet, which takes time: generous timeouts.
  defp await_mission(mission, timeout \\ 60_000) do
    data = await_packet(:server_path_mission_update, timeout)

    case mission_update(data) do
      %{id: ^mission} = update -> update
      _ -> await_mission(mission, timeout)
    end
  end

  # The Soldier throws the tool at `target` until the mission counts it: its next ServerPathMissionUpdate. Each unit
  # deflects 5% of the attacks on it at base, and the client is shown a deflect entry for one. The throw itself then
  # still runs its 15 s on the target, and the client lets no second one at it before that is over (the tool's target
  # prerequisite 6718: not under 28564). So the Soldier throws again at its ServerSpellFinish, as a player does. A throw
  # with no answer is never repeated, and a third deflect is not taken for bad luck: at 5% each, that is 1 in 8,000.
  defp throw_until_counted(zone, guid, target, mission, spell4_id, n \\ 1) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: spell4_id,
      target_id: target,
      client_cast_id: 6 + n
    })

    case await_answer(mission, {guid, target, spell4_id, 0}) do
      :deflected when n < 3 ->
        await_packet(:server_spell_finish, 30_000)
        throw_until_counted(zone, guid, target, mission, spell4_id, n + 1)

      :deflected ->
        flunk("#{n} throws in a row were deflected")

      update ->
        update
    end
  end

  defp await_answer(mission, deflect) do
    receive do
      {:sent, opcode, data, verdict} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"

        cond do
          opcode == :server_path_mission_update and match?(%{id: ^mission}, mission_update(data)) ->
            mission_update(data)

          opcode == :server_spell_cast_result ->
            flunk("the throw was refused: #{Base.encode16(data)}")

          deflect in BossWire.strikes([{opcode, data}]) ->
            :deflected

          true ->
            await_answer(mission, deflect)
        end
    after
      60_000 -> flunk("the throw had no answer within 60 s")
    end
  end

  # The mission's next update, and every packet that came before it.
  defp until_mission(mission, seen \\ []) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected: #{inspect(verdict)}"

        case op == :server_path_mission_update and mission_update(data) do
          %{id: ^mission} = update -> {update, seen}
          _ -> until_mission(mission, [{op, data} | seen])
        end
    after
      60_000 -> flunk("no update of mission #{mission}")
    end
  end

  # Every packet up to the one with this very payload.
  defp until_packet(opcode, payload, seen \\ []) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected: #{inspect(verdict)}"
        if {op, data} == {opcode, payload}, do: seen, else: until_packet(opcode, payload, [{op, data} | seen])
    after
      10_000 -> flunk("no such #{opcode}; came: #{inspect(Enum.uniq(for {op, _} <- seen, do: op))}")
    end
  end

  defp stand_state(unit, state) do
    alias BezgelorProtocol.Packets.World.ServerEntityStandState
    {:ok, writer} = ServerEntityStandState.write(%ServerEntityStandState{unit_id: unit, stand_state: state}, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # Kill whatever the holdout spawned around its place (not its beacon) until it
  # ends: the ServerPathSoldierHoldoutEnd payload and `{creature_id, level}` of
  # every unit hit.
  # `spare` lists Creature2 ids left alone (a Defend holdout's protected units).
  defp fight(zone, guid, position, deadline, seen \\ [], hit \\ MapSet.new(), spare \\ []) do
    if System.monotonic_time(:millisecond) > deadline do
      flunk(
        "the holdout never ended: #{inspect(script_errors(zone))} #{inspect(Enum.frequencies(seen))}"
      )
    else
      targets =
        for c <- Instance.creatures_in_range(zone, position, 60.0),
            # (16585: the ring on the ground, of a faction that is friendly to every player)
            c.entity.creature_id not in [nil, 0, 16_585 | spare],
            BezgelorData.Paths.holdout_for_beacon(c.entity.creature_id) == nil,
            (c.entity.health || 0) > 0 do
          Instance.damage_creature(zone, c.entity.guid, guid, 1_000_000)
          {c.entity.creature_id, c.entity.level}
        end

      hit = MapSet.union(hit, MapSet.new(targets))

      receive do
        {:sent, :server_path_soldier_holdout_end, data, verdict} ->
          assert verdict == :ok
          {data, hit}

        {:sent, op, _data, verdict} ->
          assert verdict == :ok, "#{op} rejected: #{inspect(verdict)}"
          fight(zone, guid, position, deadline, [op | seen], hit, spare)
      after
        200 -> fight(zone, guid, position, deadline, seen, hit, spare)
      end
    end
  end

  # ServerPathSoldierHoldoutEnd: {PathSoldierEvent, PlayerPathSoldierResult}.
  defp ending_reason(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # ServerPathScientistScanbotState's unit (0: no scanbot).
  defp scanbot_unit(data) do
    {:ok, unit, _} = PacketReader.read_bits(PacketReader.new(data), 32)
    unit
  end

  describe "Soldier holdouts (Scripts.PathHoldout)" do
    test "a Holdout: status, waves, the boss wave, success completes the mission" do
      {zone, guid} = start(0, 9_101_001)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})

      status = await_packet(:server_path_soldier_holdout_status, 30_000)
      assert {:ok, 2, _} = PacketReader.read_bits(PacketReader.new(status), 14)

      _ = await_packet(:server_path_soldier_hold_out_next_wave, 30_000)

      {ending, _hit} =
        fight(
          zone,
          guid,
          {4157.45, -744.21, -5536.05},
          System.monotonic_time(:millisecond) + 120_000
        )

      r = PacketReader.new(ending)
      {:ok, 2, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 9, _} = PacketReader.read_bits(r, 32)

      assert %{completed: true} = await_mission(@holdout_yeti)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
      assert MemoryStore.dump(9_101_001).missions[@holdout_yeti].completed
    end

    test "pressing F on the beacon (ClientActivateUnit) starts the holdout" do
      # The real client sends ClientActivateUnit, not ClientActivateUnitCast, for a
      # holdout beacon ("Press F to activate"): a tester's F did nothing before.
      {zone, guid} = start(0, 9_101_009)
      beacon = spawn_beacon(zone, 12_508)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert is_binary(await_packet(:server_path_soldier_holdout_status, 30_000))
    end

    test "a holdout whose start failed doesn't hold the mission's place: the next start begins it" do
      # 1.2.10: the start raised, the run stayed without a state (switched off after five errors), and every
      # press after that joined the run that never began.
      {{world_id, instance_id} = zone, guid} = start(0, 9_101_031)
      key = {:path_holdout, @holdout_yeti}

      :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
        scripts =
          state
          |> BezgelorWorld.Zone.ScriptHooks.scripts()
          |> BezgelorWorld.Zone.Scripts.add(key, :map, BezgelorWorld.Scripts.PathHoldout, %{}, nil)
          |> BezgelorWorld.Zone.Scripts.update(key, &%{&1 | disabled: true})

        Map.put(state, :scripts, scripts)
      end)

      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      assert is_binary(await_packet(:server_path_soldier_holdout_status, 30_000))
      assert %{disabled: false} = script(zone, "PathHoldout")
    end

    test "a wave is announced after the status that goes with it" do
      # (slower than the others: the zone's first wave loads its tables, longer than the whole event at 0.02)
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
      {zone, guid} = start(0, 9_101_016)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      # Two waves: nobody kills the first, so the second comes by the clock.
      order =
        for _ <- 1..4 do
          assert_receive {:sent, opcode, _, _}
                         when opcode in [
                                :server_path_soldier_holdout_status,
                                :server_path_soldier_hold_out_next_wave
                              ],
                         30_000

          opcode
        end

      assert order == [
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave,
               :server_path_soldier_holdout_status,
               :server_path_soldier_hold_out_next_wave
             ]
    end

    test "a script reload ends the holdout and takes its wave away" do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
      {{world, instance} = zone, guid} = start(0, 9_101_017)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      _ = await_packet(:server_path_soldier_hold_out_next_wave, 30_000)

      attackers =
        BezgelorData.Paths.holdout(@holdout_yeti).waves
        |> Enum.flat_map(& &1.spawns)
        |> Enum.map(&elem(&1, 0))
        |> Enum.uniq()

      wave = fn ->
        for id <- attackers,
            c <- creatures_of(zone, id, {4157.45, -744.21, -5536.05}, 25.0),
            do: c
      end

      assert eventually(fn -> wave.() != [] end, 2_000)

      send(GenServer.whereis(Instance.via_tuple(world, instance)), :scripts_reloaded)
      assert ending_reason(await_packet(:server_path_soldier_holdout_end, 30_000)) == {2, 8}
      assert eventually(fn -> wave.() == [] end, 2_000)
    end

    test "a Timed holdout is won by lasting its time" do
      {zone, guid} = start(0, 9_101_002)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_timed})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      ending = await_packet(:server_path_soldier_holdout_end, 60_000)
      r = PacketReader.new(ending)
      {:ok, 13, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 9, _} = PacketReader.read_bits(r, 32)
      assert %{completed: true} = await_mission(@holdout_timed)
    end

    test "a Holdout whose waves have no attacker is won once its last wave is out, not failed at its time limit" do
      # Mission 230 (a test island, PathSoldierEvent 1): no creature for any wave. Nothing can die to
      # clear a wave, so such a holdout used to end FailTimeOut (1) after maxEventTime with nothing to
      # fight (the day-one Exile Soldier, round 20261105T010550).
      {zone, guid} = start(0, 9_101_011, @test_island, position: {-147.1, -952.6, 127.6})
      Instance.path_mission(zone, guid, {:start_holdout, 230})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      ending = await_packet(:server_path_soldier_holdout_end, 60_000)
      r = PacketReader.new(ending)
      {:ok, 1, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 9, _} = PacketReader.read_bits(r, 32)
      assert %{completed: true} = await_mission(230)
    end

    test "Conquer the Pell sends the Pell, and killing every wave wins it" do
      position = {5638.8, -1011.0, -2063.7}
      {zone, guid} = start(0, 9_101_013, @galeras, position: position, faction_id: 167)
      Instance.path_mission(zone, guid, {:start_holdout, 432})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      {ending, hit} = fight(zone, guid, position, System.monotonic_time(:millisecond) + 120_000)

      assert ending_reason(ending) == {74, 9}
      # The boss, Squall-Breaker, came with the Thundercall Pell.
      assert Enum.any?(hit, fn {creature, level} -> creature == 16_913 and level == 18 end),
             inspect(hit)
    end

    # The Beryl Forest's own animals of this holdout stood round its beacon for good, as the archive had seen them
    # (creature_spawns_jabbithole.json); none stands there now, so the holdout has to bring every one.
    test "Grimtail Ambush (2223, the Beryl Forest) brings all of its own: four kinds of Treetoppers, then the Guardian" do
      place = {1977.53, -921.34, -1662.61}
      own = [39_219, 39_221, 39_229, 39_230, 43_517]
      {:ok, farside} = BezgelorData.Store.get_creature_spawns(1421)
      assert Enum.filter(farside.creature_spawns, &(&1.creature_id in own)) == []

      {zone, guid} = start(0, 9_102_223, 2034, position: place, faction_id: 167, level: 50)
      Instance.path_mission(zone, guid, {:start_holdout, 2223})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      {ending, hit} = fight(zone, guid, place, System.monotonic_time(:millisecond) + 120_000)
      assert ending_reason(ending) == {420, 9}
      assert hit |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() == own
    end

    # The same for the other two Soldier missions of Farside whose attackers stood there for good, both sides'.
    for {mission, name, event, faction, place, own, spare} <- [
          {1536, "Ikthian Infestation, Exile", 252, 167, {3375.7, -726.69, -5117.67},
           [28_809, 28_813, 28_814, 43_969, 43_971], [44_032]},
          {1604, "Ikthian Infestation, Dominion", 267, 166, {3453.91, -724.42, -5095.64},
           [28_809, 28_813, 28_814, 43_969, 43_971], [44_033]},
          {2248, "Skeech Security, Exile", 421, 167, {1106.38, -965.59, -1401.06},
           [39_365, 39_366, 39_368, 39_369, 43_400, 43_401, 43_403, 43_408], [39_343, 39_344, 39_345]},
          {2349, "Skeech Security, Dominion", 434, 166, {1210.99, -963.62, -1713.7},
           [39_365, 39_366, 39_368, 39_369, 43_400, 43_401, 43_403, 43_408], [39_881, 39_882, 39_883]}
        ] do
      @tag mission: {mission, event, faction, place, own, spare}
      test "#{name} (#{mission}) brings all of its own, and none of them stands there before", %{mission: mission} do
        {mission, event, faction, place, own, spare} = mission
        {:ok, farside} = BezgelorData.Store.get_creature_spawns(1421)
        assert Enum.filter(farside.creature_spawns, &(&1.creature_id in own)) == []

        {zone, guid} = start(0, 9_100_000 + mission, 936, position: place, faction_id: faction, level: 50)
        Instance.path_mission(zone, guid, {:start_holdout, mission})
        _ = await_packet(:server_path_soldier_holdout_status, 30_000)

        {ending, hit} =
          fight(zone, guid, place, System.monotonic_time(:millisecond) + 120_000, [], MapSet.new(), spare)

        assert ending_reason(ending) == {event, 9}
        assert hit |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() == own
      end
    end

    test "attackers no participant can attack are not spawned: a holdout of the faction's own people is won" do
      # A unit the participants cannot attack could never be killed, and the holdout ended FailTimeOut (the
      # day-one Exile Soldier, round 20261105T010550, 30 futile fights). Mission 662's attackers are Dominion
      # (faction 170), so a Dominion player (started directly) gets none of them.
      {zone, guid} = start(0, 9_101_012, @galeras, position: {4733.6, -863.7, -2092.5}, faction_id: 166)
      Instance.path_mission(zone, guid, {:start_holdout, 662})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      ending = await_packet(:server_path_soldier_holdout_end, 60_000)
      r = PacketReader.new(ending)
      {:ok, _event, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 9, _} = PacketReader.read_bits(r, 32)
    end

    test "leaving the holdout fails it (FailLeaveArea) and the mission stays open" do
      {zone, guid} = start(0, 9_101_003)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      Instance.player_moved(zone, guid, {3900.0, -744.0, -5536.0}, nil)

      ending = await_packet(:server_path_soldier_holdout_end, 60_000)
      r = PacketReader.new(ending)
      {:ok, 2, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 5, _} = PacketReader.read_bits(r, 32)

      refute Map.get(MemoryStore.dump(9_101_003).missions, @holdout_yeti, %{completed: false}).completed

      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
    end

    test "a second start while it runs joins instead" do
      {zone, guid} = start(0, 9_101_004)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      Instance.path_mission(zone, guid, {:start_holdout, @holdout_yeti})
      assert length(Enum.filter(script_list(zone), &(&1.name == "PathHoldout"))) == 1
      Instance.path_mission(zone, guid, {:cancel_holdout, @holdout_yeti})
      ending = await_packet(:server_path_soldier_holdout_end, 60_000)
      r = PacketReader.new(ending)
      {:ok, 2, r} = PacketReader.read_bits(r, 14)
      assert {:ok, 8, _} = PacketReader.read_bits(r, 32)
    end
  end

  # bez-450: Dominion Soldiers of every class found Levian Bay's holdouts 1261,
  # 1356 and 1361 started and ended but never completed. Every such end was a
  # failure (FailDeath 6, FailLeaveArea 5; the runs that won, 9, completed the
  # mission): the attackers took the beacon's level, and a captured beacon has no
  # Level stat, so it had the template's random 1-10 (level 9 and 10 attackers
  # against level 4 Soldiers in a level 5 holdout).
  describe "Levian Bay holdouts: levels, win and loss (bez-450)" do
    test "Fray in the Fog: the attackers fight at their Creature2 level, not the beacon's; the win completes the mission" do
      {zone, guid} = start_fray(9_101_050)
      # A level the random placeholder could give a captured beacon.
      beacon = spawn_beacon(zone, @fray_beacon, @fray_place, 10)
      Instance.activate_unit(zone, guid, beacon, :plain)

      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      _ = await_packet(:server_path_soldier_hold_out_next_wave, 30_000)

      {ending, hit} =
        fight(zone, guid, @fray_place, System.monotonic_time(:millisecond) + 120_000)

      assert ending_reason(ending) == {183, 9}

      plan = BezgelorData.Paths.holdout(@fray_in_the_fog)
      attackers = MapSet.new(for w <- plan.waves, {c, _} <- w.spawns, do: c)
      assert MapSet.subset?(attackers, MapSet.new(hit, &elem(&1, 0)))
      assert Enum.all?(hit, fn {_creature, level} -> level == 3 end), inspect(hit)

      # The standard stays after a victory (the recordings of 156 and 33).
      {update, seen} = until_mission(@fray_in_the_fog)
      assert update.completed
      refute {:server_entity_stand_state, stand_state(beacon, 4)} in seen
      assert MemoryStore.dump(9_101_050).missions[@fray_in_the_fog].completed
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
    end

    test "Fray in the Fog: the only Soldier dying fails it (FailDeath) and the mission stays open" do
      {zone, guid} = start_fray(9_101_051)
      beacon = spawn_beacon(zone, @fray_beacon, @fray_place, 10)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      _ = await_packet(:server_path_soldier_holdout_death, 30_000)
      assert ending_reason(await_packet(:server_path_soldier_holdout_end, 30_000)) == {183, 6}

      refute Map.get(MemoryStore.dump(9_101_051).missions, @fray_in_the_fog, %{completed: false}).completed

      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
    end

    test "a Soldier who leaves the zone mid-holdout (a Holo-Crypt release) is told it ended for them (FailLeaveArea)" do
      # In bot drills a bot released to the Holo-Crypt never got an end packet, so its client kept the holdout open
      {zone, guid} = start_fray(9_101_054)
      beacon = spawn_beacon(zone, @fray_beacon, @fray_place, 10)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      assert {:ok, _} = Instance.leave(zone, guid)
      assert ending_reason(await_packet(:server_path_soldier_holdout_end, 5_000)) == {183, 5}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
    end

    test "one of two Soldiers leaves the zone: they get FailLeaveArea, the holdout goes on for the other" do
      # (the event's 180 s are 3.6 s at this file's scale: a slow machine ran out of them during the wait below)
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
      {zone, guid} = start_fray(9_101_055)
      MemoryStore.reset(9_101_056)
      on_exit(fn -> MemoryStore.reset(9_101_056) end)

      other =
        enter(zone, connection(),
          id: 9_101_056,
          position: @fray_place,
          character: [active_path: 0, world_zone_id: @levian_bay, faction_id: @dominion, level: 4]
        )

      _ = collect_packets(300)
      beacon = spawn_beacon(zone, @fray_beacon, @fray_place, 10)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      assert MapSet.new([guid, other]) == script_state(zone, "PathHoldout").participants

      assert {:ok, _} = Instance.leave(zone, guid)
      assert ending_reason(await_packet(:server_path_soldier_holdout_end, 5_000)) == {183, 5}

      # (both clients are this test process: a second end packet would be the one that stayed)
      Process.sleep(2_000)
      refute Enum.any?(collect_packets(0), &match?({:server_path_soldier_holdout_end, _}, &1)),
             "the holdout ended for the Soldier who stayed"

      assert %{done: false, participants: participants} = script_state(zone, "PathHoldout")
      assert MapSet.to_list(participants) == [other]
    end

    test "a lost Fray in the Fog can be pressed again: the retry runs fresh and its win completes the mission" do
      {zone, guid} = start_fray(9_101_053)
      beacon = spawn_beacon(zone, @fray_beacon, @fray_place, 10)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending_reason(await_packet(:server_path_soldier_holdout_end, 30_000)) == {183, 6}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)
      refute Map.get(MemoryStore.dump(9_101_053).missions, @fray_in_the_fog, %{completed: false}).completed

      # What a person does after a loss: wake, heal, press F on the same beacon.
      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      _ = await_packet(:server_path_soldier_hold_out_next_wave, 30_000)

      {ending, _hit} =
        fight(zone, guid, @fray_place, System.monotonic_time(:millisecond) + 120_000)

      assert ending_reason(ending) == {183, 9}
      assert %{completed: true} = await_mission(@fray_in_the_fog)
    end

    test "a unit spawned without a Level stat takes its Creature2 level" do
      {zone, _guid} = start_fray(9_101_052)
      [%{id: spawner}] = for s <- script_list(zone), s.name == "PathTestSpawner", do: s
      {x, y, z} = @fray_place

      # Several: the template's random 1-10 could give one of them 4 by chance.
      for i <- 1..6,
          do:
            Instance.scripts(
              zone,
              {:trigger, spawner, :on_signal, [{:spawn, @sky_beacon, {x + i, y, z}}, nil]}
            )

      units =
        eventually(
          fn ->
            case creatures_of(zone, @sky_beacon, @fray_place, 10.0) do
              units when length(units) == 6 -> units
              _ -> nil
            end
          end,
          2_000
        )

      assert Enum.map(units, & &1.entity.level) == List.duplicate(4, 6)
    end
  end

  defp start_fray(id),
    do: start(0, id, @levian_bay, position: @fray_place, faction_id: @dominion, level: 4)

  # GitHub #1104 (report 324): "DEFEND: Chua Augmentation Gone Wrong" (mission 1116, PathSoldierEvent 169,
  # type 1 Defend) in Deradune's Carnivore Enclosure, WorldZone 483 (Soldier episode 13). Killing every
  # attacker did not end it. Its defend unit is Tester Koree (Creature2 24527).
  describe "Defend holdouts: killing every attacker wins (#1104)" do
    @chua 1116
    @chua_place {-4618.85, -912.09, -1269.61}
    @koree 24_527
    # Deradune, the world of WorldZone 483: the terrain heights are looked up by world.
    @deradune 22

    test "Chua Augmentation Gone Wrong: the protected unit lives, every attacker dies, the holdout is won" do
      id = 9_101_104

      {zone, guid} =
        start(0, id, 483, position: @chua_place, faction_id: @dominion, level: 13)

      Instance.path_mission(zone, guid, {:start_holdout, @chua})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      {ending, hit} =
        fight(
          zone,
          guid,
          @chua_place,
          System.monotonic_time(:millisecond) + 120_000,
          [],
          MapSet.new(),
          [@koree]
        )

      assert ending_reason(ending) == {169, 9}, inspect(hit)
      assert %{completed: true} = await_mission(@chua)
    end

    @tag :terrain
    test "the attackers of wave one stand on the terrain, none under it" do
      id = 9_101_105

      {zone, guid} =
        start(0, id, 483,
          position: @chua_place,
          faction_id: @dominion,
          level: 13,
          world_id: @deradune
        )

      Instance.path_mission(zone, guid, {:start_holdout, @chua})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      attackers =
        Enum.find_value(1..100, [], fn _ ->
          found =
            for c <- Instance.creatures_in_range(zone, @chua_place, 60.0),
                c.entity.creature_id in [24_795, 25_737, 38_565],
                do: c.entity.position

          if found == [], do: Process.sleep(200) && nil, else: found
        end)

      assert attackers != []

      under =
        for {x, y, z} <- attackers,
            h = BezgelorData.Terrain.height_at(@deradune, x, z),
            is_number(h),
            y < h - 0.5,
            do: {Float.round(y * 1.0, 1), Float.round(h * 1.0, 1)}

      assert under == [], "attackers stand under the ground (y, terrain): #{inspect(under)}"
    end
  end

  # GitHub #3920: every wave of 3177 had the invisible ground the Grimwort comes out of among its attackers, and waited
  # for its death.
  describe "HOLDOUT: Terrible Tremors (3177, and its Dominion twin 3224)" do
    @tremors 3177
    @blighthaven 2227
    @tremors_place {1412.99, -957.36, -4914.43}
    @ground 53_547
    @first_point {1409.37, -953.03, -4886.82}

    # (at the file's 0.02 the whole event lasts 4.8 s, and a zone's first wave can take longer to load)
    setup do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
    end

    defp tremors(id, mission \\ @tremors, place \\ @tremors_place, faction \\ 167) do
      {zone, guid} =
        start(0, id, @blighthaven,
          position: place,
          faction_id: faction,
          level: 50,
          scripts: [{:creature, @ground, BezgelorWorld.Scripts.PathHoldout.LivingGrounds, nil}]
        )

      Instance.path_mission(zone, guid, {:start_holdout, mission})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      {zone, guid}
    end

    defp wave_units(zone, creatures, place \\ @tremors_place) do
      for c <- Instance.creatures_in_range(zone, place, 80.0), c.entity.creature_id in creatures, do: c
    end

    defp first_wave(zone, place \\ @tremors_place) do
      assert eventually(fn -> length(wave_units(zone, [53_382, 53_383, 53_384], place)) == 3 end, 10_000)
      wave_units(zone, [53_382, 53_383, 53_384], place)
    end

    # The first wave is there and one of its attackers is left: three kill the player before the ground opens. Slower than
    # the others, for the 6 s of the spell are not scaled: the next ground must not open before they are over.
    defp ground_under(zone, guid) do
      for c <- first_wave(zone), c.entity.creature_id != 53_384, do: Instance.damage_creature(zone, c.entity.guid, guid, 10_000_000)
      assert eventually(fn -> match?([_], wave_units(zone, [@ground])) end, 20_000)
      hd(wave_units(zone, [@ground]))
    end

    for {mission, place, faction, id} <- [
          {3177, {1412.99, -957.36, -4914.43}, 167, 9_103_177},
          {3224, {1350.75, -965.31, -5176.09}, 166, 9_103_224}
        ] do
      test "#{mission}: every wave dead, the Dracus last, and it is won; the dead stay" do
        place = unquote(Macro.escape(place))
        {zone, guid} = tremors(unquote(id), unquote(mission), place, unquote(faction))

        {ending, hit} =
          fight(zone, guid, place, System.monotonic_time(:millisecond) + 60_000, [], MapSet.new(), [@ground, 52_647])

        assert {_event, 9} = ending_reason(ending)
        assert Enum.sort(for({creature, 50} <- hit, do: creature)) == [53_382, 53_383, 53_384, 53_385, 53_386]
        assert %{completed: true} = await_mission(unquote(mission))
        assert eventually(fn -> script(zone, "PathHoldout") == nil end, 2_000)

        bodies = for c <- Instance.creatures_in_range(zone, place, 80.0, true), c.entity.creature_id == 53_386, do: c
        assert [%{ai: %{state: :dead}}] = bodies
        assert script_errors(zone) == []
      end
    end

    # The client keeps the beacon a box and has no ring of its own: seen in the client (#3920). The recordings have no line
    # of the beacon before the first wave.
    test "used, the beacon unfolds in a ring and says no orders; lost, it is the box that can be used again" do
      {zone, guid} = start(0, 9_103_184, @blighthaven, position: @tremors_place, faction_id: 167, level: 50)
      beacon = spawn_beacon(zone, 53_374, @tremors_place, 50)
      Instance.activate_unit(zone, guid, beacon, :plain)

      assert %{id: @tremors, completed: false, state: state} = await_mission(@tremors)
      assert Bitwise.band(state, 1) == 1
      seen = until_packet(:server_entity_stand_state, stand_state(beacon, 3))
      refute List.keymember?(seen, :server_path_soldier_trigger_orders_text_on_unit, 0)
      assert eventually(fn -> match?([_], wave_units(zone, [16_585])) end, 5_000)

      Instance.path_mission(zone, guid, {:cancel_holdout, @tremors})
      # (the attackers' own stand states come between)
      seen = until_packet(:server_entity_stand_state, stand_state(beacon, 4))
      refute List.keymember?(seen, :server_path_soldier_trigger_orders_text_on_unit, 0)
      assert wave_units(zone, [16_585]) == []
    end

    test "the first wave comes in together at the first of the client's four points" do
      {zone, _guid} = tremors(9_103_178)
      {px, _, pz} = @first_point

      for %{spawn_position: {x, _, z}} <- first_wave(zone), do: assert(:math.sqrt((x - px) ** 2 + (z - pz) ** 2) <= 3.1)
    end

    test "3224: its attackers follow as far as a player on the far side of the holdout may stand" do
      place = {1350.75, -965.31, -5176.09}
      {zone, _guid} = tremors(9_103_225, 3224, place, 166)
      # 43021: 59.5 m from the beacon; the players' 80 m on the other side of it.
      for c <- first_wave(zone, place), do: assert(c.leash_range >= 80.0 + 59.5 + 3.0)
    end

    test "the ground opens where the player stands: their spell's 6 s, the circle, and a Grimwort under who is caught" do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.5)
      stand = {1421.0, -957.36, -4909.0}
      {zone, guid} = tremors(9_103_179, @tremors, stand)
      ground = ground_under(zone, guid)
      {x, _, z} = ground.entity.position
      {:ok, %{position: {px, _, pz}}} = Instance.get_entity(zone, guid)
      assert_in_delta x, px, 0.5
      assert_in_delta z, pz, 0.5

      assert eventually(fn -> match?([_], wave_units(zone, [52_647])) end, 5_000)
      [grimwort] = wave_units(zone, [52_647])
      assert %{passive: true, invulnerable: true, no_loot: true, no_experience: true} = grimwort.script_flags
      # Its kill would give the samples of "Components for Life" (8994): nobody can hurt it.
      Instance.damage_creature(zone, grimwort.entity.guid, guid, 10_000_000)
      assert [%{entity: %{health: health}}] = wave_units(zone, [52_647])
      assert health > 0

      assert eventually(fn -> wave_units(zone, [52_647]) == [] end, 5_000)
      assert script(zone, "PathHoldout")
      assert script_errors(zone) == []
    end

    test "a holdout that ends while the ground is open takes it away" do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.5)
      {zone, guid} = tremors(9_103_181)
      ground_under(zone, guid)
      Instance.path_mission(zone, guid, {:cancel_holdout, @tremors})
      assert wave_units(zone, [@ground, 52_647, 53_382, 53_383, 53_384]) == []
    end

    test "the Base casts by a script of its own" do
      assert [{BezgelorWorld.Scripts.PathHoldout.LivingGrounds, _}] = BezgelorWorld.Script.Registry.lookup(:creature, @ground)
    end

    test "a wave goes for the Soldier, not for a player who takes no part and stands nearer" do
      {zone, guid} = start(0, 9_103_182, @blighthaven, position: @tremors_place, faction_id: 167, level: 50)
      # A Settler, who has no such mission, beside the first wave's point.
      settler =
        enter(zone, connection(), id: 9_103_183, position: @first_point, character: [active_path: 1, world_zone_id: @blighthaven, faction_id: 167, level: 50])

      Instance.path_mission(zone, guid, {:start_holdout, @tremors})
      attackers = first_wave(zone)
      assert settler != guid
      assert Enum.map(attackers, & &1.ai.target_guid) |> Enum.uniq() == [guid]
    end

    test "lost by leaving, it can be begun again and won" do
      {zone, guid} = tremors(9_103_180)
      Instance.player_moved(zone, guid, {1700.0, -957.0, -4914.0}, nil)
      assert {_event, 5} = ending_reason(await_packet(:server_path_soldier_holdout_end, 30_000))
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, 3_000)
      assert eventually(fn -> wave_units(zone, [53_382, 53_383, 53_384, @ground]) == [] end, 3_000)

      Instance.player_moved(zone, guid, @tremors_place, nil)
      Instance.path_mission(zone, guid, {:start_holdout, @tremors})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      {ending, _hit} =
        fight(zone, guid, @tremors_place, System.monotonic_time(:millisecond) + 60_000, [], MapSet.new(), [@ground, 52_647])

      assert {_event, 9} = ending_reason(ending)
    end
  end

  describe "holdouts with thieves and with burrows (#3920)" do
    @scheme_place {-2159.53, -916.22, -556.95}
    @honey_place {2856.77, -849.38, 3571.02}
    @silo_place {5512.66, -459.2, -11971.79}
    @burrow 30_053

    # (0.2: at the file's 0.02 a wave would be over before the test has looked)
    setup do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
    end

    defp begin_holdout(mission, id, place, zone_id, faction \\ 166) do
      {zone, guid} = start(0, id, zone_id, position: place, faction_id: faction, level: 50)
      Instance.path_mission(zone, guid, {:start_holdout, mission})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      {zone, guid}
    end

    defp there(zone, place, creatures),
      do: for(c <- Instance.creatures_in_range(zone, place, 120.0), c.entity.creature_id in List.wrap(creatures), do: c)

    defp zone_state({world_id, instance_id}), do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))

    defp slay(zone, guid, units), do: for(c <- units, do: Instance.damage_creature(zone, c.entity.guid, guid, 10_000_000))

    defp at?({x, _, z}, {a, _, b}, reach), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2) <= reach

    test "Suspect Security Scheme (1743): crates, bots and a text from the start, gone when it is won" do
      {zone, guid} = start(0, 9_101_743, 36, position: @scheme_place, faction_id: 166, level: 50)
      beacon = spawn_beacon(zone, 31_459, @scheme_place, 21)
      Instance.activate_unit(zone, guid, beacon, :plain)
      _ = await_packet(:server_story_panel_custom_show, 30_000)
      refute beacon in Instance.hidden_units(zone, guid)

      assert eventually(fn -> length(there(zone, @scheme_place, 31_462)) == 3 end, 5_000)
      assert length(there(zone, @scheme_place, 31_460)) == 3
      assert eventually(fn -> length(there(zone, @scheme_place, [31_473, 31_475])) == 3 end, 10_000)
      # (each from a point of its own, on the far side from the crates)
      starts = for c <- there(zone, @scheme_place, [31_473, 31_475]), do: c.spawn_position
      assert length(Enum.uniq(starts)) == 3
      for start <- starts, do: refute(at?(start, @scheme_place, 35.0))

      # The dead are gone after 6.4 s, not after the usual 30.
      [attacker | _] = there(zone, @scheme_place, 31_475)
      slay(zone, guid, [attacker])
      body = fn -> Enum.any?(creatures_of(zone, 31_475, @scheme_place), &(&1.entity.guid == attacker.entity.guid)) end
      assert body.()
      assert eventually(fn -> not body.() end, 15_000)

      {ending, _hit} =
        fight(zone, guid, @scheme_place, System.monotonic_time(:millisecond) + 60_000, [], MapSet.new(), [31_460, 31_462])

      assert {_event, 9} = ending_reason(ending)
      assert %{completed: true} = await_mission(1743)
      assert eventually(fn -> there(zone, @scheme_place, [31_460, 31_462]) == [] end, 2_000)
      assert beacon in Instance.hidden_units(zone, guid)
      assert script_errors(zone) == []
    end

    test "1743: a dead Raider leaves the crate where he fell; all three carried off, it is lost and can be begun again" do
      {zone, guid} = begin_holdout(1743, 9_101_744, @scheme_place, 36)
      carrier = fn -> Enum.find_value(script_state(zone, "PathHoldout").thefts, fn {thief, theft} -> match?(%{item: nil}, theft) && thief end) end

      assert eventually(
               fn ->
                 slay(zone, guid, there(zone, @scheme_place, 31_475))
                 carrier.() != nil
               end,
               25_000
             )

      Instance.damage_creature(zone, carrier.(), guid, 10_000_000)
      assert_action(zone, {:spawn, 31_462, _, %{tag: :dropped}})

      # Nobody stops the others (the player only defends himself against the Attackers): they are away with what they carry.
      assert eventually(
               fn ->
                 slay(zone, guid, there(zone, @scheme_place, 31_475))
                 there(zone, @scheme_place, 31_460) == []
               end,
               58_000
             )

      assert {_event, 2} = ending_reason(await_packet(:server_path_soldier_holdout_end, 5_000))
      assert eventually(fn -> there(zone, @scheme_place, [31_460, 31_462, 31_473, 31_475]) == [] end, 3_000)

      Instance.path_mission(zone, guid, {:start_holdout, 1743})
      assert eventually(fn -> length(there(zone, @scheme_place, 31_462)) == 3 end, 5_000)
      assert script_errors(zone) == []
    end

    test "Honey Hunters (2079): a Collector takes a barrel past the beacon to the far side and is gone with it" do
      {zone, guid} = begin_holdout(2079, 9_102_079, @honey_place, 377, 167)
      assert eventually(fn -> length(there(zone, @honey_place, 36_926)) == 3 end, 5_000)
      assert eventually(fn -> length(there(zone, @honey_place, [36_937, 42_703])) >= 2 end, 10_000)
      for c <- there(zone, @honey_place, [36_937, 42_703]), {_, _, z} = c.spawn_position, do: assert(z < 3550.0)

      # Half his model's pace, as his row has it.
      thieves = for c <- there(zone, @honey_place, [36_937, 42_703]), do: c.entity.guid
      assert eventually(fn -> Enum.any?(actions(zone), &(match?({_, {:move_to, _, _, 5.0}}, &1) and elem(elem(&1, 1), 1) in thieves)) end, 5_000)

      # (the player only defends himself, against those who are no thieves)
      others = [36_927, 36_929, 42_689]
      seen = fn there? -> eventually(fn -> slay(zone, guid, there(zone, @honey_place, others)); there?.() end, 58_000) end
      assert seen.(fn -> Enum.any?(there(zone, @honey_place, [36_937, 42_703]), fn c -> elem(c.entity.position, 2) > 3595.0 end) end)
      assert length(there(zone, @honey_place, 36_926)) < 3
      assert there(zone, @honey_place, 42_729) == []

      # Nobody stops them: the last barrel gone loses it.
      assert seen.(fn -> script(zone, "PathHoldout") == nil end)
      assert {_event, 2} = ending_reason(await_packet(:server_path_soldier_holdout_end, 5_000))
      assert script_errors(zone) == []
    end

    for {mission, place, faction, id} <- [
          {1572, {5512.66, -459.2, -11971.79}, 166, 9_101_572},
          {1570, {5642.87, -459.2, -11970.85}, 167, 9_101_570}
        ] do
      test "Burrowed Menace (#{mission}): with every burrow killed in time nobody comes out, and it is won without the boss" do
        place = unquote(Macro.escape(place))
        {zone, guid} = begin_burrows(unquote(mission), unquote(id), place, unquote(faction))
        flares = [44_541, 44_534]
        {ending, hit} = fight(zone, guid, place, System.monotonic_time(:millisecond) + 60_000, [], MapSet.new(), flares)
        assert {_event, 9} = ending_reason(ending)
        assert MapSet.to_list(hit) == [{@burrow, 32}]
        assert %{completed: true} = await_mission(unquote(mission))
        # (twelve burrows, each with more than half a chance of a Settler's resource; no gear, no credits)
        loot = for {_, %{creature_id: @burrow, drop: drop}} <- zone_state(zone).loot.drops, do: drop.source
        assert Enum.uniq(loot) == [:path_resource]
        # (their mounds too)
        assert eventually(fn -> Enum.all?([@burrow | flares], &(creatures_of(zone, &1, place) == [])) end, 2_000)
        assert script_errors(zone) == []
      end
    end

    @squirgs [44_488, 44_489, 44_490, 44_491, 44_493, 44_508, 44_509]

    # The run's long timers are held (a burrow opens when the test says so, on a machine of any speed): the first wave, the pause
    # after a wave and the flare still run.
    defp begin_burrows(mission, id, place, faction) do
      {zone, guid} = start(0, id, 936, position: place, faction_id: faction, level: 50)
      Instance.path_mission(zone, guid, {:start_holdout, mission})
      assert eventually(fn -> script(zone, "PathHoldout") != nil end, 10_000)
      hold_timers(zone, script(zone, "PathHoldout").id, 1_000)
      {zone, guid}
    end

    defp burrows(zone, count) do
      assert eventually(fn -> length(there(zone, @silo_place, @burrow)) == count end, 10_000)
      there(zone, @silo_place, @burrow)
    end

    test "1572: a flare goes up, two burrows stand at points of the client's, and a Squirg comes out of the one that is left" do
      {zone, guid} = begin_burrows(1572, 9_101_573, @silo_place, 166)
      places = BezgelorData.Paths.holdout(1572).burrows.places
      [killed, left] = burrows(zone, 2)
      assert_action(zone, {:spawn, 44_541, _, _})
      # (held, but logged as it is started: the burrows open after 10 s, 2 at this scale)
      assert_action(zone, {:timer, {:hatch, 0}, 2_000})
      assert_action(zone, {:set_flags, {:spawned, {:burrow, 0, _}}, %{no_experience: true}})
      for c <- [killed, left], do: assert(Enum.any?(places, &at?(&1, c.entity.position, 0.1)))
      slay(zone, guid, [killed])
      trigger(zone, "PathHoldout", :on_timer, [{:hatch, 0}, nil])

      assert eventually(fn -> there(zone, @silo_place, @squirgs) != [] end, 5_000)
      assert [%{spawn_position: out} = squirg] = there(zone, @silo_place, @squirgs)
      assert at?(out, left.entity.position, 0.1)
      assert creatures_of(zone, @burrow, @silo_place) == []

      # (the wave is over with him: three burrows of the next one)
      slay(zone, guid, [squirg])
      _ = burrows(zone, 3)
      Instance.path_mission(zone, guid, {:cancel_holdout, 1572})
      assert eventually(fn -> there(zone, @silo_place, [@burrow, 44_541 | @squirgs]) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    test "1572: the next wave's burrows stand clear of the mounds, and only those of their own wave open" do
      {zone, guid} = begin_burrows(1572, 9_101_574, @silo_place, 166)
      clear = fn count, mounds ->
        new = burrows(zone, count)
        for b <- new, old <- mounds, do: refute(at?(b.entity.position, old.entity.position, 1.0))
        new
      end

      # (three waves destroyed at once: without the rule a new burrow hits a mound in 98 of 100 runs)
      mounds =
        Enum.reduce([2, 3, 3], [], fn count, mounds ->
          new = clear.(count, mounds)
          slay(zone, guid, new)
          new ++ mounds
        end)

      _ = clear.(3, mounds)
      assert_action(zone, {:timer, {:hatch, 3}, 2_000})
      assert length(creatures_of(zone, @burrow, @silo_place)) == 11

      trigger(zone, "PathHoldout", :on_timer, [{:hatch, 2}, nil])
      assert eventually(fn -> length(creatures_of(zone, @burrow, @silo_place)) == 8 end, 3_000)
      assert length(there(zone, @silo_place, @burrow)) == 3 and there(zone, @silo_place, @squirgs) == []

      trigger(zone, "PathHoldout", :on_timer, [{:hatch, 3}, nil])
      assert eventually(fn -> length(there(zone, @silo_place, @squirgs)) == 3 end, 3_000)
      assert script_errors(zone) == []
    end

    test "1572: two Soldiers have twice the burrows, and a third who joins his own from the next wave on" do
      {zone, guid} = start(0, 9_101_575, 936, position: @silo_place, faction_id: 166, level: 50)

      [_second, third] =
        for id <- [9_101_576, 9_101_577] do
          MemoryStore.reset(id)
          on_exit(fn -> MemoryStore.reset(id) end)
          far? = id == 9_101_577
          at = if far?, do: {5512.66, -459.2, -11901.0}, else: @silo_place
          enter(zone, connection(), id: id, position: at, character: [active_path: 0, world_zone_id: 936, faction_id: 166, level: 50])
        end

      _ = collect_packets(300)
      Instance.path_mission(zone, guid, {:start_holdout, 1572})
      assert eventually(fn -> script(zone, "PathHoldout") != nil end, 10_000)
      hold_timers(zone, script(zone, "PathHoldout").id, 1_000)
      four = burrows(zone, 4)

      Instance.path_mission(zone, third, {:start_holdout, 1572})
      assert eventually(fn -> MapSet.size(script_state(zone, "PathHoldout").participants) == 3 end, 5_000)
      slay(zone, guid, four)
      _ = burrows(zone, 9)
      assert script_errors(zone) == []
    end
  end

  test "Mercenary Madness (1009): the Exile Warbot comes as an Exile, not as the friend its row makes it (#3920)" do
    place = {-5798.3, -998.95, -68.98}
    {zone, guid} = start(0, 9_101_009, 11, position: place, faction_id: 166, level: 50)
    Instance.path_mission(zone, guid, {:start_holdout, 1009})
    {ending, hit} = fight(zone, guid, place, System.monotonic_time(:millisecond) + 60_000)
    assert {_event, 9} = ending_reason(ending)
    assert List.keymember?(MapSet.to_list(hit), 23_638, 0)
    bodies = for c <- Instance.creatures_in_range(zone, place, 60.0, true), c.entity.creature_id == 23_638, do: c.entity.faction
    assert bodies == [171]
  end

  describe "who a Soldier's holdout defends stands at the client's places (#3920)" do
    setup do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
    end

    test "Insect Repellent (683): three wounded researchers in their places, a swarm that attacks, and it is won" do
      place = {6289.03, -900.28, -2210.09}
      {zone, guid} = start(0, 9_100_683, @galeras, position: place, faction_id: 167, level: 20)
      Instance.path_mission(zone, guid, {:start_holdout, 683})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)
      wounded = [22_321, 22_322, 22_323]

      stand = fn ->
        for c <- Instance.creatures_in_range(zone, place, 40.0), c.entity.creature_id in wounded, {x, _, z} = c.entity.position, do: {c.entity.creature_id, round(x), round(z)}
      end

      assert eventually(fn -> length(stand.()) == 3 end, 10_000)
      assert Enum.sort(stand.()) == [{22_321, 6287, -2217}, {22_322, 6281, -2210}, {22_323, 6295, -2215}]

      {ending, hit} = fight(zone, guid, place, System.monotonic_time(:millisecond) + 60_000, [], MapSet.new(), wounded)
      assert {_event, 9} = ending_reason(ending)
      assert {37_585, 20} in hit
    end

    test "Mine, Freebot, Mine! (1286): three miners" do
      place = {-1879.58, -901.94, -1782.84}
      {zone, guid} = start(0, 9_101_286, 36, position: place, faction_id: 166, level: 16)
      Instance.path_mission(zone, guid, {:start_holdout, 1286})
      _ = await_packet(:server_path_soldier_holdout_status, 30_000)

      miners = fn -> for c <- Instance.creatures_in_range(zone, place, 40.0), c.entity.creature_id == 26_414, do: c.entity.position end
      assert eventually(fn -> length(Enum.uniq(miners.())) == 3 end, 10_000)
    end
  end

  describe "Soldier beacons: Assassinate, Demolition, Rescue, SWAT (PathHooks)" do
    # Galeras (WorldZone 29): Soldier episode 51. "SWAT: EMP-athizing with
    # Spiderbots" (3181): beacon Creature2 53559, tool Spell4 58012 "EMP-athizer"
    # (derived), 9 Crimson Spiderbots (TargetGroup 8175).
    @galeras 29
    @swat 3181
    @swat_beacon 53_559
    @emp_athizer 58_012
    @crimson_spiderbot 18_901

    # The packets before the update that completes `mission`, and that update.
    defp completion_sequence(mission, seen \\ []) do
      receive do
        {:sent, :server_path_mission_update, data, verdict} ->
          assert verdict == :ok

          case mission_update(data) do
            %{id: ^mission, completed: true} = update -> {Enum.reverse(seen), update}
            _ -> completion_sequence(mission, seen)
          end

        {:sent, op, data, verdict} ->
          assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
          completion_sequence(mission, [{op, data} | seen])
      after
        60_000 -> flunk("#{mission} never completed")
      end
    end

    test "F on a SWAT beacon starts the mission and puts its gun on the tracker; finishing takes it away" do
      id = 9_101_011
      {zone, guid} = start(0, id, @galeras)
      beacon = spawn_beacon(zone, @swat_beacon)

      # The tester's case (2026-10-14): ClientActivateUnit on the beacon did nothing.
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(@swat)

      assert %{spell: @emp_athizer, reason: 0, source: @swat, add: true} =
               shortcut(await_packet(:server_quest_spell_shortcut, 30_000))

      # The beacon speaks the mission's orders (what the client shows at the start).
      orders = PacketReader.new(await_packet(:server_path_soldier_trigger_orders_text_on_unit, 30_000))
      {:ok, @swat, orders} = PacketReader.read_bits(orders, 15)
      assert {:ok, ^beacon, _} = PacketReader.read_bits(orders, 32)

      assert MemoryStore.dump(id).missions[@swat].state_flags == 1

      # The tracker button (ClientCastObjectiveAbility) casts the gun now that it is on the tracker.
      bot = spawn_beacon(zone, @crimson_spiderbot)
      Instance.cast_objective_ability(zone, guid, %{spell4_id: @emp_athizer, target_id: bot, client_cast_id: 7})
      assert is_binary(await_packet(:server_spell_start, 30_000))

      # Using the beacon again only repeats the state (no second gun, no progress).
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(@swat)

      for _ <- 1..9 do
        unit = spawn_beacon(zone, @crimson_spiderbot)
        Instance.damage_creature(zone, unit, guid, 1_000_000)
      end

      # The gun leaves the tracker before the completing update (the client still knows the mission).
      {before, %{flags: 9}} = completion_sequence(@swat)

      assert [%{spell: @emp_athizer, source: @swat, add: false}] =
               for({:server_quest_spell_shortcut, data} <- before, do: shortcut(data))

      # A completed mission's beacon does nothing.
      Instance.activate_unit(zone, guid, beacon, :plain)
      refute_receive {:sent, :server_path_mission_update, _, _}, 1_000
    end

    test "ClientActivateUnitCast on a checklist unit counts it once (Demolition 3172, Algoroc)" do
      # Units with an activate spell reach the zone as :cast (unit_activated), not :plain:
      # their path credit must still flow, and a unit counts once for a checklist.
      id = 9_101_015
      {zone, guid} = start(0, id, 13)
      beacon = spawn_beacon(zone, 53_241)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(3172)

      first = spawn_beacon(zone, 53_242)
      second = spawn_beacon(zone, 53_242)

      Instance.activate_unit(zone, guid, first, :cast)
      assert %{id: 3172, completed: false, flags: 0b1} = await_mission(3172)

      # The same unit again: no progress, no update.
      Instance.activate_unit(zone, guid, first, :cast)
      refute_receive {:sent, :server_path_mission_update, _, _}, 1_000

      Instance.activate_unit(zone, guid, second, :cast)
      assert %{id: 3172, completed: false, flags: 0b11} = await_mission(3172)
      assert MemoryStore.dump(id).missions[3172].objective_flags == 0b11
    end

    test "SWAT: Fire in the Hole (1028, Algoroc): a Burrow Buster Grenade closes a Canimid Burrow and counts it" do
      # Reports 270, 1381, 1884, 1907, 1960: the grenade played its animation, the burrow stayed and
      # the counter did not move. Beacon Creature2 23911, tool Spell4 28564, PathSoldierSWAT 27:
      # 8 of TargetGroup 2103 (Creature2 20627). The burrow as the world spawns it: faction 219,
      # level 12, 4953 health (creature_spawns.json, spawn 1656).
      id = 9_101_016
      {zone, guid} = start(0, id, 13)
      beacon = spawn_beacon(zone, 23_911)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(1028)

      assert %{spell: 28_564, reason: 0, source: 1028, add: true} =
               shortcut(await_packet(:server_quest_spell_shortcut, 30_000))

      {:ok, burrow} = Instance.spawn_creature(zone, 1, {4162.0, -744.0, -5536.0})

      :ok =
        Instance.update_creature(zone, burrow, fn c ->
          entity = %{
            c.entity
            | creature_id: 20_627,
              health: 4_953,
              max_health: 4_953,
              position: {4162.0, -744.0, -5536.0},
              level: 12
          }

          c
          |> Map.put(:entity, entity)
          |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 0})
        end)

      assert %{id: 1028, completed: false, flags: 1} =
               throw_until_counted(zone, guid, burrow, 1028, 28_564)

      assert MemoryStore.dump(id).missions[1028].objective_flags == 1
      assert (Instance.get_creature(zone, burrow) || %{entity: %{health: 0}}).entity.health == 0
    end

    test "a spiderbot killed before the beacon counts nothing and leaves the beacon usable" do
      # The tester's second case (2026-10-14): a kill first started the mission silently,
      # and the client took the beacon's activation away.
      id = 9_101_014
      {zone, guid} = start(0, id, @galeras)
      bot = spawn_beacon(zone, @crimson_spiderbot)
      Instance.damage_creature(zone, bot, guid, 1_000_000)
      refute_receive {:sent, :server_path_mission_update, _, _}, 1_000
      refute Map.has_key?(MemoryStore.dump(id).missions, @swat)

      beacon = spawn_beacon(zone, @swat_beacon)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(@swat)
    end

    test "the gun can't be cast before the mission is started" do
      {zone, guid} = start(0, 9_101_012, @galeras)
      bot = spawn_beacon(zone, @crimson_spiderbot)
      Instance.cast_objective_ability(zone, guid, %{spell4_id: @emp_athizer, target_id: bot, client_cast_id: 7})
      refute_receive {:sent, :server_spell_start, _, _}, 1_000
    end

    test "Assassinate 3249 (The Defile): the Dreadwatcher counts for the Soldier when a member of their group kills him" do
      id = 9_101_017
      friend_id = 9_101_018
      {zone, guid} = start(0, id, 2228, faction_id: @dominion, level: 50)
      friend = beside_the_soldier(zone, friend_id)
      group(id, friend_id)

      beacon = spawn_beacon(zone, 56_662)
      Instance.activate_unit(zone, guid, beacon, :plain)
      assert %{completed: false, flags: 0, state: 1} = await_mission(3249)

      dreadwatcher = spawn_beacon(zone, 55_019)
      Instance.damage_creature(zone, dreadwatcher, friend, 1_000_000)
      assert %{completed: true} = await_mission(3249)
    end

    # Another player at the same spot, an Explorer; nobody reads what they are sent.
    defp beside_the_soldier(zone, id) do
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      nobody = spawn_link(fn -> Process.sleep(:infinity) end)

      enter(zone, connection(nobody),
        id: id,
        position: {4157.0, -744.0, -5536.0},
        character: [active_path: 3, world_zone_id: 2228, faction_id: @dominion, level: 50]
      )
    end

    defp group(leader, member) do
      for {id, name} <- [{leader, "SoldierA"}, {member, "SoldierB"}] do
        Manager.player_online(id, %{
          name: name,
          faction: @dominion,
          race: 1,
          class: 1,
          sex: 0,
          level: 50,
          path: 0,
          guid: BezgelorCore.EntityId.player(id),
          connection: self(),
          world_id: 1061,
          world_zone_id: 2228,
          instance_id: 1,
          position: {4157.0, -744.0, -5536.0},
          health: 600,
          health_max: 600
        })
      end

      Manager.request(:invite, [leader, "SoldierB", System.monotonic_time(:millisecond)])
      Manager.sync()
      Manager.request(:invite_response, [member, Manager.group_id(leader), true])
      Manager.sync()
      assert Manager.members(leader) |> Enum.sort() == [leader, member]

      on_exit(fn ->
        for id <- [leader, member], do: Manager.player_offline(id)
        Manager.request(:leave, [leader, Manager.group_id(leader) || 0, true])
        Manager.sync()
      end)
    end

    test "a non-Soldier using the beacon starts nothing" do
      {zone, guid} = start(3, 9_101_013, @galeras)
      beacon = spawn_beacon(zone, @swat_beacon)
      Instance.activate_unit(zone, guid, beacon, :plain)
      refute_receive {:sent, :server_quest_spell_shortcut, _, _}, 1_000
    end
  end

  describe "admin (online character)" do
    test "state, complete and reset through the zone; reset sends no path log mid-session" do
      {zone, _guid} = start(0, 9_101_030)
      assert {:ok, %{active: 0, episode: 8}} = Instance.path_admin(zone, 9_101_030, :state)

      assert {:ok, %{missions: %{33 => %{completed: true}}}} =
               Instance.path_admin(zone, 9_101_030, {:complete_mission, 33})

      assert %{completed: true} = await_mission(33)

      assert {:ok, %{missions: %{33 => %{completed: false}}}} =
               Instance.path_admin(zone, 9_101_030, {:reset_mission, 33})

      # A fresh path log mid-session deletes the client's missions under the tracker
      # (client crash 2026-10-14): the reset shows at the next map entry instead.
      refute_receive {:sent, :server_path_initialise, _, _}, 500
      refute MemoryStore.dump(9_101_030).missions[33].completed
      assert {:error, :not_here} = Instance.path_admin(zone, 1, :state)
    end
  end

  describe "Explorer" do
    test "walking onto a vista's node completes it" do
      {zone, guid} = start(3, 9_101_010)
      Instance.player_moved(zone, guid, @vista_node, nil)
      assert %{completed: true, flags: 1} = await_mission(@vista)
    end

    test "the client's report is checked against where the player is" do
      {zone, guid} = start(3, 9_101_011)
      Instance.path_mission(zone, guid, {:progress_report, @vista, 0})
      refute Enum.any?(collect_packets_for(3_000), &match?({:server_path_mission_update, _}, &1))

      # Teleported next to it (no movement message), then reported.
      {world, instance} = zone

      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
        put_in(state.entities[guid].position, @vista_node)
      end)

      Instance.path_mission(zone, guid, {:progress_report, @vista, 0})
      assert %{completed: true} = await_mission(@vista)
    end

    # The client reports nodes of areas, vistas and scout caches only (0x56fc9c, 0x57017e).
    test "cartography takes no progress report; the revealed map finishes it" do
      {zone, guid} = start(3, 9_101_019)
      Instance.path_mission(zone, guid, {:progress_report, @survey, 0})
      refute_packet(:server_path_mission_update, 3_000)

      Instance.map_completed(zone, guid, @survey_map)
      assert %{completed: true} = await_mission(@survey)
    end
  end

  describe "Scientist" do
    test "the Scan key scans the player's target: percent, then the next scan" do
      {zone, guid} = start(2, 9_101_020)
      [%{id: spawner}] = for s <- script_list(zone), s.name == "PathTestSpawner", do: s

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

      Instance.scripts(
        zone,
        {:trigger, spawner, :on_signal,
         [{:spawn, @vitalium_crystal, {4160.0, -744.0, -5536.0}}, nil]}
      )

      [crystal | _] =
        eventually(
          fn -> creatures_of(zone, @vitalium_crystal, {4160.0, -744.0, -5536.0}, 10.0) end,
          2_000
        )

      Instance.set_target(zone, guid, crystal.entity.guid)
      press_scan(zone, guid)

      assert %{completed: false, flags: 20} = await_mission(@scan_vitalium, 60_000)
      assert MemoryStore.dump(9_101_020).missions[@scan_vitalium].objective_flags == 20
    end

    # Live scanned on the Scan key only ("Scientist Scan" is a non-combat ability of its own, the
    # client sends 0x015F for it). The scanbot used to scan the player's target by itself at its
    # next tick, so the key did nothing.
    test "targeting a scan target with the scanbot out does not scan it" do
      {zone, guid} = start(2, 9_101_024)
      [%{id: spawner}] = for s <- script_list(zone), s.name == "PathTestSpawner", do: s

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

      Instance.scripts(
        zone,
        {:trigger, spawner, :on_signal,
         [{:spawn, @vitalium_crystal, {4160.0, -744.0, -5536.0}}, nil]}
      )

      [crystal | _] =
        eventually(
          fn -> creatures_of(zone, @vitalium_crystal, {4160.0, -744.0, -5536.0}, 10.0) end,
          2_000
        )

      Instance.set_target(zone, guid, crystal.entity.guid)

      # Longer than a scan (3.2 s) and two scanbot ticks.
      packets = collect_packets_for(6_000)

      refute Enum.any?(packets, fn {op, _} -> op == :server_path_mission_update end),
             "the target was scanned without the Scan key"

      missions = MemoryStore.dump(9_101_024).missions
      refute get_in(missions, [@scan_vitalium, :objective_flags]) == 20
    end

    # Death dismisses the player's pets (Pets.dismiss_all) and with them the scanbot's unit. The
    # path hooks kept the bot and told the client nothing, so the client went on showing a bot
    # that was gone, and the next press of the path action dismissed the ghost instead of
    # summoning a bot.
    test "dying takes the scanbot: the client is told it has none, and the key summons a new one" do
      {zone, guid} = start(2, 9_101_023)
      {world_id, instance_id} = zone
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      assert scanbot_unit(await_packet(:server_path_scientist_scanbot_state, 30_000)) > 0

      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert scanbot_unit(await_packet(:server_path_scientist_scanbot_state, 30_000)) == 0
      refute Map.has_key?(:sys.get_state(pid).path_hooks.scanbots, guid)

      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      bot = scanbot_unit(await_packet(:server_path_scientist_scanbot_state, 30_000))
      assert bot > 0
      assert %{unit: ^bot} = :sys.get_state(pid).path_hooks.scanbots[guid]
    end

    # Production reports 285 and 348: the Scan button dismissed the bot. The client's path action
    # sends 0x015F while the bot is out (client function 0x140571200), and that is a scan request.
    test "the Scan button's message (0x015F) scans and keeps the scanbot" do
      {zone, guid} = start(2, 9_101_021)
      {world_id, instance_id} = zone
      [%{id: spawner}] = for s <- script_list(zone), s.name == "PathTestSpawner", do: s

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

      Instance.scripts(
        zone,
        {:trigger, spawner, :on_signal,
         [{:spawn, @vitalium_crystal, {4160.0, -744.0, -5536.0}}, nil]}
      )

      [crystal | _] =
        eventually(
          fn -> creatures_of(zone, @vitalium_crystal, {4160.0, -744.0, -5536.0}, 10.0) end,
          2_000
        )

      Instance.set_target(zone, guid, crystal.entity.guid)

      session = %{session_data: %{entity_guid: guid, world_id: world_id, instance_id: instance_id}}
      handler = BezgelorWorld.Handler.PathMissionHandler.DismissScanbotPathAction
      assert {:ok, _} = handler.handle(<<0>>, session)

      assert %{completed: false, flags: 20} = await_mission(@scan_vitalium, 60_000)

      # The bot is still out.
      state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
      assert Map.has_key?(state.path_hooks.scanbots, guid)
    end

    # #1611: the client keeps a unit's scan info (ServerPathScientistAddCreatureInfoToCreature) only
    # for a unit it already has (handler case 0x1403edbae returns when the unit lookup 0x3d90d0
    # fails), and loses it with the unit. The server marked only the units in range at the summon,
    # so a scan target that came into view later (walking to it with the bot out) was never shown as
    # one. A target the player's client gets while the bot is out is marked, and marked again each
    # time the client gets it back.
    test "a scan target that comes into view after the summon is marked scannable, again after it left view" do
      {zone, guid} = start(2, 9_101_022)
      {world_id, instance_id} = zone
      state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
      conn = state.player_info[guid].connection
      [%{id: spawner}] = for s <- script_list(zone), s.name == "PathTestSpawner", do: s

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

      Instance.scripts(
        zone,
        {:trigger, spawner, :on_signal,
         [{:spawn, @vitalium_crystal, {4160.0, -744.0, -5536.0}}, nil]}
      )

      [crystal | _] =
        eventually(
          fn -> creatures_of(zone, @vitalium_crystal, {4160.0, -744.0, -5536.0}, 10.0) end,
          2_000
        )

      unit = crystal.entity.guid
      assert conn in BezgelorWorld.CreatureViewers.viewers(unit)
      assert await_marker(unit, 10_000), "the crystal that came into view was never marked"

      # The client forgets it (out of view) and gets it back: marked again.
      BezgelorWorld.CreatureViewers.remove(unit, conn)
      _ = collect_packets_for(2_500)
      BezgelorWorld.CreatureViewers.add(unit, conn)
      assert await_marker(unit, 10_000), "the crystal was not marked again on its return"
    end

    # #1013: ServerPathScientistExperimentationInvoke's 16 bytes are the code, four
    # PathScientistExperimentationPattern ids (handler 0x140618ed0 keeps them, then fills the choices
    # up to four with the experiment's other patterns). The server sent zeros: id 0 is no pattern, so
    # one of the four choices had no data (the Lua error at PathScientistExperimentation.lua:182) and
    # the code could never be matched. The client scores attempts itself and sends
    # ClientPathMissionAttemptScientistExperimentation only when all four match (0x140619220).
    test "the experiment window gets a code of the experiment's patterns, and that code completes it" do
      # Mission 1808 (Ellevar, Dominion episode 251), experiment 8 at the Collegium Microscope.
      {zone, guid} = start(2, 9_101_024, @ellevar, faction_id: @dominion)
      microscope = spawn_beacon(zone, @collegium_microscope, {4158.0, -744.0, -5536.0})
      Instance.activate_unit(zone, guid, microscope, :plain)

      invoke = await_packet(:server_path_scientist_experimentation_invoke, 30_000)
      {:ok, ^microscope, r} = PacketReader.read_bits(PacketReader.new(invoke), 32)
      {:ok, code, _} = PacketReader.read_bytes(r, 16)
      ids = for <<id::little-32 <- code>>, do: id

      assert length(ids) == 4
      assert Enum.all?(ids, &(&1 in @experiment_8_patterns)), "code #{inspect(ids)}"

      # Choices that are not the code complete nothing.
      wrong = for id <- ids, into: <<>>, do: <<rotate(id)::little-32>>
      Instance.path_mission(zone, guid, {:attempt_experiment, wrong})
      refute_packet(:server_path_mission_update, 2_000)

      Instance.activate_unit(zone, guid, microscope, :plain)
      invoke = await_packet(:server_path_scientist_experimentation_invoke, 30_000)
      {:ok, _, r} = PacketReader.read_bits(PacketReader.new(invoke), 32)
      {:ok, code, _} = PacketReader.read_bytes(r, 16)

      Instance.path_mission(zone, guid, {:attempt_experiment, code})
      assert %{completed: true} = await_mission(@primal_engineering)
    end
  end

  defp rotate(id) do
    i = Enum.find_index(@experiment_8_patterns, &(&1 == id))
    Enum.at(@experiment_8_patterns, rem(i + 1, length(@experiment_8_patterns)))
  end

  # ServerPathScientistAddCreatureInfoToCreature for `unit` within `timeout` ms.
  defp await_marker(unit, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    marker_until(unit, deadline)
  end

  defp marker_until(unit, deadline) do
    left = deadline - System.monotonic_time(:millisecond)

    receive do
      {:sent, :server_path_scientist_add_creature_info_to_creature, data, :ok} ->
        {:ok, id, _} = PacketReader.read_bits(PacketReader.new(data), 32)
        if id == unit, do: true, else: marker_until(unit, deadline)

      {:sent, _op, _data, _verdict} ->
        marker_until(unit, deadline)
    after
      max(left, 0) -> false
    end
  end
end
