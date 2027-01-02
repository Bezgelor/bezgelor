defmodule BezgelorWorld.Quest.SunkenTempleCircuitTest do
  @moduledoc """
  "The Sunken Temple" (Quest2 6794, Ellevar): the circuit of the probe's room. The quest could not be finished: its last
  step, "Return to the main room" (18471), waits for the hidden step before it (11509, a checklist of nine with no data
  and no group), and 11509 was filled only once every other step, 18471 included, was done.

  The client's tables say what the nine are (`@designed_credit_units`, `Quest.TempleCircuit`): each Circuit Controller (31416,
  31558) is lit by its own bit of 11509, and the Circuit Energizer (31518) can be used at a progress of 4 and is lit from
  5. A recording of the live game shows the player repair them in that order (youtube.com/watch?v=jI__2rhHVUw at 2:27:52).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog, TempleCircuit}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{SunkenTemple, SunkenTempleButton, SunkenTempleHazards}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Instance

  @ellevar 22
  @quest 6794
  @circuit 11_509
  @pieces [31_416, 31_518, 31_558]
  @room {-2476.5, -860.0, -2842.0}
  @terminal 31_372
  @terminal_at {-2512.9, -860.2, -2900.5}
  # WorldLocation2: on the Probe Generator, and the console.
  @generator 24_289
  @console 24_391
  @main_room_pad {-2387.9, -858.5, -2884.6}

  # `@tag hazards:` the units that run the hazards script: a snoglug on its way would do the work of another hazard.
  setup ctx do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @ellevar,
        instance_id: 874_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, SunkenTemple, nil},
          {:creature, Map.get(ctx, :hazards, [31_682, 31_629]), SunkenTempleHazards, nil},
          {:spell, [38_190], SunkenTempleButton, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  defp holds(id, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp objectives(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  defp arrive(zone, id, position),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 10, faction_id: 166],
        health: 10_000
      )

  defp pieces(zone),
    do:
      @pieces
      |> Enum.flat_map(&creatures_of(zone, &1, @room, 60.0))
      |> Enum.sort_by(&elem(&1.entity.position, 2))

  test "the hidden step has units of its own, so it does not wait for the last one" do
    {:ok, info} = Info.get(@quest)
    step = Enum.find(info.objectives, &(&1.id == @circuit))
    assert Info.checklist?(step)
    assert Info.max_progress(step) == 9
    refute Info.undriven?(step)
  end

  test "the circuit has nine pieces, each with a bit of its own, the energizer in the middle", %{
    zone: zone
  } do
    pieces = pieces(zone)
    assert length(pieces) == 9

    assert pieces
           |> Enum.map(&Instance.get_creature(zone, &1.entity.guid).spawn_def.quest_checklist_idx)
           |> Enum.uniq()
           |> length() == 9

    assert Enum.at(pieces, 4).entity.creature_id == 31_518
  end

  # Each connecting part and the piece before it, from the generator to the tower.
  test "each part of the line between the pieces is lit with the piece before it", %{zone: zone} do
    index = fn creature, near ->
      [%{entity: %{guid: guid}}] = creatures_of(zone, creature, near, 1.0)
      Instance.get_creature(zone, guid).spawn_def.quest_checklist_idx
    end

    for {part, at, piece, piece_at} <- [
          {31_553, {-2477.59, -862.0, -2870.97}, 31_416, {-2478.68, -862.0, -2875.33}},
          {31_554, {-2476.42, -862.0, -2866.34}, 31_416, {-2476.46, -862.2, -2866.62}},
          {47_800, {-2481.28, -862.0, -2858.15}, 31_416, {-2481.22, -862.0, -2857.82}},
          {31_553, {-2480.0, -862.0, -2853.33}, 31_416, {-2481.22, -862.0, -2857.82}},
          {31_553, {-2475.58, -862.0, -2836.63}, 31_518, {-2477.79, -862.0, -2844.95}},
          {31_553, {-2473.4, -862.0, -2827.92}, 31_558, {-2474.52, -862.0, -2832.25}},
          {31_554, {-2472.19, -862.0, -2823.42}, 31_558, {-2472.23, -862.0, -2823.54}},
          {47_800, {-2477.49, -862.0, -2814.96}, 31_558, {-2477.53, -862.0, -2814.76}},
          {31_553, {-2476.44, -862.0, -2810.77}, 31_558, {-2477.53, -862.0, -2814.76}}
        ],
        do: assert(index.(part, at) == index.(piece, piece_at), "part #{part} at #{inspect(at)}")
  end

  test "a unit that has only the spawn id of a part keeps its index", %{zone: zone} do
    # Corrupted Sister, Wilderrun: spawn id 2116, as the part behind the energizer.
    [%{entity: %{guid: sister}}] = creatures_of(zone, 38_216, {1772.0, -759.6, -4375.5}, 1.0)
    assert Instance.get_creature(zone, sister).spawn_def.quest_checklist_idx == 0
  end

  test "the energizer counts at a progress of 4 and at no other, a controller at any other, and a lit piece no second time" do
    quest = &%{objectives: [1, 0, 0, 0, &1, 0], checklist: %{4 => &2}}
    step = %{id: @circuit}
    assert TempleCircuit.counts?(step, quest.(3, 0b0111), 31_416, 3)
    refute TempleCircuit.counts?(step, quest.(4, 0b1111), 31_558, 6)
    assert TempleCircuit.counts?(step, quest.(4, 0b1111), 31_518, 5)
    refute TempleCircuit.counts?(step, quest.(3, 0b0111), 31_518, 5)
    assert TempleCircuit.counts?(step, quest.(5, 0b101111), 31_558, 6)
    refute TempleCircuit.counts?(step, quest.(1, 0b0001), 31_416, 0)
    assert TempleCircuit.counts?(step, quest.(1, 0b0001), 31_416, 1)
    assert TempleCircuit.counts?(%{id: 1}, quest.(4, 0b1111), 31_558, 0)
  end

  test "a fifth controller before the energizer counts nothing, and the used pieces stay in view",
       %{zone: zone, id: id} do
    holds(id, [1, 0, 0, 0, 4, 0])
    guid = arrive(zone, id, @room)
    pieces = pieces(zone)

    use_piece = fn n, cast ->
      %{entity: piece} = Enum.at(pieces, n)
      Instance.player_moved(zone, guid, piece.position, nil)
      Instance.activate_unit(zone, guid, piece.guid, :cast, cast)
      piece.guid
    end

    use_piece.(5, 1)
    Process.sleep(4_500)
    assert objectives(id) == [1, 0, 0, 0, 4, 0]
    energizer = use_piece.(4, 2)
    assert eventually(fn -> Enum.at(objectives(id), 4) == 5 end, 7_000), inspect(objectives(id))
    controller = use_piece.(5, 3)
    assert eventually(fn -> Enum.at(objectives(id), 4) == 6 end, 7_000), inspect(objectives(id))
    refute_receive {:connection_message, {:hide_creature, ^controller}}, 3_000
    refute_received {:connection_message, {:hide_creature, ^energizer}}
  end

  test "a quest whose generator was powered before the pieces counted can be finished" do
    log =
      &QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: &1, reset: nil}]).quests[
        @quest
      ].objectives

    assert log.([1, 1, 1, 1, 0, 0]) == [1, 1, 1, 1, 9, 0]
    # The transporter's step was done at the lake door: open again, for the way to the Bohemoth.
    assert log.([1, 1, 1, 0, 0, 0]) == [1, 1, 0, 0, 9, 0]
    # One whose pieces were counted rode the pad itself.
    assert log.([1, 1, 1, 0, 9, 0]) == [1, 1, 1, 0, 9, 0]
    assert log.([1, 0, 0, 0, 3, 0]) == [1, 0, 0, 0, 3, 0]
  end

  # (A hazard would take the player back, who is no probe here.)
  @tag hazards: []
  test "the nine uses fill it, one bit each, and the way back is the last step", %{
    zone: zone,
    id: id
  } do
    holds(id, [1, 0, 0, 0, 0, 0])
    guid = arrive(zone, id, @room)

    for {%{entity: piece}, n} <- Enum.with_index(pieces(zone), 1) do
      Instance.player_moved(zone, guid, piece.position, nil)
      Instance.activate_unit(zone, guid, piece.guid, :cast, n)

      assert eventually(fn -> Enum.at(objectives(id), 4) == n end, 7_000),
             "piece #{n}: #{inspect(objectives(id))}"
    end

    # The ninth powers the generator, and the player is back at the console.
    assert eventually(fn -> match?([1, 1, 0, 0, 9, 0], objectives(id)) end, 3_000),
           inspect(objectives(id))

    assert_teleport(@console)

    for %{entity: %{guid: piece}} <- pieces(zone),
        do: refute_received({:connection_message, {:hide_creature, ^piece}})

    assert script_errors(zone) == []
  end

  defp assert_teleport(marker) do
    assert {:ok, %{position: place}} = Teleport.world_location(marker)
    # (a cast of up to 3 s, the fade, and a zone that a full collection may hold for seconds)
    assert_receive {:teleport_to, %{position: ^place}}, 12_000
    place
  end

  # Through the terminal into the room, as the probe.
  defp probe(zone, id) do
    holds(id, [1, 0, 0, 0, 0, 0])
    guid = arrive(zone, id, @terminal_at)
    use_terminal(zone, guid, 1)
    place = assert_teleport(@generator)
    Instance.player_relocated(zone, guid, place, nil)
    assert eventually(fn -> probe?(zone, guid) end, 3_000)
    guid
  end

  defp probe?(zone, guid) do
    {world, instance} = zone
    state = :sys.get_state(Instance.via_tuple(world, instance))
    Context.has_aura?(%Context{z: state}, guid, SunkenTemple.probe_spell())
  end

  defp disabled?(zone, guid) do
    {world, instance} = zone
    Context.has_aura?(%Context{z: :sys.get_state(Instance.via_tuple(world, instance))}, guid, SunkenTemple.hit_spell())
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
    after
      0 -> :ok
    end
  end

  defp press_button(zone, guid),
    do: Instance.cast_spell(zone, guid, %{spell4_id: 38_190, target_id: guid, client_cast_id: 9})

  test "the terminal makes the player the probe; the button gives them back, the pieces stay", %{
    zone: zone,
    id: id
  } do
    guid = probe(zone, id)
    Instance.player_moved(zone, guid, {-2478.0, -860.0, -2873.0}, nil)
    [%{entity: piece} | _] = pieces(zone)
    Instance.activate_unit(zone, guid, piece.guid, :cast, 2)
    assert eventually(fn -> Enum.at(objectives(id), 4) == 1 end, 7_000)

    press_button(zone, guid)
    assert_teleport(@console)
    assert eventually(fn -> not probe?(zone, guid) end, 3_000)
    assert [1, 0, 0, 0, 1, 0] = objectives(id)
    refute_received {:sent, :server_story_panel_custom_show, _, _}
  end

  test "a snoglug destroys the probe, with a warning", %{zone: zone, id: id} do
    guid = probe(zone, id)
    [%{entity: snoglug} | _] = creatures_of(zone, 31_682, @room, 60.0)
    Instance.player_moved(zone, guid, snoglug.position, nil)
    assert_teleport(@console)
    assert_receive {:sent, :server_story_panel_custom_show, _, _}, 2_000
    assert eventually(fn -> not probe?(zone, guid) end, 3_000)
    assert script_errors(zone) == []
  end

  # jI__2rhHVUw at 2:24:02.8, 2:26:35.6 and 2:27:49.5: sparks and a grey action bar at the hit, the first dimming 0.6 to 0.8 s
  # later.
  @tag hazards: []
  test "a hit disables the player, and the way back begins 0.7 s later", %{zone: zone, id: id} do
    guid = probe(zone, id)
    flush()
    hit_at = System.monotonic_time(:millisecond)
    :ok = trigger(zone, "SunkenTemple", :on_signal, [:probe_destroyed, {guid, :hazard}])
    assert_receive {:sent, :server_entity_cc_state_set, _, _}, 3_000
    assert disabled?(zone, guid)
    # A second hit meanwhile changes nothing, nor does another way back.
    :ok = trigger(zone, "SunkenTemple", :on_signal, [:probe_destroyed, {guid, :hazard}])
    :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])

    place = assert_teleport(@console)
    took = System.monotonic_time(:millisecond) - hit_at
    # (0.7 s, and the 1.0 s of the fade)
    assert took >= 1_700
    Instance.player_relocated(zone, guid, place, nil)
    refute_received {:sent, :server_entity_cc_state_set, _, _}

    # The state ends by itself, and the client is told.
    assert_receive {:sent, :server_entity_cc_state_remove, _, _}, 2_500
    refute disabled?(zone, guid)
    refute_receive {:teleport_to, _}, 1_500
    assert script_errors(zone) == []
  end

  @tag hazards: []
  test "who leaves the zone disabled comes back without the state", %{zone: zone, id: id} do
    guid = probe(zone, id)
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    # (At once: a look at the zone in between may take longer than the hit does.)
    :ok = trigger(zone, "SunkenTemple", :on_signal, [:probe_destroyed, {guid, :hazard}])
    {:ok, _} = Instance.leave(zone, guid)
    # (By the script's actions: the packets of the way in may come late, as each is read by the client's parser first.)
    ways = fn -> Enum.count(actions(zone), &match?({_, {:fade, _}}, &1)) end
    before = ways.()

    guid = arrive(zone, id, @terminal_at)
    refute disabled?(zone, guid)
    # Nothing is left of the way back: no black follows, and the terminal takes them in as before.
    Process.sleep(2_000)
    assert ways.() == before
    use_terminal(zone, guid, 3)
    assert_teleport(@generator)
    assert GenServer.whereis(Instance.via_tuple(world, instance)) == pid
    assert script_errors(zone) == []
  end

  # An aura that began in front of a client was sent to it as well, and drew a second circle.
  test "the aura of a snoglug in view is not sent", %{zone: zone, id: id} do
    [%{entity: %{guid: snoglug}} | _] = creatures_of(zone, 31_682, @room, 60.0)
    conn = connection()
    at = [id: id, position: @terminal_at, character: [level: 10, faction_id: 166], health: 10_000]
    enter(zone, conn, at)
    BezgelorWorld.CombatCase.view(snoglug, conn)
    assert eventually(fn -> aura_on?(zone, snoglug) end, 3_000)

    of_aura =
      for {:server_spell_start, data} <- collect_packets(300),
          %{spell4_id: 46_183} = start <- [BezgelorProtocol.ServerMessages.decode(:server_spell_start, data)],
          do: start

    assert of_aura == []
  end

  test "who sees a snoglug is shown its circle with it", %{zone: zone} do
    [creature | _] = creatures_of(zone, 31_682, @room, 60.0)
    packets = BezgelorProtocol.CreatureView.packets_for(creature)
    assert [_] = for({:server_spell_start, _} <- packets, do: :start)
    assert [_] = for({:server_spell_go, _} <- packets, do: :go)
  end

  # jI__2rhHVUw at 2:26:36: the quest has failed, the player runs into a snoglug as himself and is back at the console.
  test "a snoglug takes a player who is no probe back too, once and without the warning", %{zone: zone, id: id} do
    holds(id, [0, 0, 0, 0, 0, 0], 4)
    [%{entity: snoglug} | _] = creatures_of(zone, 31_682, @room, 60.0)
    # (The hit's timer runs, the landing's and that of its guard do not: the test lands them, and the guard stays.)
    hold_timers(zone, script(zone, "SunkenTemple").id)
    guid = arrive(zone, id, snoglug.position)
    # (A snoglug walks on while it gets its aura: the player steps to where it is then.)
    assert eventually(fn -> aura_on?(zone, snoglug.guid) end, 3_000)
    Instance.player_relocated(zone, guid, Instance.get_creature(zone, snoglug.guid).entity.position, nil)
    assert_receive {:sent, :server_cinematic_white_out, _, _}, 3_000
    :ok = trigger(zone, "SunkenTemple", :on_timer, [{:land, guid}, {@console, false}])
    place = assert_teleport(@console)
    # The connection takes a while: the player is still in the snoglug's reach for the zone.
    :ok = trigger(zone, "SunkenTemple", :on_signal, [:probe_destroyed, {guid, :hazard}])
    refute_receive {:sent, :server_cinematic_white_out, _, _}, 2_000
    refute_received {:teleport_to, _}
    Instance.player_relocated(zone, guid, place, nil)
    refute_received {:sent, :server_story_panel_custom_show, _, _}
    assert script_errors(zone) == []
  end

  test "a snoglug has its aura only with a player near, and again after a fight took it", %{
    zone: zone,
    id: id
  } do
    [%{entity: %{guid: snoglug}} | _] = creatures_of(zone, 31_682, @room, 60.0)
    Process.sleep(2 * SunkenTempleHazards.look_ms())
    refute aura_on?(zone, snoglug)
    guid = arrive(zone, id, @terminal_at)
    assert eventually(fn -> aura_on?(zone, snoglug) end, 3_000)

    # What an evade and a death do to a creature's auras.
    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state, [Access.key(:zone_creatures), Access.key(:creatures), snoglug, :auras], %{})
    end)

    assert eventually(fn -> aura_on?(zone, snoglug) end, 3_000)
    Instance.player_relocated(zone, guid, {-2000.0, -860.0, -2900.0}, nil)
    assert eventually(fn -> not aura_on?(zone, snoglug) end, 4_000)
  end

  test "a snoglug on its way home after a fight casts nothing until it is there", %{
    zone: {world, instance} = zone,
    id: id
  } do
    [%{entity: %{guid: snoglug}} | _] = creatures_of(zone, 31_682, @room, 60.0)
    arrive(zone, id, @terminal_at)
    state = :sys.get_state(Instance.via_tuple(world, instance))
    again = {:timer, :look, SunkenTempleHazards.look_ms()}

    look = fn ai_state ->
      creature = [Access.key(:zone_creatures), Access.key(:creatures), snoglug]

      z =
        update_in(state, creature, fn c ->
          Map.merge(c, %{ai: %{c.ai | state: ai_state}, auras: %{}})
        end)

      SunkenTempleHazards.on_timer(:look, nil, %Context{
        z: z,
        owner: snoglug,
        now: System.monotonic_time(:millisecond)
      })
    end

    assert look.(:evade) == [again]
    assert look.(:idle) == [{:cast, :self, 46_183, :self, [unsent: true]}, again]
  end

  defp aura_on?({world, instance}, creature) do
    state = :sys.get_state(Instance.via_tuple(world, instance))

    Context.stacks(%Context{z: state, now: System.monotonic_time(:millisecond)}, creature, 46_183) >
      0
  end

  @tag hazards: []
  test "a wrong controller destroys the probe, with a warning", %{zone: zone, id: id} do
    guid = probe(zone, id)
    [%{entity: wrong}] = creatures_of(zone, 31_557, {-2508.1, -862.0, -2844.2}, 1.0)
    Instance.player_moved(zone, guid, wrong.position, nil)
    Instance.activate_unit(zone, guid, wrong.guid, :cast, 2)
    assert_teleport(@console)
    assert_receive {:sent, :server_story_panel_custom_show, _, _}, 2_000
  end

  @tag hazards: [31_629]
  test "the water of the leaking pipe destroys the probe, with a warning", %{zone: zone, id: id} do
    guid = probe(zone, id)
    # 6 m in front of the pipe (31629).
    Instance.player_moved(zone, guid, {-2467.5, -861.0, -2823.7}, nil)
    assert {:ok, %{position: console}} = Teleport.world_location(@console)
    assert_receive {:teleport_to, %{position: ^console}}, SunkenTempleHazards.spray_ms() + 4_000
    assert_receive {:sent, :server_story_panel_custom_show, _, _}, 2_000
  end

  test "outside the circuit room the button takes the look and moves nobody", %{
    zone: zone,
    id: id
  } do
    guid = probe(zone, id)
    Instance.player_relocated(zone, guid, @terminal_at, nil)
    press_button(zone, guid)
    assert eventually(fn -> not probe?(zone, guid) end, 3_000)
    refute_receive {:teleport_to, _}, 1_000
  end

  test "the way between the rooms is a fade to black and back, without the loading picture", %{
    zone: zone,
    id: id
  } do
    probe(zone, id)
    assert_received {:sent, :server_cinematic_white_out, _, _}
    assert_receive {:sent, :server_cinematic_end, _, _}, 1_000
    refute_received {:sent, :server_loading_screen, _, _}

    [{_, {:teleport, _, to}}] =
      Enum.filter(actions(zone), &match?({"SunkenTemple", {:teleport, _, _}}, &1))

    assert %{loading_screen: false, turn_camera: true} = to
  end

  test "the pads between the main room and the Bohemoth cut from one to the other" do
    pads =
      for {_world, pads} <- BezgelorWorld.Teleporters.all(),
          %{from_marker: m} = pad when m in [24_444, 24_445] <- pads,
          do: pad

    assert length(pads) == 2
    for pad <- pads, do: assert(%{loading_screen: false, turn_camera: true} = pad.to)
  end

  test "the look lasts on foot and ends on a mount", %{zone: zone, id: id} do
    guid = probe(zone, id)
    Instance.player_moved(zone, guid, {-2503.0, -859.3, -2868.0}, nil)
    Process.sleep(1_000)
    assert probe?(zone, guid)
    # SummonMount (Equivar).
    Instance.cast_spell(zone, guid, %{spell4_id: 2823, target_id: guid, client_cast_id: 5})
    assert eventually(fn -> not probe?(zone, guid) end, 5_000)
    # Nobody is left in the room without it.
    assert {:ok, %{position: console}} = Teleport.world_location(@console)
    assert_receive {:teleport_to, %{position: ^console}}, SunkenTemple.retry_ms() + 3_000
  end

  test "a way back still to be tried again does not throw the next probe out", %{
    zone: zone,
    id: id
  } do
    holds(id, [1, 0, 0, 0, 0, 0])
    guid = arrive(zone, id, {-2503.0, -859.3, -2868.0})
    Instance.zone_entered(zone, guid, 2562)
    Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
    use_terminal(zone, guid, 1)
    Instance.player_relocated(zone, guid, assert_teleport(@generator), nil)
    refute_receive {:teleport_to, _}, SunkenTemple.retry_ms() + 500
    assert probe?(zone, guid)
  end

  test "a repair under way ends with the probe", %{zone: zone, id: id} do
    guid = probe(zone, id)
    [%{entity: piece} | _] = pieces(zone)
    Instance.player_moved(zone, guid, piece.position, nil)
    Instance.activate_unit(zone, guid, piece.guid, :cast, 2)
    Process.sleep(700)
    press_button(zone, guid)
    assert_teleport(@console)
    Process.sleep(4_000)
    assert Enum.at(objectives(id), 4) == 0
  end

  test "a repair begun while the screen goes black ends as the player lands", %{
    zone: zone,
    id: id
  } do
    guid = probe(zone, id)
    [%{entity: piece} | _] = pieces(zone)
    Instance.player_moved(zone, guid, piece.position, nil)
    press_button(zone, guid)
    assert_receive {:sent, :server_cinematic_white_out, _, _}, 2_000
    Process.sleep(200)
    Instance.activate_unit(zone, guid, piece.guid, :cast, 2)
    Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
    Process.sleep(4_000)
    assert Enum.at(objectives(id), 4) == 0
  end

  test "who dies in the fade stays, and sees again; who leaves the zone in it is not moved later",
       %{zone: zone, id: id} do
    {world, instance} = zone
    holds(id, [1, 0, 0, 0, 0, 0])
    guid = arrive(zone, id, @terminal_at)
    use_terminal(zone, guid, 1)
    assert_receive {:sent, :server_cinematic_white_out, _, _}, 5_000

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state, [Access.key(:entities), guid, Access.key(:health)], 0)
    end)

    assert_receive {:sent, :server_cinematic_end, _, _}, 2_000
    refute_receive {:teleport_to, _}, 1_000

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state, [Access.key(:entities), guid, Access.key(:health)], 10_000)
    end)

    use_terminal(zone, guid, 2)
    assert_receive {:sent, :server_cinematic_white_out, _, _}, 5_000
    assert {:ok, _} = Instance.leave(zone, guid)
    assert_receive {:sent, :server_cinematic_end, _, _}, 500
    Process.sleep(1_000)
    refute Enum.any?(actions(zone), &match?({"SunkenTemple", {:teleport, _, _}}, &1))
  end

  test "the look does not go out of the room", %{zone: zone, id: id} do
    guid = probe(zone, id)
    Instance.player_relocated(zone, guid, @terminal_at, nil)
    assert eventually(fn -> not probe?(zone, guid) end, SunkenTemple.retry_ms() + 2_000)
  end

  @tag hazards: []
  test "an abandoned quest stops its clock, and the player is back at the console as themselves", %{zone: zone, id: id} do
    guid = probe(zone, id)
    Instance.quest_abandon(zone, guid, @quest)
    assert_action(zone, {:cancel_timer, {:clock, ^guid}})
    assert_teleport(@console)
    refute probe?(zone, guid)
  end

  describe "after a failure (GitHub #4499)" do
    @challenge 532
    @consoles 34_191

    # The challenge starts at a use of one of its consoles, and runs.
    defp start_challenge(zone, guid) do
      assert :ok = activity(zone, {:challenge, guid, :unlock, @challenge, 1})
      assert :ok = activity(zone, {:challenge, guid, :activate, @challenge, 1})
      assert %{count: 0} = challenge(zone, guid)
    end

    defp challenge({world, instance}, guid),
      do: Context.challenge(%Context{z: :sys.get_state(Instance.via_tuple(world, instance))}, guid, @challenge)

    test "the terminal takes nobody whose quest has failed, also with the challenge running", %{zone: zone, id: id} do
      holds(id, [0, 0, 0, 0, 0, 0], 4)
      guid = arrive(zone, id, @terminal_at)
      start_challenge(zone, guid)
      assert :ok = activity(zone, {:challenge, guid, :advance, @challenge, 1})
      use_terminal(zone, guid, 1)
      refute_receive {:teleport_to, _}, 5_000
    end

    # As recorded (jI__2rhHVUw at 2:25:45): the clock ran out in the black.
    @tag hazards: []
    test "whose clock runs out in the fade lands as themselves and stays for a while", %{zone: zone, id: id} do
      holds(id, [1, 0, 0, 0, 0, 0])
      guid = arrive(zone, id, @terminal_at)
      script = script(zone, "SunkenTemple").id
      hold_timers(zone, script, 500)
      use_terminal(zone, guid, 1)
      assert_receive {:sent, :server_cinematic_white_out, _, _}, 5_000
      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:clock, guid}, nil])
      release_timers(zone, script)
      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:land, guid}, {@generator, false}])
      place = assert_teleport(@generator)
      stay = SunkenTemple.stay_ms()
      assert_action(zone, {:timer, {:return, ^guid}, ^stay})
      Instance.player_relocated(zone, guid, place, nil)
      Instance.zone_entered(zone, guid, 2562)
      refute_receive {:teleport_to, _}, SunkenTemple.retry_ms() + 3_000
      refute probe?(zone, guid)

      # Not while the challenge runs, but once it is won.
      start_challenge(zone, guid)
      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      refute_receive {:teleport_to, _}, 1_500
      assert :ok = activity(zone, {:challenge, guid, :advance, @challenge, 4})
      assert_teleport(@console)
      assert script_errors(zone) == []
    end

    @tag hazards: []
    test "who logs in in the room with the failed quest is back at the console in the end", %{zone: zone, id: id} do
      holds(id, [0, 0, 0, 0, 0, 0], 4)
      guid = arrive(zone, id, {-2503.0, -859.3, -2868.0})
      Instance.zone_entered(zone, guid, 2562)
      stay = SunkenTemple.stay_ms()
      assert_action(zone, {:timer, {:return, ^guid}, ^stay})
      :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
      assert_teleport(@console)
    end

    @tag hazards: []
    test "who takes the failed quest again in the room is back at the console at once", %{zone: zone, id: id} do
      holds(id, [0, 0, 0, 0, 0, 0], 4)
      guid = arrive(zone, id, {-2503.0, -859.3, -2868.0})
      Instance.zone_entered(zone, guid, 2562)
      stay = SunkenTemple.stay_ms()
      assert_action(zone, {:timer, {:return, ^guid}, ^stay})
      Instance.quest_accept(zone, guid, @quest)
      assert_teleport(@console)
      assert [0 | _] = objectives(id)
    end

    @tag hazards: []
    test "a wrong controller takes a player who is no probe back too, without the warning", %{zone: zone, id: id} do
      holds(id, [0, 0, 0, 0, 0, 0], 4)
      [%{entity: wrong}] = creatures_of(zone, 31_557, {-2508.1, -862.0, -2844.2}, 1.0)
      guid = arrive(zone, id, wrong.position)
      Instance.activate_unit(zone, guid, wrong.guid, :cast, 2)
      assert_teleport(@console)
      refute_receive {:sent, :server_story_panel_custom_show, _, _}, 1_000
    end

    @tag hazards: []
    test "the use of a console that completes the challenge starts no other", %{zone: zone, id: id} do
      holds(id, [0, 0, 0, 0, 0, 0], 4)
      assert [%{entity: console} | _] = creatures_of(zone, @consoles, @room, 70.0)
      guid = arrive(zone, id, console.position)
      start_challenge(zone, guid)
      assert :ok = activity(zone, {:challenge, guid, :advance, @challenge, 3})
      Instance.activate_unit(zone, guid, console.guid, :cast, 2)
      assert eventually(fn -> challenge(zone, guid) == nil end, 6_000)
      refute Enum.any?(actions(zone), &match?({_, {:challenge, _, :start, _}}, &1))
    end

    @tag hazards: []
    test "the challenge starts at the first use of a console, which does not count, and runs 1:00", %{zone: zone, id: id} do
      holds(id, [1, 0, 0, 0, 0, 0])
      guid = arrive(zone, id, @terminal_at)
      # (A challenge starts on the way into a place only for a player whose zone is known.)
      Instance.zone_entered(zone, guid, 402)
      assert :ok = activity(zone, {:challenge, guid, :unlock, @challenge, 1})
      Process.sleep(1_200)
      use_terminal(zone, guid, 1)
      Instance.player_relocated(zone, guid, assert_teleport(@generator), nil)
      Process.sleep(2_500)
      assert challenge(zone, guid) == nil

      assert [%{entity: console} | _] = creatures_of(zone, @consoles, @room, 70.0)
      Instance.player_moved(zone, guid, console.position, nil)
      Instance.activate_unit(zone, guid, console.guid, :cast, 2)
      assert eventually(fn -> match?(%{count: 0}, challenge(zone, guid)) end, 4_000)
      assert_in_delta challenge(zone, guid).ends_at - System.system_time(:millisecond), 60_000, 5_000

      debug = fn cast ->
        Instance.activate_unit(zone, guid, console.guid, :cast, cast)
        assert eventually(fn -> match?(%{count: 1}, challenge(zone, guid)) end, 6_000)
      end

      debug.(3)
      # A debugged console stays in view, and counts once in a run.
      refute MapSet.member?(Instance.hidden_units(zone, guid), console.guid)
      Instance.activate_unit(zone, guid, console.guid, :cast, 4)
      Process.sleep(3_500)
      assert %{count: 1} = challenge(zone, guid)

      # It counts again in the next run when this one ends without a medal, and not when it has one.
      assert :ok = activity(zone, {:challenge, guid, :abandon, @challenge, 1})
      assert :ok = activity(zone, {:challenge, guid, :activate, @challenge, 1})
      assert %{count: 0} = challenge(zone, guid)
      debug.(5)
      assert script_errors(zone) == []
    end

    # The client offers the terminal then (its condition 33467).
    test "with the quest done the terminal leads to the challenge as the probe, until that is on cooldown", %{zone: zone, id: id} do
      holds(id, [1, 1, 1, 1, 9, 1], 3)
      guid = arrive(zone, id, @terminal_at)
      use_terminal(zone, guid, 1)
      Instance.player_relocated(zone, guid, assert_teleport(@generator), nil)
      assert eventually(fn -> probe?(zone, guid) end, 3_000)

      start_challenge(zone, guid)
      assert :ok = activity(zone, {:challenge, guid, :advance, @challenge, 4})
      press_button(zone, guid)
      Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
      Process.sleep(SunkenTemple.return_ms())
      use_terminal(zone, guid, 2)
      refute_receive {:teleport_to, _}, 5_000
    end
  end

  defp use_terminal(zone, guid, cast) do
    [%{entity: %{guid: terminal}}] = creatures_of(zone, @terminal, @terminal_at, 2.0)
    Instance.activate_unit(zone, guid, terminal, :cast, cast)
  end

  test "the clock runs on over the tries, and at its end the quest has failed", %{
    zone: zone,
    id: id
  } do
    guid = probe(zone, id)
    clock = SunkenTemple.clock_ms()
    assert_action(zone, {:timer, {:clock, ^guid}, ^clock})
    press_button(zone, guid)
    Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
    use_terminal(zone, guid, 2)
    Instance.player_relocated(zone, guid, assert_teleport(@generator), nil)
    # (Nor does a report of the zone start another.)
    Instance.zone_entered(zone, guid, 2562)
    Process.sleep(500)
    assert Enum.count(actions(zone), &match?({_, {:timer, {:clock, _}, _}}, &1)) == 1

    :ok = trigger(zone, "SunkenTemple", :on_timer, [{:clock, guid}, nil])

    assert eventually(
             fn -> (id |> MemoryStore.dump() |> get_in([:quests, @quest])).state == 4 end,
             3_000
           )

    assert objectives(id) == [0, 0, 0, 0, 0, 0]
  end

  test "after a failure Artemis Zin gives the quest again, and a piece repaired before is open again",
       ctx do
    %{zone: {world, instance} = zone, id: id} = ctx
    process = GenServer.whereis(Instance.via_tuple(world, instance))
    guid = probe(zone, id)
    Instance.player_moved(zone, guid, {-2478.0, -860.0, -2873.0}, nil)
    [%{entity: piece} | _] = pieces(zone)
    Instance.activate_unit(zone, guid, piece.guid, :cast, 2)
    assert eventually(fn -> Enum.at(objectives(id), 4) == 1 end, 7_000)

    :ok = trigger(zone, "SunkenTemple", :on_timer, [{:clock, guid}, nil])
    assert eventually(fn -> not probe?(zone, guid) end, 3_000)
    # The player may stay for the challenge, and is taken back in the end.
    stay = SunkenTemple.stay_ms()
    assert_action(zone, {:timer, {:return, ^guid}, ^stay})
    refute_receive {:teleport_to, _}, SunkenTemple.return_ms() + 1_500
    :ok = trigger(zone, "SunkenTemple", :on_timer, [{:return, guid}, nil])
    Instance.player_relocated(zone, guid, assert_teleport(@console), nil)
    Instance.quest_accept(zone, guid, @quest)

    assert eventually(
             fn -> (id |> MemoryStore.dump() |> get_in([:quests, @quest])).state == 1 end,
             3_000
           )

    assert objectives(id) == [0, 0, 0, 0, 0, 0]

    use_terminal(zone, guid, 3)
    Instance.player_relocated(zone, guid, assert_teleport(@generator), nil)
    assert eventually(fn -> probe?(zone, guid) end, 3_000)
    Instance.player_moved(zone, guid, {-2478.0, -860.0, -2873.0}, nil)
    Instance.activate_unit(zone, guid, piece.guid, :cast, 4)

    assert eventually(fn -> match?([1, 0, _, _, 1, 0], objectives(id)) end, 9_000),
           inspect(objectives(id))

    assert GenServer.whereis(Instance.via_tuple(world, instance)) == process
  end

  test "both transporters stand, each on its marker, and the one in the main room does its step", %{zone: zone, id: id} do
    transporters = creatures_of(zone, 31_897, @terminal_at, 200.0)
    assert length(transporters) == 2
    for %{entity: %{guid: guid}} <- transporters, do: assert(Instance.get_creature(zone, guid).spawn_def.entity_type == 11)

    assert {:ok, %{position: {x, y, z}}} = Teleport.world_location(24_445)
    assert [%{entity: %{position: {px, _, pz}}}] = Enum.filter(transporters, fn %{entity: %{position: {px, _, pz}}} -> abs(px - x) < 2.0 and abs(pz - z) < 2.0 end)

    holds(id, [1, 1, 0, 0, 9, 0])
    guid = arrive(zone, id, {x - 9.0, y, z})
    Instance.player_moved(zone, guid, {px, y, pz}, nil)
    assert eventually(fn -> match?([1, 1, 1, 0, 9, 0], objectives(id)) end, 3_000), inspect(objectives(id))
  end

  test "a zone report away from the circuit room starts no clock; the terminal does", %{zone: zone, id: id} do
    holds(id, [1, 0, 0, 0, 0, 0])
    guid = arrive(zone, id, @terminal_at)
    Instance.zone_entered(zone, guid, 402)
    Process.sleep(500)
    refute Enum.any?(actions(zone), &match?({_, {:timer, {:clock, _}, _}}, &1))
    use_terminal(zone, guid, 1)
    assert_action(zone, {:timer, {:clock, ^guid}, _})
  end

  test "with the Bohemoth dead, the pad back to the main room does the last step", %{
    zone: zone,
    id: id
  } do
    holds(id, [1, 1, 1, 1, 9, 0])
    guid = arrive(zone, id, {-2399.0, -860.0, -2884.6})
    Instance.player_moved(zone, guid, @main_room_pad, nil)

    assert eventually(fn -> match?([1, 1, 1, 1, 9, 1], objectives(id)) end, 3_000),
           inspect(objectives(id))
  end

  test "a failed quest is Botched with nothing done, survives a relog so, and only an Accepted one fails" do
    used = [{@circuit, "piece", System.system_time(:millisecond)}]

    quest = %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0, 0, 3, 0],
      reset: nil,
      checklist: %{4 => 0b111}
    }

    log = quest |> Map.put(:used_units, used) |> List.wrap() |> QuestLog.new()
    assert log.quests[@quest].used_units == used

    assert {:ok, failed, [_state_change, {:save, saved}]} = QuestLog.fail(log, @quest)
    assert QuestLog.quest_state(failed, @quest) == QuestLog.state(:botched)
    assert %{state: 4, objectives: [0, 0, 0, 0, 0, 0]} = saved
    refute Map.has_key?(saved, :checklist)
    refute Map.has_key?(saved, :used_units)

    again = QuestLog.new([saved])
    assert QuestLog.quest_state(again, @quest) == QuestLog.state(:botched)
    assert {:ok, ^again, []} = QuestLog.fail(again, @quest)
  end

  test "the probe's look lasts for who is in no vehicle and on no mount (prerequisite 15591)" do
    riding = fn vehicle, mount -> %{riding: %{vehicle: vehicle, mount: mount}} end
    assert Prerequisite.met?(15_591, riding.(false, false))
    refute Prerequisite.met?(15_591, riding.(true, false))
    refute Prerequisite.met?(15_591, riding.(false, true))
  end
end
