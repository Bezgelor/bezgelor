defmodule BezgelorPortalWeb.Admin.InstancesLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.Authorization
  alias BezgelorWorld.{Instances, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A world with no creature spawns.
  @world_id 59_999

  @moduletag permissions: [
               "server.view_logs",
               "server.kick_players",
               "instances.close",
               "characters.teleport"
             ]

  setup do
    {:ok, pid} =
      InstanceSupervisor.start_instance(@world_id, 1, %{id: @world_id, name: "Portal Test Zone"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world_id, 1)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    # Starting the process returns before its spawn continuation finishes. The portal
    # omits busy zones, so confirm this fixture is ready before mounting the page.
    assert %{zone_id: @world_id, instance_id: 1} = Instance.info(pid)
    :ok
  end

  test "lists running zone instances with their counts", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/instances")

    assert html =~ "Zone Instances"
    assert html =~ "Portal Test Zone"
    assert html =~ "No instanced maps running"
  end

  test "shows an instance's players and kicks one", %{conn: conn} do
    account_id = System.unique_integer([:positive])
    :ok = WorldManager.register_session(account_id, account_id, "ZoneWalker", self())
    :ok = WorldManager.update_session_zone(account_id, @world_id, 1)
    on_exit(fn -> WorldManager.unregister_session(account_id) end)

    {:ok, view, _html} = live(conn, ~p"/admin/instances")

    html =
      view
      |> element("button[phx-value-zone='#{@world_id}']", "Players")
      |> render_click()

    assert html =~ "ZoneWalker"

    view |> element("button[phx-value-account='#{account_id}']", "Kick") |> render_click()
    assert_receive {:disconnect, "Kicked by administrator"}
  end

  test "instanced maps: kind, owner, reset (audited)", %{conn: conn, admin: admin} do
    cid = System.unique_integer([:positive])

    {:ok, %{key: {3404, id}}} =
      Instances.Manager.call(
        {:resolve, %{character_id: cid, group_id: nil, world_id: 3404, kind: :expedition, difficulty: 0, max_players: 5, lockout: :none}}
      )

    {:ok, view, html} = live(conn, ~p"/admin/instances")
    assert has_element?(view, "#map-3404-#{id}")
    assert html =~ "Evil from the Ether"
    assert html =~ "expedition"
    assert html =~ "##{cid}"

    view |> element("#map-3404-#{id} button", "Reset") |> render_click()
    assert render(view) =~ "Instance 3404/#{id} reset"
    refute Enum.any?(Instances.list(), &(&1.key == {3404, id}))
    assert "instance.reset" in Enum.map(Authorization.list_audit_log(admin_id: admin.id), & &1.action)
  end

  test "teleport player into instance: an offline character is refused", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/instances")

    html =
      view
      |> form("#teleport-into-instance", %{character_id: "999999", world_id: "3404", difficulty: "0"})
      |> render_submit()

    assert html =~ "Teleport failed: :offline"

    html =
      view
      |> form("#teleport-into-instance", %{character_id: "999999", world_id: "426", difficulty: "0"})
      |> render_submit()

    assert html =~ "Teleport failed: :not_instanced"
  end

  @tag permissions: ["server.view_logs"]
  test "without the permissions there are no reset or teleport controls", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/instances")
    refute has_element?(view, "#teleport-into-instance")
  end

  # The page opens with server.view_logs alone; kicking needs server.kick_players, as on the Server page.
  @tag permissions: ["server.view_logs"]
  test "without server.kick_players there is no Kick button, and a kick pushed by hand is refused",
       %{conn: conn, admin: admin} do
    account_id = System.unique_integer([:positive])
    :ok = WorldManager.register_session(account_id, account_id, "ZoneWalker", self())
    :ok = WorldManager.update_session_zone(account_id, @world_id, 1)
    on_exit(fn -> WorldManager.unregister_session(account_id) end)

    {:ok, view, _html} = live(conn, ~p"/admin/instances")

    html =
      view
      |> element("button[phx-value-zone='#{@world_id}']", "Players")
      |> render_click()

    assert html =~ "ZoneWalker"

    html = render_hook(view, "kick", %{"account" => "#{account_id}"})

    assert html =~ "You don&#39;t have the server.kick_players permission"
    refute_receive {:disconnect, _}, 200
    audited = Enum.map(Authorization.list_audit_log(admin_id: admin.id), & &1.action)
    refute "server.kick_player" in audited
    refute has_element?(view, "button[phx-value-account='#{account_id}']")
  end
end
