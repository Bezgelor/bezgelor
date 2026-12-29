defmodule BezgelorWorld.Quest.AllBrokeUpTest do
  @moduledoc """
  "All Broke Up" (Quest2 9958, The Defile; GitHub #3491, report 3874): Gizmo's parts lie on the rocks where the client's
  direction arrow points, the Grapply Hook of the quest tracker (Spell4 79640) brings them down one by one, and Kaffee puts
  Gizmo together.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.AllBrokeUp
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.VisibilityGates

  @moduletag timeout: 300_000

  @quest 9958
  @hook 79_640
  @hook_step 19_003
  @torso 70_247
  @leg 70_248
  @arm 70_249
  @kaffee 70_251
  @gizmo 70_252
  # Under the leg of WorldLocation2 49801, 35 m from it; Gizmo's head lies there.
  @at_head {4346.1, -971.2, -3988.2}
  @first_leg {4382.185, -949.58, -3955.186}
  @at_kaffee {4664.0, -994.4, -4144.0}

  defp zone do
    scripts =
      for {type, id} <- [creature: @kaffee, quest: @quest, spell: @hook],
          {module, args} <- Registry.lookup(type, id),
          do: {type, [id], module, args}

    start_zone(
      world_id: 1061,
      instance_id: 830_000 + System.unique_integer([:positive]),
      scripts: scripts,
      load_timeout: 240_000
    )
  end

  defp player(zone, objectives, position) do
    id = 75_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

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
        position: position,
        character: [level: 50, class: 5, faction_id: 166]
      )

    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    {id, guid}
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])
  defp hooked(id), do: id |> quest() |> Map.fetch!(:objectives) |> Enum.at(2)

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))

  defp unit(zone, guid), do: state(zone).zone_creatures.creatures[guid]

  defp hook(zone, guid, target, cast_id \\ 1),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @hook,
        target_id: target,
        client_cast_id: cast_id
      })

  # The player's records of used units, as if made `ms` earlier.
  defp age_uses({world, instance}, guid, ms) do
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      update_in(state.player_info[guid].quests.quests[@quest].used_units, fn uses ->
        for {objective, key, at} <- uses, do: {objective, key, at - ms}
      end)
    end)
  end

  # The create flags of Gizmo in the ServerEntityCreates of the next `ms`.
  defp gizmo_flags(ms) do
    for {:server_entity_create, data} <- collect_packets(ms),
        %{creature_id: @gizmo, create_flags: flags} <- [SpellPacketDecode.entity_create(data)],
        do: flags
  end

  defp first_leg(zone) do
    [%{entity: %{guid: leg}}] = creatures_of(zone, @leg, @first_leg, 2.0)
    leg
  end

  defp said?(zone, text),
    do: Enum.any?(actions(zone), &match?({_, {:say, _, {:line, ^text}}}, &1))

  test "each part lies on a place of the step's direction, the kinds as the archive saw them" do
    parts = for s <- DesignedSpawns.for_world(1061), s.creature_id in [@torso, @leg, @arm], do: s

    assert Enum.sort(
             for s <- parts,
                 do: {s.creature_id, round(Enum.at(s.position, 0)), round(Enum.at(s.position, 1))}
           ) == [
             {@torso, 4490, -954},
             {@leg, 4323, -957},
             {@leg, 4382, -950},
             {@arm, 4555, -951},
             {@arm, 4581, -968}
           ]

    # (the client would lower them to the ground)
    assert Enum.all?(parts, & &1.keep_height)
    assert parts |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2, 3, 4]
  end

  test "the hook is on the tracker while its step is open" do
    log = fn objectives ->
      QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])
    end

    refute {@hook, @hook_step} in Abilities.wanted(log.([1, 0, 0, 0, 0, 0]))
    assert {@hook, @hook_step} in Abilities.wanted(log.([1, 1, 0, 0, 0, 0]))
    assert {@hook, @hook_step} in Abilities.wanted(log.([1, 1, 4, 0, 0, 0]))
    refute {@hook, @hook_step} in Abilities.wanted(log.([1, 1, 5, 0, 0, 0]))
  end

  test "Gizmo appears with his effect, and only when his gate opens" do
    creature = %{entity: %{creature_id: @gizmo}, spawn_def: %{creature_id: @gizmo}}
    assert VisibilityGates.appearing(creature).spawn_def.birth
    other = %{entity: %{creature_id: @kaffee}, spawn_def: %{creature_id: @kaffee}}
    assert VisibilityGates.appearing(other) == other
  end

  describe "in the world" do
    test "the hook brings a part down, counts it once and leaves it on its rock for others" do
      zone = zone()
      {id, guid} = player(zone, [1, 1, 0, 0, 0, 0], @at_head)
      leg = first_leg(zone)
      home = unit(zone, leg).entity.position
      collect_packets(300)

      pressed = System.system_time(:millisecond)
      hook(zone, guid, leg)

      assert eventually(
               fn -> distance(unit(zone, leg).entity.position, @at_head) < 4.0 end,
               2_000
             ),
             "the leg stayed at #{inspect(unit(zone, leg).entity.position)}"

      # It counts as the leg lands and not before: by the quest's own time of the use, however late this test reads it.
      assert eventually(fn -> hooked(id) == 1 end, 3_000)
      assert {@hook_step, _leg, counted} = List.keyfind(quest(id).used_units, @hook_step, 0)
      assert counted - pressed >= AllBrokeUp.landed_ms()

      assert eventually(fn -> unit(zone, leg).entity.position == home end, 1_000)

      assert eventually(
               fn ->
                 MapSet.member?(state(zone).player_info[guid][:hidden_units] || MapSet.new(), leg)
               end,
               1_000
             )

      # A part they have is not taken twice, ten minutes later neither.
      age_uses(zone, guid, 600_000)
      Process.sleep(5_200)
      hook(zone, guid, leg, 2)
      Process.sleep(1_500)
      assert hooked(id) == 1
      assert script_errors(zone) == []
    end

    test "the five parts, Kaffee and Gizmo" do
      zone = zone()
      {id, guid} = player(zone, [1, 1, 0, 0, 0, 0], @at_head)

      for {creature, {x, y, z} = at} <- [
            {@leg, @first_leg},
            {@leg, {4322.707, -956.896, -4013.478}},
            {@torso, {4490.171, -954.004, -4019.313}},
            {@arm, {4554.593, -951.499, -3992.354}},
            {@arm, {4580.648, -967.965, -4065.719}}
          ],
          reduce: 0 do
        n ->
          [%{entity: %{guid: part}}] = creatures_of(zone, creature, at, 2.0)
          Instance.update_entity_position(zone, guid, {x + 5.0, y - 20.0, z})
          # (the hook's cooldown)
          Process.sleep(if n == 0, do: 300, else: 5_100)
          hook(zone, guid, part, n + 1)
          assert eventually(fn -> hooked(id) == n + 1 end, 4_000)
          n + 1
      end

      collect_packets(200)
      Instance.update_entity_position(zone, guid, @at_kaffee)
      assert eventually(fn -> said?(zone, 679_314) end, 3_000)

      [%{entity: %{guid: kaffee}}] = creatures_of(zone, @kaffee, @at_kaffee, 15.0)
      Instance.entity_interact(zone, guid, kaffee)
      # (the birth sequence, 0x01: he appears with his effect)
      assert gizmo_flags(1_500) == [0x01]
      assert eventually(fn -> said?(zone, 679_005) end, 3_000)
      assert eventually(fn -> quest(id).state == QuestLog.state(:achieved) end, 3_000)

      # Who comes to him later finds him standing there.
      [gizmo] = creatures_of(zone, @gizmo, @at_kaffee, 15.0)

      assert for(
               {:server_entity_create, data} <- BezgelorProtocol.CreatureView.packets_for(gizmo),
               do: SpellPacketDecode.entity_create(data).create_flags
             ) == [0x00]

      assert script_errors(zone) == []
    end
  end

  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
