defmodule BezgelorPortalWeb.Admin.BotsLiveTest do
  @moduledoc "Admin, Player Bots: the switch, the bots in the world and the tokens. What happens to the bots is tested in bezgelor_bots."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["bots.manage"]

  import Ecto.Query

  alias BezgelorDb.{Accounts, BotTokens, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  defp actions, do: Repo.all(from(l in AdminAuditLog, select: l.action))

  # A body as the manager knows it: what the page shows, without a world.
  defp bot_online(id, owner) do
    pid = spawn(fn -> Process.sleep(:infinity) end)
    on_exit(fn -> Process.exit(pid, :kill) end)

    bot = %{
      pid: pid,
      name: "Brenis Ashford",
      owner: owner,
      token: 1,
      tier: "hot",
      near: true,
      world: 426,
      level: 7,
      doing: "fighting",
      note: "hunts a Yeti Snowstalker",
      memory: 3 * 1_048_576,
      online_s: 120
    }

    :sys.replace_state(BezgelorBots.Manager, &put_in(&1.online[id], bot))
  end

  test "a server without bots says so, and the switch does nothing", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/bots")
    assert html =~ "This server runs without bots"
    refute has_element?(view, "#switch-off")
    assert render_hook(view, "switch", %{"to" => "off"}) =~ "runs without bots"
    assert actions() == []
  end

  describe "on a server with bots" do
    setup do
      for child <- BezgelorBots.Application.core(), do: start_supervised!(child)
      :ok
    end

    test "who is in the world, and for whom", %{conn: conn, admin: admin} do
      bot_online(77, admin.id)
      {:ok, _view, html} = live(conn, ~p"/admin/bots")
      assert html =~ "Brenis Ashford"
      assert html =~ "/admin/users/#{admin.id}"
      assert html =~ "1 of 600 bots, of 1 owner;"
      assert html =~ "fighting"
      assert html =~ "hunts a Yeti Snowstalker"
    end

    test "where the bots are and how far they have come", %{conn: conn, admin: admin} do
      for id <- 77..79, do: bot_online(id, admin.id)
      :sys.replace_state(BezgelorBots.Manager, &put_in(&1.online[79].level, 50))
      {:ok, view, _html} = live(conn, ~p"/admin/bots")
      levels = view |> element("#bots-by-level") |> render()
      assert levels =~ "Level 1 to 9"
      assert levels =~ "Level 50"
      assert view |> element("#bots-by-world") |> render() =~ BezgelorPortal.GameData.world_name(426)
    end

    test "the programs, the samples and the refusals", %{conn: conn, admin: admin} do
      bot_online(77, admin.id)
      since = DateTime.utc_now(:second)
      Registry.register(BezgelorBots.Sessions, {:token, 1}, %{owner: admin.id, token: 1, client: "hunter/1", since: since})
      for _ <- 1..4, do: :telemetry.execute([:bezgelor, :bot, :asked], %{count: 1}, %{})
      :telemetry.execute([:bezgelor, :bot, :refused], %{count: 1}, %{intent: "cast", reason: :too_far})
      :ok = BezgelorBots.Meter.sample()

      {:ok, view, _} = live(conn, ~p"/admin/bots")
      assert has_element?(view, "#programs td", "hunter/1")
      refute has_element?(view, "#programs td", "42 ms")
      Registry.register(BezgelorBots.Sessions, :talk, %{per_s: 3.5, errors: 2, latency_ms: 42})
      send(view.pid, :refresh)
      for cell <- ["3.5", "42 ms"], do: assert(has_element?(view, "#programs td", cell))
      assert view |> element("#chart-asked title") |> render() =~ ": 4"
      assert view |> element("#chart-memory title") |> render() =~ "3.0 MB"
      assert has_element?(view, "#refusals", "too_far")
      assert view |> form("#span", span: "day") |> render_change() =~ "chart-online"
    end

    test "switching off and on again", %{conn: conn} do
      {:ok, view, _} = live(conn, ~p"/admin/bots")
      assert view |> element("#switch-off") |> render_click() =~ "Bots are switched off"
      assert BezgelorBots.status().on == false
      view |> element("#switch-on") |> render_click()
      assert BezgelorBots.status().on
      assert Enum.sort(actions()) == ["bots.switch_off", "bots.switch_on"]
    end
  end

  test "staff revoke any token, and it is logged", %{conn: conn} do
    {:ok, owner} =
      Accounts.create_account("owner#{System.unique_integer([:positive])}@test.local", "password")

    {:ok, row, token} = BotTokens.issue(owner.id, BezgelorCore.Realm.id(), "their hunter")
    {:ok, view, html} = live(conn, ~p"/admin/bots")
    assert html =~ "their hunter"
    view |> element("#tokens button[phx-value-id='#{row.id}']") |> render_click()
    assert :error = BotTokens.verify(token, BezgelorCore.Realm.id())
    assert actions() == ["bots.revoke_token"]
  end

  @tag permissions: ["server.view_logs"]
  test "not without the permission", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(conn, ~p"/admin/bots")
  end
end
