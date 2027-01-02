defmodule BezgelorWorld.Spell.DelayDeathZoneTest do
  @moduledoc """
  DelayDeath (Spell4Effects type 121) in a real zone instance: mode 0 and 1 keep a player a
  fatal hit would kill at 1 health for dataBits02 ms; mode 2 is an on-death effect, so its
  holder is held for that time and then dies (at once when it is 0).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @kinetic_energy 6
  @hold 600

  setup do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Delay"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  # A player holding one DelayDeath aura of `mode` with a hold of `hold` ms.
  defp holder(zone, id, mode, hold) do
    guid = enter_player(zone, id, health: 1_000)

    aura = %{
      delay_death: %{mode: mode, spell4_id: 0, hold_ms: hold, prerequisite: 0},
      caster_guid: guid,
      spell4_id: 1,
      cast_id: 1,
      cast_key: {guid, 1},
      effect_id: 1,
      effect_unique_id: System.unique_integer([:positive]),
      type: 0,
      duration: 0
    }

    :sys.replace_state(Instance.via_tuple(elem(zone, 0), 1), fn state ->
      put_in(state.player_info[guid][:auras], %{{1, 1} => aura})
    end)

    guid
  end

  defp kill(zone, guid), do: Instance.death_admin(zone, guid, :kill)
  defp kinetic_energy(zone, guid), do: zone_state(zone).player_info[guid].vitals[@kinetic_energy]
  defp health(zone, guid), do: player(zone, guid).health

  defp dead?(zone, guid) do
    {:ok, status} = Instance.death_admin(zone, guid, :status)
    status.dead?
  end

  test "a player holding no DelayDeath dies of a fatal hit", %{zone: zone} do
    guid = enter_player(zone, 4, health: 1_000)

    kill(zone, guid)
    assert dead?(zone, guid)
  end

  test "a mode 0 DelayDeath saves its holder, who lives on after the hold", %{zone: zone} do
    guid = holder(zone, 1, 0, @hold)
    Instance.change_vital(zone, guid, @kinetic_energy, 500)

    kill(zone, guid)
    assert health(zone, guid) == 1
    # A Warrior who does not die keeps its Kinetic Energy.
    assert kinetic_energy(zone, guid) == 500.0

    # Nothing kills it during the hold.
    kill(zone, guid)
    assert health(zone, guid) == 1

    Process.sleep(@hold + 300)
    refute dead?(zone, guid)
  end

  test "a mode 2 DelayDeath holds its holder and then it dies", %{zone: zone} do
    guid = holder(zone, 2, 2, @hold)
    Instance.change_vital(zone, guid, @kinetic_energy, 500)

    kill(zone, guid)
    assert health(zone, guid) == 1
    refute dead?(zone, guid)
    assert kinetic_energy(zone, guid) == 500.0

    eventually(fn -> dead?(zone, guid) end, @hold + 2_000, "the mode 2 holder never died")
    assert kinetic_energy(zone, guid) == 0.0
  end

  test "a mode 2 DelayDeath with no hold does not keep its holder alive", %{zone: zone} do
    guid = holder(zone, 3, 2, 0)

    kill(zone, guid)
    assert dead?(zone, guid)
  end
end
