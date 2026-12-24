defmodule BezgelorWorld.Combat.EmergencyAmpTest do
  @moduledoc """
  The Medic AMP Emergency (EldanAugmentation 667, augment Spell4 58932) in a real zone instance
  (GitHub #2783): "When an ally within 15m of you takes damage that puts them below 30% health,
  restore ... health to them. Can only occur every 1s per ally."

  The client data: 58932 lasts until removed; its Proc row 147326 (trigger 16, damage taken) is aimed
  at telegraph targets, the allies its AoE constraints take (431: 10 units, 0-15 m), and casts 60822 (a
  heal on its primary target) at the holder that is at most at 30% health (prerequisite 13985: type 40,
  comparison 6, 30), once in 1000 ms.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @amp 667
  @augment 58_932
  @proc_row 147_326
  @heal 60_822

  setup do
    {zone, world_id} = start_zone()
    # Far from everyone: it fights nobody by itself, and its hits are sent as settled impacts.
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 90.0), health: 1_000_000, level: 50)
    {:ok, zone: zone, world_id: world_id, foe: foe}
  end

  defp medic(ctx, id, position \\ @pos) do
    medic =
      enter_player(ctx.zone, id, class: 4, level: 50, position: position, health: 1_000_000)

    {:ok, %{spell4IdAugment: @augment}} = Amps.get(@amp)
    spec_auras(ctx, medic, [], [@augment])
    medic
  end

  defp ally(ctx, id, distance),
    do:
      enter_player(ctx.zone, id,
        level: 50,
        position: ahead(@pos, 0.0, distance),
        health: 1_000_000
      )

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp spec_auras(ctx, player, remove, cast),
    do: send(zone_pid(ctx.zone), {:spec_auras, player, remove, cast})

  defp auras(ctx, player), do: Map.get(zone_state(ctx.zone).player_info[player], :auras) || %{}

  # The Emergency procs listening on a unit.
  defp listeners(ctx, guid) do
    for {_id, %{effect_id: @proc_row, proc: %{}} = aura} <- auras(ctx, guid), do: aura
  end

  defp await_listener(ctx, guid),
    do:
      eventually(
        fn -> List.first(listeners(ctx, guid)) end,
        3_000,
        "Emergency's proc never went on the ally"
      )

  defp await_no_listener(ctx, guid),
    do:
      eventually(
        fn -> listeners(ctx, guid) == [] end,
        3_000,
        "Emergency's proc stayed on the unit"
      )

  # Sweeps run every 250 ms.
  defp let_sweeps_run, do: Process.sleep(800)

  defp percent(ctx, guid, n), do: div(player(ctx.zone, guid).max_health * n, 100)

  # The foe's hit takes the player from `from` to `to` percent of its health. Returns the Medics that
  # cast Emergency's heal within half a second (a list with one entry a cast) and the health it had left.
  defp hit(ctx, guid, from, to) do
    set_player_health(ctx.zone, guid, percent(ctx, guid, from))
    left = percent(ctx, guid, to)
    amount = percent(ctx, guid, from) - left
    flush_sent()

    send(
      zone_pid(ctx.zone),
      {:creature_spell_impact, ctx.foe, guid, [{:damage, guid, amount, nil}], nil}
    )

    {healers(500), left}
  end

  # One entry a cast: a cast is counted once though every connection is told of it.
  defp healers(ms) do
    for({:server_spell_start, data} <- collect(ms), do: start_of(data))
    |> Enum.uniq()
    |> Enum.flat_map(fn {_cast, spell4, caster} -> if spell4 == @heal, do: [caster], else: [] end)
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {cast_id, spell4, caster}
  end

  defp set_window(ctx, guid, at) do
    :sys.replace_state(zone_pid(ctx.zone), fn state ->
      update_in(state, [:player_info, guid, :auras], fn auras ->
        Map.new(auras, fn
          {id, %{effect_id: @proc_row, proc: %{}} = aura} ->
            {id, put_in(aura, [:proc, :window_at], at)}

          other ->
            other
        end)
      end)
    end)
  end

  defp now, do: System.monotonic_time(:millisecond)

  test "damage that takes an ally within 15 m below 30% heals it, damage above does not", ctx do
    medic = medic(ctx, 1)
    ally = ally(ctx, 2, 3.0)
    await_listener(ctx, ally)

    assert {[], _} = hit(ctx, ally, 90, 80)
    assert {[], _} = hit(ctx, ally, 33, 31)

    # The row's prerequisite 13985 is "at most 30" (comparison 6).
    assert {[^medic], left} = hit(ctx, ally, 33, 30)
    assert player(ctx.zone, ally).health > left, "the ally got no health"
  end

  test "an ally is covered as it walks in and not after it walks out", ctx do
    medic = medic(ctx, 1)
    ally = ally(ctx, 2, 30.0)
    let_sweeps_run()
    assert listeners(ctx, ally) == []
    assert {[], _} = hit(ctx, ally, 33, 19)

    move(ctx.zone, ally, ahead(@pos, 0.0, 10.0))
    await_listener(ctx, ally)
    assert {[^medic], _} = hit(ctx, ally, 33, 19)

    move(ctx.zone, ally, ahead(@pos, 0.0, 30.0))
    await_no_listener(ctx, ally)
    assert {[], _} = hit(ctx, ally, 33, 19)

    # The Medic walking up to the ally is the same.
    move(ctx.zone, medic, ahead(@pos, 0.0, 25.0))
    await_listener(ctx, ally)
    assert {[^medic], _} = hit(ctx, ally, 33, 19)
  end

  test "each ally has its own one second", ctx do
    medic = medic(ctx, 1)
    first = ally(ctx, 2, 3.0)
    second = ally(ctx, 3, 5.0)
    await_listener(ctx, first)
    await_listener(ctx, second)

    assert {[^medic], _} = hit(ctx, first, 33, 19)
    # Within the first ally's second: nothing for it, the heal for the other.
    set_window(ctx, first, now())
    assert {[], _} = hit(ctx, first, 33, 19)
    assert {[^medic], _} = hit(ctx, second, 33, 19)

    set_window(ctx, first, now() - 1_000)
    assert {[^medic], _} = hit(ctx, first, 33, 19)
  end

  test "walking out and in again does not reset an ally's second", ctx do
    medic(ctx, 1)
    ally = ally(ctx, 2, 3.0)
    await_listener(ctx, ally)
    # A window that is still open after the sweeps below.
    assert {[_], _} = hit(ctx, ally, 33, 19)
    set_window(ctx, ally, now() + 60_000)

    move(ctx.zone, ally, ahead(@pos, 0.0, 30.0))
    let_sweeps_run()
    move(ctx.zone, ally, ahead(@pos, 0.0, 3.0))
    let_sweeps_run()
    assert {[], _} = hit(ctx, ally, 33, 19)

    # Out of range with its second over, the proc goes.
    move(ctx.zone, ally, ahead(@pos, 0.0, 30.0))
    set_window(ctx, ally, now() - 1_000)
    await_no_listener(ctx, ally)
  end

  test "the Medic itself, a foe and a dead ally are not covered", ctx do
    medic = medic(ctx, 1)
    ally = ally(ctx, 2, 3.0)
    near = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 14.0), health: 1_000_000, level: 50)
    await_listener(ctx, ally)
    let_sweeps_run()

    assert listeners(ctx, medic) == []

    refute Enum.any?(
             Map.values(Map.get(creature(ctx.zone, near), :auras) || %{}),
             &(&1.spell4_id == @augment)
           )

    assert {[], _} = hit(ctx, medic, 33, 19)

    hit(ctx, ally, 33, 0)
    await_no_listener(ctx, ally)
  end

  test "without the AMP nothing listens, and taking it off takes the procs off", ctx do
    plain = enter_player(ctx.zone, 4, class: 4, level: 50, position: @pos, health: 1_000_000)
    ally = ally(ctx, 2, 3.0)
    let_sweeps_run()
    assert listeners(ctx, ally) == []
    assert {[], _} = hit(ctx, ally, 33, 19)

    spec_auras(ctx, plain, [], [@augment])
    await_listener(ctx, ally)
    spec_auras(ctx, plain, [@augment], [])
    await_no_listener(ctx, ally)
    assert {[], _} = hit(ctx, ally, 33, 19)
  end

  test "two Medics with the AMP: one heal an ally, each covers the other, and one takes over",
       ctx do
    a = medic(ctx, 1)
    b = medic(ctx, 5, ahead(@pos, 0.0, 2.0))
    ally = ally(ctx, 2, 3.0)
    held = await_listener(ctx, ally)
    let_sweeps_run()

    # The same proc still: the two do not take it off each other every sweep.
    assert [%{effect_unique_id: id}] = listeners(ctx, ally)
    assert id == held.effect_unique_id
    assert {[healer], _} = hit(ctx, ally, 33, 19)

    # The other Medic's proc is beside a Medic's own Emergency, not instead of it.
    assert [%{caster_guid: ^b}] = listeners(ctx, a)
    assert [%{caster_guid: ^a}] = listeners(ctx, b)
    assert {[^b], _} = hit(ctx, a, 33, 19)
    assert {[^a], _} = hit(ctx, b, 33, 19)

    [other] = [a, b] -- [healer]
    Instance.leave(ctx.zone, healer)

    eventually(
      fn -> match?([%{caster_guid: ^other}], listeners(ctx, ally)) end,
      4_000,
      "the other Medic did not take over"
    )

    assert {[^other], _} = hit(ctx, ally, 33, 19)
  end
end
