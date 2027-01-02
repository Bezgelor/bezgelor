defmodule BezgelorWorld.Script.ThrownStrengthTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  # (as a map script throws for a boss: `stats_of` a unit of these Creature2 ids)
  def on_signal(:throw, {unit, position, level, of}, _ctx),
    do: [
      {:spawn, unit, position, %{tag: :thrown, level: level, faction: 691, stats_of: of}},
      {:set_flags, {:spawned, :thrown}, %{passive: true, stationary: true}}
    ]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ThrownStrengthTest do
  @moduledoc """
  An attack a boss throws from an invisible unit hits with the boss's strength, and one thrown from a unit that has a rank of
  its own in the client's data (Creature2 difficulty) with that unit's (`Zone.ScriptHooks`, `inherit_offense/5`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Script.{Encounter, EncounterSpec}
  alias BezgelorWorld.Script.ThrownStrengthTest.Driver

  @assault 35
  @sturdy 100_000_000
  @at {0.0, 0.0, 0.0}
  # The documents' own damage scales, with nothing held below them (`Script.HeldHazards`).
  @nothing_held %{places: %{}, bosses: %{}, hazards: %{}}

  # The units that throw with a strength of their own, each with a rank in its Creature2 row.
  @ranked %{
    34_670 => "Terraformer, Skullcano",
    56_758 => "Terraformer, Skullcano (veteran)",
    38_952 => "Magnetic Land Mine, Crimelords of Whitevale",
    40_943 => "Lava Pool, Sanctuary of the Swordmaiden",
    51_200 => "Unstable Razordisk, Hycrest Insurrection",
    56_124 => "Volatile Cyst, Genetic Archives",
    61_469 => "Spark, Ultimate Protogames",
    63_632 => "Flame Wave, Datascape",
    66_090 => "Kinetic Orb, Redmoon Terror",
    66_249 => "Acid Reflux, Ultimate Protogames"
  }

  defp specs, do: EncounterSpec.load_instance_encounters(@nothing_held)

  # The attack alone, soon and again and again, by a boss that stands and does not swing. `lies_ms`: how long its unit
  # stays, in place of the document's own time.
  defp only(creature_id, name, damage_scale, every_ms, lies_ms) do
    assert {_source, spec} =
             Enum.find(specs(), fn {_, s} ->
               s.creature_id == creature_id and s.difficulty == "normal"
             end)

    assert [ability] = Enum.filter(spec.abilities, &(&1.name == name))
    ability = %{ability | index: 0, first_ms: 200, every_ms: every_ms, jitter_ms: 0, phases: nil}
    ability = if lies_ms, do: put_in(ability.hazard.linger_ms, lies_ms), else: ability
    tuning = %{health: spec.tuning["normal"][:health], damage_scale: damage_scale}

    %{
      spec
      | abilities: [ability],
        tuning: Map.put(spec.tuning, "normal", tuning),
        auto_attack: false,
        stationary: true,
        # (Laveka stands invulnerable in her chasm, and nobody could start the fight)
        on_spawn: []
    }
  end

  # `others`: more players, who are there before the attack: a field hurts those alone whose client was shown it.
  defp fight(creature_id, name, level, damage_scale \\ 1.0, every_ms \\ 6_000, lies_ms \\ nil, others \\ []) do
    spec = only(creature_id, name, damage_scale, every_ms, lies_ms)

    zone =
      start_zone(
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []},
        scripts: [{:map, :all, Driver, nil}, {:creature, [creature_id], Encounter, spec}]
      )

    player =
      enter(zone, connection(),
        id: 7_101,
        position: {3.0, 0.0, 0.0},
        character: [level: level],
        luck: false
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    others = for id <- others, do: enters(zone, id, level)
    boss = come(zone, creature_id, level)
    join_fight(zone, boss, [player | others])
    {zone, player}
  end

  defp come(zone, creature_id, level) do
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, @at, level}})
    boss = eventually(fn -> standing(zone, creature_id) end, 3_000)
    assert boss, "#{creature_id} did not come: #{inspect(script_errors(zone), limit: 3)}"
    boss.entity.guid
  end

  defp standing(zone, creature_id), do: List.first(creatures_of(zone, creature_id, @at, 20.0))

  # The assault rating the unit casts with: its own value, else its creature's at its level.
  defp assault(%{entity: entity}) do
    own = Map.get(entity, :properties) || %{}
    own[@assault] || CreatureProperties.properties(entity.creature_id, entity.level)[@assault]
  end

  defp lost(zone, player) do
    eventually(
      fn ->
        {:ok, %{health: health}} = Instance.get_entity(zone, player)
        if health < @sturdy, do: @sturdy - health
      end,
      15_000
    )
  end

  for {creature_id, name, unit, level} <- [
        {67_701, "Variance Protocol", 56_572, 50},
        {28_735, "Engulfing Shadows", 56_572, 40}
      ] do
    test "#{name} is thrown with the strength of its boss (#{creature_id})" do
      {boss, unit, level} = {unquote(creature_id), unquote(unit), unquote(level)}
      {zone, _player} = fight(boss, unquote(name), level)
      thrown = eventually(fn -> standing(zone, unit) end, 5_000)
      assert thrown, "nothing thrown: #{inspect(script_errors(zone), limit: 3)}"

      bosses = CreatureProperties.properties(boss, level)[@assault]
      assert_in_delta assault(thrown), bosses, bosses * 0.001
      # (the unit's own is far below it)
      assert CreatureProperties.properties(unit, level)[@assault] < bosses / 2
    end
  end

  for {creature_id, name, unit, level} <- [
        {61_468, "Acid Reflux", 66_249, 50},
        {23_832, "Mine", 38_952, 40}
      ] do
    test "#{name} is thrown with the strength of its own unit, which has a rank (#{unit})" do
      {boss, unit, level} = {unquote(creature_id), unquote(unit), unquote(level)}
      {zone, _player} = fight(boss, unquote(name), level)
      thrown = eventually(fn -> standing(zone, unit) end, 5_000)
      assert thrown, "nothing thrown: #{inspect(script_errors(zone), limit: 3)}"

      own = CreatureProperties.properties(unit, thrown.entity.level)[@assault]
      assert_in_delta assault(thrown), own, own * 0.001
      assert own < CreatureProperties.properties(boss, level)[@assault] * 0.9
    end
  end

  # A boss turned down below its own strength lends none, so the same attack comes with the unit's own.
  test "the player feels it: the attack takes more than twice what the unit alone would" do
    {zone, player} = fight(67_701, "Variance Protocol", 50)
    full = lost(zone, player)
    {zone, player} = fight(67_701, "Variance Protocol", 50, 0.5)
    alone = lost(zone, player)

    assert is_integer(full) and is_integer(alone), "it hit nobody: #{inspect({full, alone})}"
    assert full > 2.5 * alone, "the boss's #{full}, the unit's #{alone}"
  end

  # Their damage rows ask for the difficulty of the unit that casts them (Prerequisite type 143).
  for {creature_id, name, level} <- [
        {24_486, "Ink Bomb", 35},
        {28_733, "Smoldering", 40},
        {24_488, "Dark Fireball", 35}
      ] do
    test "#{name} hurts who it is thrown at: its unit is in the boss's difficulty (#{creature_id})" do
      {zone, player} = fight(unquote(creature_id), unquote(name), unquote(level))
      assert lost(zone, player), "it hit nobody: #{inspect(script_errors(zone), limit: 3)}"
      # (it was the thrown attack: the boss swings when its script fails)
      assert script_errors(zone) == []
      assert Enum.any?(actions(zone), &match?({:cast, {:spawned, _}, _, _}, elem(&1, 1)))
    end
  end

  # They lie on the ground for seconds: whoever walks out is hit no more. Noxious Ink's unit goes 2.6 s after it comes,
  # just after the first hit; it stays for 10 s here, so that it is the edge that ends the hits and not the pool's end.
  for {creature_id, name, level, lies_ms} <- [
        {24_486, "Ink Bomb", 35, nil},
        {28_733, "Smoldering", 40, nil},
        {72_758, "Noxious Ink", 50, 10_000}
      ] do
    test "#{name}: who walks out of it is hit no more (#{creature_id})" do
      {zone, player} =
        fight(unquote(creature_id), unquote(name), unquote(level), 1.0, 60_000, unquote(lies_ms))

      assert lost(zone, player), "it hit nobody: #{inspect(script_errors(zone), limit: 3)}"
      assert hits(zone, player, 1_500) > 0, "it hit once only: nothing to walk out of"

      Instance.player_moved(zone, player, {18.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      Process.sleep(600)
      assert hits(zone, player, 3_000) == 0, "it went on hitting 15 m away"
    end
  end

  # What lies on the ground stays until its last hit: {boss, attack, level, how long it stayed before
  # (the Ink Bomb: late in its ten seconds), when it first hits}.
  for {creature_id, name, level, before_ms, first_ms} <- [
        {19_818, "Mortar (below half)", 45, 2_800, 2_000},
        {28_721, "Plague Splatter", 40, 3_300, 1_500},
        {50_465, "Napalm Grenade", 15, 5_200, 3_100},
        {24_486, "Ink Bomb", 35, 8_000, 500}
      ] do
    test "#{name}: who comes late is hit too, and nobody once it is over (#{creature_id})" do
      {creature_id, name, level} = {unquote(creature_id), unquote(name), unquote(level)}
      stays_ms = stays_ms(creature_id, name)
      {zone, player} = fight(creature_id, name, level, 1.0, 60_000)
      assert lost(zone, player), "it hit nobody: #{inspect(script_errors(zone), limit: 3)}"
      hit_at = System.monotonic_time(:millisecond)
      cast_at = hit_at - unquote(first_ms)

      wait_until(cast_at + unquote(before_ms) + 300)
      late = join(zone, creature_id, 7_102, level)
      assert hits(zone, late, 1_600) > 0, "it was over after #{unquote(before_ms)} ms"

      wait_until(cast_at + stays_ms + 700)
      last = join(zone, creature_id, 7_103, level)
      assert hits(zone, last, 1_500) == 0, "it still hits #{stays_ms} ms after the cast"
      assert script_errors(zone) == []
    end
  end

  test "Blinding Fear lies where Gloomclaw faced when he threw it, stays there when he turns, and ends" do
    {zone, player} = fight(30_498, "Blinding Fear", 50, 1.0, 60_000, nil, [7_102, 7_103])
    thrown = eventually(fn -> List.first(creatures_of(zone, 56_572, @at, 20.0)) end, 5_000)
    assert thrown, "nothing thrown: #{inspect(script_errors(zone), limit: 3)}"
    thrown_at = System.monotonic_time(:millisecond)
    {yaw, _, _} = thrown.entity.rotation

    # Behind him: where it would be after he has turned about.
    [behind, late] = for id <- [7_102, 7_103], do: EntityId.player(id)
    Instance.player_moved(zone, player, from(@at, yaw, 31.0, 0.0), {0.0, 0.0, 0.0})
    for p <- [behind, late], do: Instance.player_moved(zone, p, from(@at, yaw, -31.0, 0.0), {0.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(
        zone,
        boss(zone, 30_498),
        &put_in(&1, [:entity, Access.key(:rotation)], {yaw + :math.pi(), 0.0, 0.0})
      )

    assert lost(zone, player), "it hit nobody: #{inspect(script_errors(zone), limit: 3)}"
    wait_until(thrown_at + 7_500)
    assert {:ok, %{health: @sturdy}} = Instance.get_entity(zone, behind)

    Instance.player_moved(zone, late, from(@at, yaw, 31.0, 0.0), {0.0, 0.0, 0.0})
    assert hits(zone, late, 2_000) == 0, "it still lies there"
    assert creatures_of(zone, 56_572, @at, 20.0) == []
    assert script_errors(zone) == []
  end

  test "Inferno Wave passes Pyrobane from behind with a gap in its middle, and he stays where he is" do
    {zone, player} = fight(30_503, "Inferno Wave", 50, 1.0, 60_000, nil, [7_102])
    wave = eventually(fn -> List.first(creatures_of(zone, 63_632, @at, 60.0)) end, 5_000)
    assert wave, "no wave: #{inspect(script_errors(zone), limit: 3)}"
    {yaw, _, _} = wave.entity.rotation

    beside = EntityId.player(7_102)
    Instance.player_moved(zone, player, from(@at, yaw, 10.0, 0.0), {0.0, 0.0, 0.0})
    Instance.player_moved(zone, beside, from(@at, yaw, 10.0, 20.0), {0.0, 0.0, 0.0})
    Process.sleep(1_500)
    assert {:ok, %{health: @sturdy}} = Instance.get_entity(zone, beside)

    assert lost(zone, beside),
           "it passed without a hit: #{inspect(script_errors(zone), limit: 3)}"

    assert eventually(fn -> creatures_of(zone, 63_632, @at, 400.0) == [] end, 30_000),
           "the wave does not end"

    assert {:ok, %{health: @sturdy}} = Instance.get_entity(zone, player)
    assert %{entity: %{position: {x, _, z}}} = Instance.get_creature(zone, boss(zone, 30_503))
    assert_in_delta x, 0.0, 0.5
    assert_in_delta z, 0.0, 0.5
    assert {:ok, :killed, _} = damage(zone, boss(zone, 30_503), player, @sturdy)
    assert script_errors(zone) == []
  end

  # The spell that drops the pools (36613) lays a new one every half second: cast by a unit that stands, twenty on one spot.
  test "Octog's ink is one pool: it hurts no more after eight seconds than at first" do
    {zone, player} = fight(24_486, "Ink Bomb", 35, 1.0, 60_000)
    assert lost(zone, player), "it hit nobody: #{inspect(script_errors(zone), limit: 3)}"
    first = taken(zone, player, 2_000)
    Process.sleep(4_000)
    last = taken(zone, player, 2_000)

    assert first > 0 and last > 0, "the pool was gone: #{inspect({first, last})}"
    # (four hits each, give or take one, and a critical hit)
    assert last < 3 * first,
           "it grows: #{first} in two seconds at first, #{last} six seconds later"
  end

  # (both stand there; in both orders, for the zone lists its creatures in one)
  for ids <- [[32_531, 32_533], [32_533, 32_531]] do
    test "a unit a map script throws for a boss takes the strength of the first of `stats_of`: #{inspect(ids)}" do
      ids = unquote(ids)
      zone = start_zone(scripts: [{:map, :all, Driver, nil}])
      levels = %{32_531 => 25, 32_533 => 50}
      for {id, level} <- levels, do: come(zone, id, level)
      Instance.scripts(zone, {:signal_maps, :throw, {56_572, @at, 25, ids}})
      thrown = eventually(fn -> standing(zone, 56_572) end, 3_000)
      assert thrown, "nothing thrown: #{inspect(script_errors(zone), limit: 3)}"

      [first, other] = for id <- ids, do: CreatureProperties.properties(id, levels[id])[@assault]
      assert abs(first - other) > 0.1 * first, "both are as strong: #{first}, #{other}"
      assert_in_delta assault(thrown), first, first * 0.001
    end
  end

  # A new unit with a rank has to be looked at: is it the one the client has for that attack, or a stand-in of ours?
  test "every unit that throws an attack has no rank, or is one of the client's own with one" do
    units =
      for {source, spec} <- specs() ++ Map.to_list(world_bosses()),
          %{hazard: %{creature: unit}} <- spec.abilities,
          uniq: true,
          do: {unit, source}

    assert length(units) > 40

    ranked =
      for {unit, _source} = u <- units,
          {:ok, row} = Store.get(:creatures, unit),
          (row[:difficulty_id] || 0) > 1,
          # (the world bosses' thrower: `stand_in?/1` names it)
          unit != 26_762,
          not is_map_key(@ranked, unit),
          do: u

    assert ranked == []
    thrown = MapSet.new(units, &elem(&1, 0))
    assert Enum.reject(Map.keys(@ranked), &(&1 in thrown)) == []
  end

  defp boss(zone, creature_id), do: standing(zone, creature_id).entity.guid

  # `ahead` metres before a place, `beside` metres to the side, for who faces `yaw` there.
  defp from({x, y, z}, yaw, ahead, beside),
    do:
      {x - :math.sin(yaw) * ahead + :math.cos(yaw) * beside, y,
       z - :math.cos(yaw) * ahead - :math.sin(yaw) * beside}

  # Another player in the fight, at the place the attack was thrown at (`ScriptCase.join_fight/3` says why).
  defp join(zone, creature_id, id, level) do
    player = enters(zone, id, level)
    {:ok, :damaged, _} = damage(zone, boss(zone, creature_id), player, 1)
    player
  end

  defp enters(zone, id, level) do
    player =
      enter(zone, connection(),
        id: id,
        position: {3.0, 0.0, 0.0},
        character: [level: level],
        luck: false
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    player
  end

  defp stays_ms(creature_id, name) do
    [ms] =
      for {_, %{creature_id: ^creature_id, difficulty: "normal"} = s} <- specs(),
          a <- s.abilities,
          a.name == name,
          do: a.hazard.linger_ms

    ms
  end

  # What the player loses within `ms`.
  defp taken(zone, player, ms) do
    {:ok, %{health: before}} = Instance.get_entity(zone, player)
    Process.sleep(ms)
    {:ok, %{health: now}} = Instance.get_entity(zone, player)
    before - now
  end

  defp wait_until(at), do: Process.sleep(max(at - System.monotonic_time(:millisecond), 0))

  # How often the player's health went down within `ms` (it may go up between two hits).
  defp hits(zone, player, ms) do
    health = fn ->
      {:ok, %{health: health}} = Instance.get_entity(zone, player)
      health
    end

    {_last, hits} =
      Enum.reduce(1..div(ms, 50), {health.(), 0}, fn _, {before, hits} ->
        Process.sleep(50)
        now = health.()
        {now, if(now < before, do: hits + 1, else: hits)}
      end)

    hits
  end

  defp world_bosses do
    for {slug, boss} <- EncounterSpec.load_world_bosses(@nothing_held),
        into: %{},
        do: {slug, boss.encounter}
  end
end
