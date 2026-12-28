defmodule BezgelorWorld.Quest.StepUnitsTest do
  @moduledoc """
  The units that stay in a player's view because an open step of their log needs them
  (`Zone.VisibilityGates.stand_ins/3`) are found from what the zone keeps of the steps and the creatures it was asked about
  (`Quest.StepUnits`). They are the ones the answer without any memory gives (`Asked`, the code as it was before):
  for every step of every quest, whatever was asked before, with the live events on and off, and after everything that
  can change an answer in a running server.

  Orders and halves are random, from the test run's seed.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Build
  alias BezgelorData.{Derived, QuestHoldouts, Store}
  alias BezgelorWorld.{DesignedSpawns, LiveEvents}
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations, StepUnits}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @moduletag timeout: 900_000
  @accepted 1
  @achieved 2
  @completed 3

  defmodule Asked do
    @moduledoc "Every hidden creature asked about every open step, at each look."
    alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog, Relations}

    def stand_ins(hidden_ids, shown_ids, log) do
      active = QuestLog.active(log)

      receivers =
        for %{id: quest_id, state: 2} <- active,
            {:ok, info} <- [Info.get(quest_id)],
            not Info.communicator_received?(info),
            ids = Relations.receivers(quest_id),
            not Enum.any?(ids, &MapSet.member?(shown_ids, &1)),
            id <- ids,
            MapSet.member?(hidden_ids, id),
            do: id

      targets =
        for %{id: quest_id, state: 1} <- active,
            {:ok, info} <- [Info.get(quest_id)],
            {objective, index} <- Enum.with_index(info.objectives),
            QuestLog.objective_active?(log, quest_id, index),
            needed = Enum.filter(hidden_ids, &names?(objective, &1)),
            needed != [],
            not Enum.any?(shown_ids, &names?(objective, &1)),
            id <- needed,
            do: id

      MapSet.new(receivers ++ targets)
    end

    def names?(objective, creature_id) do
      groups = Relations.target_groups(creature_id)

      Enum.any?(
        [:kill, :activate, :interact],
        &ObjectiveRules.matches?(objective, {&1, creature_id}, groups)
      )
    end
  end

  # -- worlds and logs ---------------------------------------------------------------------------

  # The gates of a world as its zone indexes them, and the creatures that stand there; `:every`: of all worlds with
  # creatures together, the captured ones and those with units of our own.
  defp world(:every) do
    captured = for zone <- Store.get_all_spawn_zones(), do: zone.world_id

    for id <- Enum.uniq(captured ++ Map.keys(DesignedSpawns.all())),
        world = world(id),
        reduce: %{gates: %{}, present: MapSet.new()} do
      all ->
        %{
          gates: Map.merge(all.gates, world.gates),
          present: MapSet.union(all.present, world.present)
        }
    end
  end

  defp world(world_id) do
    {_count, cs} = Creatures.load_spawns(Creatures.new(world_id))
    gates = VisibilityGates.index(cs)

    %{
      gates: Map.filter(gates, fn {id, _} -> is_integer(id) end),
      present: cs |> Creatures.units_by_creature() |> Map.keys() |> MapSet.new()
    }
  end

  defp gated(%{gates: gates}), do: gates |> Map.keys() |> MapSet.new()

  # A log with this quest at its step `index`: the steps before it done.
  defp at_step(%{id: id, objectives: objectives}, index) do
    done =
      for {o, i} <- Enum.with_index(objectives),
          do: if(i < index, do: max(Info.max_progress(o), 1), else: 0)

    QuestLog.new([%{id: id, state: @accepted, flags: 2, objectives: done}])
  end

  defp in_state(%{id: id, objectives: objectives}, state) do
    done = for o <- objectives, do: max(Info.max_progress(o), 1)
    QuestLog.new([%{id: id, state: state, flags: 2, objectives: done}])
  end

  defp quests,
    do: for(%{id: id} <- Store.list(:quests), {:ok, info} <- [Info.get(id)], do: info)

  # The looks are one process's, one after the other, as a zone's are; what they are compared with keeps nothing and
  # is worked out beside it.
  # Each look is `{n, log, what}`: `sides[n]` is the hidden and the shown creatures.
  defp assert_same_looks(sides, looks) do
    answers =
      for {n, log, what} <- looks do
        {hidden, shown} = sides[n]
        {n, log, what, VisibilityGates.stand_ins(hidden, shown, log)}
      end

    answers
    |> Enum.chunk_every(200)
    |> Stream.map(&{Map.take(sides, for({n, _, _, _} <- &1, do: n)), &1})
    |> Task.async_stream(
      fn {sides, chunk} ->
        for {n, log, what, answer} <- chunk,
            {hidden, shown} = sides[n],
            asked = Asked.stand_ins(hidden, shown, log),
            asked != answer,
            do: {what, kept: Enum.sort(answer), asked: Enum.sort(asked)}
      end,
      timeout: :infinity
    )
    |> Enum.flat_map(fn {:ok, different} -> different end)
    |> then(&assert(&1 == [], "#{length(&1)} looks differ: #{inspect(Enum.take(&1, 5))}"))

    Enum.count(answers, fn {_, _, _, answer} -> MapSet.size(answer) > 0 end)
  end

  # -- the same answers --------------------------------------------------------------------------

  # (The hidden units are few in most worlds: those of all of them are looked at together.)
  for world_id <- [51, 22, :every] do
    test "every step of every quest, handed in and given up too, world #{world_id}" do
      world = world(unquote(world_id))
      gated = gated(world)
      assert MapSet.size(gated) > 20

      # One side in four with all of them hidden, the others with a part: what one player's log hides is not what the
      # next one's does. In every second a part of the creatures isn't there at all: units come and go.
      sides =
        for n <- 1..40, into: %{} do
          hidden =
            if rem(n, 4) == 0,
              do: gated,
              else: gated |> Enum.take_random(:rand.uniform(MapSet.size(gated))) |> MapSet.new()

          gone =
            if rem(n, 2) == 0,
              do: MapSet.new(),
              else: Enum.filter(world.present, fn _ -> :rand.uniform(3) == 1 end) |> MapSet.new()

          here = MapSet.difference(world.present, gone)
          {n, {MapSet.difference(hidden, gone), MapSet.difference(here, hidden)}}
        end

      looks =
        for info <- Enum.shuffle(quests()),
            {log, step} <-
              Enum.shuffle(
                [
                  {in_state(info, @achieved), :achieved},
                  {in_state(info, @completed), :completed},
                  {QuestLog.new(), :given_up}
                ] ++ for({_, i} <- Enum.with_index(info.objectives), do: {at_step(info, i), i})
              ),
            do: {:rand.uniform(40), log, {info.id, step}}

      assert length(looks) > 15_000
      assert assert_same_looks(sides, looks) > 50
    end
  end

  test "what mixed logs really hide, with every live event on, off and by the calendar" do
    overrides = LiveEvents.overrides()
    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, overrides) end)
    world = world(51)
    gated = gated(world)

    # Quests with a step that names a gated creature, and others.
    named =
      for info <- quests(),
          Enum.any?(info.objectives, &(&1.data in gated)),
          do: info

    assert length(named) > 20

    hidden_by = fn events ->
      set = Map.new(LiveEvents.definitions(), &{&1.id, events})

      Application.put_env(
        :bezgelor_world,
        :live_event_overrides,
        if(events == :auto, do: %{}, else: set)
      )

      for n <- 1..400 do
        held =
          Enum.take_random(named, :rand.uniform(8)) ++
            Enum.take_random(quests(), :rand.uniform(15))

        log =
          held
          |> Enum.uniq_by(& &1.id)
          |> Enum.map(fn info ->
            %{
              id: info.id,
              state: Enum.random([1, 1, 1, 2, 3]),
              flags: 2,
              objectives: for(o <- info.objectives, do: Enum.random(0..max(o.count, 1)))
            }
          end)
          |> QuestLog.new()

        hidden =
          for {id, gate} <- world.gates,
              not VisibilityGates.shown?(gate, log),
              into: MapSet.new(),
              do: id

        {hidden, log, {events, n}}
      end
    end

    # One process looks at all of them: what it kept with the events on answers with them off.
    looks = Enum.flat_map([:on, :off, :auto, :on], hidden_by)
    looks = for {{hidden, log, what}, n} <- Enum.with_index(looks), do: {n, hidden, log, what}

    sides =
      for {n, hidden, _, _} <- looks,
          into: %{},
          do: {n, {hidden, MapSet.difference(world.present, hidden)}}

    assert assert_same_looks(sides, for({n, _, log, what} <- looks, do: {n, log, what})) > 50
  end

  # -- what is asked ------------------------------------------------------------------------------

  defp asked(fun) do
    :erlang.trace_pattern({StepUnits, :names?, 2}, true, [:call_count])
    :erlang.trace_pattern({StepUnits, :names?, 2}, :restart, [:call_count])
    result = fun.()
    {:call_count, n} = :erlang.trace_info({StepUnits, :names?, 2}, :call_count)
    :erlang.trace_pattern({StepUnits, :names?, 2}, false, [:call_count])
    {n, result}
  end

  # A look of a player with many quests held, half of them with a step that names a gated creature.
  defp full_look do
    world = world(51)
    hidden = gated(world)

    {named, others} =
      Enum.split_with(quests(), fn i -> Enum.any?(i.objectives, &(&1.data in hidden)) end)

    log =
      (Enum.take(named, 8) ++ Enum.take(others, 8))
      |> Enum.map(&%{id: &1.id, state: @accepted, flags: 2, objectives: [0, 0, 0, 0, 0, 0]})
      |> QuestLog.new()

    {hidden, MapSet.difference(world.present, hidden), log}
  end

  test "a second look asks nothing, and the first no more than a look without a memory" do
    {hidden, shown, log} = full_look()
    look = fn -> VisibilityGates.stand_ins(hidden, shown, log) end
    {first, answer} = asked(look)
    assert first > 1_000
    assert {0, ^answer} = asked(look)

    open =
      for %{id: id} <- QuestLog.active(log),
          {:ok, info} <- [Info.get(id)],
          {o, i} <- Enum.with_index(info.objectives),
          QuestLog.objective_active?(log, id, i),
          do: o

    most =
      for o <- open, reduce: 0 do
        n ->
          served = Enum.find_index(shown, &Asked.names?(o, &1)) || MapSet.size(shown)
          named? = Enum.any?(hidden, &Asked.names?(o, &1))
          n + MapSet.size(hidden) + if named?, do: served + 1, else: 0
      end

    # (The shown ones are asked in another order than a set's, so the count is not the same to one.)
    assert first <= 2 * most

    # What is kept: the creatures of a continent and the steps, some hundred kilobytes.
    words = for k <- [:hidden, :shown], do: :erts_debug.size(Process.get({StepUnits, k}))
    assert Enum.sum(words) * 8 < 2_000_000
  end

  test "a creature the zone has not had before is asked about with the steps it knows" do
    {hidden, shown, log} = full_look()
    answer = VisibilityGates.stand_ins(hidden, shown, log)
    assert [new | _] = Enum.sort(answer)

    before = Task.async(fn -> looked(MapSet.delete(hidden, new), shown, log, hidden) end)
    assert Task.await(before, 60_000) == {MapSet.delete(answer, new), answer}
  end

  # In a process of its own, with nothing kept: a look without one of the creatures, then one with all of them.
  defp looked(fewer, shown, log, all),
    do: {
      VisibilityGates.stand_ins(fewer, shown, log),
      VisibilityGates.stand_ins(all, shown, log)
    }

  test "a creature that comes into view serves the step, and one that goes serves it no more" do
    {hidden, shown, log} = full_look()

    # A step whose hidden unit is not served by the others, and that unit's twin shown.
    assert [unit | _] = hidden |> VisibilityGates.stand_ins(shown, log) |> Enum.sort()
    others = MapSet.delete(hidden, unit)

    for shown_too <- [MapSet.new(), MapSet.new([unit]), MapSet.new(), MapSet.new([unit])] do
      shown = MapSet.union(shown, shown_too)
      hidden = if MapSet.size(shown_too) == 0, do: hidden, else: others

      assert VisibilityGates.stand_ins(hidden, shown, log) ==
               Asked.stand_ins(hidden, shown, log)
    end
  end

  # -- what can change an answer in a running server ------------------------------------------------

  # A step with a hidden unit that nothing else serves, found by its TargetGroup alone.
  defp group_step do
    world = world(51)
    hidden = gated(world)

    Enum.find_value(quests(), fn info ->
      Enum.find_value(Enum.with_index(info.objectives), fn {o, i} ->
        log = at_step(info, i)

        units =
          if o.data == 0 and Map.get(o, :target_group, 0) != 0,
            do: Enum.filter(hidden, &Asked.names?(o, &1)),
            else: []

        if units != [] and QuestLog.objective_active?(log, info.id, i) do
          hidden = MapSet.new(units)
          %{objective: o, log: log, hidden: hidden, shown: MapSet.new([1])}
        end
      end)
    end) || flunk("no such step")
  end

  defp both(%{hidden: hidden, shown: shown, log: log}),
    do: {VisibilityGates.stand_ins(hidden, shown, log), Asked.stand_ins(hidden, shown, log)}

  defp assert_stays(step) do
    assert {same, same} = both(step)
    assert same == step.hidden
  end

  defp assert_gone(step) do
    assert {same, same} = both(step)
    assert same == MapSet.new()
  end

  test "a reload of the scripts: the steps they do themselves" do
    step = group_step()
    index = :persistent_term.get({Registry, :index}, nil) || Registry.rebuild()
    on_exit(fn -> Registry.rebuild() end)
    assert_stays(step)

    owned = MapSet.put(index.owned_objectives, step.objective.id)
    :persistent_term.put({Registry, :index}, %{index | owned_objectives: owned})
    assert_gone(step)

    Registry.rebuild()
    assert_stays(step)
  end

  # No creature is in a TargetGroup any more.
  defp without_groups, do: :persistent_term.put({Relations, :target_groups}, %{})

  test "a load of the data" do
    step = group_step()

    on_exit(fn ->
      Relations.reset()
      if Derived.generation() == nil, do: Derived.loaded()
    end)

    assert_stays(step)

    Derived.loading()
    # (While it is under way nothing is kept.)
    assert_stays(step)
    without_groups()
    assert_gone(step)
    Relations.reset()
    assert_stays(step)
    without_groups()
    Derived.loaded()
    assert_gone(step)

    Derived.loading()
    Relations.reset()
    Derived.loaded()
    assert_stays(step)
  end

  test "another build loaded into the running server" do
    step = group_step()
    build = Build.id()

    on_exit(fn ->
      Relations.reset()
      Build.put(build)
    end)

    assert_stays(step)
    without_groups()
    Build.put("another00")
    assert_gone(step)
  end

  test "one module of the rules loaded into the running server, the build's name unchanged" do
    step = group_step()
    {module, code, file} = :code.get_object_code(QuestHoldouts)

    on_exit(fn ->
      Relations.reset()
      {:module, ^module} = :code.load_binary(module, file, code)
    end)

    assert_stays(step)
    without_groups()
    # (Nothing says so: this is the answer kept.)
    assert {kept, _asked} = both(step)
    assert kept == step.hidden

    load_changed(module)
    assert_gone(step)
  end

  # The module's own source with one function more: other code by its md5, the same answers.
  defp load_changed(module) do
    source = to_string(module.module_info(:compile)[:source])
    head = "defmodule #{inspect(module)} do\n"
    before = module.module_info(:md5)
    text = File.read!(source)
    assert text =~ head
    options = Code.compiler_options(ignore_module_conflict: true)

    try do
      text
      |> String.replace(head, head <> "def loaded_by_a_test, do: true\n", global: false)
      |> Code.compile_string(source)
    after
      Code.compiler_options(options)
    end

    assert module.module_info(:md5) != before
  end

  test "a setting that switches a step's units" do
    for {objective_id, switch} <- [
          {12_905, :laveka_totem_stand_in},
          {14_398, :genetic_probe_credit},
          {14_588, :genetic_probe_credit}
        ] do
      assert ObjectiveRules.switched?(objective_id)
      before = Application.fetch_env(:bezgelor_world, switch)

      on_exit(fn ->
        case before do
          {:ok, value} -> Application.put_env(:bezgelor_world, switch, value)
          :error -> Application.delete_env(:bezgelor_world, switch)
        end
      end)

      {info, index} =
        Enum.find_value(quests(), fn info ->
          index = Enum.find_index(info.objectives, &(&1.id == objective_id))
          if index, do: {info, index}
        end)

      Application.put_env(:bezgelor_world, switch, true)
      units = ObjectiveRules.designed_use_units(objective_id)
      hidden = MapSet.new(units)
      step = %{log: at_step(info, index), hidden: hidden, shown: MapSet.new([1])}
      {on, on_asked} = both(step)
      Application.put_env(:bezgelor_world, switch, false)
      {off, off_asked} = both(step)
      Application.put_env(:bezgelor_world, switch, true)

      assert {on, off} == {on_asked, off_asked}
      assert both(step) == {on, on}
      assert MapSet.size(on) > MapSet.size(off), "#{switch} switches nothing for #{objective_id}"
    end
  end
end
