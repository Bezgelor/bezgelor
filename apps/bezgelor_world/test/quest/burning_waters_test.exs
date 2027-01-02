defmodule BezgelorWorld.Quest.BurningWatersTest do
  @moduledoc """
  Burning Waters (7455 Exile, 7458 Dominion, GitHub #3886): the strike counts when it lands, a skiff pays nothing and its
  wreck goes, and the Bone Snare in a corpse holds, asks, and ends whichever way the hold ends.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.BurningWaters
  alias BezgelorWorld.Scripts.BurningWaters.{Corpses, Skiffs}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.LateStrike

  @moduletag timeout: 300_000

  defmodule Hand do
    @moduledoc "Puts a unit down, and hurts a player past their health."
    use BezgelorWorld.Script, map: 0
    @impl true
    def on_signal(:put, {creature_id, position, tag}, _ctx),
      do: [{:spawn, creature_id, position, tag: tag}]

    def on_signal(:do, actions, _ctx), do: actions
    def on_signal(:kill, guid, _ctx), do: [{:hurt, guid, 10_000_000, nil}]
  end

  @laser 39_797
  @snare 39_704
  @window 63_146
  @disarm 39_706
  @skiff 35_981
  @cage 36_010
  # One of the enemies on the same coast.
  @dreg 35_998
  @corpses [36_526, 36_557, 36_558, 36_559]
  @corpse hd(@corpses)
  @sides [{7455, 167, 1}, {7458, 166, 5}]

  @shore {0.0, 0.0, 0.0}
  # Out of the snare's reach and within the window's (5 m): the draw is the test's.
  @beside {1.7, 0.0, 0.0}
  @at_sea {50.0, 0.0, 0.0}

  defp zone,
    do:
      start_zone(
        scripts: [
          {:creature, @corpses, Corpses, nil},
          {:creature, [@skiff], Skiffs, nil},
          {:map, :all, Hand, nil}
        ]
      )

  defp hand(zone, name, data) do
    %{name: script} = Enum.find(script_list(zone), &(inspect(&1) =~ "Hand"))
    trigger(zone, script, :on_signal, [name, data])
  end

  defp kill(zone, guid) do
    hand(zone, :kill, guid)
    assert eventually(fn -> state(zone, & &1.entities[guid].health) == 0 end, 1_000)
  end

  # A player with the quest (`objectives`: skiffs, corpses) at `position`, and the unit it is about.
  defp player(zone, opts \\ []) do
    {quest, faction, race} = Keyword.get(opts, :side, hd(@sides))
    id = Keyword.get(opts, :id, 7_455_000 + System.unique_integer([:positive]))
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: Keyword.get(opts, :state, 1),
      flags: 2,
      objectives: Keyword.get(opts, :objectives, [0, 0]),
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, Keyword.get_lazy(opts, :connection, &connection/0),
        id: id,
        position: Keyword.get(opts, :position, {20.0, 0.0, 20.0}),
        character: [level: Keyword.get(opts, :level, 50), faction_id: faction, race: race],
        health: 500_000
      )

    :ok = Instance.zone_entered(zone, guid, 1971)
    %{id: id, guid: guid, quest: quest}
  end

  defp progress(%{id: id, quest: quest}),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  defp spawned(zone, creature_id, position) do
    before = zone |> creatures_of(creature_id, position, 1.0) |> Enum.map(& &1.entity.guid)
    hand(zone, :put, {creature_id, position, make_ref()})

    assert eventually(
             fn -> length(creatures_of(zone, creature_id, position, 1.0)) > length(before) end,
             1_000
           )

    [guid] = Enum.map(creatures_of(zone, creature_id, position, 1.0), & &1.entity.guid) -- before
    # (as the placed ones: a unit without a respawn loses its script as it dies)
    :ok = Instance.update_creature(zone, guid, &put_in(&1.spawn_def[:respawn_time_ms], 300_000))
    guid
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp state(zone, fun), do: zone |> zone_pid() |> :sys.get_state() |> fun.()

  defp health(zone, guid) do
    case Instance.get_creature(zone, guid) do
      {:ok, %{entity: e}} -> e.health
      %{entity: e} -> e.health
      _ -> nil
    end
  end

  defp paint(zone, %{guid: guid}, skiff),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @laser,
        target_id: skiff,
        client_cast_id: 5,
        confirm_cast: true
      })

  # The player comes to the corpse, and the draw falls so that there is a snare in it (or none).
  defp comes_to(zone, %{guid: guid}, caught? \\ true) do
    seed =
      Enum.find(1..200, fn n ->
        {roll, _} = :rand.uniform_s(Corpses.one_in(), :rand.seed_s(:exsss, n))
        roll == 1 == caught?
      end)

    :sys.replace_state(zone_pid(zone), fn state ->
      :rand.seed(:exsss, seed)
      state
    end)

    trigger(zone, corpse_script(zone).name, :on_enter_range, [%{guid: guid}])
  end

  defp corpse_script(zone), do: Enum.find(script_list(zone), &(inspect(&1) =~ "Corpses"))

  defp held?(zone, guid) do
    state(zone, fn s ->
      (s.player_info[guid][:auras] || %{}) |> Map.values() |> Enum.any?(&(&1.spell4_id == @snare))
    end)
  end

  defp open_windows(zone, guid) do
    state(zone, fn s ->
      for {id, %{csi: :waiting, spell4: %{id: @window}}} <- s.player_info[guid].caster.pending,
          do: id
    end)
  end

  defp casting?(zone, guid) do
    state(zone, fn s ->
      Enum.any?(s.player_info[guid].caster.pending, fn {_, c} ->
        match?(%{spell4: %{id: @laser}}, c)
      end)
    end)
  end

  defp snare(zone), do: script_state(zone, corpse_script(zone).name)

  defp caught(zone, opts \\ []) do
    p = player(zone, [position: @beside] ++ opts)
    comes_to(zone, p)
    assert eventually(fn -> length(open_windows(zone, p.guid)) == 1 end, 6_000)
    p
  end

  defp cages(zone), do: creatures_of(zone, @cage, @shore, 200.0)

  defp cast_id(data) do
    {:ok, cast, _} = PacketReader.read_uint32(PacketReader.new(data))
    cast
  end

  defp break_out(zone, %{guid: guid}) do
    [cast] = open_windows(zone, guid)
    Instance.client_side_interaction(zone, guid, cast, 3)
    Instance.client_side_interaction(zone, guid, cast, 1)
  end

  defp nothing_left?(zone, guid),
    do: cages(zone) == [] and open_windows(zone, guid) == [] and not held?(zone, guid)

  describe "the strike" do
    test "the laser is the one spell a quest step names whose strike lands late" do
      assert LateStrike.lands_after(@laser) == 5_000

      late =
        for o <- Store.list(:quest_objectives),
            o.type in [11, 13, 35, 36],
            ms = LateStrike.lands_after(o.data),
            do: {o.data, ms}

      assert Enum.uniq(late) == [{@laser, 5_000}]
      # A late signal, a late use: not the success of the cast, which is at once.
      for spell <- [5725, 42_735, @disarm, @window],
          do: assert(LateStrike.lands_after(spell) == nil)
    end

    for {quest, _, _} = side <- @sides do
      test "#{quest}: the step counts as the skiff blows up, the wreck goes, and nothing is paid" do
        zone = zone()
        p = player(zone, side: unquote(Macro.escape(side)))
        skiff = spawned(zone, @skiff, @at_sea)
        collect_packets(300)

        paint(zone, p, skiff)
        # The cast is over after 5 s, the strike lands after 10.
        Process.sleep(7_000)
        assert progress(p) == [0, 0]
        assert health(zone, skiff) > 0

        # Whichever is seen first, the count or the end of the skiff, the other is there within a second.
        counted? = fn -> progress(p) == [1, 0] end
        dead? = fn -> health(zone, skiff) in [0, nil] end
        assert eventually(fn -> counted?.() or dead?.() end, 10_000)
        assert eventually(fn -> counted?.() and dead?.() end, 1_000)
        packets = collect_packets(1_000)

        assert creatures_of(zone, @skiff, @at_sea, 30.0) |> Enum.reject(&Map.get(&1, :despawned)) ==
                 []

        for op <- [:server_loot_notify, :server_experience_gained],
            do: refute(List.keymember?(packets, op, 0))

        assert script_errors(zone) == []
      end
    end

    test "two shots at one skiff count once, two players at one skiff count for both" do
      zone = zone()
      [a, b] = [player(zone), player(zone)]
      skiff = spawned(zone, @skiff, @at_sea)
      pid = zone_pid(zone)

      for p <- [a, b], do: paint(zone, p, skiff)
      assert eventually(fn -> progress(a) == [1, 0] and progress(b) == [1, 0] end, 20_000)

      # The same life of the same skiff once more.
      key =
        state(zone, fn s ->
          BezgelorWorld.Zone.Creatures.unit_ref(s.zone_creatures.creatures[skiff], @skiff)
        end)

      send(pid, {:strike_lands, a.guid, @laser, [{skiff, @skiff}], [{@skiff, key, nil}]})
      Instance.info(zone)
      assert progress(a) == [1, 0]
    end

    test "a player who dies in the meantime has it counted, one who has left has not, and the zone goes on" do
      zone = zone()
      [a, b] = [player(zone), player(zone)]
      [one, two] = for x <- [50.0, 70.0], do: spawned(zone, @skiff, {x, 0.0, 0.0})
      pid = zone_pid(zone)

      paint(zone, a, one)
      paint(zone, b, two)
      for p <- [a, b], do: assert(eventually(fn -> casting?(zone, p.guid) end, 3_000))
      for p <- [a, b], do: assert(eventually(fn -> not casting?(zone, p.guid) end, 15_000))
      kill(zone, a.guid)
      Instance.leave(zone, b.guid)
      assert eventually(fn -> progress(a) == [1, 0] end, 10_000)
      Process.sleep(500)
      assert progress(b) == [0, 0]
      assert zone_pid(zone) == pid
    end

    test "a skiff a player kills pays nothing, another enemy killed beside it pays as before" do
      zone = zone()
      skiff = spawned(zone, @skiff, @at_sea)
      dreg = spawned(zone, @dreg, {55.0, 0.0, 0.0})
      p = player(zone, level: 45)

      paid = fn ->
        Enum.count(collect_packets(1_500), &match?({:server_experience_gained, _}, &1))
      end

      paid.()

      Instance.damage_creature(zone, skiff, p.guid, 100_000_000)
      assert paid.() == 0
      Instance.damage_creature(zone, dreg, p.guid, 100_000_000)
      assert paid.() == 1

      flags =
        state(zone, fn s ->
          for u <- [skiff, dreg], do: s.zone_creatures.creatures[u][:script_flags][:no_loot]
        end)

      assert flags == [true, nil]
    end
  end

  describe "the Bone Snare" do
    for {quest, _, _} = side <- @sides do
      test "#{quest}: it holds, asks, and the break-out blows up cage and corpse and counts it" do
        zone = zone()
        corpse = spawned(zone, @corpse, @shore)
        p = player(zone, side: unquote(Macro.escape(side)), position: @beside)
        collect_packets(300)

        comes_to(zone, p)
        start = await_spell_start(@window, 10_000)
        assert open_windows(zone, p.guid) == [cast_id(start)]
        assert held?(zone, p.guid)
        assert eventually(fn -> length(cages(zone)) == 1 end, 6_000)
        assert progress(p) == [0, 0]

        break_out(zone, p)
        assert eventually(fn -> progress(p) == [0, 1] end, 5_000)
        refute held?(zone, p.guid)

        # Gibs, fire and sound of the disarming play on the cage, which dies and lies a moment for its pieces.
        for effect <- [18_154, 18_157, 42_280],
            do: assert_action(zone, {:visual_effect, {:spawned, {:cage, _}}, ^effect})

        assert [%{entity: %{health: 0}}] = cages(zone)
        assert %{held: held, drawn: drawn} = snare(zone)
        refute is_map_key(held, p.guid) or p.guid in drawn

        # Back at its place: nothing catches them there.
        comes_to(zone, p)
        refute is_map_key(snare(zone).held, p.guid)
        assert eventually(fn -> nothing_left?(zone, p.guid) end, 8_000)
        # The corpse goes up with the cage, for everybody, and counts once.
        assert eventually(fn -> state(zone, &corpse_gone?(&1, corpse)) end, 2_000)
        Process.sleep(600)
        assert progress(p) == [0, 1]
        assert script_errors(zone) == []
      end
    end

    test "two players held at one corpse, each in a cage: one breaks out, the corpse goes, the other is let go" do
      zone = zone()
      spawned(zone, @corpse, @shore)
      [a, b] = [caught(zone), caught(zone)]
      assert eventually(fn -> length(cages(zone)) == 2 end, 6_000)
      break_out(zone, a)
      assert eventually(fn -> progress(a) == [0, 1] end, 5_000)
      assert eventually(fn -> nothing_left?(zone, b.guid) end, 5_000)
      assert progress(b) == [0, 0]
    end

    test "a hold ends with the corpse: taken out of the zone, or disarmed by another" do
      zone = zone()
      corpse = spawned(zone, @corpse, @shore)
      p = caught(zone)
      assert eventually(fn -> length(cages(zone)) == 1 end, 6_000)
      hand(zone, :do, [{:despawn, corpse}])
      assert eventually(fn -> nothing_left?(zone, p.guid) end, 2_000)

      zone = zone()
      corpse = spawned(zone, @corpse, @shore)
      b = player(zone, position: {2.5, 0.0, 0.0})
      a = player(zone, position: @beside)
      Instance.activate_unit(zone, b.guid, corpse, :cast, 1)
      Process.sleep(3_000)
      comes_to(zone, a)
      assert eventually(fn -> length(open_windows(zone, a.guid)) == 1 end, 1_500)
      assert eventually(fn -> progress(b) == [0, 1] end, 15_000)
      # (the corpse waits for the end of its own cast, 5 s at most)
      assert eventually(fn -> state(zone, &corpse_gone?(&1, corpse)) end, 8_000)
      assert eventually(fn -> nothing_left?(zone, a.guid) end, 1_500)
      assert progress(a) == [0, 0]

      # Its empty place catches nobody and takes nobody's draw.
      c = player(zone, position: {20.0, 0.0, 0.0})
      comes_to(zone, c)
      assert %{held: held, drawn: drawn} = snare(zone)
      refute is_map_key(held, c.guid) or c.guid in drawn
      assert script_errors(zone) == []
    end

    test "a player who has overrun the window's range is let go" do
      zone = zone()
      spawned(zone, @corpse, @shore)
      p = caught(zone)

      stands = fn x ->
        :sys.replace_state(zone_pid(zone), &put_in(&1.entities[p.guid].position, {x, 0.0, 0.0}))
      end

      # (a sprinting player stops as far off as this)
      stands.(3.0)
      Process.sleep(700)
      assert held?(zone, p.guid) and length(open_windows(zone, p.guid)) == 1
      stands.(5.6)
      assert eventually(fn -> nothing_left?(zone, p.guid) end, 2_000)
      assert progress(p) == [0, 0]
    end

    test "letting go stops the window only, not what the player has begun" do
      zone = zone()
      corpse = spawned(zone, @corpse, @shore)
      p = caught(zone)
      free(zone, p.guid)
      Instance.activate_unit(zone, p.guid, corpse, :cast, 1)
      assert eventually(fn -> progress(p) == [0, 1] end, 15_000)
    end

    test "the four corpses and the skiff have their scripts, and the snare reaches 1.5 m" do
      for id <- @corpses,
          do: assert(Corpses in Enum.map(Registry.lookup(:creature, id), &elem(&1, 0)))

      assert Skiffs in Enum.map(Registry.lookup(:creature, @skiff), &elem(&1, 0))

      zone = zone()
      spawned(zone, @corpse, @shore)
      p = player(zone, position: {20.0, 0.0, 0.0})
      Instance.player_moved(zone, p.guid, {1.6, 0.0, 0.0}, {0.0, 0.0, 0.0})
      Process.sleep(800)
      refute p.guid in snare(zone).drawn
      Instance.player_moved(zone, p.guid, {1.4, 0.0, 0.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> p.guid in snare(zone).drawn end, 3_000)
    end

    test "a corpse is drawn for once, and a snareless one holds nobody" do
      zone = zone()
      spawned(zone, @corpse, @shore)
      p = player(zone, position: {20.0, 0.0, 0.0})
      comes_to(zone, p, false)
      comes_to(zone, p, true)
      Process.sleep(400)
      assert nothing_left?(zone, p.guid)
    end

    test "the ordinary disarming still takes 5 s and counts once" do
      zone = zone()
      corpse = spawned(zone, @corpse, @shore)
      p = player(zone, position: {2.5, 0.0, 0.0})
      Instance.activate_unit(zone, p.guid, corpse, :cast, 1)
      Process.sleep(3_500)
      assert progress(p) == [0, 0]
      assert eventually(fn -> progress(p) == [0, 1] end, 15_000)
      assert cages(zone) == []
    end

    test "nobody is caught without the step to do, mounted or dead" do
      zone = zone()
      spawned(zone, @corpse, @shore)

      for opts <- [
            [objectives: [0, 6]],
            [state: 2, objectives: [4, 6]],
            [state: 3, objectives: [4, 6]]
          ] do
        p = player(zone, [position: {20.0, 0.0, 0.0}] ++ opts)
        comes_to(zone, p)
        refute eventually(fn -> held?(zone, p.guid) end, 800)
      end

      p = player(zone, position: {20.0, 0.0, 0.0})
      kill(zone, p.guid)
      comes_to(zone, p)
      refute eventually(fn -> held?(zone, p.guid) end, 800)

      # (the last to come: this mount is only as much of one as the script reads)
      rider = player(zone, position: {20.0, 0.0, 0.0})

      :sys.replace_state(zone_pid(zone), fn s ->
        put_in(s.player_info[rider.guid][:mount], %{creature_id: 1, guid: 1})
      end)

      comes_to(zone, rider)
      refute eventually(fn -> held?(zone, rider.guid) end, 800)

      assert cages(zone) == []
    end

    test "who does not break out is let go after the spell's 10 s, with the corpse still to disarm" do
      zone = zone()
      corpse = spawned(zone, @corpse, @shore)
      p = player(zone, position: @beside)
      comes_to(zone, p)
      assert eventually(fn -> length(cages(zone)) == 1 end, 6_000)
      assert eventually(fn -> nothing_left?(zone, p.guid) end, 16_000)
      assert progress(p) == [0, 0]
      refute state(zone, &Instance.unseen?(&1.player_info[p.guid], corpse))
    end

    test "a window the client gives up opens again while the hold lasts" do
      zone = zone()
      spawned(zone, @corpse, @shore)
      p = player(zone, position: @beside)
      comes_to(zone, p)
      assert eventually(fn -> length(open_windows(zone, p.guid)) == 1 end, 6_000)
      [cast] = open_windows(zone, p.guid)
      Instance.client_side_interaction(zone, p.guid, cast, 2)
      refute cast in open_windows(zone, p.guid)

      assert eventually(
               fn -> match?([again] when again != cast, open_windows(zone, p.guid)) end,
               8_000
             )
    end

    test "a death, help, and leaving the zone each end all of it" do
      zone = zone()
      spawned(zone, @corpse, @shore)
      pid = zone_pid(zone)

      for way <- [:dies, :freed, :leaves] do
        p = player(zone, position: @beside)
        comes_to(zone, p)
        assert eventually(fn -> length(cages(zone)) == 1 end, 6_000)

        case way do
          :dies -> kill(zone, p.guid)
          :freed -> free(zone, p.guid)
          :leaves -> Instance.leave(zone, p.guid)
        end

        assert eventually(fn -> cages(zone) == [] end, 6_000), "#{way}"
        assert progress(p) == [0, 0]

        if way != :leaves do
          assert nothing_left?(zone, p.guid), "#{way}"
          Instance.leave(zone, p.guid)
        end
      end

      assert zone_pid(zone) == pid
      assert script_errors(zone) == []
    end
  end

  defp corpse_gone?(s, corpse) do
    case s.zone_creatures.creatures[corpse] do
      %{ai: %{state: :dead}} -> true
      nil -> true
      _ -> false
    end
  end

  # Somebody takes the crowd control off the player.
  defp free(zone, guid) do
    :sys.replace_state(zone_pid(zone), fn s ->
      update_in(
        s.player_info[guid].auras,
        &Map.reject(&1, fn {_, a} -> a.spell4_id == @snare end)
      )
    end)
  end

  describe "the places" do
    test "four kinds of corpses, no cage standing about, and the skiffs on the water" do
      {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(2997)
      by = Enum.group_by(spawns, & &1.creature_id)
      assert @corpses |> Enum.map(&length(by[&1])) |> Enum.sum() == 52
      for id <- @corpses, do: assert(length(by[id]) >= 5)
      refute Map.has_key?(by, @cage)
      assert length(by[@skiff]) == 26
      for s <- by[@skiff], do: assert(s[:keep_height] == true)
    end

    test "the steps are the quests' own" do
      for {quest, {1, count}} <- BurningWaters.corpse_steps() do
        {:ok, row} = Store.get_quest(quest)

        assert {:ok, %{type: 23, data: 4466, count: ^count}} =
                 Store.get(:quest_objectives, row.objective01)
      end
    end
  end
end
