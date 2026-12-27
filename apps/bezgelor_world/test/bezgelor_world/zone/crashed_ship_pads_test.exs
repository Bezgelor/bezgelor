defmodule BezgelorWorld.Zone.CrashedShipPadsTest do
  @moduledoc """
  The way between the decks of the two crashed ships of Western Grimvault (issues 2536 and 3267): the orange
  jump pads, which throw any player who steps on one, and the Beam Tether Anchors by the edges of the higher
  decks. Neither was captured (docs/design/designed-values.md, "The jump pads of the crashed ships").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.SupportEffects
  alias BezgelorWorld.Zone.SpeedPads

  @moduletag timeout: 300_000

  @world 1061
  @pad 38_965
  @tether 39_073
  @platform 39_989
  @mid 41_115
  @wait 20_000

  # The middle of each ship's hall.
  @ships [
    {"the Fist of Azrion", {1406.0, -1488.0, -4140.0}},
    {"the Widowmaker", {1906.0, -1488.0, -4140.0}}
  ]

  # {pad, the spell of its size, the height of its jump: twice the row's arc, as gravity is halved}
  @sizes [
    {38_965, @mid, 90.0},
    {39_001, @mid, 90.0},
    {39_048, 41_209, 20.0},
    {39_156, 41_143, 120.0}
  ]

  for {pad, spell, height} <- @sizes do
    test "pad #{pad} casts #{spell}, a jump of #{height} m, on any player" do
      assert %{spell4_id: unquote(spell), on_foot: true} = SpeedPads.record(unquote(pad))
      rows = Store.get_spell4_effects(unquote(spell))
      assert [jump] = Enum.filter(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))
      <<arc::float-32>> = <<jump.dataBits06::32>>
      assert_in_delta arc * 2, unquote(height), 0.01
    end
  end

  test "the two ships have the same pads and anchors, 500 m apart" do
    zone = start_zone(world_id: @world, instance_id: instance())

    for creature <- [@pad, @tether] do
      [azrion, widowmaker] = for {_, at} <- @ships, do: places(zone, creature, at)
      assert length(azrion) > 15
      assert widowmaker == Enum.map(azrion, fn {x, y, z} -> {x + 500, y, z} end)
    end
  end

  test "each floating platform has a jump pad at its end" do
    zone = start_zone(world_id: @world, instance_id: instance())

    for {_, at} <- @ships do
      platforms = places(zone, @platform, at)
      assert length(platforms) == 4
      # As a plain object the client lets the player fall through it.
      assert Enum.all?(creatures_of(zone, @platform, at, 250.0), &(&1.spawn_def.entity_type == 11))
      pads = places(zone, @pad, at)

      for {x, _, z} <- platforms do
        assert Enum.any?(pads, fn {px, _, pz} ->
                 abs(:math.sqrt((px - x) ** 2 + (pz - z) ** 2) - 5.3) < 0.1
               end)
      end
    end
  end

  for {name, at} <- @ships do
    test "each jump pad of #{name} throws a player who steps on it" do
      {world, instance} = zone = start_zone(world_id: @world, instance_id: instance())
      trace_launches(GenServer.whereis(Instance.via_tuple(world, instance)))
      at = unquote(Macro.escape(at))
      id = 76_000 + System.unique_integer([:positive])

      for pad <- creatures_of(zone, @pad, at, 250.0) do
        {x, y, z} = pad.entity.position

        guid =
          enter(zone, connection(),
            id: id + System.unique_integer([:positive]),
            position: {x, y, z + 12.0},
            character: [level: 48],
            health: 1_000_000
          )

        collect_packets(200)
        Instance.player_moved(zone, guid, {x, y, z + 1.0}, nil)
        # (Not any ServerSpellGo: enemies stand by three of the pads.)
        assert launched(guid) == @mid, "the pad at #{inspect(pad.entity.position)} did not launch"
        Instance.leave(zone, guid)
      end
    end
  end

  # The ForcedMove rows (effect type 3) the zone works out.
  defp trace_launches(pid) do
    {:module, _} = Code.ensure_loaded(SupportEffects)
    forced_move = [3 | List.duplicate(:_, 8)]
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{forced_move, [], [{:return_trace}]}], [])
    # The launch check reads the return value. Copying all nine call arguments
    # would also keep the zone snapshots in the test mailbox for every pad.
    :erlang.trace(pid, true, [:call, :arity])
    on_exit(fn -> :erlang.trace_pattern({SupportEffects, :apply, 9}, false, []) end)
  end

  # The spell of the next launch (a ForcedMove of kind 11) of player `guid`, or nil.
  defp launched(guid) do
    receive do
      {:trace, _, :return_from, {SupportEffects, :apply, 9}, {targets, _, _}} -> launch_spell(targets, guid) || launched(guid)
    after
      @wait -> nil
    end
  end

  defp launch_spell(targets, guid) do
    Enum.find_value(targets, fn %{unit: unit, effects: effects} ->
      unit.guid == guid and
        Enum.find_value(effects, fn
          %{entry: %{effectType: 3, dataBits00: 11, spellId: spell}} -> spell
          _ -> nil
        end)
    end)
  end

  defp instance, do: 860_000 + System.unique_integer([:positive])

  defp places(zone, creature, at) do
    zone
    |> creatures_of(creature, at, 250.0)
    |> Enum.map(fn %{entity: %{position: {x, y, z}}} ->
      {Float.round(x, 2), Float.round(y, 2), Float.round(z, 2)}
    end)
    |> Enum.sort()
  end
end
