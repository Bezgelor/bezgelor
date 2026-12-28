defmodule BezgelorWorld.Zone.DirectedPlatformsZoneTest do
  @moduledoc """
  The nine jump platforms of the Exanite Resonance Tower (Creature2 56907 and 56909, the Explorer vista Grim
  Perspective; GitHub #2431, report 3291). The first one (56909) throws straight up (47694). Whoever steps on one of the
  eight others (56907) casts its spell (63395, ForcedMove kind 15) at the Invisible Jumping Target (49666) the platform
  faces, and the row that flies the player there is listed
  (docs/design/designed-values.md, "The platforms of the Exanite Resonance Tower").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @angled 56_907
  @first 56_909
  @target 49_666
  @jump 63_395
  @tower {4313.0, -900.0, -4700.0}
  @wait 20_000

  test "each platform throws to its own target, the one it faces" do
    zone = start_zone(world_id: 1061, instance_id: instance())
    assert {[first], pads} = Enum.split_with(pads(zone), &(&1.creature_id == @first))
    assert %{spell4_id: 47_694, jump_to: nil} = first
    assert length(pads) == 8

    targets =
      Map.new(creatures_of(zone, @target, @tower, 500.0), &{&1.entity.guid, &1.entity.position})

    for pad <- pads do
      {x1, y1, z1} = pad.position
      assert {x2, y2, z2} = Map.fetch!(targets, pad.jump_to)
      across = :math.sqrt((x2 - x1) ** 2 + (z2 - z1) ** 2)

      assert Enum.any?([30.0, 50.0], &(abs(across - &1) < 0.5))
      assert_in_delta y2 - y1, 35.5, 1.5
    end

    assert pads |> Enum.uniq_by(& &1.jump_to) |> length() == 8
  end

  test "a player who steps on a platform is flown to its target" do
    zone = start_zone(world_id: 1061, instance_id: instance())
    [pad | _] = Enum.filter(pads(zone), &(&1.creature_id == @angled))
    {x, y, z} = pad.position

    guid =
      enter(zone, connection(),
        id: 77_000 + System.unique_integer([:positive]),
        position: {x + 8.0, y, z},
        character: [level: 50],
        health: 1_000_000
      )

    trace_rows(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))
    collect_packets(300)
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    assert {guid, @jump, pad.jump_to} == flight(@wait)

    # The next steps of the same landing, read two seconds late, are not a second launch.
    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      until = System.monotonic_time(:millisecond) + pad.cooldown_ms - 2_200
      put_in(state.player_info[guid][:speed_pads], %{pad.guid => until})
    end)

    Instance.player_moved(zone, guid, {x + 0.8, y, z}, nil)
    assert flight(700) == nil
  end

  for missing <- [:before_index, :after_index, :despawned] do
    @missing missing

    test "a target lost #{@missing} costs neither a launch nor a retry" do
      zone = start_zone(world_id: 1061, instance_id: instance())
      pads = Enum.filter(pads(zone), &(&1.creature_id == @angled))
      assert length(pads) == 8
      state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
      creatures = state.zone_creatures

      # Keep the other targets, including the pair only 1.1 m apart.
      for pad <- pads do
        units = Map.take(creatures.creatures, [pad.guid | Enum.map(pads, & &1.jump_to)])
        present = %{creatures | creatures: units}

        absent =
          if @missing == :despawned do
            Map.update!(units, pad.jump_to, &Map.put(&1, :despawned, true))
          else
            Map.delete(units, pad.jump_to)
          end

        unavailable = %{present | creatures: absent}
        index = if @missing == :before_index, do: SpeedPads.index(unavailable), else: [pad]
        initial = %{zone_id: 1061, zone_creatures: unavailable, player_info: %{1 => %{ghost: nil}}}
        cast = fn state, spell, target -> Map.put(state, :launch, {spell, target}) end

        missed =
          initial
          |> SpeedPads.install(index)
          |> SpeedPads.moved(1, pad.position, pad.position, cast)

        refute Map.has_key?(missed, :launch)
        refute get_in(missed, [:player_info, 1, :speed_pads, pad.guid])

        restored = %{missed | zone_creatures: present}
        # A respawn keeps its GUID and the zone's original index. A unit absent
        # at load can only be discovered on the next index build.
        ready = if @missing == :before_index, do: SpeedPads.install(restored, SpeedPads.index(present)), else: restored
        retried = SpeedPads.moved(ready, 1, pad.position, pad.position, cast)

        assert retried.launch == {@jump, pad.jump_to}
      end
    end
  end

  defp instance, do: 880_000 + System.unique_integer([:positive])

  defp pads(zone) do
    via = Instance.via_tuple(elem(zone, 0), elem(zone, 1))

    all = fn ->
      Enum.filter(:sys.get_state(via).speed_pads, &(&1.creature_id in [@angled, @first]))
    end

    assert eventually(fn -> all.() != [] end, @wait)
    all.()
  end

  defp trace_rows(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The first kind 15 row listed: `{unit it moves, spell, primary target of the cast}`.
  defp flight(ms) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} ->
        primary = Enum.find_value(targets, &(Bitwise.band(&1.flags, 0x02) != 0 and &1.unit.guid))

        Enum.find_value(targets, fn %{unit: %{guid: unit}, effects: effects} ->
          Enum.find_value(effects, fn
            %{entry: %{effectType: 3, dataBits00: 15, spellId: spell}} -> {unit, spell, primary}
            _ -> nil
          end)
        end) || flight(ms)

      {:trace, _, :call, _} ->
        flight(ms)
    after
      ms -> nil
    end
  end
end
