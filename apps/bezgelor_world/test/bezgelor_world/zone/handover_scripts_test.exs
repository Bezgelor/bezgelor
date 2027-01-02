defmodule BezgelorWorld.Zone.HandoverScriptsTest do
  @moduledoc """
  What the zone's scripts are told when a character is taken over by another connection
  (`BezgelorProtocol.EntryHandover`): a reload while the new one may still come, a logout when it does not.
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Listener do
    @moduledoc false
    use BezgelorWorld.Script, name: "Listener"

    @impl true
    def on_remove_from_map(%{type: :player} = player, %{args: %{test: test}}) do
      send(test, {:left, player.guid, player.same_instance?, player.logout?})
      :ok
    end

    def on_remove_from_map(_entity, _ctx), do: :ok
  end

  @at {1000.0, 10.0, 1000.0}

  setup do
    zone = start_zone(scripts: [{:map, :all, Listener, %{test: self()}}])
    old = connection()
    Process.unlink(old)
    guid = enter(zone, old, position: @at)
    %{zone: zone, old: old, guid: guid}
  end

  defp ends(connection) do
    down = Process.monitor(connection)
    Process.exit(connection, :kill)
    assert_receive {:DOWN, ^down, :process, ^connection, :killed}
  end

  test "the player comes back: a reload, and nothing more when the old connection ends", ctx do
    guid = ctx.guid
    assert {:ok, _, _} = Instance.leave_status(ctx.zone, guid, ctx.old, :handover)
    assert_receive {:left, ^guid, true, false}

    new = connection()
    enter(ctx.zone, new, position: @at)
    ends(ctx.old)
    Instance.info(ctx.zone)
    refute_receive {:left, _, _, _}, 200
    assert {:ok, _} = Instance.get_entity(ctx.zone, guid)

    # Their own logout later is one.
    assert {:ok, _, _} = Instance.leave_status(ctx.zone, guid, new)
    assert_receive {:left, ^guid, false, true}
    refute_receive {:left, _, _, _}, 200
  end

  test "the player does not come back: a logout, once the old connection has ended", ctx do
    guid = ctx.guid
    assert {:ok, _, _} = Instance.leave_status(ctx.zone, guid, ctx.old, :handover)
    assert_receive {:left, ^guid, true, false}
    refute_receive {:left, _, _, _}, 200

    ends(ctx.old)
    assert_receive {:left, ^guid, false, true}, 2_000
    refute_receive {:left, _, _, _}, 200
    assert script_errors(ctx.zone) == []
  end
end
