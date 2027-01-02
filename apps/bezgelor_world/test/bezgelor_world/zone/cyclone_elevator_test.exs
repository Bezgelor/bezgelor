defmodule BezgelorWorld.Zone.CycloneElevatorTest do
  @moduledoc """
  The way up to Stormfury (38863) of "Primal Overlord" (7884, Farside, GitHub #3953): three Cyclone Elevators
  (Creature2 40224 on the ground, 40445 on the first and the second ledge) throw a player on foot from ledge to ledge
  (docs/design/designed-values.md, "The Cyclone Elevators of the Crystalline Waste"). The client flies the throw, so what
  is checked of it here is the row the server lists and the arithmetic of the climb.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @farside 1421
  @large 40_224
  @small 40_445
  @throw 41_916
  @stormfury 38_863
  @beacon 38_731
  @vortex 25_225

  # Where each stands, and what stands on the ledge it leads to.
  @climb [
    {@large, {4322.5, -930.81, -1049.5}, @beacon, {4349.0, -865.5, -1108.0}},
    {@small, {4403.35, -866.1, -1119.0}, @beacon, {4421.0, -837.5, -1175.0}},
    {@small, {4419.15, -835.24, -1195.1}, @stormfury, {4337.0, -803.5, -1182.0}}
  ]

  # The client's own fall, m/s2 (0x1403a0670 works a kind 11 throw out with it), and a player's run, m/s.
  @gravity 32.0
  @run_speed 7.0

  # How long an event may take on a loaded machine; a test goes on as soon as it comes.
  @wait 20_000
  # How long a throw that must not come is waited for: the rows are worked out 1 ms after the cast.
  @quiet 1_500

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {{creature, at, _, _}, index} <- Enum.with_index(@climb, 1),
      {side, faction} <- [exile: 167, dominion: 166] do
    test "tornado #{index} throws a player on foot (#{side}), who then falls without harm", %{
      id: id
    } do
      {zone, guid, {x, y, z}} =
        arrive(id, unquote(creature), unquote(Macro.escape(at)), unquote(faction))

      Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
      assert thrown(guid) == @throw
      assert_in_delta property_factor(100), 2.0, 0.001, "the run speed on the way"
      assert eventually(fn -> @throw in auras(zone, guid) end, @wait), "nothing guards the fall"

      whole = health(zone, guid)
      Instance.fall_landed(zone, guid, 84.0)
      assert health(zone, guid) == whole, "the fall back to the ground cost health"
    end
  end

  test "each throw goes higher than the ledge it leads to, and lasts long enough to get there" do
    zone = start_zone(world_id: @farside, instance_id: instance())
    rows = Store.get_spell4_effects(@throw)
    assert %{dataBits06: arc} = Enum.find(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))
    assert %{dataBits02: speed} = Enum.find(rows, &(&1.effectType == 11 and &1.dataBits00 == 100))
    arc = float(arc)

    for {creature, at, goal, there} <- @climb do
      assert [%{entity: %{position: {x1, y1, z1}}}] = creatures_of(zone, creature, at, 3.0)
      assert [%{entity: %{position: {x2, y2, z2}}} | _] = creatures_of(zone, goal, there, 3.0)
      rise = y2 - y1
      assert arc > rise, "#{creature} lifts #{arc} m, the ledge is #{rise} m up"
      aloft = :math.sqrt(2 * arc / @gravity) + :math.sqrt(2 * (arc - rise) / @gravity)
      across = :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)
      reach = aloft * @run_speed * float(speed)
      assert reach > across * 0.7, "#{creature} carries #{reach} m, #{goal} is #{across} m away"
    end
  end

  test "a player who walks past, 8 m from the middle, is not thrown", %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, @large, {4322.5, -930.81, -1049.5})
    Instance.player_moved(zone, guid, {x - 8.0, y, z}, nil)
    refute thrown(guid, @quiet)
  end

  test "a rider is not thrown, nor on getting off inside; once out and in again on foot they are",
       %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, @large, {4322.5, -930.81, -1049.5})
    ride(zone, guid)
    Instance.player_moved(zone, guid, {x - 2.0, y, z}, nil)
    refute thrown(guid, @quiet), "thrown on the mount"

    dismount(zone, guid)
    Instance.player_moved(zone, guid, {x - 2.5, y, z}, nil)
    refute thrown(guid, @quiet), "thrown on getting off inside"

    Instance.player_moved(zone, guid, {x - 9.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    assert thrown(guid) == @throw
  end

  test "the other trampolines throw a rider as before", %{id: id} do
    refute SpeedPads.record(@vortex)[:steps_in]
    {zone, guid, {x, y, z}} = arrive(id, @vortex, {-4560.5, -856.5, -1792.4}, 166, 22)
    ride(zone, guid)
    Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)
    assert thrown(guid) == 31_082
  end

  test "one who fights is thrown too", %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, @large, {4322.5, -930.81, -1049.5})
    fight(zone, guid)
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    assert thrown(guid) == @throw
  end

  test "one who stays inside is not thrown again; one who falls back in is",
       %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, @large, {4322.5, -930.81, -1049.5})
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    assert thrown(guid) == @throw

    pass_time(zone, guid, 10_000)
    Instance.player_moved(zone, guid, {x - 5.0, y, z}, nil)
    refute thrown(guid, @quiet), "thrown on the next step"

    # Up and over it, out of the ball of 7 m: nothing takes hold of a player in the air there.
    Instance.player_moved(zone, guid, {x - 5.0, y + 60.0, z}, nil)
    Instance.player_moved(zone, guid, {x + 5.0, y + 60.0, z}, nil)
    refute thrown(guid, @quiet), "thrown 60 m above it"

    Instance.player_moved(zone, guid, {x + 5.0, y + 1.0, z}, nil)
    assert thrown(guid) == @throw, "fell back in and stayed"
  end

  test "two players who step in together are both thrown", %{id: id} do
    {zone, first, {x, y, z}} = arrive(id, @large, {4322.5, -930.81, -1049.5})

    second =
      enter(zone, connection(),
        id: id + 1,
        position: {x + 10.0, y, z},
        character: [level: 32],
        health: 1_000_000
      )

    collect_packets(300)
    Instance.player_moved(zone, first, {x - 5.0, y, z}, nil)
    Instance.player_moved(zone, second, {x + 5.0, y, z}, nil)

    assert Enum.sort([thrown_one([first, second]), thrown_one([first, second])]) ==
             Enum.sort([first, second])
  end

  # -- helpers ----------------------------------------------------------------------

  defp instance, do: 880_000 + System.unique_integer([:positive])

  # A player 12 m from the tornado at `at`, and the tornado's place.
  defp arrive(id, creature, at, faction \\ 167, world \\ @farside) do
    zone = start_zone(world_id: world, instance_id: instance())

    assert eventually(fn -> creatures_of(zone, creature, at, 5.0) != [] end, @wait),
           "no #{creature} at #{inspect(at)}"

    [%{entity: %{position: {x, y, z}}} | _] = creatures_of(zone, creature, at, 5.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x - 12.0, y, z},
        character: [level: 32, faction_id: faction],
        health: 1_000_000
      )

    trace_rows(pid(zone))
    collect_packets(500)
    {zone, guid, {x, y, z}}
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp ride(zone, guid) do
    change(zone, guid, fn info ->
      Map.put(info, :mount, %{
        guid: 1_000_071,
        owner: guid,
        spell4_id: 28_223,
        creature_id: 8_725,
        vehicle_id: 411,
        item_display_id: 0,
        display_info: 0,
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        faction: 167
      })
    end)
  end

  defp dismount(zone, guid), do: change(zone, guid, &Map.put(&1, :mount, nil))

  defp fight(zone, guid),
    do:
      :sys.replace_state(pid(zone), fn state ->
        update_in(state.players_in_combat, &MapSet.put(&1, guid))
      end)

  # `ms` go by for the pads the player was thrown by.
  defp pass_time(zone, guid, ms) do
    change(zone, guid, fn info ->
      Map.update!(info, :speed_pads, &Map.new(&1, fn {pad, until} -> {pad, until - ms} end))
    end)
  end

  defp health(zone, guid), do: :sys.get_state(pid(zone)).entities[guid].health

  defp change(zone, guid, fun),
    do: :sys.replace_state(pid(zone), fn state -> update_in(state.player_info[guid], fun) end)

  # The ForcedMove rows (effect type 3) the zone works out, and no other: a trace copies the units.
  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The spell of the next kind 11 row listed for player `guid`, or nil if `wait` ms bring none.
  defp thrown(guid, wait \\ @wait) do
    case next_row([guid], wait) do
      {_guid, spell} -> spell
      nil -> nil
    end
  end

  defp thrown_one(guids) do
    assert {guid, @throw} = next_row(guids, @wait)
    guid
  end

  defp next_row(guids, wait) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        Enum.find_value(targets, &row(&1, guids)) || next_row(guids, wait)
    after
      wait -> nil
    end
  end

  defp row(%{unit: %{guid: guid}, effects: effects}, guids) do
    guid in guids and
      Enum.find_value(effects, fn
        %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} -> {guid, spell}
        _ -> nil
      end)
  end

  defp auras(zone, guid),
    do: Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id)

  # What the next update of `property` makes of its base value: unit uint32, one entry (8 bits), property 8 bits,
  # base float32, value float32.
  defp property_factor(property) do
    assert_receive {:sent, :server_entity_properties_update,
                    <<_unit::little-32, 1, ^property, base::little-float-32,
                      value::little-float-32, _::binary>>, _},
                   @wait

    value / base
  end

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end
end
