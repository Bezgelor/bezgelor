defmodule BezgelorWorld.Script.ZoeticTest do
  @moduledoc """
  Zoetic (world boss, public event 491, The Silent Clearing in Northern Wilderrun, in Western's world with Metal
  Maw, Dreamspore and King Honeygrave) at Level 2, in a zone instance: the lifecycle every world boss shares and
  `BezgelorWorld.Scripts.Zoetic`: Thunderclap, the tornados of Raging Storms, Nature's Fury (the Conductive Basin
  and the Hungering Roots) and the Mossy Guardians with their Natural Might. Abilities do not fire by themselves
  (their first cast is an hour away); the tests call them and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{WorldBoss, Zoetic}

  @boss 43_506
  @slug "zoetic"
  @script "WorldBoss(zoetic)"
  @tornado 59_000
  @guardian 59_029
  @basin 82_700
  @natural_might 69_490
  @raging_storms 69_713
  @moment 82_753
  # the Warrior's Kick (Spell4Base), an interrupt
  @kick 38_017

  test "the data: public event 491, his anchor, five abilities, the helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 491
    assert boss.world_id == 22
    assert boss.kill_objective_id == 2176
    assert boss.countdown_objective_id == 5036
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == [69_613]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [48_128, 69_713, 82_518, 82_551, 82_684]
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # the full damage
    assert boss.encounter.tuning["normal"].damage_scale == 1.0
    assert [{Zoetic, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [50_090, 51_091, 51_100, 58_944, 59_000, 59_029, 59_100, 59_268, 59_376]

    # He still has a fight in the final game's tables: the Reloaded kit is in the data.
    kit = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "abilities"])
    assert length(kit) >= 40
    assert Enum.all?([48_128, 69_713, 82_518, 82_551, 82_684, 82_700], &(&1 in Enum.map(kit, fn a -> a["spell4_id"] end)))
  end

  test "Western's world has four bosses: a signal goes to the one named, the nearest to the GM, else Dreamspore" do
    zoetic = Map.fetch!(Registry.world_bosses(), @slug)
    others = for slug <- ["dreamspore", "metal-maw", "king-honeygrave"], do: Map.fetch!(Registry.world_bosses(), slug)
    assert Map.fetch!(Registry.world_bosses(), "dreamspore").default
    refute zoetic.default
    zone = start_zone(scripts: for(b <- [zoetic | others], do: {:map, :all, WorldBoss, b}))
    names = ["WorldBoss(zoetic)", "WorldBoss(dreamspore)", "WorldBoss(metal-maw)", "WorldBoss(king-honeygrave)"]
    phases = fn -> for(n <- names, do: script_state(zone, n).phase) end
    send_all = fn data -> for n <- names, do: :ok = trigger(zone, n, :on_signal, [:summon, data]) end

    send_all.(%{boss: @slug})
    assert phases.() == [:arriving, :idle, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(%{position: zoetic.position})
    assert phases.() == [:arriving, :idle, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(nil)
    assert phases.() == [:idle, :arriving, :idle, :idle]
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health
  defp list([_ | _] = l), do: l
  defp list(_), do: nil
  defp zone_state({zone_id, instance_id}), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))
  defp aura?(zone, player, spell), do: Enum.any?(Map.get(zone_state(zone).player_info[player], :auras, %{}), fn {_, a} -> a.spell4_id == spell end)
  defp boss_aura?(zone, guid, spell), do: Enum.any?(Map.get(Instance.get_creature(zone, guid), :auras) || %{}, fn {_, a} -> a.spell4_id == spell end)

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Zoetic, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_960 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [zoetic] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = zoetic.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Zoetic)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp completed(zone, guid, spell, hit),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_cast_completed, [spell, hit]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at his anchor at level 50, the kill completes event 491" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{491 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[491].objective_states, &{&1.id, &1.status})
    assert states[2176] == :active
    assert states[5036] in [:active, :succeeded]
    # the Mossy Guardians and the Natural Might are on their way from the pull
    assert :guardians in timers(zone, guid)

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{491 => %{status: :success, objectives: %{2176 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Thunderclap: when the 3.5 s bar runs out the whole group takes the magic damage its spell did not hit" do
    {zone, boss, guid, [near, far, already]} = fight([{0.0, -6.0}, {60.0, 0.0}, {0.0, 8.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_518)})
    assert_action(zone, {:cast, :self, 82_518, _})
    before = {health(zone, near), health(zone, far), health(zone, already)}

    completed(zone, guid, 82_518, [already])
    assert health(zone, near) < elem(before, 0) - 1_000
    assert health(zone, far) < elem(before, 1) - 1_000
    assert health(zone, already) == elem(before, 2)
  end

  test "Raging Storms: a tornado every 5 s for the 30 s, each a 4 m circle of magic damage that goes after 10 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, 6.0}])
    fire(zone, guid, {:ability, index_of(boss, 69_713)})
    assert_action(zone, {:cast, :self, 69_713, _})
    for n <- 0..5, do: assert({:tornado, n} in timers(zone, guid))

    fire(zone, guid, {:tornado, 0})
    assert eventually(fn -> length(creatures_of(zone, @tornado, boss.position, 200.0)) == 1 end, 3_000)
    [zone_entry] = Map.values(encounter_state(zone, guid).zones)
    assert zone_entry.kind == :tornado
    assert zone_entry.ends_at - zone_entry.starts_at == 10_000

    # Standing in it hurts.
    Instance.player_moved(zone, p1, zone_entry.position, {0.0, 0.0, 0.0})
    before = health(zone, p1)
    [{id, _}] = Map.to_list(encounter_state(zone, guid).zones)
    fire(zone, guid, {:zone, id})
    assert eventually(fn -> health(zone, p1) < before end, 2_000)
  end

  # Warriors 2.5 m from him, facing him.
  defp fight_close(count) do
    {ox, _, oz} = BezgelorWorld.CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.5)
    {zone, boss, guid, players} = fight(for _ <- 1..count, do: {-ox, -oz})
    {bx, by, bz} = Instance.get_creature(zone, guid).entity.position
    for p <- players, do: Instance.player_moved(zone, p, {bx - ox, by, bz - oz}, {0.0, 0.0, 0.0})
    {zone, boss, guid, players}
  end

  defp armor(zone, guid), do: Instance.get_creature(zone, guid).interrupt_armor

  defp storms_begin(zone, boss, guid) do
    assert armor(zone, guid) == -1
    fire(zone, guid, {:ability, index_of(boss, @raging_storms)})
    assert_action(zone, {:cast, :self, @raging_storms, _})
    assert eventually(fn -> armor(zone, guid) == Zoetic.armor(:raging_storms) end, 1_000)
    Process.sleep(300)
  end

  test "Raging Storms, interrupted by a group within its 3 s cast: no storm, no tornados, his Moment of Opportunity" do
    {zone, boss, guid, players} = fight_close(Zoetic.armor(:raging_storms) + 1)
    storms_begin(zone, boss, guid)
    before = Enum.map(players, &health(zone, &1))
    for p <- players, do: cast(zone, p, @kick, guid)

    assert eventually(fn -> not encounter_state(zone, guid).storms end, 1_500)
    assert eventually(fn -> boss_aura?(zone, guid, @moment) end, 1_500)
    assert armor(zone, guid) == -1
    refute Enum.any?(timers(zone, guid), &(match?({:tornado, _}, &1) or &1 == :armor_off))
    # Past the end of the cast the storm would strike everyone once a second.
    Process.sleep(4_500)
    assert Enum.map(players, &health(zone, &1)) == before
  end

  test "Raging Storms, one player's interrupt is not enough: the armor goes back up and the storm strikes" do
    {zone, boss, guid, [p1]} = fight_close(1)
    storms_begin(zone, boss, guid)
    before = health(zone, p1)
    cast(zone, p1, @kick, guid)
    assert eventually(fn -> armor(zone, guid) == Zoetic.armor(:raging_storms) - 1 end, 1_000)

    assert eventually(fn -> armor(zone, guid) == -1 end, 4_000)
    refute boss_aura?(zone, guid, @moment)
    assert {:tornado, 5} in timers(zone, guid)
    assert eventually(fn -> health(zone, p1) < before end, 3_000)
  end

  test "Conduction: a Conductive Basin forms under the player after the 4 s cast and holds whoever enters (stun, burn)" do
    {zone, boss, guid, [p1, p2]} = fight([{0.0, -10.0}, {0.0, 60.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_551)})
    assert_action(zone, {:cast, :self, 82_551, _})
    assert eventually(fn -> encounter_state(zone, guid).zones != %{} end, 2_000)
    [{id, basin}] = Map.to_list(encounter_state(zone, guid).zones)
    assert basin.kind == :conductive_basin
    assert basin.aura == @basin
    assert basin.ends_at - basin.starts_at == 10_000

    Instance.player_moved(zone, p1, basin.position, {0.0, 0.0, 0.0})
    fire(zone, guid, {:zone, id})
    assert eventually(fn -> aura?(zone, p1, @basin) end, 3_000)
    refute aura?(zone, p2, @basin)
  end

  test "Rampant Growth: three strips grow where the player stood and hurt every 2 s for 10 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, -10.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_684)})
    assert_action(zone, {:cast, :self, 82_684, _})
    assert eventually(fn -> encounter_state(zone, guid).zones != %{} end, 2_000)
    [{id, roots}] = Map.to_list(encounter_state(zone, guid).zones)
    assert roots.kind == :hungering_roots
    assert length(roots.shapes) == 3
    assert roots.tick_ms == 2_000

    Instance.player_moved(zone, p1, roots.position, {0.0, 0.0, 0.0})
    before = health(zone, p1)
    fire(zone, guid, {:zone, id})
    assert eventually(fn -> health(zone, p1) < before end, 2_000)
  end

  test "the Mossy Guardians: two come, up to four, and each living one casts Natural Might on him" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    fire(zone, guid, :guardians)
    assert eventually(fn -> length(creatures_of(zone, @guardian, boss.position, 200.0)) == 2 end, 3_000)
    fire(zone, guid, :guardians)
    assert eventually(fn -> length(creatures_of(zone, @guardian, boss.position, 200.0)) == 4 end, 3_000)
    fire(zone, guid, :guardians)
    Process.sleep(300)
    assert length(creatures_of(zone, @guardian, boss.position, 200.0)) == 4
    assert :guardians in timers(zone, guid)

    # Each guardian starts Natural Might once (a 6.5 s cast, then a channel of up to 120 s), then it is left alone.
    refute boss_aura?(zone, guid, @natural_might)
    fire(zone, guid, :might)
    assert map_size(encounter_state(zone, guid).might) == 4
    assert eventually(fn -> boss_aura?(zone, guid, @natural_might) end, 12_000)
    fire(zone, guid, :might)
    assert map_size(encounter_state(zone, guid).might) == 4
    assert :might in timers(zone, guid)
    _ = p1
  end

  test "a wipe: the guardians, the tornados and the zones go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, :guardians)
    fire(zone, guid, {:tornado, 0})
    assert eventually(fn -> length(creatures_of(zone, @guardian, boss.position, 200.0)) == 2 end, 3_000)
    assert eventually(fn -> length(creatures_of(zone, @tornado, boss.position, 200.0)) == 1 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)

    assert eventually(
             fn -> creatures_of(zone, @guardian, boss.position, 200.0) == [] and creatures_of(zone, @tornado, boss.position, 200.0) == [] end,
             3_000
           )
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [48_128, 82_518, 82_551, 82_684, 69_713], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, :guardians)
    fire(zone, guid, {:tornado, 0})
    Process.sleep(6_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
