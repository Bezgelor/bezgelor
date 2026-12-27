defmodule BezgelorWorld.Quest.CovertATronTest.Placer do
  @moduledoc false
  use BezgelorWorld.Script, map: 0

  @impl true
  def on_signal(:place, {creature, position}, _ctx), do: [{:spawn, creature, position, []}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.CovertATronTest do
  @moduledoc """
  "Bug Sweep" (Quest2 5074; GitHub #3742) and "Spy Hunter" (5075; GitHub #3741), Thermock Hold, Whitevale: the Covert-A-Tron
  Detection Device (Spell4 28343, `BezgelorWorld.Scripts.CovertATron`).

  The reports: the same listening device could be destroyed again and again (a use was forgotten after the unit's
  respawn period, 60 s), some places had fewer than three that could be reached, and the saboteurs stood in the town for everybody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader

  alias BezgelorProtocol.Packets.World.{
    ServerEntityCreate,
    ServerQuestSpellShortcut,
    ServerStoryPanelCustomShow
  }

  alias BezgelorWorld.Quest.{
    Abilities,
    Info,
    KillCredit,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations,
    ZoneAbilities
  }

  alias BezgelorWorld.Script
  alias BezgelorWorld.Quest.CovertATronTest.Placer
  alias BezgelorWorld.Scripts.CovertATron
  alias BezgelorWorld.Zone.VisibilityGates

  @device 28_343
  @bug_sweep 5074
  @spy_hunter 5075
  @steps [7272, 7491, 7492]
  @bug 19_965
  @hidden 19_899
  @saboteur 21_599
  @destructobot 19_896
  @scripts [
    {:map, :all, Placer, nil},
    {:spell, [@device], CovertATron, nil},
    {:creature, [@hidden], CovertATron.HiddenSaboteur, nil}
  ]
  @at {4650.0, -939.0, -700.0}

  defp log(quests),
    do:
      QuestLog.new(
        for {id, state, objectives} <- quests,
            do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}
      )

  defp shortcuts(packets) do
    for {opcode, data} when opcode == :server_quest_spell_shortcut <- packets do
      {spell, reader} = bits(PacketReader.new(data), 18)
      {reason, reader} = bits(reader, 3)
      {source, _reader} = bits(reader, 32)
      {spell, reason, source}
    end
  end

  defp bits(reader, n) do
    {:ok, value, reader} = PacketReader.read_bits(reader, n)
    {value, reader}
  end

  describe "the device's button" do
    test "Bug Sweep has it on the quest's line until the hand-in" do
      on_quest = [{@device, ServerQuestSpellShortcut.reason_quest(), @bug_sweep}]

      assert on_quest == shortcuts(Abilities.entry_packets(log([{@bug_sweep, 1, [0, 0, 0]}])))
      assert on_quest == shortcuts(Abilities.entry_packets(log([{@bug_sweep, 1, [3, 3, 1]}])))
      assert on_quest == shortcuts(Abilities.entry_packets(log([{@bug_sweep, 2, [3, 3, 3]}])))
      assert [] == shortcuts(Abilities.entry_packets(log([{@bug_sweep, 3, [3, 3, 3]}])))
    end

    test "Spy Hunter has it on the step's line until the step is done" do
      assert [{@device, ServerQuestSpellShortcut.reason_objective(), 7306}] ==
               shortcuts(Abilities.entry_packets(log([{@spy_hunter, 1, [0]}])))

      assert [] == shortcuts(Abilities.entry_packets(log([{@spy_hunter, 2, [1000]}])))
    end

    test "Bug Sweep's button is sent before the accept, so that the tracker draws it over the steps" do
      line = Abilities.wanted(log([{@bug_sweep, 1, [0, 0, 0]}]))

      assert {[{:player, :server_quest_spell_shortcut, _}], []} =
               Abilities.split_packets(MapSet.new(), line)

      step = Abilities.wanted(log([{@spy_hunter, 1, [0]}]))

      assert {[], [{:player, :server_quest_spell_shortcut, _}]} =
               Abilities.split_packets(MapSet.new(), step)
    end

    test "it reaches 10 m and may be used anywhere" do
      for step <- @steps, do: assert(ZoneAbilities.spell_for(step) == @device)
      assert ZoneAbilities.radius(@device) == 10.0
      assert ZoneAbilities.anywhere?(@device)
      refute ZoneAbilities.anywhere?(28_356)
    end
  end

  describe "the town" do
    setup do
      path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_spawns.json")
      %{units: Enum.group_by(Jason.decode!(File.read!(path))["spawns"], & &1["creature_id"])}
    end

    test "each place has far more than three listening devices, and a used one stays used", %{
      units: units
    } do
      assert [17, 18, 16] == for(id <- [19_965, 21_524, 21_525], do: length(units[id]))

      for id <- [19_965, 21_524, 21_525],
          unit <- units[id],
          do: assert(unit["respawn_time_ms"] == 1_800_000)
    end

    test "only the hidden saboteurs stand there, and Agent Zero on the hill", %{units: units} do
      assert length(units[@hidden]) == 18
      assert units[@saboteur] == nil
      assert [%{"position" => [4517.246, -880.545, -891.873]}] = units[19_923]
    end
  end

  describe "in the zone" do
    setup do
      %{zone: start_zone(scripts: @scripts)}
    end

    defp player(zone, position, quests) do
      id = 74_200 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      for {quest, objectives} <- quests,
          do:
            MemoryStore.save_quest(id, %{
              id: quest,
              state: 1,
              flags: 2,
              objectives: objectives,
              reset: nil
            })

      guid =
        enter(zone, connection(),
          id: id,
          position: position,
          character: [level: 24],
          health: 200_000
        )

      collect_packets(200)
      %{id: id, guid: guid}
    end

    defp cast(zone, %{guid: guid}),
      do:
        Instance.cast_objective_ability(zone, guid, %{
          spell4_id: @device,
          target_id: 0,
          client_cast_id: 7
        })

    defp progress(%{id: id}, quest),
      do: (id |> MemoryStore.dump() |> get_in([:quests, quest]))[:objectives]

    # The zone's own dice: the first seed whose first throw is (`true`) or is not a Destructobot.
    defp dice({world, instance}, destructobot?) do
      seed =
        Enum.find(1..200, fn n ->
          :rand.seed(:exsss, n)
          CovertATron.destructobot?() == destructobot?
        end)

      [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world, instance})

      :sys.replace_state(pid, fn state ->
        :rand.seed(:exsss, seed)
        state
      end)
    end

    defp near(zone, metres, creature) do
      {x, y, z} = at = @at
      place = {x + metres, y, z}
      trigger(zone, script_name(zone), :on_signal, [:place, {creature, place}])

      assert eventually(
               fn ->
                 Enum.find(creatures_of(zone, creature, at), &(&1.entity.position == place))
               end,
               2_000
             )

      Enum.find(creatures_of(zone, creature, at), &(&1.entity.position == place)).entity.guid
    end

    defp info(zone, %{guid: guid}) do
      [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
      :sys.get_state(pid).player_info[guid]
    end

    defp script_name(zone), do: Enum.find(script_list(zone), &(inspect(&1) =~ "Placer")).name

    defp message? do
      Enum.any?(collect_packets_for(3_500), fn
        {:server_story_panel_custom_show, data} -> data == panel()
        _ -> false
      end)
    end

    defp panel do
      {:ok, writer} =
        ServerStoryPanelCustomShow.write(
          ServerStoryPanelCustomShow.new(:default, 406_772, duration_ms: 5_000),
          BezgelorProtocol.PacketWriter.new()
        )

      BezgelorProtocol.PacketWriter.to_binary(writer)
    end

    test "a device in reach counts once, and is no device any more", %{zone: zone} do
      bug = near(zone, 5.0, @bug)
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      dice(zone, false)
      cast(zone, player)
      assert eventually(fn -> progress(player, @bug_sweep) == [1, 0, 0] end, 6_000)
      assert_receive {:connection_message, {:hide_creature, ^bug}}, 3_000
      # Its flag is not cast: it would show the device's icon for 10 s.
      spells =
        for {_, aura} <- Map.get(info(zone, player), :auras) || %{}, do: Map.get(aura, :spell4_id)

      refute 43_713 in spells

      cast(zone, player)
      Process.sleep(2_500)
      assert progress(player, @bug_sweep) == [1, 0, 0]
      assert [] == creatures_of(zone, @destructobot, @at)
    end

    test "one device goes for each cast, the nearest", %{zone: zone} do
      far = near(zone, 8.0, @bug)
      close = near(zone, -3.0, @bug)
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      cast(zone, player)
      assert eventually(fn -> progress(player, @bug_sweep) == [1, 0, 0] end, 6_000)
      Process.sleep(500)
      assert progress(player, @bug_sweep) == [1, 0, 0]
      hidden = info(zone, player).hidden_units
      assert MapSet.member?(hidden, close)
      refute MapSet.member?(hidden, far)
    end

    test "a device used before a new login takes no second cast", %{zone: zone} do
      near(zone, 8.0, @bug)
      close = near(zone, -3.0, @bug)
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      cast(zone, player)
      assert eventually(fn -> progress(player, @bug_sweep) == [1, 0, 0] end, 6_000)

      [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
      {world, instance} = zone
      :ok = Instance.remove_entity({world, instance}, player.guid)
      assert eventually(fn -> info(zone, player) == nil end, 3_000)

      enter(zone, connection(),
        id: player.id,
        position: @at,
        character: [level: 24],
        health: 200_000
      )

      collect_packets(200)
      refute MapSet.member?(Map.get(info(zone, player), :hidden_units) || MapSet.new(), close)

      cast(zone, player)
      assert eventually(fn -> progress(player, @bug_sweep) == [2, 0, 0] end, 6_000)
      assert MapSet.member?(info(zone, player).hidden_units, close)
      # (the zone is the same one: a crash would have started a new, empty one)
      assert [{^pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
    end

    test "two players can both destroy the same one", %{zone: zone} do
      near(zone, 5.0, @bug)
      players = for _ <- 1..2, do: player(zone, @at, [{@bug_sweep, [0, 0, 0]}])

      for player <- players do
        cast(zone, player)
        assert eventually(fn -> progress(player, @bug_sweep) == [1, 0, 0] end, 6_000)
      end
    end

    test "one out of reach does not count, and its nearness is no 'nothing in range'", %{
      zone: zone
    } do
      near(zone, 14.0, @bug)
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      cast(zone, player)
      refute message?()
      assert progress(player, @bug_sweep) == [0, 0, 0]
    end

    test "with nothing near the device says so", %{zone: zone} do
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      cast(zone, player)
      assert await_packet(:server_story_panel_custom_show, 10_000) == panel()
    end

    test "a Destructobot in place of a device: the device counts, the bot fights", %{zone: zone} do
      device = near(zone, 5.0, @bug)
      player = player(zone, @at, [{@bug_sweep, [0, 0, 0]}])
      dice(zone, true)
      cast(zone, player)
      assert eventually(fn -> progress(player, @bug_sweep) == [1, 0, 0] end, 6_000)
      assert [%{entity: bot}] = creatures_of(zone, @destructobot, @at)
      assert bot.faction == 233

      # Used up like the others, and not hidden by the script for good.
      assert eventually(
               fn ->
                 info = info(zone, player)

                 MapSet.member?(info.hidden_units, device) and
                   not MapSet.member?(Map.get(info, :script_hidden) || MapSet.new(), device)
               end,
               3_000
             )

      assert eventually(
               fn ->
                 match?([%{ai: %{state: :combat}}], creatures_of(zone, @destructobot, @at))
               end,
               5_000
             )
    end

    test "every hidden saboteur in reach comes out and fights; the kill does half of the step", %{
      zone: zone
    } do
      near(zone, 4.0, @hidden)
      near(zone, -6.0, @hidden)
      near(zone, 15.0, @hidden)
      player = player(zone, @at, [{@spy_hunter, [0]}])
      assert [] == creatures_of(zone, @saboteur, @at)
      cast(zone, player)
      assert eventually(fn -> length(creatures_of(zone, @saboteur, @at)) == 2 end, 4_000)

      living =
        for c <- creatures_of(zone, @hidden, @at),
            c.ai.state != :dead,
            not Map.get(c, :despawned, false),
            do: c

      assert length(living) == 1

      assert eventually(
               fn -> Enum.all?(creatures_of(zone, @saboteur, @at), &(&1.ai.state == :combat)) end,
               3_000
             )

      [%{entity: %{guid: first}} | _] = creatures_of(zone, @saboteur, @at)
      damage(zone, first, player.guid, 1_000_000)
      assert eventually(fn -> progress(player, @spy_hunter) == [500] end, 3_000)
    end

    test "a second one found at the same place leaves the first alone", %{zone: zone} do
      hidden = near(zone, 5.0, @hidden)

      :ok =
        Instance.update_creature(zone, hidden, fn c ->
          %{c | spawn_def: Map.put(c.spawn_def || %{}, :respawn_time_ms, 500)}
        end)

      player = player(zone, @at, [{@spy_hunter, [0]}])
      cast(zone, player)
      assert eventually(fn -> length(creatures_of(zone, @saboteur, @at)) == 1 end, 4_000)

      there? = fn ->
        Enum.any?(
          creatures_of(zone, @hidden, @at),
          &(&1.ai.state != :dead and not Map.get(&1, :despawned, false))
        )
      end

      assert eventually(there?, 10_000)
      cast(zone, player)
      assert eventually(fn -> length(creatures_of(zone, @saboteur, @at)) == 2 end, 4_000)

      tags =
        for {{{:saboteur, ^hidden}, _} = tag, [_one]} <- spawned(zone, "CovertATron"), do: tag

      assert length(tags) == 2
    end

    defp spawned({_, _} = zone, module) do
      [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)

      for {key, %{spawned: spawned}} <- :sys.get_state(pid).scripts.instances,
          inspect(key) =~ module or spawned != %{},
          entry <- spawned,
          do: entry
    end

    test "a hidden saboteur is created see-through, the one who fights is not", %{zone: zone} do
      near(zone, 5.0, @hidden)
      near(zone, 7.0, @saboteur)

      flags =
        for id <- [@hidden, @saboteur] do
          [state] = creatures_of(zone, id, @at)
          Bitwise.band(ServerEntityCreate.from_creature(state).create_flags, 0x10)
        end

      assert flags == [0x10, 0]
    end

    test "nobody can take a hidden saboteur as a target before he is found", %{zone: zone} do
      hidden = near(zone, 5.0, @hidden)

      assert eventually(
               fn ->
                 Enum.any?(
                   creatures_of(zone, @hidden, @at),
                   &match?(
                     %{
                       entity: %{guid: ^hidden},
                       script_flags: %{untargetable: true, passive: true}
                     },
                     &1
                   )
                 )
               end,
               2_000
             )
    end
  end

  test "a player's spells do not hurt a listening device, and its death counts nothing" do
    for {creature, step} <- [{19_965, 7272}, {21_524, 7491}, {21_525, 7492}] do
      refute BezgelorWorld.Faction.kill_target?(creature)
      {:ok, info} = Info.get(@bug_sweep)
      objective = Enum.find(info.objectives, &(&1.id == step))
      groups = Relations.target_groups(creature)
      assert ObjectiveRules.matches?(objective, {:activate, creature}, groups)
      refute ObjectiveRules.matches?(objective, {:kill, creature}, groups)
      refute ObjectiveRules.matches?(objective, {:interact, creature}, groups)
    end
  end

  test "the scripts are bound to the device and the hidden saboteur" do
    assert {CovertATron, nil} in Script.Registry.lookup(:spell, @device)
    assert {CovertATron.HiddenSaboteur, nil} in Script.Registry.lookup(:creature, @hidden)
  end

  test "only who has the step open sees its hidden units" do
    zone = %{
      creatures:
        for(
          id <- [@bug, 21_524, @hidden],
          into: %{},
          do: {id, %{entity: %{creature_id: id, guid: id}}}
        )
    }

    gates = VisibilityGates.index(zone)
    hidden = fn quests -> zone |> VisibilityGates.hidden(gates, log(quests)) |> Enum.sort() end

    assert hidden.([]) == [@hidden, @bug, 21_524]
    assert hidden.([{@bug_sweep, 1, [0, 3, 0]}]) == [@hidden, 21_524]
    assert hidden.([{@bug_sweep, 3, [3, 3, 3]}, {@spy_hunter, 1, [500]}]) == [@bug, 21_524]
    assert hidden.([{@spy_hunter, 2, [1000]}]) == [@hidden, @bug, 21_524]
  end

  test "a saboteur is worth half of the step, as the last recording has it" do
    assert KillCredit.permille(%{id: 7306, count: 5}, @saboteur) == 500
  end
end
