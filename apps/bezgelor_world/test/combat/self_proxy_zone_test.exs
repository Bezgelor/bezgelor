defmodule BezgelorWorld.Combat.SelfProxyZoneTest do
  @moduledoc """
  GitHub #2911: a buff, heal or interrupt armor a player's ability proxies at its caster, in a real zone
  instance (`spell/self_proxy_test.exs` has the rule).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Amps
  alias BezgelorWorld.Zone.Instance

  @stim_drone 39_565
  @stim_drone_buff 39_566
  @onslaught 46_867
  @shock_absorber 79_875

  setup do
    {zone, _world} = start_zone()
    {:ok, zone: zone}
  end

  defp auras(zone, guid, spell4_id) do
    for {_, %{spell4_id: ^spell4_id} = aura} <- zone_state(zone).player_info[guid][:auras] || %{},
        do: aura
  end

  test "Stim Drone heals the Stalker and puts its Boost on them", %{zone: zone} do
    stalker = enter_player(zone, 29_111, class: 5, level: 50, health: 10_000)
    set_player_health(zone, stalker, 2_000)

    cast(zone, stalker, {:spell4, @stim_drone})

    eventually(
      fn -> player(zone, stalker).health > 2_500 end,
      1_500,
      "Stim Drone did not heal the Stalker"
    )

    assert [%{duration: 10_000}] = auras(zone, stalker, @stim_drone_buff)
  end

  test "Shock Absorber gives the Warrior 2 Interrupt Armor when Onslaught is activated", %{
    zone: zone
  } do
    {:ok, %{spell4IdAugment: augment}} = Amps.get(157)
    warrior = enter_player(zone, 29_112, class: 1, level: 50)
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      put_in(state.player_info[warrior].spells[:amps], [augment])
    end)

    cast(zone, warrior, {:spell4, @onslaught})

    eventually(
      fn ->
        match?([%{interrupt_armor: 2, duration: 8_000}], auras(zone, warrior, @shock_absorber))
      end,
      3_000,
      "no Interrupt Armor #{@shock_absorber} on the Warrior"
    )
  end
end
