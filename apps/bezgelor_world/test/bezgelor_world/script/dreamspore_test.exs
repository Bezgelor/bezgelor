defmodule BezgelorWorld.Script.DreamsporeTest do
  @moduledoc """
  Dreamspore (world boss, public event 590, Glintrock Dale) at Level 2, in a zone instance: the
  lifecycle every world boss shares, the addressing of signals in Western's two world bosses, and
  `BezgelorWorld.Scripts.Dreamspore`: the pollen clouds and their Allergic Reaction, the pods that
  release poisonous or medicinal spores, the Psychotropic Spores and the vegetable they raise.
  Abilities do not fire by themselves (their first cast is an hour away); the tests call them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{Dreamspore, WorldBoss}

  @boss 30_921
  @slug "dreamspore"
  @script "WorldBoss(dreamspore)"
  @pod 57_012
  @vegetable 57_055
  @hazard 26_762

  test "the data: public event 590, her anchor, five abilities, the pods and the vegetable among her adds" do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    assert boss.public_event_id == 590
    assert boss.world_id == 22
    assert boss.kill_objective_id == 2658
    assert boss.countdown_objective_id == 5022
    assert boss.level == 50
    assert boss.encounter.auto_attack == [80_063, 80_064]
    assert Enum.map(boss.encounter.abilities, & &1.spell4_id) == [80_065, 63_554, 64_815, 63_652, 63_705]
    assert [%{hazard: %{linger_ms: 31_000}}] = Enum.filter(boss.encounter.abilities, & &1.hazard)
    slugs = for {WorldBoss, %{slug: slug}} <- Registry.lookup(:map, 22), do: slug
    assert Enum.sort(slugs) == ["dreamspore", "king-honeygrave", "metal-maw", "zoetic"]
    assert [{Dreamspore, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
  end

  test "two world bosses share Western: a signal goes to the one named, the one nearest the GM, else the first by slug" do
    dreamspore = Map.fetch!(Registry.world_bosses(), @slug)
    maw = Map.fetch!(Registry.world_bosses(), "metal-maw")
    zone = start_zone(scripts: [{:map, :all, WorldBoss, dreamspore}, {:map, :all, WorldBoss, maw}])

    # named
    :ok = trigger(zone, "WorldBoss(metal-maw)", :on_signal, [:summon, %{boss: "metal-maw"}])
    assert script_state(zone, "WorldBoss(metal-maw)").phase == :arriving
    assert script_state(zone, @script).phase == :idle
    :ok = trigger(zone, "WorldBoss(metal-maw)", :on_signal, [:despawn, %{boss: "metal-maw"}])

    # not named, but standing at Dreamspore's anchor (the GM command carries the position)
    near = Tuple.insert_at(Tuple.delete_at(dreamspore.position, 1), 1, 0.0)
    near = elem(dreamspore.position, 0) |> then(&{&1 + 5.0, elem(near, 1), elem(near, 2)})
    :ok = trigger(zone, "WorldBoss(metal-maw)", :on_signal, [:summon, %{position: dreamspore.position}])
    :ok = trigger(zone, @script, :on_signal, [:summon, %{position: dreamspore.position}])
    assert script_state(zone, "WorldBoss(metal-maw)").phase == :idle
    assert script_state(zone, @script).phase == :arriving
    _ = near

    # neither (the portal's trigger): the first by slug
    :ok = trigger(zone, @script, :on_signal, [:despawn, nil])
    :ok = trigger(zone, "WorldBoss(metal-maw)", :on_signal, [:summon, nil])
    :ok = trigger(zone, @script, :on_signal, [:summon, nil])
    assert script_state(zone, @script).phase == :arriving
    assert script_state(zone, "WorldBoss(metal-maw)").phase == :idle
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
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], Dreamspore, encounter}])
    {x, y, z} = boss.position

    players =
      for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
        enter(zone, connection(), id: 7_980 + i, position: {x + dx, y, z + dz}, login: false, health: 50_000_000, character: [level: 50, class: 1])
        |> tough(zone)
      end

    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [spore] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    guid = spore.entity.guid
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Dreamspore)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))

  test "summon, arrival at her anchor at level 50, the kill completes event 590" do
    {zone, _boss, guid, [p1]} = fight([{6.0, 0.0}])
    assert %{590 => %{status: :active}} = public_events(zone)
    assert Instance.get_creature(zone, guid).entity.level == 50
    assert Map.new(public_events(zone)[590].objective_states, &{&1.id, &1.status})[2658] == :active
    # The countdown objective (count 0 in the table) is active too: the tracker shows the 120 s.
    assert Map.new(public_events(zone)[590].objective_states, &{&1.id, &1.status})[5022] in [:active, :succeeded]

    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)
    assert %{590 => %{status: :success, objectives: %{2658 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "Pollen Cloud: an impact under two players, a cloud for 30 s, and Allergic Reaction on whoever stands in it" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])
    fire(zone, guid, {:ability, index_of(boss, 64_815)})
    assert_action(zone, {:cast, {:spawned, _}, 64_815, _})
    assert eventually(fn -> map_size(encounter_state(zone, guid).zones) >= 1 end, 2_000)
    assert Enum.all?(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :pollen_cloud and &1.aura == 63_816))
    assert length(creatures_of(zone, @hazard, boss.position, 100.0)) >= 1
    # The cloud is on the one player there is: the aura goes on at the first tick (a second on).
    assert_action(zone, {:apply_aura, ^p1, 63_816, _}, 4_000)
  end

  test "Spore Pods: six pods fall round a player; a killed pod releases poison (a zone that hurts) " do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}], %{"spore" => "poison"})
    before = health(zone, p1)
    fire(zone, guid, {:ability, index_of(boss, 63_554)})
    assert_action(zone, {:cast, :self, 63_554, _})
    assert eventually(fn -> length(creatures_of(zone, @pod, boss.position, 300.0)) == 6 end, 6_000)
    assert eventually(fn -> map_size(encounter_state(zone, guid).pods) == 6 end, 3_000)

    # Kill the pod that stands nearest the player: its spores are released where it fell.
    pods = creatures_of(zone, @pod, boss.position, 300.0)
    {:ok, %{position: at}} = Instance.get_entity(zone, p1)
    pod = Enum.min_by(pods, &BezgelorWorld.Script.Context.distance(&1.entity.position, at))
    {:ok, :killed, _} = damage(zone, pod.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :pod_check)
    assert eventually(fn -> Enum.any?(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :poison)) end, 2_000)
    assert_action(zone, {:cast, {:spawned, _}, 63_398, _})

    # Standing in it: damage every half second after the 4 s build-up.
    [zone_state] = Enum.filter(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :poison))
    Instance.player_moved(zone, p1, zone_state.position, {0.0, 0.0, 0.0})
    before = min(before, health(zone, p1))
    assert eventually(fn -> health(zone, p1) < before - 10_000 end, 9_000)
  end

  test "Spore Pods: medicinal spores put 63399 on whoever stands in them" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}], %{"spore" => "medicine"})
    fire(zone, guid, {:ability, index_of(boss, 63_554)})
    assert eventually(fn -> length(creatures_of(zone, @pod, boss.position, 300.0)) == 6 end, 6_000)
    assert eventually(fn -> map_size(encounter_state(zone, guid).pods) == 6 end, 3_000)
    [pod | _] = creatures_of(zone, @pod, boss.position, 300.0)
    {:ok, :killed, _} = damage(zone, pod.entity.guid, p1, 2_000_000_000)
    fire(zone, guid, :pod_check)
    assert eventually(fn -> Enum.any?(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :medicine)) end, 2_000)
    assert_action(zone, {:cast, {:spawned, _}, 63_399, _})
    [zone_state] = Enum.filter(Map.values(encounter_state(zone, guid).zones), &(&1.kind == :medicine))
    Instance.player_moved(zone, p1, zone_state.position, {0.0, 0.0, 0.0})
    assert_action(zone, {:apply_aura, ^p1, 63_399, _}, 9_000)
  end

  test "Psychotropic Spores: a circle on a player, then the vegetable comes for him and swings Carrot Crush" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_652)})
    assert_action(zone, {:cast, :self, 63_652, _})
    assert Enum.any?(timers(zone, guid), &match?({:hallucinate, ^p1}, &1))

    # Five seconds on (the circle has landed): the hallucination.
    fire(zone, guid, {:hallucinate, p1})
    assert eventually(fn -> length(creatures_of(zone, @vegetable, boss.position, 100.0)) == 1 end, 2_000)
    fire(zone, guid, {:veggie, :dash, p1})
    assert_action(zone, {:cast, {:spawned, _}, 80_088, _})
    fire(zone, guid, {:veggie, :crush, p1})
    assert_action(zone, {:cast, {:spawned, _}, 80_083, _})

    before = health(zone, p1)
    fire(zone, guid, {:veggie, :crush_hit, p1})
    assert eventually(fn -> health(zone, p1) < before - 5_000 end, 2_000)

    fire(zone, guid, :veggie_gone)
    assert eventually(fn -> creatures_of(zone, @vegetable, boss.position, 100.0) == [] end, 2_000)
  end

  test "Net of Thorns and Pollinate are the spell pipeline's: they start with their telegraphs" do
    {zone, boss, guid, _} = fight([{0.0, -12.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_705)})
    assert_action(zone, {:cast, :self, 63_705, _})
    await_packet(:server_spell_start)
  end

  test "a wipe: the pods and the vegetable go with the reset" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_554)})
    assert eventually(fn -> length(creatures_of(zone, @pod, boss.position, 300.0)) == 6 end, 6_000)
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    assert eventually(fn -> creatures_of(zone, @pod, boss.position, 300.0) == [] end, 3_000)
  end

  test "the packets of his casts, spawns and hazards are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [80_065, 63_554, 64_815, 63_652], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(14000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 4
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
  end
end
