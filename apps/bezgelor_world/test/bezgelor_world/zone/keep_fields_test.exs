defmodule BezgelorWorld.Zone.KeepFieldsTest do
  @moduledoc """
  The zone's `units_near_where` hands a telegraph's `keep?` a light unit (`Unit.light_from_creature/2`,
  `Unit.light_from_player/2`): only `guid`, `position`, `hit_radius` and `field_unit?`, `spawn_def` for a unit that is there for one
  player alone, and `planes` for one that is not just in the world. A `keep?` that read any
  other field would get nil (or its default) there and keep the wrong units without a sound. So the real
  `keep?` closures, from `Spell.Caster`'s target selection and from `Instance.trap_foe/5`, are run against the
  light units with each other field of the whole unit added, at several values: the answer must not change.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.Entity
  alias BezgelorWorld.Spell.{Caster, Unit}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  # Warrior Kick (Spell4Base 38017): a 7-unit cone in front of the caster, with a Damage effect.
  @kick 38017
  @centre {100.0, 0.0, 100.0}
  @light_fields [:guid, :position, :hit_radius, :field_unit?, :spawn_def, :planes]

  # Players round the centre: {guid, faction, distance, angle}. Exile (166) and Dominion (167).
  @players [
    {0x2000_0001, 166, 0.0, 0.0},
    {0x2000_0002, 167, 2.5, 0.3},
    {0x2000_0003, 166, 4.0, 1.9},
    {0x2000_0004, 167, 5.5, 3.4},
    {0x2000_0005, 167, 3.0, 4.6},
    {0x2000_0006, 166, 1.5, 2.8}
  ]

  defp around({x, y, z}, distance, angle),
    do: {x + distance * :math.cos(angle), y, z + distance * :math.sin(angle)}

  # A running zone's state with the players in it, taken out of the process, with creatures round the
  # centre: hostile (171), friendly to each side (166, 167), a corpse and a ground cast's field unit.
  defp zone_state do
    world_id = 968_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    for {{guid, faction, distance, angle}, i} <- Enum.with_index(@players) do
      entity = %Entity{
        guid: guid,
        type: :player,
        name: "Keeper#{i}",
        level: 20,
        position: around(@centre, distance, angle),
        rotation: {0.0, 0.0, 0.0},
        health: 900,
        max_health: 900
      }

      character = %BezgelorDb.Schema.Character{
        id: 4800 + i,
        name: "Keeper#{i}",
        class: rem(i, 6) + 1,
        race: 1,
        level: 20,
        total_xp: 40_000,
        faction_id: faction
      }

      connection = spawn_link(fn -> Process.sleep(:infinity) end)
      :ok = Instance.enter({world_id, 1}, entity, character, connection)
    end

    state = :sys.get_state(Instance.via_tuple(world_id, 1))
    InstanceSupervisor.stop_instance(world_id, 1)

    :rand.seed(:exsss, {7, 11, 13})

    cs =
      Enum.reduce(1..20, Creatures.new(1), fn i, cs ->
        p = around(@centre, :rand.uniform() * 7.0, :rand.uniform() * 2 * :math.pi())
        {{:ok, guid}, cs} = Creatures.spawn(cs, rem(i, 3) + 1, p)
        faction = Enum.at([171, 166, 167], rem(i, 3))

        Creatures.update(cs, guid, fn c ->
          c = %{c | entity: %{c.entity | faction: faction}}

          case rem(i, 10) do
            0 -> Map.put(c, :spawn_def, %{field_unit: %{spell4_id: 1}})
            1 -> %{c | ai: %{c.ai | state: :dead}}
            _ -> c
          end
        end)
      end)

    %{state | zone_creatures: cs}
  end

  # Every unit of the state as {light unit, whole unit}, the light one as `units_near_where` builds it.
  defp light_and_whole(state) do
    world = Instance.spell_world(state)

    creatures =
      for {_guid, c} <- state.zone_creatures.creatures do
        {Unit.light_from_creature(c, Unit.hit_radius(c.entity.creature_id)),
         Unit.from_creature(c)}
      end

    players =
      for {guid, _, _, _} <- @players do
        {Unit.light_from_player(Map.fetch!(state.entities, guid)), world.unit.(guid)}
      end

    creatures ++ players
  end

  # The fields of `whole`, other than the light ones, that `keep?` reads: each is added to the light unit at
  # the whole unit's value and at others, and `keep?` must answer as it does for the light unit, and not raise.
  defp extra_fields_read(keep?, units) do
    for {light, whole} <- units,
        # (A generator: a bare `answer = keep?.(light)` would be a filter and skip the units it drops.)
        answer <- [keep?.(light)],
        field <- Map.keys(whole) -- @light_fields,
        value <- [Map.fetch!(whole, field), nil, true, false, 0, -1.0e9, make_ref()],
        changed?(keep?, Map.put(light, field, value), answer),
        uniq: true,
        do: field
  end

  defp changed?(keep?, unit, answer) do
    keep?.(unit) != answer
  rescue
    _ -> true
  end

  defp fun_name(fun), do: fun |> Function.info(:name) |> elem(1) |> Atom.to_string()

  setup do
    state = zone_state()
    {:ok, state: state, units: light_and_whole(state)}
  end

  test "the guard finds a keep? that reads another field", %{units: units} do
    by_map_get = fn u -> Map.get(u, :faction) != 166 and u.position != nil end
    by_match = fn u -> match?(%{health: h} when h > 0, u) and u.guid > 0 end
    by_access = fn u -> u[:type] == :player end

    assert extra_fields_read(by_map_get, units) == [:faction]
    assert :health in extra_fields_read(by_match, units)
    assert extra_fields_read(by_access, units) == [:type]

    by_light = fn u -> u.guid > 0 and Map.get(u, :hit_radius, 1.0) > 0 and u.position != nil end
    assert extra_fields_read(by_light, units) == []
  end

  test "Spell.Caster's telegraph keep? reads only the light fields", %{state: state, units: units} do
    world =
      state
      |> Instance.spell_world()
      |> Map.merge(%{random: fn _low, _high -> 9_999 end, effect_id: fn -> 1 end})
      |> Map.update!(:units_near_where, fn search ->
        fn p, r, keep? ->
          send(self(), {:keep, keep?})
          search.(p, r, keep?)
        end
      end)

    keeps =
      for {guid, _, _, _} <- @players, step <- [0, 5, 11, 17] do
        yaw = step * :math.pi() / 12
        caster_unit = %{world.unit.(guid) | rotation: {yaw, 0.0, 0.0}}

        {caster, [_, {:schedule, _delay, id} | _]} =
          Caster.cast(Caster.new(), %{spell4_base_id: @kick}, caster_unit, 0)

        Caster.execute(caster, id, caster_unit, 0, world)
        assert_received {:keep, keep?}
        keep?
      end

    for keep? <- keeps do
      assert fun_name(keep?) =~ "select_targets"

      assert extra_fields_read(keep?, units) == [],
             "#{fun_name(keep?)} reads more than the light fields"
    end
  end

  # `trap_foe/5` builds its world itself, so its `keep?` is taken from the call to the zone's
  # `units_near_where` (a local fun of `Instance.spell_world/1`) by tracing Instance's local calls. (The
  # tracer is a process of its own that hands the calls back: the test process can't trace itself.)
  test "Instance.trap_foe's keep? reads only the light fields", %{state: state, units: units} do
    test_pid = self()
    tracer = spawn_link(fn -> forward(test_pid) end)
    Code.ensure_loaded!(Instance)
    :erlang.trace_pattern({Instance, :_, :_}, true, [:local])
    :erlang.trace(self(), true, [:call, {:tracer, tracer}])

    try do
      for {owner, _, _, _} <- @players, radius <- [1.0, 5.0] do
        Instance.trap_foe(state, owner, @centre, radius, 0)
      end
    after
      :erlang.trace(self(), false, [:call])
      :erlang.trace_pattern({Instance, :_, :_}, false, [:local])
    end

    ref = :erlang.trace_delivered(self())
    assert_receive {:trace_delivered, _, ^ref}
    send(tracer, :done)

    # (The funs inside `units_near_where` carry `keep?` too: the same closure, seen once per call.)
    keeps = drain_keeps([]) |> Enum.filter(&(fun_name(&1) =~ "trap_foe")) |> Enum.uniq()
    assert length(keeps) == length(@players) * 2

    for keep? <- keeps do
      assert extra_fields_read(keep?, units) == [],
             "#{fun_name(keep?)} reads more than the light fields"
    end
  end

  defp forward(to) do
    receive do
      :done ->
        send(to, :traced_all)

      message ->
        send(to, {:traced, message})
        forward(to)
    end
  end

  # The `keep?` of every call to a local fun of `spell_world/1` that took one (`units_near_where`).
  defp drain_keeps(acc) do
    receive do
      {:traced, {:trace, _pid, :call, {Instance, name, args}}} ->
        keep? = List.last(args)

        if String.starts_with?(Atom.to_string(name), "-spell_world/1-fun-") and length(args) >= 3 and
             is_function(keep?, 1),
           do: drain_keeps([keep? | acc]),
           else: drain_keeps(acc)

      :traced_all ->
        Enum.reverse(acc)
    after
      5_000 -> flunk("the tracer did not finish")
    end
  end
end
