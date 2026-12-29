defmodule BezgelorWorld.Zone.HarmoniousPortalTest do
  @moduledoc """
  "Occasionally, Power Uncorrupts" (quest 9068, Exile, Grimvault, world 1061; report 1371, 1986).
  Its step 16347 says "Enter the Harmonious Portal to get to the Keeper's Sanctuary" at the
  Terrace of Harmony (WorldLocation2 41563). The portal is Creature2 59643 "Harmonious Portal -
  Q9068" (CreationTypeEnum 10, a Simple unit with an activation prompt and no activate spell).
  The world database has no spawn of it; the generator's `portal_link` rule places it at the step's
  marker, and the objective_teleports entry for the unit leads to the Keeper's Sanctuary
  (WorldLocation2 41564), the location the step's own text links. Derived
  (docs/design/designed-values.md, "Quest portals").

  The client offers no press for it: no activate spell, no `prerequisiteIdAnimState`, and no step that
  names it (0x140479560). So the player walks into it (`Zone.PortalPads`, "Doors without a press"), and
  these tests send movement only, never an activation.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.ObjectiveTeleports
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PortalPads}

  @portal 59_643
  @terrace 41_563
  @keepers_sanctuary 41_564
  @elder 52_780
  @elder_marker 41_565

  # One zone of the map for every test: loading it is the slow part, and each test has its own character.
  setup_all do
    instance_id = 800_000 + System.unique_integer([:positive])

    {:ok, pid} =
      InstanceSupervisor.start_instance(1061, instance_id, %{id: 1061, name: "Grimvault"})

    # The spawns and the pads are indexed in handle_continue, before any call is served.
    _ = :sys.get_state(pid, 120_000)
    on_exit(fn -> InstanceSupervisor.stop_instance(1061, instance_id) end)
    {:ok, zone: {1061, instance_id}}
  end

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # The player walks through `points`, the way a client sends its moves.
  defp walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
    :ok
  end

  # `distances` (m) west of `at`, on its level.
  defp west({x, y, z}, distances), do: for(d <- distances, do: {x - d, y, z})

  defp assert_sanctuary do
    assert_receive {:teleport_to, location}, 3_000
    assert location.world_id == 1061
    assert distance(location.position, marker(@keepers_sanctuary)) < 0.5
    location
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp quest(id, quest, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  # Quest 9068 is Exile (faction 167) at level 50.
  defp grimvault(zone, id, at, character \\ []) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: 167] ++ character,
        health: 100_000
      )

    on_exit(fn -> Instance.leave(zone, guid) end)
    collect_packets(200)
    guid
  end

  test "the Harmonious Portal stands at the Terrace of Harmony while Power Uncorrupts is at its step",
       %{id: id, zone: zone} do
    quest(id, 9068, [0, 0, 0])
    at = marker(@terrace)
    _guid = grimvault(zone, id, at)

    assert [creature | _] = creatures_of(zone, @portal, at, 5.0)
    assert distance(creature.entity.position, at) < 0.5
  end

  test "the client offers no press for it, and it is the one quest portal walked into" do
    assert PortalPads.walk_in_quest_door?(@portal)

    quest_doors =
      for {{creature_id, quest}, _} <- ObjectiveTeleports.all().units,
          quest != nil,
          PortalPads.walk_in_quest_door?(creature_id),
          uniq: true,
          do: creature_id

    assert quest_doors == [@portal]
  end

  # The step is a place (`ObjectiveRules.location_objective?/1`), credited within 15 m of the marker, so it is
  # done before the player reaches the portal. The portal must still be in view then, and take them.
  test "walking in from 25 m credits the step and moves the player to the Keeper's Sanctuary, once",
       %{id: id, zone: zone} do
    quest(id, 9068, [0, 0, 0])
    at = marker(@terrace)
    guid = grimvault(zone, id, hd(west(at, [25.0])))
    [creature | _] = creatures_of(zone, @portal, at, 60.0)

    walk(zone, guid, west(at, [25.0, 20.0, 15.0, 10.0, 6.0]))

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, 9068, :objectives]) == [1, 0, 0] end,
             5_000
           )

    refute MapSet.member?(Instance.hidden_units(zone, guid), creature.entity.guid)
    refute_receive {:teleport_to, _}, 300

    walk(zone, guid, west(at, [2.0, 1.0, 0.0]))
    assert_sanctuary()
    refute_receive {:teleport_to, _}, 500
  end

  # The state of reports 1371 and 1986: 16347 already credited, the Corrupted Elder's kill (16348)
  # open, the player at the Terrace. The portal still stands and takes the player to the Keeper's
  # Sanctuary, where the Elder (52780) stands on the kill's marker (WorldLocation2 41565).
  test "with the portal step credited, the portal still takes the player to the Corrupted Elder",
       %{id: id, zone: zone} do
    quest(id, 9068, [1, 0, 0])
    at = marker(@terrace)
    guid = grimvault(zone, id, hd(west(at, [12.0])))

    walk(zone, guid, west(at, [12.0, 6.0, 1.0]))
    assert_sanctuary()

    elder_at = marker(@elder_marker)
    assert [elder | _] = creatures_of(zone, @elder, elder_at, 5.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), elder.entity.guid)
  end

  test "a player who lands at the Sanctuary and walks there is not moved again", %{
    id: id,
    zone: zone
  } do
    quest(id, 9068, [1, 0, 0])
    at = marker(@terrace)
    guid = grimvault(zone, id, hd(west(at, [12.0])))
    walk(zone, guid, west(at, [12.0, 6.0, 1.0]))
    %{position: {x, y, z} = landing} = assert_sanctuary()

    :ok = Instance.player_relocated(zone, guid, landing, {0.0, 0.0, 0.0})
    walk(zone, guid, [landing, {x + 2.0, y, z}, {x + 6.0, y, z}, {x + 2.0, y, z}, landing])
    refute_receive {:teleport_to, _}, 1_000
  end

  test "a player without the quest, or who handed it in, walks through and stays", %{
    id: id,
    zone: zone
  } do
    at = marker(@terrace)
    guid = grimvault(zone, id, hd(west(at, [12.0])))
    walk(zone, guid, west(at, [12.0, 6.0, 1.0, 0.0, -6.0, -12.0]))
    refute_receive {:teleport_to, _}, 500

    done = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(done) end)
    quest(done, 9068, [1, 1, 1], 3)
    guid = grimvault(zone, done, hd(west(at, [12.0])))
    walk(zone, guid, west(at, [12.0, 6.0, 1.0, 0.0, -6.0, -12.0]))
    refute_receive {:teleport_to, _}, 500
    refute_received {:connection_message, {:use_portal, _}}
  end

  test "a player who arrives standing in the portal stays until they leave it and come back",
       %{id: id, zone: zone} do
    quest(id, 9068, [1, 0, 0])
    at = marker(@terrace)
    guid = grimvault(zone, id, at)

    walk(zone, guid, west(at, [0.0, 1.0, 2.0, 0.5]))
    refute_receive {:teleport_to, _}, 500

    walk(zone, guid, west(at, [5.0, 9.0, 5.0, 1.0]))
    assert_sanctuary()
  end

  # The zone holds a player for arriving (`Zone.Arrival`) for a time, or until they have walked 3 m from the
  # first position they report. The test configuration turns the hold off; here it is on, and longer than the
  # test, so that only the walk ends it.
  test "nobody is moved while their client can still be loading; walking on in works", %{
    id: id,
    zone: zone
  } do
    grace = Application.get_env(:bezgelor_world, :arrival_grace_ms)
    Application.put_env(:bezgelor_world, :arrival_grace_ms, 60_000)
    on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, grace) end)

    quest(id, 9068, [1, 0, 0])
    at = marker(@terrace)
    guid = grimvault(zone, id, hd(west(at, [6.0])), arriving: true)

    # Into the portal's 4 m, less than 3 m from where they arrived.
    walk(zone, guid, west(at, [5.0, 3.5, 2.5]))
    refute_receive {:teleport_to, _}, 500

    walk(zone, guid, west(at, [1.0]))
    assert_sanctuary()
  end
end
