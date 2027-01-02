defmodule BezgelorWorld.Zone.LevianBayCinematicsTest do
  @moduledoc """
  Levian Bay's story (`BezgelorWorld.Scripts.LevianBayCinematics`): Star-Comm Station's activation (GC030), the Elder
  Cube (GC031), and the escape from the bay (GC032), after which the player lands in Ellevar. Before, the steps were
  done with no cinematic at all.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.{LevianBayElderCube, LevianBayEscape, LevianBayStarCommStation}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.LevianBayCinematics

  @console 26_135
  @console_at {-2779.0, -1037.3, -5970.7}
  @artemis 26_072
  # Artemis Zin from "The Elder Cube" achieved on.
  @later_artemis 50_949
  @vault {-2710.448, -1326.285, -5985.644}
  @controls 46_980
  @hold {-2543.6, -953.4, -4960.0}
  @viewer %{guid: 0x2000_0042, position: {-2779.0, -1037.3, -5970.7}, faction: 166, race: 1}
  @scenes [LevianBayStarCommStation, LevianBayElderCube, LevianBayEscape]
  @ended 3

  test "the script is bound to Levian Bay" do
    assert {LevianBayCinematics, nil} in Registry.lookup(:map, 1387)
  end

  describe "in the zone" do
    setup do
      id = 74_300 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 1387,
          instance_id: 863_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, LevianBayCinematics, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    test "the power console plays GC030 once, and the quest goes on", %{id: id, zone: zone} do
      save(id, 5868, 1, [0, 0, 0])
      guid = dominion(zone, id, @console_at)
      [console | _] = creatures_of(zone, @console, @console_at, 10.0)
      refute_packet(:server_cinematic_notify, 300)

      Instance.activate_unit(zone, guid, console.entity.guid)

      assert <<7::little-16, 2::little-16, 28_333::little-32, 30::little-16, _::binary>> =
               await_packet(:server_cinematic_notify, 6_000)

      assert_action(zone, {:cinematic, ^guid, LevianBayStarCommStation})
      assert %{state: 1, objectives: [1, 0 | _]} = quest(id, 5868)

      # Finishing the quest does not play it again.
      await_packet(:server_cinematic_complete)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, 5868})
      refute_packet(:server_cinematic_notify, 500)
    end

    test "a quest completed by a command does not play GC030", %{id: id, zone: zone} do
      save(id, 5868, 1, [0, 0, 0])
      guid = dominion(zone, id, @console_at)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, 5868})
      refute_packet(:server_cinematic_notify, 500)
    end

    test "taking The Elder Cube from Artemis Zin plays GC031, once", %{id: id, zone: zone} do
      for quest <- [6780, 5856, 5857, 5867, 5868, 6789, 5859, 5860, 5959, 5861],
          do: save(id, quest, 3, [])

      guid = dominion(zone, id, @vault)
      assert [_ | _] = creatures_of(zone, @artemis, @vault, 10.0)
      refute_packet(:server_cinematic_notify, 1_000)

      Instance.quest_accept(zone, guid, 8826)
      # (the client's next movement update: the step is done where the player stands)
      assert eventually(fn -> quest(id, 8826) != nil end, 3_000)
      Instance.player_moved(zone, guid, {-2710.4, -1326.285, -5985.5}, nil)

      assert <<7::little-16, 2::little-16, 51_467::little-32, 31::little-16, _::binary>> =
               await_packet(:server_cinematic_notify, 3_000)

      assert quest(id, 8826).state == 2
      await_packet(:server_cinematic_complete)
      {:ok, _} = Instance.quest_command(zone, guid, {:finish, 8826})
      refute_packet(:server_cinematic_notify, 500)
    end

    test "the later Artemis Zin comes into view after GC031, not in its shots", %{
      id: id,
      zone: zone
    } do
      for quest <- [6780, 5856, 5857, 5867, 5868, 6789, 5859, 5860, 5959, 5861],
          do: save(id, quest, 3, [])

      assert [%{entity: %{guid: later}}] = creatures_of(zone, @later_artemis, @vault, 10.0)
      guid = dominion(zone, id, @vault)
      hidden = fn -> Instance.hidden_units(zone, guid) end
      assert later in hidden.()
      collect_packets(500)

      Instance.quest_accept(zone, guid, 8826)
      assert eventually(fn -> quest(id, 8826) != nil end, 3_000)
      Instance.player_moved(zone, guid, {-2710.4, -1326.285, -5985.5}, nil)

      # The quest is achieved and her gate open: the scene is sent, and no second Artemis Zin with it.
      packets = collect_packets_for(4_000)
      assert List.keymember?(packets, :server_cinematic_notify, 0)
      assert quest(id, 8826).state == 2
      refute Enum.any?(packets, &created?(&1, later))
      assert later in hidden.()

      # The client reports its end: now she is sent.
      Instance.cinematic_state(zone, guid, @ended)
      assert Enum.any?(collect_packets_for(2_000), &created?(&1, later))
      refute later in hidden.()
      assert script_errors(zone) == []
    end

    test "who logs in with the steps done sees no cinematic again", %{id: id, zone: zone} do
      save(id, 5868, 1, [1, 0, 0])
      save(id, 8826, 2, [1])
      save(id, 5866, 2, [1, 1])
      dominion(zone, id, @console_at)
      refute_packet(:server_cinematic_notify, 1_000)
      refute_receive {:teleport_to, _}, 100
    end

    test "the Navigation Controls play GC032, and set the player down in Ellevar when it ends",
         %{id: id, zone: zone} do
      guid = escape(zone, id)
      refute_receive {:teleport_to, _}, 1_500

      Instance.cinematic_state(zone, guid, @ended)
      assert_receive {:teleport_to, location}, 3_000
      assert location.world_id == 22
      assert location.world_zone == 1901
      refute_receive {:teleport_to, _}, 500
    end

    test "a player who is gone before the scene ends is not moved later", %{id: id, zone: zone} do
      guid = escape(zone, id)
      Instance.remove_entity(zone, guid)
      Instance.cinematic_state(zone, guid, @ended)
      refute_receive {:teleport_to, _}, 1_000
    end

    test "a test command's GC032 moves nobody", %{id: id, zone: zone} do
      guid = dominion(zone, id, @hold)
      :ok = Instance.scripts(zone, {:cinematic, guid, LevianBayEscape})
      await_packet(:server_cinematic_complete)
      Instance.cinematic_state(zone, guid, @ended)
      refute_receive {:teleport_to, _}, 1_000
    end
  end

  describe "the script alone" do
    test "a client that never reports the end leaves hold_ms after the start" do
      hold = LevianBayCinematics.hold_ms()
      assert hold > LevianBayEscape.duration_ms()

      {actions, state} = LevianBayCinematics.on_objective_teleport(7, 8999, ctx(nil))
      assert {:timer, {:escaped, 7}, hold, 7} in actions

      {actions, state} = LevianBayCinematics.on_timer({:escaped, 7}, 7, ctx(state))
      assert {:objective_teleport, 7, 8999} in actions
      # The report, come after all, does nothing more.
      assert LevianBayCinematics.on_cinematic_end(7, LevianBayEscape, ctx(state)) == :ok
    end

    test "a client that never reports GC031's end sees the later Artemis Zin when its time is up" do
      hold = LevianBayCinematics.artemis_hold_ms()
      assert hold > length_of(packets(LevianBayElderCube))

      actions = LevianBayCinematics.on_quest_state_change(%{guid: 7}, 8826, 2, 1, ctx(nil))
      assert {:timer, {:later_artemis, 7}, hold, 7} in actions

      show = {:show_to, 7, {:creature_id, @later_artemis}}
      assert LevianBayCinematics.on_timer({:later_artemis, 7}, 7, ctx(nil)) == [show]
      assert show in LevianBayCinematics.on_cinematic_end(7, LevianBayElderCube, ctx(nil))
    end

    test "the station's own teleporter step is not held" do
      assert LevianBayCinematics.on_objective_teleport(7, 9206, ctx(nil)) == :ok
    end
  end

  test "every scene mutes the game and plays its own sound on the player from the start" do
    for {module, sounds} <- [
          {LevianBayStarCommStation, [46_946]},
          {LevianBayElderCube, [24_611, 24_613]},
          {LevianBayEscape, [29_033, 25_127]}
        ] do
      at_start =
        for %{delay: 0} = e <- effects(packets(module), @viewer.guid), do: e.visual_effect_id

      assert [21_853 | sounds] == Enum.reject(at_start, &sky?/1)
    end
  end

  test "each sky ends when the next begins, the last with the scene" do
    for {module, skies} <- [
          {LevianBayStarCommStation, [{46_868, 0}, {46_869, 19_500}]},
          {LevianBayElderCube, [{38_089, 0}, {38_084, 6000}, {38_089, 10_867}, {38_084, 44_367}]}
        ] do
      packets = packets(module)
      shown = for e <- effects(packets, @viewer.guid), sky?(e.visual_effect_id), do: e
      assert skies == Enum.map(shown, &{&1.visual_effect_id, &1.delay})
      assert Enum.all?(shown, & &1.remove_on_camera_end)

      ends = for e <- shown, do: end_of(packets, e)
      assert ends == Enum.map(tl(shown), & &1.delay) ++ [length_of(packets)]
    end
  end

  test "GC031: no voice talks over another, and each text comes with the voice that says it" do
    packets = packets(LevianBayElderCube)
    # The lengths of the client's sound files (ms).
    lengths = %{
      30_495 => 10_165,
      30_491 => 5858,
      30_500 => 2846,
      30_505 => 4584,
      30_493 => 6515,
      30_506 => 3568,
      30_507 => 826
    }

    spoken =
      for %{visual_effect_id: id, delay: from} <- effects(packets, @viewer.guid),
          length = lengths[id],
          do: {id, from, from + length}

    assert length(spoken) == map_size(lengths)

    for [{_, _, ends}, {_, from, _}] <- Enum.chunk_every(spoken, 2, 1, :discard),
        do: assert(from > ends - 100)

    shown =
      for %World.ServerCinematicText{localized_text_id: id, delay: at} when id != 0 <- packets,
          do: {id, at}

    voice_of = %{
      578_473 => 30_495,
      578_474 => 30_495,
      578_475 => 30_495,
      578_476 => 30_491,
      578_477 => 30_500,
      578_478 => 30_505,
      578_479 => 30_493,
      578_480 => 30_506
    }

    assert length(shown) == map_size(voice_of)

    for {text, at} <- shown do
      {_, from, ends} = List.keyfind(spoken, voice_of[text], 0)
      assert at >= from and at < ends, "text #{text}"
    end
  end

  test "the cameras are on the scene's camera model, one after the other" do
    for {module, model, cameras} <- [
          {LevianBayStarCommStation, 70_360, 9},
          {LevianBayElderCube, 40_877, 9},
          {LevianBayEscape, 60_319, 1}
        ] do
      packets = packets(module)
      [rig] = for %{creature2_id: ^model} = a <- actors(packets), do: a.unit_id
      shots = for %World.ServerCinematicCameraAttach{} = a <- packets, do: a

      assert Enum.all?(shots, &(&1.parent_unit_id == rig))
      assert Enum.map(shots, & &1.attach_id) == Enum.to_list(7..(6 + cameras))
      delays = Enum.map(shots, & &1.delay)
      assert hd(delays) == 0
      assert delays == delays |> Enum.uniq() |> Enum.sort()
      assert List.last(delays) < length_of(packets)
    end
  end

  test "every actor of a scene plays the whole of it, at one place" do
    for {module, whole} <- Enum.zip(@scenes, [45_237, 19_480, 11_096]) do
      packets = packets(module)
      actors = actors(packets)
      assert [_] = actors |> Enum.map(& &1.position) |> Enum.uniq()

      for actor <- actors do
        assert [%{visual_effect_id: ^whole, delay: 0}] = effects(packets, actor.unit_id)
        assert {:ok, _} = Store.get_creature_full(actor.creature2_id)
      end
    end
  end

  test "the cube's holder and the ship are the map's own props, with no second copy" do
    assert [%{creature2_id: 30_528, active_prop_id: 2_391_884}] =
             props(packets(LevianBayElderCube))

    refute Enum.any?(actors(packets(LevianBayElderCube)), &(&1.creature2_id == 37_847))
    assert [%{creature2_id: 34_156, active_prop_id: 1_168_901}] = props(packets(LevianBayEscape))
  end

  test "GC030 shows the player's own character at the console, after hiding everyone" do
    seen =
      for %World.ServerCinematicActorVisibility{delay: 0} = v <- packets(LevianBayStarCommStation),
          do: {v.unit_id, v.hide}

    assert seen == [{0, true}, {@viewer.guid, false}]
  end

  defp created?({:server_entity_create, <<unit::little-32, _::bits>>}, guid), do: unit == guid
  defp created?(_packet, _guid), do: false

  defp ctx(state), do: %BezgelorWorld.Script.Context{state: state}

  # The player at the last step of "A Daring Escape" uses the Navigation Controls and says yes.
  defp escape(zone, id) do
    save(id, 5866, 1, [1, 0])
    guid = dominion(zone, id, @hold)
    collect_packets(200)
    [controls | _] = creatures_of(zone, @controls, @hold, 30.0)
    Instance.activate_unit(zone, guid, controls.entity.guid, :cast, 1)

    <<cast_id::little-32, _::binary>> = await_packet(:server_spell_start, 3_000)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert <<7::little-16, 2::little-16, 15_000::little-32, 32::little-16, _::binary>> =
             await_packet(:server_cinematic_notify, 6_000)

    assert quest(id, 5866).state == 2
    guid
  end

  defp dominion(zone, id, position) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [level: 6, faction_id: 166, race: 1],
      health: 10_000
    )
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])

  # (unit and effect ids count up from one build to the next: compare within one build only)
  defp packets(module), do: Cinematic.packets(module.build(@viewer), @viewer)
  defp length_of(packets), do: hd(packets).delay
  defp actors(packets), do: Enum.filter(packets, &is_struct(&1, World.ServerCinematicActorAdd))
  defp props(packets), do: Enum.filter(actors(packets), &(&1.active_prop_id not in [nil, 0]))
  defp sky?(effect), do: effect in [46_868, 46_869, 38_084, 38_089]

  defp effects(packets, unit) do
    for %World.ServerCinematicVisualEffectAdd{unit_id: ^unit} = e <- packets, do: e
  end

  defp end_of(packets, %{visual_effect_unique_id: id}) do
    [at] =
      for %World.ServerCinematicVisualEffectEnd{visual_effect_unique_id: ^id} = e <- packets,
          do: e.delay

    at
  end
end
