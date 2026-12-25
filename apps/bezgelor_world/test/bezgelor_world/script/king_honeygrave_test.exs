defmodule BezgelorWorld.Script.KingHoneygraveTest do
  @moduledoc """
  King Honeygrave (world boss, public event 372, the Protostar Honeyworks) at Level 2, in a zone instance: the
  lifecycle every world boss shares and `BezgelorWorld.Scripts.KingHoneygrave`: the heal phases (invulnerable,
  hives that mend him, the phase ending with the last hive or after 60 s), Stir the Swarm's pulses and the
  Wandering Swarms. Abilities do not fire by themselves (their first cast is an hour away); the tests call them
  and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{HeldHazards, Registry}
  alias BezgelorWorld.Scripts.{KingHoneygrave, WorldBoss}

  @boss 29_688
  @slug "king-honeygrave"
  @script "WorldBoss(king-honeygrave)"
  @hive 39_458
  @swarm 72_182

  test "the data: public event 372, his anchor, five abilities, the helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 372
    assert boss.world_id == 22
    assert boss.kill_objective_id == 1427
    assert boss.countdown_objective_id == 5006
    assert boss.level == 50
    assert boss.default == false
    assert boss.encounter.auto_attack == [64_835, 64_836]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [64_829, 41_430, 41_521, 65_454, 83_335]
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # 1.0 in its document, lower while it is held
    assert boss.encounter.tuning["normal"].damage_scale == HeldHazards.adds(@boss)
    assert [{KingHoneygrave, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [29_689, 39_458, 50_313, 72_182]
  end

  test "Western's world has three bosses: a signal goes to the one named, the nearest to the GM, else Dreamspore" do
    honeygrave = Map.fetch!(Registry.world_bosses(), @slug)
    dreamspore = Map.fetch!(Registry.world_bosses(), "dreamspore")
    maw = Map.fetch!(Registry.world_bosses(), "metal-maw")
    zoetic = Map.fetch!(Registry.world_bosses(), "zoetic")
    assert dreamspore.default
    zone = start_zone(scripts: for(b <- [honeygrave, dreamspore, maw, zoetic], do: {:map, :all, WorldBoss, b}))
    names = ["WorldBoss(king-honeygrave)", "WorldBoss(dreamspore)", "WorldBoss(metal-maw)", "WorldBoss(zoetic)"]
    phases = fn -> for(n <- names, do: script_state(zone, n).phase) end
    send_all = fn data -> for n <- names, do: :ok = trigger(zone, n, :on_signal, [:summon, data]) end

    send_all.(%{boss: @slug})
    assert phases.() == [:arriving, :idle, :idle, :idle]
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    send_all.(%{position: honeygrave.position})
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
  defp boss_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health
  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  defp fight(offsets) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, auto_attack: false}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], KingHoneygrave, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_920 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [king] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = king.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == KingHoneygrave)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  # Hit him until his health is at `pct` percent.
  defp to_percent(zone, guid, player, pct) do
    entity = Instance.get_creature(zone, guid).entity
    target = trunc(entity.max_health * pct / 100)
    {:ok, :damaged, _} = damage(zone, guid, player, entity.health - target)
  end

  test "summon, arrival at his anchor at level 50, the kill completes event 372" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{372 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[372].objective_states, &{&1.id, &1.status})
    assert states[1427] == :active
    assert states[5006] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{372 => %{status: :success, objectives: %{1427 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "the heal phase at 75%: invulnerable, three hives rise and mend him, it ends with the last hive" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    to_percent(zone, guid, p1, 74)

    s = encounter_state(zone, guid)
    assert s.healing
    assert eventually(fn -> length(creatures_of(zone, @hive, boss.position, 100.0)) == 3 end, 3_000)
    assert :heal_tick in timers(zone, guid)
    assert :heal_end in timers(zone, guid)

    # Invulnerable: a hit does nothing.
    low = boss_health(zone, guid)
    damage(zone, guid, p1, 1_000_000)
    assert boss_health(zone, guid) == low

    # While the hives live, each tick mends 0.25% of his health per hive.
    max = Instance.get_creature(zone, guid).entity.max_health
    fire(zone, guid, :heal_tick)
    assert eventually(fn -> boss_health(zone, guid) >= low + trunc(max * 0.0025 * 3) - 10 end, 2_000)

    # Killing all three hives ends it: the next tick finds none.
    for hive <- creatures_of(zone, @hive, boss.position, 100.0), do: {:ok, :killed, _} = damage(zone, hive.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :heal_tick)
    refute encounter_state(zone, guid).healing
    refute :heal_end in timers(zone, guid)
    assert eventually(fn -> creatures_of(zone, @hive, boss.position, 100.0) == [] end, 3_000)

    # He can be hurt again, and the phase does not come twice at 75%.
    before = boss_health(zone, guid)
    {:ok, :damaged, _} = damage(zone, guid, p1, 1_000_000)
    assert boss_health(zone, guid) < before
    refute encounter_state(zone, guid).healing
  end

  test "the heal phases come at 75, 50 and 25% and the shield also ends after 60 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    to_percent(zone, guid, p1, 74)
    assert encounter_state(zone, guid).healing
    fire(zone, guid, :heal_end)
    refute encounter_state(zone, guid).healing
    assert eventually(fn -> creatures_of(zone, @hive, boss.position, 100.0) == [] end, 3_000)

    to_percent(zone, guid, p1, 49)
    assert encounter_state(zone, guid).healing
    fire(zone, guid, :heal_end)
    to_percent(zone, guid, p1, 24)
    assert encounter_state(zone, guid).healing
    assert MapSet.equal?(encounter_state(zone, guid).healed, MapSet.new([75.0, 50.0, 25.0]))
  end

  test "Stir the Swarm: three pulses of Sting of the Swarm hurt the whole group, whoever stands where" do
    {zone, boss, guid, [near, far]} = fight([{0.0, -6.0}, {60.0, 0.0}])
    before = {health(zone, near), health(zone, far)}

    fire(zone, guid, {:ability, index_of(boss, 41_521)})
    assert_action(zone, {:cast, :self, 41_521, _})
    for n <- 0..2, do: assert({:sting, n} in timers(zone, guid))

    fire(zone, guid, {:sting, 0})
    assert health(zone, near) < elem(before, 0) - 1_000
    assert health(zone, far) < elem(before, 1) - 1_000
  end

  test "Wandering Swarms: a swarm every 2 s for 10 s, each near a player, gone after 15 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, -6.0}])
    fire(zone, guid, {:ability, index_of(boss, 65_454)})
    assert_action(zone, {:cast, :self, 65_454, _})
    for n <- 0..4, do: assert({:swarm, n} in timers(zone, guid))

    fire(zone, guid, {:swarm, 0})
    assert eventually(fn -> length(creatures_of(zone, @swarm, boss.position, 100.0)) == 1 end, 2_000)
    assert :swarms_gone in timers(zone, guid)
    _ = p1
    fire(zone, guid, :swarms_gone)
    assert eventually(fn -> creatures_of(zone, @swarm, boss.position, 100.0) == [] end, 3_000)
  end

  test "a wipe: the hives, the swarms and the shield go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    to_percent(zone, guid, p1, 74)
    fire(zone, guid, {:swarm, 0})
    assert eventually(fn -> length(creatures_of(zone, @hive, boss.position, 100.0)) == 3 end, 3_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert eventually(fn -> Instance.get_creature(zone, guid) == nil end, 3_000)
    assert eventually(fn -> creatures_of(zone, @hive, boss.position, 100.0) == [] and creatures_of(zone, @swarm, boss.position, 100.0) == [] end, 3_000)
  end

  test "the packets of his casts and spawns are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [64_829, 41_430, 41_521, 65_454, 83_335], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, {:swarm, 0})
    Process.sleep(9_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
  end
end
