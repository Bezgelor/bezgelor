defmodule BezgelorWorld.Zone.CrimsonIsleCinematicsTest do
  @moduledoc """
  Crimson Isle's story (`BezgelorWorld.Scripts.CrimsonIsleCinematics`): the shield generator (GC007), the Dominion
  fleet (GC008), and the transport ship's flight from the Eldan weapon (GC009), after which the player lands in
  Deradune. Before, the steps were done with no cinematic at all. And the arrival (GC011), whose
  camera named a spline that does not exist.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.{
    CrimsonIsleDominionInvasion,
    CrimsonIsleEldanAnnihilator,
    CrimsonIsleOnCreate,
    CrimsonIsleShieldGenerator
  }

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CrimsonIsleCinematics

  @regulator 24_999
  @regulator_at {-7836.315, -942.0623, -372.4393}
  @controls 39_962
  # On the dock, below the controls.
  @dock {-8021.9, -926.6, -1277.7}
  @ship 33_913
  @viewer %{guid: 0x2000_0042, position: {-8261.4, -995.5, -242.4}, faction: 166, race: 13}
  @ended 3

  test "the script is bound to Crimson Isle" do
    assert {CrimsonIsleCinematics, nil} in Registry.lookup(:map, 870)
  end

  describe "in the zone" do
    setup do
      id = 74_100 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 870,
          instance_id: 861_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, CrimsonIsleCinematics, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    for quest <- [5573, 5575] do
      test "the last power regulator of quest #{quest} takes the shield down in GC007, once",
           %{id: id, zone: zone} do
        save(id, unquote(quest), [1, 2, 0])
        guid = dominion(zone, id, @regulator_at)
        [regulator | _] = creatures_of(zone, @regulator, @regulator_at, 10.0)
        refute_packet(:server_cinematic_notify, 300)

        Instance.activate_unit(zone, guid, regulator.entity.guid)

        assert <<7::little-16, 2::little-16, 14_533::little-32, 7::little-16, _::binary>> =
                 await_packet(:server_cinematic_notify, 6_000)

        assert_action(zone, {:cinematic, ^guid, CrimsonIsleShieldGenerator})
        assert state(id, unquote(quest)) == 2

        # Handing it in does not play it again.
        await_packet(:server_cinematic_complete)
        {:ok, _} = Instance.quest_command(zone, guid, {:finish, unquote(quest)})
        refute_packet(:server_cinematic_notify, 500)
      end
    end

    test "the last gun of Tactical Demolitions brings the fleet in GC008", %{id: id, zone: zone} do
      guid = dominion(zone, id, {-7900.0, -930.0, -900.0})
      {:ok, _} = Instance.quest_command(zone, guid, {:add, 5604})
      refute_packet(:server_cinematic_notify, 300)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, 5604})

      assert <<7::little-16, 2::little-16, 15_000::little-32, 8::little-16, _::binary>> =
               await_packet(:server_cinematic_notify, 3_000)

      assert_action(zone, {:cinematic, ^guid, CrimsonIsleDominionInvasion})
    end

    test "the transport ship plays GC009, and sets the player down in Deradune when it ends",
         %{id: id, zone: zone} do
      guid = launch(zone, id)

      # The world's ship is out of this player's view while the scene flies its own.
      assert_action(zone, {:hide_from, ^guid, {:creature_id, @ship}})
      refute_receive {:teleport_to, _}, 1_500

      Instance.cinematic_state(zone, guid, @ended)
      assert_receive {:teleport_to, location}, 3_000
      assert location.world_id == 22
      assert location.world_zone == 484
      assert_action(zone, {:show_to, ^guid, {:creature_id, @ship}})
      refute_receive {:teleport_to, _}, 500
    end

    test "a player who is gone before the scene ends is not moved later", %{id: id, zone: zone} do
      guid = launch(zone, id)
      Instance.remove_entity(zone, guid)
      Instance.cinematic_state(zone, guid, @ended)
      refute_receive {:teleport_to, _}, 1_000
    end

    test "a test command's GC009 moves nobody", %{id: id, zone: zone} do
      guid = dominion(zone, id, @dock)
      :ok = Instance.scripts(zone, {:cinematic, guid, CrimsonIsleEldanAnnihilator})
      await_packet(:server_cinematic_complete)
      Instance.cinematic_state(zone, guid, @ended)
      refute_receive {:teleport_to, _}, 1_000
    end
  end

  describe "the script alone" do
    test "a client that never reports the end leaves hold_ms after the start" do
      hold = CrimsonIsleCinematics.hold_ms()
      assert hold > CrimsonIsleEldanAnnihilator.duration_ms()

      {actions, state} = CrimsonIsleCinematics.on_objective_teleport(7, 8366, ctx(nil))
      assert {:timer, {:launched, 7}, hold, 7} in actions

      {actions, state} = CrimsonIsleCinematics.on_timer({:launched, 7}, 7, ctx(state))
      assert {:objective_teleport, 7, 8366} in actions
      # The report, come after all, does nothing more.
      assert CrimsonIsleCinematics.on_cinematic_end(7, CrimsonIsleEldanAnnihilator, ctx(state)) ==
               :ok
    end

    test "other moves are not held" do
      assert CrimsonIsleCinematics.on_objective_teleport(7, 5201, ctx(nil)) == :ok
    end
  end

  test "every camera is a Spline2 of the client, over by the next cut, at the scene's origin" do
    for {module, end_ms} <- [
          {CrimsonIsleOnCreate, 20_500},
          {CrimsonIsleShieldGenerator, 14_533},
          {CrimsonIsleDominionInvasion, 15_000}
        ] do
      shots = shots(module)
      cuts = Enum.map(tl(shots), &elem(&1, 1)) ++ [end_ms]

      for {{spline, at}, next} <- Enum.zip(shots, cuts) do
        # (GC007's last camera stands still for its last 0.43 s, in the white-out)
        assert (next - at - spline_ms(spline)) in -20..450, "Spline2 #{spline}"
      end
    end

    for module <- [CrimsonIsleOnCreate, CrimsonIsleDominionInvasion] do
      [%{position: {x, y, z}}] = module.build(@viewer).actors
      [{spline, _} | _] = shots(module)
      node = spline |> Store.get_spline_nodes() |> hd()
      assert_in_delta node.position0, x, 0.1
      assert_in_delta node.position1, y, 0.1
      assert_in_delta node.position2, z, 0.1
    end
  end

  test "the arrival shows the player's own character in its last shot" do
    assert %World.ServerCinematicActorVisibility{delay: 13_333, hide: false} =
             CrimsonIsleOnCreate
             |> packets()
             |> Enum.find(
               &match?(%World.ServerCinematicActorVisibility{unit_id: 0x2000_0042}, &1)
             )
  end

  test "the arrival plays on the map's own drill, and adds no second one" do
    assert [%{active_prop_id: 1_622_093, creature2_id: 34_156}] =
             CrimsonIsleOnCreate
             |> packets()
             |> Enum.filter(&is_struct(&1, World.ServerCinematicActorAdd))
  end

  # 36672 is the shield's sky, not a sound: its own test is below.
  test "every scene mutes the game and plays its own music and sounds on the player from the start" do
    for {module, music, sounds} <- [
          {CrimsonIsleOnCreate, 19_968, 22_516},
          {CrimsonIsleShieldGenerator, 22_508, 22_513},
          {CrimsonIsleDominionInvasion, 22_518, 22_517},
          {CrimsonIsleEldanAnnihilator, 23_578, 23_140}
        ] do
      assert [21_853, music, sounds] ==
               for({id, 0} when id != 36_672 <- effects(packets(module), @viewer.guid), do: id)
    end
  end

  test "GC007: the sky without the shield fades in on the player" do
    packets = packets(CrimsonIsleShieldGenerator)

    assert [%{delay: 0, unit_id: unit, remove_on_camera_end: true, visual_effect_unique_id: id}] =
             for(
               %World.ServerCinematicVisualEffectAdd{visual_effect_id: 36_672} = e <- packets,
               do: e
             )

    assert unit == @viewer.guid

    # It has no length of its own: without an end it would hide the shield from every later viewing.
    assert Enum.any?(
             packets,
             &match?(
               %World.ServerCinematicVisualEffectEnd{visual_effect_unique_id: ^id, delay: 14_533},
               &1
             )
           )
  end

  test "GC009: the map's weapon, and no second one, fires from both eyes three times" do
    packets = packets(CrimsonIsleEldanAnnihilator)
    actors = for %World.ServerCinematicActorAdd{} = a <- packets, into: %{}, do: {a.unit_id, a}

    assert [%{active_prop_id: 1_570_958, unit_id: weapon}] =
             for({_, %{creature2_id: 33_901} = a} <- actors, do: a)

    fire = for {id, at} when id in [12_182, 12_184] <- effects(packets, weapon), do: {at, id}

    assert Enum.sort(fire) ==
             for(at <- [11_300, 16_789, 24_032], id <- [12_182, 12_184], do: {at, id})

    beams = for %World.ServerCinematicMissileActorAdd{} = b <- packets, do: b

    assert Enum.sort(Enum.map(beams, &{&1.delay, &1.spell4_client_missile_id})) ==
             for(at <- [11_300, 16_789, 24_032], id <- [3444, 3445], do: {at, id})

    for beam <- beams do
      assert beam.from_unit_id == weapon
      assert %{creature2_id: 53_781} = actors[beam.to_unit_id]
      path = if beam.spell4_client_missile_id == 3444, do: 10_161, else: 10_162

      # The end runs along the client's own path for it, from the start and timed by its nodes.
      assert [%{delay: 0, spline_id: ^path, spline_speed: -1.0}] =
               for(
                 %World.ServerCinematicActorSpline{} = r <- packets,
                 r.unit_id == beam.to_unit_id,
                 do: r
               )

      assert_in_delta spline_ms(path), CrimsonIsleEldanAnnihilator.duration_ms(), 50

      assert [%{delay: off}] =
               for(
                 %World.ServerCinematicMissileActorRemove{} = r <- packets,
                 r.missile_actor_unit_id == beam.missile_actor_unit_id,
                 do: r
               )

      assert off > beam.delay and off <= CrimsonIsleEldanAnnihilator.duration_ms()
    end
  end

  test "GC009: the camera is on the rig by its camera ids, and nine soldiers ride the rig" do
    packets = packets(CrimsonIsleEldanAnnihilator)
    c = Enum.filter(packets, &is_struct(&1, World.ServerCinematicActorAdd))
    rig = Enum.find(c, &(&1.creature2_id == 58_358)).unit_id

    assert [{7, 0}, {8, 7033}, {9, 11_500}, {10, 16_633}] ==
             for(
               %World.ServerCinematicCameraAttach{parent_unit_id: ^rig} = a <- packets,
               do: {a.attach_id, a.delay}
             )

    riders = for %World.ServerCinematicPlatformAdd{platform_unit_id: ^rig} = p <- packets, do: p
    assert length(riders) == 9
    assert riders |> Enum.map(& &1.attachment_id) |> Enum.uniq() |> length() == 9

    soldiers = for %{creature2_id: 34_024, unit_id: u} <- c, do: u
    assert Enum.sort(soldiers) == Enum.sort(Enum.map(riders, & &1.actor_unit_id))
    assert Enum.find(c, &(&1.creature2_id == 33_901)).active_prop_id == 1_570_958
  end

  defp ctx(state), do: %BezgelorWorld.Script.Context{state: state}

  # The player at the last step of "Last Resistance" uses the Ship Controls and says yes.
  defp launch(zone, id) do
    save(id, 5594, [1, 1, 0])
    guid = dominion(zone, id, @dock)
    collect_packets(200)
    [controls | _] = creatures_of(zone, @controls, @dock, 30.0)
    Instance.activate_unit(zone, guid, controls.entity.guid, :cast, 1)

    <<cast_id::little-32, _::binary>> = await_packet(:server_spell_start, 3_000)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)

    assert <<7::little-16, 2::little-16, 25_167::little-32, 9::little-16, _::binary>> =
             await_packet(:server_cinematic_notify, 6_000)

    assert state(id, 5594) == 2
    guid
  end

  defp dominion(zone, id, position) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [level: 5, faction_id: 166],
      health: 10_000
    )
  end

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp packets(module), do: Cinematic.packets(module.build(@viewer), @viewer)

  defp effects(packets, unit) do
    for %World.ServerCinematicVisualEffectAdd{unit_id: ^unit} = e <- packets,
        do: {e.visual_effect_id, e.delay}
  end

  defp shots(module) do
    for %World.ServerCinematicCameraSpline{spline_id: s, delay: d} <- packets(module), do: {s, d}
  end

  defp spline_ms(spline) do
    assert [_ | _] = nodes = Store.get_spline_nodes(spline), "no Spline2 #{spline}"
    node = List.last(nodes)
    round(1000 * (node[:frameTime] || node[:frame_time]))
  end

  defp state(id, quest), do: (MemoryStore.dump(id) |> get_in([:quests, quest]) || %{})[:state]
end
