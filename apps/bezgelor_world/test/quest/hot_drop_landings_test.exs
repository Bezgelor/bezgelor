defmodule BezgelorWorld.Quest.HotDropLandingsTest.Breach do
  @moduledoc false
  use BezgelorWorld.Script

  # In the circle of the landing zone a player steps on: one of the holdout's creatures from the breach (TargetGroup
  # 4732, which the landing's second damage row is for) and one of the wood's own. Neither fights or walks.
  @impl true
  def on_add_to_map(%{type: :player, position: {x, y, z}}, _ctx) do
    still = %{passive: true, stationary: true}

    [
      {:spawn, 38_297, {x + 6.0, y, z}, tag: :fodder},
      {:set_flags, {:spawned, :fodder}, still},
      {:spawn, 37_965, {x - 6.0, y, z}, tag: :bystander},
      {:set_flags, {:spawned, :bystander}, still}
    ]
  end

  def on_add_to_map(_entity, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.HotDropLandingsTest.PlainPod do
  @moduledoc false
  use BezgelorWorld.Script

  # The same pod and the same landing, cast as the client's rows have it: nobody is spared.
  @impl true
  def on_timer(:fall, at, _ctx) do
    [
      {:spawn, 38_428, at, tag: :pod},
      {:set_flags, {:spawned, :pod}, %{passive: true, invulnerable: true, stationary: true}},
      {:timer, :land, 250}
    ]
  end

  def on_timer(:land, _data, _ctx), do: [{:cast, {:spawned, :pod}, 40_828, {:spawned, :pod}}]
end

defmodule BezgelorWorld.Quest.HotDropLandingsTest do
  @moduledoc """
  Hot Drop Soldiers (7663, Dominion) and Hot Drop Troopers (8053, Exile), Grimvault, GitHub #1160 (reports 889, 2583,
  2625), on the world's own spawns (world 1061) with the world's own scripts: a used Drop Spot counted, but no pod came
  down and no soldier stepped out of one, and the three spots stood in a ring round the area's marker instead of on the
  landing zones (`BezgelorWorld.Scripts.HotDropLandings`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.HotDropLandings
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 180_000

  @grimvault 1061
  @fodder 38_297
  @bystander 37_965
  # The Engineer's Artillerybot (Spell4Base, as its button names it).
  @artillerybot 27_002
  # The Drop Spots' activate spell (Creature2 spell4IdActivate00), a 2 s cast.
  @use 1_817
  @flare 58_543
  @accepted 1

  # quest => its Drop Spot, pod, soldier, a faction that has it, and the places of its QuestDirection (351, 405).
  @sides %{
    7663 => %{
      spot: 38_196,
      pod: 38_428,
      soldier: 40_892,
      faction: 166,
      places: [
        {3243.514, -954.273, 460.06},
        {3200.574, -952.967, 402.022},
        {3220.186, -952.501, 354.363},
        {3166.522, -953.058, 344.016},
        {3122.814, -953.092, 445.496}
      ]
    },
    8053 => %{
      spot: 40_231,
      pod: 40_371,
      soldier: 40_890,
      faction: 167,
      places: [
        {778.702, -929.479, 67.785},
        {687.089, -926.121, 73.585},
        {795.462, -931.628, 217.136},
        {654.154, -907.022, 200.18},
        {668.465, -899.278, 265.311}
      ]
    }
  }

  # (`scripts: nil`: the world's own)
  defp in_grimvault(_context), do: {:ok, zone: grimvault(nil)}

  defp grimvault(scripts) do
    start_zone(
      world_id: @grimvault,
      instance_id: 846_000 + System.unique_integer([:positive]),
      load_timeout: 120_000,
      scripts: scripts
    )
  end

  test "a Drop Spot stands on each landing zone, inside its ring of captured flares" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@grimvault)
    at = fn id -> for %{creature_id: ^id} = d <- defs, do: List.to_tuple(d.position) end
    flares = at.(@flare)

    for {quest, side} <- @sides do
      spots = at.(side.spot)
      assert length(spots) == 5, "#{quest}: #{inspect(spots)}"

      for place <- side.places do
        assert Enum.any?(spots, &(dist(&1, place) < 1.0)),
               "#{quest}: no Drop Spot at #{inspect(place)}"

        assert Enum.count(flares, &(dist(&1, place) < 20.0)) >= 4
      end
    end
  end

  describe "in Grimvault" do
    setup :in_grimvault

    for quest <- [7663, 8053] do
      test "#{quest}: a used Drop Spot brings a pod down, and a soldier with it", %{zone: zone} do
        quest = unquote(quest)
        side = @sides[quest]
        place = hd(side.places)
        spot = spot(zone, side, place)
        id = with_quest(quest)
        guid = enter_at(zone, id, place, side.faction, 0.8)

        Instance.activate_unit(zone, guid, spot)
        assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) != [] end, 5_000)
        assert eventually(fn -> flares(id, quest) == 1 end, 3_000)
        # He comes with the pod's landing, not before.
        assert creatures_of(zone, side.soldier, place, 10.0) == []

        assert eventually(fn -> creatures_of(zone, side.soldier, place, 10.0) != [] end, 9_000)
        assert [_] = creatures_of(zone, side.pod, place, 3.0)

        # The pod goes first; the soldier keeps the zone a while longer.
        assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) == [] end, 12_000)
        assert [_] = creatures_of(zone, side.soldier, place, 10.0)
        trigger(zone, "HotDropLandings", :on_timer, [{:soldier_gone, 1}, nil])
        assert eventually(fn -> creatures_of(zone, side.soldier, place, 10.0) == [] end, 2_000)
        assert script_errors(zone) == []
      end
    end

    for quest <- [7663, 8053] do
      test "#{quest}: three of the five landing zones do the step", %{zone: zone} do
        quest = unquote(quest)
        side = @sides[quest]
        id = with_quest(quest)
        guid = enter_at(zone, id, hd(side.places), side.faction, 0.8)

        for {{x, y, z} = place, n} <- side.places |> Enum.take(3) |> Enum.with_index(1) do
          Instance.player_moved(zone, guid, {x + 0.8, y, z}, nil)
          Instance.activate_unit(zone, guid, spot(zone, side, place))
          assert eventually(fn -> flares(id, quest) == n end, 6_000), "landing zone #{n}"
          assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) != [] end, 5_000)
        end

        assert script_errors(zone) == []
      end
    end

    test "a pod spares the players and a pet called while it falls", %{zone: zone} do
      side = @sides[7663]
      place = hd(side.places)
      # An Engineer, whose bot stands 2 m behind.
      guid = enter_at(zone, with_quest(7663), place, side.faction, 0.8, class: 2)

      Instance.activate_unit(zone, guid, spot(zone, side, place))
      # The pod casts its landing; the bot comes before it is down, and the soldier with it.
      await_spell_start(HotDropLandings.landing(), 5_000)
      pet = call_bot(zone, guid)
      unhurt = creature_health(zone, pet)
      assert unhurt > 0
      watch_health(pet)
      assert creatures_of(zone, side.soldier, place, 10.0) == []

      assert eventually(fn -> creatures_of(zone, side.soldier, place, 10.0) != [] end, 9_000)
      refute eventually(fn -> health(zone, guid) < 100_000 end, 1_000)
      assert creature_health(zone, pet) == unhurt

      refute pet_hurt?(pet, unhurt, 0)
      assert script_errors(zone) == []
    end

    test "a spot its player has used counts nothing more for them, and calls no second pod", %{
      zone: zone
    } do
      side = @sides[7663]
      place = hd(side.places)
      spot = spot(zone, side, place)
      id = with_quest(7663)
      guid = enter_at(zone, id, place, side.faction, 0.8)

      Instance.activate_unit(zone, guid, spot)
      assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) != [] end, 5_000)
      assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) == [] end, 20_000)

      # The use itself goes through: its 2 s cast is seen to start.
      collect_packets(200)
      Instance.activate_unit(zone, guid, spot)
      await_spell_start(@use, 2_000)
      refute eventually(fn -> creatures_of(zone, side.pod, place, 3.0) != [] end, 4_000)
      assert flares(id, 7663) == 1
      assert script_errors(zone) == []
    end

    test "a spot is used again once its pod has gone, and each soldier keeps his own minute", %{
      zone: zone
    } do
      side = @sides[7663]
      place = hd(side.places)
      spot = spot(zone, side, place)
      ids = [with_quest(7663), with_quest(7663)]
      [first, second] = for id <- ids, do: enter_at(zone, id, place, side.faction, 0.8)

      soldiers = fn ->
        zone |> creatures_of(side.soldier, place, 10.0) |> Enum.map(& &1.entity.guid)
      end

      Instance.activate_unit(zone, first, spot)
      assert eventually(fn -> length(soldiers.()) == 1 end, 12_000)
      landed = System.monotonic_time(:millisecond)
      [one] = soldiers.()
      assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) == [] end, 12_000)

      Instance.activate_unit(zone, second, spot)
      assert eventually(fn -> creatures_of(zone, side.pod, place, 3.0) != [] end, 5_000)
      assert eventually(fn -> length(soldiers.()) == 2 end, 12_000)
      [two] = soldiers.() -- [one]

      # The first goes after his minute, not before; the second stays for his.
      assert eventually(fn -> soldiers.() == [two] end, HotDropLandings.soldier_ms())
      assert System.monotonic_time(:millisecond) - landed >= HotDropLandings.soldier_ms() - 1_000
      assert eventually(fn -> soldiers.() == [] end, 30_000)

      # A landing leaves nothing behind in the script's state: the next one drops the tags of units that have gone.
      trigger(zone, "HotDropLandings", :on_timer, [{:open, 3}, landing(side, place, spot)])
      assert eventually(fn -> length(soldiers.()) == 1 end, 2_000)
      assert spawn_tags(zone) == [{:hazard_soldier, 3}]
      assert script_errors(zone) == []
    end

    test "two players at one spot both count it, and one pod comes down", %{zone: zone} do
      side = @sides[7663]
      place = hd(side.places)
      spot = spot(zone, side, place)
      ids = [with_quest(7663), with_quest(7663)]
      guids = for id <- ids, do: enter_at(zone, id, place, side.faction, 0.8)

      for guid <- guids, do: Instance.activate_unit(zone, guid, spot)
      assert eventually(fn -> Enum.all?(ids, &(flares(&1, 7663) == 1)) end, 6_000)
      assert [_] = creatures_of(zone, side.pod, place, 3.0)
      assert script_errors(zone) == []
    end
  end

  test "the same landing with nobody spared strikes the player and the pet in its circle" do
    side = @sides[7663]
    place = hd(side.places)
    zone = grimvault([{:map, [@grimvault], __MODULE__.PlainPod, nil}])
    guid = enter_at(zone, with_quest(7663), place, side.faction, 0.8, class: 2)
    pet = call_bot(zone, guid)
    unhurt = creature_health(zone, pet)

    watch_health(pet)
    trigger(zone, "PlainPod", :on_timer, [:fall, place])

    assert pet_hurt?(pet, unhurt, 9_000)
    assert eventually(fn -> health(zone, guid) < 100_000 end, 1_000)
    assert script_errors(zone) == []
  end

  for quest <- [7663, 8053] do
    test "#{quest}: the landing kills the breach's creatures in its circle and spares the others" do
      quest = unquote(quest)
      side = @sides[quest]
      place = hd(side.places)

      zone =
        grimvault([
          {:map, [@grimvault], HotDropLandings, nil},
          {:map, [@grimvault], __MODULE__.Breach, nil}
        ])

      guid = enter_at(zone, with_quest(quest), place, side.faction, 0.8)
      assert eventually(fn -> near(zone, @fodder, place) != [] end, 3_000)
      [fodder] = near(zone, @fodder, place)
      never_deflects(zone, fodder)
      [bystander] = near(zone, @bystander, place)
      unhurt = creature_health(zone, bystander)

      Instance.activate_unit(zone, guid, spot(zone, side, place))
      # The warning comes first: nothing is struck while the pod falls.
      await_spell_start(HotDropLandings.landing(), 5_000)
      assert [_] = near(zone, @fodder, place)

      assert eventually(fn -> near(zone, @fodder, place) == [] end, 9_000)
      assert eventually(fn -> creatures_of(zone, side.soldier, place, 10.0) != [] end, 2_000)
      assert creature_health(zone, bystander) == unhurt
      assert health(zone, guid) == 100_000
      assert script_errors(zone) == []
    end
  end

  test "the landing's spell and how long the pod stays are the client's" do
    assert HotDropLandings.landing() == 40_828
    assert {:ok, spell} = BezgelorData.Store.get(:spells, HotDropLandings.landing())
    assert spell.cast_time == 5_000
    # The flavor pod's DespawnUnit row (Spell4Effects 97371 of Spell4 42709).
    assert HotDropLandings.pod_stays_ms() == 8_750

    for {quest, side} <- @sides do
      assert HotDropLandings.drops()[side.spot] ==
               %{quest: quest, pod: side.pod, soldier: side.soldier}
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  # A character whose step "Set down flares" is open.
  defp with_quest(quest) do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: @accepted,
      flags: 2,
      objectives: [1, 0, 0],
      reset: nil
    })

    id
  end

  defp flares(id, quest),
    do: id |> MemoryStore.dump() |> get_in([:quests, quest, :objectives]) |> Enum.at(1)

  defp spot(zone, side, place) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, side.spot, place, 3.0)
    guid
  end

  defp enter_at(zone, id, {x, y, z}, faction, aside, character \\ []) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + aside, y, z},
        character: [level: 50, faction_id: faction] ++ character,
        health: 100_000,
        luck: false
      )

    # (the zone caps the health of `enter/3` at the character's own)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
    collect_packets(200)
    guid
  end

  # The Engineer's bot, in the zone.
  defp call_bot(zone, guid) do
    request = %{spell4_base_id: @artillerybot, target_id: guid, client_cast_id: 1}
    Instance.cast_spell(zone, guid, request)
    assert eventually(fn -> pets(zone, guid) != [] end, 4_000)
    [pet] = pets(zone, guid)
    never_deflects(zone, pet)
    pet
  end

  # One landing is enough to see (33, 101: the 5 % of the hits that every creature deflects).
  defp never_deflects(zone, creature) do
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        properties = Map.merge(Map.get(c.entity, :properties) || %{}, %{33 => 0.0, 101 => 0.0})
        %{c | entity: Map.put(c.entity, :properties, properties)}
      end)
  end

  defp landing(side, place, spot), do: %{n: 3, spot: spot, at: place, soldier: side.soldier}

  # The living ones (`creatures_of/4` lists corpses too).
  defp near(zone, creature_id, place) do
    for c <- creatures_of(zone, creature_id, place, 8.0), c.entity.health > 0, do: c.entity.guid
  end

  defp zone_state({world_id, instance_id}),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)

  defp health(zone, guid), do: zone_state(zone).entities[guid].health

  # An Engineer out of combat gets a fully healed bot on the next tick. Observe the
  # health the zone sends at the hit, even if it has already healed the bot by our next read.
  defp watch_health(pet) do
    viewer = self()
    BezgelorWorld.CreatureViewers.add(pet, viewer)
    on_exit(fn -> BezgelorWorld.CreatureViewers.remove(pet, viewer) end)
  end

  defp pet_hurt?(pet, unhurt, timeout) do
    receive do
      {:"$gen_cast",
       {:send_packet, :server_entity_health_update, <<^pet::little-32, hp::little-32, _::binary>>}}
      when hp < unhurt ->
        true
    after
      timeout -> false
    end
  end

  defp creature_health(zone, guid),
    do: zone_state(zone).zone_creatures.creatures[guid].entity.health

  defp pets(zone, guid),
    do: zone_state(zone).player_info[guid] |> Map.get(:pets, %{}) |> Map.keys()

  # The tags the script's units are kept under.
  defp spawn_tags(zone) do
    [instance] =
      for {_key, %{name: "HotDropLandings"} = i} <- zone_state(zone).scripts.instances, do: i

    Map.keys(instance.spawned)
  end
end
