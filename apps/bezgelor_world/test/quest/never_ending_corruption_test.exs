defmodule BezgelorWorld.Quest.NeverEndingCorruptionTest do
  @moduledoc """
  "The Never-Ending Corruption" (9013, Blighthaven; issue 3265): the Crumbling Floor above the Nursery held, the pads
  inside led nowhere and the Surface Portal did nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CrumblingFloor
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  @quest 9013
  @floor 52_496
  @target 59_946
  @portal 54_034
  @knockdown 8
  @floor_marker 40_798
  @checkpoint_zone 2858
  @entrance_hall_zone 2877

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [
          {:creature, [@floor], CrumblingFloor, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp accept(id),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

  defp arrive(zone, id, position) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 50],
        health: 60_000
      )

    collect_packets(200)
    guid
  end

  defp step_to(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp beside(id, metres) do
    {x, y, z} = marker(id)
    {x + metres, y, z}
  end

  defp unit(zone, creature_id, at) do
    [%{entity: %{guid: guid}} = unit] = creatures_of(zone, creature_id, at, 8.0)
    {guid, unit}
  end

  defp open?(zone, guid), do: Instance.get_creature(zone, guid)[:door_open] == true

  defp in_reach(zone) do
    %{id: script} = script(zone, "CrumblingFloor")

    for {_key, %{id: ^script, in_range: in_range}} <- zone_state(zone).scripts.instances,
        guid <- in_range,
        do: guid
  end

  defp zone_state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp floor_actions(zone), do: for({_name, action} <- actions(zone), do: action)
  defp casts(zone), do: for({:cast, _, _, _, _} = action <- floor_actions(zone), do: action)
  defp closings(zone), do: Enum.count(floor_actions(zone), &match?({:timer, :close, _, _}, &1))

  defp knocked_down?(zone, guid) do
    auras = Map.get(zone_state(zone).player_info[guid], :auras) || %{}
    Enum.any?(auras, fn {_, aura} -> aura[:cc_state] == @knockdown end)
  end

  test "the floor lies whole on its prop, breaks under a player without the quest, and throws who stands below",
       %{
         id: id,
         zone: zone
       } do
    guid = arrive(zone, id, beside(@floor_marker, 20.0))
    {floor, unit} = unit(zone, @floor, marker(@floor_marker))
    {target, _} = unit(zone, @target, {2426.2, -999.68, -6323.78})

    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 3_766_416
    assert {CrumblingFloor, nil} in Registry.lookup(:creature, @floor)

    # Someone in the hall, 8 m from the target. (The two arrive before the cast, which runs 2 s.)
    below = arrive(zone, id + 1, {2426.2, -999.68, -6331.8})
    health = zone_state(zone).entities[guid].health

    step_to(zone, guid, beside(@floor_marker, 6.0))
    Process.sleep(600)
    assert casts(zone) == []

    step_to(zone, guid, marker(@floor_marker))
    assert_action(zone, {:cast, ^target, 70_394, ^target, _})
    assert_action(zone, {:timer, :break, 700, nil})
    assert eventually(fn -> open?(zone, floor) end, 3_000)

    # The one who falls is still 45 m above the target as its cast ends.
    {x, _, z} = marker(@floor_marker)
    step_to(zone, guid, {x, -954.0, z})
    assert eventually(fn -> knocked_down?(zone, below) end, 4_000)
    refute knocked_down?(zone, guid)
    assert zone_state(zone).entities[guid].health == health

    # The cast is over and the floor open: who comes now falls through, with no other cast. (The tick has to see the
    # first visit's end before it notices a second.)
    assert eventually(fn -> in_reach(zone) == [] end, 3_000)
    step_to(zone, guid, marker(@floor_marker))
    assert eventually(fn -> closings(zone) == 2 end, 3_000)
    assert [_one] = casts(zone)
  end

  test "a second player who comes to the broken floor starts no other cast", %{id: id, zone: zone} do
    first = arrive(zone, id, beside(@floor_marker, 20.0))
    second = arrive(zone, id + 1, beside(@floor_marker, -20.0))
    step_to(zone, first, marker(@floor_marker))
    step_to(zone, second, marker(@floor_marker))

    assert eventually(fn -> closings(zone) == 2 end, 1_500)
    assert [{:cast, _, 70_394, _, _}] = casts(zone)
  end

  test "the floor closes behind the last player, not under one who stands there", %{
    id: id,
    zone: zone
  } do
    guid = arrive(zone, id, beside(@floor_marker, 20.0))
    {floor, _} = unit(zone, @floor, marker(@floor_marker))
    step_to(zone, guid, marker(@floor_marker))
    assert eventually(fn -> open?(zone, floor) end, 3_000)

    before = closings(zone)
    trigger(zone, "CrumblingFloor", :on_timer, [:close, nil])
    assert eventually(fn -> closings(zone) == before + 1 end, 3_000)
    assert open?(zone, floor)

    step_to(zone, guid, marker(41_220))

    # (the zone's next tick sees that the player has left)
    assert eventually(
             fn ->
               trigger(zone, "CrumblingFloor", :on_timer, [:close, nil])
               not open?(zone, floor)
             end,
             5_000
           )

    # It breaks again for the next one.
    step_to(zone, guid, marker(@floor_marker))
    assert eventually(fn -> open?(zone, floor) end, 3_000)
  end

  test "the hall's pad leads into the Nursery Checkpoint, which does the step", %{
    id: id,
    zone: zone
  } do
    accept(id)
    guid = arrive(zone, id, beside(41_219, 12.0))
    Instance.zone_entered(zone, guid, @entrance_hall_zone)
    _ = Instance.info(zone)
    assert get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [0]

    # (a pad fires on being stepped onto, not for one who is first seen on it)
    step_to(zone, guid, beside(41_219, 8.0))
    step_to(zone, guid, marker(41_219))
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(41_222)) < 0.5

    Instance.zone_entered(zone, guid, @checkpoint_zone)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [1] end,
             5_000
           )
  end

  test "the Surface Portal leads out to the slab before the tower, for anyone", %{
    id: id,
    zone: zone
  } do
    guid = arrive(zone, id, marker(41_220))
    {portal, _} = unit(zone, @portal, marker(41_220))
    Instance.activate_unit(zone, guid, portal)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(41_221)) < 0.5
  end

  # {the pad, the pad it leads to}, from the entrance hall inwards.
  @pads [
    {41_219, 41_222},
    {41_223, 41_226},
    {41_227, 41_229},
    {41_244, 41_266},
    {41_245, 41_251},
    {41_246, 41_252},
    {41_247, 41_253},
    {41_248, 41_256},
    {41_249, 41_255},
    {41_250, 41_254}
  ]

  test "nobody stands on the floor: Drusera offers and takes in the quest by her calls", %{
    id: id,
    zone: zone
  } do
    arrive(zone, id, beside(@floor_marker, 20.0))
    assert creatures_of(zone, 52_445, marker(@floor_marker), 100_000.0) == []
  end

  test "every room of the Nursery is joined to the one before it, both ways" do
    pads = Teleporters.for_world(1061)

    for {outer, inner} <- @pads, {from, to} <- [{outer, inner}, {inner, outer}] do
      assert [pad] = Teleporters.inside(pads, marker(from)), "one pad at #{from}"

      assert distance(pad.to.position, marker(to)) < 0.5, "#{from} leads to #{to}"
      assert pad.reverse
    end
  end
end
