defmodule BezgelorWorld.Quest.ExoLabXc42SceneTest do
  @moduledoc """
  What happens inside Exo-Lab XC42 (world 1833) in "A Race Against Time" (7376, Exile) and "No Time to Lose" (7377,
  Dominion), GitHub #2598 and #3865: Artemis Zin in the hall, the scene of the cube, Kevo in the cube room and the talk
  (`Scripts.ExoLabXc42`). What the scene holds is `BezgelorWorld.Quest.ExoLabElderCubeTest`. The way in and out, the constructs and the first step are `BezgelorWorld.Zone.ExoLabXc42Test`.

  The zone runs what the registry binds to the world, as on a live server. The script's longer timers are held and fired
  in their order (`play/3`), so a talk of a minute takes a moment and its times are read off.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Cinematic.ExoLabElderCube
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 180_000

  @lab 1833
  @script "ExoLabXc42"
  @race 7376
  @no_time 7377
  @factions %{@race => 167, @no_time => 166}
  @artemis 37_402
  @kevo 36_265
  @dorian 58_719
  # The ring on the stage; the scene has its own.
  @ring 36_278
  # Creature2OutfitInfo of Spell4 70797, "Elder Cube Posession": Kevo's look in the fight.
  @possessed 9_149
  # The screen is black this long after it began to darken, and the scene begins.
  @black_ms 1_400
  # WorldLocation2.
  @landing 29_456
  @arch 32_703
  @middle 32_765
  @stage 44_784
  @he_kneels 44_801
  @she_waits 44_783
  @he_waits 29_497
  @crossing {17.0, -0.85, 120.0}

  # (the look at who stands in the middle, every half a second, goes on)
  @held_ms 600

  # ms after the first line of the talk (https://www.youtube.com/watch?v=J6nSoJ-Dwog&t=8407s).
  @exile_talk [
    {0, 555_725},
    {3_000, 555_727},
    {7_000, 555_728},
    {9_000, 555_731},
    {13_000, 555_732},
    {17_000, 555_733},
    {19_000, 555_734},
    {23_000, 555_735},
    {25_000, 555_736},
    {29_000, 555_737},
    {36_000, 556_770},
    {42_000, 556_771}
  ]
  @dominion_talk [
    {0, 555_725},
    {3_000, 555_738},
    {7_000, 555_739},
    {11_000, 555_740},
    {15_000, 555_741}
  ]
  @hall %{@race => [553_533, 553_534], @no_time => [553_538, 553_539]}
  @cries %{@race => [553_543, 553_544], @no_time => [553_548, 553_549]}
  @enough 557_533
  # What a player of each quest may hear (553533 and 553538 are the same words).
  @lines %{
    @race => [@enough | @hall[@race] ++ @cries[@race] ++ Enum.map(@exile_talk, &elem(&1, 1))],
    @no_time => [
      @enough | @hall[@no_time] ++ @cries[@no_time] ++ Enum.map(@dominion_talk, &elem(&1, 1))
    ]
  }

  setup do
    zone =
      start_zone(
        world_id: @lab,
        instance_id: 1_000 + System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:group, 2598}},
        scripts: nil
      )

    %{id: script} = script(zone, @script) || flunk("no script for world #{@lab}")
    hold_timers(zone, script, @held_ms)
    {:ok, zone: zone}
  end

  test "bound to the lab, and the only one to do the last three steps" do
    assert Enum.any?(
             Registry.lookup(:map, @lab),
             &match?({BezgelorWorld.Scripts.ExoLabXc42, _}, &1)
           )

    for id <- [13_897, 13_899, 18_004, 13_898, 13_670, 18_005],
        do: assert(Registry.owned_objective?(id))

    # Artemis is located by coming to the arch, as any other place is.
    for id <- [13_896, 13_669], do: refute(Registry.owned_objective?(id))
  end

  for quest <- [@race, @no_time] do
    test "#{quest}: Artemis calls who takes the quest, stands in the hall, and waits before the cube",
         %{zone: zone} do
      quest = unquote(quest)
      p = join(zone, quest, nil, marker(@landing))
      trigger(zone, @script, :on_quest_state_change, [view(p), quest, 1, nil])

      assert {:ok, 4301, _} =
               PacketReader.read_bits(
                 PacketReader.new(await_packet(:server_communicator_message)),
                 15
               )

      p = p |> leave() |> back([0, 0, 0, 0])
      other = join(zone, quest, [0, 0, 0, 0], marker(@landing))
      assert units(zone, @artemis) == []
      walk(p, marker(@arch))
      assert eventually(fn -> progress(p) == [1, 0, 0, 0] end, 3_000)

      # Hers alone, at the crossing, out of everybody's reach.
      assert [%{spawn_def: %{only_for: mine}} = she] = units(zone, @artemis)
      assert mine == p.guid
      assert distance(hd_position(she), @crossing) < 0.1
      assert %{passive: true, invulnerable: true, untargetable: true} = she.script_flags
      played = play(zone, [p, other])

      assert for({_, {:said, who, id}} <- played, do: {who, id}) ==
               for(id <- @hall[quest], do: {p.guid, id})

      # Then the two before the cube, for the one who has yet to catch up with them.
      assert eventually(fn -> length(units(zone, @kevo)) == 1 end, 3_000)
      assert [%{spawn_def: %{only_for: ^mine}} = she] = units(zone, @artemis)
      assert [%{spawn_def: %{only_for: ^mine}} = he] = units(zone, @kevo)
      assert distance(she.entity.position, marker(@she_waits)) < 0.1
      assert distance(he.entity.position, marker(@he_waits)) < 0.1
      assert he.script_flags.passive and he.script_flags.untargetable
      assert progress(other) == [0, 0, 0, 0]
      assert script_errors(zone) == []
    end

    test "#{quest}: the cube room, from the step that is done in its middle to the last one", %{
      zone: zone
    } do
      quest = unquote(quest)
      p = join(zone, quest, [1, 0, 0, 0], {16.6, -0.08, 20.0})
      assert eventually(fn -> units(zone, @kevo) != [] end, 3_000)
      # 8 m before the middle: nothing yet.
      walk(p, {16.6, -0.08, 9.8})
      Process.sleep(1_100)
      assert black(zone) == []

      # In the middle: the screen goes black, and the two are there until it is.
      walk(p, marker(@middle))
      assert eventually(fn -> black(zone) == [p.guid] end, 3_000)
      assert {@black_ms, {:scene, p.guid}, nil} in (zone |> timers(nil, 0) |> elem(0))
      assert shown(zone) == []
      for id <- [@kevo, @artemis], do: assert(length(units(zone, id)) == 1)

      # The scene (Cinematic 86), and nobody else in the room as long as it plays, nor the ring, which it has a copy of.
      [%{entity: %{guid: ring}}] = units(zone, @ring)
      refute MapSet.member?(Instance.hidden_units(zone, p.guid), ring)
      begins(zone, p)

      assert <<7::little-16, 2::little-16, 55_533::little-32, 86::little-16, _::binary>> =
               await_packet(:server_cinematic_notify, 3_000)

      Process.sleep(1_100)
      assert shown(zone) == [p.guid]
      for id <- [@kevo, @artemis], do: assert(units(zone, id) == [])
      assert MapSet.member?(Instance.hidden_units(zone, p.guid), ring)
      # (the step is done by it)
      assert progress(p) == [1, 0, 0, 0]

      # Just before its end the step is done (the ring is empty from then on), and the two are on the stage, as the cube has
      # them. Nobody can touch them, and he comes for nobody.
      stage(zone, p)
      assert eventually(fn -> progress(p) == [1, 1, 0, 0] end, 3_000)
      assert [%{entity: %{guid: kevo}}] = units(zone, @kevo)

      for id <- [@kevo, @artemis] do
        assert [%{script_flags: %{passive: true, invulnerable: true, untargetable: true}} = unit] =
                 units(zone, id)

        assert distance(unit.entity.position, marker(@stage)) < 0.1
      end

      assert eventually(fn -> worn(zone, kevo) == [@possessed] end, 1_000)
      refute MapSet.member?(Instance.hidden_units(zone, p.guid), ring)
      Process.sleep(1_100)
      assert [%{ai: %{state: :idle}}] = units(zone, @kevo)
      assert {:scene, _} = script_state(zone, @script)

      # Over: Kevo comes at once.
      over(zone, p)
      assert fight(zone, p) == kevo
      assert Instance.get_creature(zone, kevo)[:script_flags] in [nil, %{}]
      assert progress(p) == [1, 1, 0, 0]
      assert %{entity: %{level: 46, faction: 1064}} = Instance.get_creature(zone, kevo)
      # One of each now: the two that waited are gone, and she looks on from the stage.
      assert [%{entity: %{guid: ^kevo}}] = units(zone, @kevo)
      assert [she] = units(zone, @artemis)
      assert distance(she.entity.position, marker(@stage)) < 0.1
      assert she.script_flags.invulnerable and she.script_flags.untargetable

      # He comes all the way to the player and stays on them, 15 m farther still.
      walk(p, {16.6, -0.08, 17.0})

      assert eventually(
               fn -> distance(position(zone, kevo), {16.6, -0.08, 17.0}) < 8.0 end,
               20_000
             )

      assert %{ai: %{state: :combat}} = Instance.get_creature(zone, kevo)

      # Beaten: alive, once credited however many hits follow, on his knee, red as before, no experience.
      packets_so_far(zone, p.guid)
      fired = beat(zone, p, kevo)
      for _ <- 1..3, do: damage(zone, kevo, p.guid, 10_000_000)
      assert eventually(fn -> progress(p) == [1, 1, 1, 0] end, 3_000)
      packets = packets_so_far(zone, p.guid)
      assert length(for {:server_chat, d} <- packets, said(d, quest) == @enough, do: d) == 1
      refute Enum.any?(packets, &match?({:server_experience_gained, _}, &1))

      assert %{
               held_stand: {7, 20},
               entity: %{health: health, max_health: max_health, faction: 1064}
             } =
               Instance.get_creature(zone, kevo)

      # (286 of 28.7k in the recording)
      assert_in_delta health, max_health / 100, 1

      # The talk, by the recording's times; the last step as the last of them is gone.
      {talk, told} =
        if quest == @race,
          do: {@exile_talk, 44_400 + 19_000},
          else: {@dominion_talk, 17_000 + 19_000}

      played = play(zone, [p], fired)
      start = 14_600
      assert for({ms, {:said, _, id}} <- played, do: {ms - start, id}) == talk

      assert for({ms, {:progress, _, done}} <- played, do: {ms - start, done}) == [
               {told, [1, 1, 1, 1]}
             ]

      assert Enum.any?(played, &match?({3_200, {:called, _, 557_528}}, &1))
      assert quest_state(p) == 2

      # And the room is empty, also for a player who has done it all.
      for id <- [@kevo, @artemis, @dorian], do: assert(units(zone, id) == [])
      Process.sleep(1_100)
      for id <- [@kevo, @artemis], do: assert(units(zone, id) == [])
      assert script_state(zone, @script) == nil
      assert script_errors(zone) == []
    end
  end

  test "Kevo fights as the cube's guard, and is himself again as he gives up", %{zone: zone} do
    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, p)
    assert eventually(fn -> worn(zone, kevo) == [@possessed] end, 1_000)
    beat(zone, p, kevo)
    assert eventually(fn -> worn(zone, kevo) == [] end, 3_000)

    # In the talk alone he has nothing of it either.
    leave(p)
    back(p, nil, marker(@middle))
    assert eventually(fn -> units(zone, @kevo) != [] end, 3_000)
    [%{entity: %{guid: kevo}}] = units(zone, @kevo)
    assert worn(zone, kevo) == []
    assert script_errors(zone) == []
  end

  test "beaten, Kevo slides to his place before the stage and is whole; Dorian comes for the talk",
       %{zone: zone} do
    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, p)
    beat(zone, p, kevo)
    packets_so_far(zone, p.guid)
    trigger(zone, @script, :on_timer, [:slide, nil])

    # On his knee all the way: carried, with no state of a walk (0), and looking where he goes.
    states =
      for {:server_entity_command, data} <- packets_so_far(zone, p.guid),
          %{guid: ^kevo, commands: commands} <- [SpellPacketDecode.entity_command(data)],
          {:set_state, state} <- commands,
          do: state

    assert states == [0]
    assert %{held_stand: {7, 20}} = Instance.get_creature(zone, kevo)
    assert eventually(fn -> distance(position(zone, kevo), marker(@he_kneels)) < 0.2 end, 6_000)
    assert %{entity: %{health: whole, max_health: whole}} = Instance.get_creature(zone, kevo)
    trigger(zone, @script, :on_timer, [:she_comes, nil])
    [%{entity: %{guid: she}}] = units(zone, @artemis)
    assert eventually(fn -> distance(position(zone, she), {17.0, -0.08, -24.5}) < 0.2 end, 9_000)
    trigger(zone, @script, :on_timer, [:dorian_comes, nil])

    assert [%{entity: %{guid: dorian}, script_flags: %{invulnerable: true}}] =
             units(zone, @dorian)

    assert eventually(
             fn -> distance(position(zone, dorian), {21.17, -0.08, -20.0}) < 0.2 end,
             12_000
           )

    assert script_errors(zone) == []
  end

  test "a wipe: no credit, Kevo goes back, and the second try works, without a second scene", %{
    zone: zone
  } do
    overrides = Application.get_env(:bezgelor_world, :death_overrides)

    Application.put_env(:bezgelor_world, :death_overrides, %{
      countdown_ms: 0,
      cost: 0,
      wake_here_cooldown_ms: 0
    })

    on_exit(fn ->
      if overrides,
        do: Application.put_env(:bezgelor_world, :death_overrides, overrides),
        else: Application.delete_env(:bezgelor_world, :death_overrides)
    end)

    p = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    watch(zone, p)
    kevo = fight(zone, p)
    damage(zone, kevo, p.guid, 100)
    assert {:ok, :killed} = Instance.death_admin(zone, p.guid, :kill)

    assert eventually(
             fn ->
               distance(position(zone, kevo), marker(@stage)) < 1.0 and
                 Instance.get_creature(zone, kevo).ai.state == :idle
             end,
             30_000
           )

    assert %{entity: %{health: whole, max_health: whole}} = Instance.get_creature(zone, kevo)
    assert progress(p) == [1, 1, 0, 0]

    # Awake in the middle of the room: the same Kevo is on them again, still the cube's.
    mark = marked(zone)
    Instance.resurrect(zone, p.guid, BezgelorWorld.Death.flag(:wake_here))
    assert fight(zone, p) == kevo
    assert eventually(fn -> worn(zone, kevo) == [@possessed] end, 1_000)
    beat(zone, p, kevo)
    assert eventually(fn -> progress(p) == [1, 1, 1, 0] end, 3_000)
    assert black(zone, mark) == []
    assert script_errors(zone) == []
  end

  # He turns back 90 m from the stage, and a creature that breaks off a chase loses every aura.
  test "who runs from Kevo, and comes back: he waits on the stage and fights as the cube's guard again",
       %{zone: zone} do
    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, p)
    assert eventually(fn -> worn(zone, kevo) == [@possessed] end, 1_000)
    # (outside the door of the room, 105 m from the stage)
    walk(p, {16.7, 1.03, 54.0})

    assert eventually(
             fn -> distance(position(zone, kevo), marker(@stage)) > 80.0 end,
             30_000
           )

    assert eventually(
             fn ->
               distance(position(zone, kevo), marker(@stage)) < 1.0 and
                 Instance.get_creature(zone, kevo).ai.state == :idle
             end,
             30_000
           )

    assert eventually(fn -> worn(zone, kevo) == [@possessed] end, 2_000)
    walk(p, marker(@middle))
    assert fight(zone, p) == kevo
    assert worn(zone, kevo) == [@possessed]
    assert script_errors(zone) == []
  end

  test "the scene: for those of the room who have yet to see it, and no fight before the last of them is through",
       %{zone: zone} do
    at_the_door = {16.6, -0.08, 40.0}
    in_the_room = join(zone, @no_time, [1, 0, 0, 0], at_the_door)
    # (outside its door, and 27 m from the hall's last construct, which would follow them in)
    on_the_way = join(zone, @race, [1, 0, 0, 0], {16.7, 1.03, 54.0})
    seen = join(zone, @race, [1, 1, 0, 0], at_the_door)
    _without = join(zone, @race, nil, at_the_door)
    first = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    assert eventually(fn -> length(black(zone)) == 2 end, 3_000)
    assert Enum.sort(black(zone)) == Enum.sort([first.guid, in_the_room.guid])
    for p <- [first, in_the_room], do: begins(zone, p)

    # The two are on the stage for the last of them alone: the other's client would show them beside the scene's own.
    # (both began in one look round, so either may be the last)
    [one, last] =
      Enum.sort_by([first, in_the_room], &Enum.find_index(black(zone), fn g -> g == &1.guid end))

    stage(zone, one)
    assert on_stage(zone, @kevo) == []
    stage(zone, last)
    assert [_] = units(zone, @kevo)

    # Through with it, and one more who has the fight to do: both wait in the middle for the others.
    over(zone, first)
    assert eventually(fn -> progress(first) == [1, 1, 0, 0] end, 3_000)
    walk(seen, marker(@middle))

    # Who comes to the middle meanwhile sees it from its start.
    refute in_combat?(zone, on_the_way)
    walk(on_the_way, marker(@middle))
    begins(zone, on_the_way)
    # (for this one's scene the stage is empty again)
    for id <- [@kevo, @artemis], do: assert(on_stage(zone, id) == [])
    over(zone, in_the_room)
    assert eventually(fn -> progress(in_the_room) == [1, 1, 0, 0] end, 3_000)
    Process.sleep(1_100)
    assert units(zone, @kevo) == []
    assert progress(on_the_way) == [1, 0, 0, 0]
    stage(zone, on_the_way)
    over(zone, on_the_way)
    fight(zone, on_the_way)
    assert length(black(zone)) == 3
    assert script_errors(zone) == []
  end

  test "who leaves in the middle of the scene holds nobody up, and has it from its start on the next visit",
       %{zone: zone} do
    p = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    other = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    for p <- [p, other], do: begins(zone, p)
    leave(p)
    assert progress(p) == [1, 0, 0, 0]
    over(zone, other)
    fight(zone, other)
    leave(other)
    assert script_state(zone, @script) == nil

    # The last to watch, with the two on the stage already, and somebody else in the lab, for whom the room is as it was.
    other = join(zone, @race, [1, 0, 0, 0], marker(@landing))
    p = back(p, nil, marker(@middle))
    begins(zone, p)
    stage(zone, p)
    assert [_] = units(zone, @kevo)
    leave(p)
    assert script_state(zone, @script) == nil
    for id <- [@kevo, @artemis], do: assert(on_stage(zone, id) == [])
    assert eventually(fn -> match?([_], units(zone, @kevo)) end, 3_000)
    leave(other)
    assert progress(p) == [1, 1, 0, 0]

    # While the screen goes black: the black would go with them to wherever they come next.
    p = back(p, [1, 0, 0, 0], marker(@middle))
    goes_black(zone, p)
    mark = marked(zone)
    leave(p)
    assert script_state(zone, @script) == nil
    assert {:fade_end, p.guid} in for(%{action: action} <- since(zone, mark), do: action)

    p = back(p, nil, marker(@middle))
    begins(zone, p)
    over(zone, p)
    fight(zone, p)
    assert script_errors(zone) == []
  end

  test "who gives the quest up while the screen goes black, or in the scene, has the world back",
       %{
         zone: zone
       } do
    for into <- [&goes_black/2, &begins/2] do
      p = join(zone, @race, [1, 0, 0, 0], marker(@middle))
      into.(zone, p)
      mark = marked(zone)
      Instance.quest_abandon(zone, p.guid, @race)
      assert eventually(fn -> script_state(zone, @script) == nil end, 3_000)
      done = for %{action: action} <- since(zone, mark), do: action
      assert {:fade_end, p.guid} in done
      assert {:show_to, p.guid, {:creature_id, @ring}} in done
      assert {:cancel_timers} in done
      leave(p)
    end

    assert script_errors(zone) == []
  end

  test "a client that never reports the end of the scene: the room goes on by itself 5 s after it",
       %{
         zone: zone
       } do
    p = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    assert eventually(fn -> black(zone) == [p.guid] end, 3_000)
    timers = zone |> timers(nil, 0) |> elem(0)

    assert [{@black_ms, {:scene, _}, nil}, {ahead, {:stage, _}, nil}, {limit, name, nil}] =
             Enum.sort(timers)

    whole = @black_ms + ExoLabElderCube.duration_ms()
    assert {ahead, limit} == {whole - 700, whole + 5_000}
    begins(zone, p)
    trigger(zone, @script, :on_timer, [name, nil])
    kevo = fight(zone, p)

    # Its word comes after all: nothing more happens.
    over(zone, p)
    Process.sleep(600)
    assert fight(zone, p) == kevo
    assert length(shown(zone)) == 1
    assert script_errors(zone) == []
  end

  test "no scene for a player in combat, who could not fight back", %{zone: zone} do
    p = join(zone, @race, [1, 0, 0, 0], {16.6, -0.08, 20.0})
    [construct | _] = creatures_of(zone, 35_927, {45.0, 0.0, 119.0}, 20.0)
    damage(zone, construct.entity.guid, p.guid, 1)
    assert eventually(fn -> in_combat?(zone, p) end, 3_000)
    walk(p, marker(@middle))
    Process.sleep(700)
    assert in_combat?(zone, p)
    assert black(zone) == []
    damage(zone, construct.entity.guid, p.guid, 10_000_000)
    assert eventually(fn -> black(zone) == [p.guid] end, 15_000)
    refute in_combat?(zone, p)

    # A fight that finds them while the screen goes black: they get it back, and the scene once they are out of it.
    [construct | _] = creatures_of(zone, 35_927, {10.0, 0.0, 86.0}, 20.0)
    damage(zone, construct.entity.guid, p.guid, 1)
    assert eventually(fn -> in_combat?(zone, p) end, 3_000)
    trigger(zone, @script, :on_timer, [{:scene, p.guid}, nil])
    assert shown(zone) == []
    assert script_state(zone, @script) == nil
    assert {:fade_end, p.guid} in for(%{name: @script, action: action} <- log(zone), do: action)
    mark = marked(zone)
    damage(zone, construct.entity.guid, p.guid, 10_000_000)
    assert eventually(fn -> black(zone, mark) == [p.guid] end, 15_000)
    begins(zone, p)
    assert script_errors(zone) == []
  end

  test "who leaves in the fight or in the talk finds what their own step needs", %{zone: zone} do
    # In the hall: nobody is left behind there, and the first step brings her again on the next visit.
    p = join(zone, @race, [0, 0, 0, 0], marker(@landing)) |> leave() |> back([0, 0, 0, 0])
    walk(p, marker(@arch))
    assert eventually(fn -> units(zone, @artemis) != [] end, 3_000)
    leave(p)
    assert units(zone, @artemis) == []

    # In the fight.
    p = back(p, [1, 1, 0, 0], marker(@middle))
    first = fight(zone, p)
    leave(p)
    assert units(zone, @kevo) == []
    assert script_state(zone, @script) == nil
    p = back(p, nil, marker(@middle))
    assert progress(p) == [1, 1, 0, 0]
    second = fight(zone, p)
    assert second != first

    # In the talk: no second fight, the talk alone, with Kevo on his knee already.
    fired = beat(zone, p, second)
    assert eventually(fn -> progress(p) == [1, 1, 1, 0] end, 3_000)
    play(zone, [p], fired, 20_000)
    leave(p)
    for id <- [@kevo, @artemis, @dorian], do: assert(units(zone, id) == [])
    seen = marked(zone)
    p = back(p, nil, marker(@middle))
    assert eventually(fn -> script_state(zone, @script) == :talk end, 3_000)
    assert [%{ai: %{state: :idle}} = kevo] = units(zone, @kevo)
    assert distance(kevo.entity.position, marker(@he_kneels)) < 0.1
    played = play(zone, [p], seen)
    assert for({ms, {:said, _, id}} <- played, do: {ms - 3_000, id}) == @exile_talk
    assert progress(p) == [1, 1, 1, 1]
    assert units(zone, @kevo) == []
    assert script_errors(zone) == []
  end

  test "nothing of it for who has done it all, or has not the quest; who has it goes on alone", %{
    zone: zone
  } do
    done = join(zone, @race, [1, 1, 1, 1], marker(@middle), state: 3)
    without = join(zone, @race, nil, marker(@middle))
    Process.sleep(1_500)
    assert units(zone, @kevo) == []

    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, p)
    damage(zone, kevo, without.guid, 1_000)
    leave(done)
    fired = beat(zone, p, kevo)
    assert eventually(fn -> progress(p) == [1, 1, 1, 0] end, 3_000)
    assert MemoryStore.dump(without.id)[:quests] in [nil, %{}]
    leave(without)
    play(zone, [p], fired)
    assert progress(p) == [1, 1, 1, 1]
    assert script_errors(zone) == []
  end

  test "one who comes in the fight joins it; one who comes in the talk has the scene and the fight after it",
       %{zone: zone} do
    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, p)
    joins = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    # (Kevo would be on them while their client shows the scene)
    assert eventually(fn -> progress(joins) == [1, 1, 0, 0] end, 3_000)
    damage(zone, kevo, joins.guid, 1_000)
    fired = beat(zone, p, kevo)
    assert eventually(fn -> progress(joins) == [1, 1, 1, 0] end, 3_000)

    late = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    Process.sleep(1_100)
    assert progress(late) == [1, 0, 0, 0]
    assert black(zone) == []
    play(zone, [p, joins, late], fired)
    for done <- [p, joins], do: assert(progress(done) == [1, 1, 1, 1])
    watch(zone, late)
    assert fight(zone, late) != kevo
    assert shown(zone) == [late.guid]
    assert script_errors(zone) == []
  end

  test "both sides at once: each has its own words and its own end", %{zone: zone} do
    exile = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    dominion = join(zone, @no_time, [1, 1, 0, 0], marker(@middle))
    kevo = fight(zone, exile)
    damage(zone, kevo, dominion.guid, 1_000)
    fired = beat(zone, exile, kevo)
    played = play(zone, [exile, dominion], fired)
    words = fn guid -> for({ms, {:said, ^guid, id}} <- played, do: {ms - 14_600, id}) end
    assert words.(exile.guid) == @exile_talk
    assert words.(dominion.guid) == @dominion_talk
    ends = for {ms, {:progress, guid, [1, 1, 1, 1]}} <- played, do: {guid, ms - 14_600}
    assert Enum.sort(ends) == Enum.sort([{exile.guid, 63_400}, {dominion.guid, 36_000}])

    # Dorian Walker is the Exiles' alone.
    assert Enum.any?(played, &match?({_, {:hidden, _, @dorian}}, &1))
    for {_, {:hidden, guid, _}} <- played, do: assert(guid == dominion.guid)
    assert script_errors(zone) == []
  end

  # -- the scene -----------------------------------------------------------------------------------

  # Whose screen has gone black for the scene since `mark`, in order (the log keeps the last 100 actions), and who has had it
  # played.
  defp black(zone, mark \\ nil),
    do: for(%{name: @script, action: {:fade, guid}} <- since(zone, mark), do: guid)

  defp shown(zone) do
    for %{name: @script, action: {:cinematic, guid, ExoLabElderCube}} <- since(zone, nil),
        do: guid
  end

  # Their screen goes black. (By the script's state: the log still has the black of an earlier visit.)
  defp goes_black(zone, p) do
    assert eventually(
             fn ->
               match?({:scene, _}, script_state(zone, @script)) and
                 p.guid in elem(script_state(zone, @script), 1)
             end,
             3_000
           )

    assert p.guid in black(zone)
  end

  # ... and then the scene begins.
  defp begins(zone, p) do
    goes_black(zone, p)
    trigger(zone, @script, :on_timer, [{:scene, p.guid}, nil])
    assert List.last(shown(zone)) == p.guid
  end

  # The scene is about to end for them.
  defp stage(zone, p), do: trigger(zone, @script, :on_timer, [{:stage, p.guid}, nil])

  # The client's word that it is over: at its end, or as the player skips it.
  defp over(zone, p), do: Instance.cinematic_state(zone, p.guid, 3)

  defp watch(zone, p) do
    begins(zone, p)
    over(zone, p)
  end

  defp in_combat?({world, instance}, p),
    do:
      MapSet.member?(
        :sys.get_state(Instance.via_tuple(world, instance)).players_in_combat,
        p.guid
      )

  # -- the fight -----------------------------------------------------------------------------------

  # Kevo is on the player who stands in the middle; his unit.
  defp fight(zone, p) do
    assert eventually(
             fn ->
               match?([%{ai: %{state: :combat}}], units(zone, @kevo)) and
                 script_state(zone, @script) == :fight
             end,
             8_000
           )

    [%{entity: %{guid: kevo}}] = units(zone, @kevo)
    assert progress(p) |> Enum.take(2) == [1, 1]
    kevo
  end

  # The hit that would kill him. Answers the mark from which `play/3` reads what the script does.
  defp beat(zone, p, kevo) do
    mark = marked(zone)
    damage(zone, kevo, p.guid, 10_000_000)
    assert eventually(fn -> script_state(zone, @script) == :talk end, 3_000)
    mark
  end

  # The Creature2OutfitInfo ids he wears over his own look.
  defp worn(zone, guid) do
    for {_id, %{outfit_info: outfit}} <- Map.get(Instance.get_creature(zone, guid), :auras, %{}),
        do: outfit
  end

  # -- time ----------------------------------------------------------------------------------------

  defp log(zone), do: Instance.scripts(zone, :log)
  defp marked(zone), do: List.first(log(zone))

  # What the script did since `mark`, oldest first.
  defp since(zone, mark), do: zone |> log() |> Enum.take_while(&(&1 != mark)) |> Enum.reverse()

  # Fires the held timers the script started since `mark` in the order of their times, and those they start in turn,
  # until none is left (or `until` ms). Answers what came of them, `{ms, what}`: `{:said, player, text}`,
  # `{:called, player, text}`, `{:progress, player, objectives}` and `{:hidden, player, creature}`.
  defp play(zone, players, mark \\ nil, until \\ 1_000_000) do
    for p <- players, do: packets_so_far(zone, p.guid)
    {timers, mark} = timers(zone, mark, 0)
    play(zone, players, Enum.sort(timers), mark, until, [])
  end

  defp play(_zone, _players, [], _mark, _until, played), do: played
  defp play(_zone, _players, [{ms, _, _} | _], _mark, until, played) when ms > until, do: played

  defp play(zone, players, [{ms, name, data} | rest], mark, until, played) do
    before = Map.new(players, &{&1.guid, progress(&1)})
    trigger(zone, @script, :on_timer, [name, data])
    {more, mark} = timers(zone, mark, ms)

    came =
      for p <- players,
          packets = packets_so_far(zone, p.guid),
          what <- words(p, packets) ++ steps(p, before[p.guid]) ++ hidden(zone, p),
          do: {ms, what}

    play(zone, players, Enum.sort(rest ++ more), mark, until, played ++ came)
  end

  defp timers(zone, mark, now) do
    done = since(zone, mark)

    started =
      for %{name: @script, action: action} <- done,
          {name, ms, data} <- [timer(action)],
          ms >= @held_ms,
          do: {now + ms, name, data}

    {started, List.first(log(zone))}
  end

  defp timer({:timer, name, ms}), do: {name, ms, nil}
  defp timer({:timer, name, ms, data}), do: {name, ms, data}
  defp timer(_action), do: nil

  defp words(p, packets) do
    Enum.flat_map(packets, fn
      {:server_chat, data} -> for id <- List.wrap(said(data, p.quest)), do: {:said, p.guid, id}
      {:server_story_text_communicator, <<id::little-32, _::binary>>} -> [{:called, p.guid, id}]
      _ -> []
    end)
  end

  defp steps(p, before),
    do: for(now <- [progress(p)], now != before, do: {:progress, p.guid, now})

  defp hidden(zone, p) do
    for %{entity: %{guid: unit}} <- units(zone, @dorian),
        MapSet.member?(Instance.hidden_units(zone, p.guid), unit),
        do: {:hidden, p.guid, @dorian}
  end

  # -- the players ---------------------------------------------------------------------------------

  defp join(zone, quest, objectives, at, opts \\ []) do
    id = 83_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    back(%{id: id, zone: zone, quest: quest, state: opts[:state] || 1}, objectives, at)
  end

  # Into the lab (again), past the loading screen; `objectives` nil: the quest log as it is.
  defp back(p, objectives, at \\ nil) do
    if objectives do
      MemoryStore.save_quest(p.id, %{
        id: p.quest,
        state: p.state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })
    end

    {x, y, z} = at = at || marker(@landing)

    guid =
      enter(p.zone, connection(),
        id: p.id,
        position: at,
        character: [level: 46, faction_id: @factions[p.quest]]
      )

    :ok =
      Instance.update_entity(p.zone, guid, &%{&1 | health: 10_000_000, max_health: 10_000_000})

    p = Map.put(p, :guid, guid)
    # (a first position, then one 3 m from it: the player is past the loading screen)
    walk(p, at)
    walk(p, {x + 3.5, y, z})
    walk(p, at)
    p
  end

  defp leave(p) do
    assert {:ok, _entity, _cooldowns} = Instance.transfer_out(p.zone, p.guid)
    p
  end

  defp walk(p, at) do
    Instance.player_moved(p.zone, p.guid, at, nil)
    _ = Instance.info(p.zone)
    :ok
  end

  defp view(p), do: %{guid: p.guid, type: :player, faction: @factions[p.quest]}
  defp quest_log(p), do: get_in(MemoryStore.dump(p.id), [:quests, p.quest])
  defp progress(p), do: quest_log(p) && quest_log(p).objectives
  defp quest_state(p), do: quest_log(p).state

  # -- the units -----------------------------------------------------------------------------------

  defp units(zone, creature_id), do: creatures_of(zone, creature_id, {17.0, 0.0, 40.0}, 300.0)

  defp on_stage(zone, creature_id) do
    for unit <- units(zone, creature_id),
        distance(hd_position(unit), marker(@stage)) < 1.0,
        do: unit
  end

  defp hd_position(%{move: %{from: from}}) when is_tuple(from), do: from
  defp hd_position(unit), do: unit.entity.position

  # Where a unit is now, on its way too.
  defp position(zone, guid),
    do:
      BezgelorWorld.Zone.CreatureCombat.current_position(
        Instance.get_creature(zone, guid),
        System.monotonic_time(:millisecond)
      )

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # -- packets -------------------------------------------------------------------------------------

  # The LocalizedText id of a chat line of the quest's; any other line as it is.
  defp said(data, quest) do
    text = chat_text(data)

    Enum.find(@lines[quest], text, fn id ->
      {:ok, line} = BezgelorData.get_text(id)
      line |> String.replace(~r/\$\([^)]*\)/, "") |> String.trim() == text
    end)
  end

  # ServerChat's text: channel 14 bits, chat id 64, three flags, the sender's realm 14 and id 64, name and realm (wide
  # strings), presence 3, then the text.
  defp chat_text(data) do
    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end
end
