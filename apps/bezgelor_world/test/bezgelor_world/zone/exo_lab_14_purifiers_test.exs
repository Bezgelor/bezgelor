defmodule BezgelorWorld.Zone.ExoLab14PurifiersTest do
  @moduledoc """
  Breaching Security (4828), "Eliminate the Purifiers inside Exo-Lab 14" (6883): the Purifiers come only once the
  Avatar Control Panel is used. Purifier Mark I steps out of its chamber, walks to the middle of the room and turns
  hostile; once it is dead, Purifier Mark II does the same (`Scripts.ExoLab14Purifiers`; a retail recording and a client
  test). A player whose panel step is done and whose Purifier step is not finds them when they come into the room.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.ExoLab14Purifiers

  @quest 4828
  @mark_1 21_009
  @mark_2 21_571
  @hostile 763
  @event 245

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    # The script's timeline (12 s to Mark I, 18 s to Mark II, the walks) at a tenth of its length.
    Application.put_env(:bezgelor_world, :exo_lab_14_time_scale, 0.1)

    on_exit(fn ->
      MemoryStore.reset(id)
      Application.delete_env(:bezgelor_world, :exo_lab_14_time_scale)
    end)

    # The map scripts of world 51 as production binds them (`Script.Registry`).
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp quest(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp objective(zone, id),
    do: public_events(zone)[@event].objective_states |> Enum.find(&(&1.id == id))

  defp all(zone, creature_id),
    do: creatures_of(zone, creature_id, ExoLab14Purifiers.middle(), 80.0)

  test "no Purifier and no event before the panel is used, even with the panel step done", %{
    id: id,
    zone: zone
  } do
    # A client test: the event started by itself for a player whose panel step was done.
    quest(id, [1, 0, 0])

    enter(zone, connection(),
      id: id,
      position: ExoLab14Purifiers.middle(),
      character: [level: 14],
      health: 50_000
    )

    Process.sleep(3_500)
    assert all(zone, @mark_1) == []
    assert all(zone, @mark_2) == []
    assert is_nil(public_events(zone)[@event])

    # The panel step without its event (a logout mid-event) goes back, so the panel can be used again.
    assert eventually(
             fn ->
               match?(
                 %{objectives: [0, 0 | _]},
                 Enum.find(MemoryStore.load(id), &(&1.id == @quest))
               )
             end,
             5_000
           ),
           "the panel step did not go back"
  end

  test "the event's definition leaves it to the script: started by the panel only, no units of its own" do
    # A generated open-world definition started the event when a player came near and spawned a Purifier of its own
    # (BezgelorWorld.PublicEvent.Definitions); the hand-written one replaces it.
    definition = BezgelorWorld.PublicEvent.Definitions.get(@event)
    assert %{kind: :script} = definition.start
    assert definition.objective_spawns == %{}
    assert definition.spawns == []
    assert definition.sequence == []
  end

  test "the timeline: each Purifier appears under the avatar's beam and walks 8 s later" do
    for {phase, appear, walk} <- [{:mark_1, 12_000, 20_000}, {:mark_2, 18_000, 26_000}] do
      steps = ExoLab14Purifiers.timeline()[phase]
      assert {appear, :appear} in steps
      assert {walk, :walk} in steps
    end
  end

  test "the Purifiers have abilities besides their swings (Jabbithole's list), none held back" do
    alias BezgelorWorld.Zone.CreatureAbilityRotation

    for creature_id <- [@mark_1, @mark_2] do
      assert CreatureAbilityRotation.held_back(creature_id, []) == []
      ids = for a <- CreatureAbilityRotation.for_creature(creature_id, []), do: a.spell4_id

      assert Enum.sort(ids) == [39_430, 46_809, 46_845],
             "creature #{creature_id}: #{inspect(ids)}"
    end
  end

  test "after the panel: Mark I comes from its chamber, turns hostile in the middle; Mark II follows its death",
       %{id: id, zone: zone} do
    quest(id, [0, 0, 0])

    guid =
      enter(zone, connection(),
        id: id,
        position: ExoLab14Purifiers.middle(),
        character: [level: 14],
        health: 500_000
      )

    # Walk up to the Avatar Control Panel and use it.
    assert [panel] = creatures_of(zone, 22_115, ExoLab14Purifiers.middle(), 40.0)
    {px, py, pz} = panel.entity.position
    BezgelorWorld.Zone.Instance.player_relocated(zone, guid, {px + 1.0, py, pz}, {0.0, 0.0, 0.0})
    _ = BezgelorWorld.Zone.Instance.info(zone)
    BezgelorWorld.Zone.Instance.activate_unit(zone, guid, panel.entity.guid, :plain)

    assert [first] =
             eventually(fn -> match?([_], all(zone, @mark_1)) and all(zone, @mark_1) end, 5_000)

    assert first.entity.faction != @hostile, "hostile before it reached the middle"

    # Until then nobody can hurt it: it is a kill target all the same (`Faction.kill_target?/1`), so its script keeps it safe.
    assert BezgelorWorld.Faction.kill_target?(@mark_1)

    assert damage(zone, first.entity.guid, guid, 10_000_000) == {:error, :invulnerable},
           "Mark I could be hurt before it reached the middle"

    assert eventually(fn -> public_events(zone)[@event] end, 3_000), "the event did not start"
    assert %{status: :active} = objective(zone, 4681)
    assert all(zone, @mark_2) == []

    assert eventually(
             fn -> match?([%{entity: %{faction: @hostile}}], all(zone, @mark_1)) end,
             20_000
           ),
           "Mark I did not turn hostile in the middle"

    assert %{status: :succeeded} = objective(zone, 4681)
    assert %{status: :active} = objective(zone, 978)

    [first] = all(zone, @mark_1)
    damage(zone, first.entity.guid, guid, 10_000_000)

    assert eventually(fn -> match?([_], all(zone, @mark_2)) end, 5_000),
           "Mark II did not come after Mark I died"

    assert %{status: :succeeded} = objective(zone, 978)
    assert %{status: :active} = objective(zone, 4682)

    assert eventually(
             fn -> match?([%{entity: %{faction: @hostile}}], all(zone, @mark_2)) end,
             30_000
           )

    assert %{status: :active} = objective(zone, 979)
    [second] = all(zone, @mark_2)
    damage(zone, second.entity.guid, guid, 10_000_000)

    assert eventually(fn -> match?(%{status: :active}, objective(zone, 980)) end, 5_000),
           "the panel step did not open after Mark II died"
  end

  test "a run nobody is in ends after 30 s: its units and its panel step go together", %{
    id: id,
    zone: zone
  } do
    # A client test: the step went back while the run waited for the zone's 3-minute reset.
    quest(id, [0, 0, 0])

    guid =
      enter(zone, connection(),
        id: id,
        position: ExoLab14Purifiers.middle(),
        character: [level: 14],
        health: 500_000
      )

    assert [panel] = creatures_of(zone, 22_115, ExoLab14Purifiers.middle(), 40.0)
    {px, py, pz} = panel.entity.position
    BezgelorWorld.Zone.Instance.player_relocated(zone, guid, {px + 1.0, py, pz}, {0.0, 0.0, 0.0})
    _ = BezgelorWorld.Zone.Instance.info(zone)

    # (`:cast`, as the client sends it for a unit with an activate spell: the use counts for the panel step)
    BezgelorWorld.Zone.Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)

    steps = fn ->
      Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && Enum.take(&1.objectives, 3)))
    end

    assert eventually(fn -> steps.() == [1, 0, 0] end, 8_000),
           "the panel did not count: #{inspect(steps.())}"

    assert eventually(fn -> match?([_], all(zone, @mark_1)) end, 5_000), "no Mark I"

    # Off to the lab's door on the surface, 230 m away (the time scale makes the 30 s 3 s).
    BezgelorWorld.Zone.Instance.player_relocated(
      zone,
      guid,
      {4872.0, -1063.5, -4229.0},
      {0.0, 0.0, 0.0}
    )

    assert eventually(fn -> all(zone, @mark_1) == [] end, 12_000), "Mark I stayed"
    assert creatures_of(zone, 18_412, ExoLab14Purifiers.middle(), 80.0) == []

    assert eventually(fn -> steps.() == [0, 0, 0] end, 5_000),
           "the panel step did not go back: #{inspect(steps.())}"
  end

  # The panel's use as the client sends it (`:cast`), which counts for the quest.
  defp use_panel(zone, guid) do
    [panel] = creatures_of(zone, 22_115, ExoLab14Purifiers.middle(), 40.0)
    {px, py, pz} = panel.entity.position
    BezgelorWorld.Zone.Instance.player_relocated(zone, guid, {px + 1.0, py, pz}, {0.0, 0.0, 0.0})
    _ = BezgelorWorld.Zone.Instance.info(zone)
    BezgelorWorld.Zone.Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)
  end

  defp steps(id),
    do:
      Enum.find_value(
        MemoryStore.load(id),
        &(&1.id == @quest && {&1.state, Enum.take(&1.objectives, 3)})
      )

  # The lines the client was told to look up, until 2 s pass without a packet.
  defp said do
    for {:server_story_text_unit, data} <- collect_packets(2_000) do
      {:ok, text_id, _} =
        data
        |> BezgelorProtocol.PacketReader.new()
        |> BezgelorProtocol.PacketReader.read_bits(32)

      text_id
    end
  end

  defp kill(zone, guid, creature_id) do
    assert eventually(
             fn -> match?([%{entity: %{faction: @hostile}}], all(zone, creature_id)) end,
             30_000
           ),
           "creature #{creature_id} did not turn hostile"

    [purifier] = all(zone, creature_id)
    damage(zone, purifier.entity.guid, guid, 10_000_000)
  end

  test "the last use of the panel: the avatar says its last line and leaves; the event rests for who was paid",
       %{id: id, zone: zone} do
    quest(id, [0, 0, 0])

    guid =
      enter(zone, connection(),
        id: id,
        position: ExoLab14Purifiers.middle(),
        character: [level: 14],
        health: 500_000
      )

    avatar = fn -> creatures_of(zone, 18_412, ExoLab14Purifiers.middle(), 80.0) end

    use_panel(zone, guid)
    kill(zone, guid, @mark_1)
    kill(zone, guid, @mark_2)

    assert eventually(fn -> match?(%{status: :active}, objective(zone, 980)) end, 5_000)
    assert [_] = avatar.()
    _ = collect_packets(200)
    # From here at its own pace: the avatar's 6 s, and the event's rest of 5 minutes.
    Application.put_env(:bezgelor_world, :exo_lab_14_time_scale, 1.0)

    use_panel(zone, guid)

    # The use achieves the quest before the script hears of it, so the script finds it at 2, not 1.
    assert eventually(fn -> match?({2, [_, _, 1]}, steps(id)) end, 8_000), inspect(steps(id))
    assert 315_191 in said(), "the avatar did not say its last line"
    assert eventually(fn -> avatar.() == [] end, 15_000), "the avatar stayed after its shutdown"

    # The use completed the event: a finished one stays listed with its result (`Zone.PublicEvents.summaries/1`), one
    # that still runs or was started again would be `:active` there.
    done = public_events(zone)[@event]
    assert %{status: :success, medals: %{^id => _tier}} = done
    assert %{status: :succeeded, count: 1} = objective(zone, 980)
    assert %{rested: %{^id => _until}} = script_state(zone, "ExoLab14Purifiers")

    # Dropped and taken again (here: back in the lab with the quest at its start): the panel does not start the event
    # for a player it has just paid.
    BezgelorWorld.Zone.Instance.leave(zone, guid)
    _ = BezgelorWorld.Zone.Instance.info(zone)
    quest(id, [0, 0, 0])

    guid =
      enter(zone, connection(),
        id: id,
        position: ExoLab14Purifiers.middle(),
        character: [level: 14],
        health: 500_000
      )

    _ = collect_packets(500)
    use_panel(zone, guid)
    _ = await_packet(:server_chat, 8_000)
    # No new run: still the one that was paid.
    assert %{status: :success} = again = public_events(zone)[@event]
    assert again.finished_at == done.finished_at
    assert avatar.() == []
    assert eventually(fn -> steps(id) == {1, [0, 0, 0]} end, 5_000), "the panel step stayed done"
  end

  test "another player's run does not make a player wait whose own quest still needs the Purifiers" do
    alias BezgelorCore.Entity
    alias BezgelorWorld.Script.Context

    player = fn guid, objectives ->
      {%Entity{
         guid: guid,
         type: :player,
         name: "P",
         level: 14,
         position: {5036.5, -1229.1, -4218.75}
       },
       %{
         character: %{id: guid},
         quests: %{quests: %{@quest => %{state: 1, objectives: objectives}}}
       }}
    end

    # 1 started the run and dropped back to its first step, 2 has done the Purifiers, 3 waits for them.
    players = %{
      1 => player.(1, [0, 0, 0]),
      2 => player.(2, [1, 1, 0]),
      3 => player.(3, [0, 0, 0])
    }

    zone = %{
      entities: Map.new(players, fn {g, {e, _}} -> {g, e} end),
      player_info: Map.new(players, fn {g, {_, i}} -> {g, i} end),
      zone_id: 51,
      instance_id: 1
    }

    ctx = Context.new(zone, :key, nil, %{starter: 1}, nil, %{}, 1_000)

    assert {[], %{rested: rested}} =
             ExoLab14Purifiers.on_public_event_finish(@event, :success, ctx)

    assert rested |> Map.keys() |> Enum.sort() == [1, 2]
  end

  test "the event's reset or failure clears the room" do
    # The zone resets an event nobody has been in for its idle time (Zone.PublicEvents, as every event); a player who
    # ran off or logged out left it at once, with its tracker.
    # On a reset or a failure the script runs these and takes the panel step back (the first test
    # shows that step going back).
    actions = ExoLab14Purifiers.clear()
    assert {:despawn, {:alive, {:spawned, :mark_1}}} in actions
    assert {:despawn, {:alive, {:spawned, :mark_2}}} in actions
    assert {:despawn, {:alive, {:spawned, :avatar}}} in actions

    assert ExoLab14Purifiers.on_public_event_finish(1, :reset, nil) == :ok
  end
end
