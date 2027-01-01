defmodule BezgelorWorld.Script.KraggarTest do
  @moduledoc """
  The proof encounter, end to end in a zone instance: Kraggar the
  Earth-Render (world boss, public event 169) from its `script` block in
  `world-bosses.json`, run by the WorldBoss map script and the generic
  Encounter creature script. Summon, arrival countdown, spawn at its anchor,
  abilities on timers through the spell pipeline, health phases (75/50/25%),
  kill credit and the public event's completion; and a wipe: the boss despawns,
  "reforms" and comes back at full health. The data's timers are shortened so
  the test runs in seconds; the abilities, spells and phases are the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [cast: 4]

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{Kraggar, WorldBoss}

  @kraggar 26_732
  @tectonic_fracture 83_073
  @kick 38_017
  @cloud 26_762

  setup do
    boss = Map.fetch!(Registry.world_bosses(), "kraggar")

    # Every ability's first cast 150 ms into its phase, then each 1.5 s.
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 150, every_ms: 1_500, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities}
    boss = %{boss | arrival_ms: 200, encounter: encounter}

    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@kraggar], Kraggar, encounter}])
    {:ok, zone: zone, boss: boss}
  end

  test "the data: public event 169, its anchor, four phases, nine abilities, despawn on reset", %{boss: boss} do
    assert boss.public_event_id == 169
    assert boss.creature_id == @kraggar
    assert boss.kill_objective_id == 506
    # Scripted spawns have no captured level: the boss says it (the template placeholder is level 11).
    assert boss.level == 50
    assert {x, _, _} = boss.position
    assert_in_delta x, 3536.93, 0.01
    assert Enum.map(boss.encounter.phases, & &1.health_below) == [100.0, 75.0, 50.0, 25.0]
    assert length(boss.encounter.abilities) == 9
    assert boss.encounter.despawn_on_reset
    assert [{:signal, :map, "boss_reset", %{}}] = boss.encounter.on_reset

    # The registry binds both scripts from the JSON.
    assert {WorldBoss, %{slug: "kraggar"}} = Enum.find(Registry.lookup(:map, 51), fn {m, a} -> m == WorldBoss and a.slug == "kraggar" end)
    assert [{Kraggar, %{creature_id: @kraggar}}] = Registry.lookup(:creature, @kraggar)
  end

  defp summon(zone, boss, opts \\ []) do
    {x, y, z} = boss.position
    player = enter(zone, connection(), Keyword.merge([position: {x + 6.0, y, z}, health: 50_000_000], opts)) |> tough(zone)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])

    assert %{169 => %{status: :active}} = public_events(zone)
    assert script_state(zone, "WorldBoss(kraggar)").phase == :arriving

    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    {player, kraggar.entity.guid}
  end

  defp match_list([_ | _] = list), do: list
  defp match_list(_), do: nil

  defp script_id(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Kraggar)).id

  defp encounter_state(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, script_id(zone, guid)})
    state
  end

  defp health_to(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, c.entity.health - target)
  end

  test "summon, spawn, abilities on timers, phases at 75/50/25%, kill credit and the event completes", %{zone: zone, boss: boss} do
    {player, guid} = summon(zone, boss)
    assert script_state(zone, "WorldBoss(kraggar)").phase == :active
    assert Instance.get_creature(zone, guid).entity.level == 50

    # The public event's tracker (BezgelorWorld.Zone.PublicEvents): the player
    # in the area joined when the event started (before the boss appeared);
    # the countdown (507) ran, the kill objective (506) is active and the boss
    # is its unit.
    await_packet(:server_public_event_start)
    await_packet(:server_entity_create)
    states = Map.new(public_events(zone)[169].objective_states, &{&1.id, &1.status})
    assert states[506] == :active
    assert states[507] in [:active, :succeeded]
    assert eventually(fn -> public_events(zone)[169].units >= 1 end, 2_000)

    # The pull: phase 1 abilities start (Pulverize at its target, Rock Toss, Micro Quake).
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    assert encounter_state(zone, guid).phase == 1
    assert_action(zone, {:cast, :self, 64_925, _})
    # The cast goes through the spell pipeline: ServerSpellStart to the player.
    await_packet(:server_spell_start)

    # The timers did their job: from here the test fires them (see the phase-2 wait below).
    hold_timers(zone, script_id(zone, guid), 0)

    # 70%: phase 2 opens with Tectonic Fracture; Earth Surge joins the rotation.
    health_to(zone, guid, player, 70)
    assert encounter_state(zone, guid).phase == 2
    assert_action(zone, {:cast, :self, @tectonic_fracture, _})
    # A phase-2 ability (Earth Surge or Earthquake) gets its turn once the boss is free.
    # (The shortened rotation has four abilities retrying every 500 ms for a boss that is
    # busy casting, and the one that cast last re-wins each time it frees, so on timers
    # alone Earth Surge can starve for as long as the test cares to wait. The timers were
    # held after the first cast; the ability's timer is fired by hand until the boss is
    # free for it.)
    earth_surge = ability_index(boss, 66_675)

    assert eventually(
             fn ->
               fire(zone, guid, {:ability, earth_surge})
               Enum.any?(actions(zone), &match?({_, {:cast, :self, 66_675, _}}, &1))
             end,
             15_000
           )

    # 20%: straight to phase 4 (Giga Quake), skipping 3.
    health_to(zone, guid, player, 20)
    assert encounter_state(zone, guid).phase == 4

    xp_before = player_xp(zone, player)
    {:ok, :killed, _} = damage(zone, guid, player, 100_000_000)

    assert %{169 => %{status: :success, objectives: %{506 => 1}}} = public_events(zone)
    await_packet(:server_public_event_end, 10_000)
    assert script_state(zone, "WorldBoss(kraggar)").phase == :defeated
    # Kill credit through the zone's kill path: experience for the player on its threat list.
    assert player_xp(zone, player) > xp_before
    # A world boss doesn't respawn on its own timer: the map script brings it back.
    assert Instance.get_creature(zone, guid).spawn_def.respawn_time_ms == 0
  end

  test "a wipe: the boss despawns, reforms after the countdown and returns at full health", %{zone: zone, boss: boss} do
    {player, guid} = summon(zone, boss)
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    health_to(zone, guid, player, 60)

    # Everyone gone: no threat left, the encounter resets.
    {:ok, _} = Instance.leave(zone, player)
    assert eventually(fn -> Instance.get_creature(zone, guid) == nil end, 3_000)
    assert_action(zone, {:signal, :map, "boss_reset", _})

    [again] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 3_000)
    assert again.entity.guid != guid
    assert again.entity.health == again.entity.max_health
    assert %{169 => %{status: :active}} = public_events(zone)
  end

  # (A level-3 default entity: a raid boss's health pool for the player.)
  defp tough(player, zone) do
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    player
  end

  # A boss whose rotation never fires on its own (the tests call the timers).
  defp start_quiet do
    boss = Map.fetch!(Registry.world_bosses(), "kraggar")
    abilities = Enum.map(boss.encounter.abilities, &%{&1 | first_ms: 3_600_000, every_ms: 3_600_000, jitter_ms: 0})
    encounter = %{boss.encounter | abilities: abilities}
    boss = %{boss | arrival_ms: 200, encounter: encounter}
    zone = start_zone(scripts: [{:map, :all, WorldBoss, boss}, {:creature, [@kraggar], Kraggar, encounter}])
    {zone, boss}
  end

  defp warriors(zone, boss, n) do
    {x, y, z} = boss.position

    for i <- 1..n do
      enter(zone, connection(), id: 7_900 + i, position: {x + 5.0 + i * 0.2, y, z}, login: false, health: 50_000_000, character: [level: 50, class: 1])
      |> tough(zone)
    end
  end

  defp ability_index(boss, spell4_id), do: Enum.find_index(boss.encounter.abilities, &(&1.spell4_id == spell4_id))

  defp fire(zone, guid, name), do: Instance.scripts(zone, {:trigger, script_id(zone, guid), :on_timer, [name, nil]})

  # Retail: a recording of the raid (2018-04-07) shows the padlock (infinite interrupt armor) on
  # the target frame through all four quakes' bars; nobody interrupts them (issue 388).
  test "an earthquake cannot be interrupted: his armor stays infinite while it runs and kicks do nothing" do
    {zone, boss} = start_quiet()
    [p1 | _] = players = warriors(zone, boss, 5)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])
    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    guid = kraggar.entity.guid
    {:ok, :damaged, _} = damage(zone, guid, p1, 1)
    assert Instance.get_creature(zone, guid).interrupt_armor == -1

    fire(zone, guid, {:ability, ability_index(boss, 66_694)})
    assert_action(zone, {:cast, :self, 66_694, _})
    refute Enum.any?(actions(zone), &match?({_, {:set_interrupt_armor, :self, armor}} when armor != -1, &1))
    assert Instance.get_creature(zone, guid).interrupt_armor == -1

    # Four Kicks from point blank (Kick has a cooldown: one each), then one more after the
    # channel's first pulse: none gets through, the quake goes on.
    {bx, by, bz} = Instance.get_creature(zone, guid).entity.position
    kickers = Enum.take(players, 4)

    for p <- kickers, do: Instance.player_moved(zone, p, {bx + 2.5, by, bz}, {0.0, 0.0, 0.0})
    Process.sleep(100)
    for p <- kickers, do: cast(zone, p, @kick, guid)

    assert_action(zone, {:hurt, _, _, :self}, 5_000)
    for p <- players -- kickers, do: cast(zone, p, @kick, guid)
    # (Five players within 30 m: five hurts a pulse; more is the next pulse.)
    assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:hurt, _, _, :self}}, &1)) > 5 end, 3_000)

    refute Enum.any?(actions(zone), &match?({_, {:cast, :self, 83_016, _}}, &1)), "no Moment of Opportunity: nothing was interrupted"
    assert Instance.get_creature(zone, guid).interrupt_armor == -1
  end

  test "each quake pulses on its own channel: from 3 s, once a second, the last as its bar ends (7, 8, 9 and 10 s)" do
    for {spell, bar} <- [{66_694, 7_000}, {83_056, 8_000}, {83_057, 9_000}, {83_058, 10_000}] do
      {:ok, spell4} = BezgelorData.Store.get(:spells, spell)
      assert BezgelorWorld.Spell.CastMethod.duration(spell4) == bar
      assert Kraggar.quake_pulses(spell) == Enum.to_list(3_000..bar//1_000)
    end
  end

  test "an earthquake nobody interrupts completes: the armor goes back to infinite" do
    {zone, boss} = start_quiet()
    [p1 | _] = warriors(zone, boss, 1)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])
    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    guid = kraggar.entity.guid
    {:ok, :damaged, _} = damage(zone, guid, p1, 1)
    # Boulder Collapse belongs to the last phase (25%).
    health_to(zone, guid, p1, 20)
    assert eventually(fn -> encounter_state(zone, guid).phase == 4 end, 2_000)

    # (He is busy with the phase change's Tectonic Fracture for a moment: the timer tries again.)
    assert eventually(
             fn ->
               fire(zone, guid, {:ability, ability_index(boss, 83_021)})
               Process.sleep(200)
               Instance.get_creature(zone, guid).interrupt_armor == Kraggar.armor(:collapse)
             end,
             5_000
           )

    assert encounter_state(zone, guid).casting == :collapse
    # (The 8.1 s bar, shortened by calling the timer that ends it.)
    fire(zone, guid, :armor_off)
    assert eventually(fn -> Instance.get_creature(zone, guid).interrupt_armor == -1 end, 1_000)
    assert encounter_state(zone, guid).casting == nil
  end

  # Refs #387: the armor and the Tremor waited 0.2 s after the bar.
  test "a Collapse that runs to its end: the armor and the Tremor come with the end of the cast" do
    {zone, boss} = start_quiet()
    [p1 | _] = warriors(zone, boss, 1)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])
    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    guid = kraggar.entity.guid
    {:ok, :damaged, _} = damage(zone, guid, p1, 1)
    health_to(zone, guid, p1, 20)
    assert eventually(fn -> encounter_state(zone, guid).phase == 4 end, 2_000)

    # (He is busy with the phase change's Tectonic Fracture for a moment: the timer tries again.)
    assert eventually(
             fn ->
               fire(zone, guid, {:ability, ability_index(boss, 83_021)})
               encounter_state(zone, guid).casting == :collapse
             end,
             5_000
           )

    Instance.scripts(zone, {:trigger, script_id(zone, guid), :on_cast_completed, [83_021, []]})
    assert encounter_state(zone, guid).casting == nil
    assert eventually(fn -> Instance.get_creature(zone, guid).interrupt_armor == -1 end, 1_000)
    assert_action(zone, {:hurt, ^p1, _, :self})
    assert_action(zone, {:cancel_timer, :armor_off})
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health

  test "an earthquake shakes everyone within 30 m on its channel's pulses, which end with its bar; a Collapse that completes hits the whole zone" do
    {zone, boss} = start_quiet()
    [near | _] = warriors(zone, boss, 1)
    {x, y, z} = boss.position
    far = enter(zone, connection(), id: 7_990, position: {x + 80.0, y, z}, login: false, character: [level: 50, class: 1]) |> tough(zone)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])
    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    guid = kraggar.entity.guid
    {:ok, :damaged, _} = damage(zone, guid, near, 1)

    near_before = health(zone, near)
    fire(zone, guid, {:ability, ability_index(boss, 66_694)})
    assert_action(zone, {:cast, :self, 66_694, _})
    # Micro Quake's bar is 7 s: five pulses at 3, 4, 5, 6 and 7 s, none after the bar.
    pulses = for {_, {:timer, {:quake_pulse, at}, ms}} <- actions(zone), do: {at, ms}
    assert Enum.sort(pulses) == [{3_000, 3_000}, {4_000, 4_000}, {5_000, 5_000}, {6_000, 6_000}, {7_000, 7_000}]

    assert eventually(fn -> health(zone, near) < near_before - 1_000 end, 4_500)
    assert health(zone, far) == 50_000_000, "80 m away is out of the quake's 30 m"

    # The Collapse (last phase): the Tremor reaches the far player too.
    health_to(zone, guid, near, 20)
    assert eventually(fn -> encounter_state(zone, guid).phase == 4 end, 2_000)
    Process.sleep(2_000)

    assert eventually(
             fn ->
               fire(zone, guid, {:ability, ability_index(boss, 83_021)})
               Process.sleep(200)
               encounter_state(zone, guid).casting == :collapse
             end,
             5_000
           )

    fire(zone, guid, :armor_off)
    assert eventually(fn -> health(zone, far) < 50_000_000 - 1_000 end, 2_000)
  end

  test "Rock Toss leaves a Seized Earth field: a cloud casts its spell, players standing in it are hurt every tick, it goes with the boss" do
    {zone, boss} = start_quiet()
    [p1 | _] = warriors(zone, boss, 1)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:summon, nil])
    [kraggar] = eventually(fn -> match_list(creatures_of(zone, @kraggar, boss.position)) end, 2_000)
    guid = kraggar.entity.guid
    {:ok, :damaged, _} = damage(zone, guid, p1, 1)

    {:ok, %{position: spot}} = Instance.get_entity(zone, p1)
    before = elem(Instance.get_entity(zone, p1), 1).health

    fire(zone, guid, {:ability, ability_index(boss, 64_967)})
    assert_action(zone, {:cast, :self, 64_967, _})
    # 1.3 s after the cast the rock has landed: the cloud stands where the player was.
    assert eventually(fn -> match_list(creatures_of(zone, @cloud, spot, 3.0)) end, 4_000)
    assert_action(zone, {:cast, {:spawned, _}, 83_070, _})
    assert map_size(encounter_state(zone, guid).hazards) == 1

    # Standing in it: damage every tick (the player has not moved).
    assert eventually(fn -> elem(Instance.get_entity(zone, p1), 1).health < before - 5_000 end, 4_000)

    # The boss dies: the field goes with him.
    {:ok, :killed, _} = damage(zone, guid, p1, 1_000_000_000)
    assert eventually(fn -> creatures_of(zone, @cloud, spot, 3.0) == [] end, 3_000)
  end

  test "the GM despawn signal removes the boss and goes back to idle", %{zone: zone, boss: boss} do
    {_player, guid} = summon(zone, boss)
    :ok = trigger(zone, "WorldBoss(kraggar)", :on_signal, [:despawn, nil])
    assert Instance.get_creature(zone, guid) == nil
    assert script_state(zone, "WorldBoss(kraggar)").phase == :idle
  end

  defp player_xp(zone, guid) do
    {world_id, instance_id} = zone
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world_id, instance_id})
    state = :sys.get_state(pid)
    get_in(state.player_info, [guid, :character, :total_xp]) || 0
  end
end
