defmodule BezgelorWorld.Zone.PrimalAirVortexTest do
  @moduledoc """
  The Primal Air Vortices (Creature2 25225) of the Bloodtalon Perch in Deradune launch a player who steps into one
  (GitHub #510, reports 644, 1424 and 3100): a record of kind "trampoline" in `speed_pads.json`, whose spell 31082 aims
  at the units in its circle and has no telegraph of its own (docs/design/designed-values.md, "The Primal Air Vortices
  of the Bloodtalon Perch"). The client makes the jump, so what is checked of it here is the row the server lists.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @vortex 25_225
  @launch 31_082
  @safe_fall 28_076
  @gravity 130
  @move_speed 100

  # Where the players of reports 1424 and 3100 stood, each on a vortex.
  @reported [{-4560.5, -856.5, -1792.4}, {-4388.8, -857.1, -1653.7}]

  # How long an event may take on a loaded machine; a test goes on as soon as it comes.
  @wait 20_000
  # How long a launch that must not come is waited for: the rows are worked out 1 ms after the cast.
  @quiet 1_500

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {at, index} <- Enum.with_index(@reported) do
    test "the vortex at report place #{index + 1} launches a player on foot, who then falls softly",
         %{id: id} do
      {zone, guid, {x, y, z}} = arrive(id, unquote(Macro.escape(at)))

      Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)
      assert launched(guid) == @launch
      # Half gravity and twice the speed, as the spell's own rows say.
      assert_in_delta property_factor(@gravity), 0.5, 0.001
      assert_in_delta property_factor(@move_speed), 2.0, 0.001

      assert eventually(fn -> @safe_fall in auras(zone, guid) end, @wait),
             "no protection from the fall"
    end
  end

  test "a player who walks past a vortex is not launched", %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, hd(@reported))
    Instance.player_moved(zone, guid, {x - 7.0, y, z}, nil)
    refute launched(guid, @quiet)
  end

  test "a player who is still loading is not launched; once they walk they are", %{id: id} do
    grace = Application.get_env(:bezgelor_world, :arrival_grace_ms)
    Application.put_env(:bezgelor_world, :arrival_grace_ms, 600_000)
    on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, grace) end)

    {zone, guid, {x, y, z}} = arrive(id, hd(@reported), 2.0, arriving: true)
    # The first position is where they stand (`Zone.Arrival.moved/2`), inside the circle.
    Instance.player_moved(zone, guid, {x - 1.5, y, z}, nil)
    refute launched(guid, @quiet), "launched on the loading screen"

    # 3 m from it they are past the loading screen.
    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    assert launched(guid) == @launch
  end

  test "a taxi's passenger is not launched; the same player on foot is", %{id: id} do
    {zone, guid, {x, y, z}} = arrive(id, hd(@reported))
    assert %{} = vehicle = BezgelorWorld.Taxi.vehicle(22)
    assert {:ok, _taxi} = Instance.board_taxi(zone, guid, vehicle)

    Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)
    refute launched(guid, @quiet), "launched off the taxi"

    :ok = Instance.land_taxi(zone, guid, {x - 12.0, y, z}, {0.0, 0.0, 0.0})
    Instance.player_moved(zone, guid, {x - 12.0, y, z}, nil)
    assert eventually(fn -> not carried?(zone, guid) end, @wait), "still in the taxi's seat"

    Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)
    assert launched(guid) == @launch
  end

  test "a trampoline launches no player in a seat; a pad of another kind fires as before" do
    for {seat, launched?} <- [
          {%{}, true},
          {%{vehicle: %{guid: 8}}, false},
          {%{taxi: %{guid: 8}}, false}
        ] do
      info = Map.merge(%{taxi: nil, vehicle: nil}, seat)
      assert SpeedPads.launches?(%{kind: "trampoline"}, info) == launched?, inspect(seat)
      assert SpeedPads.launches?(%{kind: "jump_boost"}, info)
    end
  end

  test "the vortex on the Perch's ground lifts higher than the ledge above it" do
    heights = @vortex |> Store.get_spawns_for_creature() |> Enum.map(&height/1)
    assert length(heights) == 23
    assert %{spell4_id: @launch, on_foot: true} = SpeedPads.record(@vortex)

    rows = Store.get_spell4_effects(@launch)
    jump = Enum.find(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))
    gravity = Enum.find(rows, &(&1.effectType == 11 and &1.dataBits00 == @gravity))
    lift = float(jump.dataBits06) / float(gravity.dataBits02)
    assert lift == 80.0

    # From any vortex below the topmost, another one is in reach above it.
    top = Enum.max(heights)

    for from <- heights,
        from < top,
        do: assert(Enum.any?(heights, &(&1 > from and &1 < from + lift)))
  end

  # -- helpers ----------------------------------------------------------------------

  # A player `metres` from the vortex nearest to `near`, and the vortex's place.
  defp arrive(id, {_, _, _} = near, metres \\ 8.0, character \\ []) do
    zone = start_zone(world_id: 22, instance_id: 870_000 + System.unique_integer([:positive]))
    assert eventually(fn -> creatures_of(zone, @vortex, near, 5.0) != [] end, @wait)
    [%{entity: %{position: {x, y, z}}} | _] = creatures_of(zone, @vortex, near, 5.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x - metres, y, z},
        character: [level: 12, faction_id: 166] ++ character,
        health: 1_000_000
      )

    trace_rows(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    collect_packets(500)
    {zone, guid, {x, y, z}}
  end

  # The ForcedMove rows (effect type 3) the zone works out, and no other: a trace copies the units.
  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  defp carried?({world, instance}, guid) do
    info = GenServer.call(Instance.via_tuple(world, instance), :get_state).player_info[guid]
    info.taxi != nil or info.vehicle != nil
  end

  # The spell of the next kind 11 row listed for player `guid`, or nil if `wait` ms bring none.
  defp launched(guid, wait \\ @wait) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        row_spell(targets, guid) || launched(guid, wait)
    after
      wait -> nil
    end
  end

  defp row_spell(targets, guid) do
    Enum.find_value(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.find_value(effects, fn
          %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} -> spell
          _ -> nil
        end)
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

  defp height(%{position: [_x, y, _z]}), do: y
  defp height(%{position: {_x, y, _z}}), do: y

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end
end
