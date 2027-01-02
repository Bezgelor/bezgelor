defmodule BezgelorWorld.Script.ScorchwingTest do
  @moduledoc """
  Scorchwing (world boss, public event 855, Blighthaven) at Level 2, in a zone instance: the
  lifecycle every world boss shares and `BezgelorWorld.Scripts.Scorchwing`: the Fixated / egg
  cycle (the guardians, the Shaman's tending, the Burning Cinders and Flickering Flames fields), the
  path Flame Paths leaves burning and the Wind Buffet's ring of fire. Abilities do not fire by
  themselves (their first cast is an hour away); the tests call them and the cycle's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{Scorchwing, WorldBoss}

  @boss 53_918
  @slug "scorchwing"
  @script "WorldBoss(scorchwing)"
  @shaman 59_738
  @blazer 59_744
  @hazard 26_762

  test "the data: public event 855, her anchor, five abilities, the helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 855
    assert boss.world_id == 1061
    assert boss.kill_objective_id == 5053
    assert boss.countdown_objective_id == 5052
    assert boss.level == 50
    assert boss.encounter.auto_attack == [76_065, 76_066]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [69_922, 69_980, 69_942, 69_880, 70_073]
    assert [%{health_below: 100.0}] = boss.encounter.phases
    assert Enum.sort(for {WorldBoss, %{slug: slug}} <- Registry.lookup(:map, 1061), do: slug) == ["gargantua", "scorchwing"]
    assert [{Scorchwing, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [54_666, 59_716, 59_738, 59_744, 59_746, 63_534]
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
    encounter = %{boss.encounter | abilities: abilities}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Scorchwing, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_970 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, nil])
    [wing] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = wing.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Scorchwing)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at her anchor at level 50, the kill completes event 855" do
    {zone, boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{855 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    assert Map.new(public_events(zone)[855].objective_states, &{&1.id, &1.status})[5053] == :active
    # The first egg is 120 s into the fight.
    assert :egg_start in timers(zone, guid)
    _ = boss

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{855 => %{status: :success, objectives: %{5053 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  # What the client's battle music asks of a unit: in combat, and its target the player (WildStar64.exe 0x1404731da).
  test "a player who comes upon her fight is told that she is in combat and whom she targets" do
    {zone, boss, guid, [fighter]} = fight([{6.0, 0.0}])
    eventually(fn -> Map.get(Instance.get_creature(zone, guid), :announced_target) == fighter end, 3_000)

    {world_id, instance_id} = zone
    viewer = self()
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove_all(viewer) end)
    {packets, _session} = BezgelorProtocol.CreatureView.enter_world(%{instance_id: instance_id}, world_id, boss.position)

    about_her = for {opcode, <<^guid::little-32, rest::binary>>} <- packets, do: {opcode, rest}
    assert {:server_unit_entered_combat, <<1>>} in about_her
    assert [<<^fighter::little-32, threat::little-32>>] = for({:server_entity_target_unit, rest} <- about_her, do: rest)
    assert threat > 0

    order = Enum.map(about_her, &elem(&1, 0))
    assert Enum.find_index(order, &(&1 == :server_entity_create)) < Enum.find_index(order, &(&1 == :server_unit_entered_combat))
  end

  test "Flame Paths leaves the path burning for 20 s: the player in the line is hurt every half second, one aside is not" do
    {zone, boss, guid, [in_line, aside]} = fight([{0.0, -20.0}, {45.0, 0.0}])
    before = {health(zone, in_line), health(zone, aside)}

    fire(zone, guid, {:ability, index_of(boss, 69_980)})
    assert_action(zone, {:cast, :self, 69_980, _})
    assert [%{kind: :flaming_path}] = Map.values(encounter_state(zone, guid).zones)

    # The 2.5 s cast and the 1 s of the proxy's cast, then a tick every 0.5 s.
    assert eventually(fn -> health(zone, in_line) < elem(before, 0) - 10_000 end, 9_000)
    first = health(zone, in_line)
    assert eventually(fn -> health(zone, in_line) < first - 3_000 end, 3_000)
    assert health(zone, aside) == elem(before, 1)
  end

  test "Wind Buffet: a 20 s cast, and the ring of fire (50 to 75 m) for 20 s after it" do
    {zone, boss, guid, _} = fight([{0.0, -20.0}])
    fire(zone, guid, {:ability, index_of(boss, 70_073)})
    assert_action(zone, {:cast, :self, 70_073, _})
    assert [%{kind: :wind_buffet_flames, shapes: [11_204], tick_ms: 500}] = Map.values(encounter_state(zone, guid).zones)
    now = System.monotonic_time(:millisecond)
    [zone_state] = Map.values(encounter_state(zone, guid).zones)
    assert zone_state.ends_at - zone_state.starts_at == 20_000
    assert zone_state.starts_at - now > 15_000
  end

  test "the egg: guardians, fire fields and the Shaman's tending for 60 s, nothing is cast, then she hatches" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])

    fire(zone, guid, :egg_start)
    s = encounter_state(zone, guid)
    assert s.egg
    # Four Burning Cinders fields (a hazard unit each, casting the spell for the circle) and their zones.
    assert length(Enum.filter(Map.values(s.zones), &(&1.kind == :cinder))) == 4
    assert eventually(fn -> length(creatures_of(zone, @hazard, boss.position, 100.0)) == 4 end, 2_000)
    assert_action(zone, {:cast, {:spawned, _}, 70_098, _})
    # The guardians: one Shaman and one Blazer.
    assert eventually(fn -> length(creatures_of(zone, @shaman, boss.position, 100.0)) == 1 and length(creatures_of(zone, @blazer, boss.position, 100.0)) == 1 end, 2_000)
    assert :egg_end in timers(zone, guid)
    assert :flames in timers(zone, guid)

    # An ability that falls due in the egg waits.
    fire(zone, guid, {:ability, index_of(boss, 69_922)})
    refute Enum.any?(actions(zone), &match?({_, {:cast, :self, 69_922, _}}, &1))

    # The Shaman tends her: 0.5% of her health.
    max = Instance.get_creature(zone, guid).entity.max_health
    {:ok, _, _} = damage(zone, guid, p1, div(max, 2))
    low = Instance.get_creature(zone, guid).entity.health
    fire(zone, guid, :shaman_tick)
    assert eventually(fn -> Instance.get_creature(zone, guid).entity.health > low end, 2_000)

    # After 25 s four Flickering Flames join.
    fire(zone, guid, :flames)
    assert length(Enum.filter(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :flame))) == 4

    # She hatches: the guardians and the fields are gone, the next egg is 120 s away.
    fire(zone, guid, :egg_end)
    refute encounter_state(zone, guid).egg
    assert encounter_state(zone, guid).zones == %{}
    assert eventually(fn -> creatures_of(zone, @shaman, boss.position, 100.0) == [] and creatures_of(zone, @hazard, boss.position, 100.0) == [] end, 3_000)
    assert :egg_start in timers(zone, guid)
  end

  test "a player standing in a Burning Cinders field is hurt every tick" do
    {zone, _boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, :egg_start)
    [field | _] = encounter_state(zone, guid).zones |> Map.values() |> Enum.filter(&(&1.kind == :cinder))
    before = health(zone, p1)
    Instance.player_moved(zone, p1, field.position, {0.0, 0.0, 0.0})
    assert eventually(fn -> health(zone, p1) < before - 5_000 end, 4_000)
  end

  test "a wipe: the fields and the guardians go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -8.0}])
    fire(zone, guid, :egg_start)
    assert eventually(fn -> creatures_of(zone, @shaman, boss.position, 100.0) != [] end, 2_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    # (an egg stands still; she can walk again)
    refute Instance.get_creature(zone, guid).script_flags.stationary
    refute encounter_state(zone, guid).egg
    assert eventually(fn -> creatures_of(zone, @shaman, boss.position, 100.0) == [] end, 3_000)
  end

  test "the packets of his casts, spawns and hazards are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [69_922, 69_980, 69_942], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(9000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 3
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
  end
end
