defmodule BezgelorWorld.Zone.GatekeeperPadTest do
  @moduledoc """
  "The Gatekeeper" (7760, Wilderrun; issue #3149, report 3580): with the gatekeeper beaten and the four nodes repaired, the
  teleport pad in the middle of the Strange Glade (Creature2 40754) lights up and moved nobody, so the last step, "Meet the
  Caretaker inside the Luminai Hybridization Complex" (18042), could not be reached, nor any quest after it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.{Instances, Teleporters}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.PortalPads

  @quest 7760
  @pad 40_754
  # Where the player of the report stood, and beside the pad.
  @reported {1505.2, -671.4, -3657.0}
  @beside {1518.0, -673.3, -3655.7}
  # WorldLocation2: the glade's pad, the pad inside, the last step's marker.
  @glade 32_354
  @inside 30_514
  @caretaker 45_020
  # The Caretaker who takes the quest in, and his marker (WorldLocation2).
  @caretaker_unit 38_401
  @caretaker_marker 44_995
  # Every step but the last. The nodes (18014) are a checklist, which the server keeps as a count: four of four.
  @last_step [1, 1, 4, 0]
  @one_node_left [1, 1, 3, 0]

  setup do
    id = 86_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    {:ok, id: id, zone: zone}
  end

  test "the lit pad takes the player of the report to the Caretaker, and the pad inside takes them back",
       %{id: id, zone: zone} do
    guid = join(zone, id, @last_step, 1, @beside)
    pad = pad(zone)
    walk(zone, guid, [@reported])
    assert_receive {:connection_message, {:use_portal, ^pad}}, 3_000
    down = through(zone, pad)
    assert distance(down, place(@inside)) < 0.5
    {:ok, _} = Instance.leave(zone, guid)

    # Inside: the pad they stand on sends nobody back at once; the walk to the Caretaker is the step.
    guid = join(zone, id, @last_step, 1, down)
    walk(zone, guid, [offset(down, 1.0)])
    refute_receive {:teleport_to, _}, 2_500
    walk(zone, guid, [offset(down, -20.0), place(@caretaker)])
    assert eventually(fn -> quest(id).objectives == [1, 1, 4, 1] end, 5_000)
    assert quest(id).state == 2

    # The way out, for anybody.
    walk(zone, guid, [offset(down, -20.0), down])
    assert_receive {:teleport_to, %{world_id: 22, position: up}}, 8_000
    assert distance(up, place(@glade)) < 0.5
  end

  test "the pad is dark, and moves nobody, until the nodes are repaired", %{id: id, zone: zone} do
    guid = join(zone, id, @one_node_left, 1, @beside)
    walk(zone, guid, [@reported])
    refute_receive {:connection_message, {:use_portal, _}}, 1_000
    {:ok, _} = Instance.leave(zone, guid)

    MemoryStore.reset(id)
    guid = enter_at(zone, id, @beside)
    walk(zone, guid, [@reported])
    refute_receive {:connection_message, {:use_portal, _}}, 1_000
  end

  test "it stays lit once the quest is achieved, and when it is handed in", %{id: id, zone: zone} do
    pad = pad(zone)

    for state <- [2, 3] do
      guid = join(zone, id, [1, 1, 4, 1], state, @beside)
      walk(zone, guid, [@reported])
      assert_receive {:connection_message, {:use_portal, ^pad}}, 3_000
      {:ok, _} = Instance.leave(zone, guid)
    end
  end

  test "the pad has no press, a look that asks for the quest, and a way back" do
    assert PortalPads.walk_in_door?(@pad)
    assert Enum.any?(PortalPads.lit_rule(@pad), &match?({_, 28_898}, &1))
    out = Teleporters.get("luminai-hybridization-complex:out")
    assert distance(out.position, place(@inside)) < 0.5
    assert distance(out.to.position, place(@glade)) < 0.5
    assert out in Teleporters.for_quest(@quest)
  end

  # The hall lies south of him (+z), and a yaw of 0 looks north. In a recording of the live quest he has his face to it
  # before anybody talks to him (https://www.youtube.com/watch?v=Tqs8uenz6b4&t=1841, 30:41 to 30:54).
  test "the Caretaker inside faces the hall the player comes up", %{zone: zone} do
    assert [him] = creatures_of(zone, @caretaker_unit, place(@caretaker_marker), 3.0)
    yaw = elem(him.entity.rotation, 0)
    assert -:math.cos(yaw) > 0.98, "he stands with a yaw of #{yaw}, his back to the hall"
  end

  # -- helpers ----------------------------------------------------------------------------

  defp join(zone, id, objectives, state, at) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    enter_at(zone, id, at)
  end

  # In the zone, and one step taken: a client reports its place many times a second, and the first report
  # after an arrival only notes the pads the player stands on (`Teleporters.step/4`).
  defp enter_at(zone, id, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 41, faction_id: 166],
        health: 1_000_000
      )

    walk(zone, guid, [offset(at, 0.3)])
    collect_packets(300)
    guid
  end

  defp pad(zone) do
    assert [pad | _] = creatures_of(zone, @pad, place(@glade), 10.0)
    pad.entity.guid
  end

  # What the player's connection does with `{:use_portal, unit}`: where it takes them.
  defp through({world, instance}, unit) do
    session = %{
      character_name: "Walker",
      character: %{level: 41, faction_id: 166},
      entity: %{position: @reported},
      world_id: world,
      zone_id: world,
      instance_id: instance
    }

    assert {[], _} = Instances.portal_interact(%{session_data: session}, unit)
    assert_receive {:teleport_to, %{world_id: 22, position: landing}}, 1_000
    landing
  end

  defp walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp offset({x, y, z}, dz), do: {x, y, z + dz}

  defp place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
