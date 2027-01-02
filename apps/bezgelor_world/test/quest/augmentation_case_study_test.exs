defmodule BezgelorWorld.Quest.AugmentationCaseStudyTest do
  @moduledoc """
  Augmentation Case Study (7635, Algoroc, GitHub #4361, report 4806): Belle's Recording Consoles did their steps, and Bolt,
  whom they summon, never came.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.AugmentationCaseStudy
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, VisibilityGates}

  @moduletag timeout: 300_000

  @quest 7635
  # console => {its step (index), Bolt, where the player stands}
  @cages %{
    37_594 => {1, 37_542, {4531.0, -1099.6, -4125.0}},
    37_596 => {3, 37_543, {4499.0, -1097.5, -4257.0}},
    37_598 => {5, 37_544, {4698.5, -1078.3, -4294.0}}
  }
  # The cages' middles, {x, z}.
  @middles %{
    37_594 => {4534.1, -4136.1},
    37_596 => {4507.0, -4266.8},
    37_598 => {4710.2, -4297.2}
  }

  @script "AugmentationCaseStudy"
  # The steps as the script orders them, ms after the bar's end: about 0.4 s before the recordings show the lines and the light.
  # Delta's second :dark and the three :leave are ours (docs/design/designed-values.md).
  @scene %{
    37_594 => [
      {400, :fly},
      {1_600, :scan},
      {2_600, {:line, 347_220}},
      {9_400, :dark},
      {9_700, :fly},
      {14_300, :fly},
      {20_150, {:line, 347_183}},
      {20_200, :scan},
      {25_800, :dark},
      {28_800, :leave}
    ],
    37_596 => [
      {400, :fly},
      {3_700, {:line, 347_242}},
      {4_200, :scan},
      {9_400, {:line, 347_246}},
      {15_200, :dark},
      {15_500, :fly},
      {17_100, :leave}
    ],
    37_598 => [
      {300, :fly},
      {700, {:line, 347_273}},
      {1_100, :scan},
      {6_900, {:line, 347_275}},
      {12_000, :dark},
      {12_300, :fly},
      {18_100, {:line, 347_272}},
      {18_400, :scan},
      {23_900, :dark},
      {26_900, :leave}
    ]
  }

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    :ok
  end

  defp zone do
    map =
      for {AugmentationCaseStudy, args} <- Registry.lookup(:map, 51),
          do: {:map, [51], AugmentationCaseStudy, args}

    assert length(map) == 1

    start_zone(
      world_id: 51,
      instance_id: 840_000 + System.unique_integer([:positive]),
      scripts: map,
      load_timeout: 240_000
    )
  end

  defp player(zone, console) do
    {step, _bolt, at} = @cages[console]
    id = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    objectives = for i <- 0..5, do: if(i < step, do: 1, else: 0)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 8,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 15, faction_id: 167, world_zone_id: 786]
      )

    {id, guid}
  end

  defp steps(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp summon(zone, guid, console) do
    {_, _, at} = @cages[console]
    [%{entity: %{guid: unit}} | _] = creatures_of(zone, console, at, 10.0)
    Instance.activate_unit(zone, guid, unit, :cast, 1)
  end

  defp bolts(zone, console) do
    {_, bolt, at} = @cages[console]
    creatures_of(zone, bolt, at, 60.0)
  end

  # The scene's timers of `player` at `console`, as the script asked for them.
  defp timers(zone, player, console),
    do:
      for(
        {@script, {:timer, {:bolt, ^player, ^console, ms}, ms, step}} <- actions(zone),
        do: {ms, step}
      )

  defp kind({:fly, _, _}), do: :fly
  defp kind(step), do: step

  # The SetState values of a unit's ServerEntityCommands in `packets`. It is the first command (24), or the second behind a
  # SetMode, which goes first for a unit that was tilted.
  defp states(packets, guid) do
    for {:server_entity_command, data} <- packets,
        {:ok, ^guid, r} <- [PacketReader.read_uint32(PacketReader.new(data))],
        {:ok, _time, r} = PacketReader.read_uint32(r),
        {:ok, _flags_and_count, r} = PacketReader.read_bits(r, 7),
        {first, r} = command(r),
        {24, state} <- [first, r |> command() |> elem(0)],
        do: state
  end

  defp command(r) do
    {:ok, type, r} = PacketReader.read_bits(r, 5)
    {:ok, value, r} = PacketReader.read_uint32(r)
    {{type, value}, r}
  end

  test "each console brings its Bolt, whose scene is the recordings', and its step is done" do
    zone = zone()
    hold_timers(zone, script(zone, @script).id, 0)

    for {console, {step, _, _}} <- @cages do
      {id, guid} = player(zone, console)
      assert bolts(zone, console) == []
      summon(zone, guid, console)
      assert eventually(fn -> bolts(zone, console) != [] end, 5_000), "no Bolt at #{console}"
      assert eventually(fn -> Enum.at(steps(id), step) == 1 end, 5_000)
      assert PlayerQuests.kept_when_used?(console)
      assert [bolt] = bolts(zone, console)
      refute Unit.attackable?(Unit.from_creature(bolt))
      assert Creatures.refusal(bolt) == :invulnerable

      scene = timers(zone, guid, console)
      assert for({ms, step} <- scene, do: {ms, kind(step)}) == @scene[console]

      # A second press while he is there brings no other.
      trigger(zone, @script, :on_activate, [%{guid: guid}, %{creature_id: console}, :activate])
      assert [_] = bolts(zone, console)
      assert timers(zone, guid, console) == scene

      for {ms, step} <- scene do
        packets_so_far(zone, guid)
        before = length(actions(zone))
        trigger(zone, @script, :on_timer, [{:bolt, guid, console, ms}, step])
        done = for {@script, action} <- Enum.drop(actions(zone), before), do: action

        case kind(step) do
          # At the heights given: Move (2) without the ground bit (0x100), with which the client can lower him towards the terrain.
          :fly ->
            assert [2 | _] = states(packets_so_far(zone, guid), bolt.entity.guid)
            # He is there before he scans.
            assert [{:pose, _, samples, :off_ground}] = done

            next_scan =
              Enum.find_value(scene, fn {at, step} -> if step == :scan and at > ms, do: at end)

            assert ms + elem(List.last(samples), 0) < (next_scan || :never)

          :scan ->
            assert [{:face, _, {x, _, z}}, {:keep_stand_state, _, 4}] = done
            {middle_x, middle_z} = @middles[console]
            assert_in_delta x, middle_x, 1.0
            assert_in_delta z, middle_z, 1.0

          :dark ->
            assert [{:keep_stand_state, _, 3}] = done

          {:line, text} ->
            assert [{:say, _, {:line, ^text}}] = done

          :leave ->
            assert eventually(fn -> bolts(zone, console) == [] end, 3_000)
        end
      end
    end

    assert script_errors(zone) == []
  end

  test "two players at one cage have a Bolt each, and who leaves takes theirs along" do
    zone = zone()
    console = 37_594
    {_id, one} = player(zone, console)
    {_id, two} = player(zone, console)
    summon(zone, one, console)
    assert eventually(fn -> length(bolts(zone, console)) == 1 end, 5_000)
    summon(zone, two, console)
    assert eventually(fn -> length(bolts(zone, console)) == 2 end, 5_000)

    mine = fn player ->
      for %{spawn_def: %{only_for: ^player}} = bolt <- bolts(zone, console), do: bolt.entity.guid
    end

    assert [bolt] = mine.(one)
    assert [other] = mine.(two)

    running = fn player ->
      for {:bolt, ^player, _, _} = name <- script(zone, @script).timers, do: name
    end

    assert running.(one) != []

    Instance.leave(zone, one)
    assert eventually(fn -> mine.(one) == [] end, 3_000)
    assert mine.(two) == [other]
    assert bolt != other
    # No step of the scene that ended runs on, and the other's does.
    assert running.(one) == []
    assert running.(two) != []
    assert script_errors(zone) == []
  end

  test "a ring shows round the cage the player looks for, and no other" do
    log = fn done ->
      QuestLog.new([%{id: @quest, state: 1, flags: 8, objectives: done, reset: nil}])
    end

    shown = fn log ->
      for ring <- [69_759, 69_760, 69_761],
          VisibilityGates.shown?(VisibilityGates.gate(ring), log),
          do: ring
    end

    assert shown.(QuestLog.new([])) == []
    assert shown.(log.([0, 0, 0, 0, 0, 0])) == [69_759]
    assert shown.(log.([1, 0, 0, 0, 0, 0])) == []
    assert shown.(log.([1, 1, 0, 0, 0, 0])) == [69_760]
    assert shown.(log.([1, 1, 1, 1, 0, 0])) == [69_761]
    assert shown.(log.([1, 1, 1, 1, 1, 1])) == []

    # Each round its own cage, at the height of its marker (the floor is a prop of the map over the terrain).
    for {ring, console} <- %{69_759 => 37_594, 69_760 => 37_596, 69_761 => 37_598} do
      {x, z} = @middles[console]

      assert [%{position: [at_x, _, at_z], keep_height: true}] =
               for(s <- DesignedSpawns.for_world(51), s.creature_id == ring, do: s)

      assert_in_delta at_x, x, 1.0
      assert_in_delta at_z, z, 1.0
    end
  end

  test "Bolt and Rusty stand on either side of Belle at her field lab, turned as she is" do
    at = fn creature ->
      for %{position: [x, _, _], rotation: [yaw, _, _]} = s <- DesignedSpawns.for_world(51),
          s.creature_id == creature,
          do: {x, yaw}
    end

    assert [{bolt, bolt_yaw}] = at.(23_551)
    assert [{belle, belle_yaw}] = at.(18_029)
    assert [{rusty, rusty_yaw}] = at.(23_552)
    assert bolt < belle - 1.0 and belle + 1.0 < rusty
    # All three turned to who comes up to them.
    for yaw <- [bolt_yaw, belle_yaw, rusty_yaw], do: assert_in_delta(yaw, :math.pi(), 0.01)
  end
end
