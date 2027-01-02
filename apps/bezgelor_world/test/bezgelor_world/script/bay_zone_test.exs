defmodule BezgelorWorld.Script.BayZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level, faction}, _ctx), do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: faction}]
  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(:act, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.BayZoneTest do
  @moduledoc """
  The Bay of Betrayal in a real zone, with the client oracle on every packet: the opening and the intro, the trials, Technopathy, the rival teams, the canimids,
  the corridors, the gauntlet and the charging station, Calidor and the medals; at the end two whole runs, one of each faction.

  The units are used as a player can use them: `activate/4` presses a unit only when the client offers it, and Technopathy is the button of the event tracker
  (`press/5`: ClientCastObjectiveAbility at a unit its spell can be cast at).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Death
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.BayZoneTest.Driver
  alias BezgelorWorld.Scripts.BayOfBetrayal, as: Adventure
  alias BezgelorWorld.Scripts.BayOfBetrayal.{Event, Pulse}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PublicEvents

  @sturdy 100_000_000
  @start {-3295.86, -968.17, -5936.95}

  defp doc, do: Instances.for_world(3176)
  defp adv, do: doc()["adventure"]

  defp adventure_zone(opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 1)

    zone =
      start_zone(
        [
          scripts:
            [
              {:map, :all, Driver, nil},
              {:map, :all, Adventure, nil},
              {:public_event, [672, 674, 675, 676, 695], Event, nil},
              {:spell, [76_096, 76_099], Pulse, nil}
            ] ++ Keyword.get(opts, :extra, []),
          instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
        ] ++ Keyword.take(opts, [:world_id, :instance_id])
      )

    # (level 50, the adventure's level: at level 3 the fifth rival's experience is a level-up, which puts the health
    # `join/2` gave back to the new level's own)
    player = join(zone, Keyword.put_new(Keyword.get(opts, :player, position: @start), :character, %{level: 50}))

    assert eventually(fn -> public_events(zone)[673] end, 3_000),
           "the adventure did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    {zone, player}
  end

  # A quest the test character holds before entering, with its one step at 0.
  defp hold(quest_id) do
    on_exit(fn -> MemoryStore.reset(7_701) end)

    MemoryStore.save_quest(7_701, %{id: quest_id, state: 1, flags: 0, objectives: [0], reset: nil})
  end

  defp held(quest_id), do: MemoryStore.dump(7_701).quests[quest_id]

  # The scripts the registry binds to creatures (their encounters), as a zone's bindings.
  defp bound(ids) do
    for id <- ids, {module, spec} <- Registry.lookup(:creature, id), do: {:creature, [id], module, spec}
  end

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp map_state(zone), do: script_state(zone, "BayOfBetrayal")
  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp status_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.count))
      _ -> nil
    end
  end

  defp step_until(zone, fun, what, timeout \\ 5_000),
    do: assert(eventually(fn -> fun.() end, timeout), "#{what}: #{inspect(Map.take(map_state(zone) || %{}, [:stage, :current, :killed]), limit: 12)} #{inspect(script_errors(zone), limit: 3)} #{inspect(summary(zone), limit: :infinity)}")

  # (what the events stand at: id => [{objective, status, count}])
  defp summary(zone) do
    for {id, %{objective_states: states}} <- public_events(zone), into: %{}, do: {id, for(o <- states, o.status != :inactive, do: {o.id, o.status, o.count})}
  end

  defp field(zone), do: Instance.creatures_in_range(zone, @start, 3000.0, true)
  defp of_ids(zone, ids), do: Enum.filter(field(zone), &(&1.entity.creature_id in ids))

  describe "the opening and the intro" do
    test "the first player: the adventure's event and the intro, three attackers of Herald Anku'mar, the medals active" do
      {zone, _player} = adventure_zone()
      step_until(zone, fn -> public_events(zone)[672] && status_of(zone, 672, 4564) == :active end, "the intro is on")
      assert eventually(fn -> length(of_ids(zone, [69_994])) == 3 end, 3_000), "the three attackers"
      for medal <- [5243, 5244, 5245], do: assert(status_of(zone, 673, medal) == :active)
      assert script_errors(zone) == []
    end
  end

  # -- helpers for the run ----------------------------------------------------------------------------------------------------------

  defp advance(zone, event, objective, amount \\ 1), do: signal(zone, :advance, {event, objective, amount})

  defp kill_ids(zone, player, ids) do
    for c <- of_ids(zone, ids), do: damage(zone, c.entity.guid, player, @sturdy)
    Process.sleep(150)
    for c <- of_ids(zone, ids), do: damage(zone, c.entity.guid, player, @sturdy)
  end

  # The player hits creature `c` from 10 m: a creature drops a player its client is not shown
  # (BezgelorWorld.Sight), and where the run last left the player may be beyond the view range.
  defp engage(zone, player, c) do
    {x, y, z} = c.entity.position
    move(zone, player, {x + 10.0, y, z})
    damage(zone, c.entity.guid, player, 1)
  end

  # (a place of the events is reached when the whole group stands there)
  defp move(zone, players, at) when is_list(players), do: for(p <- players, do: move(zone, p, at))
  defp move(zone, player, {x, y, z}), do: Instance.update_entity(zone, player, &%{&1 | position: {x / 1, y / 1, z / 1}})
  defp at(name), do: List.to_tuple(adv()["places"][name])

  defp event_active?(zone, id), do: public_events(zone)[id] != nil

  # The intro: kill the attackers, talk, hear the speech.
  defp play_intro(zone, player) do
    step_until(zone, fn -> length(of_ids(zone, [69_994])) == 3 end, "attackers")
    kill_ids(zone, player, [69_994])
    step_until(zone, fn -> status_of(zone, 672, 4357) == :active end, "talk is active")
    advance(zone, 672, 4357)
    step_until(zone, fn -> status_of(zone, 672, 4563) == :active end, "the speech")
    advance(zone, 672, 4563)
    step_until(zone, fn -> event_active?(zone, 674) end, "the Trial of Will", 8_000)
  end

  # The Trial of Will: the race to the cave (the player stands in it), the Evocator, the speech, three waves.
  defp play_will(zone, player) do
    step_until(zone, fn -> status_of(zone, 674, 4362) == :succeeded or status_of(zone, 674, 4363) == :active end, "the cave was reached")
    advance(zone, 674, 4363)
    step_until(zone, fn -> status_of(zone, 674, 4672) == :active end, "the Evocator speaks")
    advance(zone, 674, 4672)
    play_waves(zone, player, 10_000)
  end

  defp play_waves(zone, player, first_ms) do
    wave_ids = [68_325, 68_326, 68_337, 67_700]

    for n <- 1..3 do
      wait = if n == 1, do: first_ms, else: 10_000
      step_until(zone, fn -> of_ids(zone, wave_ids) != [] and map_state(zone).will_wave == n end, "wave #{n} stands", wait)
      kill_ids(zone, player, wave_ids)
      step_until(zone, fn -> count_of(zone, 674, 4364) == n or status_of(zone, 674, 4364) == :succeeded end, "wave #{n} counted", 8_000)
    end

    step_until(zone, fn -> event_active?(zone, 675) end, "the Trial of Cunning", 8_000)
  end

  # -- the bosses, the rivals and the trash: their abilities go through the spell pipeline ----------------------------------------------------

  defp spec_for(creature_id) do
    [{module, spec} | _] = Registry.lookup(:creature, creature_id)
    {module, spec}
  end

  defp quick_spec(creature_id, opts) do
    {_m, spec} = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 60_000)

    abilities =
      spec.abilities
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: false, stationary: true}
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    {module, _} = spec_for(creature_id)
    scripts = [{:map, :all, Driver, nil}, {:creature, [creature_id], module, spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    player = join(zone, position: player_at)
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, 50, nil}})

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

    assert guid, "the creature did not spawn: #{inspect(script_errors(zone), limit: 3)}"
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

  defp blocks, do: doc()["encounters"] ++ doc()["units"] ++ doc()["trash"]
  defp block(id), do: Enum.find(blocks(), &(&1["id"] == id))
  defp creature_of(id), do: block(id)["creature_id"]["normal"]

  describe "every boss, rival and kit: its abilities go through the spell pipeline" do
    for id <- ~w(calidor varmintron gopherzoid) ++ ~w(bay-rival-zekoza bay-rival-shan bay-rival-kovrin bay-rival-mogar bay-rival-hevruk bay-rival-barek bay-rival-lia bay-rival-lonia bay-rival-novox bay-rival-jeck bay-rival-vaerin bay-rival-needles bay-rival-vekza bay-rival-zolga bay-rival-durazen bay-rival-dorgo bay-rival-daxen bay-rival-virna bay-rival-calex bay-rival-tziti) ++
              ~w(bay-hill-runner bay-rockside-growler bay-mottled-fur-beta bay-mottled-fur-alpha bay-seaside-tunneler bay-seaside-crusher bay-augmented-rockpaw bay-darkclaw-alpha bay-darkclaw-beta bay-darkclaw-runt bay-swiftfang-beta bay-darkclaw-vignette bay-fogtalon-flayer bay-fogtalon-thresher bay-augmented-deathcap bay-augmented-rootflayer bay-wildclaw-ravager bay-elder-sentinel bay-elder-sentry bay-elder-augmentor bay-star-comm-brawler bay-star-comm-shaman bay-security-sentinel bay-augmented-stalker) do
      test "#{id} casts its rotation (telegraphs accepted by the client's parser)" do
        id = creature_of(unquote(id))
        {_m, real} = spec_for(id)
        sp = quick_spec(id, stagger: 700, first: 200)
        {zone, _player, _guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
        direct = for a <- sp.abilities, is_integer(a.spell4_id), is_nil(a.hazard), a.spell4_id != 78_315, do: a.spell4_id

        if direct != [] do
          want = min(2, length(direct))

          assert eventually(fn -> Enum.count(direct, &(&1 in casts(zone))) >= want end, 14_000),
                 "#{unquote(id)} should have cast #{want} of #{inspect(direct)}, cast #{inspect(casts(zone))}"
        end

        packets_for(300)
        assert is_list(real.abilities)
        assert script_errors(zone) == []
      end
    end
  end

  # -- Calidor -------------------------------------------------------------------------------------------------------------------------

  defp calidor(opts \\ []) do
    id = 67_701
    name = block("calidor")["name"]
    sp = quick_spec(id, abilities_none: true)
    sp = %{sp | abilities: Keyword.get(opts, :abilities, [])}
    {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
    {zone, player, guid, name}
  end

  defp health_of(zone, guid), do: hd(creatures_of(zone, 67_701, {0.0, 0.0, 0.0}, 50.0)).entity.health |> tap(fn _ -> guid end)

  describe "Calidor Antevian" do
    test "Point of Division: six interrupts of armor for the length of the cast, infinite after it; an interrupt gives it back at once" do
      {zone, _player, _guid, name} = calidor()
      trigger(zone, name, :on_spell_hit, [78_677, []])
      assert_action(zone, {:set_interrupt_armor, :self, 6})
      trigger(zone, name, :on_cast_completed, [78_677, [], ])
      assert_action(zone, {:set_interrupt_armor, :self, -1})
      trigger(zone, name, :on_spell_hit, [78_677, []])
      trigger(zone, name, :on_interrupted, [[78_677]])
      assert Enum.count(actions(zone), &match?({_, {:set_interrupt_armor, :self, -1}}, &1)) >= 2
      assert script_errors(zone) == []
    end

    test "Siphoning Power: the four batteries come back, the cast runs, damage goes into the shield, a drained battery is gone, the blast follows by the batteries left" do
      {zone, player, guid, name} = calidor()
      trigger(zone, name, :on_signal, ["siphon", nil])
      assert_action(zone, {:cast, :self, 78_141, :self})
      step_until(zone, fn -> length(of_ids(zone, [68_997])) == 4 end, "the four batteries", 4_000)
      max = hd(creatures_of(zone, 67_701, {0.0, 0.0, 0.0}, 50.0)).entity.max_health
      # the shield: damage is refunded while it lasts (5 percent of his health)
      {:ok, _, _} = damage(zone, guid, player, trunc(max * 0.02))
      assert_action(zone, {:set_health, :self, _})
      # a drained battery goes
      battery = unit(zone, 68_997)
      assert battery
      trigger(zone, name, :on_signal, ["battery_drained", %{guid: battery.guid}])
      drained = battery.guid
      assert_action(zone, {:despawn, ^drained})
      # the cast runs to its end: the blast of the batteries left (here four were restored, one gone)
      trigger(zone, name, :on_cast_completed, [78_141, []])
      assert_action(zone, {:cast, :self, 78_229, :self})
      assert_action(zone, {:timer, {:blast, _}, 2_000})
      trigger(zone, name, :on_timer, [{:blast, 3}, nil])
      assert_action(zone, {:hurt, ^player, _, ^guid})
      assert script_errors(zone) == []
    end

    test "the blast: from 0.12 with no battery left to 2.0 with all four, a share of every player's health" do
      {zone, player, guid, name} = calidor()
      before = length(for {_, {:hurt, ^player, _, ^guid}} <- actions(zone), do: 1)

      for undrained <- 0..4 do
        trigger(zone, name, :on_timer, [{:blast, undrained}, nil])
      end

      assert eventually(fn -> length(for {_, {:hurt, ^player, _, ^guid}} <- actions(zone), do: 1) == before + 5 end, 2_000)
      hurts = for {_, {:hurt, ^player, amount, ^guid}} <- actions(zone), do: amount
      assert hurts == Enum.sort(hurts), "the blast grows with the batteries left: #{inspect(hurts)}"
      assert List.last(hurts) == trunc(@sturdy * 0.9)
    end

    test "Fractured Symmetry: the cast of the group's tier (9.75 / 8.85 / 6.75 s), three strikes in the middle and then three on the sides" do
      {zone, _player, _guid, name} = calidor()
      trigger(zone, name, :on_signal, ["fracture", nil])
      assert_action(zone, {:cast, :self, 78_315, :self})
      trigger(zone, name, :on_signal, ["tier", %{tier: 2}])
      trigger(zone, name, :on_signal, ["fracture", nil])
      assert_action(zone, {:cast, :self, 79_405, :self})
      trigger(zone, name, :on_signal, ["tier", 3])
      trigger(zone, name, :on_signal, ["fracture", nil])
      assert_action(zone, {:cast, :self, 79_406, :self})
      # the beats of tier 3: its strike, in the middle and then on the sides
      before = length(spawns_of(zone, 56_572))
      trigger(zone, name, :on_timer, [{:beat, 1}, nil])
      assert eventually(fn -> length(spawns_of(zone, 56_572)) == before + 1 end, 2_000), "one strike in the middle"
      trigger(zone, name, :on_timer, [{:beat, 4}, nil])
      assert eventually(fn -> length(spawns_of(zone, 56_572)) == before + 3 end, 2_000), "two on the sides"
      assert_action(zone, {:cast, {:spawned, _}, 79_403, {:spawned, _}})
      # the cast's end
      trigger(zone, name, :on_cast_completed, [79_406, []])
      assert_action(zone, {:cast, :self, 78_316, :self})
      packets_for(300)
      assert script_errors(zone) == []
    end

    test "stronger for the rivals killed, and the siphon and overclock phases are part of his data" do
      {zone, _player, _guid, name} = calidor()
      trigger(zone, name, :on_signal, ["stronger", %{teams: 2}])
      hp = eventually(fn -> Enum.find_value(Enum.reverse(actions(zone)), fn {_, {:set_max_health, :self, hp}} when hp > 1_175_000 -> hp; _ -> nil end) end, 2_000)
      assert hp == trunc(1_175_000 * 1.2)
      scale = eventually(fn -> Enum.find_value(actions(zone), fn {_, {:set_damage_scale, :self, x}} when x > 1.0 -> x; _ -> nil end) end, 2_000)
      assert_in_delta scale, 1.16, 0.001
      phases = block("calidor")["script"]["encounter"]["phases"]
      assert Enum.map(phases, & &1["health_below"]) == [100, 75, 50, 25]
      assert Enum.any?(List.last(phases)["on_enter"], &(&1["cast"] == 78_675))
    end
  end

  # -- Varmintron and Gopherzoid ---------------------------------------------------------------------------------------------------------

  defp canimid(id) do
    cid = creature_of(id)
    sp = %{quick_spec(cid, []) | abilities: []}
    {zone, player, guid} = fight(cid, sp, {0.0, 0.0, 0.0}, {10.0, 0.0, 0.0}) |> pull()
    {zone, player, guid, block(id)["name"], cid}
  end

  describe "Varmintron and Gopherzoid" do
    test "at 12 percent it cannot be killed any more: Susceptible is cast and the map script is told" do
      {zone, player, guid, _name, cid} = canimid("varmintron")
      max = hd(creatures_of(zone, cid, {0.0, 0.0, 0.0}, 50.0)).entity.max_health
      {:ok, _, _} = damage(zone, guid, player, trunc(max * 0.9))
      assert_action(zone, {:signal, :map, "canimid_low", %{creature: 68_206}})
      assert_action(zone, {:cast, :self, 77_378, :self})
      assert_action(zone, {:set_flags, :self, %{invulnerable: true}})
      # more damage does not kill it
      {_, _} = {damage(zone, guid, player, max), nil}
      Process.sleep(200)
      assert creatures_of(zone, cid, {0.0, 0.0, 0.0}, 50.0) != []
      assert script_errors(zone) == []
    end

    test "recuperating puts it back at 40 percent and the fight goes on; controlled, it digs and stands down" do
      {zone, _player, _guid, name, _cid} = canimid("gopherzoid")
      trigger(zone, name, :on_signal, ["recuperate", nil])
      assert_action(zone, {:cast, :self, 77_295, :self})
      assert_action(zone, {:timer, :recuperated, 15_000})
      trigger(zone, name, :on_timer, [:recuperated, nil])
      assert_action(zone, {:set_health, :self, {:pct, 40.0}})
      trigger(zone, name, :on_signal, ["controlled", nil])
      assert_action(zone, {:cast, :self, 77_266, :self})
      assert_action(zone, {:set_flags, :self, %{invulnerable: true, passive: true}})
      packets_for(300)
      assert script_errors(zone) == []
    end

    test "a canimid alone at 12 percent recuperates when the other does not follow in the window" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      [v | _] = for id <- [68_206], do: unit(zone, id)
      sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
      assert_action(zone, {:timer, {:canimid_wait, _}, 10_000})
      call(zone, :on_timer, [{:canimid_wait, v.guid}, nil])
      assert_action(zone, {:signal, {:creature, _}, "recuperate", _})
      assert MapSet.size(map_state(zone).canimid_low) == 0
    end
  end

  # -- Technopathy and the units of the run ------------------------------------------------------------------------------------------

  defp call(zone, hook, args), do: trigger(zone, "BayOfBetrayal", hook, args)

  # The creature of `cid` nearest to the origin of the run's list (the `nth`), as a unit for the hooks.
  defp unit(zone, cid, nth \\ 0) do
    c = of_ids(zone, [cid]) |> Enum.sort_by(& &1.entity.guid) |> Enum.at(nth)
    c && %{guid: c.entity.guid, creature_id: cid, position: c.entity.position, type: :creature}
  end

  # -- what a player can do: the client's own answers ------------------------------------------------------------------------------------

  # Does the client offer the player a use of a unit of Creature2 `cid`? It needs an activate spell whose prerequisite the player meets (WildStar64.exe
  # 0x14046c580) and a unit whose animation state is open to them (`prerequisiteIdAnimState`, 0x14046c4d0).
  defp offer(zone, player, cid) do
    {:ok, row} = Store.get_creature_full(cid)
    {:ok, %{unit: me}} = Instance.command_snapshot(zone, player)
    field = &(Map.get(row, String.to_atom(&1)) || 0)
    slots = for i <- 0..3, field.("spell4IdActivate0#{i}") > 0, do: field.("prerequisiteIdActivateSpell0#{i}")
    met? = &(Prerequisite.decide(&1, me) == true)

    cond do
      slots == [] -> :nothing_to_press
      not met?.(field.("prerequisiteIdAnimState")) or not Enum.any?(slots, met?) -> :closed
      true -> :offered
    end
  end

  # The use of a unit (ClientActivateUnitCast), from `away` metres: only one the client offers.
  defp activate(zone, player, cid, away \\ 1.0) do
    u = unit(zone, cid) || flunk("no creature #{cid} in the zone")
    beside(zone, player, u, away)
    assert offer(zone, player, cid) == :offered, "the client offers no use of #{cid}: #{offer(zone, player, cid)}, #{inspect(summary(zone))}"
    Instance.activate_unit(zone, player, u.guid, :cast, 1)
    u
  end

  # A talk (the client offers it for the units of an active "talk to" objective, WildStar64.exe 0x1405f5860).
  defp talk(zone, player, cid) do
    u = unit(zone, cid) || flunk("no creature #{cid} in the zone")
    beside(zone, player, u, 2.0)
    Instance.entity_interact(zone, player, u.guid)
  end

  defp beside(zone, player, %{position: {x, y, z}}, away), do: move(zone, player, {x + away, y, z})

  @technopathy 76_094
  # the units Spell4 76094 can be cast at (its cast target group)
  @technopathy_units 12_193

  # Technopathy: the button of the event tracker (ClientCastObjectiveAbility) at `u`, until `done?`. A press while the stun of the last charge lasts is
  # refused, so it is pressed again, as a player would.
  defp press(zone, player, u, what, done?, tries \\ 8) do
    assert u.creature_id in BezgelorData.Paths.target_group_creatures(@technopathy_units), "Technopathy cannot be cast at #{u.creature_id}"
    before = pulses(zone, player, u)

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @technopathy,
      target_id: u.guid,
      client_cast_id: System.unique_integer([:positive]),
      confirm_cast: true
    })

    cond do
      eventually(fn -> done?.() or pulses(zone, player, u) != before end, 1_500) && eventually(done?, 7_000) -> u
      tries > 1 -> press(zone, player, u, what, done?, tries - 1)
      true -> flunk("#{what}: #{inspect(Map.take(map_state(zone), [:meters, :stacks, :controlled, :battery, :panel]))} #{inspect(script_errors(zone), limit: 3)}")
    end
  end

  # What a pulse at `u` moves.
  defp pulses(zone, player, u) do
    s = map_state(zone)
    {s.meters[player], s.drained[u.guid], s.stacks[u.guid]}
  end

  defp charge(zone, player), do: (map_state(zone).meters[player] || %{points: 0}).points

  # A source drained until the player's Logic Charge is full.
  defp drain(zone, player, cid) do
    u = unit(zone, cid) || flunk("no creature #{cid} in the zone")
    beside(zone, player, u, 3.0)
    press(zone, player, u, "a full charge from #{cid}", fn -> charge(zone, player) == 100 end)
  end

  # A unit that obeys (the third pulse).
  defp control(zone, player, %{guid: guid} = u) do
    beside(zone, player, u, 8.0)
    press(zone, player, u, "#{u.creature_id} obeys", fn -> match?({n, _} when n >= 3, map_state(zone).stacks[guid]) end)
  end

  defp control(zone, player, cid), do: control(zone, player, unit(zone, cid) || flunk("no creature #{cid} in the zone"))

  defp whispered?(zone, player, text), do: Enum.any?(actions(zone), &match?({_, {:whisper, _, ^player, ^text <> _}}, &1))

  # The ServerHazardList of `data`: `{hazard id, meter}` of each (one at most here).
  defp hazards(data) do
    {:ok, count, r} = PacketReader.read_uint32(PacketReader.new(data))

    if count == 0 do
      []
    else
      {:ok, id, r} = PacketReader.read_bits(r, 14)
      {:ok, _type, r} = PacketReader.read_bits(r, 3)
      {:ok, bits, _} = PacketReader.read_bits(r, 32)
      <<value::float-32>> = <<bits::32>>
      [{id, value}]
    end
  end

  describe "Technopathy" do
    test "the button is on the tracker beside \"Survive the Trials\" from the first moment; a unit it is for has no click" do
      {zone, player} = adventure_zone()
      # (a running event takes a player in on one of its next looks)
      step_until(zone, fn -> public_events(zone)[673].members == 1 end, "the player is in the adventure's event")

      shortcuts =
        for {:server_quest_spell_shortcut, data} <- packets_for(1_000) do
          {:ok, spell, r} = PacketReader.read_bits(PacketReader.new(data), 18)
          {:ok, reason, r} = PacketReader.read_bits(r, 3)
          {:ok, source, r} = PacketReader.read_uint32(r)
          {:ok, add, _} = PacketReader.read_bits(r, 1)
          {spell, reason, source, add}
        end

      # (reason 3: a public event objective)
      assert {@technopathy, 3, 4358, 1} in shortcuts
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_481) != nil end, "a pylon")
      assert offer(zone, player, 67_481) == :nothing_to_press
      # (a press no client sends does nothing)
      pylon = unit(zone, 67_481)
      beside(zone, player, pylon, 1.0)
      Instance.activate_unit(zone, player, pylon.guid, :cast, 1)
      Process.sleep(300)
      assert charge(zone, player) == 0
    end

    test "a pylon fills the Logic Charge ten at a time (the meter, the stun of the full one); a unit takes it ten at a time; with none it does not answer" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_481) != nil and unit(zone, 67_602) != nil end, "a pylon and a node")
      node = unit(zone, 67_602)
      beside(zone, player, node, 8.0)
      press(zone, player, node, "no charge", fn -> whispered?(zone, player, "Out of Logic Charge") end)
      assert charge(zone, player) == 0
      packets_for(100)

      drain(zone, player, 67_481)
      assert_action(zone, {:apply_aura, ^player, 76_100})
      shown = for {:server_hazard_list, data} <- packets_for(300), do: hazards(data)
      assert [{245, 10.0}] in shown and [{245, 100.0}] in shown, "the meter: #{inspect(shown)}"

      sentry = control(zone, player, 67_599)
      assert_action(zone, {:apply_aura, _, 76_253})
      # the rest of the channel takes the rest of the charge
      press(zone, player, sentry, "an empty meter", fn -> charge(zone, player) == 0 end)
      assert_action(zone, {:apply_aura, ^player, 76_105})
      assert [] in for({:server_hazard_list, data} <- packets_for(300), do: hazards(data)), "the meter goes"
      assert script_errors(zone) == []
    end

    test "an Unstable Node explodes after its cast and hurts the mobs in the circle and the players who stayed, not the ones outside it" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_602) != nil and unit(zone, 67_752) != nil end, "a node and a rockpaw")
      node = unit(zone, 67_602)
      far = unit(zone, 67_752)
      # a mob standing on the node
      signal(zone, :spawn, {67_752, node.position, 50, nil})
      near = eventually(fn -> Enum.find(of_ids(zone, [67_752]), &(&1.entity.position == node.position)) end, 3_000)
      assert near, "the mob on the node"
      # (all of them stay where they are)
      signal(zone, :act, for(c <- of_ids(zone, [67_752]), do: {:set_flags, c.entity.guid, %{passive: true, stationary: true}}))
      drain(zone, player, 67_481)
      control(zone, player, node)
      assert_action(zone, {:cast, _, 76_218, :self})
      near_guid = near.entity.guid
      far_guid = far.guid
      node_guid = node.guid
      # (its 3 s fuse)
      assert_action(zone, {:hurt, ^near_guid, _, nil}, 6_000)
      assert_action(zone, {:hurt, ^player, _, nil})
      assert_action(zone, {:despawn, ^node_guid})
      refute Enum.any?(actions(zone), &match?({_, {:hurt, ^far_guid, _, _}}, &1))
      assert script_errors(zone) == []
    end

    test "an augmented creature is mind-controlled for the length of the charge: it takes the group's side, hurts what is hostile near it, and is hostile again afterwards" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_752) != nil and unit(zone, 67_481) != nil end, "a rockpaw and a pylon")
      drain(zone, player, 67_481)
      pawn = control(zone, player, 67_752)
      pawn_guid = pawn.guid
      assert_action(zone, {:set_faction, ^pawn_guid, 167})
      data = Enum.find_value(actions(zone), fn {_, {:timer, {:ally, g}, _, d}} when g == pawn.guid -> d; _ -> nil end)
      assert is_integer(data.original)
      assert Map.has_key?(map_state(zone).allies, pawn.guid)
      # (the rest of the channel does not control it twice)
      press(zone, player, pawn, "an empty meter", fn -> charge(zone, player) == 0 end)
      assert Enum.count(actions(zone), &match?({_, {:set_faction, _, 167}}, &1)) <= 1
      # the charge's last tick: its own side again
      call(zone, :on_timer, [{:ally, pawn.guid}, %{data | n: data.ticks + 1}])
      original = data.original
      assert_action(zone, {:set_faction, _, ^original})
      refute Map.has_key?(map_state(zone).allies, pawn.guid)
      assert script_errors(zone) == []
    end

    test "one charge for three machines: a sentry fights for its 25 s, a beacon holds the mobs, an analyzer exposes them" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_599) != nil and unit(zone, 67_601) != nil and unit(zone, 67_603) != nil end, "the units")
      drain(zone, player, 67_482)
      control(zone, player, 67_599)
      assert_action(zone, {:apply_aura, _, 76_253})
      assert_action(zone, {:timer, {:sentry, _}, 1_500, %{n: 1}})
      control(zone, player, 67_601)
      assert_action(zone, {:cast, _, 76_227, :self})
      control(zone, player, 67_603)
      assert_action(zone, {:timer, {:analyzer, _}, 100, %{n: 1}})
      assert script_errors(zone) == []
    end

    test "a death empties the meter" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_481) != nil end, "a pylon")
      drain(zone, player, 67_481)
      call(zone, :on_unit_death, [%{type: :player, guid: player}, nil])
      assert charge(zone, player) == 0
      refute Map.has_key?(map_state(zone).shown, player)
    end
  end

  describe "the first rival team" do
    test "engaged in time it is Team Alpha's fight: the window is met, killing the five is the kill objective; a medal is still there" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      play_will(zone, player)
      team = Enum.at(map_state(zone).teams, 0)
      ids = for m <- adv()["rivals"]["teams"][team], do: m["creature"]
      step_until(zone, fn -> length(of_ids(zone, ids)) == 5 end, "the team")
      [first | _] = of_ids(zone, ids)
      engage(zone, player, first)
      step_until(zone, fn -> map_state(zone).team_state.alpha == :engaged end, "engaged", 4_000)
      assert status_of(zone, 673, 4629) == :succeeded
      kill_ids(zone, player, ids)
      step_until(zone, fn -> map_state(zone).killed == 1 end, "one team killed")
      assert count_of(zone, 673, 4360) == 5 or status_of(zone, 673, 4360) == :succeeded
      assert status_of(zone, 673, 5245) == :active and status_of(zone, 673, 5244) == :active
    end

    test "a team nobody engaged moves on: it is still racing, and the gold medal is gone" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      play_will(zone, player)
      team = Enum.at(map_state(zone).teams, 0)
      ids = for m <- adv()["rivals"]["teams"][team], do: m["creature"]
      step_until(zone, fn -> length(of_ids(zone, ids)) == 5 end, "the team")
      call(zone, :on_timer, [{:window, :alpha}, nil])
      step_until(zone, fn -> map_state(zone).escaped == 1 end, "moved on")
      step_until(zone, fn -> status_of(zone, 673, 5245) == :failed end, "gold failed")
      assert status_of(zone, 673, 5244) == :active
      step_until(zone, fn -> of_ids(zone, ids) == [] end, "the team is gone")
      # "Kill Your Competition" of it is over, and that does not lose the adventure
      assert status_of(zone, 673, 4360) == :failed
      assert public_events(zone)[673].status == :active
    end

    test "\"Quickly Engage Your Competition\" run out (45 s): missed, and the adventure goes on" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      play_will(zone, player)
      step_until(zone, fn -> status_of(zone, 673, 4629) == :active end, "the window")
      # (the engine fails it at its failure time)
      signal(zone, :act, [{:public_event, :fail, 673, 4629}])
      step_until(zone, fn -> status_of(zone, 673, 4629) == :failed end, "the window ran out")
      assert public_events(zone)[673].status == :active
      assert status_of(zone, 673, 4358) == :active
      assert script_errors(zone) == []
    end
  end

  # The run to the canimids' room: the intro, the Trial of Will, and the group's arrival in the hall.
  # `others`: the rest of the group, who walk along.
  defp to_room(zone, player, others \\ []) do
    play_intro(zone, player)
    play_will(zone, player)
    move(zone, [player | others], at("hall_entry"))
    step_until(zone, fn -> status_of(zone, 675, 4366) == :active end, "the canimids' room", 8_000)
    step_until(zone, fn -> length(of_ids(zone, [68_206, 68_207, 68_600])) == 3 end, "the canimids and the battery")
  end

  defp sig(zone, name, data), do: call(zone, :on_signal, [name, data])
  defp flood_casts(zone), do: for({_, {:cast, {:spawned, _}, spell, _}} <- actions(zone), spell in [77_785, 77_810, 77_811, 77_812], do: spell)

  describe "the Trial of Cunning" do
    test "the hall: the canimids and the battery stand, the battery floods three quadrants while it holds a charge and stops when it is drained" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      s = map_state(zone)
      assert s.room and s.battery == 200
      call(zone, :on_timer, [:flood, nil])
      assert eventually(fn -> length(flood_casts(zone)) == 3 end, 2_000), "three quadrants flood: #{inspect(flood_casts(zone))}"
      packets_for(500)
      assert length(Enum.uniq(flood_casts(zone))) == 3
      # two full charges are in it, for two players
      drain(zone, player, 68_600)
      assert map_state(zone).battery == 100
      other = join(zone, position: @start, id: 7_702, character: %{level: 50})
      drain(zone, other, 68_600)
      assert map_state(zone).battery == 0
      floods = map_state(zone).pulses
      call(zone, :on_timer, [:flood, nil])
      Process.sleep(300)
      assert map_state(zone).pulses == floods, "an empty battery floods nothing"
      press(zone, other, unit(zone, 68_600), "an empty battery", fn -> whispered?(zone, other, "The battery is empty") end)
      call(zone, :on_timer, [:regen, nil])
      assert map_state(zone).battery == 100
      assert script_errors(zone) == []
    end

    test "both canimids low, then both controlled at once: they dig, the objective is done, the tunnel appears, Team Beta waits" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
      drain(zone, player, 68_600)
      sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
      refute map_state(zone).canimid_ready_until
      # one alone does not answer
      beside(zone, player, v, 8.0)
      press(zone, player, v, "one alone", fn -> whispered?(zone, player, "It does not answer yet") end)
      assert charge(zone, player) == 100
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      step_until(zone, fn -> map_state(zone).canimid_ready_until != nil end, "the window opens")
      assert_action(zone, {:yell, _, "Varmintron and Gopherzoid can be controlled!"})
      canimid_obeys(zone, player, v)
      refute map_state(zone).canimid_done
      canimid_obeys(zone, player, g)
      assert map_state(zone).canimid_done
      # one of them goes back to its place while they dig: the other digs on
      told = fn -> Enum.count(actions(zone), &match?({_, {:signal, _, "recuperate", _}}, &1)) end
      before = told.()
      sig(zone, "canimid_reset", %{guid: g.guid})
      assert told.() == before
      assert_action(zone, {:signal, {:creature, _}, "controlled", _})
      step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel step", 12_000)
      assert eventually(fn -> unit(zone, 67_908) != nil end, 3_000), "the tunnel"
      assert eventually(fn -> of_ids(zone, [68_206, 68_207]) == [] end, 3_000), "the canimids go into the hole"
      assert map_state(zone).team_state.beta == :racing_in
      assert status_of(zone, 673, 4361) == :active
      assert script_errors(zone) == []
    end

    test "the window closed with the pair not controlled: both recuperate and the fight goes on" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
      drain(zone, player, 68_600)
      sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      step_until(zone, fn -> map_state(zone).canimid_ready_until != nil end, "the window opens")
      canimid_obeys(zone, player, v)
      call(zone, :on_timer, [:canimid_window, nil])
      assert_action(zone, {:signal, {:creature, _}, "recuperate", _})
      assert MapSet.size(map_state(zone).canimid_low) == 0 and map_state(zone).canimid_ready_until == nil
      refute map_state(zone).canimid_done
    end
  end

  defp standing(zone, cid) do
    c = Enum.find(of_ids(zone, [cid]), &(&1.entity.health > 0))
    c && %{guid: c.entity.guid, creature_id: cid, position: c.entity.position}
  end

  describe "one canimid of the pair is lost" do
    test "one goes back to its place while the other waits to be controlled: the waiting one recuperates, and is not left unhurtable" do
      {zone, player} = adventure_zone(extra: bound([68_206, 68_207]))
      to_room(zone, player)
      [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
      health = fn -> Instance.get_creature(zone, v.guid).entity.health end
      beside(zone, player, v, 8.0)
      damage(zone, v.guid, player, trunc(health.() * 0.9))
      step_until(zone, fn -> v.guid in map_state(zone).canimid_low end, "Varmintron waits")
      low = health.()
      damage(zone, v.guid, player, @sturdy)
      assert health.() == low, "while it waits nothing hurts it"

      # Gopherzoid's fight is broken off
      trigger(zone, block("gopherzoid")["name"], :on_evade, [])
      waiting = v.guid
      assert_action(zone, {:signal, {:creature, ^waiting}, "recuperate", _})
      assert MapSet.size(map_state(zone).canimid_low) == 0
      # the one that went back is whole again: nothing to tell it
      gone = g.guid

      refute Enum.any?(
               actions(zone),
               &match?({_, {:signal, {:creature, ^gone}, "recuperate", _}}, &1)
             )

      # Varmintron is back at two fifths (its 15 s cut short), and the fight goes on
      back? = fn ->
        trigger(zone, block("varmintron")["name"], :on_timer, [:recuperated, nil])
        health.() > low
      end

      step_until(zone, back?, "Varmintron has recuperated")
      recovered = health.()
      damage(zone, v.guid, player, 1_000)
      step_until(zone, fn -> health.() < recovered end, "Varmintron can be hurt again")
      assert script_errors(zone) == []
    end

    test "one hit kills one: it comes back to its place, and the pair can still be controlled" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      damage(zone, v.guid, player, @sturdy)
      step_until(zone, fn -> standing(zone, 68_206) == nil end, "Varmintron is dead")
      waiting = g.guid
      assert_action(zone, {:signal, {:creature, ^waiting}, "recuperate", _})
      step_until(zone, fn -> standing(zone, 68_206) != nil end, "Varmintron is back", 10_000)
      back = standing(zone, 68_206)
      assert back.guid != v.guid
      drain(zone, player, 68_600)
      sig(zone, "canimid_low", %{guid: back.guid, creature: 68_206})
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      canimid_obeys(zone, player, back)
      canimid_obeys(zone, player, g)
      step_until(zone, fn -> map_state(zone).canimid_done end, "the canimids dig")
      assert script_errors(zone) == []
    end
  end

  # A canimid under more than two pulses of Technopathy obeys (or both do, and it is over).
  defp canimid_obeys(zone, player, c) do
    beside(zone, player, c, 8.0)
    press(zone, player, c, "canimid #{c.creature_id} obeys", fn -> map_state(zone).canimid_done or Map.has_key?(map_state(zone).controlled, c.guid) end)
  end

  # The canimids of the room are low (told by hand: their fight is `Canimid`'s) and one charge of the battery controls both.
  defp control_canimids(zone, player) do
    [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
    drain(zone, player, 68_600)
    sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
    sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
    canimid_obeys(zone, player, v)
    canimid_obeys(zone, player, g)
    step_until(zone, fn -> map_state(zone).canimid_done end, "the canimids dig")
    step_until(zone, fn -> map_state(zone).team_state.beta != nil end, "Team Beta", 12_000)
  end

  # The canimids are controlled and dig, the group takes the tunnel to Sublevel Theta.
  defp to_theta(zone, player, others \\ []) do
    to_room(zone, player, others)
    control_canimids(zone, player)
    step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel step", 6_000)
    move(zone, [player | others], at("tunnel"))
    step_until(zone, fn -> event_active?(zone, 676) and map_state(zone).stage == :theta end, "Sublevel Theta", 8_000)
  end

  defp spawns_of(zone, cid), do: for({_, {:spawn, ^cid, _, _}} <- actions(zone), do: cid)

  # The number of the last pulse of corridor `id` (0: none in the log).
  defp last_strip(zone, id) do
    points = for [x, y, z] <- Enum.find(adv()["corridors"], &(&1["id"] == id))["points"], do: {x / 1, y / 1, z / 1}

    for {_, {:spawn, 56_572, at, %{tag: tag}}} <- actions(zone), at in points, reduce: 0 do
      last -> max(last, tag |> Atom.to_string() |> String.split("_") |> Enum.at(2) |> String.to_integer())
    end
  end

  describe "Sublevel Theta and the Elder Vault" do
    test "the tunnel: the group is put in Theta, the thumper sets begin; a set holds off its strips only when every thumper of it is controlled" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      assert_action(zone, {:push, :players, _, loading_screen: true})
      assert MapSet.equal?(map_state(zone).corridors, MapSet.new(["t1", "t2"]))
      step_until(zone, fn -> length(of_ids(zone, [68_565])) == 4 end, "four thumpers")
      # nothing can break one: neither the strips beside it nor the group
      for c <- of_ids(zone, [68_565]),
          do: assert(damage(zone, c.entity.guid, player, @sturdy) == {:error, :invulnerable})
      # nothing is controlled: the strips fall
      n0 = last_strip(zone, "t1")
      call(zone, :on_timer, [{:corridor, "t1"}, nil])
      assert eventually(fn -> last_strip(zone, "t1") > n0 end, 2_000), "the strips of the first set"
      assert_action(zone, {:cast, {:spawned, _}, 78_094, {:spawned, _}})
      # the warning and then the strip (Defense Grid): both accepted by the client's parser
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 77_722, {:spawned, _}}}, &1)) end, 3_000), "the strip falls"
      packets_for(500)
      # one charge holds both thumpers of the set, half each
      thumpers =
        for [x, _, z] <- Enum.find(adv()["corridors"], &(&1["id"] == "t1"))["control"]["at"] do
          c = Enum.find(of_ids(zone, [68_565]), fn c -> {cx, _, cz} = c.entity.position; abs(cx - x) < 1.0 and abs(cz - z) < 1.0 end)
          %{guid: c.entity.guid, creature_id: 68_565, position: c.entity.position}
        end

      drain(zone, player, 67_481)

      # (from before the grid, where the group comes from: its two strips reach 4.5 m to either side)
      for t <- thumpers do
        beside(zone, player, t, -8.0)
        press(zone, player, t, "a thumper is held", fn -> Map.has_key?(map_state(zone).controlled, t.guid) end)
      end

      n1 = last_strip(zone, "t1")
      call(zone, :on_timer, [{:corridor, "t1"}, nil])
      Process.sleep(400)
      assert last_strip(zone, "t1") <= n1, "a controlled set does not fall"
      assert script_errors(zone) == []
    end

    test "the end of Theta: the group goes down to the vault; the security room has three red floors; the three panels open the Charging Station" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      move(zone, player, at("theta_out"))
      step_until(zone, fn -> status_of(zone, 676, 4435) == :succeeded and map_state(zone).stage == :vault end, "the breach", 8_000)
      assert MapSet.equal?(map_state(zone).corridors, MapSet.new(["r1", "r2", "r3"]))
      step_until(zone, fn -> length(of_ids(zone, [68_625, 68_626, 68_628])) == 3 end, "the three panels")
      # (nor can a Security Plate be broken)
      assert [_, _, _] = plates = of_ids(zone, [68_615])
      for c <- plates,
          do: assert(damage(zone, c.entity.guid, player, @sturdy) == {:error, :invulnerable})
      for cid <- [68_625, 68_626], do: activate(zone, player, cid)
      step_until(zone, fn -> MapSet.size(map_state(zone).panels) == 2 end, "two panels")
      refute event_active?(zone, 695)
      activate(zone, player, 68_628)
      step_until(zone, fn -> MapSet.size(map_state(zone).panels) == 3 end, "the third panel")
      step_until(zone, fn -> event_active?(zone, 695) and status_of(zone, 695, 4695) == :active end, "the Charging Station", 6_000)
      assert map_state(zone).corridors == MapSet.new([])
      assert script_errors(zone) == []
    end

    test "the grapple receptacle puts the player at the first panel" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      move(zone, player, at("theta_out"))
      step_until(zone, fn -> unit(zone, 68_606) != nil end, "the receptacle", 8_000)
      # (its beam is for 20 to 40 m)
      activate(zone, player, 68_606, 30.0)
      assert_action(zone, {:push, ^player, _})
    end
  end

  # Through Theta, the vault's panels and the Charging Station's speech: the gauntlet is on.
  defp to_gauntlet(zone, player) do
    to_theta(zone, player)
    move(zone, player, at("theta_out"))
    step_until(zone, fn -> map_state(zone).stage == :vault end, "the vault", 8_000)
    step_until(zone, fn -> length(of_ids(zone, [68_625, 68_626, 68_628])) == 3 end, "the three panels")
    for cid <- [68_625, 68_626, 68_628], do: activate(zone, player, cid)
    step_until(zone, fn -> status_of(zone, 695, 4695) == :active end, "the Charging Station")
    advance(zone, 695, 4695)
    step_until(zone, fn -> status_of(zone, 695, 4440) == :active and map_state(zone).gauntlet end, "the gauntlet", 8_000)
  end

  # Through the gauntlet: the panel is charged, the teleporter takes the group to Sigma, the race to its entrance.
  defp to_sigma(zone, player) do
    to_gauntlet(zone, player)
    advance(zone, 695, 4433)
    sig(zone, "packs_5", nil)
    step_until(zone, fn -> map_state(zone).charged end, "the panel is charged", 8_000)
    step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
    activate(zone, player, 67_937)
    step_until(zone, fn -> map_state(zone).teleported end, "the teleporter")
    move(zone, player, at("race"))
    step_until(zone, fn -> map_state(zone).stage == :sigma and unit(zone, 67_701) != nil end, "Security Hub Sigma", 10_000)
  end

  describe "the Charging Station and the gauntlet" do
    test "Security Sentinels come until the panel is charged; one that dies leaves a Battery Pack; the charge of a pack fills a fifth of the panel, no other charge does" do
      {zone, player} = adventure_zone(extra: bound([67_932]))
      to_gauntlet(zone, player)
      step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
      call(zone, :on_timer, [:gauntlet, nil])
      step_until(zone, fn -> length(of_ids(zone, [67_932])) >= 2 and length(of_ids(zone, [67_945])) >= 1 end, "two sentinels and a stalker")
      assert status_of(zone, 673, 4638) == :active, "two teams are racing: Stop your Competitors (240 s)"
      # a battery's charge is not what the panel takes
      drain(zone, player, 67_482)
      panel = unit(zone, 67_937)
      beside(zone, player, panel, 2.0)
      press(zone, player, panel, "an empty meter", fn -> charge(zone, player) == 0 end)
      assert count_of(zone, 695, 4440) == 0
      # a pack's is
      drain_pack(zone, player)
      assert count_of(zone, 695, 4433) == 1 or status_of(zone, 695, 4433) == :succeeded
      beside(zone, player, panel, 2.0)
      press(zone, player, panel, "an empty meter", fn -> charge(zone, player) == 0 end)
      step_until(zone, fn -> count_of(zone, 695, 4440) == 20 end, "a fifth of the panel")
      # a panel that is not full takes the group nowhere: the client offers no use of it, and a press does nothing
      assert offer(zone, player, 67_937) == :closed
      Instance.activate_unit(zone, player, panel.guid, :cast, 1)
      Process.sleep(300)
      refute map_state(zone).teleported
      assert script_errors(zone) == []
    end

    test "the panel full: the Charging Station is won, the gauntlet and the race end, the client offers the teleporter, which takes the group to Sigma" do
      {zone, player} = adventure_zone()
      to_gauntlet(zone, player)
      advance(zone, 695, 4433)
      sig(zone, "packs_5", nil)
      step_until(zone, fn -> map_state(zone).charged and not map_state(zone).gauntlet end, "charged", 8_000)
      # (the client offers the teleporter with none of the three active)
      step_until(zone, fn -> status_of(zone, 673, 4638) == :succeeded end, "the race is won")
      assert status_of(zone, 673, 4360) == :failed and status_of(zone, 673, 4361) == :failed
      assert public_events(zone)[673].status == :active
      step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
      activate(zone, player, 67_937)
      step_until(zone, fn -> map_state(zone).teleported end, "teleported")
      assert_action(zone, {:push, :players, _, loading_screen: true})
      assert status_of(zone, 676, 4367) == :active
    end
  end

  # A Security Sentinel falls and its Battery Pack is drained.
  defp drain_pack(zone, player) do
    alive = fn id -> Enum.find(of_ids(zone, [id]), &(&1.entity.health > 0)) end
    step_until(zone, fn -> unit(zone, 67_933) != nil or alive.(67_932) != nil end, "a sentinel", 15_000)
    if s = unit(zone, 67_933) == nil && alive.(67_932), do: damage(zone, s.entity.guid, player, @sturdy)
    step_until(zone, fn -> unit(zone, 67_933) != nil end, "a Battery Pack")
    pack = unit(zone, 67_933)
    beside(zone, player, pack, 3.0)
    gone? = fn -> not Enum.any?(of_ids(zone, [67_933]), &(&1.entity.guid == pack.guid)) end
    press(zone, player, pack, "the pack is drained", fn -> gone?.() or charge(zone, player) == 100 end)
  end

  defp team_ids(zone, slot) do
    team = Enum.at(map_state(zone).teams, if(slot == :alpha, do: 0, else: 1))
    for m <- adv()["rivals"]["teams"][team], do: m["creature"]
  end

  # Engage a team in its window and kill it.
  defp kill_team(zone, player, slot) do
    ids = team_ids(zone, slot)
    step_until(zone, fn -> length(of_ids(zone, ids)) == 5 end, "team #{slot} stands")
    [first | _] = of_ids(zone, ids)
    engage(zone, player, first)
    step_until(zone, fn -> map_state(zone).team_state[slot] == :engaged end, "team #{slot} engaged", 4_000)
    kill_ids(zone, player, ids)
    step_until(zone, fn -> map_state(zone).team_state[slot] == :dead end, "team #{slot} dead")
  end

  # The whole run to Sigma with the rival teams killed (or not): `killing` is the list of slots.
  defp run_to_sigma(zone, player, killing) do
    play_intro(zone, player)
    play_will(zone, player)
    if :alpha in killing, do: kill_team(zone, player, :alpha)
    move(zone, player, at("hall_entry"))
    step_until(zone, fn -> status_of(zone, 675, 4366) == :active end, "the canimids' room", 8_000)
    step_until(zone, fn -> length(of_ids(zone, [68_206, 68_207])) == 2 end, "canimids")
    step_until(zone, fn -> unit(zone, 68_600) != nil end, "the battery")
    control_canimids(zone, player)
    if :beta in killing, do: kill_team(zone, player, :beta)
    step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel step", 6_000)
    move(zone, player, at("tunnel"))
    step_until(zone, fn -> event_active?(zone, 676) end, "Sublevel Theta", 8_000)
    move(zone, player, at("theta_out"))
    step_until(zone, fn -> map_state(zone).stage == :vault end, "the vault", 8_000)
    step_until(zone, fn -> length(of_ids(zone, [68_625, 68_626, 68_628])) == 3 end, "the three panels")
    for cid <- [68_625, 68_626, 68_628], do: activate(zone, player, cid)
    step_until(zone, fn -> status_of(zone, 695, 4695) == :active end, "the Charging Station")
    advance(zone, 695, 4695)
    step_until(zone, fn -> map_state(zone).gauntlet end, "the gauntlet", 8_000)
    advance(zone, 695, 4433)
    sig(zone, "packs_5", nil)
    step_until(zone, fn -> map_state(zone).charged end, "the panel is charged", 8_000)
    step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
    activate(zone, player, 67_937)
    step_until(zone, fn -> map_state(zone).teleported end, "the teleporter")
    move(zone, player, at("race"))
    step_until(zone, fn -> map_state(zone).stage == :sigma and unit(zone, 67_701) != nil end, "Security Hub Sigma", 10_000)
  end

  defp finish_calidor(zone, player, others \\ []) do
    move(zone, [player | others], at("confront"))
    step_until(zone, fn -> status_of(zone, 673, 4689) == :active end, "the meeting", 6_000)
    advance(zone, 673, 4689)
    step_until(zone, fn -> status_of(zone, 673, 4689) == :succeeded end, "the meeting is over")
    [c] = of_ids(zone, [67_701])
    {:ok, _, _} = damage(zone, c.entity.guid, player, @sturdy)
    step_until(zone, fn -> map_state(zone).complete end, "won", 8_000)
  end

  describe "the medals" do
    test "both rival teams killed and no wipe: gold; Calidor is stronger by two teams" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone(extra: bound([67_701, 67_932]))
      run_to_sigma(zone, player, [:alpha, :beta])
      assert map_state(zone).killed == 2
      assert status_of(zone, 673, 4638) in [nil, :inactive], "no team is racing: the gauntlet has no clock"
      hp = eventually(fn -> Enum.find_value(Enum.reverse(actions(zone)), fn {_, {:set_max_health, :self, hp}} when hp > 1_175_000 -> hp; _ -> nil end) end, 3_000)
      assert hp == trunc(1_175_000 * 1.2)
      finish_calidor(zone, player)
      assert_receive {:event, :instance_completed, %{medal: 3, outcome: "success"}}, 5_000
      assert status_of(zone, 673, 5245) == :succeeded or status_of(zone, 673, 5245) == nil
    end

    test "one team killed, the other moved on: silver" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone(extra: bound([67_701, 67_932]))
      run_to_sigma(zone, player, [:alpha])
      call(zone, :on_timer, [{:window, :beta}, nil])
      step_until(zone, fn -> map_state(zone).escaped == 1 end, "beta moved on")
      finish_calidor(zone, player)
      assert_receive {:event, :instance_completed, %{medal: 2, outcome: "success"}}, 5_000
    end

    test "a wipe costs the silver and the gold even with both teams dead" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone(extra: bound([67_701, 67_932]))
      run_to_sigma(zone, player, [:alpha, :beta])
      call(zone, :on_unit_death, [%{type: :player, guid: player}, nil])
      step_until(zone, fn -> map_state(zone).wipes == 1 end, "a wipe")
      step_until(zone, fn -> status_of(zone, 673, 5245) == :failed and status_of(zone, 673, 5244) == :failed end, "silver and gold failed")
      finish_calidor(zone, player)
      assert_receive {:event, :instance_completed, %{medal: 1, outcome: "success"}}, 5_000
    end

    test "with a team still racing the gauntlet has 240 s; losing the race loses the adventure" do
      hold(10_012)
      {zone, player} = adventure_zone()
      run_to_sigma_until_gauntlet(zone, player)
      assert status_of(zone, 673, 4638) == :active
      # the clock runs out (the engine fails the objective at its failure time; here it is told)
      call(zone, :on_public_event_objective, [673, 4638, :failed, 0])
      step_until(zone, fn -> map_state(zone).complete end, "lost")
      assert_action(zone, {:public_event, :complete, 673, :failure})

      assert eventually(
               fn ->
                 public_events(zone)[673] == nil or public_events(zone)[673].status == :failure
               end,
               5_000
             )

      assert held(10_012).objectives == [0], "a lost adventure does no quest"
    end
  end

  defp run_to_sigma_until_gauntlet(zone, player) do
    to_gauntlet(zone, player)
  end

  # -- dying, coming late, coming back -----------------------------------------------------------------------------------------------

  defp where(zone, guid) do
    case Instance.get_entity(zone, guid) do
      {:ok, %{position: position}} -> position
      _ -> nil
    end
  end

  defp near?({x, y, z}, {a, b, c}, m),
    do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2) <= m

  defp near?(_nowhere, _at, _m), do: false

  # The player dies, picks "Wake at Holo-Crypt" and goes through the loading screen (the zone's leave and enter, as the connection does). Where they wake.
  defp die_and_wake(zone, id) do
    guid = player_guid(id)
    fall(zone, guid)
    wake(zone, id)
  end

  defp fall(zone, guid) do
    {:ok, :killed} = Instance.death_admin(zone, guid, :kill)

    step_until(
      zone,
      fn -> match?({:ok, %{health: 0}}, Instance.get_entity(zone, guid)) end,
      "dead"
    )

    # Whoever fought them has let go: a player has died, waited, and loaded by the time they are back, and a creature
    # that has not had its turn in between would run after them to where they woke.
    fights? = &(&1.ai.state == :combat and Map.has_key?(&1.ai.threat_table, guid))
    step_until(zone, fn -> not Enum.any?(field(zone), fights?) end, "nobody fights the dead")
  end

  defp wake(zone, id) do
    guid = player_guid(id)
    Instance.resurrect(zone, guid, Death.flag(:holocrypt))

    assert_receive {:teleport_to,
                    %{source: :holocrypt, world_id: 3176, world_change: true, position: to}},
                   5_000

    Instance.leave(zone, guid)
    ^guid = join(zone, id: id, position: to, character: %{level: 50})
    to
  end

  # Somebody enters, at the start of the adventure or at `from`, and is brought to `to`.
  defp comes_late(zone, id, to, from \\ @start) do
    guid = join(zone, id: id, position: from, character: %{level: 50})

    step_until(
      zone,
      fn -> near?(where(zone, guid), to, 1.0) end,
      "a late arrival is brought to #{inspect(to)}",
      8_000
    )

    assert_action(zone, {:push, ^guid, ^to, loading_screen: true})
    guid
  end

  # A catch-up of `guid` moves nobody who is with the group.
  defp stays(zone, guid, at) do
    call(zone, :on_timer, [{:catch_up, guid, 2_000}, nil])
    Process.sleep(200)
    assert near?(where(zone, guid), at, 1.0), "moved to #{inspect(where(zone, guid))}"
  end

  # A player loses the connection and comes back where they stood: once somebody who entered after them has been brought to `part`,
  # their own first look is over, and they are still there; so they are after the next one.
  defp comes_back_in_place(zone, id, at, late_id, part) do
    guid = player_guid(id)
    Instance.leave(zone, guid)
    ^guid = join(zone, id: id, position: at, character: %{level: 50})
    late = comes_late(zone, late_id, part)
    assert near?(where(zone, guid), at, 1.0), "moved to #{inspect(where(zone, guid))}"
    stays(zone, guid, at)
    Instance.leave(zone, late)
  end

  defp in_no_event?(zone, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    PublicEvents.unit_view(state, guid).public_events == MapSet.new()
  end

  # In every part of the run a player dies and wakes, and another comes in: both are with the group.
  defp with_the_group(zone, at, id) do
    # (and again at once, while they are in none of the events yet: the instance stands where it stood. The events look for
    # players once a second, so the moment is there after nearly every wake; it has to have been there once)
    assert Enum.any?(1..5, fn _ ->
             assert die_and_wake(zone, 7_702) == at
             in_no_event?(zone, player_guid(7_702))
           end)

    assert die_and_wake(zone, 7_702) == at
    stays(zone, player_guid(7_702), at)
    late = comes_late(zone, id, at)
    Instance.leave(zone, late)
  end

  # A client that was still loading at the first look says it stands at the entrance: the second look brings it.
  defp brought_again(zone, id, to) do
    guid = comes_late(zone, id, to)
    move(zone, guid, @start)

    step_until(
      zone,
      fn -> near?(where(zone, guid), to, 1.0) end,
      "the second look brings who was left at the entrance",
      8_000
    )

    Instance.leave(zone, guid)
  end

  defp part(name), do: List.to_tuple(adv()["teleports"][name])

  defp real_zone(ids),
    do:
      adventure_zone(
        world_id: 3176,
        instance_id: System.unique_integer([:positive]),
        extra: bound(ids)
      )

  describe "dying, coming late, coming back" do
    @tag timeout: 600_000
    test "in Sublevel Theta, the vault, the gauntlet and Security Hub Sigma: who dies wakes where the group's part begins, who enters late is brought there" do
      {zone, player} = real_zone([67_701])
      mate = join(zone, id: 7_702, position: @start, character: %{level: 50})
      # before Sublevel Theta the start is the place, and nobody is moved; they are looked at all the same, as the group may
      # leave while they load
      for ms <- [2_000, 6_000], do: assert_action(zone, {:timer, {:catch_up, ^mate, ^ms}, ^ms})
      assert die_and_wake(zone, 7_702) == @start
      to_theta(zone, player, [mate])

      step_until(
        zone,
        fn -> near?(where(zone, mate), part("tunnel"), 1.0) end,
        "the whole group is in Sublevel Theta"
      )

      # one who came in just before that and whose client missed the move is left at the start: their second look brings them
      move(zone, mate, @start)
      call(zone, :on_timer, [{:catch_up, mate, 6_000}, nil])

      step_until(
        zone,
        fn -> near?(where(zone, mate), part("tunnel"), 1.0) end,
        "who was left at the start is brought to Sublevel Theta"
      )

      # (between the thumper sets)
      move(zone, mate, {-1862.53, -981.72, -6236.75})
      with_the_group(zone, part("tunnel"), 7_703)
      brought_again(zone, 7_710, part("tunnel"))

      move(zone, [player, mate], at("theta_out"))

      step_until(
        zone,
        fn -> map_state(zone).stage == :vault and unit(zone, 68_628) != nil end,
        "the vault",
        8_000
      )

      step_until(
        zone,
        fn -> near?(where(zone, mate), part("breach"), 1.0) end,
        "the whole group is in the vault"
      )

      move(zone, mate, List.to_tuple(adv()["places"]["panels"]["B"]))
      with_the_group(zone, part("breach"), 7_704)

      for cid <- [68_625, 68_626, 68_628], do: activate(zone, player, cid)
      step_until(zone, fn -> status_of(zone, 695, 4695) == :active end, "the Charging Station")
      advance(zone, 695, 4695)
      step_until(zone, fn -> map_state(zone).gauntlet end, "the gauntlet", 8_000)
      move(zone, mate, at("panel"))
      with_the_group(zone, part("breach"), 7_705)
      # (the Teleport Pad behind the panel: the far end of the vault)
      comes_back_in_place(zone, 7_702, at("teleport_pad"), 7_708, part("breach"))

      # (the canimids' hall lies over the vault, 260 m higher: no walk leads down from there, however near it is)
      hall = {-2678.95, -1066.44, -6038.0}
      assert near?(hall, part("breach"), 310.0)
      Instance.leave(zone, comes_late(zone, 7_709, part("breach"), hall))

      advance(zone, 695, 4433)
      sig(zone, "packs_5", nil)
      step_until(zone, fn -> map_state(zone).charged end, "the panel is charged", 8_000)
      activate(zone, player, 67_937)
      step_until(zone, fn -> map_state(zone).teleported end, "the teleporter")

      step_until(
        zone,
        fn -> near?(where(zone, mate), part("panel"), 1.0) end,
        "the whole group is at Security Hub Sigma"
      )

      # (the race to its entrance: the Trial of Endurance still runs)
      with_the_group(zone, part("panel"), 7_706)

      # (the whole group must stand there)
      move(zone, [player, mate], at("race"))

      step_until(
        zone,
        fn -> map_state(zone).stage == :sigma and unit(zone, 67_701) != nil end,
        "Security Hub Sigma",
        10_000
      )

      move(zone, mate, at("boss"))
      with_the_group(zone, part("panel"), 7_707)
      # one who entered then has the button of the tracker, and the group wins with everybody
      finish_calidor(zone, player, [mate])
      assert script_errors(zone) == []
    end

    @tag timeout: 600_000
    test "the whole group dies in Sublevel Theta, in the vault, in the gauntlet and at Calidor: the run goes on each time and is won, with bronze" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = real_zone([67_701, 67_932])
      to_theta(zone, player)
      assert die_and_wake(zone, 7_701) == part("tunnel")
      assert map_state(zone).wipes == 1

      move(zone, player, at("theta_out"))

      step_until(
        zone,
        fn -> map_state(zone).stage == :vault and unit(zone, 68_628) != nil end,
        "the vault",
        8_000
      )

      activate(zone, player, 68_625)
      step_until(zone, fn -> MapSet.size(map_state(zone).panels) == 1 end, "the first panel")
      assert die_and_wake(zone, 7_701) == part("breach")
      # (the panel that was used stays used)
      assert MapSet.size(map_state(zone).panels) == 1
      for cid <- [68_626, 68_628], do: activate(zone, player, cid)
      step_until(zone, fn -> status_of(zone, 695, 4695) == :active end, "the Charging Station")
      advance(zone, 695, 4695)
      step_until(zone, fn -> map_state(zone).gauntlet end, "the gauntlet", 8_000)

      move(zone, player, at("panel"))
      assert die_and_wake(zone, 7_701) == part("breach")
      # the clock of the rival teams runs on, and so do the sentinels
      assert status_of(zone, 673, 4638) == :active
      drain_pack(zone, player)
      advance(zone, 695, 4433)
      sig(zone, "packs_5", nil)
      step_until(zone, fn -> map_state(zone).charged end, "the panel is charged", 8_000)
      activate(zone, player, 67_937)
      step_until(zone, fn -> map_state(zone).teleported end, "the teleporter")
      move(zone, player, at("race"))

      step_until(
        zone,
        fn -> map_state(zone).stage == :sigma and unit(zone, 67_701) != nil end,
        "Security Hub Sigma",
        10_000
      )

      move(zone, player, at("confront"))
      step_until(zone, fn -> status_of(zone, 673, 4689) == :active end, "the meeting", 6_000)
      advance(zone, 673, 4689)
      step_until(zone, fn -> status_of(zone, 673, 4689) == :succeeded end, "the meeting is over")
      [c] = of_ids(zone, [67_701])
      engage(zone, player, c)
      {:ok, _, _} = damage(zone, c.entity.guid, player, div(c.entity.max_health, 10))
      assert die_and_wake(zone, 7_701) == part("panel")
      assert map_state(zone).wipes == 4
      # he went back to his place, whole, and fights again
      whole? = fn -> match?([%{entity: %{health: h, max_health: h}}], of_ids(zone, [67_701])) end
      step_until(zone, whole?, "Calidor is whole again", 20_000)
      down? = fn -> damage(zone, c.entity.guid, player, @sturdy) && map_state(zone).complete end
      step_until(zone, down?, "Calidor falls", 20_000)
      assert_receive {:event, :instance_completed, %{medal: 1, outcome: "success"}}, 5_000
      assert script_errors(zone) == []
    end
  end

  describe "Security Hub Sigma and Calidor" do
    test "the arrival: the confrontation, his speech, then he fights; killed, the adventure is won with the bronze medal and an exit" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      # "Adventure: Veteran Bay of Betrayal" (Dominion), and another adventure's daily.
      hold(10_012)
      hold(9870)
      {zone, player} = adventure_zone(extra: bound([67_701]))
      to_sigma(zone, player)
      assert length(of_ids(zone, [68_997])) == 4, "the four batteries of the room"
      assert status_of(zone, 673, 4652) == :active
      move(zone, player, at("confront"))
      step_until(zone, fn -> status_of(zone, 673, 4689) == :active end, "the 38 s meeting", 6_000)
      advance(zone, 673, 4689)
      step_until(zone, fn -> status_of(zone, 673, 4689) == :succeeded end, "the meeting is over")
      assert_action(zone, {:set_flags, {:creature_id, 67_701}, %{passive: false, invulnerable: false}})
      [c] = of_ids(zone, [67_701])
      {:ok, _, _} = damage(zone, c.entity.guid, player, @sturdy)
      step_until(zone, fn -> map_state(zone).complete end, "won", 8_000)
      step_until(zone, fn -> status_of(zone, 673, 4359) == :succeeded or public_events(zone)[673] == nil end, "Calidor counted")
      assert_receive {:event, :instance_completed, %{world_id: _, medal: medal, outcome: "success"}}, 5_000
      assert medal == 1, "bronze: no rival team was killed"

      assert eventually(fn -> held(10_012).objectives == [1] end, 5_000),
             "10012 is not done: #{inspect(held(10_012))}"

      assert held(10_012).state == QuestLog.state(:achieved)
      assert held(9870).objectives == [0]
      assert eventually(fn -> unit(zone, 36_869) != nil end, 3_000), "the exit"
    end

    test "Technopathy drains one of his batteries, a full Logic Charge or not, and he is told" do
      {zone, player} = adventure_zone(extra: bound([67_701]))
      to_sigma(zone, player)

      for n <- [3, 2] do
        battery = unit(zone, 68_997)
        guid = battery.guid
        beside(zone, player, battery, 3.0)
        press(zone, player, battery, "a battery is drained", fn -> not Enum.any?(of_ids(zone, [68_997]), &(&1.entity.guid == guid)) end)
        assert_action(zone, {:signal, {:creature_id, 67_701}, "battery_drained", %{guid: ^guid}})
        assert length(of_ids(zone, [68_997])) == n
      end

      assert charge(zone, player) > 0
      assert script_errors(zone) == []
    end
  end

  describe "the Trial of Will and the first rival team" do
    test "the intro, the cave, the Evocator, three waves; then Team Alpha waits down the valley and the Trial of Cunning begins" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      assert status_of(zone, 673, 4713) == :active
      play_will(zone, player)
      assert count_of(zone, 673, 4713) == 1 or status_of(zone, 673, 4713) == :succeeded
      s = map_state(zone)
      team = Enum.at(s.teams, 0)
      ids = for m <- adv()["rivals"]["teams"][team], do: m["creature"]
      assert eventually(fn -> length(of_ids(zone, ids)) == 5 end, 3_000), "five of team #{team}"
      assert status_of(zone, 673, 4629) == :active and status_of(zone, 673, 4360) == :active
      assert script_errors(zone) == []
    end
  end

  # -- the whole run -----------------------------------------------------------------------------------------------------------------

  # The canimids' fight: a charge from the battery, both hurt to a tenth of their health, both controlled inside the ten seconds. Again when it was missed.
  defp beat_canimids(zone, player, tries \\ 3) do
    drain(zone, player, 68_600)

    for id <- [68_206, 68_207] do
      [c] = of_ids(zone, [id])
      damage(zone, c.entity.guid, player, trunc(c.entity.health - c.entity.max_health * 0.1))
    end

    step_until(zone, fn -> map_state(zone).canimid_ready_until != nil end, "both can be controlled")

    for id <- [68_206, 68_207], u = unit(zone, id) do
      beside(zone, player, u, 8.0)
      # (missed: the window is over and the pair recuperates)
      over? = fn -> map_state(zone).canimid_ready_until == nil end
      press(zone, player, u, "canimid #{id}", fn -> over?.() or map_state(zone).canimid_done or Map.has_key?(map_state(zone).controlled, u.guid) end)
    end

    cond do
      eventually(fn -> map_state(zone).canimid_done end, 1_000) ->
        :ok

      tries > 1 ->
        step_until(zone, fn -> map_state(zone).canimid_ready_until == nil end, "the window closes", 12_000)
        fights? = fn -> Enum.all?([68_206, 68_207], &(hd(of_ids(zone, [&1])).entity.health > hd(of_ids(zone, [&1])).entity.max_health * 0.3)) end
        step_until(zone, fights?, "they are back at two fifths", 20_000)
        beat_canimids(zone, player, tries - 1)

      true ->
        flunk("the canimids were not controlled: #{inspect(script_errors(zone), limit: 3)}")
    end
  end

  # Sentinels fall and the charge of their packs goes to the panel until it is full.
  defp charge_panel(zone, player, tries \\ 14) do
    panel = unit(zone, 67_937)
    drain_pack(zone, player)
    beside(zone, player, panel, 2.0)
    press(zone, player, panel, "the panel takes it", fn -> map_state(zone).charged or charge(zone, player) == 0 end)

    cond do
      map_state(zone).charged -> :ok
      tries > 1 -> charge_panel(zone, player, tries - 1)
      true -> flunk("the panel is not charged: #{inspect(summary(zone))}")
    end
  end

  describe "a whole run, with nothing a client does not offer" do
    # The Exile meets no rival team in time and has the race's 240 s; the Dominion player kills both teams.
    for {side, faction, race, killing, medal} <- [{"Exile", 167, 1, [], 1}, {"Dominion", 166, 5, [:alpha, :beta], 3}] do
      @tag timeout: 1_200_000
      test "#{side}, rival teams killed: #{length(killing)}" do
        {killing, medal} = {unquote(killing), unquote(medal)}
        Bezgelor.Events.TestHelpers.subscribe([:instance_completed])

        {zone, player} =
          adventure_zone(
            world_id: 3176,
            instance_id: System.unique_integer([:positive]),
            extra: bound(blocks() |> Enum.flat_map(&Map.values(&1["creature_id"])) |> Enum.uniq()),
            player: [position: @start, character: %{level: 50, faction_id: unquote(faction), race: unquote(race)}]
          )

        # the intro: the attackers, the talk, the 30 s speech
        step_until(zone, fn -> length(of_ids(zone, [69_994])) == 3 end, "attackers")
        kill_ids(zone, player, [69_994])
        step_until(zone, fn -> status_of(zone, 672, 4357) == :active end, "the talk")
        talk(zone, player, 68_376)
        step_until(zone, fn -> event_active?(zone, 674) end, "the Trial of Will", 45_000)

        # the Trial of Will: the cave, the Evocator and his 28 s, the waves
        move(zone, player, at("arrive"))
        step_until(zone, fn -> status_of(zone, 674, 4363) == :active end, "the Evocator")
        talk(zone, player, 67_704)
        play_waves(zone, player, 45_000)

        # Team Alpha: killed, or not engaged in its 45 s, which costs a medal and not the run
        if :alpha in killing do
          kill_team(zone, player, :alpha)
        else
          step_until(zone, fn -> status_of(zone, 673, 4629) == :failed and map_state(zone).team_state.alpha == :escaped end, "Team Alpha moved on", 60_000)
        end

        assert public_events(zone)[673].status == :active

        # the Trial of Cunning
        move(zone, player, at("hall_entry"))
        step_until(zone, fn -> status_of(zone, 675, 4366) == :active and length(of_ids(zone, [68_206, 68_207, 68_600])) == 3 end, "the canimids' room", 8_000)
        beat_canimids(zone, player)
        step_until(zone, fn -> map_state(zone).team_state.beta != nil end, "Team Beta", 12_000)
        if :beta in killing, do: kill_team(zone, player, :beta)
        step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel", 6_000)
        assert offer(zone, player, 67_908) == :offered
        move(zone, player, at("tunnel"))

        # the Trial of Endurance: Sublevel Theta, the vault's three panels, the Evocator's 18 s, the packs, the teleporter
        step_until(zone, fn -> event_active?(zone, 676) and map_state(zone).stage == :theta end, "Sublevel Theta", 8_000)
        move(zone, player, at("theta_out"))
        step_until(zone, fn -> map_state(zone).stage == :vault and unit(zone, 68_628) != nil end, "the vault", 8_000)
        for cid <- [68_625, 68_626, 68_628], do: activate(zone, player, cid)
        step_until(zone, fn -> map_state(zone).gauntlet end, "the gauntlet", 30_000)
        assert status_of(zone, 673, 4638) == unquote(if(killing == [], do: :active, else: :inactive))
        charge_panel(zone, player)
        # (an event that ended stays in the list: the step it is for says it)
        step_until(zone, fn -> status_of(zone, 676, 4435) == :succeeded end, "the Charging Station is won")
        activate(zone, player, 67_937)
        step_until(zone, fn -> map_state(zone).teleported end, "the teleporter")

        # Security Hub Sigma: Calidor, his 38 s, the fight
        move(zone, player, at("race"))
        step_until(zone, fn -> map_state(zone).stage == :sigma and unit(zone, 67_701) != nil end, "Security Hub Sigma", 10_000)
        move(zone, player, at("confront"))
        step_until(zone, fn -> status_of(zone, 673, 4689) == :succeeded end, "the meeting is over", 60_000)
        [c] = of_ids(zone, [67_701])
        {:ok, _, _} = damage(zone, c.entity.guid, player, @sturdy)
        step_until(zone, fn -> map_state(zone).complete end, "won", 8_000)
        assert_receive {:event, :instance_completed, %{medal: ^medal, outcome: "success"}}, 5_000
        assert script_errors(zone) == []
      end
    end
  end
end
