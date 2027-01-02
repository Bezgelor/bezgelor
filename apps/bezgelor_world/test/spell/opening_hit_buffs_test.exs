defmodule BezgelorWorld.Spell.OpeningHitBuffsTest do
  @moduledoc """
  A buff that lasts in combat only (Prerequisite 903), put on by the cast that opens the fight, stays: the Actuator
  refund of the Medic's Fissure from Tier 4 (70598, row 179560) and the first Power Charge of Discharge (42569, row
  96819).

  The zone's creature tick may come right after the buff lands. It must settle who is in combat before it takes the buffs
  that last in combat only: by then the creature struck has the Medic on its list.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @at {1000.0, 10.0, 1000.0}
  @fissure 26_038
  @refund_buff 70_598
  @gamma_rays 16_322
  @discharge 38_201
  @power_charge 42_569
  @actuators 6
  @moduletag timeout: 120_000

  defp fight(id, distance, tiers) do
    {zone, world_id} = start_zone()

    medic =
      enter_player(zone, id, class: 4, level: 50, luck: false, health: 1_000_000, position: @at)

    set = %{slots: %{}, tiers: tiers, amps: [], shortcuts: %{}}

    spec = %{
      active: 0,
      innate: 0,
      unlocked_specs: [0],
      unlocked_amps: [],
      bonus_power: 0,
      bonus_tier_points: 0,
      last_switch_at: nil,
      sets: %{0 => set}
    }

    :sys.replace_state(via(zone), &put_in(&1.player_info[medic][:spec], spec))
    foe = spawn_creature(world_id, ahead(@at, 0.0, distance), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    flush_sent()
    refute in_combat?(zone_state(zone), medic)
    {zone, medic, foe}
  end

  defp via({world_id, instance}), do: Instance.via_tuple(world_id, instance)
  defp in_combat?(state, medic), do: MapSet.member?(state.players_in_combat, medic)

  defp buff(state, medic, spell4_id) do
    auras = get_in(state, [Access.key(:player_info, %{}), medic, :auras]) || %{}
    Enum.find(Map.values(auras), &(&1.spell4_id == spell4_id))
  end

  # Presses `ability` and runs the zone's creature tick as soon as the buff is on, before anything else it has to do.
  # Answers the buff, whether the zone had the Medic in combat before and after the tick, and whether the tick left it.
  defp open_with(zone, medic, foe, ability, buff) do
    catch_state(
      zone,
      &buff(&1, medic, buff),
      fn _aura, state ->
        before = in_combat?(state, medic)

        {:noreply, state} =
          Instance.handle_info(
            {:creature_tick_run, 1, System.monotonic_time(:microsecond)},
            state
          )

        {%{
           before: before,
           after: in_combat?(state, medic),
           kept?: buff(state, medic, buff) != nil
         }, state}
      end,
      fn -> cast(zone, medic, ability, foe, 1) end,
      "#{buff} never landed"
    )
  end

  # The cast ids of the buffs the client was told are gone, and those of `medic`'s combat states, in order.
  defp told(sent, medic) do
    Enum.flat_map(sent, fn
      {opcode, data}
      when opcode in [:server_spell_buff_remove, :server_spell_buff_remove_single] ->
        {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(data))
        [{:removed, cast_id}]

      {:server_unit_entered_combat, data} ->
        {:ok, unit, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, on, _} = PacketReader.read_bits(r, 1)
        if unit == medic, do: [{:combat, on == 1}], else: []

      _ ->
        []
    end)
  end

  test "the refund of a Fissure that opens the fight stays, and the next spender gets its Actuator back" do
    {zone, medic, foe} = fight(4_801, 3.0, %{@fissure => 5, @gamma_rays => 8})
    {aura, %{kept?: true}} = open_with(zone, medic, foe, @fissure, @refund_buff)
    # Three ticks and more, and Fissure's own three hits.
    sent = told(collect(1_500, 4_801), medic)

    assert {:combat, true} in sent, "Fissure began no fight"

    refute {:removed, aura.cast_id} in sent,
           "the client was told the refund is gone: #{inspect(sent)}"

    assert zone_state(zone).player_info[medic].vitals[@actuators] == 4.0
    cast(zone, medic, @gamma_rays, foe, 2)
    # Gamma Rays costs 2 and one comes back.
    eventually(
      fn -> zone_state(zone).player_info[medic].vitals[@actuators] == 3.0 end,
      3_000,
      "no Actuator came back"
    )

    refute buff(zone_state(zone), medic, @refund_buff)
  end

  # A later pulse puts its stack on in place of the last one's, and the third spends them: only the first tick, and the
  # second stack, tell whether the first Power Charge stayed.
  for distance <- [3.0, 14.0] do
    @distance distance
    test "the first Power Charge of a Discharge that opens the fight at #{distance} m stays" do
      {zone, medic, foe} = fight(4_802, @distance, %{@discharge => 1})
      {_aura, tick} = open_with(zone, medic, foe, @discharge, @power_charge)
      assert tick.after, "the creature struck did not begin a fight: #{inspect(tick)}"
      assert tick.kept?, "the zone took the first Power Charge: #{inspect(tick)}"

      eventually(
        fn -> match?(%{stacks: 2}, buff(zone_state(zone), medic, @power_charge)) end,
        1_000,
        "the second pulse did not build on the first"
      )
    end
  end

  test "a Fissure at the air out of combat keeps no refund" do
    {zone, medic, _foe} = fight(4_803, 60.0, %{@fissure => 5})
    cast(zone, medic, @fissure, 0, 1)
    sent = collect(1_500, 4_803)

    assert Enum.any?(sent, &match?({:server_spell_go, _}, &1)), "Fissure was not cast"
    refute buff(zone_state(zone), medic, @refund_buff)
    refute {:combat, true} in told(sent, medic)
    assert SpellPacketDecode.go_hits(sent) == []
  end
end
