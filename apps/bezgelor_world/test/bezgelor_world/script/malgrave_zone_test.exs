defmodule BezgelorWorld.Script.MalgraveZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.MalgraveZoneTest do
  @moduledoc """
  The Malgrave Trail in a real zone: the bosses' encounter scripts with the client oracle on every packet, and the adventure's scripts (the
  intro, the votes, the road and its events, the camp, the ships and the teleporter, the medals, the end).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.ClientUse
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.MalgraveZoneTest.Driver
  alias BezgelorWorld.Scripts.MalgraveTrail, as: Adventure
  alias BezgelorWorld.Scripts.MalgraveTrail.Event

  @sturdy 100_000_000
  @event_ids [28, 29, 33, 34, 35, 36, 37, 38, 40, 41, 45, 46, 47, 48, 50, 51, 53, 54, 55, 56, 77, 79, 82, 101, 102, 103, 104, 219, 220, 234, 239, 513, 514, 515]
  @bosses ~w(gurk murk elemental_horror dreglord obmar stormmother eviscerator)

  defp doc, do: Instances.for_world(1181)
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
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, Keyword.get(opts, :level, 45)}})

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

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp boss_script(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and Module.concat([&1.module]) == Encounter))

  defp state_of(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, boss_script(zone, guid).id})
    state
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

  defp creature_id(boss), do: Enum.find(doc()["encounters"], &(&1["id"] == boss))["creature_id"]["normal"]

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

  describe "the phases and the brothers" do
    test "the Elemental Horror splits at half: three Minor Horrors join it; they go when it dies" do
      id = creature_id("elemental_horror")
      sp = spec(id, abilities: [])
      {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 49)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 2_000)
      assert eventually(fn -> length(creatures_of(zone, 20_585, {0.0, 0.0, 0.0}, 40.0)) >= 3 end, 3_000)
      assert 28_558 in casts(zone) or Enum.any?(actions(zone), &match?({_, {:cast, _, 28_558, _}}, &1))
      health_pct(zone, guid, player, 0)
      assert eventually(fn -> creatures_of(zone, 20_585, {0.0, 0.0, 0.0}, 40.0) == [] end, 3_000)
    end

    test "the Skywing Stormmother: Stormcallers answer her at 60 and 30 percent" do
      id = creature_id("stormmother")
      sp = spec(id, abilities: [])
      {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 59)
      assert eventually(fn -> state_of(zone, guid).phase == 2 end, 2_000)
      assert eventually(fn -> creatures_of(zone, 19_524, {0.0, 0.0, 0.0}, 40.0) != [] end, 3_000)
    end

    test "the Dreglord and Ob'mar have a second rotation in their second phase only" do
      for boss <- ~w(dreglord obmar) do
        s = spec_for(creature_id(boss))
        below = Enum.filter(s.abilities, &(&1.phases == [2]))
        assert [_] = below, boss
        assert hd(below).every_ms < 14_000
      end
    end

    test "Gurk's fall makes Murk mourn and rage (the map script casts Mourning and Confused Rage on the other brother)" do
      zone = start_zone(scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:creature, [20_828, 20_814], Encounter, spec(creature_id("gurk"), abilities: [])}])
      _player = join(zone, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {20_828, {0.0, 0.0, 0.0}, 45}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, 20_828, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      assert guid
      damage(zone, guid, player_guid(), 1)
      Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "gurk"}})
      assert_action(zone, {:cast, {:creature_id, 20_814}, 39_529, :self})
      assert_action(zone, {:apply_aura, {:creature_id, 20_814}, 39_382})
    end
  end

  # -- the adventure's scripts in a zone -----------------------------------------------------------------------

  defp status_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  # nil once the event is over
  defp count_of(zone, event, objective) do
    with %{objective_states: states} <- public_events(zone)[event],
         do: Enum.find_value(states, &if(&1.id == objective, do: &1.count))
  end

  defp map_state(zone), do: script_state(zone, "MalgraveTrail")
  defp caravan(zone), do: map_state(zone).caravan

  defp adventure_zone(difficulty \\ 0, extra \\ []) do
    zone =
      start_zone(
        scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, @event_ids, Event, nil}] ++ extra,
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[53] end, 3_000),
           "event 53 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    zone
  end

  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})
  defp advance(zone, event, objective, amount), do: signal(zone, :advance, {event, objective, amount})

  defp step_until(zone, fun, what, timeout \\ 4_000),
    do: assert(eventually(fn -> fun.() end, timeout), "#{what}: #{inspect(map_state(zone), limit: 8)} #{inspect(script_errors(zone), limit: 3)}")

  # the intro played to its vote
  defp play_intro(zone) do
    step_until(zone, fn -> status_of(zone, 56, 70) == :active end, "talk to Braithwait")
    advance(zone, 56, 70, 1)
    step_until(zone, fn -> status_of(zone, 56, 72) == :active end, "listen")
    advance(zone, 56, 72, 1)
    step_until(zone, fn -> status_of(zone, 56, 69) == :active end, "rally")
    advance(zone, 56, 69, 8)
    advance(zone, 56, 73, 1)
    advance(zone, 56, 74, 1)
    step_until(zone, fn -> status_of(zone, 56, 175) == :active end, "town centre")
    advance(zone, 56, 175, 1)
    step_until(zone, fn -> status_of(zone, 56, 186) == :active end, "load the supplies")
    advance(zone, 56, 186, 15)
    step_until(zone, fn -> status_of(zone, 56, 71) == :active end, "the kurg")
    advance(zone, 56, 71, 1)
    step_until(zone, fn -> map_state(zone).step == :vote and map_state(zone).vote == 2 end, "the first vote")
  end

  # the camp at Greenleaf Ridge catches fire (239): the fires that stand round it
  defp camp_fire(zone) do
    play_intro(zone)
    reach(zone, "greenleaf_ridge")
    signal(zone, "fatigue_60")
    signal(zone, "skip")
    step_until(zone, fn -> map_state(zone).step == :camp_vote end, "camp here?")
    signal(zone, "vote", {20, 1})
    step_until(zone, fn -> map_state(zone).step == :camping end, "camping")
    trigger(zone, "MalgraveTrail", :on_timer, [:camp_fire, nil])

    step_until(
      zone,
      fn -> map_state(zone).step == :camp_fire and public_events(zone)[239] end,
      "the fire"
    )

    anchor = List.to_tuple(adv()["nodes"]["greenleaf_ridge"]["anchor"])

    assert eventually(fn -> creatures_of(zone, 35_786, anchor, 40.0) != [] end, 3_000),
           "fires round the camp"

    step_until(
      zone,
      fn -> status_of(zone, 239, 950) == :active end,
      "the fires are to be put out"
    )

    creatures_of(zone, 35_786, anchor, 40.0)
  end

  # Does the player hold an aura of the spell?
  defp holds?(zone, player, spell),
    do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == spell))

  # The first button of the bar an aura shows in the action bar's place (ClientGameCommand).
  defp press(zone, player, target) do
    Instance.bar_button(zone, player, %{
      set: 0,
      index: 0,
      target: target,
      position: nil,
      client_cast_id: 1_000
    })
  end

  # The player stands 4 m from the unit and looks at it.
  defp face(zone, player, %{entity: %{position: {x, y, z} = at}}) do
    from = {x + 4.0, y, z}

    Instance.player_moved(
      zone,
      player,
      from,
      {BezgelorCore.Telegraph.angle_to(from, at), 0.0, 0.0}
    )
  end

  # go to a destination now and have its event begin
  defp reach(zone, node) do
    signal(zone, "goto_#{node}")
    event = adv()["nodes"][node]["event"]
    step_until(zone, fn -> map_state(zone).node == node and public_events(zone)[event] != nil end, "arrived at #{node}")
    event
  end

  describe "the intro" do
    test "starts 53 and Exodus (56); the survivors and the supplies are there; each step brings its creatures" do
      zone = adventure_zone()
      _player = join(zone, position: {3075.0, -778.0, 2930.0})
      step_until(zone, fn -> public_events(zone)[56] end, "Exodus started")
      assert status_of(zone, 53, 66) == :active
      step_until(zone, fn -> status_of(zone, 56, 70) == :active end, "talk")
      assert status_of(zone, 56, 186) in [nil, :inactive]
      assert creatures_of(zone, 19_918, {3100.97, -777.86, 2896.34}, 50.0) == [], "the supplies come with their step"

      advance(zone, 56, 70, 1)
      advance(zone, 56, 72, 1)
      step_until(zone, fn -> status_of(zone, 56, 69) == :active end, "rally")
      assert eventually(fn -> creatures_of(zone, 34_583, {3100.97, -777.86, 2896.34}, 120.0) != [] end, 3_000), "the pirates of the wrecked ship"
      advance(zone, 56, 69, 8)
      advance(zone, 56, 73, 1)
      advance(zone, 56, 74, 1)
      advance(zone, 56, 175, 1)
      step_until(zone, fn -> status_of(zone, 56, 186) == :active end, "supplies")
      assert eventually(fn -> length(creatures_of(zone, 19_920, {3100.97, -777.86, 2896.34}, 40.0)) == 5 end, 3_000)
    end

    test "each supply loaded is a resource for the road; the first vote follows Exodus" do
      zone = adventure_zone()
      _player = join(zone, position: {3075.0, -778.0, 2930.0})
      before = caravan(zone)
      play_intro(zone)
      c = caravan(zone)
      assert Enum.all?([:food, :water, :feed], fn r -> Map.fetch!(c, r) - Map.fetch!(before, r) >= 29.0 end), inspect(c)
      assert map_state(zone).node == "thirsty_creek"
    end
  end

  describe "the road" do
    test "the vote names Greenleaf Ridge: the caravan walks (a timer), arrives, Braithwait and the kurg appear, the event begins" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "vote", {2, 2})
      step_until(zone, fn -> map_state(zone).step == :travel and map_state(zone).dest == "greenleaf_ridge" end, "walking to Greenleaf Ridge")
      assert is_integer(map_state(zone).arrive_at)
      signal(zone, "arrive")
      step_until(zone, fn -> map_state(zone).step == :event and public_events(zone)[102] end, "arrived")
      anchor = List.to_tuple(adv()["nodes"]["greenleaf_ridge"]["anchor"])
      assert eventually(fn -> creatures_of(zone, 33_173, anchor, 10.0) != [] end, 3_000), "Caravan Master Braithwait"
      assert eventually(fn -> length(creatures_of(zone, 19_195, anchor, 10.0)) == 3 end, 3_000), "three kurg"
      assert_action(zone, {:say, {:creature_id, 33_173}, _})
      assert "greenleaf_ridge" in map_state(zone).visited
    end

    test "the first vote falls on Greenleaf Ridge by default (the easy route of the guide)" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      assert_action(zone, {:public_event, :vote, 53, {2, 2}})
    end

    test "Greenleaf Ridge: thumping pumps water (3.5 each), the stemdragons come, the event ends in a vote (11)" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "vote", {2, 2})
      signal(zone, "arrive")
      step_until(zone, fn -> status_of(zone, 102, 25) == :active end, "talk to Braithwait")
      water = caravan(zone).water
      advance(zone, 102, 25, 1)
      step_until(zone, fn -> status_of(zone, 102, 1528) == :active end, "the well")
      assert eventually(fn -> creatures_of(zone, 20_413, {2468.25, -820.99, 3119.44}, 60.0) != [] end, 3_000), "the stemdragons"
      advance(zone, 102, 1528, 10)
      step_until(zone, fn -> caravan(zone).water - water >= 34.0 end, "35 water pumped")
      # (the 180 s of the well run out by themselves; the event is finished here)
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :vote and map_state(zone).vote == 11 end, "the next vote (Winged Fury Crest, Sunfeather, Dusthaven)")
      assert eventually(fn -> creatures_of(zone, 20_413, {2468.25, -820.99, 3119.44}, 60.0) == [] end, 3_000), "its creatures are removed"
    end

    test "a road event stops the caravan where it is: the creatures come round that place, the event ends and the walk goes on" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "vote", {2, 2})
      step_until(zone, fn -> map_state(zone).step == :travel end, "on the road")
      signal(zone, "road_513")
      step_until(zone, fn -> map_state(zone).step == :road and public_events(zone)[513] end, "Ambushed!")
      step_until(zone, fn -> status_of(zone, 513, 2248) == :active end, "kill the ambushers")
      # the creatures stand within 30 units of a point between Thirsty Creek and Greenleaf Ridge
      dreg = Enum.filter(Instance.creatures_in_range(zone, {3075.88, -777.95, 2929.93}, 80.0, true), &(&1.entity.creature_id in [19_513, 19_517, 19_518, 19_519, 19_520]))
      assert length(dreg) == 8, "eight ambushers"
      {x, _, z} = hd(dreg).entity.position
      # the caravan has only just left Thirsty Creek (3075.9, 2929.9): the ambushers are round that place
      assert abs(x - 3075.88) < 40 and abs(z - 2929.93) < 40, "round the caravan: #{x} #{z}"
      advance(zone, 513, 2248, 8)
      step_until(zone, fn -> map_state(zone).step == :travel end, "the walk goes on")
      assert eventually(fn -> public_events(zone)[513] == nil or map_state(zone).step == :travel end, 2_000)
    end

    test "a road event lost costs what the data says (Ambushed!: three members; Chompacabra Attack!: 15 food and 15 kurg feed)" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "vote", {2, 2})
      step_until(zone, fn -> map_state(zone).step == :travel end, "on the road")
      signal(zone, "road_514")
      step_until(zone, fn -> map_state(zone).step == :road end, "Chompacabra Attack!")
      food = caravan(zone).food
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :travel end, "won: nothing is lost")
      assert caravan(zone).food >= food

      signal(zone, "road_514")
      step_until(zone, fn -> map_state(zone).step == :road end, "again")
      food = caravan(zone).food
      Instance.scripts(zone, {:trigger, event_script(zone, 514).id, :on_timer, [{:deadline, 0}, nil]})
      step_until(zone, fn -> map_state(zone).step == :travel end, "lost")
      assert caravan(zone).food <= food - 14.0
    end

    test "the destinations' events end with their rewards: Braithwait Ranch gathers 25 of food, water and kurg feed" do
      zone = adventure_zone()
      _player = join(zone, position: {2795.0, -758.0, 2516.0})
      play_intro(zone)
      signal(zone, "vote", {2, 1})
      signal(zone, "arrive")
      step_until(zone, fn -> status_of(zone, 101, 20) == :active end, "talk")
      before = caravan(zone)
      advance(zone, 101, 20, 1)
      step_until(zone, fn -> status_of(zone, 101, 243) == :active end, "defend the roan")
      advance(zone, 101, 243, 6)
      advance(zone, 101, 247, 7)
      step_until(zone, fn -> status_of(zone, 101, 2262) == :active end, "the salvage")
      for o <- [2262, 2263, 2264], do: advance(zone, 101, o, 1)
      step_until(zone, fn -> map_state(zone).step == :vote end, "the next vote")
      c = caravan(zone)
      assert c.feed - before.feed >= 24 and c.water - before.water >= 24 and c.food - before.food >= 24
      assert map_state(zone).vote == 7
    end
  end

  describe "a boss whose kill wins its sub-event" do
    @horror 20_584

    # The Elemental Horror is the last step of Seaview Plateau's event (77): killing it credits the step, the event is won and its creatures
    # go. The kill is credited before the horror's death hooks run: it must still be defeated (`encounter.defeated`).
    test "the Elemental Horror: the event is won and its encounter is still defeated" do
      test = self()
      id = "malgrave-defeated-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        id,
        [:bezgelor, :encounter, :defeated],
        fn _event, _m, meta, _ -> send(test, {:encounter_event, :defeated, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)

      zone = adventure_zone(0, [{:creature, [@horror], Encounter, spec_for(@horror)}])
      player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      reach(zone, "seaview")
      step_until(zone, fn -> status_of(zone, 77, 28) == :active end, "the summoning")
      advance(zone, 77, 28, 1)
      step_until(zone, fn -> status_of(zone, 77, 172) == :active end, "the Elemental Horror")

      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @horror, {1446.27, -909.48, 3967.63}, 5.0), do: c.entity.guid end, 3_000)
      assert guid, "the Elemental Horror arrives with the step"

      assert {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)
      step_until(zone, fn -> public_events(zone)[77][:status] == :success end, "the event is won")

      assert_receive {:encounter_event, :defeated, %{creature_id: @horror, name: name}}, 2_000
      assert is_binary(name)

      # the rest of the step's creatures (the Pell) still go
      assert eventually(fn -> creatures_of(zone, 20_706, {1456.27, -909.48, 3966.7}, 40.0) == [] end, 3_000), "its creatures are removed"
    end
  end

  describe "an event nobody can finish" do
    test "is lost after a while (25 minutes; 10 for a road event) so that the caravan goes on, and costs what a lost event costs" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      reach(zone, "braithwait_ranch")
      members = caravan(zone).members
      trigger(zone, "MalgraveTrail", :on_timer, [{:event_timeout, 101}, nil])
      step_until(zone, fn -> map_state(zone).step == :vote and map_state(zone).vote == 7 end, "the road goes on")
      assert caravan(zone).members == members, "Braithwait Ranch's loss is feed, not members"
      assert adv()["event_timeout_ms"] == 1_500_000 and adv()["events"]["513"]["timeout_ms"] == 600_000
    end
  end

  describe "Nelly's Fill-'Em-Up" do
    @hostages [19_735, 19_736]
    @dreg [19_513, 19_518, 19_519]
    @camp {2686.66, -850.61, 3416.15}

    # Every hostage is used as a player does it: only if the client offers it (`ClientUse`), beside the hostage, by its one second cast.
    test "two players free ten hostages, one use each: a freed one leaves for both, and the tenth wins the event and its armed riders" do
      zone = adventure_zone()
      player = join(zone, position: {2709.21, -846.34, 3318.19})
      other = join(zone, position: {2709.21, -846.34, 3318.19}, id: 7_702)
      play_intro(zone)
      assert reach(zone, "nellys") == 48
      step_until(zone, fn -> status_of(zone, 48, 30) == :active end, "speak to Braithwait")
      assert units(zone, @hostages) == [], "the hostages come with their step"

      advance(zone, 48, 30, 1)
      step_until(zone, fn -> status_of(zone, 48, 58) == :active end, "rescue the hostages")

      step_until(
        zone,
        fn -> length(units(zone, @hostages)) == 10 and length(units(zone, @dreg)) == 10 end,
        "ten hostages and ten Dreg"
      )

      for dreg <- units(zone, @dreg),
          do: assert({:ok, :killed, _} = damage(zone, dreg.entity.guid, player, @sturdy))

      hostages = units(zone, @hostages)
      assert length(hostages) == 10

      for {hostage, freed} <- Enum.with_index(hostages, 1) do
        guid = hostage.entity.guid
        {x, y, z} = hostage.entity.position
        user = if rem(freed, 2) == 0, do: other, else: player
        :ok = Instance.update_entity(zone, user, &%{&1 | position: {x + 1.0, y, z}})

        assert ClientUse.offered(zone, user, guid) == :cast,
               "the client offers no use of hostage #{freed} (creature #{hostage.entity.creature_id})"

        ClientUse.use!(zone, user, guid)

        if freed < 10 do
          step_until(zone, fn -> count_of(zone, 48, 58) == freed end, "hostage #{freed} is freed")

          left = for(h <- units(zone, @hostages), do: h.entity.guid)
          assert length(left) == 10 - freed, "a freed hostage leaves for the whole group"
          refute guid in left
        end
      end

      step_until(
        zone,
        fn -> map_state(zone).step == :vote and map_state(zone).vote == 16 end,
        "the event is won: the next vote"
      )

      assert "reinforced" in caravan(zone).buffs
      assert units(zone, @hostages) == []
      assert script_errors(zone) == []
    end

    defp units(zone, ids),
      do:
        zone
        |> Instance.creatures_in_range(@camp, 80.0, true)
        |> Enum.filter(&(&1.entity.creature_id in ids and &1.entity.health > 0))
  end

  defp event_script(zone, id), do: Enum.find(script_list(zone), &(&1.owner == id and &1.name == "Event"))

  describe "the votes between destinations" do
    test "Winged Fury Crest: the teleporter repaired in time is good (vote 12), too late rough (13); the cap leaves members behind and costs the gold medal" do
      zone = adventure_zone()
      _player = join(zone, position: {2266.0, -866.0, 3734.0})
      play_intro(zone)
      reach(zone, "wfc")
      advance(zone, 36, 26, 1)
      step_until(zone, fn -> status_of(zone, 36, 43) == :active end, "search for parts")
      advance(zone, 36, 43, 3)
      step_until(zone, fn -> map_state(zone).step == :vote end, "the teleporter vote")
      assert map_state(zone).vote == 12
      signal(zone, "vote", {12, 2})
      step_until(zone, fn -> map_state(zone).dest == "seaview" end, "off to Seaview Plateau by the teleporter")
      assert caravan(zone).members == 20, "the cap of 20"
      assert caravan(zone).lost["left_behind"] == 10
      step_until(zone, fn -> status_of(zone, 53, 5224) == :failed end, "gold is lost with the members")
      assert status_of(zone, 53, 5223) == :active and status_of(zone, 53, 5222) == :active
    end

    test "a rough teleporter (vote 13): 25 to Rumbling Fields, 15 to Seaview Plateau; silver goes below 20" do
      zone = adventure_zone()
      _player = join(zone, position: {2266.0, -866.0, 3734.0})
      play_intro(zone)
      reach(zone, "wfc")
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :vote end, "the vote")
      # skipping wins the event: the teleporter is good; make it rough by losing the event
      assert map_state(zone).vote == 12

      zone2 = adventure_zone()
      _p2 = join(zone2, position: {2266.0, -866.0, 3734.0})
      play_intro(zone2)
      reach(zone2, "wfc")
      advance(zone2, 36, 26, 1)
      step_until(zone2, fn -> status_of(zone2, 36, 43) == :active end, "search")
      Instance.scripts(zone2, {:trigger, event_script(zone2, 36).id, :on_timer, [{:deadline, 1}, nil]})
      step_until(zone2, fn -> map_state(zone2).step == :vote end, "the vote after a failure")
      assert map_state(zone2).vote == 13
      signal(zone2, "vote", {13, 2})
      step_until(zone2, fn -> map_state(zone2).dest == "seaview" end, "off")
      assert caravan(zone2).members == 15
      step_until(zone2, fn -> status_of(zone2, 53, 5223) == :failed end, "silver is lost below 20")
    end

    test "Area 77: the thief found halves the Protostar price (vote 9, 10 of each); the ship event, then Seaview Plateau" do
      zone = adventure_zone()
      _player = join(zone, position: {1644.0, -820.0, 2808.0})
      play_intro(zone)
      reach(zone, "area77")
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :vote end, "the vote")
      assert map_state(zone).vote == 9
      signal(zone, "food_30")
      before = caravan(zone)
      signal(zone, "vote", {9, 2})
      step_until(zone, fn -> map_state(zone).step == :boarding and public_events(zone)[45] end, "the Protostar ship")
      assert before.food - caravan(zone).food >= 9.0
      assert before.water - caravan(zone).water >= 9.0
      assert eventually(fn -> creatures_of(zone, 35_822, {1731.54, -788.97, 2520.37}, 10.0) != [] end, 3_000), "the ship"
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).node == "seaview" and public_events(zone)[77] end, "on Seaview Plateau")
    end

    test "Area 77 without the thief: 25 of each (vote 22); a caravan that cannot pay is offered no ship (vote 55)" do
      for {food, vote} <- [{0, 55}, {30, 22}] do
        zone = adventure_zone()
        _player = join(zone, position: {1644.0, -820.0, 2808.0})
        play_intro(zone)
        reach(zone, "area77")
        for {r, n} <- [{"food", food}, {"water", 30}, {"feed", 30}] do
          signal(zone, "#{r}_-200")
          signal(zone, "#{r}_#{n}")
        end

        advance(zone, 35, 22, 1)
        step_until(zone, fn -> status_of(zone, 35, 42) == :active end, "find the thief")
        Instance.scripts(zone, {:trigger, event_script(zone, 35).id, :on_timer, [{:deadline, 1}, nil]})
        step_until(zone, fn -> map_state(zone).step == :vote end, "the vote")
        assert map_state(zone).vote == vote
      end

      assert "seaview" not in adv()["votes"]["55"]["options"]
    end

    test "Sunstorm Village: the clan vote (23) picks the variant: Sunstorm kills Bonebreakers (65), Bonebreaker kills Sunstorm (50)" do
      for {winner, objective, other} <- [{0, 65, 50}, {1, 50, 65}] do
        zone = adventure_zone()
        _player = join(zone, position: {302.0, -953.0, 3106.0})
        play_intro(zone)
        signal(zone, "goto_sunstorm")
        step_until(zone, fn -> map_state(zone).step == :pre_vote and map_state(zone).vote == 23 end, "which faction")
        assert public_events(zone)[41] == nil
        signal(zone, "vote", {23, winner})
        step_until(zone, fn -> map_state(zone).step == :event and public_events(zone)[41] end, "the event")
        advance(zone, 41, 19, 1)
        step_until(zone, fn -> status_of(zone, 41, objective) == :active end, "objective #{objective}")
        assert status_of(zone, 41, other) in [nil, :inactive]
      end
    end
  end

  describe "the camp" do
    test "fatigue offers a camp (vote 20); camping lets it fall, fires may break out; breaking camp (21) goes on to the next vote" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      reach(zone, "greenleaf_ridge")
      signal(zone, "fatigue_60")
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :camp_vote and map_state(zone).vote == 20 end, "camp here?")
      signal(zone, "vote", {20, 1})
      step_until(zone, fn -> map_state(zone).step == :camping end, "camping")
      before = caravan(zone).fatigue
      for _ <- 1..3, do: trigger(zone, "MalgraveTrail", :on_timer, [:tick, nil])
      step_until(zone, fn -> caravan(zone).fatigue < before end, "rested")
      trigger(zone, "MalgraveTrail", :on_timer, [:break_offer, nil])
      step_until(zone, fn -> map_state(zone).step == :break_vote and map_state(zone).vote == 21 end, "break camp?")
      signal(zone, "vote", {21, 1})
      step_until(zone, fn -> map_state(zone).step == :vote and map_state(zone).vote == 11 end, "the road goes on")
    end

    test "a camp fire is an event round the camp (Extinguish Fire, 239), and the camp goes on after it" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      _fires = camp_fire(zone)
      advance(zone, 239, 950, 6)
      step_until(zone, fn -> map_state(zone).step == :camping end, "back to camping")
    end

    test "the fires are put out with the Fire Extinguisher (39073), from the bar of the one that is picked up in the camp" do
      zone = adventure_zone()
      player = join(zone, position: {2468.0, -821.0, 3119.0})
      [fire | _] = camp_fire(zone)
      assert count_of(zone, 239, 950) == 0

      # Creature2 20211: its activate spell 28390 shows the bar with the extinguisher's spell (set 171).
      [%{entity: %{guid: extinguisher, position: at}} | _] =
        creatures_of(zone, 20_211, fire.entity.position, 40.0)

      Instance.player_moved(zone, player, at, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, player, extinguisher, :cast, 6)

      assert eventually(fn -> holds?(zone, player, 28_390) end, 6_000),
             "the extinguisher was not picked up"

      face(zone, player, fire)

      assert press(zone, player, fire.entity.guid) == :cast,
             "the extinguisher's bar has no first button"

      assert eventually(fn -> count_of(zone, 239, 950) >= 1 end, 8_000),
             "the fire in the cone did not count"
    end

    test "the same spell beside the step on the tracker puts a fire out too" do
      zone = adventure_zone()
      player = join(zone, position: {2468.0, -821.0, 3119.0})
      [fire | _] = camp_fire(zone)
      face(zone, player, fire)

      Instance.cast_objective_ability(zone, player, %{
        spell4_id: 39_073,
        target_id: fire.entity.guid,
        client_cast_id: 7,
        ground_position: fire.entity.position,
        confirm_cast: true
      })

      assert eventually(fn -> count_of(zone, 239, 950) >= 1 end, 8_000),
             "the fire in the cone did not count"
    end
  end

  describe "the fires in the camp" do
    test "one player puts out all six, the big one among them, and the caravan loses nobody" do
      zone = adventure_zone()
      player = join(zone, position: {2468.0, -821.0, 3119.0})
      small = camp_fire(zone)
      anchor = List.to_tuple(adv()["nodes"]["greenleaf_ridge"]["anchor"])
      big = creatures_of(zone, 20_149, anchor, 40.0)
      assert {length(small), length(big)} == {5, 1}
      members = caravan(zone).members

      # The step asks for as many as stand there: with one that does not count it could not be won. The big one first,
      # by itself, since a cone may reach more than one.
      for round <- 1..3, {fire, n} <- Enum.with_index(big ++ small, 1), burning?(zone) do
        before = count_of(zone, 239, 950)
        face(zone, player, fire)

        Instance.cast_objective_ability(zone, player, %{
          spell4_id: 39_073,
          target_id: fire.entity.guid,
          client_cast_id: round * 10 + n,
          ground_position: fire.entity.position,
          confirm_cast: true
        })

        eventually(fn -> not burning?(zone) or count_of(zone, 239, 950) > before end, 2_500)
      end

      refute burning?(zone), "#{inspect(count_of(zone, 239, 950))} of the six fires counted"
      step_until(zone, fn -> map_state(zone).step == :camping end, "back to camping")
      assert caravan(zone).members == members, "the fire was lost, not put out"
    end

    defp burning?(zone), do: status_of(zone, 239, 950) == :active
  end

  describe "Clunk's Scrap-O-Teria" do
    test "one player takes the crates and mines one by one, sets them with Place Defenses, and has won the step (47)" do
      zone = adventure_zone()
      player = join(zone, position: {1161.0, -971.0, 4122.0})
      play_intro(zone)
      reach(zone, "clunks")
      step_until(zone, fn -> status_of(zone, 40, 29) == :active end, "talk to Braithwait")
      advance(zone, 40, 29, 1)
      step_until(zone, fn -> status_of(zone, 40, 47) == :active end, "place the defenses")

      units = fn ->
        for id <- [19_863, 19_864],
            c <- creatures_of(zone, id, {1161.0, -971.0, 4122.0}, 60.0),
            do: c
      end

      assert eventually(fn -> length(units.()) == 7 end, 3_000),
             "three crates and four mines: #{length(units.())}"

      units.()
      |> Enum.take(6)
      |> Enum.with_index(1)
      |> Enum.each(fn {%{entity: %{guid: unit, position: at, creature_id: id}}, n} ->
        carrying = if id == 19_863, do: 28_167, else: 28_168
        Instance.player_moved(zone, player, at, {0.0, 0.0, 0.0})
        Instance.activate_unit(zone, player, unit, :cast, n)

        assert eventually(fn -> holds?(zone, player, carrying) end, 6_000),
               "unit #{n} (#{id}) was not picked up"

        # The client offers the next one only to a player who carries nothing (prerequisite 6333).
        assert press(zone, player, 0) == :cast, "no button to set unit #{n} (#{id})"

        assert eventually(fn -> not holds?(zone, player, carrying) end, 6_000),
               "unit #{n} (#{id}) was not set"

        assert eventually(fn -> count_of(zone, 40, 47) == n end, 2_000),
               "unit #{n} (#{id}) did not count: #{inspect(count_of(zone, 40, 47))}"
      end)

      # Its own clock wins the step after 120 s; this is well before.
      assert status_of(zone, 40, 47) == :succeeded, "six are set and the step is not won"
    end
  end

  describe "the caravan on the road" do
    test "hunger kills a member every 45 s; a resource running low is said once" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "vote", {2, 2})
      step_until(zone, fn -> map_state(zone).step == :travel end, "on the road")
      signal(zone, "food_-200")
      for _ <- 1..5, do: trigger(zone, "MalgraveTrail", :on_timer, [:tick, nil])
      step_until(zone, fn -> caravan(zone).members == 29 end, "a member died of hunger")
      assert caravan(zone).lost["hunger"] == 1
      step_until(zone, fn -> status_of(zone, 53, 5224) == :failed end, "gold is lost")
      assert_action(zone, {:say, {:creature_id, 33_173}, "We are running low on food!"})
    end

    test "no member left loses the adventure (53 fails, the match ends)" do
      zone = adventure_zone()
      _player = join(zone, position: {2468.0, -821.0, 3119.0})
      play_intro(zone)
      signal(zone, "lose_100")
      step_until(zone, fn -> map_state(zone).step == :lost end, "lost")
      assert caravan(zone).members == 0
      assert_action(zone, {:public_event, :complete, 53, :failure})
    end

    test "a death is counted but costs no medal (the medal is the caravan's)" do
      zone = adventure_zone()
      join(zone, position: {2468.0, -821.0, 3119.0}, health: 50)
      play_intro(zone)
      signal(zone, :hurt, {5_000, nil})
      step_until(zone, fn -> map_state(zone).deaths == 1 end, "the death is counted")
      assert status_of(zone, 53, 5224) == :active
    end
  end

  describe "the end" do
    test "the Soldier trail to Uboshwa and the Marauder ship to Fort Westwatch win the adventure with all three medals" do
      zone = adventure_zone()
      player = join(zone, position: {1619.0, -970.0, 4151.0})
      play_intro(zone)
      event = reach(zone, "uboshwa")
      assert event == 54
      step_until(zone, fn -> status_of(zone, 54, 34) == :active end, "talk")
      advance(zone, 54, 34, 1)
      step_until(zone, fn -> status_of(zone, 54, 67) == :active end, "the marauders and the Bash Brothers")
      assert eventually(fn -> creatures_of(zone, 20_828, {1606.0, -977.0, 4198.0}, 80.0) != [] end, 3_000), "Gurk"
      assert eventually(fn -> creatures_of(zone, 20_814, {1606.0, -977.0, 4198.0}, 80.0) != [] end, 3_000), "Murk"
      advance(zone, 54, 67, 12)
      step_until(zone, fn -> map_state(zone).step == :boarding and public_events(zone)[47] end, "the Marauder ship")
      Instance.player_moved(zone, player, {1553.7, -971.2, 4266.2}, {0.0, 0.0, 0.0})
      step_until(zone, fn -> map_state(zone).complete end, "the adventure is won", 8_000)
      assert map_state(zone).step == :won
      assert status_of(zone, 53, 66) == :succeeded
      for o <- [5222, 5223, 5224], do: assert(status_of(zone, 53, o) == :succeeded, "medal objective #{o}")
    end

    test "the other last stops walk to the fort (no ship): Clunk's, then Fort Westwatch" do
      zone = adventure_zone()
      _player = join(zone, position: {1161.0, -971.0, 4122.0})
      play_intro(zone)
      reach(zone, "clunks")
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :travel and map_state(zone).dest == "fort" end, "the last leg")
      signal(zone, "arrive")
      step_until(zone, fn -> map_state(zone).complete end, "home")
    end

    test "a veteran caravan meets veteran creatures: the level is 50" do
      zone = adventure_zone(1)
      _player = join(zone, position: {3075.0, -778.0, 2930.0})
      step_until(zone, fn -> status_of(zone, 56, 70) == :active end, "Exodus")
      advance(zone, 56, 70, 1)
      advance(zone, 56, 72, 1)
      step_until(zone, fn -> status_of(zone, 56, 69) == :active end, "rally")
      pirates = eventually(fn -> creatures_of(zone, 34_583, {3100.97, -777.86, 2896.34}, 120.0) end, 3_000)
      assert pirates != [] and hd(pirates).entity.level == 50
    end
  end

  test "the defaults the flow relies on exist in the tables: the votes and their options, the camp votes, the clan vote and the medal objectives" do
    for v <- Enum.to_list(2..23) ++ [55], do: assert(%{options: [_ | _]} = BezgelorData.PublicEvents.vote(v), "vote #{v}")
    for {id, vote} <- adv()["votes"], do: assert(length(BezgelorData.PublicEvents.vote(String.to_integer(id)).options) == length(vote["options"]), "vote #{id}")
    template = BezgelorData.PublicEvents.template(53)
    for {_, o} <- adv()["medal_objectives"], do: assert(o in Enum.map(template.objectives, & &1.id))
    assert adv()["main_objective"] in Enum.map(template.objectives, & &1.id)
  end
end
