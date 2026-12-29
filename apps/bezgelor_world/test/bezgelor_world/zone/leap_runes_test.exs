defmodule BezgelorWorld.Zone.LeapRunesTest do
  @moduledoc """
  The Torine Leap Runes of Surf's Way Up (7028, GitHub #2614): the eight runes on the floating islands above
  Godsbreath Terrace stood there and threw nobody, so a player who reached the first island could not go on.
  Each is a speed pad record (`speed_pads.json`, kind "leap_rune") that casts one of the quest's own two leaps
  on the player who steps on it (docs/design/designed-values.md, "Leap runes").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, SupportEffects}
  alias BezgelorWorld.Zone.{Instance, SpeedPads}

  @rune 34_260
  @short 38_226
  @long 38_175
  # WorldLocation2 of the steps "Reach the ... floating island".
  @islands [26_717, 26_718, 26_719, 26_720]
  @facing {0.0, 0.0, 0.0}

  defp runes do
    for %{position: p, rotation: r} <- Store.get_spawns_for_creature(@rune), do: {point(p), hd(list(r))}
  end

  defp point(p), do: p |> list() |> List.to_tuple()
  defp list(p) when is_tuple(p), do: Tuple.to_list(p)
  defp list(p), do: p

  defp islands do
    for id <- @islands do
      {:ok, at} = Store.get_world_location(id)
      {at.position0, at.position2}
    end
  end

  # {turn away from where the rune faces (radians), distance} of the island it points at.
  defp target({{x, _y, z}, yaw}) do
    islands()
    |> Enum.map(fn {ix, iz} ->
      turn = :math.atan2(ix - x, iz - z) - yaw
      {abs(:math.atan2(:math.sin(turn), :math.cos(turn))), :math.sqrt((ix - x) ** 2 + (iz - z) ** 2)}
    end)
    |> Enum.filter(fn {_turn, distance} -> distance > 30.0 end)
    |> Enum.min()
  end

  defp leap(spell), do: Enum.find(Store.get_spell4_effects(spell), &(&1.effectType == 3))

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end

  test "each of the eight runes faces a neighbouring island, and the two with the longer way take the longer leap" do
    assert length(runes()) == 8
    record = SpeedPads.record(@rune)

    for {position, _} = rune <- runes() do
      {turn, distance} = target(rune)
      assert turn < 0.2
      expected = if distance > 180.0, do: @long, else: @short
      assert SpeedPads.spell_at(record, position) == expected
    end

    assert Enum.count(runes(), fn {p, _} -> SpeedPads.spell_at(record, p) == @long end) == 2
  end

  test "both leaps are kind 14 rows, the longer one longer" do
    assert %{dataBits00: 14, dataBits01: short} = leap(@short)
    assert %{dataBits00: 14, dataBits01: long} = leap(@long)
    assert float(short) == 300.0
    assert float(long) == 370.0
  end

  test "the leap is listed for the player who steps on the rune and moved by nobody else" do
    player = %{guid: 7, position: {0.0, 0.0, 0.0}, rotation: @facing, type: :player}
    other = %{player | guid: 8}

    for spell <- [@short, @long] do
      effect = leap(spell)
      target = %{unit: player, flags: 2, effects: []}

      # Listed for the player's own client to fly, with no move of the server's.
      assert {[%{effects: [%{entry: ^effect}]}], [], []} =
               SupportEffects.apply(3, effect, 1, target, 0, %{id: spell}, player, [], {[target], [], []})

      bystander = %{unit: other, flags: 2, effects: []}

      assert {[%{effects: []}], [], []} =
               SupportEffects.apply(3, effect, 1, bystander, 0, %{id: spell}, player, [], {[bystander], [], []})
    end
  end

  test "a player who steps on a rune in Celestion gets the leap of that rune, and the server leaves the flight to the client" do
    record = SpeedPads.record(@rune)

    for spell <- [@short, @long] do
      {{x, y, z}, _} = Enum.find(runes(), fn {p, _} -> SpeedPads.spell_at(record, p) == spell end)
      zone = start_zone(world_id: 51, instance_id: 900_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(),
          id: 74_000 + System.unique_integer([:positive]),
          position: {x - 4.0, y, z},
          character: [level: 16],
          health: 10_000,
          luck: false
        )

      via = Instance.via_tuple(elem(zone, 0), elem(zone, 1))

      assert eventually(
               fn -> Enum.any?(:sys.get_state(via).speed_pads, &(&1.creature_id == @rune)) end,
               10_000
             )

      trace_casts(via)
      Instance.player_moved(zone, guid, {x, y, z}, @facing)
      assert eventually(fn -> spell in casts(via) end, 10_000)
      assert :sys.get_state(via).entities[guid].position == {x, y, z}
    end
  end

  defp trace_casts(via) do
    {:module, _} = Code.ensure_loaded(Caster)
    # Keep the spell id without copying the zone's world into the trace.
    casts = [{[:_, %{spell4_id: :"$1"}, :_, :_, :_], [], [{:message, :"$1"}]}]
    :erlang.trace_pattern({Caster, :cast, 5}, casts, [])
    :erlang.trace(GenServer.whereis(via), true, [:call, :arity])
    on_exit(fn -> :erlang.trace_pattern({Caster, :cast, 5}, false, []) end)
  end

  # The zone's casts so far (`:sys.get_state` is a sync point: what the zone cast before it is in the mailbox).
  defp casts(via) do
    _ = :sys.get_state(via)
    drain(Process.get(:casts, []))
  end

  defp drain(acc) do
    receive do
      {:trace, _pid, :call, {Caster, :cast, 5}, spell} -> drain([spell | acc])
    after
      0 ->
        Process.put(:casts, acc)
        acc
    end
  end
end
