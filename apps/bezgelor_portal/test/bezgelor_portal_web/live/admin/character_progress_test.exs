defmodule BezgelorPortalWeb.Admin.CharacterProgressTest do
  @moduledoc """
  The achievements, titles and reputation tabs of the admin character page:
  what they show, what an admin can change, that every change is audited, and
  that an online character's client is told.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false

  alias BezgelorDb.{Accounts, Achievements, Authorization, Characters, Realms, Reputations, Titles}
  alias BezgelorWorld.Progress

  @all_permissions [
    "characters.view",
    "collections.grant_achievements",
    "collections.grant_titles",
    "characters.modify_reputation"
  ]

  @moduletag permissions: @all_permissions

  # An Exile Warrior owned by a throwaway account.
  defp character do
    {:ok, owner} = Accounts.create_account("owner#{System.unique_integer([:positive])}@test.local", "password")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(owner.id, %{
        realm_id: realm.id,
        name: "Prog#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647
      })

    character
  end

  defp open(conn, character, tab) do
    {:ok, view, _html} = live(conn, ~p"/admin/characters/#{character.id}")
    html = view |> element("button[role=tab]", tab) |> render_click()
    {view, html}
  end

  defp audit_actions(admin) do
    Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action)
  end

  describe "achievements" do
    test "shows the totals and finds achievements by name", %{conn: conn} do
      character = character()
      {view, html} = open(conn, character, "Achievements")

      assert html =~ "Completed"
      assert html =~ "Offline"

      html = view |> form("#achievement-search", %{"query" => "Level Up"}) |> render_change()
      assert html =~ "achievement-4238"
      assert html =~ "Not started"
    end

    test "grant completes it with its points and title, and is audited", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Achievements")
      view |> form("#achievement-search", %{"query" => "4238"}) |> render_change()

      html = view |> element("#achievement-4238 button", "Grant") |> render_click()
      assert html =~ "Achievement granted"

      assert %{date_completed: %DateTime{}} = Achievements.get(character.id, 4238)
      # "Level Up" at level 10 (Exile) gives title 165
      assert [%{title_id: 165, revoked: false}] = Titles.list(character.id)
      assert "character.achievement_grant" in audit_actions(admin)

      # points: 4238 is a 10 point achievement
      assert has_element?(view, "#ach-points", "10")
      assert has_element?(view, "#ach-completed", "1")

      # the realm-first board names this character
      assert has_element?(view, "#realm-firsts", character.name)
    end

    test "revoke removes it and is audited", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Achievements")
      view |> form("#achievement-search", %{"query" => "4238"}) |> render_change()
      view |> element("#achievement-4238 button", "Grant") |> render_click()

      html = view |> element("#achievement-4238 button", "Revoke") |> render_click()
      assert html =~ "Achievement revoked"
      assert Achievements.get(character.id, 4238) == nil
      assert "character.achievement_revoke" in audit_actions(admin)
    end

    test "a guild or not-yet-driven achievement says so", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Achievements")
      # 2970 Guild: The Quest for Greatness
      html = view |> form("#achievement-search", %{"query" => "2970"}) |> render_change()
      assert html =~ "Guild achievement"
    end
  end

  describe "titles" do
    test "grant, set active and revoke, each audited", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Titles")

      view |> form("#title-search", %{"query" => "71"}) |> render_change()
      assert view |> element("#title-71 button", "Grant") |> render_click() =~ "Title granted"
      assert [%{title_id: 71}] = Titles.list(character.id)
      assert has_element?(view, "#titles-owned", "1")

      assert view |> element("#title-71 button", "Set active") |> render_click() =~ "Active title set"
      assert Titles.active(character.id) == 71
      assert has_element?(view, "#active-title", "71")

      assert view |> element("#title-71 button", "Revoke") |> render_click() =~ "Title revoked"
      assert [%{title_id: 71, revoked: true}] = Titles.list(character.id)
      assert Titles.active(character.id) == 0

      actions = audit_actions(admin)
      assert "character.title_grant" in actions
      assert "character.title_set" in actions
      assert "character.title_revoke" in actions
    end

    test "an unowned title cannot be made active", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Titles")
      # no button is offered for it: the engine would refuse anyway
      view |> form("#title-search", %{"query" => "72"}) |> render_change()
      refute has_element?(view, "#title-72 button", "Set active")
      assert {:error, :not_owned} = Progress.command(character.id, {:set_active_title, 72})
    end
  end

  describe "reputation" do
    test "add, set and reset, each audited, with the standing shown", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Reputation")

      html = view |> form("#reputation-search", %{"query" => "Algoroc"}) |> render_change()
      assert html =~ "The Algoroc Accord"

      change = fn mode, amount ->
        view
        |> form("#reputation-260 form", %{"amount" => amount})
        |> render_submit(%{"mode" => mode})
      end

      assert change.("add", "2500") =~ "Reputation changed"
      assert Reputations.amounts(character.id) == %{260 => 2500.0}

      html = view |> form("#reputation-search", %{"query" => ""}) |> render_change()
      assert html =~ "Liked"

      assert change.("set", "100") =~ "Reputation changed"
      assert Reputations.amounts(character.id) == %{260 => 100.0}

      view |> form("#reputation-search", %{"query" => "Algoroc"}) |> render_change()
      assert change.("reset", "") =~ "Reputation changed"
      assert Reputations.amounts(character.id) == %{}

      actions = audit_actions(admin)
      assert "character.reputation_add" in actions
      assert "character.reputation_set" in actions
      assert "character.reputation_reset" in actions
    end

    test "above 32,000: an admin can set it, it is shown with a full bar, and nothing adds to it",
         %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Reputation")
      view |> form("#reputation-search", %{"query" => "Algoroc"}) |> render_change()

      change = fn mode, amount ->
        view
        |> form("#reputation-260 form", %{"amount" => amount})
        |> render_submit(%{"mode" => mode})
      end

      html = change.("set", "35529")
      assert html =~ "Reputation changed"
      assert html =~ "35529 (32000 to 32000)"
      assert view |> element("#reputation-260 progress") |> render() =~ ~s(value="100")

      assert change.("add", "100") =~ "Refused: reputation is only gained up to 32000 (Beloved); use Set for more"
      assert Reputations.amounts(character.id) == %{260 => 35_529.0}
    end

    test "factions the client does not track are refused", %{conn: conn} do
      character = character()
      assert {:error, _} = Progress.command(character.id, {:add_reputation, 1135, 100})
      _ = conn
    end
  end

  describe "permissions" do
    @tag permissions: ["characters.view"]
    test "without the permissions the tabs are read only", %{conn: conn, admin: admin} do
      character = character()
      {view, html} = open(conn, character, "Achievements")
      assert html =~ "Read only"

      view |> form("#achievement-search", %{"query" => "4238"}) |> render_change()
      refute has_element?(view, "#achievement-4238 button", "Grant")

      assert audit_actions(admin) == []
    end
  end

  describe "the player's own page" do
    test "shows achievements, titles and reputation read-only", %{conn: conn, admin: admin} do
      realm = List.first(Realms.list_realms()) || elem(Realms.create_realm(%{name: "P", address: "127.0.0.1", port: 24000, type: :pve}), 1)

      {:ok, mine} =
        Characters.create_character(admin.id, %{
          realm_id: realm.id,
          name: "Own#{System.unique_integer([:positive])}",
          sex: 0,
          race: 1,
          class: 1,
          level: 3,
          faction_id: 167,
          world_id: 426,
          world_zone_id: 647
        })

      :ok = Progress.command(mine.id, {:grant_achievement, 4238})
      :ok = Progress.command(mine.id, {:add_reputation, 260, 2500})

      {:ok, view, _html} = live(conn, ~p"/characters/#{mine.id}")

      html = view |> element("button[role=tab], .tab", "Achievements") |> render_click()
      assert html =~ "achievement-table"
      refute html =~ "Grant"
      refute html =~ "Read only"

      view |> form("#achievement-search", %{"query" => "4238"}) |> render_change()
      assert has_element?(view, "#achievement-4238", "Complete")
      refute has_element?(view, "#achievement-4238 button")

      view |> element(".tab", "Titles") |> render_click()
      assert has_element?(view, "#title-165")
      refute has_element?(view, "#title-165 button")

      html = view |> element(".tab", "Reputation") |> render_click()
      assert html =~ "The Algoroc Accord"
      assert html =~ "Liked"
      refute html =~ "Reset"
    end
  end

  describe "an online character" do
    test "its client is told at once", %{conn: conn} do
      character = character()
      # The tracker's "connection" is this process.
      {:ok, _} = Progress.start_tracker(self(), character)
      on_exit(fn -> Progress.stop(character.id) end)

      {view, html} = open(conn, character, "Achievements")
      assert html =~ "Online"

      view |> form("#achievement-search", %{"query" => "4238"}) |> render_change()
      view |> element("#achievement-4238 button", "Grant") |> render_click()

      assert_receive {:"$gen_cast", {:send_packet, :server_achievement_update, _}}, 1_000
      assert_receive {:"$gen_cast", {:send_packet, :server_title_update, _}}, 1_000
    end
  end
end
