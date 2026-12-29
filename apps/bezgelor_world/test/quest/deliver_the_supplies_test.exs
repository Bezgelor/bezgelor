defmodule BezgelorWorld.Quest.DeliverTheSuppliesTest do
  @moduledoc """
  "Deliver the Supplies" (4749, Nibben's Ranch in Galeras, GitHub #3967) as a recording of the live quest shows it
  (`BezgelorWorld.Scripts.Escorts`, the `scene` of `escort_routes.json`): the Pack Kurg waits until its supplies are
  inspected, two farmhands walk behind it, three ambushes stop it until their attackers are dead, and the handlers of
  Tempest Refuge greet it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.MemoryStore

  @quest 4749
  @escort 6604
  @kurg 17_499
  @parked 56_492
  @farmhand 17_572
  @ranch {5125.6, -909.5, -2038.6}
  @refuge {5118.8, -904.5, -2268.4}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 863_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [51], BezgelorWorld.Scripts.Escorts, %{world_id: 51, slug: {:escorts, 51}}}
        ]
      )

    {:ok, route} = Escorts.route(@escort)
    {:ok, id: id, zone: zone, route: route}
  end

  test "the data: 5 m/s, a start by use, and an ambush at three of the spline's events", %{
    route: route
  } do
    assert route.speed == 5.0
    assert route.starts_on_use

    assert for(a <- route.scene.ambushes, do: {a.event_id, a.creature_ids}) == [
             {2, [17_568, 17_569]},
             {3, [17_568, 17_570, 17_570]},
             {4, [17_566]}
           ]

    # (the nodes are the spline's, whose events stand at 132, 212 and 290 m of its way)
    for {%{node: node}, metres} <- Enum.zip(route.scene.ambushes, [132, 212, 290]) do
      way = route.points |> Enum.take(node + 1) |> Enum.chunk_every(2, 1, :discard)
      assert_in_delta Enum.reduce(way, 0, fn [a, b], sum -> sum + distance(a, b) end), metres, 2
    end

    # No other escort of the data starts so: 6604 alone is SucceedCSI on a unit with a spell of its own.
    assert for(r <- BezgelorData.Store.escort_routes(), r[:starts_on_use], do: r.objective_id) ==
             [@escort]
  end

  # Report 4361: the kurg left at once.
  test "the kurg stands until it is used, however near the player is", %{id: id, zone: zone} do
    guid = at(zone, id, @ranch)
    [kurg] = kurgs(zone)
    Process.sleep(2_500)
    assert [%{entity: %{guid: same}}] = kurgs(zone)
    assert same == kurg.entity.guid
    refute Instance.unseen?(info(zone, guid), kurg.entity.guid)
  end

  test "used, it sets out with two farmhands behind it, and stops at the first ambush until it is won",
       %{id: id, zone: zone, route: route} do
    speed(60.0)
    guid = at(zone, id, @ranch)
    walking = use_kurg(zone, guid)
    assert line(2_000) == 157_874
    assert length(creatures_of(zone, @farmhand, @ranch, 30.0)) == 2

    assert_action(zone, {:timer, {:depart, _}, 3_000, _})
    # What the client reads to stop offering the kurg (Prerequisite 20687).
    assert escorting?(zone, guid)

    [first, second, third] = route.scene.ambushes
    fight(zone, guid, route, first, walking, 157_881)
    fight(zone, guid, route, second, walking, 534_213)
    fight(zone, guid, route, third, walking, 175_496)

    Instance.player_moved(zone, guid, @refuge, nil)
    assert eventually(fn -> objectives(id) == [1] end, 10_000), inspect(objectives(id))
    assert line(2_000) == 175_488
    assert line(7_000) == 175_489
    refute escorting?(zone, guid)

    # The parked kurg is there for them now, 18 m on from where the walking one went.
    assert_in_delta distance(List.last(route.points), @refuge), 18.0, 1.0
    assert creatures_of(zone, @kurg, @refuge, 40.0) == []
    [parked] = creatures_of(zone, @parked, @refuge, 5.0)
    refute Instance.unseen?(info(zone, guid), parked.entity.guid)
    assert script_errors(zone) == []
  end

  # At its own 5 m/s, to the first ambush (132 m): who walks along, who fights, and what the kurg loses.
  test "the farmhands walk behind the kurg and fight, and it is hurt a little", %{
    id: id,
    zone: zone,
    route: route
  } do
    guid = at(zone, id, @ranch)
    walking = use_kurg(zone, guid)
    [ambush | _] = route.scene.ambushes
    place = Enum.at(route.points, ambush.node)

    Process.sleep(12_000)
    at = position(zone, walking)
    assert_in_delta distance(at, @ranch), 40.0, 15.0
    farmhands = creatures_of(zone, @farmhand, at, 20.0)
    assert [one, two] = farmhands

    assert distance(one.entity.position, two.entity.position) > 2.0,
           "one farmhand stands in the other"

    for f <- farmhands, do: assert(distance(f.entity.position, at) > 3.0)

    # The player is far ahead: nobody comes until they are near.
    Instance.player_moved(zone, guid, @refuge, nil)
    assert eventually(fn -> distance(position(zone, walking), place) < 0.5 end, 30_000)
    Process.sleep(2_000)
    assert foes(zone, ambush, place) == []
    Instance.player_moved(zone, guid, place, nil)
    assert eventually(fn -> length(foes(zone, ambush, place)) == 2 end, 3_000)

    assert_action(
      zone,
      {:cast, _farmhand, _spell, _foe, [visual_only: true, visual_target: true]},
      8_000
    )

    Process.sleep(5_000)
    %{entity: %{health: health, max_health: max}} = creature(zone, walking)
    assert health < max
    assert health > 0.9 * max, "the kurg lost #{max - health} of #{max}"

    # However long the fight takes, a tenth is left.
    floor = div(max, 10)
    kurg = walking.entity.guid
    :ok = Instance.update_creature(zone, kurg, &put_in(&1.entity, %{&1.entity | health: floor + 1}))
    assert eventually(fn -> creature(zone, walking).entity.health == floor end, 6_000)
    Process.sleep(2_000)
    assert creature(zone, walking).entity.health == floor
    assert script_errors(zone) == []
  end

  test "a second player inspects the kurg at once, and not the first one's on its way", %{
    id: id,
    zone: zone
  } do
    first = at(zone, id, @ranch)
    walking = use_kurg(zone, first)

    other = id + 500_000
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    second = at(zone, other, @ranch)

    # (on its way, after the 3 s it stands beside the ranch's)
    assert eventually(fn -> distance(position(zone, walking), @ranch) > 8.0 end, 8_000)
    Instance.activate_unit(zone, second, walking.entity.guid)
    Process.sleep(3_500)
    assert length(creatures_of(zone, @kurg, @ranch, 120.0)) == 2

    world = Enum.find(kurgs(zone), &(&1.entity.guid != walking.entity.guid))
    Instance.activate_unit(zone, second, world.entity.guid)
    assert eventually(fn -> length(creatures_of(zone, @kurg, @ranch, 120.0)) == 3 end, 5_000)
  end

  test "the kurg is not used again by who escorts one, nor with the quest achieved", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, @ranch)
    [world] = kurgs(zone)
    use_kurg(zone, guid)
    Instance.activate_unit(zone, guid, world.entity.guid)
    Process.sleep(3_000)
    assert length(creatures_of(zone, @kurg, @ranch, 80.0)) == 2

    done = id + 500_000
    MemoryStore.reset(done)
    on_exit(fn -> MemoryStore.reset(done) end)
    MemoryStore.save_quest(done, %{id: @quest, state: 2, flags: 2, objectives: [1], reset: nil})
    achieved = enter(zone, connection(), id: done, position: @ranch, character: [level: 15])
    Instance.activate_unit(zone, achieved, world.entity.guid)
    Process.sleep(3_000)
    assert length(creatures_of(zone, @kurg, @ranch, 80.0)) == 2
  end

  # Both kurgs stand there for a second while the client fades the player's own in.
  test "in the second both kurgs stand there: no second use, and a logout leaves the ranch's", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, @ranch)
    [world] = kurgs(zone)
    Instance.activate_unit(zone, guid, world.entity.guid)
    assert eventually(fn -> length(kurgs(zone)) == 2 end, 5_000)
    refute Instance.unseen?(info(zone, guid), world.entity.guid)

    trigger(zone, "Escorts", :on_activate, [
      %{guid: guid},
      %{guid: world.entity.guid, creature_id: @kurg},
      :activate
    ])

    assert length(kurgs(zone)) == 2
    assert length(creatures_of(zone, @farmhand, @ranch, 40.0)) == 2

    Instance.remove_entity(zone, guid)
    assert eventually(fn -> length(kurgs(zone)) == 1 end, 2_000)
    Process.sleep(1_500)
    assert [%{entity: %{guid: left}}] = kurgs(zone)
    assert left == world.entity.guid
    assert creatures_of(zone, @farmhand, @ranch, 40.0) == []
    assert script_errors(zone) == []

    back = at(zone, id, @ranch)
    refute Instance.unseen?(info(zone, back), world.entity.guid)
  end

  test "a kurg left behind is lost, and stands at the ranch until it is used again", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, @ranch)
    walking = use_kurg(zone, guid)
    assert length(creatures_of(zone, @farmhand, @ranch, 30.0)) == 2

    Instance.player_moved(zone, guid, {5300.0, -890.0, -1900.0}, nil)
    assert eventually(fn -> creature(zone, walking) == nil end, 5_000)
    assert objectives(id) == [0]
    assert creatures_of(zone, @farmhand, @ranch, 60.0) == []
    refute escorting?(zone, guid)

    Instance.player_moved(zone, guid, @ranch, nil)
    Process.sleep(2_500)
    assert [kurg] = kurgs(zone)
    refute Instance.unseen?(info(zone, guid), kurg.entity.guid)
    again = use_kurg(zone, guid)
    assert again.entity.guid != walking.entity.guid
  end

  # -- helpers -----------------------------------------------------------------------------------------------

  defp escorting?(zone, guid),
    do: Enum.any?(info(zone, guid)[:auras] || %{}, fn {_, aura} -> aura[:spell4_id] == 48_825 end)

  defp speed(value) do
    Application.put_env(:bezgelor_world, :escort_speed, value)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :escort_speed) end)
  end

  # The world's kurg used by the player; the player's own takes its place there.
  defp use_kurg(zone, guid) do
    [kurg | _] = Enum.reject(kurgs(zone), &Map.has_key?(&1.spawn_def, :only_for))
    Instance.activate_unit(zone, guid, kurg.entity.guid)
    assert eventually(fn -> length(kurgs(zone)) == 2 end, 5_000)
    [walking] = Enum.reject(kurgs(zone), &(&1.entity.guid == kurg.entity.guid))
    # (not at once: the client fades the new one in)
    refute Instance.unseen?(info(zone, guid), kurg.entity.guid)
    assert eventually(fn -> Instance.unseen?(info(zone, guid), kurg.entity.guid) end, 2_500)
    walking
  end

  # The player goes to the ambush, who come and stop the kurg; they die, and it goes on.
  defp fight(zone, guid, route, ambush, walking, text) do
    place = Enum.at(route.points, ambush.node)
    Instance.player_moved(zone, guid, place, nil)
    assert eventually(fn -> foes(zone, ambush, place) != [] end, 15_000)
    foes = foes(zone, ambush, place)
    assert Enum.sort(for(f <- foes, do: f.entity.creature_id)) == Enum.sort(ambush.creature_ids)
    assert line(3_000) == text

    Process.sleep(1_200)
    assert distance(position(zone, walking), place) < 1.5, "the kurg went on in the fight"

    for foe <- foes, do: damage(zone, foe.entity.guid, guid, 1_000_000)
    assert eventually(fn -> distance(position(zone, walking), place) > 3.0 end, 5_000)
  end

  defp foes(zone, ambush, place),
    do: ambush.creature_ids |> Enum.uniq() |> Enum.flat_map(&creatures_of(zone, &1, place, 40.0))

  defp kurgs(zone), do: creatures_of(zone, @kurg, @ranch, 30.0)

  defp creature(zone, %{entity: %{guid: guid, creature_id: id}}),
    do: Enum.find(creatures_of(zone, id, @ranch, 600.0), &(&1.entity.guid == guid))

  defp position(zone, unit), do: creature(zone, unit).entity.position

  defp at(zone, id, position) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    guid = enter(zone, connection(), id: id, position: position, character: [level: 15])
    Instance.player_moved(zone, guid, position, nil)
    guid
  end

  defp info(zone, guid) do
    {w, i} = zone
    :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  @lines [157_874, 157_881, 534_213, 175_496, 175_488, 175_489]

  # The next of the scene's lines a unit says (ServerChat, NPC Say), read back to its id, or nil.
  defp line(timeout) do
    receive do
      {:sent, :server_chat, data, _} ->
        text = chat_text(data)
        Enum.find(@lines, &(BezgelorData.get_text(&1) == {:ok, text})) || line(timeout)
    after
      timeout -> nil
    end
  end

  # ServerChat's text (`BezgelorProtocol.Packets.World.ServerChat.write/2`).
  defp chat_text(data) do
    alias BezgelorProtocol.PacketReader

    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end
end
