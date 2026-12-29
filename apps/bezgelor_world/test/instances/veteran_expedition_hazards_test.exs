defmodule BezgelorWorld.Instances.VeteranExpeditionHazardsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn_boss, {creature_id, position, faction}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, count: 1, level: 50, faction: faction}]
end

defmodule BezgelorWorld.Instances.VeteranExpeditionHazardsTest do
  @moduledoc """
  What the hazards of the veteran expeditions do at their bosses' level (issues #2955, #2956), one short fight per
  hazard ability of Fragment Zero, Rage Logic, Space Madness, Deep Space Exploration and The Gauntlet (Infestation's
  slime: infestation_cyclopean_test; Evil from the Ether and Outpost M-13: veteran_expedition_full_run_test).

  Two level 50 players stand on the same spot, with the health of light quest armor (27,820) and none of its armor.
  One stays: the hazard hits, and the player lives. The other leaves: 0.2 s after the telegraph shows, plus the time to
  run out of it at 7 m/s, and is not hit. A hazard nobody can answer in time is held at its document's level
  and at the old damage scale (`BezgelorWorld.Script.HeldHazards`): it hits for what it did, and only that is checked.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Script.{Encounter, HeldHazards, Registry}

  # The invisible caster of the expeditions' hazards.
  @hazard 56_572
  @spot {20.0, 0.0, 0.0}
  @health 27_820
  @reaction_ms 200
  @run_speed 7.0

  # {expedition, veteran creature, ability, spell, {least, most} damage of the first hit before spread and armor,
  # telegraphs: when each shows after the cast begins and its radius}
  # (Water Spout: a cone over the spot, then a circle where each player stands 1.5 s on)
  @shipped [
    {"fragment-zero", 69_672, "Event Horizon", 56_492, {7_629, 7_629}, [{0, 3.0}]},
    {"fragment-zero", 69_673, "Event Horizon", 56_492, {7_629, 7_629}, [{0, 3.0}]},
    {"fragment-zero", 69_674, "Event Horizon", 56_492, {7_629, 7_629}, [{0, 3.0}]},
    {"fragment-zero", 69_664, "Body Slam", 54_622, {5_721, 5_721}, [{0, 5.0}]},
    {"fragment-zero", 69_632, "Geyser Blast", 55_841, {1_761, 1_761}, [{0, 6.0}]},
    {"space-madness", 69_153, "Burrowing Assault", 38_501, {610, 610}, [{0, 5.0}]},
    {"space-madness", 69_137, "Pulverizing Vault", 39_868, {457, 457}, [{0, 4.0}]},
    {"deep-space-exploration", 69_299, "Water Spout", 71_919, {457, 1_067},
     [{0, 4.0}, {1_500, 4.0}]},
    {"deep-space-exploration", 49_406, "Water Spout", 71_919, {457, 1_067},
     [{0, 4.0}, {1_500, 4.0}]},
    {"the-gauntlet", 69_303, "Snap Trap", 36_414, {488, 488}, [{0, 4.0}]},
    {"the-gauntlet", 69_304, "Snap Trap", 36_414, {488, 488}, [{0, 4.0}]}
  ]

  # {expedition, veteran creature, ability, spell, the document's level}
  @held [
    {"rage-logic", 69_099, "Exterminate", 38_727, 28},
    {"rage-logic", 69_099, "Missile Swarm", 38_625, 28},
    {"space-madness", 69_207, "Caustic Leap", 42_560, 32},
    {"space-madness", 69_205, "Firestorm", 55_848, 32},
    {"deep-space-exploration", 69_296, "Skuttling Barrage", 41_827, 34},
    {"the-gauntlet", 69_306, "Storm of Vengeance", 51_329, 42},
    {"the-gauntlet", 69_306, "Tempest Strike", 50_007, 42},
    {"the-gauntlet", 69_307, "Storm of Vengeance", 51_329, 42},
    {"the-gauntlet", 69_307, "Tempest Strike", 50_007, 42},
    {"the-gauntlet", 69_286, "Wild Barrage", 54_827, 42},
    {"the-gauntlet", 69_289, "Wild Barrage", 54_827, 42},
    {"the-gauntlet", 69_274, "Wild Barrage", 54_827, 42}
  ]

  # Evil from the Ether's own (the full run).
  @elsewhere [{71_039, 81_986}]

  test "every hazard ability of a veteran expedition below its boss's level is tested here or by a full run" do
    found =
      for doc <- Instances.all(),
          doc["kind"] == "expedition",
          e <- List.wrap(doc["encounters"]) ++ List.wrap(doc["trash"]),
          a <- get_in(e, ["script", "encounter", "abilities"]) || [],
          level = get_in(a, ["hazard", "level"]),
          is_integer(level) and level < 50,
          uniq: true,
          do: {veteran_id(e["creature_id"]), a["spell4_id"]}

    tested =
      for({_, id, _, spell, _, _} <- @shipped, do: {id, spell}) ++
        for({_, id, _, spell, _} <- @held, do: {id, spell})

    assert Enum.sort(found) == Enum.sort(tested ++ @elsewhere)
    for {_, _, _, spell, _, _} <- @shipped, do: refute(HeldHazards.held?(spell))
    for {_, _, _, spell, _} <- @held, do: assert(HeldHazards.held?(spell))
  end

  test "a held hazard keeps its document's level, any other is never below its boss's" do
    assert HeldHazards.level(54_827, 42, 50) == 42
    assert HeldHazards.level(56_492, 6, 50) == 50
    assert HeldHazards.level(56_492, 50, 34) == 50
    assert HeldHazards.level(56_492, 6, nil) == 6

    records =
      :bezgelor_data
      |> Application.app_dir("priv/data/held_attacks.json")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!("hazards")

    assert Enum.sort(Enum.map(records, & &1["spell4_id"])) ==
             Enum.sort(Map.keys(HeldHazards.all().hazards))

    for %{"spell4_id" => spell, "basis" => reason} <- records do
      assert {:ok, _} = BezgelorData.Store.get(:spells, spell)
      assert HeldHazards.held?(spell)
      assert reason != ""
    end
  end

  for {expedition, creature, name, spell, damage, telegraphs} <- @shipped do
    test "#{expedition}: #{name} (#{spell}) of #{creature} hits at level 50, can be left, and one hit does not kill" do
      {zone, stays, leaves} = fight(unquote(creature), unquote(name))
      hazard = await_hazard(zone)

      # (from the moment the hazard is seen: later than its telegraph, never earlier)
      seen = now()
      assert hazard.entity.level == 50

      for {{shows, radius}, step} <- Enum.with_index(unquote(Macro.escape(telegraphs)), 1) do
        out = radius + 0.5
        sleep_until(seen + shows + @reaction_ms + ceil(out / @run_speed * 1_000))
        move(zone, leaves, {20.0, 0.0, step * (out + 0.5)})
      end

      {least, most} = unquote(Macro.escape(damage))
      lost = await_loss(zone, stays)
      # (the spread is 0.95 to 1.02, a critical hit 1.275)
      assert lost >= least * 0.9 and lost <= most * 1.35, "lost #{lost}"
      assert lost < @health / 2

      assert {@health, lowest} = lowest_until_gone(zone, {leaves, stays})
      assert lowest > @health / 2
    end
  end

  for {expedition, creature, name, spell, level} <- @held do
    test "#{expedition}: #{name} (#{spell}) of #{creature} is held at level #{level}, hits, and one cast does not kill" do
      {zone, stays, _} = fight(unquote(creature), unquote(name))
      assert await_hazard(zone).entity.level == unquote(level)

      lost = await_loss(zone, stays)
      assert lost > 0 and lost < @health * 0.05, "lost #{lost}"
      assert {_, lowest} = lowest_until_gone(zone, {stays, stays})
      assert lowest > @health / 2
    end
  end

  # -- the fight ---------------------------------------------------------------------------------------------------

  defp veteran_id(%{"veteran" => id}), do: id
  defp veteran_id(id), do: id

  # The creature at level 50 with this one ability, cast once, 0.3 s after the pull; it stands and does not swing.
  defp fight(creature, ability) do
    [{Encounter, spec}] = Registry.lookup(:creature, creature)
    [a] = Enum.filter(spec.abilities, &(&1.name == ability))
    a = %{a | index: 0, first_ms: 300, every_ms: 60_000, jitter_ms: 0}
    spec = %{spec | abilities: [a], auto_attack: false, stationary: true}

    zone =
      start_zone(
        instance: %{kind: :expedition, owner: nil, difficulty: 1, defeated: []},
        scripts: [
          {:map, :all, BezgelorWorld.Instances.VeteranExpeditionHazardsTest.Spawner, nil},
          {:creature, [creature], Encounter, spec}
        ]
      )

    stays = join(zone, 7_701)
    leaves = join(zone, 7_702)

    Instance.scripts(
      zone,
      {:signal_maps, :spawn_boss,
       {creature, {0.0, 0.0, 0.0}, CreatureProperties.faction(creature)}}
    )

    boss =
      eventually(fn -> List.first(creatures_of(zone, creature, {0.0, 0.0, 0.0}, 5.0)) end, 5_000)

    assert boss, "no boss: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, stays, 1)
    {zone, stays, leaves}
  end

  defp join(zone, id) do
    guid =
      enter(zone, connection(), id: id, position: @spot, luck: false, character: %{level: 50})

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
    guid
  end

  defp hazards(zone), do: creatures_of(zone, @hazard, @spot, 30.0)

  defp await_hazard(zone) do
    hazard = eventually(fn -> List.first(hazards(zone)) end, 15_000)
    assert hazard, "no hazard: #{inspect(actions(zone) |> Enum.take(-6))}"
    hazard
  end

  defp await_loss(zone, player) do
    lost = eventually(fn -> with 0 <- @health - health(zone, player), do: nil end, 15_000)
    assert lost, "the hazard did not hit"
    lost
  end

  # The least health of two players until the hazard is gone, when every hit of it is over. (Watched, not read at the
  # end: a player out of combat has a small hit healed within a second.)
  defp lowest_until_gone(zone, {a, b} = players, {la, lb} \\ {@health, @health}, deadline \\ nil) do
    deadline = deadline || now() + 20_000
    lowest = {min(la, health(zone, a)), min(lb, health(zone, b))}

    cond do
      hazards(zone) == [] ->
        lowest

      now() > deadline ->
        flunk("the hazard stays")

      true ->
        Process.sleep(50)
        lowest_until_gone(zone, players, lowest, deadline)
    end
  end

  defp health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp now, do: System.monotonic_time(:millisecond)
  defp sleep_until(at), do: Process.sleep(max(at - now(), 0))
end
