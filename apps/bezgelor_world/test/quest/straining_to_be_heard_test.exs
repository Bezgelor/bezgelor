defmodule BezgelorWorld.Quest.StrainingToBeHeardTest do
  @moduledoc """
  "Straining to be Heard" (8872 Exile, 8873 Dominion; issue #2347) in Exo-Lab X39, world 2189, on the real data.

  Before, the world was empty: the quest's last step, "Explore Exo-Lab X39", was done by arriving, and nothing in it
  let the player out.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.TheStrain

  @world 2189
  @event 448
  @arrival 38_927
  @drusera 49_290
  @avatar 50_086
  @console 50_288
  # The sterilizer's flame.
  @flame 47_275
  # {quest, faction, "Explore Exo-Lab X39"}
  @sides [{8872, 167, 15_945}, {8873, 166, 15_942}]

  setup do
    id = 84_000 + System.unique_integer([:positive])
    for n <- 0..2, do: MemoryStore.reset(id + n)
    on_exit(fn -> for n <- 0..2, do: MemoryStore.reset(id + n) end)
    {:ok, id: id}
  end

  defp place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp hold(id, quest, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && {&1.state, &1.objectives}))

  defp lab,
    do:
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:solo, 1}},
        scripts:
          [{:map, [@world], TheStrain, nil}] ++
            for(
              {module, args} <- Registry.lookup(:spell, @flame),
              do: {:spell, [@flame], module, args}
            )
      )

  defp come_in(zone, id, faction, at \\ nil),
    do:
      enter(zone, connection(),
        id: id,
        position: at || place(@arrival),
        character: [level: 30, faction_id: faction],
        health: 100_000
      )

  defp active(zone) do
    case public_events(zone)[@event] do
      nil -> []
      event -> for %{status: :active, id: o} <- event.objective_states, do: o
    end
  end

  test "the player is seen in the scene at the door, as in the recording" do
    scene = BezgelorWorld.Cinematic.ExoLabX39Ravager.build(%{guid: 7})
    assert Enum.any?(scene.keyframes, &match?(%{unit_id: 7, hide: false}, &1))
  end

  test "her lines in the scene are said by the scene's own figure of her, whose bubble the viewer sees" do
    alias BezgelorWorld.Cinematic.ExoLabX39Ravager

    assert %{creature_id: @drusera} =
             Enum.find(
               ExoLabX39Ravager.build(%{guid: 7}).actors,
               &(&1.unit_id == ExoLabX39Ravager.drusera_id(7))
             )

    line =
      BezgelorWorld.Scripts.OpeningDoors.Lines.spoken(
        ExoLabX39Ravager.drusera_id(7),
        445_247,
        449_309
      )

    assert line.unit_id == ExoLabX39Ravager.drusera_id(7)
    assert line.from_name == "Drusera"
    refute line.text =~ "$("
  end

  test "the scene's Ravager is down until after the cut, and out of the light before he roars" do
    alias BezgelorWorld.Cinematic.ExoLabX39Ravager

    ravager = Enum.find(ExoLabX39Ravager.build(%{guid: 7}).actors, &(&1.creature_id == 49_391))
    [down, light, roar] = ravager.visuals
    # (the light is the one he lies in in the hall)
    assert light.visual_effect_id in ExoLabX39Ravager.held_down()
    assert {down.delay, light.delay} == {0, 0}
    assert ExoLabX39Ravager.cut_ms() < down.duration
    assert light.duration <= roar.delay
    assert roar.delay < ExoLabX39Ravager.duration_ms()
  end

  test "no line of the lab prints a token in the chat, however it is spelt" do
    texts =
      for {_scene, beats} <- TheStrain.scenes(),
          {_ms, {:say, _who, text}} <- beats,
          uniq: true,
          do: text

    # (453329 writes `$(Self.visual=131)`)
    assert 453_329 in texts

    for text <- [454_698, 454_681 | texts] do
      {:ok, line} = BezgelorData.get_text(text)
      refute BezgelorWorld.Scripts.OpeningDoors.Lines.plain(line, "Aria") =~ "$(", "text #{text}"
    end
  end

  test "Drusera goes into the second room also for a player who ran ahead of her first words there" do
    assert [{1, {:go, :drusera, 39_770}} | _] = TheStrain.scenes().no_cube
  end

  # The first run has used up the eggs, the field and the Ravager and opened the doors; the next one needs them.
  test "a second run in the same instance has its own Ravager and eggs, and ends for the Dominion too",
       %{id: id} do
    zone = lab()
    hold(id, 8872, [1, 1, 0])
    first = come_in(zone, id, 167)
    whole(zone, first)
    assert eventually(fn -> match?({2, [1, 1, 1]}, progress(id, 8872)) end, 5_000)
    assert eventually(fn -> run(zone).step == nil end, 3_000)

    hold(id + 1, 8873, [1, 1, 0])
    second = come_in(zone, id + 1, 166)
    assert eventually(fn -> active(zone) == [1898] end, 5_000)

    alive = fn creature ->
      Enum.count(creatures_of(zone, creature, place(39_706), 500.0), &(&1.ai.state != :dead))
    end

    assert {alive.(49_391), alive.(49_239), alive.(49_652)} == {1, 10, 1}
    assert {alive.(59_357), alive.(49_651)} == {1, 1}
    assert open_doors(zone) == [{50_754, 3}]

    whole(zone, second)
    assert eventually(fn -> match?({2, [1, 1, 1]}, progress(id + 1, 8873)) end, 5_000)
    assert script_errors(zone) == []
  end

  test "Drusera heals who is badly hurt in a fight by her side, and not again at once", %{id: id} do
    zone = lab()
    hold(id, 8872, [1, 1, 0])
    guid = come_in(zone, id, 167, place(39_297))
    assert eventually(fn -> active(zone) == [1898] end, 5_000)
    trigger(zone, "TheStrain", :on_timer, [:scene, {0, [{0, {:pack, [49_082]}}]}])
    assert eventually(fn -> creatures_of(zone, 49_082, place(39_297), 12.0) != [] end, 2_000)
    [%{entity: foe}] = creatures_of(zone, 49_082, place(39_297), 12.0)
    Instance.damage_creature(zone, foe.guid, guid, 1)
    collect_packets_for(500)
    assert heals(0) == 0
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: div(&1.max_health, 5)})
    assert heals(4_000) == 1
  end

  # How often her heal (Spell4 47532) starts within `ms`.
  defp heals(ms) do
    Enum.count(collect_packets_for(ms), fn
      {:server_spell_start, data} ->
        {:ok, _cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        match?({:ok, 47_532, _}, PacketReader.read_bits(r, 18))

      _ ->
        false
    end)
  end

  # A run by its steps: only the eggs, the Ravager and the way out are played.
  defp whole(zone, guid) do
    for step <-
          [
            1898,
            2485,
            2110,
            2111,
            1899,
            2105,
            1961,
            1901,
            1902,
            1904,
            1958,
            1903,
            2081,
            2114,
            2080,
            1905
          ] ++
            [1906, 1959, 1907, 2102, 1908, 1909, 1910, 1911] do
      assert eventually(fn -> main(zone) == step end, 3_000), "stopped before #{step}"

      case step do
        1902 ->
          for c <- creatures_of(zone, 49_239, place(39_705), 120.0),
              do: kill(zone, c.entity.guid, guid)

        1911 ->
          for c <- creatures_of(zone, 49_391, place(39_706), 40.0),
              do: kill(zone, c.entity.guid, guid)

        1908 ->
          console(zone, guid, 49_274, 39_778)

        1958 ->
          trigger(zone, "TheStrain", :on_interaction_answer, [guid, 48_509, :succeeded])

        _ ->
          advance(zone, step)
      end
    end

    assert eventually(fn -> main(zone) == 1912 end, 3_000)
    move(zone, guid, @arrival)
  end

  test "each screen of the map has the unit that lets the client colour it by the run's step" do
    zone = lab()
    counts = for id <- 56_617..56_620, do: length(creatures_of(zone, id, place(39_706), 500.0))
    assert Enum.sum(counts) == 43
    refute 0 in counts
  end

  test "every line and place of the scenes is the client's own" do
    for {_scene, beats} <- TheStrain.scenes(), {_ms, beat} <- beats do
      case beat do
        {:say, _who, text} ->
          assert {:ok, _} = BezgelorData.get_text(text)

        {move, _who, at} when move in [:go, :come] ->
          assert {:ok, %{worldId: @world}} = Store.get_world_location(at)

        _ ->
          :ok
      end
    end
  end

  for {quest, faction, explore} <- @sides do
    test "quest #{quest}: arriving starts the run and does not explore the lab", %{id: id} do
      assert Registry.owned_objective?(unquote(explore))
      zone = lab()
      hold(id, unquote(quest), [1, 1, 0])
      come_in(zone, id, unquote(faction))

      assert eventually(fn -> active(zone) == [1898] end, 5_000)
      collect_packets_for(1_500)
      assert progress(id, unquote(quest)) == {1, [1, 1, 0]}
      assert [%{entity: drusera}] = creatures_of(zone, @drusera, place(39_297), 3.0)
      assert drusera.position |> Context.distance(place(39_297)) < 1.0
      assert script_errors(zone) == []
    end
  end

  # Players finished the quest on arrival in earlier builds: some are still inside, or come in again (report 4246).
  test "who has the quest done already starts no run and leaves by the pod, from the hall and from the arrival",
       %{id: id} do
    for {{quest, faction, _objective}, n} <- Enum.with_index(@sides),
        at <- [{-2.3, -0.3, 137.8}, place(@arrival)] do
      zone = lab()
      hold(id + n, quest, [1, 1, 1], 2)
      guid = come_in(zone, id + n, faction, at)
      collect_packets_for(700)
      assert public_events(zone)[@event] == nil
      assert creatures_of(zone, @drusera, place(39_297), 300.0) == []
      refute_received {:connection_message, {:run, _, _, _}}

      # (the player's own steps, as the client reports them; who stands on the pod has to step off it first)
      Instance.player_moved(zone, guid, {-3.6, 0.0, 145.0}, {0.0, 0.0, 0.0})
      collect_packets_for(200)
      Instance.player_moved(zone, guid, place(@arrival), {0.0, 0.0, 0.0})
      assert_receive {:connection_message, {:run, _, _, leave}}, 2_000
      assert is_function(leave, 1)
      assert progress(id + n, quest) == {2, [1, 1, 1]}
      assert script_errors(zone) == []
    end
  end

  # The place of entry is saved at the door; where it is missing, or lies in an instance, the quest's own portal is it.
  test "the way out leads to the portal of the player's side when no place of entry is known" do
    portals = %{
      167 => {51, {3958.727, -817.664, -2663.232}},
      166 => {22, {-3682.161, -851.298, -1047.326}}
    }

    inside = %{
      world_id: @world,
      zone_id: 2661,
      position: {-2.3, -0.3, 137.8},
      rotation: {0.0, 0.0, 0.0}
    }

    for {faction, {world, position}} <- portals, saved <- [nil, inside] do
      session = %{
        character_id: -1,
        world_id: @world,
        instance_return: saved,
        character: %{faction_id: faction}
      }

      assert %{world_id: ^world, position: ^position} =
               BezgelorWorld.Instances.exit_location(session)
    end

    kept = %{world_id: 22, zone_id: 0, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}}

    session = %{
      character_id: -1,
      world_id: @world,
      instance_return: kept,
      character: %{faction_id: 167}
    }

    assert BezgelorWorld.Instances.exit_location(session) == kept
  end

  test "the talk, the console and the Caretaker lead to the sterilizer", %{id: id} do
    zone = lab()
    hold(id, 8872, [1, 1, 0])
    guid = come_in(zone, id, 167, place(39_297))
    assert eventually(fn -> active(zone) == [1898] end, 5_000)

    # (the scenes' own pace is a minute: their timers are held and `rush` plays them)
    hold_timers(zone, script(zone, "TheStrain").id)
    [%{entity: drusera}] = creatures_of(zone, @drusera, place(39_297), 3.0)
    Instance.entity_interact(zone, guid, drusera.guid)
    assert eventually(fn -> active(zone) == [2485] end, 3_000)
    rush(zone, :listen)
    assert eventually(fn -> active(zone) == [2110] end, 3_000)

    [%{entity: console}] = creatures_of(zone, @console, place(40_143), 5.0)
    Instance.activate_unit(zone, guid, console.guid, :cast, 1)
    assert eventually(fn -> active(zone) == [2111] end, 3_000)
    rush(zone, :denied)
    assert eventually(fn -> creatures_of(zone, @avatar, place(39_802), 3.0) != [] end, 3_000)
    assert eventually(fn -> active(zone) == [1899] end, 3_000)

    # The event tells of a step again when its count changes: its scene is played once all the same, by one set of units.
    # What they say stands in the chat, without the token that names the speaker's gesture.
    said = for {:server_chat, data} <- collect_packets_for(1_500), do: data
    assert length(said) >= 6
    assert said -- Enum.uniq(said) == []

    refute Enum.any?(
             said,
             &(:binary.match(&1, :unicode.characters_to_binary("$(", :utf8, {:utf16, :little})) !=
                 :nomatch)
           )

    assert [_] = creatures_of(zone, 56_419, place(39_297), 60.0)
    assert script_errors(zone) == []
  end

  # The steps after the sterilizer. The talk before it takes its time (the test above); here the scene's end is told.
  test "the whole run: walls burn, eggs and waves die, and the pod lets the player out with the lab explored",
       %{id: id} do
    zone = lab()
    hold(id, 8872, [1, 1, 0])
    guid = come_in(zone, id, 167, place(40_143))
    assert eventually(fn -> active(zone) == [1898] end, 5_000)
    for step <- [1898, 2485, 2110, 2111], do: advance(zone, step)
    # The device is picked up from its rack (a cast of 2 s).
    assert eventually(fn -> main(zone) == 1899 end, 3_000)
    console(zone, guid, 49_278, 39_514)
    assert eventually(fn -> Enum.sort(active(zone)) == [1913, 2105] end, 3_000)

    # The laser wall holds while the Caretaker protests.
    flame(zone, :wall)
    assert 2105 in active(zone)
    move(zone, guid, 39_297)
    assert eventually(fn -> :protest in run(zone).met end, 3_000)
    assert eventually(fn -> creatures_of(zone, @avatar, place(39_802), 400.0) == [] end, 12_000)

    # (by the spell itself: its cone reaches 15 m, and a player who is placed looks along -z, at the wall)
    Instance.update_entity_position(zone, guid, {-3.6, -0.3, 123.0})

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @flame,
      target_id: guid,
      client_cast_id: 9
    })

    assert eventually(fn -> main(zone) == 1961 end, 6_000)
    assert creatures_of(zone, 56_419, place(39_297), 60.0) == []

    flame(zone, :growth)
    assert eventually(fn -> main(zone) == 1901 end, 3_000)
    move(zone, guid, 39_734)
    assert eventually(fn -> main(zone) == 1902 end, 3_000)

    # Ten eggs, one of them round the datacube: only that one's end opens the next step.
    eggs = for c <- creatures_of(zone, 49_239, place(39_705), 120.0), do: c.entity.guid
    assert length(eggs) == 10
    hidden = run(zone).egg
    assert hidden in eggs
    assert open_doors(zone) == [{50_754, 4}]
    [other | _] = eggs -- [hidden]
    kill(zone, other, guid)
    collect_packets_for(500)
    assert main(zone) == 1902
    kill(zone, hidden, guid)
    assert eventually(fn -> main(zone) == 1904 end, 3_000)
    # A player who has not read it is shown the cube with the lore, and only that.
    cube = seen(zone, guid, 49_599)
    assert cube != nil
    assert seen(zone, guid, 49_525) == nil
    # So is one who comes in when both stand already.
    late = come_in(zone, id + 1, 167)
    assert eventually(fn -> seen(zone, late, 49_525) == nil end, 2_000)
    assert seen(zone, late, 49_599) != nil
    use_unit(zone, guid, cube, at(zone, cube, 49_599))
    assert eventually(fn -> main(zone) == 1958 end, 3_000)

    # The console's memory game opens the other wing, won or lost.
    trigger(zone, "TheStrain", :on_interaction_answer, [guid, 48_509, :failed])
    assert eventually(fn -> main(zone) == 1903 end, 3_000)
    assert open_doors(zone) == [{50_081, 2}, {50_754, 4}]
    move(zone, guid, 40_084)
    assert eventually(fn -> main(zone) == 2081 end, 3_000)
    move(zone, guid, 39_735)
    assert eventually(fn -> main(zone) == 2114 end, 3_000)
    move(zone, guid, 39_770)
    assert eventually(fn -> main(zone) == 2080 end, 3_000)
    assert script_errors(zone) == []

    # She is asked about the cube, and the five waves come, each when the one before is dead.
    advance(zone, 2080)
    assert eventually(fn -> main(zone) == 1905 end, 3_000)

    # (The player only stands there, and the waves together would kill them.)
    for {kinds, n} <- Enum.with_index(TheStrain.waves(), 1) do
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
      if n == 1, do: trigger(zone, "TheStrain", :on_timer, [:wave, nil])

      assert eventually(
               fn -> run(zone).wave == n and length(wave(zone)) == length(kinds) end,
               12_000
             )

      assert Enum.sort(for(c <- wave(zone), do: c.entity.creature_id)) == Enum.sort(kinds)
      for c <- wave(zone), do: kill(zone, c.entity.guid, guid)
    end

    assert eventually(fn -> main(zone) == 1906 end, 5_000)
    cube = seen(zone, guid, 59_356)
    use_unit(zone, guid, cube, at(zone, cube, 59_356))
    assert eventually(fn -> main(zone) == 1959 end, 3_000)

    console(zone, guid, 49_273, 39_776)
    assert eventually(fn -> main(zone) == 1907 end, 3_000)
    move(zone, guid, 40_084)
    assert eventually(fn -> main(zone) == 2102 end, 3_000)
    move(zone, guid, 39_793)
    assert eventually(fn -> main(zone) == 1908 end, 3_000)

    # The field goes down; the Ravager is held until Drusera is gone.
    console(zone, guid, 49_274, 39_778)
    assert eventually(fn -> main(zone) == 1909 end, 3_000)
    assert creatures_of(zone, 49_652, place(39_706), 60.0) == []
    # He goes down in the blue light, and stays there: a list of lasting effects, not a scene's.
    [%{entity: %{guid: held}}] = creatures_of(zone, 49_391, place(39_706), 40.0)

    assert_receive {:sent, :server_spell_visual_list_add,
                    <<2::little-32, _id::little-32, ^held::little-32, _::binary>>, _},
                   3_000

    cube = seen(zone, guid, 59_357)
    use_unit(zone, guid, cube, at(zone, cube, 59_357))
    assert eventually(fn -> main(zone) == 1910 end, 3_000)
    [%{entity: ravager}] = creatures_of(zone, 49_391, place(39_706), 40.0)
    assert {:error, :invulnerable} = kill(zone, ravager.guid, guid)

    # At the way out she is found; the scene ends the step.
    move(zone, guid, 39_707)
    refute ravager.guid in Instance.hidden_units(zone, guid)
    assert eventually(fn -> :found in run(zone).met end, 3_000)
    # The scene has its own Ravager: the hall's is out of the picture until it is over.
    assert eventually(fn -> ravager.guid in Instance.hidden_units(zone, guid) end, 3_000)
    advance(zone, 1910)
    assert eventually(fn -> main(zone) == 1911 end, 3_000)
    assert eventually(fn -> ravager.guid not in Instance.hidden_units(zone, guid) end, 3_000)
    assert creatures_of(zone, @drusera, place(39_706), 400.0) == []

    creepers = fn ->
      for c <- creatures_of(zone, 49_082, {-30.0, -0.3, 133.0}, 15.0), do: c.entity.guid
    end

    before = creepers.()
    assert {:ok, :killed, _} = kill(zone, ravager.guid, guid)
    assert eventually(fn -> main(zone) == 1912 end, 3_000)

    # The way out is no longer empty, and the hall's two pods still show their specimens in turn.
    assert length(creepers.() -- before) == 4

    assert length(
             for id <- [50_204, 50_205, 50_206],
                 c <- creatures_of(zone, id, place(39_706), 300.0),
                 do: c
           ) == 2

    # Out by the pod: the lab is explored, and only now.
    assert progress(id, 8872) == {1, [1, 1, 0]}
    move(zone, guid, @arrival)
    assert eventually(fn -> match?({2, [1, 1, 1]}, progress(id, 8872)) end, 5_000)
    assert script_errors(zone) == []
  end

  defp wave(zone) do
    kinds = TheStrain.waves() |> List.flatten() |> Enum.uniq()
    for id <- kinds, c <- creatures_of(zone, id, place(39_770), 45.0), c.entity.health > 0, do: c
  end

  defp at(zone, guid, creature),
    do:
      Enum.find_value(
        creatures_of(zone, creature, place(39_706), 400.0),
        &(&1.entity.guid == guid && &1.entity.position)
      )

  defp use_unit(zone, guid, unit, at) do
    Instance.update_entity_position(zone, guid, at)
    Instance.activate_unit(zone, guid, unit, :cast, 1)
  end

  # The irises that stand open, by creature.
  defp open_doors(zone) do
    for id <- [50_081, 50_754],
        n = Enum.count(creatures_of(zone, id, place(39_706), 500.0), &(&1[:door_open] == true)),
        n > 0,
        do: {id, n}
  end

  defp console(zone, guid, creature, marker) do
    move(zone, guid, marker)
    [%{entity: unit} | _] = creatures_of(zone, creature, place(marker), 6.0)
    Instance.activate_unit(zone, guid, unit.guid, :cast, 1)
  end

  defp kill(zone, unit, guid), do: Instance.damage_creature(zone, unit, guid, 1_000_000)

  defp seen(zone, guid, creature) do
    Enum.find_value(creatures_of(zone, creature, place(39_706), 400.0), fn c ->
      if not MapSet.member?(Instance.hidden_units(zone, guid), c.entity.guid), do: c.entity.guid
    end)
  end

  defp run(zone), do: script_state(zone, "TheStrain")
  defp main(zone), do: zone |> active() |> List.delete(1913) |> List.first()

  # What is left of a scene after its first second, at once (in place of its own timer, which may still hold the first line).
  defp rush(zone, scene) do
    beats = for {ms, beat} <- Map.fetch!(TheStrain.scenes(), scene), ms >= 1_000, do: {0, beat}
    trigger(zone, "TheStrain", :on_timer, [:scene, {0, beats}])
  end

  defp advance(zone, step),
    do: trigger(zone, "TheStrain", :on_timer, [:scene, {0, [{0, {:done, step}}]}])

  defp move(zone, guid, marker) do
    Instance.update_entity_position(zone, guid, place(marker))
  end

  # The flame reaches what stands under `tag`.
  defp flame(zone, _tag) do
    targets =
      for id <- [49_466], c <- creatures_of(zone, id, place(39_297), 120.0), do: c.entity.guid

    trigger(zone, "TheStrain", :on_signal, [:flame, targets])
  end
end
