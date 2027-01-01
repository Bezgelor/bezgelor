defmodule BezgelorWorld.LiveEvents.WinterfestFerrisWheelStationTest.Steps do
  @moduledoc false
  # Plays the steps before the Ferris Wheel gather, as a group would: the test names a step and the
  # zone succeeds it (`{:public_event, :succeed, ...}`), so the run moves on to the station.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.WinterfestFerrisWheelStationTest do
  @moduledoc """
  The Ferris Wheel station of the SuperMall in the Sky (public event 679, world 3094): the
  group gathers outside at the Ferris Wheel Heights (`4567`, "Everyone gather outside at the
  Ferris Wheel Heights"), and there the station's three objectives open — destroy the Festive
  Slank Nests (`4488`, count 14, 140 s), capture the unique Mall Slank (`4489`, count 1, 60 s)
  and capture the Festive Slanks and Nest Slanks (`4566`, count 20) — the slanks with the Festive
  Catcher, the spell the run puts on the members' tracker, and the nests by pressing them.

  The Ferris Wheel Heights is one of the run's stations: `run.stations` holds its two steps (the
  gather 4567, then the capture 4566) and `run.finished` holds its id, so a run draws it. The
  gather is the station's first step like the Bargain Basement's 4609: it opens when the run
  comes to it, after the stations drawn before it, and a group that walks up to its marker opens
  the rest (`BezgelorWorld.Scripts.Winterfest.FerrisWheel`).

  The run's map of the station (`public_event_definitions.json`) names the capture ability as the
  client's rows give it: Spell4 77191 ("WF14 - PE679 W3094 - Festive Slank PO4478 - Throw") for the
  slanks of 4566 and for the Mall Slank of 4489. The nests carry no ability line: they are Creature2
  units whose own activate spell is 83573 (creature 68124, 68140 and 68141, spell slot 0), so
  pressing a nest casts it and the objective credits the unit through its TargetGroup 12343, as
  every ActivateTargetGroup objective does. The objectives' timers are the client's (`failureTimeMs`
  140000 and 60000); an optional objective that runs out fails on its own and the run goes on.

  Every unit the station counts is placed in the mall's instance by
  `test/live_events/winterfest_ferris_wheel_test.exs`, which fails when one of them stands nowhere.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it.
  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @greeter 4388
  @greeter_marker 49_197

  # The station: its gather step and marker, and the three objectives that open with it.
  @gather 4567
  @gather_marker 49_035
  @captures 4566
  @nests 4488
  @mall_slank 4489

  # The capture abilities the client's rows give: the slanks' throw and the Mall Slank's, and the
  # nests' own activate spell.
  @throw 77_191
  @nest_activate 83_573
  # Creature 68121 Festive Slank and 72562 Nest Slank for 4566, 68123 the Mall Slank for 4489,
  # and the nests of 4488 (a nest's own activate spell is 83573).
  @slanks [68_121, 72_562]
  @mall_slank_unit 68_123
  @nests_units [68_124, 68_140, 68_141]

  defp run_view(zone) do
    case running(zone) do
      nil -> nil
      e -> e[:run]
    end
  end

  # Succeed the steps the drawn run plays before the Ferris Wheel gather. The station is drawn with
  # the others and the run plays it in its drawn place, after whatever it drew before: the gather
  # opens only when its step comes, so a test that wants it open plays what came first.
  defp play_steps_before_gather(zone) do
    steps =
      zone
      |> run_view()
      |> Map.fetch!(:sequence)
      |> Enum.take_while(&(@gather not in &1))

    for step <- steps, id <- step do
      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, id}])

      assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, id)) end, 5_000) ||
               flunk("step #{id} before the gather is #{inspect(objective(zone, id))}")
    end

    _ = Instance.info(zone)
    :ok
  end

  defp definition_json do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/public_event_definitions.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("events")
    |> Enum.find(&(&1["id"] == @event))
  end

  # The definition the zone runs. The station is drawn by chance among the finished stations once
  # more than `run.draw` of them are finished, and this test is about the Ferris Wheel, so it
  # takes the real definition with `run.finished` led by this station: it is drawn in every run, with
  # up to `run.draw - 1` of the others (their steps are succeeded by name, as before the gather).
  defp definition do
    real = BezgelorWorld.PublicEvent.Definitions.get(@event)
    others = Enum.take(real.run.finished -- [@gather], real.run.draw - 1)
    BezgelorWorld.MallRunStations.with_finished(real, [@gather | others])
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_401,
      public_events: [definition()],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisSlanks, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.WinterfestFerrisWheelStationTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp on(zone, id), do: objective(zone, id).count

  # Is `guid` one of the run's members (the summary lists them with their character ids)?
  defp member(members, guid), do: Enum.any?(members, &(&1.guid == guid))

  defp unit(zone, creature_id) do
    [unit | _] = creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0)
    unit
  end

  # How many live units of a Creature2 id stand in the zone.
  defp count(zone, creature_id),
    do: length(creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 100_000.0))

  # A player who has gathered at the Ferris Wheel Heights: the station's three objectives are open.
  # The station's gather is a step of the run, so the run plays whatever it drew before it first
  # (`play_steps_before_gather/1`); then it is the step open on the tracker, and walking to its
  # marker completes it.
  defp at_the_ferris_wheel do
    zone = zone()
    player = enter(zone, connection(), position: wl(47_085), character: [level: 20])
    assert eventually(fn -> match?(%{status: :active}, objective(zone, @greeter)) end, 5_000)

    move(zone, player, wl(@greeter_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @greeter)) end, 5_000) ||
             flunk("the greeting did not complete: #{inspect(objective(zone, @greeter))}")

    # The greeting done, the run plays its stations in the drawn order: the first drawn station's
    # first step opens, and the other station's waits. The Ferris Wheel Heights is a station like
    # the Bargain Basement, so its gather is open now only if this run drew it first.
    stations = run_view(zone).stations
    assert length(stations) == BezgelorWorld.MallRunStations.stations_in_run(definition())
    [first | rest] = stations
    first_step = first |> List.flatten() |> List.first()

    assert eventually(fn -> match?(%{status: :active}, objective(zone, first_step)) end, 5_000) ||
             flunk("the first station did not open: #{inspect(objective(zone, first_step))}")

    for group <- rest do
      waiting = group |> List.flatten() |> List.first()

      assert %{status: :inactive} = objective(zone, waiting),
             "station #{waiting} opened before its turn: #{inspect(objective(zone, waiting))}"
    end

    # (the gather does not open with the run: it waits its turn in the drawn order, and a group
    # plays what was drawn before it)
    if first_step != @gather do
      assert %{status: :inactive} = objective(zone, @gather)
      play_steps_before_gather(zone)
    end

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    move(zone, player, wl(@gather_marker))
    _ = Instance.info(zone)

    assert eventually(fn -> match?(%{status: :succeeded}, objective(zone, @gather)) end, 5_000) ||
             flunk("the Ferris Wheel gather step is #{inspect(objective(zone, @gather))}")

    for id <- [@captures, @nests, @mall_slank] do
      assert eventually(fn -> match?(%{status: :active}, objective(zone, id)) end, 5_000) ||
               flunk("objective #{id} is #{inspect(objective(zone, id))}, not active")
    end

    {zone, player}
  end

  test "the run's map opens the station and names its capture abilities" do
    json = definition_json()

    # The station is one the run draws: its two steps are a station of the pool, and it is
    # finished, so a run may draw it.
    assert [[@gather], [@captures]] in json["run"]["stations"]
    assert @gather in json["run"]["finished"]

    # It is not a goal beside the run: the client's row for the gather is a Main objective like
    # the Bargain Basement's 4609, so the station's steps are the run's steps and no bonus.
    refute @gather in Map.get(json, "bonus", [])
    for id <- [@gather, @captures], do: refute(id in Map.get(json, "not_required", []))

    abilities = Map.get(json, "abilities", %{})

    assert %{"spell4_id" => @throw, "creatures" => slanks} = abilities[to_string(@captures)]
    assert Enum.sort(slanks) == @slanks

    assert %{"spell4_id" => @throw, "creatures" => [@mall_slank_unit]} =
             abilities[to_string(@mall_slank)]

    # A nest carries no ability line: its own activate spell counts it (below).
    refute Map.has_key?(abilities, to_string(@nests))

    # The nest's own activate spell is what the client asks the player to press.
    for nest <- @nests_units do
      assert {:ok, creature} = BezgelorData.Store.get(:creatures_full, nest)
      assert Map.get(creature, :spell4IdActivate00) == @nest_activate
    end

    # The ability is the client's own row, and the objectives' timers are the client's.
    assert {:ok, spell4} = BezgelorData.Store.get(:spells, @throw)
    assert spell4.description =~ "Festive Slank"

    template = Data.template(@event)

    assert %{failure_ms: 140_000, type: :activate_target_group, count: 14} =
             Enum.find(template.objectives, &(&1.id == @nests))

    assert %{failure_ms: 60_000, type: :script, count: 1} =
             Enum.find(template.objectives, &(&1.id == @mall_slank))

    assert %{failure_ms: 0, count: 20} = Enum.find(template.objectives, &(&1.id == @captures))
  end

  test "capturing the slanks and the nests credits the station's objectives" do
    {zone, player} = at_the_ferris_wheel()

    # A second member joins while the objectives are open. The packets so far are the first
    # member's; spent, so what follows is the late member's own.
    collect_packets(300)

    late =
      enter(zone, connection(), position: wl(@gather_marker), id: 7_702, character: [level: 20])

    assert late != player

    # The run goes on with both members: the late one did not reset it, and it finds the
    # capture spell on the tracker, one line per objective that has an ability (reason 3, a
    # public event objective).
    assert eventually(
             fn ->
               r = running(zone)

               r.status == :active and member(r.members_list, player) and
                 member(r.members_list, late)
             end,
             5_000
           ) ||
             flunk("the run is #{inspect(running(zone).members_list)} with the late member in it")

    assert %{status: :active} = objective(zone, @captures)

    shortcuts =
      for {:server_quest_spell_shortcut, data} <- collect_packets(500), do: shortcut(data)

    assert {@throw, 3, @captures, true} in shortcuts
    assert {@throw, 3, @mall_slank, true} in shortcuts
    refute {@throw, 3, @nests, true} in shortcuts

    # A Nest Slank stands in the mall only once a nest is destroyed (`FerrisSlanks`): one nest is pressed
    # first, and its slanks run out.
    first_nest = unit(zone, 68_140)
    move(zone, player, first_nest.entity.position)
    _ = Instance.info(zone)
    Instance.activate_unit(zone, player, first_nest.entity.guid)

    assert eventually(fn -> on(zone, @nests) == 1 and count(zone, 72_562) > 0 end, 5_000) ||
             flunk("the first nest let no Nest Slank out: #{inspect(objective(zone, @nests))}")

    # A Festive Slank and a Nest Slank, captured with the throw: the station's capture step,
    # twice.
    first = unit(zone, 68_121)

    for creature_id <- @slanks do
      target = if creature_id == 68_121, do: first, else: unit(zone, creature_id)
      capture(zone, player, target, @throw, @captures)
    end

    assert on(zone, @captures) == 2

    # A slank counts once (`once_per_unit`, tested in winterfest_ferris_slanks_test.exs): another
    # Festive Slank counts as the third.
    other =
      zone
      |> creatures_of(68_121, {0.0, 0.0, 0.0}, 100_000.0)
      |> Enum.find(&(&1.entity.guid != first.entity.guid))

    capture(zone, player, other, @throw, @captures)
    assert on(zone, @captures) == 3

    # A nest, destroyed by pressing it (its own activate spell 83573): the nests' objective
    # counts it once, and the nest leaves the world, as its activate spell's DespawnUnit row says.
    nest = unit(zone, 68_124)
    move(zone, player, nest.entity.position)
    _ = Instance.info(zone)
    nests = count(zone, 68_124)

    Instance.activate_unit(zone, player, nest.entity.guid)

    assert eventually(fn -> on(zone, @nests) == 2 end, 5_000) ||
             flunk(
               "the nests' objective did not count the nest: #{inspect(objective(zone, @nests))}"
             )

    assert eventually(fn -> count(zone, 68_124) == nests - 1 end, 5_000) ||
             flunk("the destroyed nest stayed in the world")

    # Pressing the same nest again counts nothing: it is gone.
    Instance.activate_unit(zone, player, nest.entity.guid)
    _ = Instance.info(zone)
    _ = collect_packets(500)
    assert on(zone, @nests) == 2
    assert count(zone, 68_124) == nests - 1

    # The unique Mall Slank: its own objective.
    capture(zone, player, unit(zone, @mall_slank_unit), @throw, @mall_slank)

    assert eventually(
             fn -> match?(%{status: :succeeded}, objective(zone, @mall_slank)) end,
             5_000
           ) ||
             flunk("the Mall Slank's objective is #{inspect(objective(zone, @mall_slank))}")

    # The run goes on: the capture step is still open at 3 of its 20.
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  # Use the station's ability on `unit` until objective `id` counts one more. The throw carries a
  # 4 s cooldown of its own and every press waits on the global cooldown, so a capture that
  # follows another is pressed again, as a player waits the cooldowns out.
  defp capture(zone, player, unit, spell4_id, id, tries \\ 20) do
    unit = current(zone, unit)
    lone(zone, unit)
    move(zone, player, unit.entity.position)
    _ = Instance.info(zone)
    press(zone, player, unit, spell4_id, id, on(zone, id), tries)
  end

  # The unit as it stands now (a slank walks on after the test took its snapshot).
  defp current(zone, unit) do
    zone
    |> Instance.creatures_in_range(unit.entity.position, 80.0, true)
    |> Enum.find(unit, &(&1.entity.guid == unit.entity.guid))
  end

  # The catcher takes the 3 nearest slanks within 5 m of its point (constraints 277), and a client's throw at a
  # slank lands on every one beside it. A test of one catch stands the others away from the one it throws at
  # (the throw tests place them as they want).
  defp lone(zone, unit) do
    {x, y, z} = here = unit.entity.position

    others =
      for id <- @slanks ++ [@mall_slank_unit],
          c <- creatures_of(zone, id, here, 7.0),
          c.entity.guid != unit.entity.guid,
          do: c.entity.guid

    for {guid, i} <- Enum.with_index(others) do
      at = {x + 40.0 + i * 3.0, y, z}

      Instance.update_creature(zone, guid, fn creature ->
        ai = %{
          creature.ai
          | state: :idle,
            wander_enabled: false,
            patrol_enabled: false,
            patrol_waypoints: [],
            movement_path: [],
            movement_start_time: nil,
            patrol_pause_until: nil
        }

        %{creature | ai: ai, entity: %{creature.entity | position: at}}
      end)
    end

    _ = Instance.info(zone)
    :ok
  end

  defp press(zone, player, unit, spell4_id, id, before, tries) do
    # (The client sends the point it throws at, and the catcher takes the slanks round that point. Without one the
    # server takes those round the player. The cooldown can make this the third press, 5 s on, and the slanks walk.)
    unit = current(zone, unit)
    lone(zone, unit)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: spell4_id,
      target_id: unit.entity.guid,
      client_cast_id: 100 + tries,
      ground_position: unit.entity.position
    })

    cond do
      eventually(fn -> on(zone, id) != before end, 2_000) ->
        assert on(zone, id) == before + 1,
               "objective #{id} counted more than once: #{inspect(objective(zone, id))}"

        :ok

      tries > 1 ->
        Process.sleep(400)
        press(zone, player, unit, spell4_id, id, before, tries - 1)

      true ->
        flunk("objective #{id} never counted the use: #{inspect(objective(zone, id))}")
    end
  end

  # Move an open objective's clock back `by_ms`: the zone ticks the public events off the monotonic
  # clock, and this is the clock an objective was activated at.
  defp age_objectives({world_id, instance_id} = zone, ids, by_ms) do
    Instance.via_tuple(world_id, instance_id)
    |> :sys.replace_state(fn state ->
      public_events = Map.fetch!(state, :public_events)
      event = Map.fetch!(public_events.events, @event)

      objectives =
        Map.new(event.objectives, fn {id, o} ->
          if id in ids, do: {id, %{o | activated_at: o.activated_at - by_ms}}, else: {id, o}
        end)

      events = Map.put(public_events.events, @event, %{event | objectives: objectives})
      Map.put(state, :public_events, %{public_events | events: events})
    end)

    _ = Instance.info(zone)
    :ok
  end

  test "the nests' timer runs out at 140 s and the Mall Slank's at 60 s, and the run goes on" do
    {zone, _player} = at_the_ferris_wheel()
    assert %{status: :active} = objective(zone, @nests)
    assert %{status: :active} = objective(zone, @mall_slank)

    # A second short of their timers, both are still open.
    age_objectives(zone, [@nests], 139_000)

    assert eventually(fn -> match?(%{status: :active}, objective(zone, @nests)) end, 3_000) ||
             flunk("the nests' objective closed early: #{inspect(objective(zone, @nests))}")

    age_objectives(zone, [@mall_slank], 59_000)
    assert %{status: :active} = objective(zone, @mall_slank)

    # Past them, each fails on its own, and the run is not failed with them.
    age_objectives(zone, [@nests], 2_000)

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @nests)) end, 3_000) ||
             flunk("the nests' objective did not run out: #{inspect(objective(zone, @nests))}")

    age_objectives(zone, [@mall_slank], 2_000)

    assert eventually(fn -> match?(%{status: :failed}, objective(zone, @mall_slank)) end, 3_000) ||
             flunk(
               "the Mall Slank's objective did not run out: #{inspect(objective(zone, @mall_slank))}"
             )

    assert %{status: :active} = running(zone)
    assert %{status: :active} = objective(zone, @captures)
    assert script_errors(zone) == []
  end

  # ServerQuestSpellShortcut: the Spell4 id (18 bits), the reason (3), the source (u32), the add flag.
  defp shortcut(data) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(data)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source_id, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    {spell4_id, reason, source_id, add == 1}
  end
end
