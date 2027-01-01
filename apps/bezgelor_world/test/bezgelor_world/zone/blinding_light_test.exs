defmodule BezgelorWorld.Zone.BlindingLightTest do
  @moduledoc """
  "Blinding Light" (6882, Ellevar; GitHub #2747, report 3301): the cutscene of Calidor's augmentation never
  played, so the Ascendant Calidor was never seen. A retail recording
  (https://www.youtube.com/watch?v=B46Igugjx3c) shows the player use the Exit Teleporter Panel, watch the
  scene, and stand at the panel again with "Leave the Recombination Chamber" to do. Here the panel sent the
  player to Level Two at once; the way out is the Exit Teleporter beside it, which the step lights.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.{Cinematic, Instances}
  alias BezgelorWorld.Cinematic.CalidorsAugmentation
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.BlindingLight
  alias BezgelorWorld.Zone.PortalPads

  @quest 6882
  @panel 33_443
  @panel_at {-3006.3, -1081.7, -2433.9}
  @exit 33_884
  @exit_at {-3019.316, -1080.265, -2440.345}
  @controller 34_156
  @machine_at {-2911.695, -1090.806, -2565.311}
  @viewer %{guid: 0x2000_0042, position: @panel_at, faction: 166, race: 4}

  describe "in the zone" do
    setup do
      id = 73_400 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 22,
          instance_id: 856_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, BlindingLight, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    test "using the panel plays GC065 to that player, once, and moves nobody", %{
      id: id,
      zone: zone
    } do
      guid = join(zone, id, [1, 1, 0, 0])
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      test = self()
      bystander = connection(spawn_link(fn -> forward(test) end))

      enter(zone, bystander,
        id: other,
        position: @panel_at,
        character: [level: 13, faction_id: 166]
      )

      use_panel(zone, guid)

      notify = await_packet(:server_cinematic_notify, 8_000)
      assert <<7::little-16, 2::little-16, 59_967::little-32, 65::little-16, _::binary>> = notify
      assert_action(zone, {:cinematic, ^guid, CalidorsAugmentation})
      assert eventually(fn -> objectives(id) == [1, 1, 1, 0] end, 3_000)
      await_packet(:server_cinematic_complete)

      refute_receive {:teleport_to, _}, 1_500
      refute_received {:bystander, :server_cinematic_notify}

      # The panel stays where it is, as in the recording, and using it again plays nothing.
      refute MapSet.member?(Instance.hidden_units(zone, guid), unit(zone, @panel, @panel_at))
      use_panel(zone, guid)
      refute Enum.any?(collect_packets_for(3_000), &match?({:server_cinematic_notify, _}, &1))
      assert script_errors(zone) == []
    end

    test "a player who comes back with the step done, or whose quest is completed for them, sees no scene",
         %{id: id, zone: zone} do
      guid = join(zone, id, [1, 1, 1, 0])
      refute_packet(:server_cinematic_notify, 1_000)

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      refute_packet(:server_cinematic_notify, 500)

      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      guid = join(zone, other, [1, 1, 0, 0])
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      refute_packet(:server_cinematic_notify, 500)
    end

    # The pad reads the saved step, nothing of the scene: whoever leaves the game while it plays, or closes
    # it, is never stuck in the chamber.
    test "a player who disconnects during the scene finds the pad lit on their return", %{
      id: id,
      zone: zone
    } do
      guid = join(zone, id, [1, 1, 0, 0])
      use_panel(zone, guid)
      await_packet(:server_cinematic_notify, 8_000)
      assert eventually(fn -> Enum.at(objectives(id), 2) == 1 end, 3_000)
      Instance.remove_entity(zone, guid)
      saved = objectives(id)

      guid = join(zone, id, saved)
      refute_packet(:server_cinematic_notify, 500)
      exit_unit = unit(zone, @exit, @exit_at)
      refute MapSet.member?(Instance.hidden_units(zone, guid), exit_unit)

      # A player first seen on a pad does not fire it (arrival and login arm nothing): step on, off and on again.
      walk(zone, guid, [@exit_at, @panel_at, @exit_at])
      assert_receive {:connection_message, {:use_portal, ^exit_unit}}, 3_000
    end

    test "the Exit Teleporter is dark until the panel is used, then takes the player to Level Two",
         %{id: id, zone: zone} do
      guid = join(zone, id, [1, 1, 0, 0])
      exit_unit = unit(zone, @exit, @exit_at)

      walk(zone, guid, [@exit_at, @panel_at])
      refute_receive {:connection_message, {:use_portal, _}}, 500

      use_panel(zone, guid)
      assert eventually(fn -> Enum.at(objectives(id), 2) == 1 end, 5_000)

      walk(zone, guid, [@exit_at])
      assert_receive {:connection_message, {:use_portal, ^exit_unit}}, 3_000
      # "Leave the Recombination Chamber", done at the pad.
      assert eventually(fn -> objectives(id) == [1, 1, 1, 1] end, 3_000)

      {world, instance} = zone

      session = %{
        character_name: "Walker",
        character: %{level: 13, faction_id: 166},
        entity: %{position: @exit_at},
        world_id: world,
        zone_id: world,
        instance_id: instance
      }

      assert {[], _} = Instances.portal_interact(%{session_data: session}, exit_unit)
      assert_receive {:teleport_to, %{world_id: 22, position: landing}}, 1_000
      {:ok, marker} = Store.get_world_location(25_084)
      assert distance(landing, {marker.position0, marker.position1, marker.position2}) < 0.5
    end
  end

  test "only the panel is a switch of the pad" do
    pads = [%{lit: PortalPads.lit_rule(@exit)}]
    assert PortalPads.switch?(pads, @panel)
    refute PortalPads.switch?(pads, @exit)
    refute PortalPads.switch?([%{lit: nil}], @panel)
    # A Combat Training Room pad is lit by a quest, not by a step of one.
    refute PortalPads.switch?([%{lit: PortalPads.lit_rule(71_123)}], @panel)
  end

  describe "the scene" do
    test "is the rig's ten sequences in order, each with its camera" do
      takes = CalidorsAugmentation.takes()

      # VisualEffect rows whose modelSequenceIdTarget00 is ModelSequence 5645 to 5654 (Cinematic_Misc_01 to 10),
      # at priority 100, as the effects of the other cinematics' rigs have it.
      assert Enum.map(takes, &elem(&1, 1)) ==
               [11_096, 11_097, 11_098, 15_318, 15_319, 15_320, 15_321, 15_322, 18_572, 18_190]

      assert Enum.map(takes, &elem(&1, 2)) == Enum.to_list(7..16)

      starts = Enum.map(takes, &elem(&1, 0))
      assert hd(starts) == 0 and starts == Enum.sort(starts)

      attached =
        for %World.ServerCinematicCameraAttach{} = a <- packets(@viewer),
            do: {a.delay, a.attach_id}

      assert attached == for({start, _, camera} <- takes, do: {start, camera})
    end

    test "shows one Calidor at a time, and the camera is on the one it shows" do
      packets = packets(@viewer)
      [human, machine] = for id <- [43_370, 50_782], do: actor_unit(packets, id)

      shown = fn unit, at ->
        packets
        |> Enum.filter(&match?(%World.ServerCinematicActorVisibility{unit_id: ^unit}, &1))
        |> Enum.filter(&(&1.delay <= at))
        |> List.last()
        |> then(&(&1 == nil or not &1.hide))
      end

      for %World.ServerCinematicCameraAttach{} = a <- packets do
        assert shown.(human, a.delay) != shown.(machine, a.delay), "both or neither at #{a.delay}"
        assert shown.(a.parent_unit_id, a.delay), "the camera at #{a.delay} is on a hidden actor"
      end

      assert shown.(human, 0) and shown.(machine, 59_000)
    end

    test "plays the machine on the world's controller unit, shown again after the scene hides the world" do
      controller = 0x1000_0777
      packets = packets(Map.put(@viewer, :visible_creature, fn @controller -> controller end))

      effects =
        for %World.ServerCinematicVisualEffectAdd{unit_id: ^controller} = e <- packets,
            do: {e.delay, e.visual_effect_id}

      assert effects ==
               for({start, effect, _} <- CalidorsAugmentation.takes(), do: {start, effect})

      assert Enum.any?(packets, &match?(%{unit_id: ^controller, hide: false}, &1))

      refute Enum.any?(
               packets,
               &match?(%World.ServerCinematicActorAdd{creature2_id: @controller}, &1)
             )

      # With none in view an actor is bound to the map's prop.
      assert [%{active_prop_id: 2_643_522}] =
               for(
                 %World.ServerCinematicActorAdd{creature2_id: @controller} = a <- packets(@viewer),
                 do: a
               )
    end

    test "says Calidor's five lines, one after the other, inside the scene" do
      texts =
        for %World.ServerCinematicText{} = t <- packets(@viewer),
            do: {t.delay, t.localized_text_id}

      assert Enum.map(Enum.take_every(texts, 2), &elem(&1, 1)) == Enum.to_list(578_518..578_522)
      delays = Enum.map(texts, &elem(&1, 0))
      assert delays == Enum.sort(delays) and List.last(delays) < 59_967
    end
  end

  test "the captured controller unit is in view of the panel, bound to the machine" do
    zone = start_zone(world_id: 22, instance_id: 857_000 + System.unique_integer([:positive]))
    assert [controller | _] = creatures_of(zone, @controller, @machine_at, 5.0)
    assert distance(controller.entity.position, @panel_at) < 200.0
    assert controller.spawn_def.active_prop_id == 2_643_522
  end

  # -- helpers ----------------------------------------------------------------------------

  defp join(zone, id, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @panel_at,
        character: [level: 13, faction_id: 166],
        health: 100_000
      )

    collect_packets(300)
    guid
  end

  # ClientActivateUnitCast, its yes/no prompt (if any) answered yes.
  defp use_panel(zone, guid) do
    Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at), :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :no_spell
    end
  end

  defp walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  defp unit(zone, creature_id, at) do
    assert [creature | _] = creatures_of(zone, creature_id, at, 10.0)
    creature.entity.guid
  end

  defp forward(test) do
    receive do
      {:sent, opcode, _data, _verdict} -> send(test, {:bystander, opcode})
      _ -> :ok
    end

    forward(test)
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) || []

  defp packets(viewer), do: viewer |> CalidorsAugmentation.build() |> Cinematic.packets(viewer)

  defp actor_unit(packets, creature_id) do
    [unit] =
      for %World.ServerCinematicActorAdd{creature2_id: ^creature_id, unit_id: u} <- packets, do: u

    unit
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
