defmodule BezgelorWorld.GmGodModeZoneTest do
  @moduledoc """
  `/c death god [on|off]` (`BezgelorWorld.GodMode`): a player in god mode keeps its health whatever hits it
  (here a lethal fall, which goes through the same `damage_player` as a swing or a scripted wipe), and a GM's own
  `/c death kill` still kills. Off, the same fall kills again.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.EntityId
  alias BezgelorWorld.Death.Commands
  alias BezgelorWorld.GodMode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  setup do
    previous = Application.get_env(:bezgelor_world, :fall_damage)
    Application.put_env(:bezgelor_world, :fall_damage, :on)

    world_id = 952_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "God"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)

      if previous,
        do: Application.put_env(:bezgelor_world, :fall_damage, previous),
        else: Application.delete_env(:bezgelor_world, :fall_damage)
    end)

    {:ok, zone: {world_id, 1}}
  end

  defp dead?(zone, guid) do
    {:ok, status} = Instance.death_admin(zone, guid, :status)
    status.dead?
  end

  test "in god mode a lethal fall leaves the health as it is; off, it kills", %{zone: zone} do
    guid = enter_player(zone, 1, health: 1_000)
    session = %{entity_guid: guid, character_name: "Tester"}
    max = player(zone, guid).max_health

    assert [on] = Commands.run(["god", "on"], session)
    assert on =~ "God mode on"
    assert GodMode.on?(guid)

    Instance.fall_landed(zone, guid, 60.0)
    assert player(zone, guid).health == max
    refute dead?(zone, guid)

    assert ["God mode off (GM)."] = Commands.run(["god", "off"], session)
    refute GodMode.on?(guid)

    Instance.fall_landed(zone, guid, 60.0)
    assert player(zone, guid).health == 0
    assert dead?(zone, guid)
  end

  test "god mode lasts over a world change, which gives the player's unit its other id" do
    cid = 7_000_000 + System.unique_integer([:positive])
    first = EntityId.player(cid)
    GodMode.set(first, true)
    second = EntityId.next_player(cid)
    assert second != first
    assert GodMode.on?(second)
    refute GodMode.on?(EntityId.player(cid + 1))

    # Switched off under the new id, it is off under both.
    GodMode.set(second, false)
    refute GodMode.on?(second)
    refute GodMode.on?(first)
  end

  test "`/c death god` alone toggles", %{zone: zone} do
    guid = enter_player(zone, 2, health: 1_000)
    session = %{entity_guid: guid, character_name: "Tester"}

    Commands.run(["god"], session)
    assert GodMode.on?(guid)
    Commands.run(["god"], session)
    refute GodMode.on?(guid)
  end

  test "`/c death kill` still kills a player in god mode", %{zone: zone} do
    guid = enter_player(zone, 3, health: 1_000)
    GodMode.set(guid, true)
    on_exit(fn -> GodMode.set(guid, false) end)

    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    assert dead?(zone, guid)
  end

  test "`/c death status` says when god mode is on", %{zone: zone} do
    guid = enter_player(zone, 4, health: 1_000)

    session = %{
      entity_guid: guid,
      character_name: "Tester",
      world_id: elem(zone, 0),
      instance_id: 1
    }

    on_exit(fn -> GodMode.set(guid, false) end)

    refute Enum.any?(Commands.run(["status"], session), &(&1 =~ "God mode"))
    GodMode.set(guid, true)
    assert Enum.any?(Commands.run(["status"], session), &(&1 =~ "God mode: on"))
    assert Enum.any?(Commands.run([], session), &(&1 =~ "God mode: on"))
  end

  test "logging out or disconnecting ends god mode; moving to another zone does not", %{
    zone: zone
  } do
    guid = enter_player(zone, 5, health: 1_000)
    on_exit(fn -> GodMode.set(guid, false) end)

    GodMode.set(guid, true)
    assert {:ok, _entity} = Instance.leave(zone, guid)
    assert GodMode.on?(guid), "a zone change must keep god mode"

    guid = enter_player(zone, 6, health: 1_000)
    on_exit(fn -> GodMode.set(guid, false) end)
    GodMode.set(guid, true)
    assert {:ok, _entity, _airborne} = Instance.leave_status(zone, guid)
    refute GodMode.on?(guid), "logout and disconnect end god mode"
  end

  test "GMs switching god mode at the same moment keep each change" do
    guids = Enum.map(1..200, fn i -> 953_000_000 + i end)
    on_exit(fn -> Enum.each(guids, &GodMode.set(&1, false)) end)

    guids
    |> Task.async_stream(&GodMode.set(&1, true), max_concurrency: 50, ordered: false)
    |> Stream.run()

    assert Enum.all?(guids, &GodMode.on?/1)

    guids
    |> Task.async_stream(&GodMode.set(&1, false), max_concurrency: 50, ordered: false)
    |> Stream.run()

    refute Enum.any?(guids, &GodMode.on?/1)
  end
end
