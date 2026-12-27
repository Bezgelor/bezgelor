defmodule BezgelorWorld.Script.BayZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level, faction}, _ctx), do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: faction}]
  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.BayZoneTest do
  @moduledoc """
  The Bay of Betrayal in a real zone, with the client oracle on every packet: the opening and the intro, the trials, Technopathy, the rival teams, the canimids,
  the corridors, the gauntlet and the charging station, Calidor and the medals.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.BayZoneTest.Driver
  alias BezgelorWorld.Scripts.BayOfBetrayal, as: Adventure
  alias BezgelorWorld.Scripts.BayOfBetrayal.Event

  @sturdy 100_000_000
  @start {-3295.86, -968.17, -5936.95}

  defp doc, do: Instances.for_world(3176)
  defp adv, do: doc()["adventure"]

  defp adventure_zone(opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 1)

    zone =
      start_zone(
        scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, [672, 674, 675, 676, 695], Event, nil}] ++ Keyword.get(opts, :extra, []),
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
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
    wave_ids = [68_325, 68_326, 68_337, 67_700]

    for n <- 1..3 do
      step_until(zone, fn -> of_ids(zone, wave_ids) != [] and map_state(zone).will_wave == n end, "wave #{n} stands", 10_000)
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

  defp view(player, name \\ "Scripted"), do: %{guid: player, type: :player, name: name, faction: 167, alive?: true, position: @start, level: 50, character_id: nil}
  defp call(zone, hook, args), do: trigger(zone, "BayOfBetrayal", hook, args)

  # The creature of `cid` nearest to the origin of the run's list (the `nth`), as a unit for the hooks.
  defp unit(zone, cid, nth \\ 0) do
    c = of_ids(zone, [cid]) |> Enum.sort_by(& &1.entity.guid) |> Enum.at(nth)
    c && %{guid: c.entity.guid, creature_id: cid, position: c.entity.position, type: :creature}
  end

  defp activate(zone, player, cid, nth \\ 0) do
    u = unit(zone, cid, nth) || flunk("no creature #{cid} (#{nth}) in the zone")
    move(zone, player, u.position)
    call(zone, :on_activate, [view(player), u, :activate])
    u
  end

  # Drain a source: the activation and the end of its 5 s.
  defp drain(zone, player, cid, nth \\ 0) do
    u = activate(zone, player, cid, nth)
    call(zone, :on_timer, [{:drained, player}, nil])
    u
  end

  defp charged?(zone, player), do: Map.has_key?(map_state(zone).charges, player)

  describe "Technopathy" do
    test "a pylon drains into a charge (the aura of the charge, the stun after it); spending it ends the charge; with none nothing happens" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> of_ids(zone, [67_481]) != [] end, "a pylon")
      node = activate(zone, player, 67_602)
      assert_action(zone, {:whisper, _, ^player, "You need a charge" <> _})
      refute charged?(zone, player)
      drain(zone, player, 67_481)
      assert charged?(zone, player)
      assert_action(zone, {:apply_aura, ^player, 79_388})
      assert_action(zone, {:apply_aura, ^player, 76_100})
      packets_for(300)
      _ = node
      activate(zone, player, 67_599)
      refute charged?(zone, player)
      assert_action(zone, {:apply_aura, ^player, 76_105})
      assert script_errors(zone) == []
    end

    test "an Unstable Node explodes after its cast and hurts the mobs in the circle and the players who stayed, not the ones outside it" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_602) != nil and unit(zone, 67_752) != nil end, "a node and a rockpaw")
      drain(zone, player, 67_481)
      node = unit(zone, 67_602)
      far = unit(zone, 67_752)
      # a mob standing on the node
      Instance.scripts(zone, {:signal_maps, :spawn, {67_752, node.position, 50, nil}})
      near = eventually(fn -> Enum.find(of_ids(zone, [67_752]), &(&1.entity.position == node.position)) end, 3_000)
      assert near, "the mob on the node"
      move(zone, player, node.position)
      call(zone, :on_activate, [view(player), node, :activate])
      assert_action(zone, {:cast, _, 76_218, :self})
      call(zone, :on_timer, [{:bomb, node.guid}, %{at: node.position, cfg: adv()["interactables"]["67602"]}])
      near_guid = near.entity.guid
      far_guid = far.guid
      assert_action(zone, {:hurt, ^near_guid, _, nil})
      assert_action(zone, {:hurt, ^player, _, nil})
      node_guid = node.guid
      assert_action(zone, {:despawn, ^node_guid})
      refute Enum.any?(actions(zone), &match?({_, {:hurt, ^far_guid, _, _}}, &1))
    end

    test "an augmented creature is mind-controlled for the length of the charge: it takes the group's side, hurts what is hostile near it, and is hostile again afterwards" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_752) != nil and unit(zone, 67_481) != nil end, "a rockpaw and a pylon")
      # a mob with nothing to fight for: not controlled
      activate(zone, player, 67_752)
      assert_action(zone, {:whisper, _, ^player, "You need a charge" <> _})
      drain(zone, player, 67_481)
      pawn = activate(zone, player, 67_752)
      pawn_guid = pawn.guid
      assert_action(zone, {:set_faction, ^pawn_guid, 167})
      data = Enum.find_value(actions(zone), fn {_, {:timer, {:ally, g}, _, d}} when g == pawn.guid -> d; _ -> nil end)
      assert data.original == 1357 or is_integer(data.original)
      assert Map.has_key?(map_state(zone).allies, pawn.guid)
      # (it is not controlled twice)
      n = Enum.count(actions(zone), &match?({_, {:set_faction, _, 167}}, &1))
      call(zone, :on_activate, [view(player), pawn, :activate])
      assert Enum.count(actions(zone), &match?({_, {:set_faction, _, 167}}, &1)) == n
      # the charge's last tick: its own side again
      call(zone, :on_timer, [{:ally, pawn.guid}, %{data | n: data.ticks + 1}])
      original = data.original
      assert_action(zone, {:set_faction, _, ^original})
      refute Map.has_key?(map_state(zone).allies, pawn.guid)
    end

    test "a sentry fights for its 25 s, a beacon holds the mobs, an analyzer exposes them" do
      {zone, player} = adventure_zone()
      play_intro(zone, player)
      step_until(zone, fn -> unit(zone, 67_599) != nil and unit(zone, 67_601) != nil and unit(zone, 67_603) != nil end, "the units")
      drain(zone, player, 67_481)
      activate(zone, player, 67_599)
      assert_action(zone, {:apply_aura, _, 76_253})
      assert_action(zone, {:timer, {:sentry, _}, 1_500, %{n: 1}})
      drain(zone, player, 67_482)
      activate(zone, player, 67_601)
      assert_action(zone, {:cast, _, 76_227, :self})
      drain(zone, player, 67_481)
      activate(zone, player, 67_603)
      assert_action(zone, {:timer, {:analyzer, _}, 100, %{n: 1}})
      assert script_errors(zone) == []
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
    end
  end

  # The run to the canimids' room: the intro, the Trial of Will, and the group's arrival in the hall.
  defp to_room(zone, player) do
    play_intro(zone, player)
    play_will(zone, player)
    move(zone, player, List.to_tuple(adv()["places"]["hall_entry"]))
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
      assert s.room and s.battery == 2
      call(zone, :on_timer, [:flood, nil])
      assert eventually(fn -> length(flood_casts(zone)) == 3 end, 2_000), "three quadrants flood: #{inspect(flood_casts(zone))}"
      packets_for(500)
      assert length(Enum.uniq(flood_casts(zone))) == 3
      drain(zone, player, 68_600)
      assert map_state(zone).battery == 1
      drain(zone, player, 68_600)
      assert map_state(zone).battery == 0
      before = length(flood_casts(zone))
      call(zone, :on_timer, [:flood, nil])
      Process.sleep(300)
      assert length(flood_casts(zone)) == before
      # (an empty battery refuses another drain; it charges slowly)
      call(zone, :on_activate, [view(player), unit(zone, 68_600), :activate])
      assert_action(zone, {:whisper, _, ^player, "The battery is empty" <> _})
      call(zone, :on_timer, [:regen, nil])
      assert map_state(zone).battery == 1
      assert script_errors(zone) == []
    end

    test "both canimids low, then both controlled at once: they dig, the objective is done, the tunnel appears, Team Beta waits" do
      {zone, player} = adventure_zone()
      to_room(zone, player)
      [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
      sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
      refute map_state(zone).canimid_ready_until
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      step_until(zone, fn -> map_state(zone).canimid_ready_until != nil end, "the window opens")
      assert_action(zone, {:yell, _, "Varmintron and Gopherzoid can be controlled!"})
      # no charge: nothing answers
      activate(zone, player, 68_206)
      assert_action(zone, {:whisper, _, ^player, "You need a charge" <> _})
      drain(zone, player, 68_600)
      activate(zone, player, 68_206)
      refute map_state(zone).canimid_done
      drain(zone, player, 67_482)
      activate(zone, player, 68_207)
      assert map_state(zone).canimid_done
      assert_action(zone, {:signal, {:creature, _}, "controlled", _})
      call(zone, :on_timer, [:dig_done, nil])
      step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel step", 6_000)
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
      sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
      sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
      step_until(zone, fn -> map_state(zone).canimid_ready_until != nil end, "the window opens")
      drain(zone, player, 68_600)
      activate(zone, player, 68_206)
      call(zone, :on_timer, [:canimid_window, nil])
      assert_action(zone, {:signal, {:creature, _}, "recuperate", _})
      assert MapSet.size(map_state(zone).canimid_low) == 0 and map_state(zone).canimid_ready_until == nil
      refute map_state(zone).canimid_done
      _ = player
    end
  end

  # The canimids are controlled and dig, the group takes the tunnel to Sublevel Theta.
  defp to_theta(zone, player) do
    to_room(zone, player)
    [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
    sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
    sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
    drain(zone, player, 68_600)
    activate(zone, player, 68_206)
    drain(zone, player, 67_482)
    activate(zone, player, 68_207)
    call(zone, :on_timer, [:dig_done, nil])
    step_until(zone, fn -> status_of(zone, 675, 4368) == :active end, "the tunnel step", 6_000)
    move(zone, player, at("tunnel"))
    step_until(zone, fn -> event_active?(zone, 676) and map_state(zone).stage == :theta end, "Sublevel Theta", 8_000)
  end

  defp spawns_of(zone, cid), do: for({_, {:spawn, ^cid, _, _}} <- actions(zone), do: cid)

  describe "Sublevel Theta and the Elder Vault" do
    test "the tunnel: the group is put in Theta, the thumper sets begin; a set holds off its strips only when every thumper of it is controlled" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      assert_action(zone, {:push, :players, _})
      assert MapSet.equal?(map_state(zone).corridors, MapSet.new(["t1", "t2"]))
      step_until(zone, fn -> length(of_ids(zone, [68_565])) == 4 end, "four thumpers")
      # nothing is controlled: the strips fall
      n0 = length(spawns_of(zone, 56_572))
      call(zone, :on_timer, [{:corridor, "t1"}, nil])
      assert eventually(fn -> length(spawns_of(zone, 56_572)) > n0 end, 2_000), "the strips of the first set"
      assert_action(zone, {:cast, {:spawned, _}, 78_094, {:spawned, _}})
      # the warning and then the strip (Defense Grid): both accepted by the client's parser
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 77_722, {:spawned, _}}}, &1)) end, 3_000), "the strip falls"
      packets_for(500)
      # one thumper of the set controlled is not enough, both are
      [a, b] = for t <- adv()["corridors"] |> Enum.find(&(&1["id"] == "t1")) |> get_in(["control", "at"]), do: t
      thumper_at = fn at -> Enum.find(of_ids(zone, [68_565]), fn c -> {x, _, z} = c.entity.position; abs(x - Enum.at(at, 0)) < 1.0 and abs(z - Enum.at(at, 2)) < 1.0 end) end
      t1 = thumper_at.(a)
      t2 = thumper_at.(b)
      for t <- [t1, t2] do
        drain(zone, player, 67_481)
        move(zone, player, t.entity.position)
        call(zone, :on_activate, [view(player), %{guid: t.entity.guid, creature_id: 68_565, position: t.entity.position}, :activate])
      end

      assert Enum.all?([t1, t2], &Map.has_key?(map_state(zone).controlled, &1.entity.guid))
      n1 = length(spawns_of(zone, 56_572))
      call(zone, :on_timer, [{:corridor, "t1"}, nil])
      Process.sleep(400)
      assert length(spawns_of(zone, 56_572)) == n1, "a controlled set does not fall"
      assert script_errors(zone) == []
    end

    test "the end of Theta: the group goes down to the vault; the security room has three red floors; the three panels open the Charging Station" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      move(zone, player, at("theta_out"))
      step_until(zone, fn -> status_of(zone, 676, 4435) == :succeeded and map_state(zone).stage == :vault end, "the breach", 8_000)
      assert MapSet.equal?(map_state(zone).corridors, MapSet.new(["r1", "r2", "r3"]))
      step_until(zone, fn -> length(of_ids(zone, [68_625, 68_626, 68_628])) == 3 end, "the three panels")
      for cid <- [68_625, 68_626] do
        activate(zone, player, cid)
      end

      assert MapSet.size(map_state(zone).panels) == 2
      refute event_active?(zone, 695)
      activate(zone, player, 68_628)
      assert MapSet.size(map_state(zone).panels) == 3
      step_until(zone, fn -> event_active?(zone, 695) and status_of(zone, 695, 4695) == :active end, "the Charging Station", 6_000)
      assert map_state(zone).corridors == MapSet.new([])
      assert script_errors(zone) == []
    end

    test "the grapple receptacle puts the player at the first panel" do
      {zone, player} = adventure_zone()
      to_theta(zone, player)
      move(zone, player, at("theta_out"))
      step_until(zone, fn -> unit(zone, 68_606) != nil end, "the receptacle", 8_000)
      activate(zone, player, 68_606)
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
    test "Security Sentinels come until the panel is charged; one that dies leaves a Battery Pack; a pack is carried to the panel and fills a fifth of it" do
      {zone, player} = adventure_zone(extra: bound([67_932]))
      to_gauntlet(zone, player)
      step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
      call(zone, :on_timer, [:gauntlet, nil])
      step_until(zone, fn -> length(of_ids(zone, [67_932])) >= 2 and length(of_ids(zone, [67_945])) >= 1 end, "two sentinels and a stalker")
      assert status_of(zone, 673, 4638) == :active, "two teams are racing: Stop your Competitors (240 s)"
      [s | _] = of_ids(zone, [67_932])
      damage(zone, s.entity.guid, player, @sturdy)
      step_until(zone, fn -> unit(zone, 67_933) != nil end, "a Battery Pack")
      assert count_of(zone, 695, 4433) == 1 or status_of(zone, 695, 4433) == :succeeded
      activate(zone, player, 67_933)
      assert map_state(zone).carrying[player] == 1
      activate(zone, player, 67_937)
      step_until(zone, fn -> count_of(zone, 695, 4440) == 20 end, "a fifth of the panel")
      refute Map.has_key?(map_state(zone).carrying, player)
      # a panel that is not full does not take the group anywhere
      activate(zone, player, 67_937)
      refute map_state(zone).teleported
      assert script_errors(zone) == []
    end

    test "the panel full: the Charging Station is won, the gauntlet ends, the teleporter takes the group to Sigma, the race is won" do
      {zone, player} = adventure_zone()
      to_gauntlet(zone, player)
      advance(zone, 695, 4433)
      sig(zone, "packs_5", nil)
      step_until(zone, fn -> map_state(zone).charged and not map_state(zone).gauntlet end, "charged", 8_000)
      step_until(zone, fn -> unit(zone, 67_937) != nil end, "the panel")
      activate(zone, player, 67_937)
      step_until(zone, fn -> map_state(zone).teleported end, "teleported")
      assert_action(zone, {:push, :players, _})
      assert status_of(zone, 673, 4638) == :succeeded
      assert status_of(zone, 676, 4367) == :active
    end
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
    [v, g] = for id <- [68_206, 68_207], do: unit(zone, id)
    sig(zone, "canimid_low", %{guid: v.guid, creature: 68_206})
    sig(zone, "canimid_low", %{guid: g.guid, creature: 68_207})
    drain(zone, player, 68_600)
    activate(zone, player, 68_206)
    drain(zone, player, 67_482)
    activate(zone, player, 68_207)
    call(zone, :on_timer, [:dig_done, nil])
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

  defp finish_calidor(zone, player) do
    move(zone, player, at("confront"))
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
  end

  describe "the Trial of Will and the first rival team" do
    test "the intro, the cave, the Evocator, three waves; then Team Alpha waits on the overlook and the Trial of Cunning begins" do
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
end
