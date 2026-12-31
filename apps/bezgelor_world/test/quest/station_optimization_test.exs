defmodule BezgelorWorld.Quest.StationOptimizationTest do
  @moduledoc """
  "Station Optimization" (9396, the Scientist's daily of Star-Comm Basin): "Scan Eldan Maintenance Construct Bays in
  Star-Comm Basin to activate Eldan Support Constructs" could not move, because no bay (58829) stood anywhere, and the
  constructs (58865) stood on eight of the bays' places for good. A recording of the live game shows one scan from the
  scanbot's flight to the construct's leaving (https://www.youtube.com/watch?v=27IZASXYfq4&t=5349), a second one two more
  (https://www.youtube.com/watch?v=5M5cqrzRdqk&t=1234).

  The client offers nobody the use of a bay (its `prerequisiteIdAnimState` 6232 is a level less than 1). A Scientist on the
  quest is offered its scan, by PathScientistCreatureInfo 771, and the scan opens the bar (`BezgelorWorld.Quest.ScanSteps`).
  The construct is `BezgelorWorld.Scripts.StationOptimization`'s.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Names
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, PathHooks}

  @quest 9396
  @world 2979
  @bay 58_829
  @construct 58_865
  @middle {-110.0, -1086.0, -110.0}
  # Bays with nothing hostile beside them.
  @quiet [{-295.0, -1080.9, -134.0}, {-405.0, -1080.9, 4.0}]

  # The scanbot's beam, the bay's bar and its own spell for a miss; ClientSideInteraction's answers: started, hit, missed.
  @beam 45_403
  @bar 70_263
  @miss 70_012
  @started 3
  @hit 1
  @missed 0

  setup_all do
    BezgelorWorld.Quest.Info.warm()
    BezgelorWorld.Quest.Relations.warm()
    :ok
  end

  setup do
    id = 79_300 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 890_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    %{id: id, zone: zone}
  end

  test "the bays stand all over the basin, and no construct before a scan", %{zone: zone} do
    assert length(creatures_of(zone, @bay, @middle, 600.0)) >= 10
    assert creatures_of(zone, @construct, @middle, 600.0) == []
  end

  test "a scan counts, and brings a construct that says its line and shoots up", ctx do
    [first, second] = Enum.map(@quiet, &bay!(ctx.zone, &1))
    accept(ctx.id, 8)
    guid = scientist(ctx, first)

    scan(ctx.zone, guid, first, @hit)
    assert eventually(fn -> objectives(ctx.id) == [9] end, 2_000), "the scan counted nothing"
    counted = now()

    # The bay stays before the player who scanned it, with no prompt, and is empty at first.
    bay = first.entity.guid
    assert constructs(ctx.zone, first) == []
    assert_receive {:sent, :server_unit_in_use, <<^bay::little-32, 1>>, _}, 1_000

    assert eventually(fn -> match?([_], constructs(ctx.zone, first)) end, 4_000), "no construct"
    assert (now() - counted) in 1_500..3_000
    came = now()

    [%{entity: %{guid: construct, level: 50, position: {_, floor, _}}}] =
      constructs(ctx.zone, first)

    assert_receive {:sent, :server_story_text_unit, said, _}, 1_500
    assert <<line::little-32, _random::32, 0, ^construct::little-32, _::bits>> = said

    assert Names.text(line) in [
             "Maintenance mode commencing.",
             "Overriding false security protocols.",
             "Star-Comm systems unstable. Data preservation required."
           ]

    # It stands for about six seconds, climbs and is gone. The bay goes after it (its spell's DespawnUnit, 9.5 s), and a
    # new one is there at once.
    assert eventually(fn -> height(ctx.zone, first) > floor + 5.0 end, 8_000), "it does not climb"
    assert (now() - came) in 5_700..7_200
    refute_received {:connection_message, {:hide_creature, ^bay}}
    assert eventually(fn -> constructs(ctx.zone, first) == [] end, 3_000), "it does not leave"
    assert life(ctx.zone, hd(@quiet)) == first.incarnation, "the bay left before its construct"

    assert eventually(
             fn -> life(ctx.zone, hd(@quiet)) not in [nil, first.incarnation] end,
             4_000
           ),
           "no new bay"

    assert (now() - counted) in 9_000..11_000

    # The next one ends the step: the quest goes back to its giver.
    Instance.player_moved(ctx.zone, guid, second.entity.position, nil)
    scan(ctx.zone, guid, second, @hit)
    assert eventually(fn -> objectives(ctx.id) == [10] end, 2_000)
    assert script_errors(ctx.zone) == []
  end

  test "a missed bar counts the bay too, once, and brings its construct", ctx do
    bay = bay!(ctx.zone, hd(@quiet))
    accept(ctx.id, 0)
    guid = scientist(ctx, bay)
    scan(ctx.zone, guid, bay, @missed)
    assert eventually(fn -> objectives(ctx.id) == [1] end, 2_000), "the miss counted nothing"

    # The bay's own spell for a miss (70012) plays on it and takes it away as a hit does.
    assert started!(@miss, 2_000)
    assert eventually(fn -> match?([_], constructs(ctx.zone, bay)) end, 4_000), "no construct"

    assert eventually(fn -> life(ctx.zone, hd(@quiet)) not in [nil, bay.incarnation] end, 9_000),
           "the bay stays"

    assert objectives(ctx.id) == [1]
    assert script_errors(ctx.zone) == []
  end

  test "a bay is red, and scannable for a Scientist on the quest until it is counted", ctx do
    bay = bay!(ctx.zone, hd(@quiet))
    unit = bay.entity.guid
    assert %{stat_id: 12, value: 4} in bay.spawn_def.stat_overrides

    accept(ctx.id, 0)
    guid = scientist(ctx, bay)
    summon(ctx.zone, guid)

    assert_receive {:sent, :server_path_scientist_add_creature_info_to_creature,
                    <<^unit::little-32, info::little-16>>, _},
                   3_000

    assert info == 771

    assert_receive {:sent, :server_path_scientist_unit_scan_parameters,
                    <<^unit::little-32, _::binary>>, _},
                   1_000

    scan(ctx.zone, guid, bay, @hit)
    assert eventually(fn -> objectives(ctx.id) == [1] end, 2_000)

    # The scan is over, and the bay is still there: it is offered no second time, and a second scan opens no bar.
    sent_in(4_500)
    Instance.path_mission(ctx.zone, guid, :scan_with_scanbot)
    sent = sent_in(1_500)

    refute Enum.any?(
             sent,
             &match?(
               {:server_path_scientist_add_creature_info_to_creature,
                <<^unit::little-32, _::binary>>},
               &1
             )
           )

    refute Enum.any?(sent, &(spell_start(&1) |> elem(1) == @bar))
    assert objectives(ctx.id) == [1]

    # The new bay is red and offered again (the recording shows it with the scan icon), counts and brings a construct.
    assert_receive {:sent, :server_path_scientist_add_creature_info_to_creature,
                    <<^unit::little-32, _::binary>>, _},
                   6_000

    assert %{stat_id: 12, value: 4} in bay!(ctx.zone, hd(@quiet)).spawn_def.stat_overrides
    scan(ctx.zone, guid, bay, @hit)
    assert eventually(fn -> objectives(ctx.id) == [2] end, 2_000)

    assert eventually(fn -> match?([_], constructs(ctx.zone, bay)) end, 4_000),
           "no second construct"
  end

  test "a new bay is marked again for every Scientist who had the old one in view" do
    bots = %{
      1 => %{marked: MapSet.new([{@bay, {:creature_info, 771}}, {7, {:creature_info, 771}}])},
      2 => %{marked: MapSet.new([{@bay, {:creature_info, 771}}])}
    }

    state = %{path_hooks: Map.put(PathHooks.new(), :scanbots, bots)}
    again = PathHooks.respawned(state, @bay).path_hooks.scanbots
    assert again[1].marked == MapSet.new([{7, {:creature_info, 771}}])
    assert again[2].marked == MapSet.new()
    assert PathHooks.respawned(state, 8) == state
  end

  test "the scanbot opens no bar for who is not on the quest", ctx do
    bay = bay!(ctx.zone, hd(@quiet))
    guid = scientist(ctx, bay)
    summon(ctx.zone, guid)
    Instance.set_target(ctx.zone, guid, bay.entity.guid)
    sent_in(100)
    Instance.path_mission(ctx.zone, guid, :scan_with_scanbot)
    refute Enum.any?(sent_in(3_000), &(spell_start(&1) |> elem(1) == @bar))
    assert constructs(ctx.zone, bay) == []
  end

  defp accept(id, done),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 0,
        objectives: [done],
        reset: nil
      })

  # A Scientist beside `bay`, whose client has it (`CreatureViewers`: who is sent its casts and its marks).
  defp scientist(ctx, bay) do
    client = connection()
    CreatureViewers.add(bay.entity.guid, client)
    on_exit(fn -> CreatureViewers.remove(bay.entity.guid, client) end)

    enter(ctx.zone, client,
      id: ctx.id,
      position: bay.entity.position,
      health: 1_000_000,
      character: [level: 50, faction_id: 167, active_path: 2]
    )
  end

  defp summon(zone, guid) do
    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    assert_receive {:sent, :server_path_scientist_scanbot_state, _, _}, 5_000
  end

  defp bot({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).path_hooks.scanbots[guid]

  # The Scan key with the bay as the target, and the bar it opens, with the scanbot's beam, as the client answers it.
  defp scan(zone, guid, bay, result) do
    if bot(zone, guid) == nil, do: summon(zone, guid)
    Instance.set_target(zone, guid, bay.entity.guid)
    presser = hold_scan(zone, guid)
    assert started!(@beam, 10_000)
    cast = started!(@bar, 1_000)
    release_scan(presser)
    Instance.client_side_interaction(zone, guid, cast, @started)
    Instance.client_side_interaction(zone, guid, cast, result)
  end

  # What is sent within the next `ms`, and what waits already.
  defp sent_in(ms) do
    Process.sleep(ms)
    collect_packets(0)
  end

  # The id of the cast of `spell4_id` that starts within `ms`.
  defp started!(spell4_id, ms) do
    assert_receive {:sent, :server_spell_start, data, _}, ms

    case spell_start({:server_spell_start, data}) do
      {cast, ^spell4_id} -> cast
      _ -> started!(spell4_id, ms)
    end
  end

  # `{cast id, Spell4 id}` of a ServerSpellStart.
  defp spell_start({:server_spell_start, data}) do
    {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(data), 32)
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    {cast, spell4_id}
  end

  defp spell_start(_packet), do: {nil, nil}

  defp bay_at(zone, at), do: zone |> creatures_of(@bay, at, 3.0) |> List.first()

  # Which of the bays that stand there one after another it is, nil between two.
  defp life(zone, at), do: with(%{incarnation: life} <- bay_at(zone, at), do: life)

  defp bay!(zone, at),
    do: bay_at(zone, at) || flunk("no Eldan Maintenance Construct Bay at #{inspect(at)}")

  # (up to where it has climbed)
  defp constructs(zone, %{entity: %{position: {x, y, z}}}),
    do: creatures_of(zone, @construct, {x, y + 15.0, z}, 40.0)

  defp height(zone, bay) do
    case constructs(zone, bay) do
      [%{entity: %{position: {_, y, _}}}] -> y
      [] -> -10_000.0
    end
  end

  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives
  defp now, do: System.monotonic_time(:millisecond)
end
