defmodule BezgelorWorld.Spell.TriageActuatorTest do
  @moduledoc """
  The Medic's Triage builds 1 Actuator (GitHub #1054, #2911).

  Client data: the tooltip of each of its nine ranks ends "and build $(eff=96818.data01rawint) Actuator".
  Row 96818 is the one effect of "Medic - Add 1 Power Core" (Spell4 42568: VitalModifier +1 to Resource1 on
  its caster), which no row of Triage casts (`Spell.DesignedLinks`).

  The Medic is in combat in every test, where Actuators do not come back by themselves.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @triage 16_336
  @ranks [29_888, 59_995, 59_996, 59_997, 59_998, 59_999, 60_000, 60_001, 60_002]
  @add_actuator 42_568
  @actuators 6
  @focus 15

  for {spell4_id, rank} <- Enum.with_index(@ranks, 1) do
    test "rank #{rank} (Spell4 #{spell4_id}) heals the Medic and builds 1 Actuator" do
      ctx = medic(unquote(rank))
      assert {:ok, %{id: unquote(spell4_id)}} = Store.get_spell4_for_tier(@triage, unquote(rank))

      set_vital(ctx, @actuators, 0.0)
      hurt(ctx.zone, ctx.medic)
      press(ctx, 1)

      await_heal(ctx.zone, ctx.medic)
      assert actuators(ctx.zone, ctx.medic) == 1.0
    end
  end

  test "each press builds one" do
    ctx = medic(1)
    set_vital(ctx, @actuators, 0.0)

    press(ctx, 1)
    assert actuators(ctx.zone, ctx.medic) == 1.0
    press(ctx, 2)
    assert actuators(ctx.zone, ctx.medic) == 2.0
  end

  test "the Medic who casts it gets the Actuator, not the Medic it heals" do
    ctx = medic(1)
    ally = enter_medic(ctx.zone, 5_212, ahead(@position, 0.0, 5.0))
    engage(ctx.zone, ctx.foe, ally)

    set_vital(ctx, @actuators, 0.0)
    set_vital(%{ctx | medic: ally}, @actuators, 0.0)
    hurt(ctx.zone, ally)
    press(ctx, 1)

    await_heal(ctx.zone, ally)
    assert actuators(ctx.zone, ctx.medic) == 1.0
    assert actuators(ctx.zone, ally) == 0.0
  end

  test "it does not go over the maximum of 4" do
    ctx = medic(1)
    set_vital(ctx, @actuators, 4.0)
    press(ctx, 1)
    assert actuators(ctx.zone, ctx.medic) == 4.0
  end

  test "a press refused for its Focus cost builds none" do
    ctx = medic(1)
    set_vital(ctx, @actuators, 0.0)
    set_vital(ctx, @focus, 0.0)
    hurt(ctx.zone, ctx.medic)

    cast(ctx.zone, ctx.medic, @triage, ctx.medic, 1)
    Process.sleep(1_000)

    assert player(ctx.zone, ctx.medic).health == half_health(ctx.zone, ctx.medic)
    assert actuators(ctx.zone, ctx.medic) == 0.0
  end

  test "the row its tooltips name gives 1 to its caster, and no row of a Triage rank gives any" do
    assert [%{id: 96_818, effectType: 1, targetFlags: 1, dataBits00: @actuators, dataBits01: 1}] =
             Store.get_spell4_effects(@add_actuator)

    for id <- @ranks do
      assert Enum.sort(Enum.map(Store.get_spell4_effects(id), & &1.effectType)) == [10, 118]
    end
  end

  defp medic(rank) do
    {zone, world} = start_zone()
    guid = enter_medic(zone, 5_211, @position)

    Instance.spec_request(
      zone,
      guid,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: [@triage],
         action_set_index: 0,
         action_tiers: [{@triage, rank}]
       }}
    )

    assert Loadout.tier(zone_state(zone).player_info[guid].spec, @triage) == rank

    # Behind the Medic, and it never strikes.
    foe = spawn_creature(world, ahead(@position, 0.0, -10.0), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
    engage(zone, foe, guid)
    %{zone: zone, medic: guid, foe: foe}
  end

  defp enter_medic(zone, id, position) do
    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)

    enter_player(zone, id,
      class: 4,
      level: 50,
      position: position,
      health: 1_000_000,
      report: false
    )
  end

  defp engage(zone, foe, guid) do
    Instance.creature_enter_combat(zone, foe, guid)
    eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, guid) end)
  end

  # A press that goes off, followed until everything it cast has executed.
  defp press(%{zone: zone, medic: medic}, n) do
    eventually(fn ->
      now = System.monotonic_time(:millisecond)
      Enum.all?(caster(zone, medic).global_cooldowns, fn {_channel, until} -> until <= now end)
    end)

    focus = Instance.spell_state(zone, medic).vitals[@focus]
    cast(zone, medic, @triage, medic, n)

    eventually(
      fn -> Instance.spell_state(zone, medic).vitals[@focus] < focus end,
      5_000,
      "Triage was not cast"
    )

    eventually(fn -> map_size(caster(zone, medic).pending) == 0 end)
    # A moment for anything more the cast gives (a second Actuator).
    Process.sleep(300)
    assert MapSet.member?(zone_state(zone).players_in_combat, medic)
  end

  # The heal lands with the cast's animation, after its execution.
  defp await_heal(zone, guid) do
    eventually(
      fn -> player(zone, guid).health > half_health(zone, guid) end,
      5_000,
      "Triage did not heal"
    )
  end

  defp hurt(zone, guid), do: set_player_health(zone, guid, half_health(zone, guid))

  # A loadout change works out the maximum again: it is not the one the player entered with.
  defp half_health(zone, guid), do: div(player(zone, guid).max_health, 2)

  defp set_vital(%{zone: {world, instance}, medic: guid}, vital, value) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(state.player_info[guid].vitals[vital], value)
    end)
  end

  defp caster(zone, guid), do: zone_state(zone).player_info[guid].caster
  defp actuators(zone, guid), do: Instance.spell_state(zone, guid).vitals[@actuators]
end
