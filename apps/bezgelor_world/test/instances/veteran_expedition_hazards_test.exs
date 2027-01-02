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
  run out of it at 7 m/s, and is not hit. A hazard that nobody can leave on foot in time hits as hard as the client's data
  says: of it the level, the hit and that one cast leaves the player alive are checked.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.Instances
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Zone.PlayerResources

  # The invisible caster of the expeditions' hazards.
  @hazard 56_572
  @spot {20.0, 0.0, 0.0}
  @health 27_820
  @reaction_ms 200
  @run_speed 7.0
  # Light quest armor of level 50: its armor rating, its shield and the share of a hit the shield takes.
  @quest_armor 4_455
  @quest_shield 22_500
  @quest_shield_share 0.625

  # {expedition, veteran creature, ability, spell, {least, most} damage of the first hit before spread and armor, with
  # the strength of the creature that throws it,
  # telegraphs: when each shows after the cast begins and its radius}
  # (Water Spout: a cone over the spot, then a circle where one of the players in it stands 1.5 s on)
  @shipped [
    {"fragment-zero", 69_672, "Event Horizon", 56_492, {8_052, 8_052}, [{0, 3.0}]},
    {"fragment-zero", 69_673, "Event Horizon", 56_492, {8_052, 8_052}, [{0, 3.0}]},
    {"fragment-zero", 69_674, "Event Horizon", 56_492, {8_052, 8_052}, [{0, 3.0}]},
    {"fragment-zero", 69_664, "Body Slam", 54_622, {6_038, 6_038}, [{0, 5.0}]},
    {"fragment-zero", 69_632, "Geyser Blast", 55_841, {696, 696}, [{0, 6.0}]},
    {"space-madness", 69_153, "Burrowing Assault", 38_501, {8_052, 8_052}, [{0, 5.0}]},
    {"space-madness", 69_137, "Pulverizing Vault", 39_868, {5_816, 5_816}, [{0, 4.0}]},
    {"deep-space-exploration", 69_299, "Water Spout", 71_919, {6_038, 14_090},
     [{0, 4.0}, {1_500, 4.0}]},
    {"deep-space-exploration", 49_406, "Water Spout", 71_919, {10_012, 23_362},
     [{0, 4.0}, {1_500, 4.0}]},
    {"the-gauntlet", 69_303, "Snap Trap", 36_414, {3_166, 3_166}, [{0, 4.0}]},
    {"the-gauntlet", 69_304, "Snap Trap", 36_414, {3_166, 3_166}, [{0, 4.0}]},
    {"rage-logic", 69_099, "Exterminate", 38_726, {1_394, 1_394}, [{0, 3.5}]},
    {"rage-logic", 69_099, "Missile Swarm", 38_589, {2_789, 2_789}, [{0, 4.0}]},
    {"deep-space-exploration", 69_296, "Skuttling Barrage", 41_824, {4_563, 4_563}, [{0, 4.0}]}
  ]

  # {expedition, veteran creature, ability, spell, {least, most} damage of the first hit}: too quick, or too wide, to leave on foot
  @quick [
    {"space-madness", 69_207, "Caustic Leap", 42_560, {7_626, 7_626}},
    {"space-madness", 69_205, "Firestorm", 55_848, {1_210, 1_210}},
    {"the-gauntlet", 69_306, "Storm of Vengeance", 51_329, {1_910, 1_910}},
    {"the-gauntlet", 69_306, "Tempest Strike", 50_007, {7_638, 7_638}},
    {"the-gauntlet", 69_307, "Storm of Vengeance", 51_329, {1_185, 1_185}},
    {"the-gauntlet", 69_307, "Tempest Strike", 50_007, {4_739, 4_739}},
    # (three hits at once)
    {"the-gauntlet", 69_286, "Wild Barrage", 54_827, {347, 1_263}},
    {"the-gauntlet", 69_289, "Wild Barrage", 54_827, {347, 1_263}},
    {"the-gauntlet", 69_274, "Wild Barrage", 54_827, {694, 2_526}}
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
        for({_, id, _, spell, _} <- @quick, do: {id, spell})

    assert Enum.sort(found) == Enum.sort(tested ++ @elsewhere)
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
      assert lost < @health * 0.6

      assert {@health, lowest} = lowest_until_gone(zone, {leaves, stays})
      assert lowest > @health * 0.4
    end
  end

  for {expedition, creature, name, spell, damage} <- @quick do
    test "#{expedition}: #{name} (#{spell}) of #{creature} hits at level 50, and one cast does not kill" do
      {zone, stays, _} = fight(unquote(creature), unquote(name))
      assert await_hazard(zone).entity.level == 50

      {least, most} = unquote(damage)
      lost = await_loss(zone, stays)
      assert lost >= least * 0.9 and lost <= most * 1.35, "lost #{lost}"
      assert {_, lowest} = lowest_until_gone(zone, {stays, stays})
      assert lowest > @health * 0.4
    end
  end

  # The same Water Spout on a player as one comes to level 50 there: light quest armor and its shield, full. Alone with the
  # boss: the circle comes for one player of those in the cone (Spell4Effects 184423, dataBits04 1).
  test "deep-space-exploration: who stands in both hits of Water Spout (49406) in quest armor with a full shield lives" do
    {zone, player} = alone(49_406, "Water Spout")
    full = @health + @quest_shield
    assert await_hazard(zone).entity.level == 50

    {lowest, least_health} = least_until_gone(zone, player)
    # (13,350 and 10,012, of which the armor lets 70.5 % through; the spread is 0.95 to 1.02, a critical hit 1.275)
    taken = (13_350 + 10_012) * 0.705
    assert full - lowest >= taken * 0.9, "only #{full - lowest} of both hits"
    assert full - lowest <= taken * 1.35, "#{full - lowest} of both hits"
    assert least_health > 0
  end

  test "deep-space-exploration: who walks out of both hits of Water Spout (49406) loses nothing" do
    {zone, player} = alone(49_406, "Water Spout")
    assert await_hazard(zone).entity.level == 50
    seen = now()

    for {shows, step} <- [{0, 1}, {1_500, 2}] do
      sleep_until(seen + shows + @reaction_ms + ceil(4.5 / @run_speed * 1_000))
      move(zone, player, {20.0, 0.0, step * 5.0})
    end

    assert {lowest, @health} = least_until_gone(zone, player)
    assert lowest == @health + @quest_shield
  end

  # -- the fight ---------------------------------------------------------------------------------------------------

  defp veteran_id(%{"veteran" => id}), do: id
  defp veteran_id(id), do: id

  # The creature at level 50 with this one ability, cast once, 0.3 s after the pull; it stands and does not swing.
  defp fight(creature, ability) do
    {zone, [stays, leaves]} = fight(creature, ability, [7_701, 7_702])
    {zone, stays, leaves}
  end

  # The same with one player, dressed.
  defp alone(creature, ability) do
    {zone, [player]} = fight(creature, ability, [7_701], &dress/2)
    assert left(zone, player) == @health + @quest_shield
    {zone, player}
  end

  defp fight(creature, ability, ids, ready \\ fn _zone, _player -> :ok end) do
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

    players = for id <- ids, do: join(zone, id)
    for player <- players, do: ready.(zone, player)

    Instance.scripts(
      zone,
      {:signal_maps, :spawn_boss,
       {creature, {0.0, 0.0, 0.0}, CreatureProperties.faction(creature)}}
    )

    boss =
      eventually(fn -> List.first(creatures_of(zone, creature, {0.0, 0.0, 0.0}, 5.0)) end, 5_000)

    assert boss, "no boss: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, hd(players), 1)
    {zone, players}
  end

  defp join(zone, id) do
    guid =
      enter(zone, connection(), id: id, position: @spot, luck: false, character: %{level: 50})

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @health, max_health: @health})
    guid
  end

  defp dress(zone, player) do
    worn = %{42 => @quest_armor / 1, 41 => @quest_shield / 1, 175 => @quest_shield_share}

    :sys.replace_state(zone_pid(zone), fn state ->
      state
      |> update_in([:player_info, player, :properties], &Map.merge(&1 || %{}, worn))
      |> put_in([:player_info, player, :shield], @quest_shield)
    end)
  end

  # Health and shield together.
  defp left(zone, player), do: health(zone, player) + shield(zone, player)

  defp shield(zone, player), do: PlayerResources.shield(:sys.get_state(zone_pid(zone)).player_info[player])

  defp zone_pid({world_id, instance_id}), do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  # {the least health and shield together, the least health} of a player until the hazard is gone.
  defp least_until_gone(zone, player) do
    deadline = now() + 20_000

    Stream.repeatedly(fn -> Process.sleep(50) && hazards(zone) == [] end)
    |> Enum.reduce_while({@health * 10, @health}, fn gone?, {lowest, health} ->
      least = {min(lowest, left(zone, player)), min(health, health(zone, player))}

      cond do
        gone? -> {:halt, least}
        now() > deadline -> flunk("the hazard stays")
        true -> {:cont, least}
      end
    end)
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
