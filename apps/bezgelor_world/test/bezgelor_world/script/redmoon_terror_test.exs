defmodule BezgelorWorld.Script.RedmoonTerrorTest do
  @moduledoc """
  The Redmoon Terror (world 3032): the data (every boss, miniboss, unit and trash kit labelled and bound;
  Level 1 facts: entrances, the weekly lockout of bosses and minibosses, event 705) and the encounter scripts
  in a real raid instance with the client oracle on every packet (`BezgelorWorld.ScriptCase`). Long timers are
  fired through `fire/5` (the hook the timer would call); spells, targets and thresholds are the JSON's and
  the modules'.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.RedmoonTerror, as: Raid

  alias BezgelorWorld.Scripts.RedmoonTerror.{
    Engineers,
    Laveka,
    Mordechai,
    Robomination,
    StarEater,
    Starmap,
    Swabbie
  }

  @world 3032
  @sturdy 100_000_000

  @swabbie 68_655
  @robomination 66_085
  @wilbargh 65_758
  @orvulgh 65_759
  @mordechai 65_800
  @star_eater 72_758
  @sun 66_154
  @laveka 65_997
  @lockjaw 75_214

  @swabbie_at {-20.05, 597.66, -809.43}
  @robo_at {-4.0, -203.0, -1334.88}
  @wilbargh_at {267.3, -212.7, -830.8}
  @orvulgh_at {311.9, -212.7, -1000.8}
  @mordechai_at {108.85, 354.42, 194.71}
  @star_eater_at {-4.3, 351.2, 493.3}
  @starmap_at {-76.78, -95.0, 356.81}
  @laveka_at {-723.72, 186.84, -265.19}
  @lockjaw_at {-36.11, 624.08, -579.75}
  @start_at {51.9, 732.1, -298.8}

  defp doc, do: Instances.for_world(@world)
  defp labelled?(provenance), do: provenance in ~w(derived reference guess)

  # -- the data --------------------------------------------------------------------------------

  describe "the data" do
    test "seven bosses, fifteen minibosses, the units and every trash kit have a labelled script bound to their creature" do
      ids = Enum.map(doc()["encounters"], & &1["id"])
      assert Enum.take(ids, 7) == ~w(swabbie_skili robomination engineers mordechai_redmoon star_eater starmap laveka)
      assert length(ids) == 22

      for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} provenance"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""

        for id <- Map.values(e["creature_id"]) do
          assert [{module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} (#{e["id"]}) bound once"
          assert module == Encounter or String.starts_with?(inspect(module), "BezgelorWorld.Scripts.RedmoonTerror")
        end

        for p <- e["script"]["encounter"]["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        phase_ids = Enum.map(e["script"]["encounter"]["phases"], & &1["id"])

        for a <- e["script"]["encounter"]["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} #{a["name"]}"
          for ph <- a["phases"] || [], do: assert(ph in phase_ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end

      # the seven bosses run their own module
      for {id, module} <- [{@swabbie, Swabbie}, {@robomination, Robomination}, {@wilbargh, Engineers}, {@orvulgh, Engineers}, {@mordechai, Mordechai}, {@star_eater, StarEater}, {@sun, Starmap}, {@laveka, Laveka}] do
        assert [{^module, _}] = Registry.lookup(:creature, id)
      end
    end

    test "every spell a script casts exists in the client data" do
      spells =
        for e <- Enum.filter(doc()["encounters"], & &1["script"]) ++ doc()["units"] ++ doc()["trash"], a <- e["script"]["encounter"]["abilities"], a["spell4_id"], do: a["spell4_id"]

      module_spells = [83_944, 75_120, 85_586, 85_642, 85_578, 75_591, 75_595, 87_789, 75_728, 87_547, 83_783, 84_153, 85_645, 85_550]

      for id <- Enum.uniq(spells ++ module_spells), do: assert({:ok, _} = BezgelorData.Store.get(:spells, id), "Spell4 #{id}")
    end

    test "the creatures the scripts spawn exist" do
      for id <- [69_110, 69_111, 69_112, 69_113, 68_614, 68_632, 68_633, 68_634, 66_021, 73_310, 66_083, 66_084, 66_056, 66_090, 73_740, 73_569, 73_611, 73_661, 73_575,
                 66_155, 66_165, 66_166, 66_233, 66_234, 66_154, 73_622, 66_041, 72_773, 65_998, 66_050, 73_111, 73_112, 73_113, 75_655, 75_656, 75_507, 75_506, 75_645] do
        assert {:ok, _} = BezgelorData.Store.get_creature_full(id), "Creature2 #{id}"
      end
    end

    test "Level 1: entrance console on Palaver Point, start on the deck, exit ship, a weekly raid lockout that any boss or miniboss kill saves" do
      assert {:ok, %{direction: :enter, world_id: @world}} = BezgelorWorld.Instances.portal(75_506)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(75_507)
      assert %{position: {x, y, z}, world_location_id: 52_907} = Instances.start(doc())
      assert_in_delta x, 51.9, 0.1
      assert_in_delta y, 732.1, 0.1
      assert_in_delta z, -298.8, 0.1
      assert %{world_id: 3519} = Instances.open_world_entrance(doc())
      assert Instances.lockout_period(doc()) == :weekly
      assert Instances.max_players(doc()) == 20
      assert BezgelorWorld.Instances.Rules.kind(@world) == :raid

      saves = Instances.encounter_creatures(doc())

      for id <- [@swabbie, @robomination, @wilbargh, @orvulgh, @mordechai, @star_eater, @sun, @laveka, @lockjaw, 72_872, 72_873, 72_876, 72_875, 72_874, 72_879, 72_878, 72_877, 72_880, 72_881,
                 72_888, 72_889, 72_890, 72_891, 72_884, 72_887] do
        assert Map.has_key?(saves, id), "#{id} saves the lockout"
      end

      assert saves[@orvulgh] == "engineers"
      assert saves[72_881] == "torpedo_bay"

      for id <- [@swabbie, @robomination, @mordechai, @star_eater, @laveka], do: assert(%{tier: :raid_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 50), "creature #{id}")
    end

    test "event 705: the raid's order, the progress steps and challenges as bonus objectives, credit and counts" do
      d = Definitions.get(705)
      assert d.scope == :instance
      assert d.sequence == [[4590], [4558], [4549], [4550], [4554], [4555], [4556], [4620], [4621]]
      for o <- [4591, 4551, 4617, 4600, 5141, 5280, 5286, 5348, 5354, 4605, 4557], do: assert(o in d.bonus, "#{o} is a bonus objective")
      assert %{kill: [@laveka]} = d.credit[4621]
      assert %{kill: [@wilbargh, @orvulgh]} = d.credit[4550]
      assert %{kill: [75_645]} = d.credit[4555]
      assert d.counts[4555] == 7 and d.counts[4591] == 10 and d.counts[4551] == 4
      assert 4605 in d.enter and 4619 in d.enter
    end

    # The original game's health: the client-table formula (docs/design/designed-values.md "Redmoon Terror").
    @original %{
      "swabbie_skili" => 43_660_000,
      "robomination" => 80_000_000,
      "engineers" => 38_000_000,
      "mordechai_redmoon" => 75_000_000,
      "star_eater" => 126_000_000,
      "starmap" => 150_000_000,
      "laveka" => 160_000_000
    }

    test "the tuning holds for both keys of the raid's one difficulty; a boss's and a miniboss's health is the client-table formula" do
      for e <- Enum.filter(doc()["encounters"], & &1["script"]) do
        t = e["script"]["encounter"]["tuning"]
        assert t["normal"] == t["veteran"], e["id"]
        assert is_integer(t["normal"]["health"]), e["id"]
      end

      for {id, health} <- @original do
        boss = Enum.find(doc()["encounters"], &(&1["id"] == id))
        assert boss["script"]["encounter"]["tuning"]["normal"]["health"] == health, id
        assert boss["script"]["encounter"]["tuning"]["normal"]["damage_scale"] == 1.0, id
      end

      miniboss = Enum.find(doc()["encounters"], &(&1["id"] == "tiny"))
      assert miniboss["script"]["encounter"]["tuning"]["normal"]["health"] == 75_000_000
    end
  end

  # -- pure rules -----------------------------------------------------------------------------------

  describe "the pure rules" do
    test "Swabbie: the bridge ends, the lanes and the waves" do
      {a, b} = Swabbie.ends()
      assert a == {-20.05, 597.66, -809.43} and b == {-20.5, 597.89, -973.21}
      assert Swabbie.leg_position(:out, 0.0) == a
      assert Swabbie.leg_position(:back, 0.0) == b
      {mx, _, mz} = Swabbie.leg_position(:out, 0.5)
      assert_in_delta mx, -20.275, 0.01
      assert_in_delta mz, -891.32, 0.01
      assert [Swabbie.lane_of(-35.0), Swabbie.lane_of(-20.0), Swabbie.lane_of(-5.0), Swabbie.lane_of(5.0), Swabbie.lane_of(-50.0)] == [0, 1, 2, nil, nil]
      assert length(Swabbie.wave_units(1)) == 3 and length(Swabbie.wave_units(3)) == 5
    end

    test "Engineers: Engine Heat grows with the cores' health, twice as fast with a critical core" do
      assert_in_delta Engineers.heat_step([30.0, 30.0, 30.0, 30.0]), 1.8, 0.001
      assert_in_delta Engineers.heat_step([60.0, 60.0, 60.0, 60.0]), 3.6, 0.001
      assert_in_delta Engineers.heat_step([30.0, 30.0, 30.0, 10.0]), 2 * 1.8 * (25.0 / 30.0) * (1.0 / 1.0), 0.001
      assert Engineers.heat_step([]) == 0.0
      assert length(Engineers.platforms()) == 4 and length(Engineers.cores()) == 4
    end

    test "Mordechai: who the anchors hold; the 4-minute clock" do
      [{x, y, z} | _] = Mordechai.anchors()
      near = %{position: {x + 2.0, y, z}}
      far = %{position: {x + 100.0, y, z}}
      assert Mordechai.exposed([near, far]) == [far]
      refute Raid.too_slow?(239_999)
      assert Raid.too_slow?(240_000)
    end

    test "Star-Eater: k orbs at the k-th event, at most six; Laveka: 25 Apparitions; the Starmap's planets" do
      assert Enum.map(1..8, &StarEater.orbs_for/1) == [1, 2, 3, 4, 5, 6, 6, 6]
      assert Laveka.ghosts() == 25
      assert Starmap.planets() == [66_166, 66_165, 66_155]
      assert Starmap.ring_radius() == 84.0
      assert Robomination.phase_after(1) == 2 and Robomination.phase_after(2) == 3
    end

    test "the hub is always open, the others open with the boss before them" do
      assert [{:hub, _, _, nil} | rest] = Raid.destinations()
      assert Enum.all?(rest, fn {_, _, _, unlock} -> is_binary(unlock) end)
      assert Raid.boss_of(@orvulgh) == "engineers" and Raid.boss_of(@sun) == "starmap" and Raid.boss_of(1) == nil
    end

    test "the bosses' objectives are read from the data (the scripts keep no objective id in code)" do
      bosses = Raid.bosses()
      assert Map.keys(bosses) |> Enum.sort() == ~w(engineers laveka mordechai_redmoon robomination star_eater starmap swabbie_skili)
      assert %{kill: 4558, immortal: 5280, earned: [5348], held: []} = bosses["swabbie_skili"]
      assert %{kill: 4556, before: [{4555, 7}], held: [5352]} = bosses["star_eater"]
      assert Enum.sort(bosses["engineers"].creatures) == [@wilbargh, @orvulgh]
      assert Raid.objective("robomination", "arms") == 5349 and Raid.objective("engineers", "engine_heat") == 5269
      assert %{"torpedo_bay" => [{4598, 1}, {4599, 1}], "bridge_officers" => [{4617, 4}]} = Map.take(Raid.minibosses(), ["torpedo_bay", "bridge_officers"])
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
        instance_id: 720_000 + System.unique_integer([:positive]),
        instance: %{kind: :raid, owner: nil, difficulty: 1, defeated: Keyword.get(opts, :defeated, [])},
        scripts: scripts
      )

    assert eventually(fn -> public_events(zone)[705] end, 5_000), "event 705 did not start: #{inspect(script_errors(zone), limit: 4)}"
    zone
  end

  defp join(zone, position, id \\ 7_701) do
    guid = enter(zone, connection(), position: position, id: id, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  defp unit(zone, creature_id, at, range \\ 30.0) do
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

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp pct_of(zone, guid) do
    e = Instance.get_creature(zone, guid).entity
    e.health * 100 / e.max_health
  end

  defp alive?(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health > 0
  end

  defp status_of(zone, objective) do
    case public_events(zone)[705] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp casts(zone), do: for({_, {:cast, _, spell, _}} <- actions(zone), do: spell)
  defp position_of(zone, guid), do: Instance.get_entity(zone, guid) |> elem(1) |> Map.get(:position)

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

  # pull a boss with one tick of damage and wait until its script is in its first phase
  defp pull(zone, module, boss, tank) do
    hold(zone, module, boss)
    {:ok, :damaged, _} = damage(zone, boss, tank, 10)
    assert eventually(fn -> sstate(zone, module, boss).phase != nil end, 2_000), "#{inspect(module)} engaged"
  end

  describe "the raid instance" do
    test "spawns the bosses (tuned), the trash, the turrets, the consoles and the exit; Lockjaw is sealed" do
      zone = raid_zone()
      swabbie = unit(zone, @swabbie, @swabbie_at)
      assert Instance.get_creature(zone, swabbie).entity.max_health == 43_660_000
      assert unit(zone, @robomination, @robo_at)
      assert unit(zone, @wilbargh, @wilbargh_at)
      assert unit(zone, @orvulgh, @orvulgh_at)
      assert unit(zone, @mordechai, @mordechai_at)
      assert unit(zone, @star_eater, @star_eater_at)
      assert unit(zone, @laveka, @laveka_at)
      assert unit(zone, 73_622, @starmap_at), "the Navigation Core's holo panel"
      assert creatures_of(zone, @sun, @starmap_at, 100.0) == [], "the sun waits for the simulation"
      assert length(creatures_of(zone, 75_645, @star_eater_at, 60.0)) == 7, "seven turrets"
      assert creatures_of(zone, 72_895, {17.0, 640.0, -390.0}, 12.0) != [], "a Brig pack"
      assert eventually(fn -> creatures_of(zone, 75_655, Raid.start_at(), 12.0) != [] end, 3_000), "a console at the start"
      assert eventually(fn -> creatures_of(zone, 75_507, Raid.start_at(), 20.0) != [] end, 3_000), "the Getaway Ship"

      lockjaw = unit(zone, @lockjaw, @lockjaw_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, lockjaw), :script_flags, %{})[:invulnerable] end, 3_000), "Lockjaw sealed"
      assert script_errors(zone) == []
      drain_packets()
    end

    test "ten kills in the Brig break Lockjaw's shield" do
      zone = raid_zone()
      lockjaw = unit(zone, @lockjaw, @lockjaw_at)
      assert eventually(fn -> Map.get(Instance.get_creature(zone, lockjaw), :script_flags, %{})[:invulnerable] end, 3_000)

      for _ <- 1..9, do: fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 72_892, guid: 1}, nil])
      assert map_state(zone).brig == 9
      assert Map.get(Instance.get_creature(zone, lockjaw), :script_flags, %{})[:invulnerable]
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 72_895, guid: 1}, nil])
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, lockjaw), :script_flags, %{})[:invulnerable] end, 3_000), "the shield is down"
      assert map_state(zone).seal_open
      drain_packets()
    end
  end

  describe "the map script" do
    test "the console sends a player to the destinations he has unlocked, one at a time, and a panel brings him back to the hub" do
      zone = raid_zone(defeated: ["chief_warden_lockjaw", "swabbie_skili"])
      assert eventually(fn -> status_of(zone, 4558) == :succeeded end, 3_000), "a saved instance has its bosses' objectives done"
      assert creatures_of(zone, @swabbie, @swabbie_at, 30.0) == [], "Swabbie is not spawned again"

      player = join(zone, @start_at)
      view = %{guid: player, name: "Scripted"}
      console = %{creature_id: 75_655}
      [{:hub, _, {hx, _, hz}, nil}, {:shredder, _, {sx, _, sz}, _}, {:robomination, _, {rx, _, rz}, _} | _] = Raid.destinations()

      fire(zone, Raid, nil, :on_activate, [view, console, :interact])
      assert eventually(fn -> match?({x, _, z} when abs(x - hx) < 1.0 and abs(z - hz) < 1.0, position_of(zone, player)) end, 3_000), "the hub first"

      fire(zone, Raid, nil, :on_activate, [view, console, :interact])
      assert eventually(fn -> match?({x, _, z} when abs(x - sx) < 1.0 and abs(z - sz) < 1.0, position_of(zone, player)) end, 3_000), "then the Shredder"
      assert eventually(fn -> creatures_of(zone, 75_656, {sx + 6.0, 619.0, sz + 6.0}, 8.0) != [] end, 3_000), "a panel back"

      fire(zone, Raid, nil, :on_activate, [view, console, :interact])
      assert eventually(fn -> match?({x, _, z} when abs(x - rx) < 1.0 and abs(z - rz) < 1.0, position_of(zone, player)) end, 3_000), "then the Bowels (Swabbie is dead)"
      fire(zone, Raid, nil, :on_activate, [view, console, :interact])
      # (the Engineers' destinations are still shut: back to the hub)
      assert eventually(fn -> match?({x, _, z} when abs(x - hx) < 1.0 and abs(z - hz) < 1.0, position_of(zone, player)) end, 3_000), "round again"

      fire(zone, Raid, nil, :on_signal, ["panel_used", player])
      assert eventually(fn -> match?({x, _, z} when abs(x - hx) < 6.0 and abs(z - hz) < 6.0, position_of(zone, player)) end, 3_000)
      drain_packets()
    end

    test "a boss's kill holds the challenges that were not lost, the earned ones, and Immortal; a death while it is engaged loses Immortal" do
      zone = raid_zone()
      player = join(zone, @swabbie_at)
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "swabbie_skili"}])
      fire(zone, Raid, nil, :on_signal, ["challenge_earned", %{objective: 5348}])
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @swabbie, guid: 1}, nil])
      assert eventually(fn -> status_of(zone, 5280) == :succeeded end, 3_000), "Immortal: Swabbie"
      assert eventually(fn -> status_of(zone, 5348) == :succeeded end, 3_000), "20 Risen"

      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "mordechai_redmoon"}])
      fire(zone, Raid, nil, :on_unit_death, [%{type: :player, name: "Victim", guid: player}, nil])
      assert eventually(fn -> status_of(zone, 5283) == :failed end, 3_000), "Immortal lost"
      assert map_state(zone).deaths == 1
      fire(zone, Raid, nil, :on_signal, ["challenge_failed", %{objective: 5351, why: "test"}])
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @mordechai, guid: 2}, nil])
      assert status_of(zone, 5351) == :failed
      drain_packets()
    end

    test "both Engineers must die; a Cannon Arm killed while a Flailing Arm lives loses its challenge; 25 Apparitions within 15 s earn theirs" do
      zone = raid_zone()
      player = join(zone, @robo_at)
      robo = unit(zone, @robomination, @robo_at)
      pull(zone, Robomination, robo, player)
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "robomination"}])
      fire(zone, Robomination, robo, :on_timer, [{:ability, 4}, nil])
      assert eventually(fn -> creatures_of(zone, 66_083, @robo_at, 60.0) != [] and creatures_of(zone, 66_084, @robo_at, 60.0) != [] end, 3_000), "both arms"

      # the next pair waits until both are down
      fire(zone, Robomination, robo, :on_timer, [{:ability, 4}, nil])
      refute eventually(fn -> length(creatures_of(zone, 66_083, @robo_at, 60.0) ++ creatures_of(zone, 66_084, @robo_at, 60.0)) > 2 end, 1_000), "no second pair"
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 66_084, guid: 5}, nil])
      assert eventually(fn -> status_of(zone, 5349) == :failed end, 3_000), "a Cannon Arm died while a Flailing Arm lived"

      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "laveka"}])
      for n <- 1..24, do: fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 65_998, guid: n}, nil])
      refute MapSet.member?(map_state(zone).earned, 5354)
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: 65_998, guid: 30}, nil])
      assert MapSet.member?(map_state(zone).earned, 5354), "the 25th within the window"

      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @wilbargh, guid: 7}, nil])
      refute "engineers" in map_state(zone).done
      fire(zone, Raid, nil, :on_unit_death, [%{type: :creature, creature_id: @orvulgh, guid: 8}, nil])
      assert "engineers" in map_state(zone).done
      drain_packets()
    end

    test "the Navigation Core starts the simulation: the sun and three planets; the sun's death takes the planets away" do
      zone = raid_zone()
      player = join(zone, {-60.0, -95.0, 330.0})
      fire(zone, Raid, nil, :on_activate, [%{guid: player, name: "Scripted"}, %{creature_id: 73_622}, :interact])
      assert eventually(fn -> creatures_of(zone, @sun, @starmap_at, 10.0) != [] end, 3_000), "Alpha Cassus"
      assert eventually(fn -> length(creatures_of(zone, 66_155, @starmap_at, 100.0)) + length(creatures_of(zone, 66_165, @starmap_at, 100.0)) + length(creatures_of(zone, 66_166, @starmap_at, 100.0)) == 3 end, 3_000), "the planets"
      assert eventually(fn -> creatures_of(zone, 73_622, @starmap_at, 10.0) == [] end, 3_000), "the panel is gone"
      assert map_state(zone).simulation

      # (a second activation changes nothing)
      assert :ok = fire(zone, Raid, nil, :on_activate, [%{guid: player, name: "Scripted"}, %{creature_id: 73_622}, :interact])
      drain_packets()
    end

    # Its spell, Engage Simulation (85595), takes the panel away at once: the zone found no panel to tell the script of, and
    # no player could start the simulation.
    test "a player who uses the Navigation Core starts the simulation" do
      zone = raid_zone(defeated: ~w(chief_warden_lockjaw swabbie_skili robomination engineers mordechai_redmoon star_eater))
      {x, y, z} = @starmap_at
      player = join(zone, {x + 4.0, y, z})
      panel = unit(zone, 73_622, @starmap_at)
      # (the client offers it while one of these is active: its prerequisite 44010)
      assert eventually(fn -> :active in [status_of(zone, 4619), status_of(zone, 4620)] end, 5_000)
      Instance.activate_unit(zone, player, panel, :cast, 1)
      assert eventually(fn -> creatures_of(zone, @sun, @starmap_at, 10.0) != [] end, 8_000), "Alpha Cassus"
      assert map_state(zone).simulation
      assert script_errors(zone) == []
      drain_packets()
    end

    test "Laveka's death completes the event, opens the exit and reports the run" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = raid_zone(defeated: ~w(chief_warden_lockjaw swabbie_skili robomination engineers mordechai_redmoon star_eater starmap))
      assert eventually(fn -> status_of(zone, 4620) == :succeeded end, 3_000), "a saved instance has its bosses' objectives done, in the event's order"
      player = join(zone, @laveka_at)
      boss = unit(zone, @laveka, @laveka_at)
      pull(zone, Laveka, boss, player)
      fire(zone, Raid, nil, :on_signal, ["boss_engaged", %{"boss" => "laveka"}])
      {:ok, :killed, _} = damage(zone, boss, player, Instance.get_creature(zone, boss).entity.health + 1)
      assert eventually(fn -> public_events(zone)[705].status == :success end, 5_000), "the event completes"
      assert eventually(fn -> status_of(zone, 4621) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 5286) == :succeeded end, 3_000), "Immortal: Laveka"
      assert eventually(fn -> creatures_of(zone, 75_507, {-723.7, 186.8, -225.0}, 5.0) != [] end, 3_000), "the exit ship by her room"
      assert_receive {:event, :instance_completed, %{world_id: @world, outcome: "success"}}, 5_000
      drain_packets()
    end
  end

  describe "Swabbie Ski'Li" do
    test "he walks the bridge, brings a wave at 11, 45 and 66 % of the leg, and the Shredder starts at its end" do
      zone = raid_zone()
      tank = join(zone, {-20.0, 597.7, -815.0})
      boss = unit(zone, @swabbie, @swabbie_at)
      pull(zone, Swabbie, boss, tank)

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 0.05}])
      s = sstate(zone, Swabbie, boss)
      assert s.leg == :out and s.wave == 0
      assert_action(zone, {:move_to, :self, _, _})

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 0.12}])
      assert sstate(zone, Swabbie, boss).wave == 1
      assert eventually(fn -> length(creatures_of(zone, 69_110, @swabbie_at, 60.0)) >= 4 end, 3_000), "wave 1: Cadets"
      assert eventually(fn -> creatures_of(zone, 69_111, @swabbie_at, 60.0) != [] end, 3_000), "wave 1: Grunts"
      cadet = hd(creatures_of(zone, 69_110, @swabbie_at, 60.0)).entity.guid
      assert eventually(fn -> Instance.get_creature(zone, cadet).entity.max_health == 1_000_000 end, 3_000), "the adds have their own"

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 0.70}])
      assert sstate(zone, Swabbie, boss).wave == 3, "waves 2 and 3 at 45 and 66 %"
      assert eventually(fn -> creatures_of(zone, 68_633, @swabbie_at, 80.0) != [] end, 3_000), "Regor the Rancid"

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 1.0}])
      assert sstate(zone, Swabbie, boss).saws != nil, "the Shredder starts"
      drain_packets()
    end

    test "each saw takes two of the three lanes: whoever is outside the safe lane dies; after two saws he walks back" do
      zone = raid_zone()
      west = join(zone, {-35.0, 597.7, -900.0}, 7_701)
      middle = join(zone, {-21.0, 597.7, -900.0}, 7_702)
      east = join(zone, {-6.0, 597.7, -900.0}, 7_703)
      boss = unit(zone, @swabbie, @swabbie_at)
      pull(zone, Swabbie, boss, west)

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 1.0}])
      fire(zone, Swabbie, boss, :on_timer, [:saw_warn, %{safe: 1}])
      assert_action(zone, {:yell, :self, "The saws! Get in the middle lane!"})
      assert sstate(zone, Swabbie, boss).saws.safe == 1
      fire(zone, Swabbie, boss, :on_timer, [:saw_hit, nil])
      assert eventually(fn -> not alive?(zone, west) and not alive?(zone, east) end, 3_000), "the lanes the saw takes"
      assert alive?(zone, middle), "the safe lane"
      assert sstate(zone, Swabbie, boss).saws.n == 1

      fire(zone, Swabbie, boss, :on_timer, [:saw_warn, %{safe: 0}])
      fire(zone, Swabbie, boss, :on_timer, [:saw_hit, nil])
      assert eventually(fn -> not alive?(zone, middle) end, 3_000), "the second saw takes the middle"
      s = sstate(zone, Swabbie, boss)
      assert s.saws == nil and s.leg == :back and s.wave == 0, "two saws and he turns round"
      drain_packets()
    end

    test "Scrubber Bubbles launch the Risen within 5 m of their target; twenty at once earn the challenge" do
      zone = raid_zone()
      tank = join(zone, {-20.0, 597.7, -820.0})
      boss = unit(zone, @swabbie, @swabbie_at)
      pull(zone, Swabbie, boss, tank)

      fire(zone, Swabbie, boss, :on_cast_completed, [83_944, [tank]])
      assert sstate(zone, Swabbie, boss).launched == 0, "no Risen yet"

      fire(zone, Swabbie, boss, :on_timer, [:walk, %{progress: 0.70}])
      assert eventually(fn -> length(creatures_of(zone, 69_110, @swabbie_at, 40.0)) >= 10 end, 3_000)
      risen =
        for id <- [69_110, 69_111, 69_112, 69_113, 68_614, 68_632, 68_633, 68_634], c <- creatures_of(zone, id, @swabbie_at, 40.0), do: c.entity.guid

      assert length(risen) == 30
      at = {-30.0, 597.7, -830.0}
      for g <- risen, do: :ok = Instance.update_creature(zone, g, &put_in(&1.entity.position, at))
      Instance.player_moved(zone, tank, at, {0.0, 0.0, 0.0})
      Process.sleep(200)

      fire(zone, Swabbie, boss, :on_cast_completed, [83_944, [tank]])
      assert eventually(fn -> sstate(zone, Swabbie, boss).launched >= 20 end, 3_000), "launched"
      assert eventually(fn -> Enum.all?(risen, &(Instance.get_creature(zone, &1).ai.state == :dead)) end, 3_000), "into the Shredder"
      assert eventually(fn -> MapSet.member?(map_state(zone).earned, 5348) end, 2_000), "the map script heard"
      drain_packets()
    end
  end

  describe "the Robomination" do
    test "at 75 % he sinks into the trash: a Scanning Eye, crushes on the players, invulnerable; the Eye's death ends the maze and the fight goes on" do
      zone = raid_zone()
      tank = join(zone, {-4.0, -203.0, -1320.0})
      boss = unit(zone, @robomination, @robo_at)
      pull(zone, Robomination, boss, tank)

      health_pct(zone, boss, tank, 74)
      assert eventually(fn -> sstate(zone, Robomination, boss).maze != nil end, 2_000), "the maze at 75 %"
      assert eventually(fn -> creatures_of(zone, 66_021, Robomination.eye_at(), 15.0) != [] end, 3_000), "the Scanning Eye"
      assert eventually(fn -> Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:error, :invulnerable} = damage(zone, boss, tank, 10)

      fire(zone, Robomination, boss, :on_timer, [:maze_crush, nil])
      assert 75_120 in casts(zone), "a crush on a player"
      assert eventually(fn -> creatures_of(zone, 73_310, position_of(zone, tank), 6.0) != [] end, 3_000), "from a compactor on the player"

      eye = hd(creatures_of(zone, 66_021, Robomination.eye_at(), 15.0)).entity.guid
      {:ok, :killed, _} = damage(zone, eye, tank, Instance.get_creature(zone, eye).entity.health + 1)
      fire(zone, Robomination, boss, :on_timer, [:maze_check, nil])
      assert sstate(zone, Robomination, boss).maze == nil
      assert eventually(fn -> sstate(zone, Robomination, boss).phase == 2 end, 2_000), "the second phase"
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:ok, :damaged, _} = damage(zone, boss, tank, 10)

      # 50 %: the second maze, ended by the clock
      health_pct(zone, boss, tank, 49)
      assert eventually(fn -> sstate(zone, Robomination, boss).maze != nil end, 2_000)
      assert sstate(zone, Robomination, boss).mazes == 2
      fire(zone, Robomination, boss, :on_timer, [:maze_end, nil])
      assert eventually(fn -> sstate(zone, Robomination, boss).phase == 3 end, 2_000)
      drain_packets()
    end

    test "the Arms come every 45 s and the Crush falls from a compactor on the player" do
      zone = raid_zone()
      tank = join(zone, {-4.0, -203.0, -1320.0})
      boss = unit(zone, @robomination, @robo_at)
      pull(zone, Robomination, boss, tank)
      fire(zone, Robomination, boss, :on_timer, [{:ability, 0}, nil])
      # (at once, or half a second later when he is in the middle of a swing: `Encounter` tries again)
      assert_action(zone, {:cast, _, 75_120, _})
      assert eventually(fn -> creatures_of(zone, 73_310, position_of(zone, tank), 6.0) != [] end, 3_000)
      fire(zone, Robomination, boss, :on_timer, [{:ability, 4}, nil])
      assert eventually(fn -> creatures_of(zone, 66_084, @robo_at, 60.0) != [] end, 3_000), "a Cannon Arm"
      arm = hd(creatures_of(zone, 66_084, @robo_at, 60.0)).entity.guid
      assert eventually(fn -> Instance.get_creature(zone, arm).entity.max_health == 2_900_000 end, 3_000), "its own health"
      drain_packets()
    end
  end

  describe "the Redmoon Engineers" do
    test "four cores at 30 %; Engine Heat grows with their health and loses the challenge at 60 %; the meltdown kills; Rocket Jump moves an Engineer on; a death supercharges the other" do
      zone = raid_zone()
      tank = join(zone, {290.0, -212.7, -830.0})
      wil = unit(zone, @wilbargh, @wilbargh_at, 40.0)
      orv = unit(zone, @orvulgh, @orvulgh_at, 40.0)

      for {id, i} <- Enum.with_index(Engineers.cores()) do
        {x, y, z} = Engineers.core_position(i)
        assert eventually(fn -> creatures_of(zone, id, {x, y, z}, 4.0) != [] end, 3_000), "core #{id}"
      end

      core = hd(creatures_of(zone, 66_050, Engineers.core_position(0), 4.0)).entity.guid
      assert eventually(fn -> abs(pct_of(zone, core) - 30.0) < 1.0 end, 3_000), "a core starts at 30 %"

      pull(zone, Engineers, wil, tank)
      pull(zone, Engineers, orv, tank)

      fire(zone, Engineers, wil, :on_timer, [:heat, nil])
      assert_in_delta sstate(zone, Engineers, wil).heat, 1.8, 0.2
      assert eventually(fn -> status_of(zone, 5269) != nil end, 2_000), "the meter is an objective of the event"

      # the cores kept at 30 %: 359 -> 360 loses the challenge, 600 melts down
      fire(zone, Engineers, wil, :on_timer, [:heat, %{heat: 359.0}])
      assert sstate(zone, Engineers, wil).heat_lost
      assert eventually(fn -> status_of(zone, 5350) == :failed end, 3_000), "Engine Heat 60 %"

      fire(zone, Engineers, wil, :on_timer, [:rev, nil])
      assert eventually(fn -> pct_of(zone, core) > 30.0 end, 3_000), "Rev Up heals the core on its platform"

      fire(zone, Engineers, wil, :on_timer, [:jump, nil])
      assert 83_783 in casts(zone)
      assert sstate(zone, Engineers, wil).platform == 1

      fire(zone, Engineers, orv, :on_signal, ["partner_down", %{}])
      assert 84_153 in casts(zone), "Supercharger"
      assert_action(zone, {:set_damage_scale, :self, 2.0})

      fire(zone, Engineers, wil, :on_timer, [:heat, %{heat: 599.9}])
      assert sstate(zone, Engineers, wil).melted
      assert eventually(fn -> not alive?(zone, tank) end, 3_000), "the meltdown"
      drain_packets()
    end

    test "supercharged by his partner's fall, an Engineer has his own damage again after a wipe" do
      zone = raid_zone()
      tank = join(zone, {290.0, -212.7, -830.0})
      orv = unit(zone, @orvulgh, @orvulgh_at, 40.0)
      # (his damage-dealt multipliers; none of his own is 1.0)
      multipliers = fn ->
        own = Map.get(Instance.get_creature(zone, orv).entity, :properties) || %{}
        Map.new([141, 142, 143], &{&1, own[&1] || 1.0})
      end

      before = multipliers.()

      pull(zone, Engineers, orv, tank)
      fire(zone, Engineers, orv, :on_signal, ["partner_down", %{}])
      assert multipliers.() != before
      {:ok, _} = Instance.leave(zone, tank)
      assert eventually(fn -> sstate(zone, Engineers, orv).phase == nil end, 10_000), "the wipe"
      assert multipliers.() == before
      drain_packets()
    end
  end

  describe "the Redmoon Engineers after a wipe" do
    test "one whose partner died before it is supercharged at the pull; with both standing neither is" do
      zone = raid_zone()
      # (between the two, inside the leash of both)
      tank = join(zone, {290.0, -212.7, -915.0})
      wil = unit(zone, @wilbargh, @wilbargh_at, 40.0)
      orv = unit(zone, @orvulgh, @orvulgh_at, 40.0)
      pull(zone, Engineers, orv, tank)
      refute sstate(zone, Engineers, orv).partner_down

      {:ok, :killed, _} =
        damage(zone, wil, tank, Instance.get_creature(zone, wil).entity.health + 1)

      assert eventually(fn -> sstate(zone, Engineers, orv).partner_down end, 3_000)

      fire(zone, Engineers, orv, :on_evade, [])
      refute sstate(zone, Engineers, orv).partner_down

      refute match?(
               %{entity: %{health: health}} when health > 0,
               Instance.get_creature(zone, wil)
             )

      fire(zone, Engineers, orv, :on_enter_combat, [tank])
      assert sstate(zone, Engineers, orv).partner_down
      assert script_errors(zone) == []
      drain_packets()
    end
  end

  describe "Mordechai Redmoon" do
    test "at 85 % the airlock opens: four anchors, the boss can't be hurt, junk flies; whoever no anchor holds is lost when it closes" do
      zone = raid_zone()
      [{ax, ay, az} | _] = Mordechai.anchors()
      held = join(zone, {ax + 1.0, ay, az}, 7_701)
      lost = join(zone, {ax + 25.0, ay, az}, 7_702)
      boss = unit(zone, @mordechai, @mordechai_at)
      pull(zone, Mordechai, boss, held)

      health_pct(zone, boss, held, 84)
      assert eventually(fn -> sstate(zone, Mordechai, boss).airlock != nil end, 2_000), "the airlock at 85 %"
      assert eventually(fn -> length(creatures_of(zone, 66_056, @mordechai_at, 60.0)) == 4 end, 3_000), "four anchors"
      assert eventually(fn -> Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:error, :invulnerable} = damage(zone, boss, held, 10)

      fire(zone, Mordechai, boss, :on_timer, [:junk, nil])
      assert 85_586 in casts(zone), "Hurtling Junk"

      fire(zone, Mordechai, boss, :on_timer, [:depressurize, nil])
      assert eventually(fn -> not alive?(zone, lost) end, 3_000), "outside every anchor's safe zone"
      assert alive?(zone, held)
      assert sstate(zone, Mordechai, boss).airlock == nil
      assert eventually(fn -> sstate(zone, Mordechai, boss).phase == 2 end, 2_000), "the fight goes on"
      assert eventually(fn -> creatures_of(zone, 66_056, @mordechai_at, 60.0) == [] end, 3_000), "the anchors go"
      assert {:ok, :damaged, _} = damage(zone, boss, held, 10)

      # 60 %: the second airlock
      health_pct(zone, boss, held, 59)
      assert eventually(fn -> sstate(zone, Mordechai, boss).airlocks == 2 end, 2_000)
      drain_packets()
    end
  end

  describe "Star-Eater the Voracious" do
    test "85 %: Chaos Orbs; 65 %: the Supernova behind the Astral Shield, broken by touching the Shards, ended by an interrupt in time" do
      zone = raid_zone()
      tank = join(zone, {-4.3, 351.2, 480.0})
      boss = unit(zone, @star_eater, @star_eater_at)
      pull(zone, StarEater, boss, tank)

      health_pct(zone, boss, tank, 84)
      assert eventually(fn -> sstate(zone, StarEater, boss).orb_events == 1 end, 2_000), "the orbs at 85 %"
      assert eventually(fn -> length(creatures_of(zone, 73_611, @star_eater_at, 60.0)) == 1 end, 3_000), "one orb the first time"
      assert 85_578 in casts(zone)
      assert eventually(fn -> sstate(zone, StarEater, boss).phase == 2 end, 2_000)
      # The orb goes, and who stands beside it keeps their health, as everybody does.
      %{entity: %{position: {ox, oy, oz}}} = hd(creatures_of(zone, 73_611, @star_eater_at, 60.0))
      near = join(zone, {ox + 3.0, oy, oz}, 7_703)
      far = join(zone, {ox + 40.0, oy, oz}, 7_704)
      join_fight(zone, boss, [near, far])
      share = fn guid -> {:ok, e} = Instance.get_entity(zone, guid); e.health / e.max_health end
      fire(zone, StarEater, boss, :on_timer, [:orbs_end, nil])
      assert eventually(fn -> creatures_of(zone, 73_611, @star_eater_at, 60.0) == [] end, 3_000)
      assert share.(near) == 1.0
      assert share.(far) == 1.0
      refute 85_585 in casts(zone), "the Chaos Nova, which reaches the whole deck"
      # He fights on.
      assert Instance.get_creature(zone, boss).ai.state == :combat

      health_pct(zone, boss, tank, 64)
      assert eventually(fn -> sstate(zone, StarEater, boss).nova != nil end, 2_000), "the Supernova at 65 %"
      assert 85_642 in casts(zone)
      assert eventually(fn -> length(creatures_of(zone, 73_661, @star_eater_at, 40.0)) == 4 end, 3_000), "four Astral Shards"
      assert {:error, :invulnerable} = damage(zone, boss, tank, 10)

      # a player standing at each shard takes a stack off
      for shard <- creatures_of(zone, 73_661, @star_eater_at, 40.0) do
        Instance.player_moved(zone, tank, shard.entity.position, {0.0, 0.0, 0.0})
        Process.sleep(150)
        fire(zone, StarEater, boss, :on_timer, [:shard_check, nil])
      end

      assert sstate(zone, StarEater, boss).nova.shield == 0, "the shield is down"
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert Instance.get_creature(zone, boss).interrupt_armor == 0, "the window is open"

      fire(zone, StarEater, boss, :on_interrupted, [[85_642]])
      assert sstate(zone, StarEater, boss).nova == nil
      assert eventually(fn -> sstate(zone, StarEater, boss).phase == 3 end, 2_000)
      assert eventually(fn -> creatures_of(zone, 73_661, @star_eater_at, 40.0) == [] end, 3_000), "the shards go"
      refute status_of(zone, 5352) == :failed
      assert {:ok, :damaged, _} = damage(zone, boss, tank, 10)
      drain_packets()
    end

    test "a Supernova that completes kills the raid and loses the challenge; one interrupted late loses it too" do
      zone = raid_zone()
      tank = join(zone, {-4.3, 351.2, 480.0})
      boss = unit(zone, @star_eater, @star_eater_at)
      pull(zone, StarEater, boss, tank)
      health_pct(zone, boss, tank, 64)
      assert eventually(fn -> sstate(zone, StarEater, boss).nova != nil end, 2_000)

      fire(zone, StarEater, boss, :on_timer, [:nova_wipe, nil])
      assert eventually(fn -> not alive?(zone, tank) end, 3_000), "the wipe"
      assert eventually(fn -> status_of(zone, 5352) == :failed end, 3_000)
      assert sstate(zone, StarEater, boss).nova == nil
      drain_packets()
    end
  end

  describe "the Starmap" do
    test "an asteroid every 26 s and a World Ender at 52 s fly at the sun; one that arrives hits it (Deep Impact) and loses the challenge; at 75 % the sun's beam takes a planet" do
      zone = raid_zone()
      tank = join(zone, {-60.0, -95.0, 340.0})
      fire(zone, Raid, nil, :on_activate, [%{guid: tank, name: "Scripted"}, %{creature_id: 73_622}, :interact])
      sun = unit(zone, @sun, @starmap_at, 10.0)
      pull(zone, Starmap, sun, tank)

      fire(zone, Starmap, sun, :on_timer, [:asteroid, nil])
      assert eventually(fn -> map_size(sstate(zone, Starmap, sun).flights) == 1 end, 2_000)
      assert eventually(fn -> creatures_of(zone, 66_233, @starmap_at, 100.0) != [] end, 3_000), "a Rogue Asteroid on the ring"
      fire(zone, Starmap, sun, :on_timer, [:ender, nil])
      assert eventually(fn -> creatures_of(zone, 66_234, @starmap_at, 100.0) != [] end, 3_000), "a World Ender"

      # the Ender is killed on the way; the asteroid is let in
      ender = hd(creatures_of(zone, 66_234, @starmap_at, 100.0)).entity.guid
      {:ok, :killed, _} = damage(zone, ender, tank, Instance.get_creature(zone, ender).entity.health + 1)
      rock = hd(creatures_of(zone, 66_233, @starmap_at, 100.0)).entity.guid
      :ok = Instance.update_creature(zone, rock, &put_in(&1.entity.position, {-76.0, -95.0, 357.0}))
      fire(zone, Starmap, sun, :on_timer, [:flights, nil])
      assert sstate(zone, Starmap, sun).impacts == 1
      assert 75_728 in casts(zone), "Deep Impact"
      assert eventually(fn -> status_of(zone, 5353) == :failed end, 3_000)
      assert sstate(zone, Starmap, sun).flights == %{}

      health_pct(zone, sun, tank, 74)
      assert eventually(fn -> sstate(zone, Starmap, sun).events == 1 end, 2_000), "the first Catastrophic Solar Event"
      assert 87_547 in casts(zone)
      fire(zone, Starmap, sun, :on_timer, [{:kill_planet, 66_166}, nil])
      assert eventually(fn -> creatures_of(zone, 66_166, @starmap_at, 100.0) == [] end, 3_000), "Vulpes Nix is gone"
      assert eventually(fn -> sstate(zone, Starmap, sun).phase == 2 end, 2_000)
      drain_packets()
    end
  end

  describe "Laveka the Dark-Hearted" do
    test "at 75 % a barrier and twenty-five Apparitions; their death (or 45 s) drops it and the fight goes on; the next barrier is at 50 %" do
      zone = raid_zone()
      tank = join(zone, {-723.7, 186.8, -250.0})
      boss = unit(zone, @laveka, @laveka_at)
      pull(zone, Laveka, boss, tank)

      health_pct(zone, boss, tank, 74)
      assert eventually(fn -> sstate(zone, Laveka, boss).barrier != nil end, 2_000), "the barrier at 75 %"
      assert 75_591 in casts(zone), "Cacophony of Souls"
      assert eventually(fn -> length(creatures_of(zone, 65_998, @laveka_at, 40.0)) == 25 end, 3_000), "twenty-five Apparitions"
      assert eventually(fn -> Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:error, :invulnerable} = damage(zone, boss, tank, 10)
      one = hd(creatures_of(zone, 65_998, @laveka_at, 40.0)).entity.guid
      assert eventually(fn -> Instance.get_creature(zone, one).entity.max_health == 800_000 end, 3_000), "its own health"

      fire(zone, Laveka, boss, :on_timer, [:ghost_check, nil])
      assert sstate(zone, Laveka, boss).barrier != nil, "they live"

      for g <- creatures_of(zone, 65_998, @laveka_at, 40.0) do
        {:ok, :killed, _} = damage(zone, g.entity.guid, tank, g.entity.health + 1)
      end

      fire(zone, Laveka, boss, :on_timer, [:ghost_check, nil])
      assert sstate(zone, Laveka, boss).barrier == nil
      assert eventually(fn -> sstate(zone, Laveka, boss).phase == 2 end, 2_000)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, boss), :script_flags, %{})[:invulnerable] end, 2_000)
      assert {:ok, :damaged, _} = damage(zone, boss, tank, 10)

      health_pct(zone, boss, tank, 49)
      assert eventually(fn -> sstate(zone, Laveka, boss).barriers == 2 end, 2_000)
      assert 75_595 in casts(zone), "Rend the Spirit Veil"
      fire(zone, Laveka, boss, :on_timer, [:barrier_end, nil])
      assert sstate(zone, Laveka, boss).barrier == nil
      assert eventually(fn -> sstate(zone, Laveka, boss).phase == 3 end, 2_000)
      drain_packets()
    end
  end

  defp est_health(creature_id) do
    doc()["encounters"] |> Enum.flat_map(&(&1["creatures"] || [])) |> Enum.find_value(&if(&1["creature_id"] == creature_id, do: &1["est_max_health"]))
  end
end
