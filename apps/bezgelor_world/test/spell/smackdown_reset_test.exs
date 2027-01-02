defmodule BezgelorWorld.Spell.SmackdownResetTest do
  @moduledoc """
  Smackdown (Spell4Base 37482) at Tier 4: "Every other Smackdown will reset the cooldown of" Savage Strike and Tremor
  (text 517561; GitHub #4255).

  The Tier 4 spell (58024) casts its hit (69574) after 433 ms and, at the same moment, either the counter 78236 or,
  when the Warrior has the counter, the reset 58142: Tremor's cooldown to 0, one charge of it, and the counter off.
  The counter lasts in combat only (Prerequisite 903).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @smackdown 37_482
  @smackdown_t4 58_024
  @counter 78_236
  @tremor 21_806
  @tremor_t0 36_227
  @tremor_t4 49_922
  @savage_strike 36_860
  @savage_strike_t0 57_248
  @kinetic_energy 6
  @moduletag timeout: 120_000

  setup do
    {zone, world_id} = start_zone()
    # Level 1, so that it does not kill the Warrior.
    foe = spawn_creature(world_id, {1000.0, 10.0, 997.0}, health: 50_000_000, level: 1)
    {:ok, zone: zone, foe: foe}
  end

  defp warrior(zone, tremor_rank) do
    player =
      enter_player(zone, 7,
        level: 50,
        luck: false,
        health: 5_000_000,
        position: {1000.0, 10.0, 1000.0}
      )

    set = %{
      slots: %{},
      tiers: %{@smackdown => 5, @tremor => tremor_rank},
      amps: [],
      shortcuts: %{}
    }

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

    change(zone, &put_in(&1.player_info[player][:spec], spec))
    player
  end

  defp change({world_id, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world_id, instance), fun)

  # Fills the Kinetic Energy, clears Smackdown's own cooldown (10 s) and presses it. Answers what the zone sent.
  defp smackdown(zone, player, foe, n) do
    change(zone, fn state ->
      state
      |> put_in([Access.key(:player_info), player, :vitals, @kinetic_energy], 1000.0)
      |> update_in(
        [Access.key(:player_info), player, :caster],
        &%{&1 | cooldowns: Map.delete(&1.cooldowns, @smackdown_t4)}
      )
    end)

    collect(1_300)
    cast(zone, player, @smackdown, foe, n)
    # Two creature ticks and more after the hit.
    collect(1_200)
  end

  defp tremor(zone, player, foe, n), do: press(zone, player, @tremor, foe, n)

  defp press(zone, player, ability, foe, n) do
    change(zone, &put_in(&1.player_info[player].vitals[@kinetic_energy], 1000.0))
    cast(zone, player, ability, foe, n)
    collect(300)
  end

  defp info(zone, player), do: zone_state(zone).player_info[player]

  defp counted?(zone, player),
    do:
      zone
      |> info(player)
      |> Map.get(:auras, %{})
      |> Enum.any?(fn {_, a} -> a.spell4_id == @counter end)

  defp tremor_waits?(zone, player), do: waits?(zone, player, @tremor_t0)

  defp waits?(zone, player, spell4_id),
    do: Map.has_key?(info(zone, player).caster.cooldowns, spell4_id)

  defp cooldowns_sent(sent) do
    for {:server_spell_cooldown_start, data} <- sent do
      {:ok, _type, r} = PacketReader.read_bits(PacketReader.new(data), 3)
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, _id, r} = PacketReader.read_uint32(r)
      {:ok, ms, _} = PacketReader.read_uint32(r)
      {spell4_id, ms}
    end
  end

  test "the Smackdown that opens the fight counts: the second one resets Tremor, the third does not",
       %{zone: z, foe: foe} do
    player = warrior(z, 1)

    smackdown(z, player, foe, 1)
    assert counted?(z, player), "the Smackdown that opened the fight was not counted"

    tremor(z, player, foe, 2)
    assert tremor_waits?(z, player)
    sent = smackdown(z, player, foe, 3)
    refute tremor_waits?(z, player), "the second Smackdown did not reset Tremor"
    assert {@tremor_t0, 0} in cooldowns_sent(sent)
    refute counted?(z, player)

    tremor(z, player, foe, 4)
    sent = smackdown(z, player, foe, 5)
    assert tremor_waits?(z, player)
    refute {@tremor_t0, 0} in cooldowns_sent(sent)
    assert counted?(z, player)
  end

  test "the second Smackdown of a fight resets Savage Strike", %{zone: z, foe: foe} do
    player = warrior(z, 1)
    smackdown(z, player, foe, 1)

    press(z, player, @savage_strike, foe, 2)
    assert waits?(z, player, @savage_strike_t0)
    sent = smackdown(z, player, foe, 3)

    refute waits?(z, player, @savage_strike_t0),
           "the second Smackdown did not reset Savage Strike"

    assert {@savage_strike_t0, 0} in cooldowns_sent(sent)
  end

  test "with Tremor at Tier 4 the second Smackdown gives its charges back", %{zone: z, foe: foe} do
    player = warrior(z, 5)
    smackdown(z, player, foe, 1)

    tremor(z, player, foe, 2)
    collect(1_300)
    tremor(z, player, foe, 3)
    assert %{spell4_id: @tremor_t4, spent: 2} = info(z, player).caster.charges[@tremor]

    smackdown(z, player, foe, 4)
    assert info(z, player).caster.charges[@tremor] == nil, "Tremor's two charges are not back"
  end

  test "a Smackdown that hits nothing out of combat is not counted", %{zone: z, foe: foe} do
    player = warrior(z, 1)
    change(z, &put_in(&1.entities[player].position, {1000.0, 10.0, 1100.0}))
    smackdown(z, player, foe, 1)
    refute counted?(z, player)
  end
end
