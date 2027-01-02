defmodule BezgelorWorld.Zone.SpawnDefsTest do
  @moduledoc """
  The stored spawn lists (`BezgelorWorld.Zone.SpawnDefs`): a world loaded from its stored list
  spawns the same creatures as one that builds its own (the zone's own path, kept as the fallback),
  and its creatures point at the stored definitions instead of holding copies, which is the saving.
  """
  # Changes `:spawn_def_cache` and erases the stored lists.
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.{Creatures, SceneProps, SpawnDefs, VehicleSeats}
  alias BezgelorWorld.Quest.ChecklistIndex

  # Alizar (captured, harvest nodes), Northern Wilds (designed spawns, checklist scenery), Arcterra (designed
  # only), Eastern (22: platforms) and Western (1061) Nexus.
  @worlds [51, 426, 3335, 22, 1061]
  @level_stat 10
  @armor_stat 21

  setup do
    cache = Application.get_env(:bezgelor_world, :spawn_def_cache)
    SpawnDefs.reset()

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :spawn_def_cache, cache)
      SpawnDefs.reset()
    end)
  end

  describe "the stored list gives the creatures the zone's own load gives" do
    for world <- @worlds, seed <- [{1, 2, 3}, {7, 8, 9}] do
      test "world #{world}, seed #{inspect(seed)}" do
        here = load(unquote(world), unquote(Macro.escape(seed)), false, [])
        stored = load(unquote(world), unquote(Macro.escape(seed)), true, [])
        assert_same_load(here, stored)
      end
    end

    test "the stored list drops an overlapping capture and keeps separate spawns" do
      world_id = 999_998
      first = %{creature_id: 999_998, entity_type: 0, position: [10.0, 0.0, 10.0]}
      overlap = %{first | position: [10.0, 0.0, 10.02]}
      separate = %{first | position: [10.0, 0.0, 10.5]}

      assert :ets.insert_new(
               :bezgelor_data_creature_spawns,
               {world_id, %{world_id: world_id, creature_spawns: [first, overlap, separate]}}
             )

      on_exit(fn -> :ets.delete(:bezgelor_data_creature_spawns, world_id) end)

      assert {:ok, %{defs: defs}} = with_cache(fn -> SpawnDefs.fetch(world_id) end)
      assert Enum.map(defs, & &1.position) == [first.position, separate.position]
    end

    test "an instance of a world that leaves out defeated bosses (exclude:)" do
      {:ok, %{defs: defs}} = with_cache(fn -> SpawnDefs.fetch(51) end)

      exclude =
        defs |> Enum.map(& &1.creature_id) |> Enum.uniq() |> Enum.take_every(7) |> MapSet.new()

      here = load(51, {4, 5, 6}, false, exclude: exclude)
      stored = load(51, {4, 5, 6}, true, exclude: exclude)
      assert_same_load(here, stored)

      refute Enum.any?(
               Map.values(stored.creatures),
               &MapSet.member?(exclude, &1.entity.creature_id)
             )
    end

    test "a world whose units are sent as other entity types (entity_types:) has its own list" do
      # A vehicle and another creature sent as another type: the type is set
      # before VehicleSeats.mark/2 reads it.
      {:ok, %{defs: defs}} = with_cache(fn -> SpawnDefs.fetch(51) end)
      vehicle = Enum.find(defs, &VehicleSeats.vehicle_spawn?/1)
      assert vehicle, "no vehicle spawn in world 51"

      types =
        BezgelorWorld.Zone.InstanceHooks.entity_types(51)
        |> Map.put(vehicle.creature_id, 10)
        |> Map.put(BezgelorWorld.Zone.SpawnDefsTest.Helper.some_creature(51), 10)

      here = load(51, {3, 1, 4}, false, entity_types: types)
      stored = load(51, {3, 1, 4}, true, entity_types: types)
      assert_same_load(here, stored)

      sent_as =
        for {_guid, c} <- stored.creatures,
            c.entity.creature_id == vehicle.creature_id,
            do: c.spawn_def.entity_type

      assert sent_as != [] and Enum.all?(sent_as, &(&1 == 10))

      # One list per set of entity types; the plain one is left as it was.
      assert SpawnDefs.info().lists == 2
      assert {:ok, %{defs: ^defs}} = SpawnDefs.fetch(51)
    end

    test "an open world zone's own load (InstanceHooks.load_spawns/1) uses the stored list" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)

      state = %{
        zone_id: 51,
        instance_id: 1,
        zone_data: %{id: 51},
        zone_creatures: Creatures.new(51)
      }

      {count, cs} = BezgelorWorld.Zone.InstanceHooks.load_spawns(state)
      assert count > 0

      types = BezgelorWorld.Zone.InstanceHooks.entity_types(51)
      assert SpawnDefs.info().lists == 1
      assert {:ok, %{defs: defs}} = SpawnDefs.fetch(51, types)
      stored = MapSet.new(defs)

      from_list = Enum.count(Map.values(cs.creatures), &MapSet.member?(stored, &1[:spawn_def]))
      assert from_list > count / 2
      assert Enum.any?(Map.values(cs.creatures), &(:erts_debug.size_shared(&1[:spawn_def]) == 0))
    end
  end

  describe "the creatures point at the stored list" do
    test "every world spawn's definition is the stored one, but those the zone gives armor, a walk above the ground or a swim" do
      cs = load(51, {1, 2, 3}, true, [])
      {:ok, %{defs: defs}} = SpawnDefs.fetch(51)

      # A definition with no level of its own and no armor gets the armor in the zone, for the level the
      # unit drew: that one is a new map on the zone's heap. Worked out here from the stored list.
      zone_armored =
        for d <- defs,
            level(d) == nil,
            not has_stat?(d, @armor_stat),
            into: MapSet.new(),
            do: key(d)

      # One that flies, or walks on a prop of the map or in the water, or swims, carries that in a definition of
      # its own (`Zone.CreatureWander.spawned/1`): the marks and nothing else, all the rest is the stored one's.
      stored = Map.new(defs, &{key(&1), &1})

      walks_above? = fn %{spawn_def: own} = c ->
        marks =
          case c[:wander] do
            %{fly: true} -> [:mode]
            %{raised: true} -> [:raised, :swims]
            _ -> []
          end

        marks = if BezgelorData.Fish.fish?(c.entity.creature_id), do: Enum.uniq([:swims | marks]), else: marks
        rest = Map.drop(own, marks)

        marks != [] and Enum.all?(marks, &is_map_key(own, &1)) and rest == stored[key(own)] and
          Enum.all?(rest, fn {_field, value} -> :erts_debug.size_shared(value) == 0 end)
      end

      creatures = Map.values(cs.creatures)
      world_units = Enum.reject(creatures, &Map.has_key?(&1.spawn_def, :harvest_companion))
      assert length(world_units) > 1000

      copied =
        for c <- world_units, :erts_debug.size_shared(c.spawn_def) > 0 do
          armored? =
            has_stat?(c.spawn_def, @armor_stat) and MapSet.member?(zone_armored, key(c.spawn_def))

          assert armored? or walks_above?.(c), "creature #{c.entity.creature_id} copied"

          c
        end

      # Most units carry their own level (the captured ones).
      assert length(copied) < length(world_units) / 2

      for c <- world_units,
          wps = c.ai.patrol_waypoints,
          is_list(wps),
          wps == c.spawn_def[:patrol_waypoints] do
        assert :erts_debug.size_shared(wps) == 0
      end
    end

    test "each of the zone's per-spawn steps returns a stored definition itself" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      {:ok, %{defs: defs}} = SpawnDefs.fetch(51)

      for d <- defs, id = d.creature_id do
        assert :erts_debug.same(VehicleSeats.mark(d, id), d), "vehicle mark, creature #{id}"
        assert :erts_debug.same(ChecklistIndex.event_unit(d), d), "event unit, creature #{id}"
        assert :erts_debug.same(Map.put(d, :vendor, d.vendor), d), "vendor, creature #{id}"
        assert :erts_debug.same(SceneProps.mark(d, id), d), "scene props, creature #{id}"

        if level = level(d) do
          assert :erts_debug.same(Creatures.with_table_armor(d, id, level), d),
                 "armor, creature #{id}"
        end
      end
    end

    test "the stored list holds no copy of its own" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      {:ok, value} = SpawnDefs.fetch(51)
      assert :erts_debug.size_shared(value) == 0
      assert {:ok, again} = SpawnDefs.fetch(51)
      assert :erts_debug.same(value, again)
    end
  end

  describe "keys" do
    test "a new data load, code or setting gives a new key; none is replaced" do
      generation = SpawnDefs.generation()
      assert {{_table, load}, code, settings} = generation
      assert rem(load, 2) == 0
      assert is_integer(code)

      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      {:ok, before} = SpawnDefs.fetch(3335)

      # A switch of the designed spawns, then back.
      [switch | _] = BezgelorWorld.DesignedSpawns.switches()
      old = Application.get_env(:bezgelor_world, switch)

      try do
        Application.put_env(:bezgelor_world, switch, old == false)
        assert {_, ^code, other} = SpawnDefs.generation()
        assert other != settings
      after
        restore(switch, old)
      end

      assert SpawnDefs.generation() == generation
      assert {:ok, again} = SpawnDefs.fetch(3335)
      assert :erts_debug.same(before, again)
    end

    test "a data reload gives a new key, and prune/0 alone erases the old one" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      {:ok, _} = SpawnDefs.fetch(3335)
      old = SpawnDefs.generation()

      BezgelorData.Derived.loading()
      assert SpawnDefs.generation() == nil
      assert SpawnDefs.fetch(3335) == :uncached
      BezgelorData.Derived.loaded()

      new = SpawnDefs.generation()
      assert new != old
      assert {:ok, _} = SpawnDefs.fetch(3335)
      assert SpawnDefs.info().lists == 2
      assert :persistent_term.get(SpawnDefs.key(3335, old), nil) != nil

      assert SpawnDefs.prune() == 1
      assert :persistent_term.get(SpawnDefs.key(3335, old), nil) == nil
      assert :persistent_term.get(SpawnDefs.key(3335, new), nil) != nil
    end

    test "prune/0 erases nothing while the data is being loaded" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      {:ok, _} = SpawnDefs.fetch(3335)

      BezgelorData.Derived.loading()

      try do
        assert SpawnDefs.generation() == nil
        assert SpawnDefs.prune() == 0
      after
        BezgelorData.Derived.loaded()
      end

      assert SpawnDefs.info().lists == 1
    end

    test "zones that ask together share one build" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)

      results =
        1..4
        |> Task.async_stream(fn _ -> SpawnDefs.fetch(426) end)
        |> Enum.map(fn {:ok, r} -> r end)

      [{:ok, first} | rest] = results
      for {:ok, value} <- rest, do: assert(:erts_debug.same(value, first))
      assert length(rest) == 3
    end

    test "a world with no spawns, or the cache off, is not stored" do
      Application.put_env(:bezgelor_world, :spawn_def_cache, true)
      assert SpawnDefs.fetch(999_999) == :uncached
      Application.put_env(:bezgelor_world, :spawn_def_cache, false)
      assert SpawnDefs.fetch(3335) == :uncached
      assert SpawnDefs.info().lists == 0
    end
  end

  defp restore(key, nil), do: Application.delete_env(:bezgelor_world, key)
  defp restore(key, value), do: Application.put_env(:bezgelor_world, key, value)

  defp with_cache(fun) do
    Application.put_env(:bezgelor_world, :spawn_def_cache, true)
    fun.()
  end

  # A load with the random draws (display, outfit, level) seeded; the stored list is built first, so its
  # build (in its own process) draws nothing in this one either way.
  defp load(world, seed, cache?, opts) do
    Application.put_env(:bezgelor_world, :spawn_def_cache, cache?)
    if cache?, do: {:ok, _} = SpawnDefs.fetch(world, opts[:entity_types])
    :rand.seed(:exsss, seed)
    {_count, cs} = Creatures.load_spawns(Creatures.new(world), opts)
    cs
  end

  # Equal but for what comes from counters, the guids (in spawn order) and each creature's incarnation, and from the
  # clock: when a unit that is under way from the load on set out (`Zone.Creatures.patrol_opts/4`).
  defp assert_same_load(a, b) do
    assert map_size(a.creatures) == map_size(b.creatures)
    {a, b} = {normalise(a), normalise(b)}
    # The creatures that differ first: a difference between two whole zones takes the memory of the machine to print.
    assert for({guid, c} <- a.creatures, c != b.creatures[guid], do: {c.entity.creature_id, differing(c, b.creatures[guid])}) == []
    assert a == b
  end

  defp differing(a, b) when is_map(b), do: for({key, value} <- a, value != Map.get(b, key), do: key)
  defp differing(_a, _b), do: :missing

  defp normalise(cs) do
    ranks = cs.creatures |> Map.keys() |> Enum.sort() |> Enum.with_index() |> Map.new()

    cs
    |> Map.update!(:creatures, fn creatures ->
      Map.new(creatures, fn {guid, c} -> {guid, c |> Map.put(:incarnation, :counter) |> set_out()} end)
    end)
    |> replace_guids(ranks)
  end

  # (A unit that has set out in one load and not in the other still differs.)
  defp set_out(%{ai: %{movement_start_time: at} = ai} = c) when is_integer(at), do: %{c | ai: %{ai | movement_start_time: :clock}}
  defp set_out(c), do: c

  defp replace_guids(term, ranks) when is_integer(term) do
    case Map.fetch(ranks, term) do
      {:ok, rank} -> {:guid, rank}
      :error -> term
    end
  end

  defp replace_guids(%MapSet{} = set, ranks), do: MapSet.new(set, &replace_guids(&1, ranks))

  defp replace_guids(%{__struct__: mod} = struct, ranks),
    do: struct |> Map.from_struct() |> replace_guids(ranks) |> Map.put(:__struct__, mod)

  defp replace_guids(%{} = map, ranks),
    do: Map.new(map, fn {k, v} -> {replace_guids(k, ranks), replace_guids(v, ranks)} end)

  defp replace_guids(list, ranks) when is_list(list), do: replace_list(list, ranks)

  defp replace_guids(tuple, ranks) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> Enum.map(&replace_guids(&1, ranks)) |> List.to_tuple()

  defp replace_guids(term, _ranks), do: term

  # Lists may be improper.
  defp replace_list([h | t], ranks), do: [replace_guids(h, ranks) | replace_list(t, ranks)]
  defp replace_list([], _ranks), do: []
  defp replace_list(tail, ranks), do: replace_guids(tail, ranks)

  defp has_stat?(d, stat), do: Enum.any?(d[:stat_overrides] || [], &match?(%{stat_id: ^stat}, &1))

  defp level(d) do
    Enum.find_value(d[:stat_overrides] || [], fn
      %{stat_id: @level_stat, value: v} when v > 0 -> trunc(v)
      _ -> nil
    end)
  end

  # A definition without the armor the zone added.
  defp key(d) do
    overrides = Enum.reject(d[:stat_overrides] || [], &match?(%{stat_id: @armor_stat}, &1))

    d
    |> Map.put(:stat_overrides, overrides)
    |> Map.take([:creature_id, :position, :rotation, :stat_overrides])
  end

  defmodule Helper do
    @moduledoc false
    def some_creature(world) do
      {:ok, defs, _} = BezgelorWorld.Zone.Creatures.world_spawn_defs(world)
      hd(defs).creature_id
    end
  end
end
