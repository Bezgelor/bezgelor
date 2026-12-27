defmodule BezgelorWorld.Shiphand.RageLogicVentsTest.Boss do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:boss, _data, _ctx),
    do: [{:spawn, 32_326, {0.0, 0.0, 0.0}, %{level: 28, faction: 691}}]

  def on_signal(:puddle, _data, _ctx), do: [{:spawn, 32_377, {0.0, 0.0, 0.0}, %{level: 28, faction: 1008}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Shiphand.RageLogicVentsTest do
  @moduledoc """
  Rage Logic (world 1627): the fire out of the factory's pipes (`Scripts.RageLogicVents`), the teleporter on the map's own prop,
  what Axiom's attacks deal, and the Escape Pods of his control room as the way out.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, HeldHazards}
  alias BezgelorWorld.Scripts.{RageLogic, RageLogicAxiom, RageLogicExit, RageLogicSpeeders, RageLogicVents}
  alias BezgelorWorld.Zone.Instance

  @event 214
  @valve 44_172
  @lid 22_494
  @layout 1_346_535
  @pod 44_977
  @scripts [
    {:map, :all, RageLogic, nil},
    {:map, :all, RageLogicAxiom, nil},
    {:map, :all, RageLogicSpeeders, nil},
    {:map, :all, RageLogicVents, nil},
    {:public_event, [@event], RageLogic.Event, nil},
    {:spell, [35_940], RageLogicExit, nil}
  ]

  defp zone(more \\ []), do: start_zone(scripts: @scripts ++ more)
  defp all(zone, id), do: creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0)

  defp health(zone, guid) do
    {:ok, e} = Instance.get_entity(zone, guid)
    e.health
  end

  defp open?(lid), do: {12, 2, 4} in ServerEntityCreate.from_creature(lid).stats
  defp now, do: System.monotonic_time(:millisecond)

  test "every vent of the factory opens at its own time and blows fire the way its pipe points, then shuts" do
    zone = zone()

    assert eventually(
             fn -> count_of(zone, @valve) == 7 end,
             3_000
           )

    lids = zone |> all(@lid) |> Enum.filter(&(&1.entity.display_info == 24_987))
    prop = &Bitwise.bsr(ServerEntityCreate.from_creature(&1).active_prop_id, 32)
    names = Map.new(lids, &{&1.entity.guid, prop.(&1)})
    assert Enum.sort(Map.values(names)) == [599, 600, 602, 604, 605, 607, 608]

    assert Enum.all?(
             lids,
             &(Bitwise.band(ServerEntityCreate.from_creature(&1).active_prop_id, 0xFFFFFFFF) ==
                 @layout)
           )

    refute Enum.any?(lids, &open?/1)

    # The flames leave a valve at its model's attachment 21. Of a wall's short pipe that is 0.08 m right, 0.44 m under and 2.12 m
    # before its place, and looks forwards; of the floor's invisible unit it is the unit's place, and looks up. Upright, both: the
    # client keeps a unit so.
    valves = all(zone, @valve)
    assert Enum.all?(valves, &match?({_, pitch, roll} when pitch == 0 and roll == 0, &1.entity.rotation))
    {pipes, floor} = Enum.split_with(valves, &(&1.entity.display_info == 24_085))

    flames =
      for %{entity: %{position: {x, y, z}, rotation: {yaw, _, _}}} <- pipes do
        {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
        {{x + 0.08 * cos - 2.12 * sin, y - 0.44, z - 0.08 * sin - 2.12 * cos}, {-sin, -cos}}
      end

    # A metre behind the middle of the vent, on the pipe's axis: 1 m on along the flames is the vent.
    for {{vx, vy, vz}, floor_before} <- [
          {{96.24, -810.93, 178.0}, {95.86, 176.55}},
          {{22.16, -811.99, -68.67}, {21.34, -67.41}},
          {{17.41, -811.99, 16.15}, {16.26, 15.19}}
        ] do
      assert {_, {dx, dz}} =
               Enum.find(flames, fn {{x, y, z}, {dx, dz}} ->
                 abs(x + dx - vx) < 0.01 and abs(y - vy) < 0.01 and abs(z + dz - vz) < 0.01
               end)

      # (and that way is out of the pipe: the floor before it is there)
      {fx, fz} = floor_before
      assert (fx - vx) * dx + (fz - vz) * dz > 1.4
    end

    # Out of the floor: in the middle of the vent, no higher than its lid.
    assert Enum.sort(for(%{entity: %{position: at, display_info: 27_557}} <- floor, do: at)) ==
             [{-43.24, -816.1, -114.42}, {-27.37, -816.77, -46.52}, {52.77, -823.13, 102.21}, {94.32, -779.99, -40.5}]

    # In the wedge of the pipe at x 96, on the floor 6 m down the flames' way, and beside it; and on a vent in the floor.
    {x, y, z} = {95.86, -816.4, 176.55}
    {yaw, conn} = {14.5 * :math.pi() / 180, connection()}
    for unit <- lids ++ valves, do: CreatureViewers.add(unit.entity.guid, conn)

    [ahead, beside, above] =
      for {at, n} <- [
            {{x - 6 * :math.sin(yaw), y, z - 6 * :math.cos(yaw)}, 1},
            {{x + 6 * :math.cos(yaw), y, z - 6 * :math.sin(yaw)}, 2},
            {{55.0, -823.0, 102.2}, 3}
          ],
          do:
            enter_sturdy(zone, if(n == 1, do: conn, else: connection()),
              position: at,
              id: 7_710 + n
            )

    flush()
    seen = watch(zone, [ahead, beside, above], now(), 21_000, [])

    opened = fn n -> for {t, :lid, guid, :open} <- seen, names[guid] == n, do: t end
    shut = fn n -> for {t, :lid, guid, :shut} <- seen, names[guid] == n, do: t end
    # No two together.
    first = for n <- [600, 599, 602, 605, 604], do: hd(opened.(n))
    assert Enum.all?(Enum.zip(first, tl(first)), fn {a, b} -> b - a > 1_000 end), inspect(first)

    [open, again] = opened.(600)
    assert_in_delta again - open, 12_500, 300
    assert_in_delta hd(shut.(600)) - open, 6_000, 300
    [floor_open] = opened.(599)
    assert_in_delta hd(shut.(599)) - floor_open, 7_500, 300

    # The flames burn as long as the vent is open: from the cast's start (the wall's: 2 s later) to its end.
    lasts = fn spell ->
      {from, id} =
        Enum.find_value(seen, fn
          {t, :start, id, s} -> s == spell && {t, id}
          _ -> nil
        end)

      Enum.find_value(seen, fn
        {t, :finish, ^id} -> t
        _ -> nil
      end) - from
    end

    assert_in_delta lasts.(43_808), 7_500, 300
    assert_in_delta lasts.(36_182), 7_000, 300

    # Burnt are the one in the wedge, for half their health (before the armour), once the vent is open, and the one on the
    # floor's vent, for a fifth; nobody beside. While the place is held both burn for its share of that. A player deflects a hit
    # now and then: the next one burns, 0.5 s later in the wedge and 1 s later on the floor.
    [{burnt, _, _, lost} | _] = for {_, :hit, ^ahead, _} = hit <- seen, do: hit
    assert burnt > open and burnt - open < 2_100
    held = HeldHazards.place_hazard(1627, "normal")
    # (of `enter_sturdy`'s 1,000,000,000)
    half = 500_000_000 * held
    assert lost > half * 0.8 and lost < half * 1.1, inspect(lost)
    [{scorched, _, _, column} | _] = for {_, :hit, ^above, _} = hit <- seen, do: hit
    assert scorched > floor_open and scorched - floor_open < 3_100
    fifth = 200_000_000 * held
    assert column > fifth * 0.8 and column < fifth * 1.1, inspect(column)
    assert for({_, :hit, ^beside, _} = hit <- seen, do: hit) == []
    # (and nobody is knocked over before it burns)
    assert for({_, :knocked_down} = hit <- seen, do: hit) == []

    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  # What happens in the zone, `{ms, event...}`, looked at every 20 ms.
  defp watch(zone, players, since, ms, seen, last \\ %{}) do
    t = now() - since
    health = Map.new(players, &{&1, health(zone, &1)})

    hits =
      for {p, h} <- health, h < Map.get(last, p, h) do
        # One hit is enough: out of the fire.
        move(zone, p, {300.0, -816.0, 300.0})
        {t, :hit, p, last[p] - h}
      end

    seen = seen ++ packets(t) ++ hits
    Process.sleep(20)
    if t < ms, do: watch(zone, players, since, ms, seen, health), else: seen
  end

  defp packets(t) do
    receive do
      {:sent, :server_entity_stand_state, <<unit::little-32, state, _::binary>>, _} ->
        [{t, :lid, unit, if(state == 4, do: :open, else: :shut)} | packets(t)]

      {:sent, :server_spell_start, <<id::little-32, spell::little-16, _::binary>>, _} ->
        [{t, :start, id, spell} | packets(t)]

      {:sent, :server_spell_finish, <<id::little-32>>, _} ->
        [{t, :finish, id} | packets(t)]

      {:sent, :server_entity_cc_state_set, _, _} ->
        [{t, :knocked_down} | packets(t)]

      {:sent, _, _, _} ->
        packets(t)
    after
      0 -> []
    end
  end

  test "the way out: once Axiom's event is over an Escape Pod shows the player who uses it the departure and takes them out, and only that one" do
    zone = zone()
    player = enter_sturdy(zone, connection(), position: wl(24_962), id: 7_713)
    other = enter_sturdy(zone, connection(), position: wl(24_962), id: 7_714)
    assert eventually(fn -> event(zone, 213) end, 3_000)
    advance(zone, 213, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    assert count_of(zone, @pod) == 0

    assert :ok = activity(zone, {:stop, @event, :success})
    assert eventually(fn -> count_of(zone, @pod) == 2 end, 5_000)
    pods = Enum.sort_by(all(zone, @pod), &(-elem(&1.entity.position, 0)))

    assert Enum.map(pods, &ServerEntityCreate.from_creature(&1).active_prop_id) ==
             for(prop <- [6861, 6862], do: prop * 4_294_967_296 + 1_343_232)

    pod = hd(pods)
    {x, y, z} = pod.entity.position
    move(zone, player, {x - 2.0, y, z})
    flush()
    Instance.activate_unit(zone, player, pod.entity.guid, :cast, 1)
    # (the client asks whether to leave)
    assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 2_000
    refute Enum.any?(actions(zone), &match?({_, {:leave_instance, _}}, &1))
    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)
    # They see the departure to its end, or skip it, and are out.
    assert_action(zone, {:cinematic, ^player, BezgelorWorld.Cinematic.RageLogicDeparture})
    Process.sleep(500)
    refute Enum.any?(actions(zone), &match?({_, {:leave_instance, _}}, &1))
    Instance.cinematic_state(zone, player, 3)
    assert_action(zone, {:leave_instance, ^player})
    refute Enum.any?(actions(zone), &match?({_, {:leave_instance, ^other}}, &1))
    assert_packets_accepted()
  end

  test "Axiom deals the retail formula's damage: his attacks, measured on a player without armour" do
    # (his document's scale, whatever the place is held at: `Script.HeldHazards`)
    spec = axiom(%{places: %{}, bosses: %{}, hazards: %{}})
    assert spec.tuning["normal"].damage_scale == 1.0

    hits =
      for ability <- [nil, "Exterminate", "Missile Swarm", "Liquefy", "Smash N' Trash"],
          do: {ability || "auto attack", measure(spec, ability)}

    IO.puts(for {name, amounts} <- hits, do: "\nAxiom, #{name}: #{inspect(amounts)}")

    for {name, amounts} <- hits,
        do: assert(Enum.max(amounts, fn -> 0 end) > 300, "#{name}: #{inspect(amounts)}")
  end

  @tag timeout: 120_000
  test "while Axiom's damage is held, what he throws hits for that share of it" do
    held = axiom(HeldHazards.all())
    full = axiom(%{places: %{}, bosses: %{}, hazards: %{}})

    for name <- ["Exterminate", "Missile Swarm"] do
      scale = Enum.find(held.abilities, &(&1.name == name)).hazard.damage_scale
      assert scale == HeldHazards.all().hazards[Enum.find(held.abilities, &(&1.name == name)).spell4_id]
      {now, retail} = {Enum.max(measure(held, name)), Enum.max(measure(full, name))}
      # (a hit varies from 95 to 103 %)
      assert_in_delta now, retail * scale, retail * scale * 0.12, "#{name}: #{now} held, #{retail} full, scale #{scale}"
    end
  end

  @tag timeout: 120_000
  test "an electrified puddle shocks for a fifth of the health every 2 s, for its share of that while the place is held" do
    boss = {:map, :all, __MODULE__.Boss, nil}

    for {name, instance, scripts, scale} <- [
          {"the client's own", nil, [boss], 1.0},
          {"normal", nil, [boss, {:map, :all, RageLogicVents, nil}], HeldHazards.place_hazard(1627, "normal")},
          {"veteran", %{kind: :expedition, owner: nil, difficulty: 1, defeated: []}, [boss, {:map, :all, RageLogicVents, nil}],
           HeldHazards.place_hazard(1627, "veteran")}
        ] do
      zone = start_zone([scripts: scripts] ++ if(instance, do: [instance: instance], else: []))
      Instance.scripts(zone, {:signal_maps, :puddle, nil})
      assert eventually(fn -> count_of(zone, 32_377) == 1 end, 3_000), inspect(script_errors(zone), limit: 20)

      player = enter(zone, connection(), position: {40.0, 0.0, 0.0}, luck: false, character: [level: 28])

      :ok =
        Instance.update_entity(zone, player, fn p ->
          Map.put(%{p | health: 1_000_000, max_health: 1_000_000}, :properties, %{33 => 0.0, 101 => 0.0, 105 => 1.0})
        end)

      move(zone, player, {0.5, 0.0, 0.0})
      shocks = drops(zone, player, 1_000_000, now() + 5_000, [])
      IO.puts("\nElectrified Puddle, #{name}: lost of 1,000,000 in 5 s: #{inspect(shocks)}")

      # (a hit varies from 95 to 103 %)
      assert length(shocks) in 2..3, "#{name}: #{inspect(shocks)}"
      for lost <- shocks, do: assert_in_delta(lost, 200_000 * scale, 200_000 * scale * 0.12, "#{name}: #{inspect(shocks)}")
      assert script_errors(zone) == []
    end
  end

  # Axiom's encounter with what is held of it.
  defp axiom(held) do
    Enum.find_value(EncounterSpec.load_instance_encounters(held), fn {_source, s} -> s.creature_id == 32_326 && s end)
  end

  # What one attack of Axiom takes off a player at his feet, each drop of the health on its own (read every 10 ms for 9 s).
  defp measure(spec, name) do
    abilities =
      for a <- spec.abilities,
          a.name == name,
          do: %{a | index: 0, first_ms: 500, every_ms: 20_000, jitter_ms: 0, phases: nil}

    spec = %{spec | abilities: abilities, auto_attack: name == nil, stationary: true}

    zone =
      start_zone(
        scripts: [{:map, :all, __MODULE__.Boss, nil}, {:creature, [32_326], Encounter, spec}]
      )

    player =
      enter(zone, connection(),
        position: {2.0, 0.0, 0.0},
        health: 10_000_000,
        luck: false,
        character: [level: 28]
      )

    # (never hit critically, BaseAvoidCritChance 105: Axiom crits for 1.3 times the hit now and then, and one crit among a few
    # hits would pass for another damage scale)
    :ok =
      Instance.update_entity(zone, player, fn p ->
        Map.put(%{p | health: 10_000_000, max_health: 10_000_000}, :properties, %{33 => 0.0, 101 => 0.0, 105 => 1.0})
      end)

    Instance.scripts(zone, {:signal_maps, :boss, nil})

    assert eventually(fn -> count_of(zone, 32_326) == 1 end, 3_000),
           inspect(script_errors(zone), limit: 20)

    boss = hd(all(zone, 32_326))
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, player, 1)
    drops(zone, player, health(zone, player), now() + 9_000, [])
  end

  defp drops(zone, player, last, until, acc) do
    Process.sleep(10)
    current = health(zone, player)
    acc = if current < last, do: [last - current | acc], else: acc
    if now() < until, do: drops(zone, player, current, until, acc), else: Enum.reverse(acc)
  end
end
