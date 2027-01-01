defmodule BezgelorWorld.Script.GrendelusTest do
  @moduledoc """
  Grendelus the Guardian (world boss, public event 593, the Grove of the Guardian) at Level 2, in a zone
  instance: the lifecycle every world boss shares and `BezgelorWorld.Scripts.Grendelus`: the infused ground that
  stays (and the cap on it), the Augmentation Bomb that explodes unless it is stopped, the Probes and their
  beams, and the Empowered Eldan Tower's Energy Overload. Abilities do not fire by themselves (their first cast
  is an hour away); the tests call them and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{HeldHazards, Registry}
  alias BezgelorWorld.Scripts.{Grendelus, WorldBoss}

  @boss 33_734
  @slug "grendelus"
  @script "WorldBoss(grendelus)"
  @infused_unit 57_144
  @bomb 57_006
  @probe 56_993
  @tower 57_042

  test "the data: public event 593, his anchor, four abilities, the helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 593
    assert boss.world_id == 51
    assert boss.kill_objective_id == 2662
    assert boss.countdown_objective_id == 5028
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == [64_877, 64_878]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [63_215, 63_364, 63_484, 63_556]
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # 1.0 in its document, lower while it is held
    assert boss.encounter.tuning["normal"].damage_scale == HeldHazards.adds(@boss)
    assert [{Grendelus, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [56_982, 56_993, 57_006, 57_042, 57_144]
  end

  test "Eastern's world has three bosses: a signal goes to the one named, the nearest to the GM, else Kraggar" do
    grendelus = Map.fetch!(Registry.world_bosses(), @slug)
    kraggar = Map.fetch!(Registry.world_bosses(), "kraggar")
    prime = Map.fetch!(Registry.world_bosses(), "metal-maw-prime")
    assert kraggar.default
    zone = start_zone(scripts: for(b <- [grendelus, kraggar, prime], do: {:map, :all, WorldBoss, b}))
    names = ["WorldBoss(grendelus)", "WorldBoss(kraggar)", "WorldBoss(metal-maw-prime)"]
    phases = fn -> for(n <- names, do: script_state(zone, n).phase) end
    send_all = fn data -> for n <- names, do: :ok = trigger(zone, n, :on_signal, [:summon, data]) end

    send_all.(%{boss: @slug})
    assert phases.() == [:arriving, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(%{position: grendelus.position})
    assert phases.() == [:arriving, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(nil)
    assert phases.() == [:idle, :arriving, :idle]
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health
  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Grendelus, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_940 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [giant] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = giant.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Grendelus)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at his anchor at level 50, the kill completes event 593" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{593 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[593].objective_states, &{&1.id, &1.status})
    assert states[2662] == :active
    assert states[5028] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{593 => %{status: :success, objectives: %{2662 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Infuse Ground: the ground stays infused where the tank stood for 180 s, and hurts whoever is in it" do
    {zone, boss, guid, [tank, aside]} = fight([{0.0, -4.0}, {30.0, 0.0}])
    before = {health(zone, tank), health(zone, aside)}

    fire(zone, guid, {:ability, index_of(boss, 63_215)})
    assert_action(zone, {:cast, :self, 63_215, _})
    assert [%{kind: :infused_ground, shapes: [9_415], tick_ms: 1_000} = pool] = Map.values(encounter_state(zone, guid).zones)
    assert pool.ends_at - pool.starts_at == 180_000
    assert eventually(fn -> length(creatures_of(zone, @infused_unit, boss.position, 100.0)) == 1 end, 2_000)
    assert_action(zone, {:cast, {:spawned, _}, 63_220, _})

    # (after the 1.5 s delay, a tick each second)
    assert eventually(fn -> health(zone, tank) < elem(before, 0) - 5_000 end, 6_000)
    assert health(zone, aside) == elem(before, 1)
  end

  # A Tier 8 Geist (55895) takes 75% of its Esper's threat and he turns to it.
  test "Infuse Ground at a Geist he fights: the ground is infused where the Geist stands" do
    {zone, boss, guid, [esper]} = fight([{0.0, -4.0}])
    {:ok, :damaged, _} = damage(zone, guid, esper, 200_000)
    :ok = BezgelorWorld.CombatCase.cast(zone, esper, {:spell4, 55_895})
    target = fn -> Instance.get_creature(zone, guid).ai.target_guid end
    assert eventually(fn -> target.() not in [nil, esper] end, 3_000), "he does not turn to the Geist"
    assert %{spawn_def: %{pet: _}} = Instance.get_creature(zone, target.())

    fire(zone, guid, {:ability, index_of(boss, 63_215)})
    assert [%{kind: :infused_ground}] = Map.values(encounter_state(zone, guid).zones)
  end

  test "at most six pools stand: the seventh takes the oldest down" do
    {zone, boss, guid, [_tank]} = fight([{0.0, -4.0}])

    for _ <- 1..7 do
      fire(zone, guid, {:ability, index_of(boss, 63_215)})
      Process.sleep(1_300)
    end

    s = encounter_state(zone, guid)
    assert length(s.pools) == 6
    assert length(Enum.filter(Map.values(s.zones), &(&1.kind == :infused_ground))) == 6
    assert eventually(fn -> length(creatures_of(zone, @infused_unit, boss.position, 100.0)) == 6 end, 2_000)
  end

  test "Augmentation Bomb: a bomb where the player stood; one that lives explodes, one that is killed does not" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -10.0}, {8.0, -10.0}])

    fire(zone, guid, {:ability, index_of(boss, 63_364)})
    assert_action(zone, {:cast, :self, 63_364, _})
    assert eventually(fn -> length(creatures_of(zone, @bomb, boss.position, 100.0)) == 1 end, 3_000)
    assert_action(zone, {:cast, {:spawned, _}, 63_431, _})
    [{tag, position}] = Map.to_list(encounter_state(zone, guid).bombs)
    [bomb] = creatures_of(zone, @bomb, boss.position, 100.0)
    # (the spell's own hit as the bomb lands is the pipeline's)
    Process.sleep(1_500)
    landed = {health(zone, p1), health(zone, p2)}

    # The first bomb is stopped: killed before the fuse is up.
    {:ok, :killed, _} = damage(zone, bomb.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, {:explode, tag}, position)
    assert health(zone, p1) == elem(landed, 0)
    assert encounter_state(zone, guid).bombs == %{}

    # The second one lives: everyone within 30 m of it is hurt.
    # (he is still channelling the first: the ability waits and tries again)
    fire(zone, guid, {:ability, index_of(boss, 63_364)})
    assert eventually(fn -> map_size(encounter_state(zone, guid).bombs) == 1 end, 12_000)
    Process.sleep(1_500)
    landed = {health(zone, p1), health(zone, p2)}
    [{tag, position}] = Map.to_list(encounter_state(zone, guid).bombs)
    fire(zone, guid, {:explode, tag}, position)
    assert eventually(fn -> health(zone, p1) < elem(landed, 0) - 5_000 end, 2_000)
    assert health(zone, p2) < elem(landed, 1) - 5_000
  end

  test "Summon Probe: four probes for 30 s, each lasering a player" do
    {zone, boss, guid, [_p1, _p2]} = fight([{0.0, -10.0}, {8.0, -10.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_484)})
    assert eventually(fn -> length(creatures_of(zone, @probe, boss.position, 100.0)) == 4 end, 3_000)
    assert :probes_gone in timers(zone, guid)
    assert_action(zone, {:cast, _, 63_478, _}, 4_000)
    fire(zone, guid, :probes_gone)
    assert eventually(fn -> creatures_of(zone, @probe, boss.position, 100.0) == [] end, 3_000)
  end

  test "Empower Tower: the tower casts Energy Overload, and its circle burns from the 5th second for 40 s" do
    {zone, boss, guid, [p1, aside]} = fight([{0.0, -4.0}, {0.0, 70.0}])
    before = {health(zone, p1), health(zone, aside)}

    fire(zone, guid, {:ability, index_of(boss, 63_556)})
    assert eventually(fn -> length(creatures_of(zone, @tower, boss.position, 100.0)) == 1 end, 2_000)
    assert_action(zone, {:cast, {:spawned, :tower}, 63_464, _})
    assert [%{kind: :energy_overload, shapes: shapes} = zone_state] = Map.values(encounter_state(zone, guid).zones)
    assert length(shapes) == 10
    assert zone_state.ends_at - zone_state.starts_at == 40_000
    assert zone_state.starts_at - System.monotonic_time(:millisecond) > 3_000

    # He stands in the circle (20 m round the tower).
    [tower] = creatures_of(zone, @tower, boss.position, 100.0)
    Instance.player_moved(zone, p1, tower.entity.position, {0.0, 0.0, 0.0})
    assert eventually(fn -> health(zone, p1) < elem(before, 0) - 5_000 end, 10_000)
    assert health(zone, aside) == elem(before, 1)

    fire(zone, guid, :tower_gone)
    assert eventually(fn -> creatures_of(zone, @tower, boss.position, 100.0) == [] end, 3_000)
  end

  test "a wipe: pools, bombs, probes and the tower go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -4.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_215)})
    fire(zone, guid, {:ability, index_of(boss, 63_484)})
    assert eventually(fn -> length(creatures_of(zone, @probe, boss.position, 100.0)) == 4 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert eventually(fn -> Instance.get_creature(zone, guid) == nil end, 3_000)

    assert eventually(
             fn ->
               creatures_of(zone, @probe, boss.position, 100.0) == [] and creatures_of(zone, @infused_unit, boss.position, 100.0) == []
             end,
             3_000
           )
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -10.0}, {8.0, -10.0}])

    for spell <- [63_215, 63_364, 63_484, 63_556], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(7_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 4
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
