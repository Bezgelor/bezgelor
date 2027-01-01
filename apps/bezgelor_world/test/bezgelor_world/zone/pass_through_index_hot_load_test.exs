defmodule BezgelorWorld.Zone.PassThroughIndexHotLoadTest do
  @moduledoc """
  The square index of a zone's pass-through units (`:inert_unit_squares`, `Zone.PassThrough.index/1`)
  lives in the zone's state, which a hot load (`BezgelorCore.HotLoad`) keeps as it is. A zone keeps a
  right index through a hot load of `Zone.Instance` and `Zone.PassThrough`, and a zone that has none
  (one started by code from before the index) builds it at a player's next step.

  Right here means: the index is of the zone's own list, every unit in it once, and a step finds every
  unit that plain geometry puts within its trigger's radius sideways of the step.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId, HotLoad}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PassThrough}

  @moduletag timeout: 600_000
  @world 51

  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  defp radius({:sphere, radius}), do: radius / 1
  defp radius({radius, _height}), do: radius / 1

  defp sideways({px, _, pz}, {ax, _, az}, {bx, _, bz}) do
    {dx, dz} = {bx - ax, bz - az}
    length2 = dx * dx + dz * dz

    t =
      if length2 == 0,
        do: 0.0,
        else: min(max(((px - ax) * dx + (pz - az) * dz) / length2, 0.0), 1.0)

    :math.sqrt((ax + t * dx - px) ** 2 + (az + t * dz - pz) ** 2)
  end

  # The index is of the zone's list, every unit in it once, and finds every unit within reach of steps
  # walked across each unit, sideways and through its centre.
  defp assert_right(state) do
    units = state.inert_units
    index = state.inert_unit_squares
    assert index.units == units

    assert index.squares
           |> Map.values()
           |> List.flatten()
           |> Enum.map(&elem(&1, 0))
           |> Enum.sort() == Enum.sort(units)

    for {{x, y, z}, {_unit, _creature, trigger}} <- units,
        r = radius(trigger),
        {from, to} <- [
          {{x - 8.0, y, z + r}, {x + 8.0, y, z + r}},
          {{x, y, z - 1.5}, {x, y, z + 1.5}}
        ] do
      near = PassThrough.near(index, units, from, to)

      for {p, {_, _, t}} = unit <- units,
          sideways(p, from, to) <= radius(t),
          do: assert(unit in near, "#{inspect(unit)} left out of #{inspect({from, to})}")
    end
  end

  defp step(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    Instance.player_position(zone, guid)
  end

  # Load `module` again through a hot load, after compiling a version of it that differs, so that the
  # hot load really loads the built one.
  defp hot_load(module) do
    built = to_string(:code.which(module))
    source = to_string(module.module_info(:compile)[:source])

    variant =
      String.replace(
        File.read!(source),
        ~r/\nend\s*\z/,
        "\n  @doc false\n  def __hot_load_variant__, do: true\nend\n"
      )

    Code.compile_string(variant, source)
    assert function_exported?(module, :__hot_load_variant__, 0)
    assert {:ok, report} = HotLoad.apply([{module, built}], purge_wait_ms: 30_000)
    assert module in report.loaded
    refute function_exported?(module, :__hot_load_variant__, 0)
  end

  test "a zone keeps a right index through a hot load, and builds one it lacks at the next step" do
    instance = 900 + rem(System.unique_integer([:positive]), 90)
    zone = {@world, instance}

    {:ok, zpid} =
      InstanceSupervisor.start_instance(@world, instance, %{id: @world, name: "Hot load"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, instance) end)

    state = :sys.get_state(zpid, 300_000)
    assert state.inert_units != []
    assert_right(state)

    {{x, y, z}, _} = hd(state.inert_units)

    conn =
      spawn_link(fn -> Stream.repeatedly(fn -> receive do: (_ -> :ok) end) |> Stream.run() end)

    player = %Entity{
      guid: EntityId.player(91_001),
      type: :player,
      name: "Tester",
      level: 9,
      position: {x + 40.0, y, z},
      rotation: {0.0, 0.0, 0.0},
      health: 1_000_000,
      max_health: 1_000_000
    }

    character = %{
      id: 91_001,
      name: "Tester",
      race: 1,
      sex: 0,
      class: 1,
      level: 9,
      faction_id: 167
    }

    :ok = Instance.enter(zone, player, character, conn)
    step(zone, player.guid, {x + 38.0, y, z})

    # Through a hot load of the two modules: the zone and its index are as they were.
    hot_load(PassThrough)
    hot_load(Instance)
    assert Process.alive?(zpid)
    step(zone, player.guid, {x + 36.0, y, z})
    after_load = :sys.get_state(zpid, 60_000)
    assert after_load.inert_units == state.inert_units
    assert_right(after_load)

    # A zone with no index, as one started by older code: its next step builds it.
    :sys.replace_state(zpid, &Map.delete(&1, :inert_unit_squares))
    refute Map.has_key?(:sys.get_state(zpid), :inert_unit_squares)
    step(zone, player.guid, {x + 34.0, y, z})
    rebuilt = :sys.get_state(zpid, 60_000)
    assert Map.has_key?(rebuilt, :inert_unit_squares)
    assert_right(rebuilt)

    # The list changes while the zone runs: a script spawns a unit taken by touch
    # (`PassThrough.index_spawned/4`), and a unit taken is dropped (`PassThrough.drop/2`). The next
    # step uses an index of the new list, which has the new unit and not the dropped one.
    spawned_id = 9_000_000 + rem(System.unique_integer([:positive]), 1_000_000)
    spawned_at = {x + 32.0, y, z}

    :sys.replace_state(
      zpid,
      &PassThrough.index_spawned(&1, spawned_id, touch_creature(), spawned_at)
    )

    step(zone, player.guid, {x + 33.0, y, z})
    spawned = :sys.get_state(zpid, 60_000)
    assert Enum.any?(spawned.inert_units, &match?({_, {^spawned_id, _, _}}, &1))
    assert_right(spawned)

    assert [{_, {^spawned_id, _, _}}] =
             spawned.inert_unit_squares
             |> PassThrough.near(spawned.inert_units, {x + 34.0, y, z}, {x + 31.0, y, z})
             |> Enum.filter(&match?({_, {^spawned_id, _, _}}, &1))

    {_, {dropped_id, _, _}} = hd(state.inert_units)
    :sys.replace_state(zpid, &PassThrough.drop(&1, dropped_id))
    step(zone, player.guid, {x + 31.0, y, z})
    dropped = :sys.get_state(zpid, 60_000)
    refute Enum.any?(dropped.inert_units, &match?({_, {^dropped_id, _, _}}, &1))
    assert_right(dropped)
  end

  # A creature that `PassThrough.touch_trigger/1` gives a trigger of its own (a Golden Plushie), the
  # kind a script spawns into a running zone.
  defp touch_creature do
    Enum.find(60_000..80_000, &(PassThrough.touch_trigger(&1) != nil)) ||
      flunk("no creature with a touch trigger of its own")
  end
end
