defmodule BezgelorWorld.LiveEvents.WinterfestStationRecoveryTest do
  @moduledoc """
  What ordinary play can do to a station of the SuperMall's run, and how the station comes back from it without
  a game master: a shopper who never comes to a gather, and a golden plushie that cannot be destroyed.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) and AutoMania (4526) are not in the run unless a test plays them as finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609, 4526])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.Winterfest.Gathers
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 240_000

  @mall 3094
  @event 679
  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197

  @basement 4609
  @basement_marker 49_199
  @plushies 4485
  @plushie 68_341

  @showroom_gather 4578
  @showroom_marker 49_113
  @main 4577

  defp zone(station) do
    start_zone(
      world_id: @mall,
      instance_id: 4_305,
      public_events: [Stations.with_finished(Stations.definition(), [station])],
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], Gathers, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.BargainBasement, nil},
        {:map, [@mall], BezgelorWorld.MallRunStations.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # A shopper of their own: a character id (and so a player guid) no other shopper has.
  defp shopper(zone) do
    id = 977_400_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])
  end

  defp objective(zone, id) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
    |> Map.get(:objective_states)
    |> Enum.find(&(&1.id == id))
  end

  defp status(zone, id), do: objective(zone, id).status
  defp count(zone, id), do: objective(zone, id).count

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk("objective #{id} is #{inspect(objective(zone, id))}, not #{status}")
  end

  defp alive(zone, ids) do
    for id <- ids,
        c <- creatures_of(zone, id, {0.0, 0.0, 0.0}, 100_000.0),
        c.ai.state != :dead and (c.entity.health || 0) > 0,
        do: c
  end

  # All of the run's shoppers, up to the open station.
  defp open(zone, players, gather, marker) do
    await_status(zone, @greeter, :active)
    for p <- players, do: move(zone, p, wl(@greeter_marker))
    await_status(zone, gather, :active)
    for p <- players, do: move(zone, p, wl(marker))
    await_status(zone, gather, :succeeded)
  end

  # Is the script waiting at this gather (its timer runs)?
  defp waiting?(zone, gather) do
    Enum.any?(script_list(zone), &(&1.name == "Gathers" and {:gather, gather} in &1.timers))
  end

  # One shopper at the marker, the other one idle, and the minute nearly over.
  defp last_second(zone, here, gather, marker) do
    await_status(zone, gather, :active)
    move(zone, here, wl(marker))
    assert eventually(fn -> count(zone, gather) == 1 end, 5_000)
    assert objective(zone, gather).required == 2

    assert eventually(fn -> waiting?(zone, gather) end, 3_000),
           "nothing waits at gather #{gather}"

    assert status(zone, gather) == :active

    assert :ok =
             trigger(zone, "Gathers", :on_timer, [{:gather, gather}, Gathers.patience_s() - 1])

    await_status(zone, gather, :succeeded)
  end

  test "a gather goes on without the shopper who never comes, once the others have waited a minute" do
    zone = zone(@basement)
    here = shopper(zone)
    _idle = shopper(zone)
    await_status(zone, @greeter, :active)

    # Both shoppers are members of the run (the event's area takes a player in on its tick), so the gather
    # asks for two.
    assert eventually(fn -> objective(zone, @greeter).required == 2 end, 5_000),
           "the greeter's gather asks for #{objective(zone, @greeter).required} shoppers, not 2"

    # Nobody at the marker: nothing is waited for.
    assert :ok = trigger(zone, "Gathers", :on_timer, [{:gather, @greeter}, Gathers.patience_s()])
    assert status(zone, @greeter) == :active

    move(zone, here, wl(@greeter_marker))
    assert eventually(fn -> count(zone, @greeter) == 1 end, 5_000)
    assert objective(zone, @greeter).required == 2

    # The others are given their time, and no more than that.
    started = System.monotonic_time(:millisecond)
    wait_ms = Gathers.patience_s() * 1_000
    await_status(zone, @greeter, :succeeded, wait_ms + 20_000)
    waited = System.monotonic_time(:millisecond) - started
    assert waited >= wait_ms - 5_000, "the gather waited only #{waited} ms"

    # The station's gather and the showroom's are no different (their minute is cut short here).
    last_second(zone, here, @basement, @basement_marker)
    await_status(zone, @plushies, :active)
    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @plushies}])
    last_second(zone, here, @showroom_gather, @showroom_marker)
    await_status(zone, @main, :active)
    assert script_errors(zone) == []
  end

  test "a golden plushie cannot be destroyed: a shopper's blows are refused and all forty can be touched" do
    zone = zone(@basement)
    player = shopper(zone)
    open(zone, [player], @basement, @basement_marker)
    await_status(zone, @plushies, :active)

    # Retail's plushies are taken by touching them and by nothing else (recordings, Bargain Basement): a unit
    # that could be killed would leave the count short of forty with nothing left to take.
    spots = for unit <- alive(zone, [@plushie]), do: unit.entity.position
    assert length(spots) == 40

    for unit <- alive(zone, [@plushie]), do: damage(zone, unit.entity.guid, player, 100_000_000)
    Process.sleep(500)
    assert length(alive(zone, [@plushie])) == 40, "a blow destroyed a plushie"

    for spot <- spots do
      move(zone, player, {560.9, -908.1, 119.0})
      move(zone, player, spot)
    end

    assert eventually(fn -> status(zone, @plushies) == :succeeded end, 10_000),
           "forty plushies do not finish the store: #{inspect(objective(zone, @plushies))}"
  end
end
