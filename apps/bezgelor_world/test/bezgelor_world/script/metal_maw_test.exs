defmodule BezgelorWorld.Script.MetalMawTest do
  @moduledoc """
  Metal Maw (world boss, public event 150, Deradune) at Level 2, in a zone instance:
  the lifecycle of every world boss (summon, arrival, spawn at the anchor, the kill and
  the event) and the mechanics of `BezgelorWorld.Scripts.MetalMaw`: the Foot Stomp chain
  with its grenades and adds, the laser field twice in a row and its burning line, the
  Release Drones, and the Reckless Bombardment (untargetable in the air, missiles, the
  crash). Abilities do not fire by themselves (their first cast is an hour away); the
  tests call them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{MetalMaw, WorldBoss}

  @boss 24_740
  @drone 56_918
  @slug "metal-maw"
  @script "WorldBoss(metal-maw)"

  setup do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    # (the triggered ones keep no repeat either)
    encounter = %{boss.encounter | abilities: abilities}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], MetalMaw, encounter}])
    {:ok, zone: zone, boss: boss}
  end

  test "the data: public event 150, the anchor, 10 abilities, three of them hazards, and he stays after a lost fight",
       %{boss: boss} do
    assert boss.public_event_id == 150
    assert boss.creature_id == @boss
    assert boss.kill_objective_id == 327
    assert boss.countdown_objective_id == 326
    assert boss.level == 50
    assert boss.world_id == 22
    assert {x, _, _} = boss.position
    assert_in_delta x, -5148.43, 0.01
    refute boss.encounter.despawn_on_reset
    assert boss.encounter.auto_attack == [63_334]

    spells = Enum.map(boss.encounter.abilities, & &1.spell4_id)

    assert spells == [40_797, 80_143, 80_144, 80_146, 41_304, 63_374, 40_907, 40_911, 40_992, 41_024]
    # The Reloaded kit: no Afterburner (40781) and no breath attack (Caustic Belch 63363).
    refute 40_781 in spells
    refute 63_363 in spells
    assert length(Enum.filter(boss.encounter.abilities, & &1.hazard)) == 3
    # the full damage
    assert boss.encounter.tuning["normal"].damage_scale == 1.0

    assert {WorldBoss, %{slug: "metal-maw"}} =
             Registry.lookup(:map, 22) |> Enum.find(fn {m, a} -> m == WorldBoss and a.slug == "metal-maw" end)

    assert [{MetalMaw, %{creature_id: @boss}}] = Registry.lookup(:creature, @boss)
  end

  defp warriors(zone, boss, offsets, opts \\ []) do
    {x, y, z} = boss.position

    for {{dx, dz}, i} <- Enum.with_index(offsets, 1) do
      enter(zone, connection(),
        id: 7_950 + i,
        position: {x + dx, y, z + dz},
        login: false,
        health: 50_000_000,
        luck: Keyword.get(opts, :luck, true),
        character: [level: 50, class: 1]
      )
      |> tough(zone)
    end
  end

  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  defp summon(zone, boss) do
    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: @slug}])
    [maw] = eventually(fn -> list(creatures_of(zone, @boss, boss.position)) end, 2_000)
    maw.entity.guid
  end

  defp list([_ | _] = l), do: l
  defp list(_), do: nil

  # The boss in a quiet fight: the players have hit him (a creature's spells reach the players on its threat list).
  defp fight(offsets, opts \\ []) do
    boss = Map.fetch!(Registry.world_bosses(), @slug)
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: nil, jitter_ms: 0})
    auto_attack = Keyword.get(opts, :auto_attack, boss.encounter.auto_attack)
    encounter = %{boss.encounter | abilities: abilities, auto_attack: auto_attack}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@boss], MetalMaw, encounter}])
    players = warriors(zone, boss, offsets, opts)
    guid = summon(zone, boss)
    for p <- players, do: {:ok, :damaged, _} = damage(zone, guid, p, 1)
    {zone, boss, guid, players}
  end

  defp encounter_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == MetalMaw)).id
  defp encounter_state(zone, guid), do: elem(Instance.scripts(zone, {:state, encounter_id(zone, guid)}), 1)
  defp encounter_timers(zone, guid), do: Enum.find(script_list(zone), &(&1.id == encounter_id(zone, guid))).timers

  defp fire(zone, guid, name, data \\ nil),
    do: Instance.scripts(zone, {:trigger, encounter_id(zone, guid), :on_timer, [name, data]})

  # The players the beams were aimed at, in order.
  defp beam_targets(zone), do: for({_, {:cast, :self, 41_304, target}} <- actions(zone), do: target)

  defp index_of(boss, spell), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell))
  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health

  test "summon, arrival, spawn at the anchor at level 50, the kill completes event 150", %{zone: zone, boss: boss} do
    [p1] = warriors(zone, boss, [{6.0, 0.0}])
    guid = summon(zone, boss)
    assert %{150 => %{status: :active}} = public_events(zone)
    assert script_state(zone, @script).phase == :active
    assert Instance.get_creature(zone, guid).entity.level == 50
    assert Map.new(public_events(zone)[150].objective_states, &{&1.id, &1.status})[327] == :active

    {:ok, :damaged, _} = damage(zone, guid, p1, 1)
    {:ok, :killed, _} = damage(zone, guid, p1, 2_000_000_000)

    assert %{150 => %{status: :success, objectives: %{327 => 1}}} = public_events(zone)
    assert script_state(zone, @script).phase == :defeated
  end

  test "a signal for Dreamspore, the other boss of Western Deradune's world, does not call Metal Maw", %{zone: zone} do
    :ok = trigger(zone, @script, :on_signal, [:summon, %{boss: "dreamspore"}])
    assert script_state(zone, @script).phase == :idle
  end

  test "Foot Stomp: the right hand, then the left, then grenades on up to five players that spawn Defender Drones" do
    offsets = for i <- 1..6, do: {-4.0 - i * 2.0, 3.0 * i}
    {zone, boss, guid, players} = fight(offsets)
    assert length(players) == 6

    fire(zone, guid, {:ability, index_of(boss, 80_143)})
    assert_action(zone, {:cast, :self, 80_143, _})
    # The left hand follows when the right one is done (its 2.0 s cast and 3.8 s channel), then the grenades.
    assert_action(zone, {:cast, :self, 80_144, _}, 9_000)
    assert_action(zone, {:cast, {:spawned, _}, 80_146, _}, 12_000)
    # Five grenades (the hazard units' casts), one per player, each a 3 s tracking circle.
    assert eventually(fn -> length(creatures_of(zone, 26_762, boss.position, 300.0)) >= 5 end, 3_000)

    # Where they land (3 s) an add comes out of each.
    assert eventually(fn -> length(creatures_of(zone, @drone, boss.position, 300.0)) >= 5 end, 6_000)
  end

  test "Plasma Beam: a burning line toward a player for 12 s, cast a second time right after; Plasma Burns on whoever is in it" do
    # Two players at a right angle seen from him: each beam is aimed at one of them, picked at random, and misses the other.
    # A swing (63334) can hurt either player before the first burn. Keep it out of this fight.
    # The players stand still and cannot deflect a tick. The boss still chooses each target.
    {zone, boss, guid, players} =
      fight([{0.0, -20.0}, {40.0, 0.0}], auto_attack: false, luck: false)

    {session, pid} = watch_damage(zone)
    before = Map.new(players, &{&1, health(zone, &1)})

    fire(zone, guid, {:ability, index_of(boss, 41_304)})
    assert_action(zone, {:cast, :self, 41_304, _})
    [aimed_at | _] = beam_targets(zone)
    [other] = players -- [aimed_at]
    state = encounter_state(zone, guid)
    assert map_size(state.zones) == 1
    assert state.second_beam
    assert :beam_again in encounter_timers(zone, guid)

    # The cast draws it (1.5 s); then every 1.9 s the players inside are burned: Plasma Burns is a DoT (2 s ticks).
    assert_action(zone, {:apply_aura, ^aimed_at, 40_793, _}, 9_000)

    deadline = System.monotonic_time(:millisecond) + 9_000

    assert_receive {:trace, ^pid, :call, {Instance, :apply_player_damage, 6},
                    [^aimed_at, amount, ^guid, %{spell4_id: 40_793, periodic: true}]},
                   9_000

    assert amount > 0
    assert health(zone, aimed_at) < before[aimed_at] - 1_000

    # The second beam picks its own target. A player missed by both must take no burn.
    if other not in beam_targets(zone) do
      assert health(zone, other) == before[other]

      # Include every trace through the health read, within the same damage deadline.
      ref = :trace.delivered(session, pid)
      remaining = max(deadline - System.monotonic_time(:millisecond), 0)
      assert_receive {:trace_delivered, ^pid, ^ref}, remaining

      refute_received {:trace, ^pid, :call, {Instance, :apply_player_damage, 6},
                       [^other, _, ^guid, %{spell4_id: 40_793}]}
    end

    # The second beam, 3.2 s after the first: a second zone.
    assert eventually(fn -> map_size(encounter_state(zone, guid).zones) == 2 or encounter_state(zone, guid).second_beam == false end, 4_000)
  end

  # Only this zone, and only the four fields that identify a hit. Sending the zone state
  # to the test would copy every creature and player on each tick.
  defp watch_damage({world, instance}) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    session = :trace.session_create(:metal_maw_damage, self(), [])
    on_exit(fn -> :trace.session_destroy(session) end)
    fields = [:"$1", :"$2", :"$3", :"$4"]
    spec = [{[:_, :"$1", :"$2", :"$3", :_, :"$4"], [], [{:message, fields}]}]
    1 = :trace.function(session, {Instance, :apply_player_damage, 6}, spec, [:local])
    1 = :trace.process(session, pid, true, [:call, :arity])
    {session, pid}
  end

  test "Release Drones: three Defender Drones on each side, the second three 3.8 s after the first, and they go" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}])
    fire(zone, guid, {:ability, index_of(boss, 63_374)})
    assert_action(zone, {:cast, :self, 63_374, _})
    assert eventually(fn -> length(creatures_of(zone, @drone, boss.position, 200.0)) == 3 end, 3_000)
    assert eventually(fn -> length(creatures_of(zone, @drone, boss.position, 200.0)) == 6 end, 6_000)

    fire(zone, guid, :drones_gone)
    assert eventually(fn -> creatures_of(zone, @drone, boss.position, 200.0) == [] end, 2_000)
  end

  # A Tier 8 Geist (55895) takes 75% of its Esper's threat and he turns to it.
  test "Release Drones at a Geist he fights: they come out at his sides as he faces the Geist" do
    {zone, _boss, guid, [esper]} = fight([{8.0, 0.0}])
    {:ok, :damaged, _} = damage(zone, guid, esper, 200_000)
    :ok = BezgelorWorld.CombatCase.cast(zone, esper, {:spell4, 55_895})
    target = fn -> Instance.get_creature(zone, guid).ai.target_guid end
    assert eventually(fn -> target.() not in [nil, esper] end, 3_000), "he does not turn to the Geist"
    geist = target.()
    assert %{spawn_def: %{pet: _}} = Instance.get_creature(zone, geist)

    # The Geist stands on his +x side, so the left three (23 m to the side) come out along z, not along x.
    {x, y, z} = Instance.get_creature(zone, guid).entity.position
    :ok = Instance.update_creature(zone, geist, &(&1 |> Map.delete(:move) |> put_in([:entity, Access.key(:position)], {x + 8.0, y, z})))
    fire(zone, guid, {:drones, :left})
    spots = for {_, {:spawn, @drone, {sx, _, sz}, _}} <- actions(zone), do: {sx - x, sz - z}
    assert length(spots) == 3
    assert Enum.any?(spots, fn {dx, dz} -> abs(dz) > 20.0 and abs(dx) < 5.0 end), "the drones do not face the Geist: #{inspect(spots)}"
  end

  test "Reckless Bombardment: he is out of reach in the air, missiles from both hands, then the crash and he lands" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])

    fire(zone, guid, {:ability, index_of(boss, 40_907)})
    assert_action(zone, {:cast, :self, 40_907, _})
    assert encounter_state(zone, guid).flight == :bombarding
    # Untargetable while he flies.
    assert {:error, :invulnerable} = damage(zone, guid, p1, 1)

    # The missiles start when the 2.3 s cast has run: a circle under the player, from each hand.
    assert_action(zone, {:cast, {:spawned, _}, 40_911, _}, 6_000)
    assert_action(zone, {:cast, {:spawned, _}, 40_992, _}, 6_000)

    # The crash (the 15 s of missiles shortened by calling the timer), then he lands.
    fire(zone, guid, :crash)
    assert_action(zone, {:cast, :self, 41_024, _}, 3_000)
    assert encounter_state(zone, guid).flight == :crashing
    fire(zone, guid, :landed)
    assert encounter_state(zone, guid).flight == nil
    assert {:ok, :damaged, _} = damage(zone, guid, p1, 1)
  end

  for {spell, hand} <- [{40_911, "left"}, {40_992, "right"}] do
    test "a missile from the #{hand} hand hurts who stays in its circle" do
      {zone, boss, guid, [p1]} = fight([{0.0, -12.0}], auto_attack: false, luck: false)
      before = health(zone, p1)
      fire(zone, guid, {:ability, index_of(boss, unquote(spell))})
      assert_action(zone, {:cast, {:spawned, _}, unquote(spell), _})
      # (it hits 1.5 s after the unit under the player casts it)
      assert eventually(fn -> health(zone, p1) < before end, 4_000)
    end
  end

  test "a wipe in the middle of his flight: he is home, at full health, on the ground and open to be hit, and the drones are gone" do
    {zone, boss, guid, [p1]} = fight([{0.0, -12.0}])
    fire(zone, guid, {:drones, :left})

    assert eventually(
             fn -> length(creatures_of(zone, @drone, boss.position, 200.0)) == 3 end,
             3_000
           )

    fire(zone, guid, {:ability, index_of(boss, 40_907)})
    assert encounter_state(zone, guid).flight == :bombarding
    {:ok, _} = Instance.leave(zone, p1)
    assert home_again(zone, guid, boss.position)
    assert encounter_state(zone, guid).flight == nil
    assert eventually(fn -> creatures_of(zone, @drone, boss.position, 200.0) == [] end, 3_000)
    assert script_state(zone, @script).phase == :active
  end

  test "the GM despawn signal for this boss removes it and goes back to idle", %{zone: zone, boss: boss} do
    guid = summon(zone, boss)
    :ok = trigger(zone, @script, :on_signal, [:despawn, %{boss: @slug}])
    assert Instance.get_creature(zone, guid) == nil
    assert script_state(zone, @script).phase == :idle
  end

  test "the packets of his casts, spawns and hazards are accepted by the client's parser (the oracle, when it is available)" do
    {zone, boss, guid, _players} = fight([{0.0, -8.0}, {-6.0, -10.0}])

    for spell <- [40_797, 41_304, 63_374, 80_143], do: fire(zone, guid, {:ability, index_of(boss, spell)})
    Process.sleep(14000)

    packets = collect_packets(300)
    starts = for {:server_spell_start, _} <- packets, do: :start
    assert length(starts) >= 4
    assert Enum.any?(packets, &match?({:server_spell_go, _}, &1))
  end
end
