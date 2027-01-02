defmodule BezgelorWorld.Shiphand.RageLogicAxiomTest.Boss do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:boss, _data, _ctx),
    do: [{:spawn, 32_326, {-185.88, -839.06, -64.63}, %{level: 28, faction: 233, entity_type: 10}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Shiphand.RageLogicAxiomTest do
  @moduledoc """
  Axiom's control room in Rage Logic (`Scripts.RageLogicAxiom`): his entrance, played to each player before he attacks anyone, and
  what his Smash N' Trash brings down: the falling debris, measured on players at the places it falls on, and the Trash Crawlers.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Cinematic.RageLogicBossIntro
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Scripts.{RageLogic, RageLogicAxiom, RageLogicSpeeders}
  alias BezgelorWorld.Zone.Instance

  @event 214
  @axiom 32_326
  @crawler 43_879
  @debris 43_815

  defp health(zone, guid), do: zone |> Instance.get_entity(guid) |> elem(1) |> Map.get(:health)
  defp flags(zone, guid), do: Instance.get_creature(zone, guid).script_flags
  defp all(zone, id), do: creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0)

  test "nobody can hit him before the group is in his room; his entrance plays for each, and he waits until the last has seen or skipped it" do
    zone =
      start_zone(
        scripts: [
          {:map, :all, RageLogic, nil},
          {:map, :all, RageLogicAxiom, nil},
          {:map, :all, RageLogicSpeeders, nil},
          {:public_event, [@event], RageLogic.Event, nil}
        ]
      )

    [first, second] = players = for id <- [7_731, 7_732], do: enter_sturdy(zone, connection(), position: wl(24_962), id: id)
    assert eventually(fn -> event(zone, 213) end, 3_000)
    advance(zone, 213, 781)
    assert eventually(fn -> match?(%{status: :active}, event(zone, @event)) end, 10_000)
    gather = fn at -> for p <- players, do: move(zone, p, wl(at)) end
    for {id, n} <- [{783, 50}, {784, 3}], do: advance(zone, @event, id, n)
    await_status(zone, @event, 786, :active)
    gather.(36_417)
    for {id, n} <- [{787, 6}, {789, 20}, {1529, 1}], do: (await_status(zone, @event, id, :active); advance(zone, @event, id, n))
    await_status(zone, @event, 790, :active)
    gather.(24_994)
    # (the arrival is over for both)
    for p <- players, do: Instance.cinematic_state(zone, p, 3)
    assert eventually(fn -> count_of(zone, @axiom) == 1 end, 10_000)
    # (the Trash Crawlers come in the fight)
    assert count_of(zone, @crawler) == 0

    # In the room, at his feet.
    [%{entity: %{guid: axiom, position: {x, y, z}}}] = all(zone, @axiom)
    # Nobody has been there yet: a hit that would kill him does nothing, and no spell takes him as a target.
    assert %{status: :inactive} = objective(zone, @event, 791)
    assert eventually(fn -> match?(%{passive: true, untargetable: true}, flags(zone, axiom)) end, 1_000)
    full = Instance.get_creature(zone, axiom).entity.health
    assert {:error, :invulnerable} = damage(zone, axiom, first, 100_000_000)
    assert Instance.get_creature(zone, axiom).entity.health == full

    gather.(51_033)
    for p <- players, do: assert_action(zone, {:cinematic, ^p, RageLogicBossIntro})
    assert eventually(fn -> match?(%{passive: true, invulnerable: false, untargetable: false}, flags(zone, axiom)) end, 1_000)
    for p <- players, do: move(zone, p, {x - 4.0, y, z})
    before = health(zone, first)

    Instance.cinematic_state(zone, first, 3)
    assert_action(zone, {:show_to, ^first, ^axiom})
    Process.sleep(2_500)
    assert flags(zone, axiom).passive
    assert health(zone, first) == before
    refute Enum.any?(actions(zone), &match?({_, {:show_to, ^second, ^axiom}}, &1))

    Instance.cinematic_state(zone, second, 3)
    assert eventually(fn -> not flags(zone, axiom).passive end, 1_000)
    assert {:ok, :damaged, _} = damage(zone, axiom, first, 1)
    move(zone, first, {x - 3.0, y, z})
    assert eventually(fn -> health(zone, first) < before end, 12_000)
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  test "Smash N' Trash: debris on four of the nine places takes a fifth of the health there, once, and two crawlers come out of it" do
    spec =
      Registry.lookup(:creature, @axiom)
      |> Enum.find_value(fn {_m, s} -> if is_map(s) and Map.has_key?(s, :abilities), do: s end)

    [smash] = for a <- spec.abilities, a.spell4_id == 43_502, do: %{a | index: 0, first_ms: 500, every_ms: 60_000, jitter_ms: 0, phases: nil}
    spec = %{spec | abilities: [smash], auto_attack: false, stationary: true}

    zone =
      start_zone(scripts: [{:map, :all, __MODULE__.Boss, nil}, {:map, :all, RageLogicAxiom, nil}, {:creature, [@axiom], Encounter, spec}])

    players =
      for {at, n} <- Enum.with_index(RageLogicAxiom.debris_places()) do
        guid = enter(zone, connection(), position: at, luck: false, character: [level: 28], id: 7_740 + n)
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1_000_000, max_health: 1_000_000})
        guid
      end

    Instance.scripts(zone, {:signal_maps, :boss, nil})
    assert eventually(fn -> count_of(zone, @axiom) == 1 end, 3_000)
    [%{entity: %{guid: axiom}}] = all(zone, @axiom)
    {:ok, :damaged, _} = damage(zone, axiom, hd(players), 1)

    # The lowest each one's health gets, and the units, over the next five seconds.
    {low, debris} = watch(zone, players, 5_000, %{}, 0)
    lost = for p <- players, do: 1_000_000 - low[p]
    IO.puts("\nSmash N' Trash, lost of 1,000,000 at each of the nine places: #{inspect(lost)}")
    assert debris == 4
    # (a player may deflect a hit; the one at his feet takes the blow too)
    hit = Enum.count(lost, &(&1 > 150_000))
    assert hit in 3..4, inspect(lost)
    assert Enum.all?(lost, &(&1 < 230_000)), inspect(lost)
    # (his blow at the one at his feet, the crawlers' swings: less than a hundredth)
    assert Enum.count(lost, &(&1 < 10_000)) == 9 - hit, inspect(lost)

    # The metal is gone; two crawlers fight on.
    assert eventually(fn -> count_of(zone, @debris) == 0 end, 3_000)
    assert [%{entity: %{faction: 233, level: 28}}, _] = all(zone, @crawler)

    # No more than four of them at once, however often he strikes.
    for _ <- 1..3 do
      trigger(zone, "RageLogicAxiom", :on_timer, [:crawlers, Enum.take(RageLogicAxiom.debris_places(), 2)])
      Process.sleep(100)
    end

    assert count_of(zone, @crawler) == 4

    # He gives up the fight: the next try begins without them.
    trigger(zone, "RageLogicAxiom", :on_unit_evade, [%{creature_id: @axiom}])
    assert eventually(fn -> count_of(zone, @crawler) == 0 end, 2_000)
    assert script_errors(zone) == []
    assert_packets_accepted()
  end

  defp watch(_zone, _players, left, low, debris) when left <= 0, do: {low, debris}

  defp watch(zone, players, left, low, debris) do
    low = for p <- players, into: %{}, do: {p, min(health(zone, p), Map.get(low, p, 1_000_000))}
    debris = max(debris, count_of(zone, @debris))
    Process.sleep(20)
    watch(zone, players, left - 20, low, debris)
  end
end
