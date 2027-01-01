defmodule BezgelorWorld.Combat.FissureRefundTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Spell.Vital
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @fissure 26_038
  @gamma_rays 16_322
  @gamma_tier_seven 52_426
  @gamma_rank 8
  @gamma_line 34_775
  @fissure_buff 70_598
  @fissure_listener 179_560
  @actuators 6

  test "displayed Tier 4 Fissure refunds one Actuator once, even when the paid cast is outside group 82" do
    {zone, medic, target} = medic_with_fissure(4_494, 5)

    cast_and_hit(zone, medic, target, @fissure, 1)

    assert %{spell4_id: @fissure_buff, caster_guid: ^medic, proc: %{spell4_id: 70_602, fired: 0}} =
             eventually(fn -> listener(zone, medic) end)

    # Gamma Rays' generated side beam belongs to the spender group but pays nothing.
    assert 82 in Store.get_spell4_groups(@gamma_line)
    assert Vital.costs(@gamma_line) == []

    initial_health = creature(zone, target).entity.health

    Instance.cast_spell(zone, medic, %{
      spell4_id: @gamma_line,
      target_id: target,
      user_initiated: false
    })

    eventually(fn -> creature(zone, target).entity.health < initial_health end)

    assert actuators(zone, medic) == 4.0
    assert %{proc: %{fired: 0}} = listener(zone, medic)

    assert {:ok, %{id: @gamma_tier_seven}} = Store.get_spell4_for_tier(@gamma_rays, @gamma_rank)
    refute 82 in Store.get_spell4_groups(@gamma_tier_seven)
    assert [%{vital: 18, amount: 2}] = Vital.costs(@gamma_tier_seven)

    cast_and_hit(zone, medic, target, @gamma_rays, 2)
    eventually(fn -> actuators(zone, medic) == 3.0 end)
    refute listener(zone, medic)

    # A second 1.25-second cast settles after the proc's 1-second repeat window.
    # The consumed marker is still gone, so the caster pays its full two Actuators.
    cast_and_hit(zone, medic, target, @gamma_rays, 3)
    assert actuators(zone, medic) == 1.0
    refute listener(zone, medic)
  end

  test "displayed Tier 3 Fissure does not give the Actuator refund" do
    {zone, medic, target} = medic_with_fissure(4_493, 4)

    cast_and_hit(zone, medic, target, @fissure, 1)
    refute listener(zone, medic)

    cast_and_hit(zone, medic, target, @gamma_rays, 2)
    assert actuators(zone, medic) == 2.0
    refute listener(zone, medic)
  end

  # GitHub #2588: "an additional ... damage to a foe after landing a hit with all ticks" (text 514918), in the
  # zone's own time (`Spell.FissureStacksTest` has the rule).
  test "displayed Tier 8 Fissure hits a fourth time after its three ticks, Tier 7 does not" do
    for {id, rank, proxy, hits} <- [{4_495, 8, 60_110, 3}, {4_496, 9, 60_111, 4}] do
      {zone, medic, target} = medic_with_fissure(id, rank, gamma_rank: 1, report: true)
      flush_sent()
      cast_and_hit(zone, medic, target, @fissure, 1)

      landed =
        for {^medic, ^target, ^proxy, _amount} <- SpellPacketDecode.go_hits(collect(1_000, id)),
            do: proxy

      assert length(landed) == hits
    end
  end

  defp medic_with_fissure(id, rank, opts \\ []) do
    gamma_rank = Keyword.get(opts, :gamma_rank, @gamma_rank)
    {zone, world} = start_zone()
    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)

    medic =
      enter_player(zone, id,
        class: 4,
        level: 50,
        position: @position,
        health: 1_000_000,
        report: Keyword.get(opts, :report, false)
      )

    Instance.spec_request(
      zone,
      medic,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: [@fissure, @gamma_rays],
         action_set_index: 0,
         action_tiers: [{@fissure, rank}, {@gamma_rays, gamma_rank}]
       }}
    )

    spec = zone_state(zone).player_info[medic].spec
    assert Loadout.tier(spec, @fissure) == rank
    assert Loadout.tier(spec, @gamma_rays) == gamma_rank

    target = spawn_creature(world, ahead(@position, 0.0, 3.0), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, target, &Map.put(&1, :auto_attack, false))
    Instance.creature_enter_combat(zone, target, medic)
    eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, medic) end)
    assert actuators(zone, medic) == 4.0
    {zone, medic, target}
  end

  defp cast_and_hit(zone, medic, target, base_spell, id) do
    eventually(fn ->
      now = System.monotonic_time(:millisecond)

      zone_state(zone).player_info[medic].caster.global_cooldowns
      |> Enum.all?(fn {_channel, deadline} -> deadline <= now end)
    end)

    health = creature(zone, target).entity.health
    cast(zone, medic, base_spell, target, id)
    eventually(fn -> creature(zone, target).entity.health < health end)
    eventually(fn -> map_size(zone_state(zone).player_info[medic].caster.pending) == 0 end)
  end

  defp listener(zone, medic) do
    zone_state(zone).player_info[medic]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1.effect_id == @fissure_listener))
  end

  defp actuators(zone, medic), do: Instance.spell_state(zone, medic).vitals[@actuators]
end
