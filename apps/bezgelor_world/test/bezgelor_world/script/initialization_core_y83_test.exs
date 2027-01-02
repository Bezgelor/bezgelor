defmodule BezgelorWorld.Script.InitializationCoreY83Test do
  @moduledoc """
  The Initialization Core Y-83 (world 3040): the data (the Operants, the units and every trash kit labelled and
  bound; Level 1 facts: entrances, the weekly lockout, event 595) and the scripts in a real raid instance with the
  client oracle on every packet (`BezgelorWorld.ScriptCase`). Long timers are fired through `fire/5` (the hook the
  timer would call); spells, targets and thresholds are the JSON's and the modules'.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.InitializationCoreY83, as: Raid
  alias BezgelorWorld.Scripts.InitializationCoreY83.{Controller, Operants}

  @world 3040
  @sturdy 100_000_000

  @operant 50_472
  @controller 50_979
  @buster 50_425
  @breaker 61_597
  @panel 68_824
  @door 66_047
  @incinerator 65_932
  @freebot 68_859

  @north {1268.16, -800.51, 830.32}
  @west {1227.63, -800.51, 900.47}
  @east {1308.60, -800.51, 900.56}
  @centre {1268.0, -800.5, 876.0}
  @start_at {1269.3, -762.69, 1372.2}

  defp doc, do: Instances.for_world(@world)
  defp labelled?(provenance), do: provenance in ~w(derived reference guess)

  # -- the data --------------------------------------------------------------------------------

  describe "the data" do
    test "the Operants and the units run their modules; every script, phase and ability is labelled" do
      for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ Enum.filter(doc()["trash"], & &1["script"]) do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} provenance"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""

        for id <- Map.values(e["creature_id"]) do
          assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} (#{e["id"]}) bound once"
          assert module == Encounter or String.starts_with?(inspect(module), "BezgelorWorld.Scripts.InitializationCoreY83")
        end

        for p <- e["script"]["encounter"]["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")
        phase_ids = Enum.map(e["script"]["encounter"]["phases"], & &1["id"])

        for a <- e["script"]["encounter"]["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} #{a["name"]}"
          for ph <- a["phases"] || [], do: assert(ph in phase_ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end

      assert [{Operants, _}] = Registry.lookup(:creature, @operant)
      assert [{Controller, _}] = Registry.lookup(:creature, @controller)
      assert [{Raid, nil}] = Registry.lookup(:map, @world)
    end

    test "every spell a script casts exists in the client data" do
      spells =
        for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"], e["script"], a <- e["script"]["encounter"]["abilities"], a["spell4_id"], do: a["spell4_id"]

      # the spells the modules cast or watch: Radiation Bath, the removal field, Expulsion, Transmission, the Fallout casts,
      # System Reboot, Compromised Circuitry, the coating, Digitize, Strain Injection's proxy
      module_spells = [71_164, 71_188, 71_355, 71_356, 75_194, 75_195, 80_412, 48_735, 79_895, 48_699, 71_280, 75_561, 79_872]

      for id <- Enum.uniq(spells ++ module_spells), do: assert({:ok, _} = BezgelorData.Store.get(:spells, id), "Spell4 #{id}")
    end

    test "the creatures and the telegraph rows the scripts use exist" do
      for id <- [@operant, @controller, @buster, @breaker, @panel, @door, @incinerator, @freebot, 69_130, 69_224, 69_776, 16_623, 65_752, 70_314, 70_392] do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "Creature2 #{id}"
      end

      rows = [5_697, 11_577, 11_583, 11_584, 11_585, 15_460] ++ Enum.concat([[15_461, 15_463, 15_465], [15_466, 15_467, 15_468], [15_469, 15_470, 15_471], [15_472, 15_473, 15_474], [15_475, 15_476, 15_477]])
      for id <- rows, do: assert({:ok, _} = BezgelorData.Store.get(:telegraph_damage, id), "TelegraphDamage #{id}")
    end

    test "Level 1: the Defile's portal, the start, the exit panel, a weekly raid lockout the Operants' kill saves" do
      assert {:ok, %{direction: :enter, world_id: @world}} = BezgelorWorld.Instances.portal(70_314)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(70_392)
      assert %{position: {x, y, z}, world_location_id: 45_914} = Instances.start(doc())
      assert_in_delta x, 1269.3, 0.1
      assert_in_delta y, -762.69, 0.1
      assert_in_delta z, 1372.2, 0.1
      assert %{world_id: 1061} = Instances.open_world_entrance(doc())
      assert Instances.lockout_period(doc()) == :weekly
      assert Instances.max_players(doc()) == 20
      assert BezgelorWorld.Instances.Rules.kind(@world) == :raid
      assert Instances.encounter_creatures(doc())[@operant] == "prime_evolutionary_operants"
      assert %{tier: :raid_boss} = BezgelorWorld.Loot.Profile.for_creature(@operant, 50)
      assert [%{"creature_id" => @door, "position" => [_, _, _]}] = doc()["doors"]
    end

    test "event 595: the way in, then the Operants; Immortal and the hard mode are bonus objectives; credit and the end" do
      d = Definitions.get(595)
      assert d.scope == :instance
      assert d.sequence == [[4633, 2681], [2682], [2683]]
      for o <- [2684, 4636, 4637], do: assert(o in d.bonus, "#{o} is a bonus objective")
      assert %{kill: [@freebot]} = d.credit[4633]
      assert 2683 in d.no_complete
    end

    test "the objectives are read from the data (the scripts keep no objective id in code)" do
      assert Raid.objectives() == %{kill: 2683, immortal: 2684, hard_mode: 4636, freebots: 4633, panels: 2681, door: 2682}
    end

    test "the Operants' tuning holds for both keys of the raid's one difficulty; health is the original game's" do
      boss = hd(doc()["encounters"])
      t = boss["script"]["encounter"]["tuning"]
      assert t["normal"] == t["veteran"]
      assert t["normal"]["health"] == 14_963_560 and t["normal"]["damage_scale"] == 1.0
    end
  end

  # -- pure rules -----------------------------------------------------------------------------------

  describe "the pure rules" do
    test "the compromise travels north, west, east; the places of the Operants" do
      assert Controller.side_of(@north) == :north
      assert Controller.side_of(@west) == :west
      assert Controller.side_of(@east) == :east
    end

    test "Nanostrain Infusion grows the Operant's damage by 3 % a stack, 1.5 times in the burn" do
      assert_in_delta Operants.damage_scale(0.1, 0, false), 0.1, 1.0e-9
      assert_in_delta Operants.damage_scale(0.1, 10, false), 0.13, 1.0e-9
      assert_in_delta Operants.damage_scale(0.1, 10, true), 0.195, 1.0e-9
      assert Operants.nano_max() == 15
    end

    test "the maze: the first Transmission has two rings, the others five; the rings turn the other way by turns" do
      assert length(Controller.rings(1)) == 2
      assert length(Controller.rings(2)) == 5
      assert length(Controller.rings(6)) == 5
      assert Controller.ring_yaw(0.0, 0, 1_000) > 0.0
      assert Controller.ring_yaw(0.0, 1, 1_000) < 0.0
      assert_in_delta Controller.ring_yaw(0.0, 0, 4_000), 60.0 * :math.pi() / 180, 1.0e-9
    end

    test "inside the maze: the centre circle, a cone of a ring, and the gaps between" do
      {cx, y, cz} = @west
      yaw = 0.0
      # the middle circle (r4.2)
      assert Controller.in_maze?(2, @west, yaw, 0, {cx + 1.0, y, cz + 1.0})
      # far outside every ring (50 m)
      refute Controller.in_maze?(2, @west, yaw, 0, {cx + 50.0, y, cz})
      # somewhere in the rings there are cones and gaps: a sweep of one ring (r 6-10) at r8 hits and misses
      sweep = for deg <- 0..359, p = {cx + 8.0 * :math.cos(deg * :math.pi() / 180), y, cz + 8.0 * :math.sin(deg * :math.pi() / 180)}, do: Controller.in_maze?(1, @west, yaw, 0, p)
      hits = Enum.count(sweep, & &1)
      assert hits > 60 and hits < 200, "three 40-degree cones cover about a third of the ring: #{hits}"
    end

    test "the bath: the circle and the cones" do
      {x, y, z} = @centre
      assert Controller.in_bath?(@centre, {x + 1.0, y, z}) == :circle
      assert Controller.in_bath?(@centre, {x + 40.0, y, z}) == nil
      cones = for deg <- 0..359, p = {x + 10.0 * :math.cos(deg * :math.pi() / 180), y, z + 10.0 * :math.sin(deg * :math.pi() / 180)}, Controller.in_bath?(@centre, p) == :cone, do: deg
      assert length(cones) > 60, "three 45-degree cones at 6-15 m: #{length(cones)}"
    end
  end

  # -- the raid instance ---------------------------------------------------------------------------

  defp raid_zone(opts \\ []) do
    scripts =
      for b <- Registry.all(), b.type in [:creature, :map], b.type == :creature or b.id == @world do
        {b.type, [b.id], b.module, b.args}
      end

    zone =
      start_zone(
        world_id: @world,
        instance_id: 730_000 + System.unique_integer([:positive]),
        instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: Keyword.get(opts, :defeated, [])},
        scripts: scripts
      )

    assert eventually(fn -> public_events(zone)[595] end, 5_000), "event 595 did not start: #{inspect(script_errors(zone), limit: 4)}"
    zone
  end

  defp join(zone, position, id \\ 7_701) do
    guid = enter(zone, connection(), position: position, id: id, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  defp unit(zone, creature_id, at, range \\ 10.0) do
    eventually(
      fn ->
        case creatures_of(zone, creature_id, at, range) |> Enum.filter(&(&1.ai.state != :dead)) do
          [c | _] -> c.entity.guid
          _ -> nil
        end
      end,
      3_000
    )
  end

  defp script_id(zone, module, owner), do: Enum.find_value(script_list(zone), &if(&1.module == module and &1.owner == owner, do: &1.id))

  defp sstate(zone, module, owner) do
    {:ok, s} = Instance.scripts(zone, {:state, script_id(zone, module, owner)})
    s
  end

  defp fire(zone, module, owner, hook, args), do: Instance.scripts(zone, {:trigger, script_id(zone, module, owner), hook, args})
  defp map_state(zone), do: sstate(zone, Raid, nil)
  defp hold(zone, module, owner), do: hold_timers(zone, script_id(zone, module, owner))

  defp controller(zone), do: unit(zone, @controller, @centre, 5.0)

  defp pct_of(zone, guid) do
    e = Instance.get_creature(zone, guid).entity
    e.health * 100 / e.max_health
  end

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp alive?(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health > 0
  end

  defp status_of(zone, objective) do
    case public_events(zone)[595] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp position_of(zone, guid), do: Instance.get_entity(zone, guid) |> elem(1) |> Map.get(:position)
  defp casts(zone), do: for({_, {:cast, _, spell, _}} <- actions(zone), do: spell)

  # Every packet was one the client accepts: until none came for 0.1 s, or for 5 s where a fight never falls silent.
  defp drain_packets(until \\ System.monotonic_time(:millisecond) + 5_000) do
    receive do
      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        drain_packets(until)

      {:connection_message, _} ->
        drain_packets(until)
    after
      if(System.monotonic_time(:millisecond) < until, do: 100, else: 0) -> :ok
    end
  end

  describe "the raid instance" do
    test "spawns the three Operants (tuned), the controller, the links, the panels, the trash and the door; the exit stands at the start" do
      zone = raid_zone()
      north = unit(zone, @operant, @north)
      west = unit(zone, @operant, @west)
      east = unit(zone, @operant, @east)
      assert north && west && east

      tuned = hd(doc()["encounters"])["script"]["encounter"]["tuning"]["normal"]["health"]
      assert Instance.get_creature(zone, north).entity.max_health == tuned
      assert controller(zone)
      assert length(creatures_of(zone, @breaker, @centre, 100.0)) == 3, "a link for each Operant"
      assert length(creatures_of(zone, @panel, {1268.5, -756.0, 1190.0}, 120.0)) == 6, "six Control Panels"
      assert creatures_of(zone, @freebot, {1268.5, -763.0, 1290.0}, 12.0) != [], "a Freebot pack"
      assert eventually(fn -> creatures_of(zone, @door, {1268.54, -765.11, 1059.08}, 5.0) != [] end, 3_000), "the Quarantine Door"
      assert eventually(fn -> creatures_of(zone, 70_392, @start_at, 20.0) != [] end, 3_000), "the exit panel"
      assert script_errors(zone) == []
      drain_packets()
    end

    test "the panels and the door: six panels unlock the door, the door opens the way to the Operants" do
      zone = raid_zone()
      player = join(zone, {1268.5, -756.0, 1190.0})
      view = %{guid: player, name: "Scripted"}
      door = %{creature_id: @door}

      # a locked door says so
      fire(zone, Raid, nil, :on_activate, [view, door, :interact])
      refute map_state(zone).door_open

      panels = creatures_of(zone, @panel, {1268.5, -756.0, 1190.0}, 120.0)
      assert length(panels) == 6

      for c <- panels do
        fire(zone, Raid, nil, :on_activate, [view, %{creature_id: @panel, guid: c.entity.guid}, :interact])
        # (a second activation of the same panel changes nothing)
        fire(zone, Raid, nil, :on_activate, [view, %{creature_id: @panel, guid: c.entity.guid}, :interact])
      end

      assert MapSet.size(map_state(zone).panels) == 6

      fire(zone, Raid, nil, :on_activate, [view, door, :interact])
      assert map_state(zone).door_open
      drain_packets()
    end

    test "a saved instance has its way in and its Operants' objectives done and its door open" do
      zone = raid_zone(defeated: ["prime_evolutionary_operants"])
      assert eventually(fn -> status_of(zone, 2683) == :succeeded end, 3_000), "the objectives in the event's order"
      assert map_state(zone).door_open
      assert creatures_of(zone, @operant, @centre, 200.0) == [], "the Operants are not spawned again"
      drain_packets()
    end
  end

  # pull the three Operants with one tick of damage on the north one; returns {zone, player, ids}
  defp pulled(opts \\ []) do
    zone = raid_zone(opts)
    player = join(zone, Keyword.get(opts, :at, {1268.2, -800.5, 845.0}))
    ops = %{north: unit(zone, @operant, @north), west: unit(zone, @operant, @west), east: unit(zone, @operant, @east)}
    ctrl = controller(zone)
    for {_, g} <- ops, do: hold(zone, Operants, g)
    hold(zone, Controller, ctrl)
    # (the three stand 80 m apart and see the raid at 120 m: all of them are in the fight)
    for g <- [ops.north, ops.west, ops.east], do: {:ok, :damaged, _} = damage(zone, g, player, 10)
    assert eventually(fn -> sstate(zone, Controller, ctrl).fight != nil end, 3_000), "the fight begins: #{inspect(script_errors(zone), limit: 3)}"
    for g <- [ops.north, ops.west, ops.east], do: assert(eventually(fn -> sstate(zone, Operants, g).phase != nil end, 3_000), "#{g} is engaged")
    {zone, player, Map.put(ops, :controller, ctrl)}
  end

  defp fight(zone, ctrl), do: sstate(zone, Controller, ctrl).fight

  # Turned toward `at`, as a cast aimed there leaves it.
  defp face(zone, guid, at) do
    :ok =
      Instance.update_creature(zone, guid, fn c ->
        put_in(c, [:entity, Access.key(:rotation)], {BezgelorCore.Telegraph.angle_to(c.entity.position, at), 0.0, 0.0})
      end)
  end

  defp health_of(zone, guid), do: Instance.get_entity(zone, guid) |> elem(1) |> Map.get(:health)

  describe "the Operants" do
    test "the pull: the north Operant is compromised; it takes a quarter more damage, from a player's hit and no more" do
      {zone, player, ops} = pulled()
      assert fight(zone, ops.controller).compromised == ops.north
      assert eventually(fn -> sstate(zone, Operants, ops.north).compromised end, 3_000)
      refute sstate(zone, Operants, ops.west).compromised

      before = Instance.get_creature(zone, ops.north).entity.health
      {:ok, :damaged, _} = damage(zone, ops.north, player, 400_000)
      assert eventually(fn -> before - Instance.get_creature(zone, ops.north).entity.health >= 500_000 end, 3_000), "a quarter more"
      Process.sleep(300)
      lost = before - Instance.get_creature(zone, ops.north).entity.health
      assert lost == 500_000, "the extra hit is not extended in turn: #{lost}"

      before_w = Instance.get_creature(zone, ops.west).entity.health
      {:ok, :damaged, _} = damage(zone, ops.west, player, 400_000)
      assert before_w - Instance.get_creature(zone, ops.west).entity.health == 400_000, "the others take what is dealt"
      drain_packets()
    end

    test "at 60 % the compromised Operant transmits: the raid is pulled in, it can't be hurt, the maze burns the cones, Expulsion hits whoever is within 40 m" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_mechanic])
      {zone, player, ops} = pulled()
      far = join(zone, {1268.0, -800.5, 700.0}, 7_702)
      health_pct(zone, ops.north, player, 59)
      assert eventually(fn -> fight(zone, ops.controller).maze != nil end, 3_000), "Transmission 1"
      m = fight(zone, ops.controller).maze
      assert m.n == 1 and m.unit == ops.north
      assert eventually(fn -> Map.get(Instance.get_creature(zone, ops.north), :script_flags, %{})[:invulnerable] end, 3_000), "the transmitting Operant can't be hurt"
      assert {:error, :invulnerable} = damage(zone, ops.north, player, 10)
      assert_action(zone, {:yell, :self, "ENGAGING TECHNOPHAGE TRASMISSION"})
      assert eventually(fn -> sstate(zone, Operants, ops.north).maze != nil end, 2_000), "the Operant tells the simulator"

      # the pull: the player stands 2.5 m from the Operant
      {px, _, pz} = position_of(zone, player)
      {nx, _, nz} = m.centre
      assert_in_delta :math.sqrt((px - nx) * (px - nx) + (pz - nz) * (pz - nz)), 2.5, 0.6

      # a cone of the rings burns: put the far player in one and fire a tick
      cone =
        Enum.find(for(r <- [8.0, 21.5], deg <- 0..359, do: {nx + r * :math.cos(deg * :math.pi() / 180), -800.5, nz + r * :math.sin(deg * :math.pi() / 180)}), &Controller.in_maze?(1, m.centre, m.yaw, 0, &1))

      assert cone
      Instance.player_moved(zone, far, cone, {0.0, 0.0, 0.0})
      Process.sleep(100)
      before = health_of(zone, far)
      fire(zone, Controller, ops.controller, :on_timer, [:maze, nil])
      assert eventually(fn -> health_of(zone, far) < before end, 3_000), "a tick in a cone"

      # 60 m away: outside Expulsion's 40 m, inside nothing
      Instance.player_moved(zone, far, {nx + 60.0, -800.5, nz}, {0.0, 0.0, 0.0})
      Process.sleep(100)
      # (whole again: the tick above took 5 %, and out of combat a player gets health back between two readings)
      :ok = Instance.update_entity(zone, far, &%{&1 | health: &1.max_health})
      before_far = health_of(zone, far)
      before_near = health_of(zone, player)
      for _ <- 1..3, do: fire(zone, Operants, ops.west, :on_timer, [:nano, nil])
      assert sstate(zone, Operants, ops.west).stacks == 3
      fire(zone, Controller, ops.controller, :on_timer, [:maze_end, nil])
      assert eventually(fn -> fight(zone, ops.controller).maze == nil end, 3_000)
      assert eventually(fn -> sstate(zone, Operants, ops.west).stacks == 0 end, 3_000), "Nanostrain Infusion is removed after the Transmission"
      assert eventually(fn -> health_of(zone, player) < before_near end, 3_000), "Expulsion hit the player within 40 m"
      assert health_of(zone, far) == before_far, "and not the one outside"
      assert_receive {:event, :encounter_mechanic, %{mechanic: "expulsion"}}, 3_000

      # the compromise moves on: west
      f = fight(zone, ops.controller)
      assert f.compromised == ops.west and f.transmissions == 1 and f.goal == 60
      assert eventually(fn -> sstate(zone, Operants, ops.west).compromised end, 3_000)
      assert eventually(fn -> not sstate(zone, Operants, ops.north).compromised end, 3_000)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, ops.north), :script_flags, %{})[:invulnerable] end, 3_000), "the Operant can be hurt again"
      drain_packets()
    end

    test "the compromise goes north, west, east at 60 %, then again at 20 %; at the last 20 % the burn begins instead of a Transmission" do
      {zone, player, ops} = pulled()
      order = [ops.north, ops.west, ops.east]

      # 60 %: north (compromised) -> west -> east -> north
      for {unit, next} <- Enum.zip(order, [ops.west, ops.east, ops.north]) do
        health_pct(zone, unit, player, 59)
        assert eventually(fn -> fight(zone, ops.controller).maze != nil end, 3_000), "a Transmission by #{unit}"
        fire(zone, Controller, ops.controller, :on_timer, [:maze_end, nil])
        assert eventually(fn -> fight(zone, ops.controller).compromised == next end, 3_000), "the compromise goes to #{next}"
      end

      f = fight(zone, ops.controller)
      assert f.transmissions == 3 and f.goal == 20 and f.compromised == ops.north, "all at 60 %: north again, now to 20"

      # 20 %: north -> west -> east, and east's 20 % is the burn
      for {unit, next} <- Enum.zip([ops.north, ops.west], [ops.west, ops.east]) do
        health_pct(zone, unit, player, 19)
        assert eventually(fn -> fight(zone, ops.controller).maze != nil end, 3_000), "a Transmission by #{unit} at 20 %"
        fire(zone, Controller, ops.controller, :on_timer, [:maze_end, nil])
        assert eventually(fn -> fight(zone, ops.controller).compromised == next end, 3_000)
      end

      assert fight(zone, ops.controller).goal == 20
      health_pct(zone, ops.east, player, 19)
      assert eventually(fn -> fight(zone, ops.controller).final end, 3_000), "the burn"
      assert fight(zone, ops.controller).compromised == nil
      assert fight(zone, ops.controller).transmissions == 5, "five Transmissions"
      assert eventually(fn -> sstate(zone, Operants, ops.north).final end, 3_000)
      drain_packets()
    end

    test "a hit that skips 60 % counts it as crossed" do
      {zone, player, ops} = pulled()
      # west: 100 -> 15 % in one hit: only the 20 % phase is entered, 60 % is crossed too
      health_pct(zone, ops.west, player, 15)
      assert eventually(fn -> MapSet.member?(fight(zone, ops.controller).crossed[ops.west], 60) end, 3_000)
      assert MapSet.member?(fight(zone, ops.controller).crossed[ops.west], 20)
      drain_packets()
    end
  end

  describe "Strain Incubation and Radiation Bath" do
    test "Strain Injection: the players it hits burst after 40 s (a Sternum Buster, 20 % health); a bath or a Transmission purges it first" do
      {zone, player, ops} = pulled()
      other = join(zone, {1250.0, -800.5, 860.0}, 7_702)

      fire(zone, Operants, ops.west, :on_spell_hit, [71_280, [player, other]])
      assert eventually(fn -> map_size(fight(zone, ops.controller).incubating) == 2 end, 3_000)

      before = health_of(zone, player)
      fire(zone, Controller, ops.controller, :on_timer, [{:burst, player}, nil])
      assert eventually(fn -> health_of(zone, player) <= before - 19_000_000 end, 3_000), "the burst hurts"
      assert eventually(fn -> creatures_of(zone, @buster, position_of(zone, player), 10.0) != [] end, 3_000), "a Sternum Buster"
      assert Map.keys(fight(zone, ops.controller).incubating) == [other]

      # the bath: a bath at the other's feet takes it away; a Sternum Buster comes out
      pos = position_of(zone, other)
      fire(zone, Controller, ops.controller, :on_timer, [{:bath_open, 1}, %{pos: pos}])
      assert fight(zone, ops.controller).bath != nil
      fire(zone, Controller, ops.controller, :on_timer, [:bath_tick, nil])
      assert eventually(fn -> fight(zone, ops.controller).incubating == %{} end, 3_000), "purged by the bath"
      assert eventually(fn -> creatures_of(zone, @buster, pos, 10.0) != [] end, 3_000)
      drain_packets()
    end

    test "Radiation Bath: 'X is being irradiated!', a bath where the player stands that never targets a tank; the cones clear Strain Incubation, the circle also hurts" do
      {zone, player, ops} = pulled()
      other = join(zone, {1250.0, -800.5, 860.0}, 7_702)
      # the player is the Operants' target (a tank); the other is not
      for g <- [ops.north, ops.west, ops.east], do: Instance.update_creature(zone, g, fn c -> put_in(c.ai.target_guid, player) end)

      fire(zone, Controller, ops.controller, :on_timer, [:bath, nil])
      assert_action(zone, {:yell, :self, "Scripted7702 is being irradiated!"})
      assert eventually(fn -> fight(zone, ops.controller).baths == 1 end, 3_000)
      assert eventually(fn -> creatures_of(zone, 16_623, position_of(zone, other), 3.0) != [] end, 3_000), "the bath's unit stands on the target"
      assert_action(zone, {:cast, {:spawned, {:bath, 1}}, 71_164, _})

      # a bystander in a cone (not the circle) is cleared but not hurt
      {ox, oy, oz} = position_of(zone, other)
      cone = Enum.find(for(deg <- 0..359, do: {ox + 10.0 * :math.cos(deg * :math.pi() / 180), oy, oz + 10.0 * :math.sin(deg * :math.pi() / 180)}), &(Controller.in_bath?({ox, oy, oz}, &1) == :cone))
      assert cone
      Instance.player_moved(zone, player, cone, {0.0, 0.0, 0.0})
      Process.sleep(100)
      fire(zone, Operants, ops.west, :on_spell_hit, [71_280, [player]])
      assert eventually(fn -> Map.has_key?(fight(zone, ops.controller).incubating, player) end, 3_000)
      before = health_of(zone, player)
      fire(zone, Controller, ops.controller, :on_timer, [{:bath_open, 1}, %{pos: {ox, oy, oz}}])
      fire(zone, Controller, ops.controller, :on_timer, [:bath_tick, nil])
      assert eventually(fn -> not Map.has_key?(fight(zone, ops.controller).incubating, player) end, 3_000), "cleared in a cone"
      assert health_of(zone, player) >= before - 1_000, "a cone does not hurt"

      # the circle hurts the target
      before_o = health_of(zone, other)
      fire(zone, Controller, ops.controller, :on_timer, [:bath_tick, nil])
      assert eventually(fn -> health_of(zone, other) < before_o end, 3_000), "the circle hurts"
      drain_packets()
    end
  end

  # A Tier 8 Geist (55895) takes 75% of its Esper's threat and the Operants turn to it.
  describe "the Operants fight the tank's Geist" do
    test "Radiation Bath still spares the tank, and Digitize at the Geist breaks the link" do
      {zone, esper, ops} = pulled(at: {1268.2, -800.5, 845.0})
      join(zone, {1250.0, -800.5, 860.0}, 7_702)
      operants = [ops.north, ops.west, ops.east]
      for g <- operants, do: {:ok, :damaged, _} = damage(zone, g, esper, 200_000)
      :ok = BezgelorWorld.CombatCase.cast(zone, esper, {:spell4, 55_895})
      geist? = fn g -> g != esper and is_integer(g) and match?(%{spawn_def: %{pet: _}}, Instance.get_creature(zone, g)) end
      target = fn g -> Instance.get_creature(zone, g).ai.target_guid end
      assert eventually(fn -> Enum.all?(operants, &geist?.(target.(&1))) end, 3_000), "the Operants do not turn to the Geist"

      for _ <- 1..10, do: fire(zone, Controller, ops.controller, :on_timer, [:bath, nil])
      assert Enum.uniq(for {_, {:yell, :self, "Scripted" <> _ = text}} <- actions(zone), do: text) == ["Scripted7702 is being irradiated!"]

      geist = target.(ops.north)
      :ok = Instance.update_creature(zone, geist, &(&1 |> Map.delete(:move) |> put_in([:entity, Access.key(:position)], {1268.2, -800.5, 845.0})))
      face(zone, ops.north, {1268.2, -800.5, 845.0})
      fire(zone, Operants, ops.north, :on_cast_completed, [48_699, []])
      assert eventually(fn -> creatures_of(zone, @breaker, {1268.16, -800.51, 858.3}, 3.0) == [] end, 3_000), "the link is gone"
      drain_packets()
    end
  end

  # GitHub #1039
  test "a Transmission does not pull in a player in Void Slip's Void" do
    {zone, player, ops} = pulled()
    other = join(zone, {1268.0, -800.5, 700.0}, 7_702)
    {_, _, before} = position_of(zone, other)
    in_the_void? = slip_into_void(zone, other)

    # (the plane and the place are read right after the pull: the Void lasts 3.5 s)
    health_pct(zone, ops.north, player, 59)
    assert eventually(fn -> fight(zone, ops.controller).maze != nil end, 3_000), "Transmission 1"
    {_, _, after_pull} = position_of(zone, other)
    assert in_the_void?.()
    assert abs(after_pull - before) < 1.0
    assert for({_, {:push, who, _}} <- actions(zone), do: who) == [player]
    {nx, _, nz} = fight(zone, ops.controller).maze.centre

    near? = fn ->
      {x, _, z} = position_of(zone, player)
      :math.sqrt((x - nx) * (x - nx) + (z - nz) * (z - nz)) < 3.5
    end

    assert eventually(near?, 1_000), "the raid is pulled in"
    drain_packets()
  end

  # The fight as it is for the moment before the Operants, whom everyone has left, go back. (The player comes from out
  # of their sight, so that no Operant is in combat and ends it.)
  defp everyone_in_the_void do
    zone = raid_zone()
    north = unit(zone, @operant, @north)
    ctrl = controller(zone)
    hold(zone, Controller, ctrl)
    player = join(zone, @start_at)
    in_the_void? = slip_into_void(zone, player)
    fire(zone, Controller, ctrl, :on_signal, ["engaged", %{}])
    assert fight(zone, ctrl) != nil
    {zone, player, north, ctrl, in_the_void?}
  end

  test "with every player in Void Slip's Void a Transmission begins and pulls nobody" do
    {zone, player, north, ctrl, in_the_void?} = everyone_in_the_void()
    before = position_of(zone, player)

    fire(zone, Controller, ctrl, :on_signal, ["threshold", %{unit: north, level: 60}])
    assert %{maze: %{n: 1, unit: ^north}, transmissions: 1} = fight(zone, ctrl)
    after_pull = position_of(zone, player)
    assert in_the_void?.()
    assert after_pull == before
    refute Enum.any?(actions(zone), &match?({_, {:push, _, _}}, &1))

    # it runs on and ends
    fire(zone, Controller, ctrl, :on_timer, [:maze, nil])
    fire(zone, Controller, ctrl, :on_timer, [:maze_end, nil])
    assert fight(zone, ctrl).maze == nil
    assert script_errors(zone) == []
    drain_packets()
  end

  test "with every player in Void Slip's Void the Radiation Bath is set at the feet of one of them, and the next is due" do
    {zone, player, _north, ctrl, in_the_void?} = everyone_in_the_void()

    fire(zone, Controller, ctrl, :on_timer, [:bath, nil])
    assert in_the_void?.()
    assert %{baths: 1} = fight(zone, ctrl)
    at = position_of(zone, player)
    assert_action(zone, {:timer, {:bath_open, 1}, _, %{pos: ^at}})
    assert_action(zone, {:timer, :bath, _})
    assert script_errors(zone) == []
    drain_packets()
  end

  test "Radiation Bath: a player in Void Slip's Void is not its target while another is there, a tank or not" do
    {zone, player, ops} = pulled()
    other = join(zone, {1250.0, -800.5, 860.0}, 7_702)

    for g <- [ops.north, ops.west, ops.east],
        do: Instance.update_creature(zone, g, fn c -> put_in(c.ai.target_guid, player) end)

    in_the_void? = slip_into_void(zone, other)
    fire(zone, Controller, ops.controller, :on_timer, [:bath, nil])
    assert_action(zone, {:yell, :self, "Scripted7701 is being irradiated!"})
    assert in_the_void?.()
    drain_packets()
  end

  describe "the links, Nanostrain Infusion and the Decontamination Sequence" do
    test "a stack every 6 s grows the damage; 15 stacks corrupt a Purifier and System Reboot wipes the raid unless Digitize cleared the stacks" do
      {zone, player, ops} = pulled()
      assert sstate(zone, Operants, ops.west).stacks == 0
      for _ <- 1..14, do: fire(zone, Operants, ops.west, :on_timer, [:nano, nil])
      assert sstate(zone, Operants, ops.west).stacks == 14
      refute sstate(zone, Operants, ops.west).corrupted

      fire(zone, Operants, ops.west, :on_timer, [:nano, nil])
      assert eventually(fn -> fight(zone, ops.controller).reboot != nil end, 3_000), "System Reboot begins"
      assert_action(zone, {:yell, :self, "A Prime Purifier has been corrupted!"})
      assert_action(zone, {:yell, :self, "INITIATING DECONTAMINATION SEQUENCE"})
      assert_action(zone, {:cast, :self, 80_412, :self})
      assert MapSet.size(fight(zone, ops.controller).corrupted) == 1

      fire(zone, Controller, ops.controller, :on_timer, [:reboot_end, nil])
      assert eventually(fn -> not alive?(zone, player) end, 3_000), "wiped"
      drain_packets()
    end

    test "Digitize into a link breaks it, clears the stacks and stops System Reboot; the link comes back after 20 s" do
      {zone, player, ops} = pulled(at: {1268.2, -800.5, 845.0})
      for _ <- 1..15, do: fire(zone, Operants, ops.north, :on_timer, [:nano, nil])
      assert eventually(fn -> fight(zone, ops.controller).reboot != nil end, 3_000)

      # north's link is 28 m towards the middle, on the line to its tank
      link = hd(creatures_of(zone, @breaker, {1268.16, -800.51, 858.3}, 3.0))
      face(zone, ops.north, {1268.2, -800.5, 845.0})
      fire(zone, Operants, ops.north, :on_cast_completed, [48_699, []])
      assert eventually(fn -> creatures_of(zone, @breaker, {1268.16, -800.51, 858.3}, 3.0) == [] end, 3_000), "the link is gone"
      assert sstate(zone, Operants, ops.north).stacks == 0
      assert eventually(fn -> MapSet.size(fight(zone, ops.controller).corrupted) == 0 end, 3_000), "the Purifier is clean"

      fire(zone, Controller, ops.controller, :on_timer, [:reboot_end, nil])
      Process.sleep(200)
      assert alive?(zone, player), "System Reboot is stopped"

      pos = link.entity.position
      fire(zone, Controller, ops.controller, :on_timer, [{:link_back, pos}, nil])
      assert eventually(fn -> creatures_of(zone, @breaker, pos, 1.0) != [] end, 3_000), "the link is back"
      drain_packets()
    end

    test "the tank leaves while Digitize runs: the link in its beam breaks, whoever the Operant fights then" do
      {zone, tank, ops} = pulled(at: {1268.2, -800.5, 845.0})
      # (the next in its threat stands behind it, away from the link)
      other = join(zone, {1268.2, -800.5, 815.0}, 7_702)
      {:ok, :damaged, _} = damage(zone, ops.north, tank, 1_000)
      {:ok, :damaged, _} = damage(zone, ops.north, other, 10)
      for _ <- 1..3, do: fire(zone, Operants, ops.north, :on_timer, [:nano, nil])

      abilities = Enum.find(doc()["encounters"], &(&1["id"] == "prime_evolutionary_operants"))["script"]["encounter"]["abilities"]
      digitize = Enum.find_index(abilities, &(&1["spell4_id"] == 48_699))
      fire(zone, Operants, ops.north, :on_timer, [{:ability, digitize}, nil])
      assert eventually(fn -> 48_699 in casts(zone) end, 5_000), "no Digitize"
      Instance.leave(zone, tank)
      assert eventually(fn -> Instance.get_creature(zone, ops.north).ai.target_guid == other end, 1_000), "it does not turn on the other"

      assert length(creatures_of(zone, @breaker, @centre, 100.0)) == 3, "the bar still runs"
      assert eventually(fn -> creatures_of(zone, @breaker, {1268.16, -800.51, 858.3}, 3.0) == [] end, 12_000), "the link still stands"
      assert length(creatures_of(zone, @breaker, @centre, 100.0)) == 2, "another link broke too"
      assert sstate(zone, Operants, ops.north).stacks == 0
      drain_packets()
    end

    test "a Digitize that misses the links changes nothing" do
      {zone, _player, ops} = pulled(at: {1268.2, -800.5, 845.0})
      for _ <- 1..3, do: fire(zone, Operants, ops.east, :on_timer, [:nano, nil])
      # aimed at a tank on the far side of east, away from the middle: the beam goes the other way from every link
      face(zone, ops.east, {1340.0, -800.5, 940.0})
      fire(zone, Operants, ops.east, :on_cast_completed, [48_699, []])
      assert sstate(zone, Operants, ops.east).stacks == 3
      assert length(creatures_of(zone, @breaker, @centre, 100.0)) == 3
      drain_packets()
    end

    test "the hard enrage: System Reboot at 15 minutes wipes the raid whatever the stacks" do
      {zone, player, ops} = pulled()
      fire(zone, Controller, ops.controller, :on_timer, [:enrage_reboot, nil])
      assert eventually(fn -> fight(zone, ops.controller).reboot != nil end, 3_000)
      fire(zone, Controller, ops.controller, :on_timer, [:reboot_end, nil])
      assert eventually(fn -> not alive?(zone, player) end, 3_000)
      drain_packets()
    end

    test "a wipe resets the fight and brings the broken links back" do
      {zone, _player, ops} = pulled(at: {1268.2, -800.5, 845.0})
      face(zone, ops.north, {1268.2, -800.5, 845.0})
      fire(zone, Operants, ops.north, :on_cast_completed, [48_699, []])
      assert eventually(fn -> length(creatures_of(zone, @breaker, @centre, 100.0)) == 2 end, 3_000)
      fire(zone, Controller, ops.controller, :on_signal, ["evaded", %{guid: ops.north}])
      assert eventually(fn -> fight(zone, ops.controller) == nil end, 3_000)
      assert eventually(fn -> length(creatures_of(zone, @breaker, @centre, 100.0)) == 3 end, 3_000), "all three links"
      drain_packets()
    end
  end

  describe "the end" do
    test "the third Operant's death completes the event, holds Immortal, opens the exit and reports the run" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player, ops} = pulled()
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "prime_evolutionary_operants"}])

      for unit <- [ops.north, ops.west, ops.east] do
        {:ok, :killed, _} = damage(zone, unit, player, Instance.get_creature(zone, unit).entity.health + 1)
      end

      assert eventually(fn -> map_state(zone).complete end, 5_000), "the third death ends it"
      assert eventually(fn -> public_events(zone)[595].status == :success end, 5_000), "the event completes"
      assert eventually(fn -> status_of(zone, 2683) == :succeeded end, 3_000), "the Operants' objective"
      assert eventually(fn -> status_of(zone, 2684) == :succeeded end, 3_000), "Immortal: the Operants"
      assert eventually(fn -> creatures_of(zone, 70_392, {1268.0, -800.5, 940.0}, 5.0) != [] end, 3_000), "the exit in the boss room"
      assert_receive {:event, :instance_completed, %{world_id: @world, outcome: "success"}}, 5_000
      drain_packets()
    end

    test "an Operant that died before a wipe stays dead, and the raid still ends with the last one that stands" do
      {zone, player, ops} = pulled()

      kill = fn unit ->
        {:ok, :killed, _} =
          damage(zone, unit, player, Instance.get_creature(zone, unit).entity.health + 1)
      end

      kill.(ops.north)
      refute map_state(zone).complete

      # the wipe: the two that stand go home, and their encounters tell the map and the controller
      for unit <- [ops.west, ops.east], do: fire(zone, Operants, unit, :on_evade, [])

      assert eventually(fn -> sstate(zone, Controller, ops.controller).fight == nil end, 3_000),
             "the fight is reset"

      refute map_state(zone).engaged
      refute Instance.get_creature(zone, ops.north).entity.health > 0

      kill.(ops.west)
      refute map_state(zone).complete, "one still stands"
      kill.(ops.east)

      assert eventually(fn -> map_state(zone).complete end, 5_000), "the last one's death ends it"

      assert eventually(fn -> public_events(zone)[595].status == :success end, 5_000),
             "the event completes"

      assert status_of(zone, 2683) == :succeeded

      assert eventually(
               fn -> creatures_of(zone, 70_392, {1268.0, -800.5, 940.0}, 5.0) != [] end,
               3_000
             ),
             "the exit in the boss room"

      assert script_errors(zone) == []
      drain_packets()
    end

    test "two dead Operants are not the end; a death while the Operants are engaged loses Immortal" do
      zone = raid_zone()
      player = join(zone, {1268.2, -800.5, 845.0})
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "prime_evolutionary_operants"}])
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @operant, guid: 1}, nil])
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @operant, guid: 2}, nil])
      refute map_state(zone).complete

      fire(zone, Raid, nil, :on_unit_death, [%{type: :player, name: "Victim", guid: player}, nil])
      assert eventually(fn -> status_of(zone, 2684) == :failed end, 3_000), "Immortal lost"
      assert map_state(zone).deaths == 1
      drain_packets()
    end

    test "the Organic Incinerator armed before the pull is hard mode: coating on the Operants (health x 1.6)" do
      zone = raid_zone()
      player = join(zone, {1268.2, -800.5, 880.0})
      view = %{guid: player, name: "Scripted"}
      north = unit(zone, @operant, @north)
      ctrl = controller(zone)
      before = Instance.get_creature(zone, north).entity.max_health

      fire(zone, Raid, nil, :on_activate, [view, %{creature_id: @incinerator}, :interact])
      assert map_state(zone).hard
      assert eventually(fn -> Instance.get_creature(zone, north).entity.max_health == round(before * 1.6) end, 3_000), "the coating"
      assert sstate(zone, Controller, ctrl).hard

      # (armed after the pull, or twice: nothing changes)
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "prime_evolutionary_operants"}])
      assert :ok = fire(zone, Raid, nil, :on_activate, [view, %{creature_id: @incinerator}, :interact])
      drain_packets()
    end
  end
end
