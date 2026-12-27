defmodule BezgelorWorld.Script.GargantuaTest do
  @moduledoc """
  Gargantua (world boss, public event 852, the Defile) at Level 2, in a zone instance: the lifecycle every
  world boss shares and `BezgelorWorld.Scripts.Gargantua`: the containment bubble (the Vein, the barrier, the
  damage and the slow inside, the Euthanize that follows when the Vein lives), Lethargic wearing off, the Languid
  Spores line and the Isolation barrier. Abilities do not fire by themselves (their first cast is an hour away);
  the tests call them and the module's timers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{HeldHazards, Registry}
  alias BezgelorWorld.Scripts.{Gargantua, Scorchwing, WorldBoss}

  @boss 56_829
  @slug "gargantua"
  @script "WorldBoss(gargantua)"
  @vein 71_976
  @barrier 71_978
  @isolation_barrier 71_981
  @lethargic 82_929

  test "the data: public event 852, his anchor, five abilities, the helper creatures, no health phases" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 852
    assert boss.world_id == 1061
    assert boss.kill_objective_id == 5040
    assert boss.countdown_objective_id == 5039
    assert boss.level == 50
    assert boss.default == false
    assert boss.plates == nil
    assert boss.encounter.auto_attack == [82_914, 82_915]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [82_967, 82_950, 82_939, 82_980, 82_916]
    assert [%{health_below: 100.0}] = boss.encounter.phases
    # 1.0 in its document, lower while it is held
    assert boss.encounter.tuning["normal"].damage_scale == HeldHazards.adds(@boss)
    assert Enum.all?([boss.encounter | boss.encounter.abilities], &(&1[:provenance] in ["guess", "derived", "reference", nil]))
    assert [{Gargantua, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)

    adds = BezgelorData.Instances.world_bosses() |> Enum.find(&(&1["slug"] == @slug)) |> get_in(["encounters", Access.at(0), "adds"])
    assert Enum.sort(Enum.map(adds, & &1["creature_id"])) == [71_976, 71_978, 71_981]
  end

  test "Blighthaven's world has two bosses: a signal goes to the one named, the nearest to the GM, else Scorchwing" do
    gargantua = Map.fetch!(Registry.world_bosses(), @slug)
    scorchwing = Map.fetch!(Registry.world_bosses(), "scorchwing")
    assert scorchwing.default
    zone = start_zone(scripts: [{:map, :all, WorldBoss, gargantua}, {:map, :all, WorldBoss, scorchwing}])

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, %{boss: @slug}])
    assert script_state(zone, @script).phase == :arriving
    assert script_state(zone, "WorldBoss(scorchwing)").phase == :idle
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    # not named, but standing at his anchor (the GM command carries the position)
    :ok = trigger(zone, @script, :on_signal, [:summon, %{position: gargantua.position}])
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, %{position: gargantua.position}])
    assert script_state(zone, @script).phase == :arriving
    assert script_state(zone, "WorldBoss(scorchwing)").phase == :idle
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])

    # neither (the portal's trigger): Scorchwing, the world's default
    :ok = trigger(zone, @script, :on_signal, [:summon, nil])
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, nil])
    assert script_state(zone, "WorldBoss(scorchwing)").phase == :arriving
    assert script_state(zone, @script).phase == :idle
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health
  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  defp fight(offsets, extra \\ %{}) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities, extra: extra}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Gargantua, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_960 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [giant] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = giant.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Gargantua)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  # What prerequisite type 120 reads about the player (the zone's own view, Zone.PublicEvents.unit_view/2).
  defp public_event_teams(zone, player), do: BezgelorWorld.Zone.PublicEvents.unit_view(zone_state(zone), player).public_event_teams
  defp zone_state({zone_id, instance_id}), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))
  defp aura?(zone, player, spell), do: Enum.any?(Map.get(zone_state(zone).player_info[player], :auras, %{}), fn {_, a} -> a.spell4_id == spell end)

  test "summon, arrival at his anchor at level 50, the kill completes event 852" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{852 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    states = Map.new(public_events(zone)[852].objective_states, &{&1.id, &1.status})
    assert states[5040] == :active
    assert states[5039] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{852 => %{status: :success, objectives: %{5040 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Contaminated Containment: a Vein and a barrier 30 m away, a bubble that hurts and slows whoever is in it" do
    {zone, boss, guid, [inside, outside]} = fight([{0.0, -20.0}, {0.0, -90.0}])
    before = {health(zone, inside), health(zone, outside)}

    # His swings reach 10 m, so he first closes on the player 20 m off and stands (PR 865's reach).
    Process.sleep(300)
    assert eventually(fn -> Map.get(Instance.get_creature(zone, guid), :move) == nil end, 2_000)
    {bx, _, bz} = Instance.get_creature(zone, guid).entity.position
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    assert_action(zone, {:cast, :self, 82_916, _})

    s = encounter_state(zone, guid)
    assert %{centre: {cx, _cy, cz}} = s.bubble
    # 30 m from him, toward the player
    assert_in_delta :math.sqrt((cx - bx) * (cx - bx) + (cz - bz) * (cz - bz)), 30.0, 0.5
    assert [%{kind: :bubble, shapes: [15_490], tick_ms: 2_000}] = Map.values(s.zones)

    assert eventually(fn -> length(creatures_of(zone, @vein, boss.position, 100.0)) == 1 and length(creatures_of(zone, @barrier, boss.position, 100.0)) == 1 end, 2_000)
    # The Vein casts Euthanize (27 s), and the deadline is a timer.
    assert_action(zone, {:cast, {:spawned, :vein}, 82_979, _})
    assert :euthanize in timers(zone, guid)

    # The first tick (2 s): magic damage and Lethargic on the one inside, nothing for the one outside.
    assert eventually(fn -> health(zone, inside) < elem(before, 0) - 5_000 end, 5_000)
    assert_action(zone, {:apply_aura, ^inside, @lethargic, :self}, 3_000)
    assert eventually(fn -> aura?(zone, inside, @lethargic) end, 2_000)
    refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^outside, @lethargic, _}}, &1))
    assert health(zone, outside) == elem(before, 1)
  end

  test "killing the Vein ends the bubble and the Euthanize" do
    {zone, boss, guid, [p1]} = fight([{0.0, -20.0}])
    Process.sleep(300)
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    [vein] = eventually(fn -> list(creatures_of(zone, @vein, boss.position, 100.0)) end, 2_000)

    {:ok, :killed, _} = damage(zone, vein.entity.guid, p1, 2_000_000_000)
    Process.sleep(1_100)
    # (the sweep runs once a second)
    assert eventually(fn -> encounter_state(zone, guid).bubble == nil end, 4_000)
    assert encounter_state(zone, guid).zones == %{}
    refute :euthanize in timers(zone, guid)
    assert eventually(fn -> creatures_of(zone, @barrier, boss.position, 100.0) == [] end, 3_000)
    alive = health(zone, p1)
    fire(zone, guid, :euthanize)
    assert health(zone, p1) >= alive - 1_000_000
  end

  test "a Vein that lives 27 s euthanizes everyone in the bubble; a player outside lives" do
    {zone, boss, guid, [inside, outside]} = fight([{0.0, -20.0}, {0.0, -90.0}])
    Process.sleep(300)
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    assert eventually(fn -> list(creatures_of(zone, @vein, boss.position, 100.0)) end, 2_000)

    fire(zone, guid, :euthanize)
    assert eventually(fn -> health(zone, inside) <= 0 end, 2_000)
    assert health(zone, outside) > 0
    assert encounter_state(zone, guid).bubble == nil
    assert eventually(fn -> creatures_of(zone, @vein, boss.position, 100.0) == [] end, 3_000)
  end

  test "Lethargic stays on while its persistence holds (event 852, team 1, in combat) and wears off after the player leaves the bubble" do
    {zone, boss, guid, [p1]} = fight([{0.0, -20.0}], %{lethargic_ms: 100})
    # The once-a-second sweep and the bubble's tick are driven by hand: waiting for the real timers made the
    # test depend on how fast a loaded machine ran it (#307).
    hold_timers(zone, encounter_id(zone, guid))
    Process.sleep(300)
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    assert_action(zone, {:cast, :self, 82_916, _})
    # He is in the boss's public event on the Public Team (what prerequisite type 120 reads).
    assert public_event_teams(zone, p1)[852] == 1

    # The bubble's tick applies the real aura (Spell4 82929 with its persistence prerequisite 38825).
    [bubble] = Map.keys(encounter_state(zone, guid).zones)
    fire(zone, guid, {:zone, bubble})
    assert eventually(fn -> aura?(zone, p1, @lethargic) end, 2_000)
    # #312: the persistence check runs every zone tick; 38825 holds, so the aura is still there seconds later.
    Process.sleep(2_500)
    assert aura?(zone, p1, @lethargic), "Lethargic was removed by its persistence check (38825: event 852 on team 1, in combat)"

    # He stands in the bubble: the sweep leaves it.
    fire(zone, guid, :sweep)
    assert aura?(zone, p1, @lethargic), "Lethargic stays while he stands in the bubble"

    # He walks out of the bubble (the Vein is killed so that it ends, too).
    [vein] = eventually(fn -> list(creatures_of(zone, @vein, boss.position, 100.0)) end, 2_000)
    {:ok, :killed, _} = damage(zone, vein.entity.guid, p1, 2_000_000_000)
    {x, y, z} = boss.position
    Instance.player_moved(zone, p1, {x + 90.0, y, z}, {0.0, 0.0, 0.0})

    # (a sleep is only a lower bound for the 100 ms the sweep waits)
    Process.sleep(150)
    fire(zone, guid, :sweep)
    refute aura?(zone, p1, @lethargic)
  end

  test "Languid Spores: a line toward the player that burns for 30 s once its 3 s cast has run" do
    {zone, boss, guid, [in_line, aside]} = fight([{0.0, -15.0}, {40.0, 0.0}])
    before = {health(zone, in_line), health(zone, aside)}

    fire(zone, guid, {:ability, index_of(boss, 82_980)})
    assert_action(zone, {:cast, :self, 82_980, _})
    assert [%{kind: :languid_spores, shapes: [15_489], tick_ms: 1_000} = zone_state] = Map.values(encounter_state(zone, guid).zones)
    assert zone_state.ends_at - zone_state.starts_at == 30_000

    assert eventually(fn -> health(zone, in_line) < elem(before, 0) - 5_000 end, 9_000)
    assert health(zone, aside) == elem(before, 1)
  end

  # A Tier 8 Geist (55895) takes 75% of its Esper's threat and he turns to it.
  test "Languid Spores at a Geist he fights: the line burns toward the Geist" do
    {zone, boss, guid, [esper]} = fight([{0.0, -8.0}])
    {:ok, :damaged, _} = damage(zone, guid, esper, 200_000)
    :ok = BezgelorWorld.CombatCase.cast(zone, esper, {:spell4, 55_895})
    target = fn -> Instance.get_creature(zone, guid).ai.target_guid end
    assert eventually(fn -> target.() not in [nil, esper] end, 3_000), "he does not turn to the Geist"
    assert %{spawn_def: %{pet: _}} = Instance.get_creature(zone, target.())

    fire(zone, guid, {:ability, index_of(boss, 82_980)})
    assert [%{kind: :languid_spores}] = Map.values(encounter_state(zone, guid).zones)
  end

  test "Forlorn Rage: an Isolation Barrier closes round the victim for 7.1 s" do
    {zone, boss, guid, [p1]} = fight([{0.0, -10.0}])
    fire(zone, guid, {:isolate, p1})
    assert eventually(fn -> length(creatures_of(zone, @isolation_barrier, boss.position, 100.0)) == 1 end, 2_000)
    assert :isolation_gone in timers(zone, guid)
    fire(zone, guid, :isolation_gone)
    assert eventually(fn -> creatures_of(zone, @isolation_barrier, boss.position, 100.0) == [] end, 3_000)
  end

  test "Forlorn Rage's circle comes 1 s after it goes off and lasts 2 s: the barrier closes 3 s in" do
    {zone, boss, guid, [p1]} = fight([{0.0, -10.0}])
    fire(zone, guid, {:ability, index_of(boss, 82_939)})
    assert_action(zone, {:timer, {:isolate, ^p1}, 3_000}, 3_000)

    assert [{1_000, 2_000}] =
             for(
               %{effectType: 26, dataBits00: 82_940} = row <- BezgelorData.Store.get_spell4_effects(82_939),
               {:ok, circle} = BezgelorData.Store.get(:spells, 82_940),
               do: {row.delayTime, circle.cast_time}
             )
  end

  test "a wipe: the Vein, the barrier and the bubble go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -20.0}])
    Process.sleep(300)
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    assert eventually(fn -> list(creatures_of(zone, @vein, boss.position, 100.0)) end, 2_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert eventually(fn -> Instance.get_creature(zone, guid) == nil end, 3_000)
    assert eventually(fn -> creatures_of(zone, @vein, boss.position, 100.0) == [] and creatures_of(zone, @barrier, boss.position, 100.0) == [] end, 3_000)
  end

  test "the packets of his casts, spawns and the bubble are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, players} = fight([{0.0, -20.0}, {-6.0, -22.0}])

    for spell <- [82_967, 82_950, 82_980, 82_939], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    fire(zone, guid, {:isolate, hd(players)})
    Process.sleep(300)
    fire(zone, guid, {:ability, index_of(boss, 82_916)})
    Process.sleep(6_000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 4
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
    assert Enum.any?(packets, &match?({:server_entity_create, _}, &1))
    _ = Scorchwing
  end
end
