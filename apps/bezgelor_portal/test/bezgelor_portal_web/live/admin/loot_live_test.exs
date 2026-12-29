defmodule BezgelorPortalWeb.Admin.LootLiveTest do
  use BezgelorPortalWeb.AdminLiveCase, async: false

  @moduletag permissions: ["loot.view", "loot.manage"]

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.AdminAuditLog
  alias BezgelorWorld.Loot.{DropLog, Settings}

  # Famished Boreal Snowstalker (a yeti); Chipped Yeti Claw.
  @snowstalker 11_441
  @yeti_claw 7078

  setup do
    Settings.reset()
    DropLog.clear()

    # The sandbox rolls back the stored multipliers; only the cache needs clearing
    # (the database owner is gone by on_exit, so no writes there).
    on_exit(fn -> Settings.reset() end)

    :ok
  end

  test "the page renders each section", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/admin/loot")
    assert html =~ "Loot"
    assert html =~ "By creature"
    assert html =~ "By item"

    assert render_patch(view, ~p"/admin/loot?tab=simulator") =~ "Drop simulator"
    assert render_patch(view, ~p"/admin/loot?tab=drops") =~ "Nothing looted"
    assert render_patch(view, ~p"/admin/loot?tab=multipliers") =~ "Realm multipliers"
  end

  test "a creature's table: the yeti family and its junk", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/loot")

    html =
      view
      |> form("#creature-form", creature: %{creature_id: "#{@snowstalker}", level: "3", class_id: "1"})
      |> render_submit()

    assert html =~ "Famished Boreal Snowstalker"
    assert html =~ "yeti"
    assert html =~ "Chipped Yeti Claw"
    assert html =~ "standard"
    assert html =~ "soft kill"

    html = view |> form("#creature-form", creature: %{creature_id: "999999999", level: "3"}) |> render_submit()
    assert html =~ "No such creature"
  end

  test "an item's sources: Chipped Yeti Claw is yeti junk", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/loot")
    html = view |> form("#item-form", item: %{item_id: "#{@yeti_claw}"}) |> render_submit()
    assert view |> element("#item-sources") |> render() =~ "yeti"
    assert html =~ "Chipped Yeti Claw"
  end

  # "[RARE] Flood", with a list of its own that an Esper (3) can use nothing of; Life Jacket is in it.
  @flood 54_927

  test "a boss with a list of its own shows the list, and its items name it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/loot")
    [item | _] = BezgelorData.Loot.boss_items(@flood)

    submit = fn class -> view |> form("#creature-form", creature: %{creature_id: "#{@flood}", level: "50", class_id: class}) |> render_submit() end
    html = submit.("1")
    assert view |> element("#boss-list") |> render() =~ "own list"
    assert html =~ "else one piece at"
    submit.("3")
    refute has_element?(view, "#boss-list")

    view |> form("#item-form", item: %{item_id: "#{item.id}"}) |> render_submit()
    sources = view |> element("#item-sources") |> render()
    assert sources =~ "Own list of the boss"
    assert sources =~ "Flood"
    refute sources =~ "World-drop gear"
    refute sources =~ "Not in any loot table"
  end

  test "the drop simulator shows credits and rates", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/loot?tab=simulator")

    view
    |> form("#sim-form", sim: %{creature_id: "#{@snowstalker}", level: "10", kills: "200", class_id: "1"})
    |> render_submit()

    result = view |> element("#sim-result") |> render()
    assert result =~ "killed 200 times"
    assert result =~ "Credits: mean"
    assert result =~ "junk:"
    assert result =~ "of kills"
  end

  test "recent drops are listed", %{conn: conn} do
    DropLog.record(%{
      character_id: 1,
      character_name: "Looter",
      item_id: @yeti_claw,
      count: 1,
      quality: 2,
      credits: 0,
      creature_id: @snowstalker,
      zone_id: 426,
      how: :pickup
    })

    {:ok, _view, html} = live(conn, ~p"/admin/loot?tab=drops")
    assert html =~ "Looter"
    assert html =~ "Chipped Yeti Claw"
    assert html =~ "pickup"
  end

  test "setting a multiplier applies it and writes the audit log", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/loot?tab=multipliers")
    html = view |> form("#multiplier-gear", %{name: "gear", value: "2.5"}) |> render_submit()
    assert html =~ "Gear multiplier set to 2.5"
    assert Settings.multipliers().gear == 2.5
    assert Repo.exists?(from(l in AdminAuditLog, where: l.action == "loot.set_multiplier"))

    html = view |> form("#multiplier-junk", %{name: "junk", value: "lots"}) |> render_submit()
    assert html =~ "Enter a number from 0 to 10"
    assert Settings.multipliers().junk == 1.0
  end

  test "without loot.manage the multipliers are read-only", %{conn: conn} do
    viewer = admin_account(["loot.view"])
    conn = conn |> recycle() |> Phoenix.ConnTest.init_test_session(%{current_account_id: viewer.id})
    {:ok, view, html} = live(conn, ~p"/admin/loot?tab=multipliers")

    assert html =~ "You need the loot.manage permission"
    refute has_element?(view, "#multiplier-gear")

    render_hook(view, "set_multiplier", %{"name" => "gear", "value" => "3"})
    assert Settings.multipliers().gear == 1.0
    refute Repo.exists?(from(l in AdminAuditLog, where: l.action == "loot.set_multiplier"))
  end

  test "without loot.view the page says so", %{conn: conn} do
    other = admin_account(["server.view_logs"])
    conn = conn |> recycle() |> Phoenix.ConnTest.init_test_session(%{current_account_id: other.id})
    assert {:error, {:redirect, %{to: "/admin", flash: %{"error" => message}}}} =
             live(conn, ~p"/admin/loot")

    assert message =~ "loot.view"
  end
end
