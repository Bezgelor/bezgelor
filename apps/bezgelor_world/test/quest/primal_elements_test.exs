defmodule BezgelorWorld.Quest.PrimalElementsTest do
  @moduledoc """
  "Braving the Elements" (Quest2 9016) in the Nursery of Blighthaven: `BezgelorWorld.Scripts.PrimalElements`. The buffs
  are those of a recording of the live game (youtube.com/watch?v=pELeR-F4CAE, 26:40 to 51:52).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PrimalElements
  alias BezgelorWorld.Spell.Auras

  @quest 9_016
  @fire 72_079
  @life 72_083
  @all_elements 58_628
  @drain_bar 57_667
  @dig_bar 57_669
  @burn 72_134
  @spirit 51_979
  @dug 67_434

  @fire_chamber 2_861
  @life_chamber 2_864
  @earth_chamber 2_865
  @checkpoint 2_858
  # The room above, outside the inner Nursery (zone 4310).
  @above 2_857

  # In the lava of the Chamber of Primal Fire (62374, 15 m) and in its entrance.
  @lava {2214.2, -1259.7, -6976.0}
  @entrance {2189.3, -1257.7, -6862.7}
  # The map's zone over the chamber's north, 430 m higher: no part of the Nursery.
  @map_above 4_152
  # In a burning circle of the Terrorformer of Depravity (62374).
  @terrorformer {4932.3, -877.1, -5414.3}
  @above_stairs {2406.0, -998.5, -6334.0}
  # In two circles of the lava at once (62372, 8 m).
  @two_circles {2238.7, -1259.5, -6981.8}
  @spirits {2756.0, -1257.3, -7607.0}
  @meadow {3030.0, -1259.3, -7320.0}

  # Each step's chamber and the kinds its reward pane names (the Excavated Primal Geode comes from the Dig).
  @chambers %{
    7908 => {{2243.6, -1259.3, -7006.7}, [51_954, 51_967, 51_974, 53_482]},
    7909 => {{1954.8, -1259.3, -7296.8}, [51_952, 51_966, 51_977]},
    7910 => {{2243.7, -1162.7, -7575.1}, [51_956, 51_971, 51_978, 53_515]},
    7911 => {{2787.8, -1257.1, -7575.6}, [51_955, 51_969, 51_979]},
    7912 => {{3032.0, -1259.3, -7297.5}, [51_953, 51_965, 51_976]},
    7907 => {{2791.7, -1258.2, -7005.6}, [51_957, 51_968, 51_975, 53_479]}
  }

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 870_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [
          {:map, :all, PrimalElements, nil},
          {:spell, [57_668], PrimalElements.LifeDrain, nil},
          {:spell, [57_670], PrimalElements.Dig, nil},
          {:creature, [62_372], PrimalElements.FireBurn.Small, nil},
          {:creature, [62_374], PrimalElements.FireBurn.Large, nil}
        ]
      )

    pid = GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    {:ok, id: id, zone: zone, pid: pid}
  end

  defp hold(id, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 0,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) |> Map.get(:objectives)

  defp come(ctx, position, chamber, opts \\ []) do
    guid =
      enter(ctx.zone, connection(),
        id: ctx.id,
        position: position,
        character: [level: 50],
        health: Keyword.get(opts, :health, 60_000)
      )

    go(ctx, guid, chamber)
    guid
  end

  defp go(ctx, guid, chamber), do: Instance.zone_entered(ctx.zone, guid, chamber)

  defp info(ctx, guid), do: :sys.get_state(ctx.pid).player_info[guid]

  defp aura?(ctx, guid, spell),
    do: (info(ctx, guid)[:auras] || %{}) |> Auras.stack_counts() |> Map.has_key?(spell)

  defp has(ctx, guid, spell), do: eventually(fn -> aura?(ctx, guid, spell) end, 3_000)
  defp loses(ctx, guid, spell), do: eventually(fn -> not aura?(ctx, guid, spell) end, 3_000)

  defp health(ctx, guid), do: :sys.get_state(ctx.pid).entities[guid].health

  defp bags(ctx), do: Enum.filter(Instance.loot_list(ctx.pid).drops, &(&1.drop.kind == :virtual))

  describe "the chambers" do
    test "every kind a step counts stands in its chamber", ctx do
      for {group, {middle, kinds}} <- @chambers do
        members = BezgelorData.Store.get(:target_groups, group) |> elem(1) |> members()
        assert Enum.sort(kinds) == Enum.sort(members -- [@dug]), "TargetGroup #{group}"

        for kind <- kinds do
          assert [_ | _] = creatures_of(ctx.zone, kind, middle, 88.0),
                 "no #{kind} in the chamber of #{group}"
        end
      end
    end

    test "the Boulderbacks and the Gronyx lie dug in until somebody comes near", ctx do
      for {kind, group} <- [{51_965, 7912}, {51_968, 7907}] do
        {middle, _} = @chambers[group]
        units = creatures_of(ctx.zone, kind, middle, 88.0)
        assert units != []
        # StandState 7 with Emotes 80, Default_Cast_Burrow_Loop
        assert Enum.all?(units, &(&1.pose == {7, 80}))
      end
    end

    test "a kill leaves essences to pick up, and only the pickup counts", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber, health: 1_000_000)
      [spirit | _] = creatures_of(ctx.zone, @spirit, @spirits, 20.0)
      damage(ctx.zone, spirit.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(ctx)) == 1 end, 3_000)
      assert objectives(ctx.id) == [0, 0, 0, 0, 0, 0]
      [bag] = bags(ctx)
      assert bag.drop.count in 1..5
      Instance.loot(ctx.zone, guid, {:loot_item, bag.id})
      assert eventually(fn -> objectives(ctx.id) == [0, 0, 0, bag.drop.count, 0, 0] end, 3_000)
    end
  end

  describe "the protection" do
    test "One With the Elements for who has done the quest, inside the Nursery only", ctx do
      for state <- [2, 3] do
        assert PrimalElements.due(state, [50, 50, 50, 50, 50, 50], @checkpoint) == [@all_elements]
        assert PrimalElements.due(state, [50, 50, 50, 50, 50, 50], @above) == []
      end

      hold(ctx.id, 3, [50, 50, 50, 50, 50, 50])
      guid = come(ctx, @entrance, @checkpoint)
      assert has(ctx, guid, @all_elements)
      go(ctx, guid, @fire_chamber)
      Process.sleep(300)
      assert aura?(ctx, guid, @all_elements)
      go(ctx, guid, @above)
      assert loses(ctx, guid, @all_elements)
      go(ctx, guid, @checkpoint)
      assert has(ctx, guid, @all_elements)
    end

    test "each element's buff with its fifty essences", ctx do
      hold(ctx.id, 1, [50, 0, 0, 49, 0, 0])
      guid = come(ctx, @spirits, @life_chamber)
      assert has(ctx, guid, @fire)
      refute aura?(ctx, guid, @life)
      refute aura?(ctx, guid, @all_elements)

      drain(ctx, guid)
      assert has(ctx, guid, @life)
      assert loses(ctx, guid, @drain_bar)

      assert PrimalElements.due(1, [50, 50, 50, 50, 50, 50], @fire_chamber) ==
               [72_079, 72_082, 72_084, 72_083, 72_081, 72_080]
    end

    test "the last essence puts One With the Elements in the place of the six", ctx do
      hold(ctx.id, 1, [50, 50, 50, 49, 50, 50])
      guid = come(ctx, @spirits, @life_chamber)
      assert has(ctx, guid, @fire)
      drain(ctx, guid)
      assert has(ctx, guid, @all_elements)
      assert loses(ctx, guid, @fire)
      refute aura?(ctx, guid, @life)
    end

    test "dropping the quest takes the buffs and the bar away", ctx do
      hold(ctx.id, 1, [50, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber)
      assert has(ctx, guid, @fire)
      assert has(ctx, guid, @drain_bar)
      Instance.quest_abandon(ctx.zone, guid, @quest)
      assert loses(ctx, guid, @fire)
      assert loses(ctx, guid, @drain_bar)
    end

    test "who came in dead has it after waking", ctx do
      hold(ctx.id, 3, [50, 50, 50, 50, 50, 50])
      guid = come(ctx, @above_stairs, @above)
      Instance.death_admin(ctx.zone, guid, :kill)
      go(ctx, guid, @checkpoint)
      Process.sleep(400)
      refute aura?(ctx, guid, @all_elements)
      Instance.death_admin(ctx.zone, guid, :revive)
      assert has(ctx, guid, @all_elements)
    end

    test "a script bound to a running world finds its players", ctx do
      hold(ctx.id, 3, [50, 50, 50, 50, 50, 50])
      guid = come(ctx, @entrance, @checkpoint)
      assert has(ctx, guid, @all_elements)
      player = :sys.get_state(ctx.pid)
      bare = put_in(player.player_info[guid][:auras], %{})
      context = Context.new(bare, :test, nil, nil, nil, %{}, 0)
      assert {:apply_aura, guid, @all_elements} in PrimalElements.on_load(context)
    end

    test "no quest, no buff", ctx do
      guid = come(ctx, @entrance, @checkpoint)
      Process.sleep(300)
      refute aura?(ctx, guid, @all_elements)
    end
  end

  describe "the burning lava" do
    test "burns who stands in it, not who is one with fire", ctx do
      hold(ctx.id, 3, [50, 50, 50, 50, 50, 50])
      guid = come(ctx, @entrance, @fire_chamber, health: 10_000_000)
      assert has(ctx, guid, @all_elements)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      Process.sleep(1_500)
      # (by the burns asked for, not by the health: a Primal Blaze stands 17 m away and may come over)
      refute Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, ^guid, @burn, :self}}, &1))
    end

    test "burns who has no protection, with no step of the quest", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      whole = health(ctx, guid)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      assert eventually(fn -> health(ctx, guid) < whole end, 3_000)
      assert health(ctx, guid) > 0

      # (the Pell of the entrance may hit the player there, the lava does not)
      Instance.player_moved(ctx.zone, guid, @entrance, nil)
      Process.sleep(1_000)

      for _ <- 1..10 do
        refute aura?(ctx, guid, @burn), "out of the lava nothing burns"
        Process.sleep(100)
      end
    end

    test "spares who has the fifty essences of fire alone", ctx do
      hold(ctx.id, 1, [50, 0, 0, 0, 0, 0])
      guid = come(ctx, @entrance, @fire_chamber)
      assert has(ctx, guid, @fire)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      Process.sleep(1_500)
      refute Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, ^guid, @burn, :self}}, &1))
    end

    test "spares who has earned the protection where the server has another zone over the chamber", ctx do
      burnt? = fn guid ->
        Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, ^guid, @burn, :self}}, &1))
      end

      for {state, buff, n} <- [{3, @all_elements, 1}, {1, @fire, 2}] do
        own = %{ctx | id: ctx.id + n * 1_000_000}
        MemoryStore.reset(own.id)
        on_exit(fn -> MemoryStore.reset(own.id) end)
        hold(own.id, state, [50, 0, 0, 0, 0, 0])
        guid = come(own, @entrance, @fire_chamber, health: 10_000_000)
        assert has(ctx, guid, buff)
        go(ctx, guid, @map_above)
        assert loses(ctx, guid, buff)
        Instance.player_moved(ctx.zone, guid, @lava, nil)
        Process.sleep(1_500)
        refute aura?(ctx, guid, buff)
        refute burnt?.(guid), "state #{state}"
      end

      hold(ctx.id, 1, [49, 50, 50, 50, 50, 50])
      guid = come(ctx, @entrance, @fire_chamber, health: 10_000_000)
      go(ctx, guid, @map_above)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      assert eventually(fn -> burnt?.(guid) end, 3_000)
    end

    test "burns everybody at the Terrorformer of Depravity, where nothing protects", ctx do
      hold(ctx.id, 3, [50, 50, 50, 50, 50, 50])
      {x, y, z} = @terrorformer
      guid = come(ctx, {x, y, z + 30.0}, @map_above, health: 10_000_000)
      Instance.player_moved(ctx.zone, guid, @terrorformer, nil)
      assert has(ctx, guid, @burn)
    end

    test "burns once where two circles meet", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      Instance.player_moved(ctx.zone, guid, @two_circles, nil)
      burns = fn -> for {_, {:apply_aura, ^guid, @burn, :self}} <- actions(ctx.zone), do: 1 end
      assert eventually(fn -> burns.() != [] end, 3_000)
      Process.sleep(900)
      assert length(burns.()) <= 3, "#{length(burns.())} burns in less than a second"
    end

    test "one tick with nobody inside does not end it", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      [unit] = creatures_of(ctx.zone, 62_374, {2214.2, -1259.6, -6976.0}, 1.0)

      look = fn state ->
        zone = :sys.get_state(ctx.pid)

        PrimalElements.FireBurn.tick(
          Context.new(zone, :test, unit.entity.guid, state, nil, %{}, 0)
        )
      end

      assert {[{:timer, :tick, _}], :empty} = look.(:burning)
      assert {[], nil} = look.(:empty)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      assert {actions, :burning} = look.(:empty)
      assert Enum.any?(actions, &match?({:timer, :tick, _}, &1))
    end

    test "burns who comes in high up and then gets down into it", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      {x, y, z} = @lava
      Instance.player_moved(ctx.zone, guid, {x, y + 6.0, z}, nil)
      Process.sleep(1_600)

      burnt? = fn ->
        Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, ^guid, @burn, :self}}, &1))
      end

      refute burnt?.()
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      assert eventually(burnt?, 2_000)
    end

    test "who is still on the loading screen does not burn before they have arrived", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      arriving(ctx, guid, 60_000)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      arriving(ctx, guid, 60_000)
      Process.sleep(1_600)

      burnt? = fn ->
        Enum.any?(actions(ctx.zone), &match?({_, {:apply_aura, ^guid, @burn, :self}}, &1))
      end

      refute burnt?.()
      # The player has not moved since: the lava still finds them once they are there.
      arriving(ctx, guid, 0)
      assert eventually(burnt?, 2_000)
    end

    test "a burn that is over does not hold up the next one", ctx do
      guid = come(ctx, @entrance, @fire_chamber)
      [unit] = creatures_of(ctx.zone, 62_374, {2214.2, -1259.6, -6976.0}, 1.0)
      Instance.player_moved(ctx.zone, guid, @lava, nil)
      assert has(ctx, guid, @burn)
      zone = :sys.get_state(ctx.pid)

      look = fn now ->
        ctx = Context.new(zone, :test, unit.entity.guid, :burning, nil, %{}, now)
        {actions, :burning} = PrimalElements.FireBurn.tick(ctx)
        {:apply_aura, guid, @burn, :self} in actions
      end

      ends =
        zone.player_info[guid].auras
        |> Map.values()
        |> Enum.find(&(&1.spell4_id == @burn))
        |> Map.get(:expires_at)

      refute look.(ends - 100)
      assert look.(ends + 1)
    end
  end

  describe "the abilities" do
    test "Life Drain's bar stands in the Chamber of Primal Life while the step is open", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber)
      assert has(ctx, guid, @drain_bar)
      refute aura?(ctx, guid, @dig_bar)
      go(ctx, guid, @earth_chamber)
      assert loses(ctx, guid, @drain_bar)
      assert has(ctx, guid, @dig_bar)
    end

    test "a bar asked for on the way through a chamber goes again", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber)
      go(ctx, guid, 2_860)
      Process.sleep(2_500)
      refute aura?(ctx, guid, @drain_bar)
    end

    test "Life Drain takes essences from a living creature", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber, health: 1_000_000)
      assert has(ctx, guid, @drain_bar)
      drain(ctx, guid)
      assert eventually(fn -> Enum.at(objectives(ctx.id), 3) in 1..5 end, 3_000)
      assert script_errors(ctx.zone) == []
    end

    test "Life Drain gives nothing for a creature that dies during the cast", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @spirits, @life_chamber, health: 1_000_000)
      assert has(ctx, guid, @drain_bar)
      [spirit | _] = creatures_of(ctx.zone, @spirit, @spirits, 20.0)
      press(ctx, guid, spirit.entity.guid)
      Process.sleep(500)
      damage(ctx.zone, spirit.entity.guid, guid, 10_000_000)
      Process.sleep(2_500)
      assert Enum.at(objectives(ctx.id), 3) == 0
    end

    test "a creature drained within the minute gives a second player nothing", ctx do
      other = ctx.id + 1_000_000
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      hold(other, 1, [0, 0, 0, 0, 0, 0])
      first = come(ctx, @spirits, @life_chamber, health: 1_000_000)
      second = come(%{ctx | id: other}, @spirits, @life_chamber, health: 1_000_000)
      assert has(ctx, first, @drain_bar)
      assert has(ctx, second, @drain_bar)
      [spirit | _] = creatures_of(ctx.zone, @spirit, @spirits, 20.0)
      press(ctx, first, spirit.entity.guid)
      assert eventually(fn -> Enum.at(objectives(ctx.id), 3) > 0 end, 4_000)
      press(ctx, second, spirit.entity.guid)
      Process.sleep(2_500)
      assert Enum.at(objectives(other), 3) == 0
    end

    test "Dig brings up a geode that attacks and leaves essences", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @meadow, @earth_chamber, health: 1_000_000)
      assert has(ctx, guid, @dig_bar)
      press(ctx, guid)
      assert eventually(fn -> creatures_of(ctx.zone, @dug, @meadow, 20.0) != [] end, 8_000)
      [geode] = creatures_of(ctx.zone, @dug, @meadow, 20.0)

      assert eventually(
               fn -> hd(creatures_of(ctx.zone, @dug, @meadow, 20.0)).ai.state == :combat end,
               2_000
             )

      damage(ctx.zone, geode.entity.guid, guid, 10_000_000)
      assert eventually(fn -> length(bags(ctx)) == 1 end, 3_000)
      assert script_errors(ctx.zone) == []
    end

    test "a geode nobody fights goes back into the ground", ctx do
      hold(ctx.id, 1, [0, 0, 0, 0, 0, 0])
      guid = come(ctx, @meadow, @earth_chamber, health: 1_000_000)
      assert has(ctx, guid, @dig_bar)
      press(ctx, guid)
      dug = fn -> creatures_of(ctx.zone, @dug, @meadow, 60.0) end
      assert eventually(fn -> dug.() != [] end, 8_000)
      Instance.remove_entity(ctx.zone, guid)
      assert eventually(fn -> hd(dug.()).ai.state != :combat end, 10_000)

      [tag] =
        for {_, %{spawned: spawned}} <- :sys.get_state(ctx.pid).scripts.instances,
            {{:hazard_dug, _} = tag, _} <- spawned,
            do: tag

      name = Enum.find(script_list(ctx.zone), &(&1.name =~ "Dig")).name

      assert eventually(
               fn -> trigger(ctx.zone, name, :on_timer, [{:gone, tag}, nil]) && dug.() == [] end,
               15_000
             )
    end
  end

  # The player's arrival (`Zone.Arrival`) ends in `ms`.
  defp arriving(ctx, guid, ms) do
    :sys.replace_state(ctx.pid, fn state ->
      put_in(
        state.player_info[guid][:arriving_until],
        System.monotonic_time(:millisecond) + ms
      )
    end)
  end

  defp drain(ctx, guid) do
    [spirit | _] = creatures_of(ctx.zone, @spirit, @spirits, 20.0)
    press(ctx, guid, spirit.entity.guid)
    Process.sleep(2_400)
  end

  defp press(ctx, guid, target \\ nil) do
    Instance.bar_button(ctx.zone, guid, %{
      set: 7,
      index: 0,
      target: target || guid,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp members(group),
    do: for({key, id} <- group, String.starts_with?(to_string(key), "data"), id > 0, do: id)
end
