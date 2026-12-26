defmodule BezgelorWorld.Combat.AmpVitalProcsTest do
  @moduledoc """
  AMPs that hold a buff while a class resource is in a range (Proc trigger 87, `Spell.Procs`
  `@vital_changed_rows`), in a real zone instance: the AMP's augment spell is put on the player as
  `Zone.SpecHooks` puts it, the resource is changed (`Instance.change_vital/4`, as a spell's
  VitalModifier changes it), and the buff comes and goes with the range.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}

  # Kinetic Fury (Warrior AMP 13): an Empower 60819 at 500 Kinetic Energy, another 60823 at 750,
  # both removed below 500 (60828).
  @kinetic_fury 13
  @fury_500 60_819
  @fury_750 60_823
  # Kinetic Buffer (Warrior AMP 158): a Defense 60988 above 500 Kinetic Energy, removed below.
  @kinetic_buffer 158
  @buffer 60_988
  # Radiate (Warrior AMP 21): its aura 60883 (6 s, a pulse every 2 s) at maximum Kinetic Energy.
  @radiate 21
  @radiate_aura 60_883
  # In Flux (Medic AMP 636): an Empower 60799 at 1 to 3 Actuators, removed at 0 or 4.
  @in_flux 636
  @flux 60_799

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp holder(ctx, class, id, amp) do
    player = enter_player(ctx.zone, id, class: class, level: 50, position: @pos, health: 1_000_000)
    {:ok, %{spell4IdAugment: augment}} = Amps.get(amp)
    {world_id, instance} = ctx.zone
    send(GenServer.whereis(Instance.via_tuple(world_id, instance)), {:spec_auras, player, [], [augment]})

    eventually(
      fn -> Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == augment and is_map(&1[:proc]))) end,
      5_000,
      "AMP #{amp}'s augment spell #{augment} never put its proc on the player"
    )

    player
  end

  defp info(ctx, player), do: zone_state(ctx.zone).player_info[player]
  defp auras(ctx, player), do: Map.get(info(ctx, player), :auras) || %{}
  defp has?(ctx, player, spell4), do: Enum.any?(Map.values(auras(ctx, player)), &(&1.spell4_id == spell4))
  defp ids(ctx, player), do: auras(ctx, player) |> Map.values() |> Enum.map(& &1.spell4_id) |> Enum.sort()

  # Set the class resource (Resource1) to `value`.
  defp set_resource(ctx, player, value) do
    now = Vital.value(info(ctx, player), Vital.resource1())
    Instance.change_vital(ctx.zone, player, Vital.resource1(), round(value - now))
    Process.sleep(300)
  end

  defp await(ctx, player, spell4, present?, what) do
    deadline = System.monotonic_time(:millisecond) + 2_000

    Stream.repeatedly(fn ->
      Process.sleep(50)
      has?(ctx, player, spell4) == present? or System.monotonic_time(:millisecond) > deadline
    end)
    |> Enum.find(& &1)

    assert has?(ctx, player, spell4) == present?, "#{what}; the player's auras: #{inspect(ids(ctx, player))}"
  end

  test "Kinetic Fury: an Empower at 500 Kinetic Energy, another at 750, both gone below 500", ctx do
    player = holder(ctx, 1, 961, @kinetic_fury)

    set_resource(ctx, player, 600)
    await(ctx, player, @fury_500, true, "no Empower (60819) at 600 Kinetic Energy")
    refute has?(ctx, player, @fury_750)

    set_resource(ctx, player, 900)
    await(ctx, player, @fury_750, true, "no Empower (60823) at 900 Kinetic Energy")

    set_resource(ctx, player, 100)
    await(ctx, player, @fury_500, false, "the 500 Empower stayed at 100 Kinetic Energy")
    await(ctx, player, @fury_750, false, "the 750 Empower stayed at 100 Kinetic Energy")
  end

  test "Kinetic Buffer: a Defense above 500 Kinetic Energy, gone below", ctx do
    player = holder(ctx, 1, 962, @kinetic_buffer)

    set_resource(ctx, player, 100)
    refute has?(ctx, player, @buffer)

    set_resource(ctx, player, 600)
    await(ctx, player, @buffer, true, "no Defense (60988) at 600 Kinetic Energy")

    set_resource(ctx, player, 100)
    await(ctx, player, @buffer, false, "the Defense stayed at 100 Kinetic Energy")
  end

  test "In Flux: an Empower at 1 to 3 Actuators, gone at 4", ctx do
    player = holder(ctx, 4, 963, @in_flux)

    set_resource(ctx, player, 2)
    await(ctx, player, @flux, true, "no Empower (60799) at 2 Actuators")

    set_resource(ctx, player, 4)
    await(ctx, player, @flux, false, "the Empower stayed at 4 Actuators")
  end

  test "Radiate: its aura at maximum Kinetic Energy, not below", ctx do
    player = holder(ctx, 1, 964, @radiate)

    set_resource(ctx, player, 600)
    Process.sleep(300)
    refute has?(ctx, player, @radiate_aura)

    set_resource(ctx, player, 1000)
    await(ctx, player, @radiate_aura, true, "no Radiate aura (60883) at maximum Kinetic Energy")
  end
end
