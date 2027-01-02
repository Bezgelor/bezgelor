defmodule BezgelorWorld.Combat.SolidStateTest do
  @moduledoc """
  The Medic AMP Solid State (EldanAugmentation 682, augment Spell4 58947, GitHub #2783): "Using Protection Probes
  grants 1 Interrupt Armor to allies for 3s." Protection Probes' buff 41417 casts "Interrupt Armor" 76767 while the
  Medic is under 58947 (row 151661, condition 25990).

  The armor was there and blocked, but no client showed it: a client shows a player's interrupt armor out of a
  maximum, which it was never told (`BezgelorProtocol.Packets.World.ServerUnitStatBonus`).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @medic_id 47_511
  @ally_id 47_512
  @protection_probes 25_613
  @solid_state 58_947

  test "the ally's interrupt armor from Protection Probes is told with its maximum, and taken back" do
    packet_log()
    {{world, instance} = zone, _} = start_zone()
    medic = enter_player(zone, @medic_id, class: 4, level: 50, health: 100_000)

    ally =
      enter_player(zone, @ally_id, position: {1002.0, 10.0, 1000.0}, level: 50, health: 100_000)

    Groups.sync()
    assert {:ok, group} = Groups.form_group([@medic_id, @ally_id], @medic_id)

    on_exit(fn ->
      Groups.leave_group(@ally_id, group)
      Groups.leave_group(@medic_id, group)
      Groups.sync()
    end)

    server = GenServer.whereis(Instance.via_tuple(world, instance))
    send(server, {:spec_auras, medic, [], [@solid_state]})

    :sys.replace_state(server, fn state ->
      update_in(
        state.player_info[medic].spells,
        &%{&1 | abilities: [@protection_probes], action_set: [@protection_probes]}
      )
    end)

    flush_sent()
    cast(zone, medic, @protection_probes)

    eventually(
      fn -> PlayerAuras.interrupt_armor(zone_state(zone).player_info[ally]) == 1 end,
      3_000,
      "Solid State gave the ally no interrupt armor"
    )

    eventually(
      fn -> PlayerAuras.interrupt_armor(zone_state(zone).player_info[ally]) == 0 end,
      6_000,
      "the interrupt armor stayed longer than its 3 s"
    )

    # The Medic's client, which has the ally as its target: the maximum of 1 and later of 0.
    told = for {:server_unit_stat_bonus, data} <- collect(300, @medic_id), do: bonus(data)
    assert {ally, 21, 1.0} in told
    assert {ally, 21, 0.0} == told |> Enum.filter(&(elem(&1, 0) == ally)) |> List.last()
  end

  test "a player who comes later is shown the armor of one already there" do
    packet_log()
    {{world, instance} = zone, _} = start_zone()
    holder = enter_player(zone, @medic_id, class: 4, level: 50, health: 100_000)
    server = GenServer.whereis(Instance.via_tuple(world, instance))

    # Armor that lasts the test.
    aura = %{
      effect_unique_id: 900_001,
      effect_id: 199_194,
      spell4_id: 76_767,
      type: 52,
      cc_state: nil,
      caster_guid: holder,
      cast_id: 900_001,
      duration: 60_000,
      interrupt_armor: 2,
      interrupt_armor_max: 2
    }

    :sys.replace_state(server, fn state ->
      update_in(state.player_info[holder], fn info ->
        {info, _, _} = PlayerAuras.apply(info, holder, aura, System.monotonic_time(:millisecond))
        info
      end)
    end)

    flush_sent()
    enter_player(zone, @ally_id, position: {1002.0, 10.0, 1000.0}, level: 50, health: 100_000)
    packets = collect(500, @ally_id)
    assert {holder, 21, 2.0} in for({:server_unit_stat_bonus, data} <- packets, do: bonus(data))

    # After the unit's own create packet: the client looks the unit up.
    ops = for {op, _} <- packets, op in [:server_entity_create, :server_unit_stat_bonus], do: op
    assert :server_unit_stat_bonus == List.last(ops)
  end

  # ServerUnitStatBonus: `{unit, stat, value}`, the value its second float.
  defp bonus(<<unit::little-32, rest::binary>>) do
    bits = :binary.decode_unsigned(rest, :little)
    <<value::little-float-32>> = <<Bitwise.band(Bitwise.bsr(bits, 37), 0xFFFF_FFFF)::little-32>>
    {unit, Bitwise.band(bits, 31), value}
  end
end
