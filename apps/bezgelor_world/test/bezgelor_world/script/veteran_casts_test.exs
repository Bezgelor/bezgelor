defmodule BezgelorWorld.Script.VeteranCastsTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, ctx),
    do: on_signal(:spawn, {creature_id, position, 691}, ctx)

  def on_signal(:spawn, {creature_id, position, faction}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: 50, faction: faction}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.VeteranCastsTest do
  @moduledoc """
  An enemy whose document names a normal creature only is that creature on veteran too, and there it has the casts
  written for veteran (`EncounterSpec.for_run/2`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, EncounterSpec, Registry}
  alias BezgelorWorld.Script.VeteranCastsTest.Driver

  @sturdy 100_000_000
  @at {0.0, 0.0, 0.0}

  # Esper Moko of the Siege of Tempest Refuge: Unstable Vision is her veteran cast, Shadow Quake one of both.
  @moko 22_166
  @unstable_vision 52_776

  # Creature => what it casts on veteran alone.
  @veteran_only %{
    # The Siege of Tempest Refuge
    22_166 => ["Unstable Vision"],
    22_167 => ["Living Fireball (veteran)"],
    22_169 => ["Shadow Cage"],
    22_176 => ["Sound Tunnel", "Sound Blast"],
    22_199 => ["Assault Probes"],
    22_244 => ["Bomb Threat"],
    # The Malgrave Trail
    19_296 => ["Ground Slam"],
    19_457 => ["Buzzbing Rush"],
    19_501 => ["Furious Swing"],
    19_523 => ["Thundering Slam"],
    19_528 => ["Thundering Slam"],
    32_495 => ["Snap Trap"],
    33_073 => ["Lateral Slice", "Rending Wave"],
    33_399 => ["Fissure Charge"],
    # War of the Wilds
    25_735 => ["Decoy"],
    26_118 => ["Cone of Cold"]
  }

  defp args_of(creature_id) do
    assert [args] =
             for(
               {_module, %{abilities: _} = args} <- Registry.lookup(:creature, creature_id),
               do: args
             ),
           "creature #{creature_id} is not bound to one encounter script"

    args
  end

  defp names(spec), do: Enum.map(spec.abilities, & &1.name)

  test "the casts written for veteran are the veteran run's alone, and nobody's script runs twice" do
    for {creature_id, casts} <- @veteran_only do
      args = args_of(creature_id)
      normal = EncounterSpec.for_run(args, "normal")
      veteran = EncounterSpec.for_run(args, "veteran")

      assert names(veteran) -- names(normal) == casts, "creature #{creature_id} on veteran"

      assert names(normal) -- names(veteran) == [],
             "creature #{creature_id} loses a cast on veteran"

      assert {normal.difficulty, veteran.difficulty} == {"normal", "veteran"}
    end
  end

  test "no other enemy that is one creature on both difficulties has casts of its own for veteran" do
    found =
      for %{type: :creature, id: id, args: %{by_difficulty: %{"veteran" => veteran}} = args} <-
            Registry.all(),
          names(veteran) != names(args),
          uniq: true,
          do: id

    assert Enum.sort(found) == @veteran_only |> Map.keys() |> Enum.sort()
  end

  test "every creature of an instance's documents has one encounter script, and on veteran the one written for it" do
    specs = EncounterSpec.load_instance_encounters()
    assert length(specs) > 100

    for {source, spec} <- specs do
      args = args_of(spec.creature_id)
      assert EncounterSpec.for_run(args, spec.difficulty).difficulty == spec.difficulty, source
    end

    refute Map.has_key?(args_of(@moko).by_difficulty["veteran"], :by_difficulty)
  end

  # The Skywing Stormmother's helpers: how many come is our guess, so veteran brings no more of them.
  test "the Stormmother calls one Stormcaller at a time on both difficulties, a level 50 one on veteran" do
    args = args_of(34_427)

    for {difficulty, level} <- [{"normal", 45}, {"veteran", 50}] do
      spec = EncounterSpec.for_run(args, difficulty)

      calls =
        for phase <- spec.phases,
            {:spawn, 19_524, _where, opts} <- phase.on_enter,
            do: Map.new(opts)

      assert [%{level: ^level, experience: 2}, %{level: ^level, experience: 2}] = calls,
             "#{difficulty}: #{inspect(calls)}"

      assert Enum.all?(calls, &(Map.get(&1, :count, 1) == 1)), difficulty
    end
  end

  # A boss's helpers give nothing (`Zone.Loot.add_experience/2`); a champion of War of the Wilds is no boss.
  test "what a champion of War of the Wilds calls again and again gives no experience on veteran" do
    helpers = %{
      25_731 => 44_280,
      25_729 => 25_890,
      25_735 => 52_608,
      52_434 => 44_269,
      52_433 => 25_887,
      52_438 => 52_607
    }

    for {champion, helper} <- helpers do
      spec = EncounterSpec.for_run(args_of(champion), "veteran")

      calls =
        for ability <- spec.abilities,
            {:spawn, ^helper, _where, opts} <- ability[:actions] || [],
            do: opts

      assert [opts] = calls, "champion #{champion} calls #{inspect(calls)}"
      assert opts[:experience] == false, "champion #{champion}: #{inspect(opts)}"
      assert opts[:level] == 50, "champion #{champion}: #{inspect(opts)}"
    end
  end

  # Only her `keep`, soon and again and again, standing, without swings.
  defp quick(spec, keep) do
    abilities =
      spec.abilities
      |> Enum.filter(&(&1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} ->
        %{a | index: i, first_ms: 200 + i * 1_500, every_ms: 4_000, jitter_ms: 0}
      end)

    %{spec | abilities: abilities, auto_attack: false, stationary: true}
  end

  defp fight(difficulty, opts \\ []) do
    keep = ["Unstable Vision", "Shadow Quake"]
    args = args_of(@moko)

    args =
      args
      |> quick(keep)
      |> Map.put(
        :by_difficulty,
        Map.new(args.by_difficulty, fn {d, spec} -> {d, quick(spec, keep)} end)
      )

    {zone, boss, player} = stand(@moko, args, difficulty)

    if opts[:read_again] do
      {world_id, instance_id} = zone
      send(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), :scripts_reloaded)
    end

    {:ok, :damaged, _} = damage(zone, boss, player, 1)
    {zone, boss}
  end

  # A run with one enemy (`args` its script's) and a player whom nothing kills.
  defp stand(creature_id, args, difficulty, faction \\ 691, player_faction \\ 167) do
    zone =
      start_zone(
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []},
        scripts: [{:map, :all, Driver, nil}, {:creature, [creature_id], Encounter, args}]
      )

    player =
      enter(zone, connection(),
        position: {4.0, 0.0, 0.0},
        character: [level: 50, faction_id: player_faction]
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @at, faction}})

    boss =
      eventually(
        fn -> Enum.find_value(creatures_of(zone, creature_id, @at, 5.0), & &1.entity.guid) end,
        3_000
      )

    assert boss, "#{creature_id} did not come: #{inspect(script_errors(zone), limit: 3)}"
    {zone, boss, player}
  end

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)

  test "Esper Moko casts Unstable Vision on veteran, and is still in the fight after it" do
    {zone, boss} = fight(1)

    # (the second one: the first has landed by then)
    assert eventually(fn -> Enum.count(casts(zone), &(&1 == @unstable_vision)) >= 2 end, 12_000),
           "she cast #{inspect(casts(zone))}"

    assert [%{entity: %{guid: ^boss, health: health}}] = creatures_of(zone, @moko, @at, 10.0)
    assert health > 0
    assert script_errors(zone) == []
  end

  test "Esper Moko keeps her veteran casts when the scripts are read again during the run" do
    {zone, _boss} = fight(1, read_again: true)

    assert eventually(fn -> @unstable_vision in casts(zone) end, 12_000),
           "she cast #{inspect(casts(zone))}"

    assert script_errors(zone) == []
  end

  test "Esper Moko does not cast Unstable Vision on normal" do
    {zone, _boss} = fight(0)

    # (a Shadow Quake is thrown from a unit of its own; two of them are later than Unstable Vision would be)
    quakes = fn -> length(for {_, {:spawn, 56_572, _, _}} = a <- actions(zone), do: a) >= 2 end

    assert eventually(quakes, 12_000),
           "she threw no Shadow Quake: #{inspect(actions(zone), limit: 10)}"

    refute @unstable_vision in casts(zone)
    assert script_errors(zone) == []
  end

  # Nothing in the client says how many of its helpers an enemy may have at once: two of a kind is chosen (`at_most`).
  # Enemy => {the spell, whom it calls}.
  @callers %{
    # Vortec and Dax of the Siege of Tempest Refuge: the turret, Sparks and Hack
    22_170 => [{34_369, 30_711}, {29_421, 22_402}, {29_430, 22_403}],
    21_551 => [{34_369, 30_718}, {29_421, 22_402}, {29_430, 22_403}],
    51_583 => [{34_369, 30_718}, {29_421, 22_402}, {29_430, 22_403}],
    # Masterson and Sarabella of War of the Wilds: the clone
    25_731 => [{43_870, 44_280}],
    25_708 => [{43_870, 44_269}],
    52_434 => [{43_870, 44_269}],
    # Mekka and Lectro: the Maimbot
    25_729 => [{31_573, 25_890}],
    25_707 => [{31_573, 25_887}],
    52_433 => [{31_573, 25_887}]
  }

  defp calls(spec) do
    for %{actions: actions} = ability <- spec.abilities,
        {:spawn, helper, _where, _opts} <- actions,
        do: {ability.spell4_id, helper, ability.at_most}
  end

  test "Vortec, Masterson, Mekka and their counterparts have two of each helper at most, on both difficulties" do
    for {creature_id, helpers} <- @callers, difficulty <- ["normal", "veteran"] do
      assert calls(EncounterSpec.for_run(args_of(creature_id), difficulty)) ==
               for({spell, helper} <- helpers, do: {spell, helper, 2}),
             "creature #{creature_id} on #{difficulty}"
    end
  end

  defp standing(zone, helper) do
    for %{entity: %{guid: guid, health: h}} <- creatures_of(zone, helper, @at, 60.0),
        h > 0,
        do: guid
  end

  defp called(zone, helper),
    do: Enum.count(actions(zone), &match?({_, {:spawn, ^helper, _, _}}, &1))

  defp cast(zone, spell), do: zone |> casts() |> Enum.count(&(&1 == spell))

  # A call's time has come (the test keeps the clock, `hold_timers/2`). When the next one is due, in ms.
  defp round(zone, boss, script, index) do
    assert eventually(fn -> not casting?(zone, boss) end, 10_000), "still in the last cast"
    Instance.scripts(zone, {:trigger, script, :on_timer, [{:ability, index}, nil]})
    assert {_, {:timer, {:ability, ^index}, due}} = List.last(actions(zone))
    due
  end

  defp casting?(zone, guid) do
    until = Map.get(Instance.get_creature(zone, guid), :casting_until)
    is_integer(until) and until > System.monotonic_time(:millisecond)
  end

  for {name, creature_id, difficulty, faction, player_faction} <- [
        {"Vortec", 22_170, 1, 170, 167},
        {"Masterson", 25_731, 0, 171, 166},
        {"Mekka", 25_729, 1, 171, 166}
      ] do
    test "#{name} calls no third helper of a kind while two stand, and one more when one is dead" do
      creature_id = unquote(creature_id)
      difficulty = unquote(difficulty)

      spec =
        creature_id
        |> args_of()
        |> EncounterSpec.for_run(if(difficulty == 1, do: "veteran", else: "normal"))

      calls =
        spec.abilities
        |> Enum.filter(&match?([{:spawn, _, _, _} | _], &1.actions))
        |> Enum.with_index()
        |> Enum.map(fn {ability, index} -> %{ability | index: index} end)

      {zone, boss, player} =
        stand(
          creature_id,
          %{spec | abilities: calls, auto_attack: false, stationary: true},
          difficulty,
          unquote(faction),
          unquote(player_faction)
        )

      assert [%{id: script}] = Enum.filter(script_list(zone), &(&1.owner == boss))
      hold_timers(zone, script)
      {:ok, :damaged, _} = damage(zone, boss, player, 1)

      for {{spell, helper}, index} <- Enum.with_index(@callers[creature_id]) do
        now = fn -> {length(standing(zone, helper)), called(zone, helper), cast(zone, spell)} end
        round = fn -> round(zone, boss, script, index) end

        for n <- 1..2 do
          round.()
          assert now.() == {n, n, n}, "helper #{helper}, call #{n}: {standing, called, casts}"
        end

        # The call does not come, and is not tried again before its usual time.
        for _ <- 1..3 do
          assert round.() > 20_000, "helper #{helper}: the call is saved up"
          assert now.() == {2, 2, 2}, "helper #{helper}, one too many: {standing, called, casts}"
        end

        damage(zone, hd(standing(zone, helper)), player, @sturdy)
        assert eventually(fn -> length(standing(zone, helper)) == 1 end, 2_000), "it lives"

        for _ <- 1..2 do
          round.()
          assert now.() == {2, 3, 3}, "helper #{helper}, one died: {standing, called, casts}"
        end
      end

      assert script_errors(zone) == []
    end
  end
end
