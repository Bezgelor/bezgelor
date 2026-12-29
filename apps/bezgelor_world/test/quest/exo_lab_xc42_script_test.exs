defmodule BezgelorWorld.Quest.ExoLabXc42SceneTest do
  @moduledoc """
  What happens inside Exo-Lab XC42 (world 1833) in "A Race Against Time" (7376, Exile) and "No Time to Lose" (7377,
  Dominion), GitHub #2598 and #3865: Artemis Zin in the hall, Kevo in the cube room and the talk (`Scripts.ExoLabXc42`).
  The way in and out, the constructs and the first step are `BezgelorWorld.Zone.ExoLabXc42Test`.

  The zone runs what the registry binds to the world, as on a live server. The script's longer timers are held and fired
  in their order (`play/3`), so a talk of a minute takes a moment and its times are read off.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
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
      assert progress(p) == [1, 0, 0, 0]

      walk(p, marker(@middle))
      kevo = fight(zone, p)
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

  test "a wipe: no credit, Kevo goes back, and the second try works", %{zone: zone} do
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

    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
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

    # Awake in the middle of the room: the same Kevo is on them again.
    Instance.resurrect(zone, p.guid, BezgelorWorld.Death.flag(:wake_here))
    assert fight(zone, p) == kevo
    beat(zone, p, kevo)
    assert eventually(fn -> progress(p) == [1, 1, 1, 0] end, 3_000)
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

  test "one who comes later has the cube room to do after the first is through", %{zone: zone} do
    p = join(zone, @race, [1, 1, 0, 0], marker(@middle))
    fired = beat(zone, p, fight(zone, p))
    late = join(zone, @race, [1, 0, 0, 0], marker(@middle))
    # The step of the place itself does not wait for the others' talk; the fight does.
    assert eventually(fn -> progress(late) == [1, 1, 0, 0] end, 3_000)
    walk(late, marker(@landing))
    play(zone, [p, late], fired)
    assert progress(p) == [1, 1, 1, 1]
    assert progress(late) == [1, 1, 0, 0]
    walk(late, marker(@middle))
    fight(zone, late)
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
