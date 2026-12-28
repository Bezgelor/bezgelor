defmodule BezgelorWorld.Quest.EarnestRequestTest do
  @moduledoc """
  "An Earnest Request" (9306), an item's imbuement: the Cassian Urn is picked up, and the Ghost of Lady Maxia leads its
  carrier to the hilltop graveyard (`BezgelorWorld.Escorts`, QuestObjective 17791). When she arrives the imbuement is
  done and its bonus works at once.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase

  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.{Escorts, Imbuements}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  # Doom-A-Tron 999, an implant.
  @item 40_358

  @quest 9306
  @walk 17_791
  @urn 54_885
  @ghost 54_883
  @guide 54_896
  @urn_at {-2582.0, -864.19, -1949.0}
  @graveyard {-2554.221, -820.218, -2113.376}

  setup do
    for {key, value} <- [escort_speed: 400.0, escort_park_ms: 100] do
      Application.put_env(:bezgelor_world, key, value)
      on_exit(fn -> Application.delete_env(:bezgelor_world, key) end)
    end

    zone =
      start_zone(
        world_id: 22,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, [22], BezgelorWorld.Scripts.Escorts, %{world_id: 22, slug: {:escorts, 22}}}]
      )

    # (after the zone: its start gives the test a database connection of its own)
    character = create_character!(create_account("urn").id, %{level: 15, world_id: 22, world_zone_id: 857})
    id = character.id

    item =
      Repo.insert!(%InventoryItem{character_id: id, item_id: @item, container_type: :equipped, slot: 16})

    WornCache.invalidate(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    {:ok, route} = Escorts.route(@walk)
    {:ok, id: id, item: item, zone: zone, route: route}
  end

  test "the urn and the ghost stand where the walk begins, and it ends at the graveyard", %{zone: zone, route: route} do
    assert [_] = creatures_of(zone, @urn, @urn_at, 1.0)
    assert [_] = creatures_of(zone, @ghost, @urn_at, 6.0)
    assert creatures_of(zone, @guide, @urn_at, 300.0) == []

    assert %{quest_id: @quest, index: 1, kind: :escort, creature_id: @guide} = route
    assert flat(hd(route.points), @urn_at) < 3.0
    assert flat(List.last(route.points), @graveyard) < 5.0
    # Over the ravine by the client's bridge (y -837), not on its floor (-858).
    over = Enum.min_by(route.points, &flat(&1, {-2518.0, 0.0, -2037.0}))
    assert flat(over, {-2518.0, 0.0, -2037.0}) < 5.0
    assert elem(over, 1) > -845.0
    # The client's own way (Spline2 17765): no leg climbs or falls like a wall, the player walks along.
    for [{_, y1, _} = a, {_, y2, _} = b] <- Enum.chunk_every(route.points, 2, 1, :discard) do
      assert abs(y2 - y1) <= 1.1 * flat(a, b) + 0.3
    end
  end

  test "with the urn in hand the ghost walks to the graveyard, and there the imbuement is done", ctx do
    %{id: id, item: item, zone: zone} = ctx
    Application.put_env(:bezgelor_world, :escort_wait_range, 10_000.0)
    Application.put_env(:bezgelor_world, :escort_fail_range, 10_000.0)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :escort_wait_range)
      Application.delete_env(:bezgelor_world, :escort_fail_range)
    end)

    accept(id, [1, 0])
    guid = enter_near(zone, id)
    before = properties(zone, guid)
    assert_action(zone, {:say, _, {:text_id, 525_878}}, 3_000)
    # (the packets of the entry, the character's properties among them, are out of the way of the check below)
    collect_packets_for(300)
    assert_action(zone, {:advance_objective, ^guid, @walk, 1}, 15_000)
    # The client's timed challenge "Carry the Cassian Urn to the graveyard before time runs out" is done with it.
    assert Enum.any?(actions(zone), &match?({_, {:challenge, ^guid, {:advance, 1}, 1054}}, &1))
    # (the script's record keeps the last actions only: her first line is out of it by now)
    said = for {_, {:say, _, {:text_id, text}}} <- actions(zone), text != 525_878, do: text
    assert said == [525_880, 565_775]

    assert eventually(fn -> quest(id).state == QuestLog.state(:completed) end, 3_000)
    assert Repo.get!(InventoryItem, item.id).imbuement_progress == 1

    # The zone reckons with the bonus, and the player's client is sent the properties again.
    [property | _] = @item |> Imbuements.budgets(1) |> Map.keys()
    assert eventually(fn -> Map.get(properties(zone, guid), property, 0.0) > Map.get(before, property, 0.0) end, 3_000)
    sent = for {:server_entity_properties_update, data} <- collect_packets_for(300), do: sent_value(data, guid, property)
    assert Enum.any?(sent, &(&1 != nil and &1 > Map.get(before, property, 0.0))), inspect(sent)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) == [] end, 3_000)
  end

  test "before the urn is picked up she calls the player once and does not walk", %{id: id, zone: zone} do
    accept(id, [0, 0])
    enter_near(zone, id)
    assert_action(zone, {:say, _, {:text_id, 565_087}}, 3_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 565_087}}} <- actions(zone), do: :called) == 1
    assert creatures_of(zone, @guide, @urn_at, 400.0) == []
  end

  test "she calls a player who falls behind once, and scolds one she has lost", %{id: id, zone: zone} do
    accept(id, [1, 0])
    guid = enter_near(zone, id)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) != [] end, 3_000)

    # Behind the urn, away from the way: farther than she waits for (25 m), nearer than she gives up (100 m).
    {x, y, z} = @urn_at
    Instance.player_moved(zone, guid, {x - 40.0, y, z + 40.0}, nil)
    assert_action(zone, {:say, _, {:text_id, 538_352}}, 4_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 538_352}}} <- actions(zone), do: :called) == 1

    # Near enough for her to go on, but not caught up: she stops farther on and does not say it again.
    [guide] = creatures_of(zone, @guide, @urn_at, 400.0)
    {gx, gy, gz} = guide.entity.position
    Instance.player_moved(zone, guid, {gx - 20.0, gy, gz}, nil)
    assert eventually(fn -> hd(creatures_of(zone, @guide, @urn_at, 400.0)).entity.position != guide.entity.position end, 3_000)
    Process.sleep(2_200)
    assert length(for {_, {:say, _, {:text_id, 538_352}}} <- actions(zone), do: :called) == 1

    Instance.player_moved(zone, guid, {x - 150.0, y, z + 150.0}, nil)
    assert_action(zone, {:say, _, {:text_id, 538_350}}, 4_000)
    assert eventually(fn -> creatures_of(zone, @guide, @urn_at, 400.0) == [] end, 3_000)
  end

  # The value of `property` in the player's ServerEntityPropertiesUpdate, or nil.
  defp sent_value(<<guid::little-32, _count, entries::binary>>, guid, property) do
    for(<<id, _base::little-float-32, value::little-float-32 <- entries>>, id == property, do: value) |> List.last()
  end

  defp sent_value(_data, _guid, _property), do: nil

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp properties({world, instance}, guid),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance))).player_info[guid].properties

  defp accept(id, objectives),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil})

  defp enter_near(zone, id) do
    {x, y, z} = @urn_at
    enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 15, faction_id: 166], health: 1_000_000)
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2))
end
