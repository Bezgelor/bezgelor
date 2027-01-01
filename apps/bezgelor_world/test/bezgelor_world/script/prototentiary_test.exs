defmodule BezgelorWorld.Script.PrototentiaryTest do
  @moduledoc """
  The stealth of the Ultimate Protogames' Prototentiary in a real zone, with the client oracle on every packet: the drones see who walks
  into their Detector, their alarm can be interrupted, rings and is turned off, and the traps close on who steps into them. What the
  challenges make of it is in `ultimate_protogames_test.exs`, the gate and its console in `ultimate_protogames_rooms_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.UltimateProtogames.{DetectorDrone, GirrokTrap, Prototentiary}

  @drone 68_273
  @trap 62_325
  @panel 68_916
  @guards [62_321, 62_323]
  @hall {-20_845.0, -946.0, -6_995.0}
  @sturdy 100_000_000

  defp hall do
    zone = start_zone(scripts: [{:map, :all, Prototentiary, nil}, {:creature, [@drone], DetectorDrone, nil}, {:creature, [@trap], GirrokTrap, nil}])
    Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "gatekeeper"}})
    assert eventually(fn -> length(units(zone, @drone)) == 2 and length(units(zone, @trap)) == 7 end, 3_000), "the halls are manned: #{inspect(script_errors(zone), limit: 3)}"
    zone
  end

  defp units(zone, id), do: creatures_of(zone, id, @hall, 120.0)
  defp events(zone), do: for({_, {:signal, :map, "mechanic", %{"event" => event}}} <- actions(zone), do: event)
  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)
  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp join(zone, at) do
    guid = enter(zone, connection(), position: at, character: [level: 50])
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  # In the middle of the first drone's way.
  defp in_sight do
    %{"from" => from, "to" => to} = hd(Prototentiary.stealth()["drones"])
    from |> Enum.zip(to) |> Enum.map(fn {a, b} -> (a + b) / 2 end) |> place()
  end

  test "the halls are manned once, and empty when the Warden is down" do
    zone = hall()
    Instance.scripts(zone, {:signal_maps, "boss_engaged", %{"boss" => "gatekeeper"}})
    Process.sleep(200)
    assert length(units(zone, @drone)) == 2
    Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => "warden"}})
    assert eventually(fn -> units(zone, @drone) == [] and units(zone, @trap) == [] end, 3_000)
  end

  test "a player out of sight is not seen; in the Detector a drone casts Trigger Alarm, and at its end the alarm rings and guards come" do
    zone = hall()
    player = join(zone, {-20_828.0, -946.0, -7_016.0})
    Process.sleep(600)
    assert events(zone) == [], "fifteen metres to the side"

    Instance.player_moved(zone, player, in_sight(), {0.0, 0.0, 0.0})
    assert eventually(fn -> "drone_spotted" in events(zone) and 72_111 in casts(zone) end, 15_000), "seen: #{inspect(script_errors(zone), limit: 3)}"
    refute "alarm" in events(zone), "five seconds to interrupt it"
    assert eventually(fn -> "alarm" in events(zone) end, 8_000)
    assert [panel] = units(zone, @panel)
    for id <- @guards, do: assert(length(units(zone, id)) == 1)

    trigger(zone, "Prototentiary", :on_activate, [%{name: "Scripted", guid: player}, %{creature_id: @panel, guid: panel.entity.guid}, :plain])
    assert eventually(fn -> "alarm_off" in events(zone) and units(zone, @panel) == [] end, 2_000)
    trigger(zone, "Prototentiary", :on_timer, [:guards, nil])
    for id <- @guards, do: assert(length(units(zone, id)) == 1, "no more guards once it is off")
  end

  test "guards come three times at most while the alarm rings" do
    zone = hall()
    Instance.scripts(zone, {:signal_maps, "trigger_alarm", %{}})
    for _ <- 1..4, do: trigger(zone, "Prototentiary", :on_timer, [:guards, nil])
    for id <- @guards, do: assert(length(units(zone, id)) == 3)
  end

  test "a trap closes on who steps into it, and is gone" do
    zone = hall()
    [spot | _] = Prototentiary.stealth()["traps"]
    at = place(spot)
    # (armed after its cast of 2 s)
    Process.sleep(2_500)
    player = join(zone, {elem(at, 0) + 8.0, elem(at, 1), elem(at, 2) - 8.0})
    Process.sleep(400)
    refute "trap_sprung" in events(zone)

    Instance.player_moved(zone, player, at, {0.0, 0.0, 0.0})
    assert eventually(fn -> "trap_sprung" in events(zone) end, 3_000), "closed: #{inspect(script_errors(zone), limit: 3)}"
    assert eventually(fn -> length(units(zone, @trap)) == 6 end, 4_000)
    assert Enum.count(events(zone), &(&1 == "trap_sprung")) == 1
  end

  test "the ways of the drones cross the first hall, the traps lie in the second, with a way past each" do
    %{"drones" => drones, "traps" => traps} = Prototentiary.stealth()
    for %{"from" => from, "to" => to} <- drones, do: assert(Context.distance(place(from), place(to)) > 15.0)
    for a <- traps, b <- traps, a != b, do: assert(Context.distance(place(a), place(b)) > 2 * 2.5 + 1.0, "room to walk between two traps")
    assert DetectorDrone.way(place(hd(drones)["from"])) == [place(hd(drones)["to"]), place(hd(drones)["from"])]
  end
end
