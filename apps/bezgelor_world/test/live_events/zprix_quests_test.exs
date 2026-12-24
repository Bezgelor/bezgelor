defmodule BezgelorWorld.LiveEvents.ZprixQuestsTest do
  @moduledoc """
  The three zTracks of The Hoverboard zPrix Invitational ridden from the giver to the reward, in the real worlds with
  the event on (GitHub #1641): Celestial River Rush (10115), Savannah Speedway (10116) and Whitevale Wipeout (10117).

  The rider goes from place to place in single moves; the ways between them over the client's terrain are what the
  units' places were chosen by (docs/design/designed-values.md, "The Hoverboard zPrix Invitational").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.HoverboardRace

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3, move: 3, wl: 1]

  @moduletag timeout: 400_000

  @event 822
  @doc_unit 71_683
  @load_ms 200_000
  # UnitVehicle 411 is a hoverboard (type 4), 317 a mount that walks.
  @hoverboard 411
  @walker 317
  # The first tier of the holorings' boost.
  @tier_1 82_414
  @none [0, 0, 0, 0, 0, 0]

  @celestion %{
    quest: 10_115,
    world: 51,
    side: [faction_id: 167, race: 1],
    start_doc: 50_837,
    finish_doc: 50_836,
    markers: [50_703, 50_705, 50_709, 50_710, 50_713, 50_704],
    reward: 8_647
  }
  @deradune %{
    quest: 10_116,
    world: 22,
    side: [faction_id: 166, race: 35],
    start_doc: 50_840,
    finish_doc: 50_841,
    markers: [50_764, 50_760, 50_761, 50_762, 50_763, 50_765],
    reward: 8_649
  }
  @whitevale %{
    quest: 10_117,
    world: 51,
    side: [faction_id: 167, race: 1],
    start_doc: 50_838,
    finish_doc: 50_839,
    markers: [50_750, 50_751, 50_752, 50_753, 50_754, 50_755],
    reward: 8_677
  }

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    for key <- keys, do: Application.delete_env(:bezgelor_world, key)
    Application.put_env(:bezgelor_world, :live_events, ["hoverboard_zprix"])

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)
  end

  defp scripts do
    for module <- [
          HoverboardRace.Start,
          HoverboardRace.Checkpoint,
          HoverboardRace.Finish,
          HoverboardRace.Jump
        ],
        do: {:creature, module.__script__().ids, module, nil}
  end

  # The zone with the event on, and a rider beside the Doc of the track's start who is a member of event 822.
  defp ready(track) do
    zone =
      start_zone(
        world_id: track.world,
        instance_id: 1,
        scripts: scripts(),
        load_timeout: @load_ms
      )

    id = 822_500_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    {x, y, z} = wl(track.start_doc)

    player =
      enter_sturdy(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12] ++ track.side
      )

    # (the summary has the number of members, and the rider is the only one here)
    assert eventually(
             fn -> match?(%{status: :active, members: 1}, public_events(zone)[@event]) end,
             10_000
           ),
           "not a member of event 822"

    %{zone: zone, player: player, id: id, track: track}
  end

  defp accept(%{zone: zone, player: player, track: track} = run) do
    [%{entity: %{guid: giver}}] = creatures_of(zone, @doc_unit, wl(track.start_doc), 4.0)
    Instance.entity_interact(zone, player, giver)
    Instance.quest_accept(zone, player, track.quest)
    assert eventually(fn -> quest(run)[:state] == 1 end, 5_000), "not accepted"
    run
  end

  defp quest(%{id: id, track: track}),
    do: get_in(MemoryStore.dump(id), [:quests, track.quest]) || %{}

  defp steps(run), do: quest(run)[:objectives]

  # Ride `vehicle` (nil: walk) to a place.
  defp ride(%{zone: zone, player: player} = run, position, vehicle \\ @hoverboard) do
    mount(run, position, vehicle)
    move(zone, player, position)
  end

  # The mount a summoning would have put under the player, who does not move.
  defp mount(%{zone: {world, instance}, player: player}, position, vehicle) do
    mount =
      vehicle &&
        %{
          guid: 1_000_822,
          owner: player,
          spell4_id: 28_223,
          creature_id: 8_725,
          vehicle_id: vehicle,
          item_display_id: 0,
          display_info: 0,
          position: position,
          rotation: {0.0, 0.0, 0.0},
          faction: 167
        }

    :sys.replace_state(
      Instance.via_tuple(world, instance),
      &put_in(&1.player_info[player].mount, mount),
      30_000
    )
  end

  # The height of the ground, or of what a rider stands on, under each checkpoint and finish line, read from the
  # client's terrain and props.
  @ground %{
    50_705 => -969.3,
    50_709 => -960.1,
    50_710 => -959.1,
    50_713 => -831.0,
    50_704 => -959.2,
    50_760 => -989.9,
    50_761 => -944.8,
    50_762 => -862.8,
    50_763 => -960.0,
    50_765 => -925.9,
    50_751 => -940.2,
    50_753 => -968.1,
    50_754 => -968.2,
    50_755 => -943.5
  }

  # On the ground, 10 m to the side of a marker's unit, which hangs over the way (Celestion's fourth by 12.4 m,
  # Deradune's first by 21.1 m).
  defp under(marker) do
    {x, _y, z} = wl(marker)
    {x + 10.0, @ground[marker], z}
  end

  defp await_steps(run, steps, timeout \\ 10_000) do
    assert eventually(fn -> steps(run) == steps end, timeout),
           "steps #{inspect(steps(run))}, not #{inspect(steps)}; errors #{inspect(script_errors(run.zone), limit: 3)}"
  end

  defp start(%{track: %{markers: [line | _]}} = run) do
    ride(run, wl(line))
    player = run.player

    for text <- [718_884, 718_885, 718_886, 705_365],
        do:
          assert_action(
            run.zone,
            {:packet, ^player, %ServerStoryPanelCustomShow{text_id: ^text}},
            6_000
          )

    await_steps(run, [1, 0, 0, 0, 0, 0])
  end

  defp hand_in(%{zone: zone, player: player, track: track} = run) do
    assert eventually(fn -> quest(run)[:state] == 2 end, 5_000),
           "not achieved: #{inspect(quest(run))}"

    assert [_] = creatures_of(zone, @doc_unit, wl(track.finish_doc), 4.0)
    {x, y, z} = wl(track.finish_doc)
    move(zone, player, {x + 2.0, y, z})
    Instance.quest_complete(zone, player, track.quest, track.reward, false)

    assert eventually(fn -> quest(run)[:state] == 3 end, 8_000),
           "not handed in: #{inspect(quest(run))}"

    assert script_errors(zone) == []
  end

  test "Celestial River Rush: from Doc at the start over the four checkpoints to Doc at the finish" do
    run = @celestion |> ready() |> accept()
    [_, cp1, cp2, cp3, cp4, finish] = @celestion.markers
    start(run)

    # A holoring of the track lifts the hoverboard's speed (Spell4 83136, its first tier).
    [%{entity: %{position: ring}} | _] = creatures_of(run.zone, 71_985, wl(cp1), 300.0)
    ride(run, ring)
    auras = fn -> Instance.spell_state(run.zone, run.player)[:auras] || [] end

    assert eventually(fn -> Enum.any?(auras.(), &(&1.spell4_id == @tier_1)) end, 5_000),
           "no boost from the ring"

    for {marker, steps} <- [
          {cp1, [1, 1, 0, 0, 0, 0]},
          {cp2, [1, 1, 1, 0, 0, 0]},
          {cp3, [1, 1, 1, 1, 0, 0]},
          {cp4, [1, 1, 1, 1, 1, 0]},
          {finish, [1, 1, 1, 1, 1, 1]}
        ] do
      ride(run, under(marker))
      await_steps(run, steps)
    end

    hand_in(run)
  end

  test "Savannah Speedway: only a hoverboard counts, only in order, and a rider who leaves the line starts again" do
    run = @deradune |> ready() |> accept()
    %{zone: zone, player: player} = run
    [line, cp1, cp2, cp3, cp4, finish] = @deradune.markers

    # On foot, on another mount, and through a checkpoint before the start: nothing.
    ride(run, wl(line), nil)
    collect_packets(1_500)
    ride(run, wl(line), @walker)
    collect_packets(1_500)
    ride(run, under(cp1))
    collect_packets(1_500)
    assert steps(run) == @none

    refute Enum.any?(actions(zone), &match?({_, {:advance_objective, _, _, _}}, &1))
    refute Enum.any?(actions(zone), &match?({_, {:packet, _, %ServerStoryPanelCustomShow{}}}, &1))

    # Off the line before GO: the count ends, and coming back starts it again.
    ride(run, wl(line))
    assert_action(zone, {:packet, ^player, %ServerStoryPanelCustomShow{text_id: 718_884}})
    ride(run, under(cp1))
    assert eventually(fn -> script_state(zone, "HoverboardRaceStart") == MapSet.new() end, 5_000)
    assert steps(run) == @none

    refute Enum.any?(
             actions(zone),
             &match?({_, {:packet, _, %ServerStoryPanelCustomShow{text_id: 705_365}}}, &1)
           )

    start(run)

    # The third checkpoint before the first: nothing.
    ride(run, under(cp3))
    collect_packets(1_500)
    assert steps(run) == [1, 0, 0, 0, 0, 0]

    # The first one on foot: nothing, until the player mounts where they stand.
    ride(run, under(cp1), nil)
    collect_packets(1_500)
    assert steps(run) == [1, 0, 0, 0, 0, 0]
    mount(run, under(cp1), @hoverboard)
    await_steps(run, [1, 1, 0, 0, 0, 0])

    for {marker, steps} <- [
          {cp2, [1, 1, 1, 0, 0, 0]},
          {cp3, [1, 1, 1, 1, 0, 0]},
          {cp4, [1, 1, 1, 1, 1, 0]}
        ] do
      ride(run, under(marker))
      await_steps(run, steps)
    end

    # The finish line the same.
    ride(run, under(finish), nil)
    collect_packets(1_500)
    assert steps(run) == [1, 1, 1, 1, 1, 0]
    mount(run, under(finish), @hoverboard)
    await_steps(run, [1, 1, 1, 1, 1, 1])

    hand_in(run)
  end

  test "Whitevale Wipeout: the two jumps carry the rider up to the second checkpoint" do
    run = @whitevale |> ready() |> accept()
    %{zone: zone} = run
    [_, cp1, cp2, cp3, cp4, finish] = @whitevale.markers
    start(run)
    ride(run, under(cp1))
    await_steps(run, [1, 1, 0, 0, 0, 0])

    # Each pad throws its rider to its own target, in the flight of the client's spell for it.
    summit = wl(cp2)

    pads =
      creatures_of(zone, 71_910, summit, 1_000.0)
      |> Enum.map(& &1.entity.position)
      |> Enum.sort_by(&elem(&1, 1))

    assert [_, _] = pads

    for {pad, target, ms, height} <- [
          {Enum.at(pads, 0), 72_057, 1_500, 15.0},
          {Enum.at(pads, 1), 72_058, 2_000, 20.0}
        ] do
      [%{entity: %{position: landing}}] = creatures_of(zone, target, summit, 1_000.0)

      ride(run, pad)

      assert_receive {:connection_message,
                      {:server_carried, ^landing, [flight: %{ms: ^ms, height: ^height}]}},
                     5_000

      ride(run, landing)
    end

    # The landing is inside the ring of the checkpoint.
    await_steps(run, [1, 1, 1, 0, 0, 0])

    for {marker, steps} <- [
          {cp3, [1, 1, 1, 1, 0, 0]},
          {cp4, [1, 1, 1, 1, 1, 0]},
          {finish, [1, 1, 1, 1, 1, 1]}
        ] do
      ride(run, under(marker))
      await_steps(run, steps)
    end

    hand_in(run)
  end
end
