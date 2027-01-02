defmodule BezgelorWorld.Tradeskills.NodeKindsTest do
  @moduledoc """
  A gathering place where the live game had now one plant and now another (`kinds` of its spawn, GitHub #4490): one node
  stands there, its kind is drawn when the zone loads and each time it comes back, and it is the same for everybody.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorWorld.Zone.{Creatures, Harvest}

  @moduletag :database
  @moduletag :capture_log
  @moduletag timeout: 300_000

  @farside 1421
  @farming 20
  # where the report was made, in Bio-Dome 4's Crystalline Waste
  @place {4299.0, -902.5, -1378.0}
  @coralscale 23_293
  @logicleaf 23_294
  @overgrown_logicleaf 26_179
  @overgrown_coralscale 27_959
  @kinds [@coralscale, @logicleaf, @overgrown_logicleaf, @overgrown_coralscale]

  describe "a node that comes back" do
    setup do
      :rand.seed(:exsss, {4, 4, 90})

      kinds =
        for {id, display, weight} <- [
              {@coralscale, 24_922, 60},
              {@logicleaf, 24_932, 30},
              {@overgrown_logicleaf, 24_932, 10}
            ],
            do: %{creature_id: id, display_info: display, weight: weight}

      spawn_def = %{
        entity_type: 5,
        creature_id: @coralscale,
        display_info: 24_922,
        position: [0.0, 0.0, 0.0],
        kinds: kinds
      }

      %{state: %{zone_creatures: Creatures.new(@farside)}, spawn_def: spawn_def}
    end

    test "is one of its place's kinds, by their weights, in that kind's look", %{
      state: state,
      spawn_def: spawn_def
    } do
      {seen, _last} =
        Enum.map_reduce(1..1_000, spawn_def, fn _, spawn_def ->
          node = state |> Harvest.respawn(spawn_def) |> node_of()
          {{node.entity.creature_id, node.entity.display_info}, node.spawn_def}
        end)

      # (seeded: always the same draws)
      shares = Enum.frequencies(seen)

      assert Map.keys(shares) == [
               {@coralscale, 24_922},
               {@logicleaf, 24_932},
               {@overgrown_logicleaf, 24_932}
             ]

      assert_in_delta shares[{@coralscale, 24_922}], 600, 50
      assert_in_delta shares[{@logicleaf, 24_932}], 300, 50
      assert_in_delta shares[{@overgrown_logicleaf, 24_932}], 100, 30
    end

    test "without other kinds is what it was", %{state: state, spawn_def: spawn_def} do
      alone = Map.delete(spawn_def, :kinds)

      for _ <- 1..50 do
        node = state |> Harvest.respawn(alone) |> node_of()
        assert {node.entity.creature_id, node.entity.display_info} == {@coralscale, 24_922}
      end
    end

    defp node_of(state) do
      {[node], companions} =
        state.zone_creatures.creatures
        |> Map.values()
        |> Enum.split_with(&(&1.spawn_def[:entity_type] == 5))

      # The unit that gives it its "F" prompt is that kind's.
      assert [node.entity.creature_id] == for(c <- companions, do: c.spawn_def.harvest_companion)
      node
    end
  end

  test "Farside: one plant at a place, the same for two players; both ways to gather it pay, and another kind comes back" do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})

    zone =
      start_zone(
        world_id: @farside,
        instance_id: 844_900 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)

    # The kinds were drawn when the zone loaded: of 86 places some have the kind their row names and some another.
    {:ok, data} = BezgelorData.Store.get_creature_spawns(@farside)

    rows =
      for %{kinds: _, position: p, creature_id: id} <- data.object_spawns, into: %{}, do: {p, id}

    as_named =
      for c <- farming(zone, {3_000.0, -700.0, -4_000.0}, 20_000.0),
          is_map_key(c.spawn_def, :kinds),
          do: c.entity.creature_id == Map.fetch!(rows, c.spawn_def.position)

    assert length(as_named) == 86

    assert Enum.uniq(as_named) |> Enum.sort() == [false, true],
           "no place has another kind than its row names"

    [finder, friend] =
      for name <- ["Finder", "Friend"] do
        p = player("#{name}#{System.unique_integer([:positive])}", level: 35)
        conn = connection()

        guid =
          enter(zone, conn,
            id: p.character.id,
            position: @place,
            character: [level: 35, name: p.character.name],
            health: 90_000
          )

        %{guid: guid, conn: conn}
      end

    for how <- [:press, :hit] do
      # One node of farming, with one companion, for whoever asks.
      assert [node] = farming(zone, @place, 12.0)
      assert node.entity.creature_id in @kinds
      assert [companion] = companions(zone)
      assert companion.spawn_def.harvest_companion == node.entity.creature_id

      before = drops(pid)
      if how == :press, do: Instance.activate_unit(zone, finder.guid, node.entity.guid, :plain)
      if how == :hit, do: Instance.damage_creature(zone, node.entity.guid, friend.guid, 999_999)

      plant = plant(node.entity.creature_id)

      assert eventually(fn -> Enum.any?(drops(pid) -- before, &(&1.item == plant)) end, 5_000),
             "#{how}: no #{plant}"

      assert farming(zone, @place, 12.0) == []
      assert companions(zone) == []

      send(pid, {:harvest_respawn, node.spawn_def})
      assert [_] = farming(zone, @place, 12.0)
    end

    # It comes back as another kind before long (not once in 300 times: 1 in 10^50).
    [first] = farming(zone, @place, 12.0)

    other =
      Enum.reduce_while(1..300, first, fn _, node ->
        Instance.damage_creature(zone, node.entity.guid, finder.guid, 999_999)
        send(pid, {:harvest_respawn, node.spawn_def})
        [node] = farming(zone, @place, 12.0)

        if node.entity.creature_id == first.entity.creature_id,
          do: {:cont, node},
          else: {:halt, node}
      end)

    assert other.entity.creature_id in (@kinds -- [first.entity.creature_id])
  end

  defp farming(zone, place, reach) do
    for c <- Instance.creatures_in_range(zone, place, reach),
        %{tradeskill_id: @farming} <- [Harvest.gathering_node(c.entity.creature_id)],
        do: c
  end

  defp companions(zone),
    do:
      for(
        c <- Instance.creatures_in_range(zone, @place, 12.0),
        is_map_key(c.spawn_def, :harvest_companion),
        do: c
      )

  defp drops(pid),
    do: for(d <- Instance.loot_list(pid).drops, do: %{id: d.id, item: d.drop[:item_id]})

  # The plant a kind gives, by `BezgelorWorld.Harvest.Yields`.
  defp plant(creature_id) do
    info = Harvest.gathering_node(creature_id)
    BezgelorWorld.Harvest.Yields.roll(info) |> hd() |> Map.fetch!(:item_id)
  end
end
