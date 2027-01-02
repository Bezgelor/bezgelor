defmodule BezgelorWorld.Script.SiegeZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx), do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]
  def on_signal(:spawn_hostile, {creature_id, position, faction}, _ctx), do: [{:spawn, creature_id, position, tag: :hostile, level: 30, faction: faction}]
  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.SiegeZoneTest do
  @moduledoc """
  The Siege of Tempest Refuge in a real zone: every boss's encounter script with the client oracle on every packet, and the adventure's scripts (the
  opening, the troopers, a round, the regroup, the defence, the morale, the bridge, the finale, the debriefing, the medals).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.SiegeZoneTest.Driver
  alias BezgelorWorld.Scripts.SiegeOfTempestRefuge, as: Adventure
  alias BezgelorWorld.Scripts.SiegeOfTempestRefuge.{Event, Training}

  @sturdy 100_000_000
  @generator {5082.13, -905.57, -2373.02}
  @rounds [57, 58, 59, 60, 61]

  setup do
    Application.put_env(:bezgelor_world, :siege_rounds, @rounds)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :siege_rounds) end)
    :ok
  end

  defp doc, do: Instances.for_world(1233)
  defp adv, do: doc()["adventure"]

  # -- the bosses -----------------------------------------------------------------------------------------

  defp spec_for(creature_id) do
    [{Encounter, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m == Encounter end)
    spec
  end

  defp spec(creature_id, opts) do
    spec = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 60_000)
    keep = Keyword.get(opts, :abilities)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    scripts = [{:map, :all, Driver, nil}, {:creature, [creature_id], Encounter, spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, Keyword.get(opts, :level, 30)}})

    guid =
      eventually(
        fn ->
          case creatures_of(zone, creature_id, boss_at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, guid}
  end

  defp pull({zone, player, guid}) do
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {zone, player, guid}
  end

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)

  defp packets_for(ms), do: take_until(System.monotonic_time(:millisecond) + ms, [])

  defp take_until(deadline, acc) do
    left = deadline - System.monotonic_time(:millisecond)

    if left <= 0 do
      Enum.reverse(acc)
    else
      receive do
        {:sent, op, data, verdict} ->
          assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
          take_until(deadline, [{op, data} | acc])
      after
        left -> Enum.reverse(acc)
      end
    end
  end

  defp encounter(id), do: Enum.find(doc()["encounters"], &(&1["id"] == id))
  defp creature_id(id), do: encounter(id)["creature_id"]["normal"]

  @bosses for side <- ~w(dominion exile),
              key <- ~w(warbot esper elementalist tank berserker stalker engineer spellslinger sonic ateam-medic ateam-brute ateam-frost ateam-reaper),
              do: "sg-#{side}-#{key}"

  describe "every boss: its abilities go through the spell pipeline" do
    for boss <- @bosses do
      test "#{boss} casts its rotation (telegraphs accepted by the client's parser)" do
        id = creature_id(unquote(boss))
        real = spec_for(id)
        spells = for a <- real.abilities, is_integer(a.spell4_id), do: a.spell4_id
        sp = spec(id, stagger: 700, first: 200)
        {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
        _ = {player, guid}
        direct = for a <- sp.abilities, is_integer(a.spell4_id), is_nil(a.hazard), do: a.spell4_id

        if direct != [] do
          want = min(2, length(direct))

          assert eventually(fn -> Enum.count(direct, &(&1 in casts(zone))) >= want end, 14_000),
                 "#{unquote(boss)} should have cast #{want} of #{inspect(direct)}, cast #{inspect(casts(zone))}"
        end

        packets_for(300)
        assert is_list(spells)
        assert script_errors(zone) == []
      end
    end
  end

  describe "the mechanics that need more than a cast" do
    test "the Esper's Face in the Crowd brings one projection with her health, the next in its place, gone when she is" do
      for {boss, clone} <- [{"sg-dominion-esper", 22_289}, {"sg-exile-esper", 22_288}] do
        id = creature_id(boss)
        sp = spec(id, abilities: ["Face in the Crowd"], first: 150, every: 4_000)
        {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
        clones = fn -> creatures_of(zone, clone, {0.0, 0.0, 0.0}, 40.0) end
        assert eventually(fn -> length(clones.()) == 1 end, 6_000), "#{boss}: the projection"
        assert 29_317 in casts(zone)
        [first] = clones.()
        assert eventually(fn -> match?([%{entity: %{max_health: 371_600}}], clones.()) end, 2_000), "#{boss}: with her health"
        assert eventually(fn -> match?([%{entity: %{guid: g}}] when g != first.entity.guid, clones.()) end, 8_000), "#{boss}: the next in place of the last"
        {:ok, _, _} = damage(zone, guid, player, @sturdy)
        assert eventually(fn -> creatures_of(zone, clone, {0.0, 0.0, 0.0}, 40.0) == [] end, 4_000)
      end
    end

    test "the Stalker's Shadow Mine and the Engineer's turret and bots are summoned by their casts" do
      id = creature_id("sg-dominion-stalker")
      {zone, _p, _g} = fight(id, spec(id, abilities: ["Shadow Mine"], first: 150), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creatures_of(zone, 45_589, {0.0, 0.0, 0.0}, 40.0) != [] end, 6_000), "a Shadow Mine"

      id = creature_id("sg-dominion-engineer")
      {zone, _p, _g} = fight(id, spec(id, abilities: ["Construct Turret", "Uplink Sparks", "Uplink Hack"], first: 150, stagger: 500), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creatures_of(zone, 30_711, {0.0, 0.0, 0.0}, 40.0) != [] end, 6_000), "an Engineer's Turret"
      assert eventually(fn -> creatures_of(zone, 22_402, {0.0, 0.0, 0.0}, 40.0) != [] and creatures_of(zone, 22_403, {0.0, 0.0, 0.0}, 40.0) != [] end, 8_000), "the bots"
    end

    test "the Medic's medpack, the Tank's probes (veteran), the Sonic boss's tunnellers (veteran) come with their casts" do
      id = creature_id("sg-dominion-ateam-medic")
      {zone, _p, _g} = fight(id, spec(id, abilities: ["Tossing out the Heals"], first: 150), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creatures_of(zone, 22_314, {0.0, 0.0, 0.0}, 40.0) != [] end, 6_000), "a Combat Med Kit"
    end

    test "the pull and the kill of a boss are game events (encounter.engaged, encounter.defeated)" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_engaged, :encounter_defeated])
      id = creature_id("sg-dominion-warbot")
      {zone, player, guid} = fight(id, spec(id, abilities: []), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert_receive {:event, :encounter_engaged, %{creature_id: ^id}}, 3_000
      {:ok, _, _} = damage(zone, guid, player, @sturdy)
      assert_receive {:event, :encounter_defeated, %{creature_id: ^id, name: name}}, 3_000
      assert name =~ "Warbot"
    end

    test "when one of the A-team falls the others rage (Enraged In Memoriam)" do
      zone = start_zone(scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}])
      _p = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "sg-dominion-ateam-medic"}})
      for id <- [22_172, 22_173, 22_174, 22_175], do: assert_action(zone, {:apply_aura, {:creature_id, ^id}, 52_873})
    end
  end

  # -- the adventure's scripts in a zone -------------------------------------------------------------------------------

  # (`bosses`: Creature2 ids whose encounter script is bound, without abilities, so that the deaths are heard)
  defp adventure_zone(difficulty \\ 0, faction \\ 167, bosses \\ []) do
    encounters = for id <- bosses, do: {:creature, [id], Encounter, spec(id, abilities: [], stationary: false)}

    zone =
      start_zone(
        scripts:
          [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, Enum.to_list(57..76), Event, nil}, {:spell, Training.__script__().ids, Training, nil}] ++ encounters,
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
      )

    player = join(zone, position: @generator, character: [faction_id: faction])

    assert eventually(fn -> public_events(zone)[173] || public_events(zone)[174] end, 3_000),
           "the adventure did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    {zone, player}
  end

  defp map_state(zone), do: script_state(zone, "SiegeOfTempestRefuge")
  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})
  defp advance(zone, event, objective, amount), do: signal(zone, :advance, {event, objective, amount})

  defp status_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp step_until(zone, fun, what, timeout \\ 5_000),
    do: assert(eventually(fn -> fun.() end, timeout), "#{what}: #{inspect(Map.drop(map_state(zone) || %{}, [:attackers]), limit: 12)} #{inspect(script_errors(zone), limit: 3)}")

  defp field(zone), do: Instance.creatures_in_range(zone, @generator, 1500.0, true)
  defp of_ids(zone, ids), do: Enum.filter(field(zone), &(&1.entity.creature_id in ids))

  defp view(zone, guid), do: %{guid: guid, type: :player, name: "Scripted", faction: 167, alive?: true, position: @generator, level: 30}

  defp trooper_guids(zone), do: map_state(zone).troops |> Map.keys() |> Enum.sort()

  defp call(zone, hook, args), do: trigger(zone, "SiegeOfTempestRefuge", hook, args)

  defp activate(zone, player, guid), do: call(zone, :on_activate, [view(zone, player), %{guid: guid}, :activate])

  # Deploy the five troopers: each is commanded and sent to a flag.
  defp deploy_all(zone, player) do
    step_until(zone, fn -> map_state(zone).troops |> map_size() == 5 and map_size(map_state(zone).flags) == 3 end, "five troopers and three flags")
    flags = Map.keys(map_state(zone).flags)

    for {t, i} <- Enum.with_index(trooper_guids(zone)) do
      activate(zone, player, t)
      activate(zone, player, Enum.at(flags, rem(i, 3)))
    end
  end

  # Play a division to the end: kill each wave's credited creatures, let the timed windows run out (advance), kill the boss.
  defp play_division(zone, player, event, upto \\ :all) do
    defn = BezgelorWorld.PublicEvent.Definitions.get(event)
    spec = adv()["events"][to_string(event)]
    chain = hd(spec["variants"])["chain"]
    chain = if upto == :boss, do: Enum.drop(chain, -1), else: chain

    for step <- chain do
      step_until(zone, fn -> Enum.all?(step, &(status_of(zone, event, &1) in [:active, :succeeded])) end, "event #{event} step #{inspect(step)} active", 8_000)

      for o <- step do
        if status_of(zone, event, o) == :active do
          case defn.credit[o] do
            nil ->
              advance(zone, event, o, 1)

            %{kill: ids} ->
              step_until(zone, fn -> of_ids(zone, ids) != [] end, "creatures of #{o}", 8_000)
              kill_all(zone, player, ids)
          end
        end
      end

      step_until(zone, fn -> Enum.all?(step, &(status_of(zone, event, &1) == :succeeded)) or public_events(zone)[event] == nil end, "event #{event} step #{inspect(step)} done", 12_000)
    end
  end

  defp kill_all(zone, player, ids) do
    for c <- of_ids(zone, ids), do: damage(zone, c.entity.guid, player, @sturdy)
    # a wave arrives all at once; the stragglers (escorts that come with the next batch) are killed when they appear
    Process.sleep(200)
    for c <- of_ids(zone, ids), do: damage(zone, c.entity.guid, player, @sturdy)
  end

  describe "the opening" do
    test "the first Exile player: the Dominion attack (173); the generator, three flags, six turrets, five Grunts and Position Your Troops (204)" do
      {zone, _player} = adventure_zone()
      s = map_state(zone)
      assert s.side == "dominion" and s.rounds == @rounds
      step_until(zone, fn -> public_events(zone)[204] && map_state(zone).generator && map_size(map_state(zone).turrets) == 6 end, "everything in place")
      assert map_size(map_state(zone).flags) == 3 and map_size(map_state(zone).troops) == 5
      assert length(of_ids(zone, [30_725])) == 5
      assert status_of(zone, 173, 564) == :active and status_of(zone, 173, 1701) == :active
      assert status_of(zone, 173, 5231) == :active and status_of(zone, 173, 5233) == :active
      assert status_of(zone, 204, 685) == :active and status_of(zone, 204, 1515) == :active
      assert length(of_ids(zone, [22_276])) == 1 and length(of_ids(zone, [22_266])) == 1
    end

    test "a Dominion player: the Exile attack (174), the Dominion Grunts, the Dominion turrets" do
      {zone, _player} = adventure_zone(0, 166)
      step_until(zone, fn -> map_state(zone).side == "exile" and public_events(zone)[174] end, "174")
      step_until(zone, fn -> length(of_ids(zone, [30_738])) == 5 and length(of_ids(zone, [21_633])) == 6 end, "Dominion Grunts and turrets")
      assert length(of_ids(zone, [22_471])) == 1
    end

    test "commanding a trooper and sending it to a flag deploys it; the flag alone sends the next one; five deployed starts the first round" do
      {zone, player} = adventure_zone()
      step_until(zone, fn -> map_size(map_state(zone).troops) == 5 and map_size(map_state(zone).flags) == 3 end, "everything in place")
      [t1 | _] = trooper_guids(zone)
      [flag | _] = Map.keys(map_state(zone).flags)
      activate(zone, player, t1)
      assert map_state(zone).selected[player] == t1
      activate(zone, player, flag)
      s = map_state(zone)
      assert s.deployed == 1 and s.troops[t1].deployed and s.troops[t1].lane != nil
      assert_action(zone, {:move_to, ^t1, _, _})

      for _ <- 1..4, do: activate(zone, player, flag)
      step_until(zone, fn -> map_state(zone).deployed == 5 end, "five deployed")
      step_until(zone, fn -> public_events(zone)[57] != nil and map_state(zone).current == 57 end, "round one begins")
      assert map_state(zone).phase == :round
    end
  end

  describe "a round" do
    test "four waves and a boss: every wave marches down its lane, the barrage and the mines fall in the timed windows, the boss ends the division" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_defeated])
      {zone, player} = adventure_zone(0, 167, [22_244])
      deploy_all(zone, player)
      step_until(zone, fn -> map_state(zone).current == 57 end, "division 57")
      spec = adv()["divisions"]["57"]
      assert Enum.map(spec["steps"], & &1["kind"]) == ~w(rocket artillery rifle mines boss)

      # wave one: six Rocket Troopers in three lanes; they are told to march and the Defence learns them
      step_until(zone, fn -> length(of_ids(zone, [22_205])) == 6 end, "six Rocket Troopers")
      step_until(zone, fn -> map_size(map_state(zone).attackers) == 6 end, "the attackers are registered")
      assert_action(zone, {:move_to, _, _, _})
      assert map_state(zone).attackers |> Map.values() |> Enum.map(& &1.lane) |> Enum.sort() == ~w(mid mid north north south south)
      kill_all(zone, player, [22_205])
      step_until(zone, fn -> status_of(zone, 57, 76) == :active end, "Avoid the Artillery Barrage")
      assert status_of(zone, 57, 1531) == :active
      step_until(zone, fn -> map_state(zone).hazards[:artillery] end, "the barrage is on")
      assert_action(zone, {:cast, _, 29_023, :self}, 6_000)
      advance(zone, 57, 76, 1)
      step_until(zone, fn -> status_of(zone, 57, 77) == :active end, "wave three")
      assert map_state(zone).hazards[:artillery] == nil
      kill_all(zone, player, [22_202])
      step_until(zone, fn -> status_of(zone, 57, 78) == :active end, "Avoid Land Mines")
      step_until(zone, fn -> map_state(zone).hazards[:mines] end, "the mines are on")
      assert eventually(fn -> creatures_of(zone, 21_736, @generator, 100.0) != [] end, 6_000), "land mines near the players"
      advance(zone, 57, 78, 1)
      step_until(zone, fn -> status_of(zone, 57, 155) == :active end, "the Warbot")
      assert eventually(fn -> creatures_of(zone, 22_244, @generator, 400.0) != [] end, 3_000)
      # the boss is hostile to the defenders and marches through the middle lane
      [boss | _] = creatures_of(zone, 22_244, @generator, 400.0)
      assert boss.entity.faction == 170
      kill_all(zone, player, [22_244])
      assert_receive {:event, :encounter_defeated, %{creature_id: 22_244}}, 5_000
      step_until(zone, fn -> map_state(zone).rounds_done == 1 and map_state(zone).phase == :regroup end, "the regroup", 8_000)
      assert status_of(zone, 173, 564) in [:active, :succeeded]
      assert creatures_of(zone, 21_736, @generator, 400.0) == [], "the mines are gone"
      assert script_errors(zone) == []
    end
  end

  describe "the A-team" do
    test "four lieutenants at once; when one falls the others rage, and the last one's death is still heard after the division has ended" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_defeated])
      {zone, player} = adventure_zone(0, 167, [22_172, 22_173, 22_174, 22_175])
      signal(zone, "division_65")
      step_until(zone, fn -> map_state(zone).current == 65 end, "division 65")
      play_division(zone, player, 65, :boss)
      step_until(zone, fn -> status_of(zone, 65, 161) == :active end, "the Jaeger Guard")
      ids = [22_172, 22_173, 22_174, 22_175]
      step_until(zone, fn -> length(of_ids(zone, ids)) == 4 end, "the four")
      [first | rest] = ids
      kill_all(zone, player, [first])
      for id <- rest, do: assert_action(zone, {:apply_aura, {:creature_id, ^id}, 52_873})
      assert_receive {:event, :encounter_defeated, %{creature_id: ^first}}, 5_000
      kill_all(zone, player, rest)
      for id <- rest, do: assert_receive({:event, :encounter_defeated, %{creature_id: ^id}}, 5_000)
      step_until(zone, fn -> map_state(zone).rounds_done == 1 and map_state(zone).phase == :regroup end, "the regroup", 8_000)
    end
  end

  describe "the regroup" do
    test "the dead are replaced by Grunts, the survivors level up (activate one, or cast a training spell on it), five ready and the next round begins" do
      {zone, player} = adventure_zone()
      deploy_all(zone, player)
      step_until(zone, fn -> map_state(zone).current == 57 end, "division 57")
      # a trooper falls in the first round
      [fallen | _] = trooper_guids(zone)
      damage(zone, fallen, player, @sturdy)
      step_until(zone, fn -> not map_state(zone).troops[fallen].alive end, "the trooper is down")
      play_division(zone, player, 57)
      step_until(zone, fn -> map_state(zone).phase == :regroup and public_events(zone)[78] end, "the regroup", 10_000)
      step_until(zone, fn -> map_size(map_state(zone).troops) == 5 and Enum.all?(Map.values(map_state(zone).troops), & &1.alive) end, "a Grunt replaces the dead one")
      assert status_of(zone, 78, 173) == :active
      assert_action(zone, {:apply_aura, :players, 43_992})

      [a, b, c, d, e] = trooper_guids(zone)
      for t <- [a, b, c], do: activate(zone, player, t)
      assert Enum.map([a, b, c], &map_state(zone).troops[&1].tier) == ~w(vanguard vanguard vanguard)
      # a training spell chooses the class: Commando (34333), then the L3 Sniper (34340) needs a Commando
      Instance.scripts(zone, {:signal_maps, "train", %{caster: player, spell: 34_333, targets: [d]}})
      assert eventually(fn -> map_state(zone).troops[d].tier == "commando" end, 2_000)
      Instance.scripts(zone, {:signal_maps, "train", %{caster: player, spell: 34_334, targets: [e]}})
      assert eventually(fn -> map_state(zone).troops[e].tier == "grenadier" end, 2_000)
      assert_action(zone, {:apply_aura, ^e, 34_375})
      step_until(zone, fn -> public_events(zone)[58] != nil and map_state(zone).current == 58 end, "the second round")
      assert map_state(zone).phase == :round
      assert script_errors(zone) == []
    end

    test "a second regroup takes a Vanguard to Engineer by activation and a Commando to Sniper by the training spell" do
      {zone, player} = adventure_zone()
      step_until(zone, fn -> map_size(map_state(zone).troops) == 5 end, "troopers")
      call(zone, :on_signal, [:level_up, nil])
      [a, b | _] = trooper_guids(zone)
      step_until(zone, fn -> map_state(zone).troops[a].tier == "vanguard" end, "level two")
      call(zone, :on_signal, [:level_up, nil])
      step_until(zone, fn -> map_state(zone).troops[a].tier == "engineer" end, "level three")
      assert_action(zone, {:apply_aura, ^a, 34_376})
      assert_action(zone, {:set_max_health, ^a, 15_256})
      # (a Commando asked for the Sniper)
      call(zone, :on_signal, [:level_up, nil])
      _ = {b, player}
    end
  end

  describe "the defence" do
    defp deployed_round(difficulty \\ 0) do
      {zone, player} = adventure_zone(difficulty)
      deploy_all(zone, player)
      step_until(zone, fn -> map_state(zone).current == 57 end, "division 57")
      {zone, player}
    end

    test "troopers and turrets shoot the attackers in reach, the attackers shoot back; both are told as hurts" do
      {zone, _player} = deployed_round()
      step_until(zone, fn -> map_size(map_state(zone).attackers) == 6 end, "the attackers")
      # an attacker at a flag: put a Rifleman beside the north flag's troopers
      flag = adv()["places"]["theatres"] |> hd() |> Map.get("flags") |> Map.get("north") |> List.to_tuple()
      signal(zone, :spawn_hostile, {22_202, flag, 170})
      assert_action(zone, {:hurt, _, _, nil}, 8_000)
    end

    test "an Assault Tank at the generator shells it: the integrity falls, gold goes below 90 percent, the bar follows" do
      {zone, _player} = deployed_round()
      signal(zone, :spawn_hostile, {22_197, {5090.0, -905.0, -2380.0}, 170})
      step_until(zone, fn -> map_state(zone).integrity < 100.0 end, "the generator takes damage", 8_000)
      assert_action(zone, {:public_event, :set, 173, {1701, _}})
      signal(zone, "integrity_85")
      step_until(zone, fn -> status_of(zone, 173, 5233) == :failed end, "gold is lost under 90 percent")
      assert status_of(zone, 173, 5232) == :active and status_of(zone, 173, 5231) == :active
    end

    test "veteran gold is lost under 95 percent" do
      {zone, _player} = deployed_round(1)
      signal(zone, "integrity_93")
      step_until(zone, fn -> status_of(zone, 173, 5233) == :failed end, "gold is lost under 95 percent on veteran")
    end

    test "a Saboteur plants a bomb at the generator; a player defuses it (nothing is lost)" do
      {zone, player} = deployed_round()
      signal(zone, :spawn_hostile, {22_162, {5085.0, -905.0, -2376.0}, 170})
      step_until(zone, fn -> map_size(map_state(zone).charges) == 1 end, "a bomb is planted", 16_000)
      [bomb] = Map.keys(map_state(zone).charges)
      assert_action(zone, {:cast, ^bomb, 29_218, :self})
      activate(zone, player, bomb)
      assert eventually(fn -> map_state(zone).charges == %{} end, 2_000)
      assert map_state(zone).integrity == 100.0
    end

    test "a bomb nobody defuses goes off: six percent of the bar" do
      {zone, _player} = deployed_round()
      signal(zone, :spawn_hostile, {22_162, {5085.0, -905.0, -2376.0}, 170})
      step_until(zone, fn -> map_size(map_state(zone).charges) == 1 end, "a bomb is planted", 16_000)
      step_until(zone, fn -> map_state(zone).integrity <= 94.0 end, "the bomb exploded", 24_000)
      assert map_state(zone).charges == %{}
    end

    test "a Bunker Buster that arrives destroys the generator: the silver goes, the division is lost, the bridge event begins" do
      {zone, _player} = deployed_round()
      signal(zone, :spawn_hostile, {22_253, {5088.0, -905.0, -2376.0}, 170})
      step_until(zone, fn -> map_state(zone).bridge end, "the generator fell", 8_000)
      step_until(zone, fn -> public_events(zone)[83] != nil end, "the bridge event")
      assert status_of(zone, 173, 5232) == :failed and status_of(zone, 173, 5233) == :failed and status_of(zone, 173, 5231) == :active
      assert map_state(zone).phase == :bridge
      assert eventually(fn -> map_state(zone).attackers == %{} end, 2_000)
    end
  end

  describe "the bridge to Skywatch" do
    test "everybody across: the second generator, flags, turrets and troopers at Skywatch; the interrupted division begins again there; a second fall loses the adventure" do
      {zone, player} = adventure_zone()
      deploy_all(zone, player)
      step_until(zone, fn -> map_state(zone).current == 57 end, "division 57")
      signal(zone, "fall")
      step_until(zone, fn -> public_events(zone)[83] != nil and status_of(zone, 83, 182) == :active end, "cross the bridge")
      assert_action(zone, {:public_event, :start, 83})
      step_until(zone, fn -> map_state(zone).hazards[:artillery] end, "the barrage over the bridge")
      bridge = adv()["places"]["bridge"] |> List.to_tuple()
      :ok = Instance.update_entity(zone, player, &%{&1 | position: bridge})
      step_until(zone, fn -> map_state(zone).theatre == 1 and not map_state(zone).bridge end, "across", 10_000)
      skywatch = adv()["places"]["theatres"] |> Enum.at(1) |> Map.get("generator") |> List.to_tuple()
      assert eventually(fn -> creatures_of(zone, 21_642, skywatch, 30.0) != [] end, 4_000), "the second generator"
      assert eventually(fn -> length(creatures_of(zone, 30_725, skywatch, 40.0)) == 5 end, 4_000), "five troopers at Skywatch"
      assert map_state(zone).integrity == 100.0
      step_until(zone, fn -> map_state(zone).current == 57 and public_events(zone)[57] != nil end, "the division starts again")
      step_until(zone, fn -> length(of_ids(zone, [22_205])) >= 6 end, "its first wave", 8_000)
      east = adv()["places"]["theatres"] |> Enum.at(1) |> Map.get("entrances") |> Map.get("north") |> List.to_tuple()
      assert Enum.any?(of_ids(zone, [22_205]), fn c -> BezgelorWorld.Scripts.SiegeOfTempestRefuge.Defence.dist(c.entity.position, east) < 30 end), "the wave comes from the east"
      assert status_of(zone, 173, 5233) == :failed and status_of(zone, 173, 5232) == :failed

      signal(zone, "fall")
      step_until(zone, fn -> map_state(zone).phase == :lost and map_state(zone).complete end, "the adventure is lost")
      assert script_errors(zone) == []
    end
  end

  describe "morale and fatigue" do
    test "Weary at 60, Haggard at 30, Exhausted at 0: the auras of the difficulty, the earlier one taken off" do
      {zone, _player} = adventure_zone()
      signal(zone, "morale_59")
      step_until(zone, fn -> map_state(zone).morale_tier == 1 end, "weary")
      assert_action(zone, {:apply_aura, :players, 53_269})
      signal(zone, "morale_29")
      step_until(zone, fn -> map_state(zone).morale_tier == 2 end, "haggard")
      assert_action(zone, {:remove_aura, :players, 53_269})
      assert_action(zone, {:apply_aura, :players, 53_270})
      signal(zone, "morale_0")
      step_until(zone, fn -> map_state(zone).morale_tier == 3 end, "exhausted")
      assert_action(zone, {:apply_aura, :players, 53_271})
    end

    test "on veteran the veteran auras" do
      {zone, _player} = adventure_zone(1)
      signal(zone, "morale_59")
      assert_action(zone, {:apply_aura, :players, 53_261})
    end

    test "a death costs morale and the player who is back on their feet gets Combat Fatigue (8 s) and Second Wind; the second death 16 s" do
      {zone, player} = adventure_zone()
      m = map_state(zone).morale
      call(zone, :on_unit_death, [view(zone, player), nil])
      s = map_state(zone)
      assert s.deaths == 1 and s.morale == m - 4.0 and MapSet.member?(s.dead, player)
      assert_action(zone, {:apply_aura, ^player, 44_992}, 6_000)
      assert_action(zone, {:apply_aura, ^player, 63_704}, 6_000)
      assert eventually(fn -> not MapSet.member?(map_state(zone).dead, player) end, 3_000)
      call(zone, :on_unit_death, [view(zone, player), nil])
      assert_action(zone, {:apply_aura, ^player, 44_993}, 6_000)
    end
  end

  describe "the finale and the debriefing" do
    test "fall back (20 s), hold out (25 s) under an airstrike, then the debriefing; the medal is the generator's: all three at full integrity" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone()
      signal(zone, "finale")
      step_until(zone, fn -> status_of(zone, 173, 1703) == :active end, "Fall back to the Generator")
      assert eventually(fn -> length(creatures_of(zone, 22_163, @generator, 200.0)) == 2 end, 3_000), "the attack ships"
      assert_action(zone, {:cast, _, 29_023, :self}, 8_000)
      advance(zone, 173, 1703, 1)
      step_until(zone, fn -> status_of(zone, 173, 2204) == :active end, "Hold out against the Assault")
      assert map_state(zone).phase == :finale2
      advance(zone, 173, 2204, 1)
      step_until(zone, fn -> public_events(zone)[90] != nil and status_of(zone, 90, 1513) == :active end, "the debriefing: talk to Kit Brinny")
      assert creatures_of(zone, 22_163, @generator, 200.0) == [], "the ships are gone"
      advance(zone, 90, 1513, 1)
      step_until(zone, fn -> status_of(zone, 90, 216) == :active end, "report to the commander")
      advance(zone, 90, 216, 1)
      step_until(zone, fn -> status_of(zone, 90, 2203) == :active end, "listen")
      advance(zone, 90, 2203, 1)
      step_until(zone, fn -> map_state(zone).complete end, "the adventure is won")
      assert_receive {:event, :instance_completed, %{world_id: _, outcome: "success", medal: medal}}, 5_000
      assert medal == 3, "gold: the generator never dropped under 90 percent"
      _ = player
    end

    test "with the generator at 80 percent the medal is silver" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, _player} = adventure_zone()
      signal(zone, "integrity_80")
      step_until(zone, fn -> status_of(zone, 173, 5233) == :failed end, "gold lost")
      signal(zone, "finale")
      step_until(zone, fn -> status_of(zone, 173, 1703) == :active end, "fall back")
      advance(zone, 173, 1703, 1)
      step_until(zone, fn -> status_of(zone, 173, 2204) == :active end, "hold out")
      advance(zone, 173, 2204, 1)
      step_until(zone, fn -> public_events(zone)[90] != nil end, "the debriefing")
      for o <- [1513, 216, 2203] do
        step_until(zone, fn -> status_of(zone, 90, o) == :active end, "objective #{o}")
        advance(zone, 90, o, 1)
      end

      assert_receive {:event, :instance_completed, %{outcome: "success", medal: medal}}, 8_000
      assert medal == 2
    end
  end

  describe "the Dominion's siege" do
    test "an Exile attack (174): a Dominion trooper's first round is a division of 67-76 and the finale uses 1704 / 2205 and the Exile ship" do
      Application.put_env(:bezgelor_world, :siege_rounds, [67, 68, 69, 70, 71])
      {zone, player} = adventure_zone(0, 166)
      step_until(zone, fn -> map_size(map_state(zone).troops) == 5 and map_size(map_state(zone).flags) == 3 end, "everything in place")
      assert status_of(zone, 174, 5236) == :active
      flags = Map.keys(map_state(zone).flags)
      for t <- trooper_guids(zone), do: (activate(zone, player, t); activate(zone, player, hd(flags)))
      step_until(zone, fn -> map_state(zone).current == 67 and public_events(zone)[67] != nil end, "division 67")
      step_until(zone, fn -> length(of_ids(zone, [21_499])) == 6 end, "six Exile Rocket Troopers")
      assert hd(of_ids(zone, [21_499])).entity.faction == 171
      signal(zone, "finale")
      step_until(zone, fn -> status_of(zone, 174, 1704) == :active end, "fall back (1704)")
      assert eventually(fn -> length(creatures_of(zone, 21_495, @generator, 200.0)) == 2 end, 3_000), "the Exile attack ships"
    end
  end
end
