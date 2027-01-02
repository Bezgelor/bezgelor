defmodule BezgelorPortalWeb.Admin.ServerLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["server.view_logs", "events.broadcast_message", "server.kick_players"]

  alias BezgelorDb.Authorization
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.WorldManager

  # A fake online player whose "connection" is the test process.
  defp online_player(name, zone_id \\ 426) do
    account_id = System.unique_integer([:positive])
    character_id = System.unique_integer([:positive])
    :ok = WorldManager.register_session(account_id, character_id, name, self())
    :ok = WorldManager.update_session_zone(account_id, zone_id, 1)
    on_exit(fn -> WorldManager.unregister_session(account_id) end)
    account_id
  end

  defp decode_broadcast(payload) do
    reader = PacketReader.new(payload)
    {:ok, tier, reader} = PacketReader.read_bits(reader, 2)
    {:ok, message, _reader} = PacketReader.read_wide_string(reader)
    {tier, message}
  end

  test "status tab shows the real server state", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/server")

    assert html =~ "Server Operations"
    assert html =~ "Connected Players"
    assert html =~ "Zone Instances"
    refute html =~ "Maintenance Mode"
    refute html =~ "Message of the Day"
  end

  test "a broadcast reaches every online player as one encoded ServerRealmBroadcast and is audited",
       %{conn: conn, admin: admin} do
    online_player("Broadcastee")
    {:ok, view, _html} = live(conn, ~p"/admin/server")

    view |> element("button", "Broadcast") |> render_click()

    html =
      view
      |> form("#broadcast-form", %{"message" => "Restart in 5", "target" => "all", "tier" => "high"})
      |> render_submit()

    assert html =~ "Broadcast sent to"
    assert_receive {:send_packet, :server_realm_broadcast, payload}
    assert decode_broadcast(payload) == {0, "Restart in 5"}

    assert [%{action: "server.broadcast", details: details}] =
             Authorization.list_audit_log(admin_id: admin.id)

    assert details["message"] == "Restart in 5"
  end

  test "a zone broadcast only reaches that zone", %{conn: conn} do
    online_player("InZone", 426)

    # Another zone's player, whose connection reports what it gets.
    test_pid = self()

    other =
      spawn_link(fn ->
        receive do
          msg -> send(test_pid, {:other_zone_got, msg})
        end
      end)

    other_account = System.unique_integer([:positive])
    :ok = WorldManager.register_session(other_account, other_account, "Elsewhere", other)
    :ok = WorldManager.update_session_zone(other_account, 870, 1)
    on_exit(fn -> WorldManager.unregister_session(other_account) end)

    {:ok, view, _html} = live(conn, ~p"/admin/server")
    view |> element("button", "Broadcast") |> render_click()

    view
    |> form("#broadcast-form", %{"message" => "Zone only", "target" => "426", "tier" => "low"})
    |> render_submit()

    assert_receive {:send_packet, :server_realm_broadcast, payload}
    assert decode_broadcast(payload) == {2, "Zone only"}
    refute_receive {:other_zone_got, _}
  end

  describe "a planned restart (#1638)" do
    setup do
      on_exit(fn -> BezgelorWorld.RestartNotice.cancel() end)
    end

    # What the test process, as a player's connection, is told next.
    defp told do
      assert_receive {:"$gen_cast", {:send_packet, :server_realm_broadcast, payload}}
      decode_broadcast(payload)
    end

    test "is announced to everybody with the minutes given, and called off; both audited", %{
      conn: conn,
      admin: admin
    } do
      online_player("Forewarned")
      {:ok, view, _html} = live(conn, ~p"/admin/server")
      view |> element("button", "Broadcast") |> render_click()
      refute has_element?(view, "#restart-status")

      html = view |> form("#restart-form", %{"minutes" => "20"}) |> render_submit()
      assert html =~ ~r/Restart in 20 min announced: told \d+ connection/
      assert told() == {1, "The server restarts in 20 minutes."}
      assert view |> element("#restart-status") |> render() =~ "about 20 min left"

      view |> element("#cancel-restart") |> render_click()
      assert told() == {1, "The server restart is called off."}
      refute has_element?(view, "#restart-status")

      log = Authorization.list_audit_log(admin_id: admin.id)

      assert Enum.sort(Enum.map(log, & &1.action)) == [
               "server.announce_restart",
               "server.cancel_restart"
             ]

      assert Enum.find(log, &(&1.action == "server.announce_restart")).details["minutes"] == 20
    end

    test "keeps the minutes the operator typed while the countdown runs", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/server")
      view |> element("button", "Broadcast") |> render_click()
      assert has_element?(view, ~s(#restart-form input[value="15"]))

      # A new time is being typed while the countdown draws the card again.
      view |> form("#restart-form", %{"minutes" => "20"}) |> render_submit()
      view |> form("#restart-form", %{"minutes" => "45"}) |> render_change()
      {:ok, _} = BezgelorWorld.RestartNotice.announce(3)
      send(view.pid, :refresh)

      assert view |> element("#restart-status") |> render() =~ "about 3 min left"
      assert has_element?(view, ~s(#restart-form input[value="45"]))
    end

    test "says that a restart of the server process loses the countdown", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/server")

      assert view |> element("button", "Broadcast") |> render_click() =~
               "lost when the server process restarts"
    end

    test "needs a number of minutes", %{conn: conn, admin: admin} do
      online_player("Undisturbed")
      {:ok, view, _html} = live(conn, ~p"/admin/server")

      for minutes <- ["", "0", "soon", "100000"],
          do:
            assert(
              render_click(view, "announce_restart", %{"minutes" => minutes}) =~ "Enter 1 to"
            )

      refute_received {:"$gen_cast", {:send_packet, :server_realm_broadcast, _}}
      assert Authorization.list_audit_log(admin_id: admin.id) == []
    end

    @tag permissions: ["server.view_logs"]
    test "needs the permission to broadcast", %{conn: conn} do
      online_player("Unwarned")
      {:ok, view, _html} = live(conn, ~p"/admin/server")

      assert render_click(view, "announce_restart", %{"minutes" => "5"}) =~
               "events.broadcast_message"

      assert render_click(view, "cancel_restart", %{}) =~ "events.broadcast_message"
      refute_received {:"$gen_cast", {:send_packet, :server_realm_broadcast, _}}
    end
  end

  test "kicking a player disconnects its connection and is audited", %{conn: conn, admin: admin} do
    account_id = online_player("Kickee")
    {:ok, view, _html} = live(conn, ~p"/admin/server")
    view |> element("button", "Players") |> render_click()

    assert render(view) =~ "Kickee"

    view
    |> element("button[phx-value-id='#{account_id}']", "Kick")
    |> render_click()

    assert_receive {:disconnect, "Kicked by administrator"}
    assert [%{action: "server.kick_player"}] = Authorization.list_audit_log(admin_id: admin.id)
  end

  @tag permissions: ["server.view_logs"]
  test "the page alone does not kick or broadcast", %{conn: conn, admin: admin} do
    account_id = online_player("Stays")
    {:ok, view, _html} = live(conn, ~p"/admin/server")

    assert render_click(view, "kick_player", %{"id" => to_string(account_id)}) =~ "server.kick_players"
    assert render_click(view, "kick_all", %{}) =~ "server.kick_players"
    assert render_click(view, "send_broadcast", %{"message" => "Hello"}) =~ "events.broadcast_message"

    refute_received {:disconnect, _}
    refute_received {:send_packet, :server_realm_broadcast, _}
    assert Authorization.list_audit_log(admin_id: admin.id) == []
  end

  @tag permissions: []
  test "accounts without an admin permission are sent away", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/dashboard"}}} = live(conn, ~p"/admin/server")
  end
end
