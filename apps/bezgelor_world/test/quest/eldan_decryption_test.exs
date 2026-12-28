defmodule BezgelorWorld.Quest.EldanDecryptionTest do
  @moduledoc """
  "Eldan Decryption" (5918, Dominion, Deradune; GitHub #1337): the step "Observe the effects of the A37 Augmentor" was a
  kill, and the Augmentor a player had activated did nothing. The scene as a recording of the live game shows it
  (`BezgelorWorld.Scripts.EldanDecryption`; docs/design/designed-values.md, "Eldan Decryption").
  """
  use BezgelorWorld.ScriptCase, async: false

  # The three units of the scene that stand in Leviathan's Rest for everybody, where the captured world data has them.
  defmodule Rest do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_load(_ctx) do
      [
        {:spawn, 26_200, {-5117.381, -977.5352, 40.54421}, tag: :artemis, yaw: 2.393039},
        {:spawn, 26_254, {-5119.936, -977.4528, 40.85015},
         tag: :inactive, yaw: 0.7794687, entity_type: 10},
        {:spawn, 26_446, {-5135.776, -977.4205, 57.3641}, tag: :bones, faction: 541},
        # Two more Augmentors, far from the scene, to be killed and used.
        {:spawn, 26_436, {-4999.0, -977.5, 40.0}, tag: :spare},
        {:spawn, 26_436, {-4998.0, -977.5, 40.0}, tag: :spare}
      ]
    end
  end

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.EldanDecryption

  @quest 5918
  @artemis 26_200
  @inactive 26_254
  @machine 26_436
  @bones 26_446
  @target 26_467

  @start {-5119.936, -977.4528, 40.85015}
  @bone_pile {-5135.776, -977.4205, 57.3641}
  # On the straight way from its start to the bones, 5 m short of them.
  @beside_bones {-5132.31, -977.7, 53.76}
  @beside_start {-5118.0, -977.5, 42.5}
  @far {-5000.0, -977.5, 40.0}

  @off 238_729
  @complete 228_809
  @reanimated 238_731
  @overload 239_047

  @beam 31_948
  @scene "EldanDecryption"

  setup ctx do
    id = 591_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      if ctx[:no_zone],
        do: nil,
        else:
          start_zone(
            scripts: [
              {:map, :all, Rest, nil},
              {:map, :all, EldanDecryption, nil},
              {:creature, @bones, EldanDecryption.Bones, nil}
            ]
          )

    {:ok, id: id, zone: zone}
  end

  test "the Augmentor goes to the bones, raises them and breaks down", %{zone: zone, id: id} do
    guid = at(zone, id, [0, 0, 0])
    hold_timers(zone, script(zone, @scene).id)
    use_inactive(zone, guid)
    assert eventually(fn -> objectives(id) == [1, 0, 0] end, 8_000), inspect(objectives(id))

    # It comes to life where it stood, for this player.
    assert [machine] = await_unit(zone, @machine, @start)
    assert machine.spawn_def.only_for == guid
    assert_action(zone, {:timer, {:scene, ^guid}, 2_000, :off})

    step(zone, guid, :off)
    assert_action(zone, {:say, {:creature_id, @artemis}, {:text_id, @off}})
    assert_action(zone, {:move_to, _, @beside_bones, 7.0})
    assert_action(zone, {:timer, {:scene, ^guid}, 3_450, :beam})
    assert objectives(id) == [1, 0, 0]

    assert eventually(fn -> creatures_of(zone, @machine, @beside_bones, 0.5) != [] end, 4_000)
    collect_packets(0)
    see(zone, @machine, zone_connection(zone, guid))
    step(zone, guid, :beam)
    assert [target] = await_unit(zone, @target, @bone_pile)
    assert target.spawn_def.only_for == guid
    assert_action(zone, {:cast, _, @beam, _})
    await_spell_start(@beam)
    assert eventually(fn -> objectives(id) == [1, 0, 1] end, 2_000), inspect(objectives(id))
    assert_action(zone, {:timer, {:scene, ^guid}, 4_000, :raised})

    step(zone, guid, :raised)
    assert eventually(fn -> objectives(id) == [1, 0, 2] end, 2_000), inspect(objectives(id))
    assert_action(zone, {:say, _, {:text_id, @complete}})
    assert_action(zone, {:timer, {:scene, ^guid}, 2_050, :overload})
    assert state(id) == 1

    step(zone, guid, :overload)
    assert eventually(fn -> state(id) == 2 end, 2_000), inspect(objectives(id))
    assert objectives(id) == [1, 1, 2]

    # Artemis speaks before the machine does.
    said = for {_, {:say, _, {:text_id, text}}} <- actions(zone), do: text
    assert said == [@off, @complete, @reanimated, @overload]

    # Its wreck lies beside the bones; what the beam was aimed at is gone.
    assert eventually(
             fn ->
               match?([%{ai: %{state: :dead}}], creatures_of(zone, @machine, @beside_bones, 1.0))
             end,
             2_000
           )

    assert creatures_of(zone, @target, @bone_pile) == []
    assert script_errors(zone) == []
  end

  # On the clock: from the use to the end of the step, 11.5 s in the recording.
  test "the scene runs by itself", %{zone: zone, id: id} do
    guid = at(zone, id, [0, 0, 0])
    use_inactive(zone, guid)
    assert eventually(fn -> objectives(id) == [1, 0, 0] end, 8_000), inspect(objectives(id))
    from = System.monotonic_time(:millisecond)
    assert eventually(fn -> state(id) == 2 end, 20_000), inspect(objectives(id))
    assert System.monotonic_time(:millisecond) - from >= 11_000
    assert script_errors(zone) == []
  end

  test "neither a kill nor a use of an Augmentor does the step", %{zone: zone, id: id} do
    guid = at(zone, id, [1, 0, 0], @far)

    assert [killed, used] =
             for(unit <- creatures_of(zone, @machine, @far, 5.0), do: unit.entity.guid)

    damage(zone, killed, guid, 10_000_000)
    Instance.activate_unit(zone, guid, used, :cast, 1)
    collect_packets(3_000)
    assert objectives(id) == [1, 0, 0]
    assert state(id) == 1
  end

  test "the bones do not fight, and nobody can hurt them", %{zone: zone, id: id} do
    guid = at(zone, id, [0, 0, 0], @beside_bones)
    [bones] = creatures_of(zone, @bones, @bone_pile, 1.0)
    damage(zone, bones.entity.guid, guid, 50)
    collect_packets(1_500)
    assert [%{ai: %{state: state}} = after_hit] = creatures_of(zone, @bones, @bone_pile, 1.0)
    assert state != :combat
    assert after_hit.entity.health == after_hit.entity.max_health
    assert after_hit.script_flags.untargetable
  end

  test "a player half way sees the scene on coming to the bones", %{zone: zone, id: id} do
    guid = at(zone, id, [1, 0, 1], @far)
    hold_timers(zone, script(zone, @scene).id)
    assert creatures_of(zone, @machine, @start, 1.0) == []

    walk(zone, guid, @beside_start)
    # (not before their client has the bones)
    collect_packets(1_500)
    assert creatures_of(zone, @machine, @start, 1.0) == []
    see(zone, @bones, zone_connection(zone, guid))

    assert [_] = await_unit(zone, @machine, @start)
    # It starts from the beginning: the bones lie there again.
    assert eventually(fn -> objectives(id) == [1, 0, 0] end, 2_000), inspect(objectives(id))
    for step <- [:off, :beam, :raised, :overload], do: step(zone, guid, step)
    assert eventually(fn -> state(id) == 2 end, 2_000), inspect(objectives(id))
  end

  test "who left in the middle of the scene leaves nothing behind", %{zone: zone, id: id} do
    guid = at(zone, id, [0, 0, 0])
    hold_timers(zone, script(zone, @scene).id)
    use_inactive(zone, guid)
    assert [_] = await_unit(zone, @machine, @start)
    step(zone, guid, :off)
    step(zone, guid, :beam)
    assert [_] = await_unit(zone, @target, @bone_pile)
    Instance.remove_entity(zone, guid)
    gone?(zone)
    step(zone, guid, :raised)
    assert objectives(id) == [1, 0, 1]
    refute_said(zone, @complete)
    assert script_errors(zone) == []
  end

  test "a dropped quest ends the scene", %{zone: zone, id: id} do
    guid = at(zone, id, [0, 0, 0])
    hold_timers(zone, script(zone, @scene).id)
    use_inactive(zone, guid)
    assert [_] = await_unit(zone, @machine, @start)
    Instance.quest_abandon(zone, guid, @quest)
    gone?(zone)
    assert_action(zone, {:cancel_timer, {:scene, ^guid}})
    step(zone, guid, :off)
    refute_said(zone, @off)
    assert script_errors(zone) == []
  end

  test "each of two players has a scene of their own", %{zone: zone, id: id} do
    other_id = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(other_id) end)
    one = at(zone, id, [0, 0, 0])
    two = at(zone, other_id, [0, 0, 0])
    hold_timers(zone, script(zone, @scene).id)
    use_inactive(zone, one)
    assert [machine] = await_unit(zone, @machine, @start)
    assert CreatureView.shown_to?(machine, one)
    refute CreatureView.shown_to?(machine, two)

    use_inactive(zone, two)
    assert eventually(fn -> length(creatures_of(zone, @machine, @start, 1.0)) == 2 end, 8_000)
    for step <- [:off, :beam, :raised, :overload], do: step(zone, one, step)
    assert eventually(fn -> state(id) == 2 end, 2_000), inspect(objectives(id))
    assert objectives(other_id) == [1, 0, 0]
    for step <- [:off, :beam, :raised, :overload], do: step(zone, two, step)
    assert eventually(fn -> state(other_id) == 2 end, 2_000), inspect(objectives(other_id))
  end

  @tag :no_zone
  test "the live server binds the script" do
    assert {EldanDecryption, nil} in Registry.lookup(:map, 22)
    assert {EldanDecryption.Bones, nil} in Registry.lookup(:creature, @bones)
    for objective <- [9002, 9003], do: assert(Registry.owned_objective?(objective))
  end

  # The Augmentor of the scene is each player's own (`tools/designed_spawns/generate.py`, `SCRIPT_SPAWNED`).
  @tag :no_zone
  test "no Augmentor stands at the bones for everybody" do
    file =
      Path.join(:code.priv_dir(:bezgelor_data), "data/designed_spawns.json")
      |> File.read!()
      |> Jason.decode!()

    assert [] == for(%{"creature_id" => @machine} = unit <- file["spawns"], do: unit["basis"])
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp at(zone, id, objectives, position \\ @beside_start) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    enter(zone, connection(),
      id: id,
      position: position,
      health: 1_000_000,
      character: [level: 13, faction_id: 166, race: 5]
    )
  end

  # The use as the client does it: the cast, and its two taps answered.
  defp use_inactive(zone, guid) do
    [unit | _] = creatures_of(zone, @inactive, @start, 1.0)

    Instance.activate_unit(
      zone,
      guid,
      unit.entity.guid,
      :cast,
      System.unique_integer([:positive])
    )

    Instance.client_side_interaction(zone, guid, cast_id(zone, guid), 3)
    Instance.client_side_interaction(zone, guid, cast_id(zone, guid), 1)
  end

  defp cast_id(zone, guid) do
    eventually(
      fn ->
        zone
        |> info(guid)
        |> get_in([:caster, Access.key(:pending)])
        |> Map.keys()
        |> List.first()
      end,
      2_000
    )
  end

  defp step(zone, guid, step), do: trigger(zone, @scene, :on_timer, [{:scene, guid}, step])

  defp await_unit(zone, creature_id, near),
    do:
      eventually(
        fn ->
          with [_ | _] = units <- creatures_of(zone, creature_id, near, 1.0),
               do: units,
               else: (_ -> nil)
        end,
        8_000
      )

  defp gone?(zone) do
    for id <- [@machine, @target],
        do: assert(eventually(fn -> creatures_of(zone, id, @bone_pile, 60.0) == [] end, 2_000))
  end

  defp refute_said(zone, text),
    do: refute(Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, ^text}}}, &1)))

  defp walk(zone, guid, to), do: Instance.player_moved(zone, guid, to, {0.0, 0.0, 0.0})

  # The player's client is sent the unit (a real connection notes that itself).
  defp see(zone, creature_id, conn),
    do:
      for(
        unit <- creatures_of(zone, creature_id, @bone_pile, 60.0),
        do: CreatureViewers.add(unit.entity.guid, conn)
      )

  defp zone_connection(zone, guid), do: info(zone, guid).connection

  defp info({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])
  defp state(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :state])
end
