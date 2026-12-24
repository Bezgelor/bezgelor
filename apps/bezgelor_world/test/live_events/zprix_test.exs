defmodule BezgelorWorld.LiveEvents.ZprixTest do
  @moduledoc """
  The Hoverboard zPrix Invitational (LiveEvent 52, GitHub #1641): its dates, the public event 822 its dailies ask for
  (Prerequisite 39049, type 117), and the units, scripts and speed pads that come and go with it while a zone runs.
  The rides themselves are in `zprix_quests_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.Calendar
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{LiveEventGivers, MemoryStore}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.HoverboardRace

  import BezgelorWorld.ShiphandHelpers, only: [count_of: 2, enter_sturdy: 3, wl: 1]

  @moduletag timeout: 300_000

  @event 822
  @quest 10_116
  @doc_unit 71_683
  @ring 71_985
  @boost 72_039
  # Doc at each of the quests' markers in world 51: Thayd, and the starts and finishes of Celestion and Whitevale.
  @docs [50_685, 50_836, 50_837, 50_838, 50_839]
  # The three quests, and a reward of each.
  @rewards %{10_115 => 8_647, 10_116 => 8_649, 10_117 => 8_677}
  @load_ms 200_000

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    for key <- keys, do: Application.delete_env(:bezgelor_world, key)

    on_exit(fn ->
      LiveEvents.override("hoverboard_zprix", :auto)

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

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 1, scripts: scripts(), load_timeout: @load_ms)

  defp scripts_named(zone, name), do: zone |> script_list() |> Enum.count(&(&1.name == name))

  defp pads(zone, creature_id) do
    {world, instance} = zone
    state = :sys.get_state(Instance.via_tuple(world, instance), 30_000)
    Enum.count(state.speed_pads, &(&1.creature_id == creature_id))
  end

  describe "the data" do
    test "the shipped calendar has it on from 21 to 25 October, Pacific time, every year" do
      on = fn moment ->
        {:ok, at, 0} = DateTime.from_iso8601(moment)
        "hoverboard_zprix" in Calendar.on(Calendar.rules(), at)
      end

      refute on.("2027-10-21T06:59:59Z")
      assert on.("2027-10-21T07:00:00Z")
      assert on.("2027-10-26T06:59:59Z")
      refute on.("2027-10-26T07:00:00Z")
      assert on.("2028-10-23T12:00:00Z")
      refute on.("2027-12-20T12:00:00Z")
    end

    test "public event 822 names no world, and its definition gives it the two worlds of the tracks" do
      assert %{type: 16, world_id: 0} = BezgelorData.PublicEvents.template(@event)

      assert %{start: %{kind: :live_event}, live_event: "hoverboard_zprix"} =
               Definitions.get(@event)

      for world <- [22, 51],
          do:
            assert(Enum.any?(Definitions.for_world(world), &(&1.id == @event)), "world #{world}")

      refute Enum.any?(Definitions.for_world(870), &(&1.id == @event))
    end

    test "the three quests are the event's, offered only while it is on" do
      for quest <- [10_115, 10_116, 10_117] do
        assert LiveEventGivers.event_of(quest) == "hoverboard_zprix"
        refute LiveEventGivers.offerable?(quest)
      end

      LiveEvents.override("hoverboard_zprix", :on)
      for quest <- [10_115, 10_116, 10_117], do: assert(LiveEventGivers.offerable?(quest))
    end

    test "the units of the tracks have their scripts" do
      for {part, module} <- [
            start: HoverboardRace.Start,
            checkpoint: HoverboardRace.Checkpoint,
            finish: HoverboardRace.Finish
          ],
          unit <- HoverboardRace.units(part) do
        assert [{^module, _}] = Registry.lookup(:creature, unit)
      end

      assert [{HoverboardRace.Jump, _}] = Registry.lookup(:creature, 71_910)
    end

    test "the jumps are the flights of the client's own spells" do
      for {target, jump} <- HoverboardRace.Jump.targets() do
        assert [move] =
                 Enum.filter(
                   BezgelorData.Store.get_spell4_effects(jump.spell),
                   &(&1.effectType == 3)
                 ),
               "#{target}"

        assert move.dataBits00 == 9
        assert move.dataBits03 == jump.ms
        <<height::float-32>> = <<move.dataBits06::32>>
        assert_in_delta height, jump.height, 0.001
      end
    end
  end

  test "in Deradune the event runs, and its quest can be taken, exactly while the live event is on" do
    zone = zone(22)
    id = 822_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # Doc in Illium stands at the capture's own spawn 1274 of World 22, 5.694 m from the quests' receiver marker.
    {:ok, captured} = BezgelorData.Store.get_creature_spawns(22)

    assert [%{id: 1274, creature_id: @doc_unit, position: [px, py, pz]}] =
             Enum.filter(
               captured.creature_spawns,
               &(&1.id == 1274 and &1.creature_id == @doc_unit)
             )

    at = {px / 1, py / 1, pz / 1}
    assert_in_delta distance(at, wl(50_684)), 5.694, 0.01
    assert [%{entity: %{guid: giver}}] = creatures_of(zone, @doc_unit, at, 4.0)

    player =
      enter_sturdy(zone, connection(),
        id: id,
        position: {px + 2.0, py, pz},
        character: [level: 12, faction_id: 166, race: 35]
      )

    state = fn -> get_in(MemoryStore.dump(id), [:quests, @quest, :state]) end

    collect_packets(1_500)
    assert public_events(zone)[@event] == nil
    Instance.entity_interact(zone, player, giver)
    Instance.quest_accept(zone, player, @quest)
    collect_packets(500)
    assert state.() == nil, "taken while the event is off"

    LiveEvents.override("hoverboard_zprix", :on)

    # (the summary has the number of members, and the player is the only one here)
    assert eventually(
             fn -> match?(%{status: :active, members: 1}, public_events(zone)[@event]) end,
             10_000
           ),
           "not a member of 822: #{inspect(public_events(zone)[@event])}"

    Instance.entity_interact(zone, player, giver)
    Instance.quest_accept(zone, player, @quest)
    assert eventually(fn -> state.() == 1 end, 5_000), "not accepted while the event is on"

    LiveEvents.override("hoverboard_zprix", :off)

    assert eventually(fn -> public_events(zone)[@event].status != :active end, 10_000),
           "822 still runs"

    assert state.() == 1, "a quest already taken stays in the log"

    # Savannah Speedway is the captured track and stays.
    assert scripts_named(zone, "HoverboardRaceStart") == 1
    assert scripts_named(zone, "HoverboardRaceCheckpoint") == 6
    assert pads(zone, @ring) == 46
    assert script_errors(zone) == []
  end

  test "in Celestion and Whitevale the tracks, their scripts and their speed pads come and go with it" do
    zone = zone(51)
    units = [71_711, 71_716, 71_848, 71_854, 72_057, 72_058, 72_179, @ring]

    absent = fn ->
      Enum.all?(units, &(count_of(zone, &1) == 0)) and pads(zone, @ring) == 0 and
        Enum.all?(
          ~w(Start Checkpoint Finish Jump),
          &(scripts_named(zone, "HoverboardRace" <> &1) == 0)
        )
    end

    assert absent.()

    LiveEvents.override("hoverboard_zprix", :on)

    assert eventually(fn -> scripts_named(zone, "HoverboardRaceFinish") == 2 end, 30_000),
           "no scripts"

    for unit <- units, do: assert(count_of(zone, unit) > 0, "unit #{unit} does not stand")
    assert scripts_named(zone, "HoverboardRaceStart") == 2
    assert scripts_named(zone, "HoverboardRaceCheckpoint") == 8
    assert scripts_named(zone, "HoverboardRaceJump") == 2
    assert pads(zone, @ring) == count_of(zone, @ring)
    assert pads(zone, @boost) >= count_of(zone, @boost)

    for marker <- @docs,
        do:
          assert(
            [_] = creatures_of(zone, @doc_unit, wl(marker), 4.0),
            "no Doc at WorldLocation2 #{marker}"
          )

    LiveEvents.override("hoverboard_zprix", :off)
    assert eventually(absent, 30_000), "the track still stands"
    assert script_errors(zone) == []
  end

  test "after the event Doc is there in Thayd, Celestion and Whitevale for a player with a race finished, and takes it in" do
    LiveEvents.override("hoverboard_zprix", :on)
    zone = zone(51)
    assert eventually(fn -> count_of(zone, @ring) > 0 end, 30_000), "no tracks"

    # The event ends with a player in the zone who has a race finished.
    there = come_in(zone, rider(%{10_115 => {2, [1, 1, 1, 1, 1, 1]}}), 50_837)
    LiveEvents.override("hoverboard_zprix", :off)
    assert eventually(fn -> count_of(zone, @ring) == 0 end, 30_000), "the tracks still stand"
    for at <- @docs, do: assert(doc?(zone, there, at), "Doc left WorldLocation2 #{at}")
    Instance.leave(zone, there)

    # Nobody else sees him: a player without the quests, and one whose race is not finished.
    idle = rider(%{})
    racing = rider(%{10_115 => {1, [1, 1, 0, 0, 0, 0]}, 10_117 => {1, [1, 0, 0, 0, 0, 0]}})

    for {id, marker} <- [{idle, 50_685}, {racing, 50_837}] do
      player = come_in(zone, id, marker)
      for at <- @docs, do: refute(doc?(zone, player, at), "Doc shows at WorldLocation2 #{at}")
      Instance.leave(zone, player)
    end

    # What is not finished stays in the log.
    for quest <- [10_115, 10_117],
        do: assert(MemoryStore.dump(racing).quests[quest].state == 1, "#{quest} is gone")

    for {quest, reward} <- @rewards, marker <- @docs do
      id = rider(%{quest => {2, [1, 1, 1, 1, 1, 1]}})
      player = come_in(zone, id, marker)
      for at <- @docs, do: assert(doc?(zone, player, at), "#{quest}: no Doc at #{at}")

      # He gives nothing new.
      other = if quest == 10_115, do: 10_117, else: 10_115
      Instance.quest_accept(zone, player, other)
      Instance.quest_complete(zone, player, quest, reward, false)
      state = fn quest -> get_in(MemoryStore.dump(id), [:quests, quest, :state]) end

      assert eventually(fn -> state.(quest) == 3 end, 5_000),
             "#{quest} not handed in at #{marker}"

      assert state.(other) == nil

      assert eventually(fn -> not doc?(zone, player, marker) end, 5_000), "Doc stays at #{marker}"
      Instance.leave(zone, player)
    end

    assert script_errors(zone) == []
  end

  # A character with these quests: `%{quest => {state, steps}}`.
  defp rider(quests) do
    id = 822_700_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    for {quest, {state, steps}} <- quests do
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: steps,
        reset: nil
      })
    end

    id
  end

  # An Exile beside the marker.
  defp come_in(zone, id, marker) do
    {x, y, z} = wl(marker)

    player =
      enter_sturdy(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 12, faction_id: 167, race: 1]
      )

    Instance.info(zone)
    player
  end

  # Does the player see Doc at the marker?
  defp doc?(zone, player, marker) do
    hidden = Instance.hidden_units(zone, player)

    zone
    |> creatures_of(@doc_unit, wl(marker), 4.0)
    |> Enum.any?(&(not MapSet.member?(hidden, &1.entity.guid)))
  end

  defp distance({x, y, z}, {a, b, c}), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2)
end
