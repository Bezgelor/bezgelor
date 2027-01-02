defmodule BezgelorPortalWeb.Admin.CharacterLoreTest do
  @moduledoc """
  The lore, zone completion and tutorials tabs of the admin character page:
  what they show, what an admin can change, that every change is audited and
  stored, and that the player's own page shows them read-only.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false

  alias BezgelorDb.{Accounts, Authorization, Characters, Lore, Realms}
  alias BezgelorWorld.Progress

  @moduletag permissions: ["characters.view", "characters.modify_lore"]

  defp character(owner \\ nil) do
    owner_id =
      owner ||
        elem(Accounts.create_account("owner#{System.unique_integer([:positive])}@test.local", "password"), 1).id

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "Portal", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(owner_id, %{
        realm_id: realm.id,
        name: "Lore#{System.unique_integer([:positive])}",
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

  defp audit_actions(admin), do: Authorization.list_audit_log(admin_id: admin.id) |> Enum.map(& &1.action)

  describe "datacubes and journals" do
    test "search finds a datacube by title, grant stores it and is audited", %{conn: conn, admin: admin} do
      character = character()
      {view, html} = open(conn, character, "Lore")
      assert html =~ "Offline"

      html = view |> form("#datacube-search", %{"query" => "Primal Disruptor"}) |> render_change()
      assert html =~ "datacube-datacube-5"
      assert html =~ "Not found"

      assert view |> element("#datacube-datacube-5 button", "Grant") |> render_click() =~ "Granted"
      assert [%{kind: 0, datacube_id: 5, progress: 0x7FFF_FFFF}] = Lore.list_datacubes(character.id)
      assert "character.datacube_grant" in audit_actions(admin)

      assert has_element?(view, "#lore-datacubes", "1")
    end

    test "a tale needs its parts; granting gives them all", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Lore")

      view |> form("#datacube-search", %{"query" => "Adventure Awaits"}) |> render_change()
      assert has_element?(view, "#datacube-datacube-828")
      view |> element("#datacube-datacube-828 button", "Grant") |> render_click()

      assert [%{datacube_id: 828, progress: 3}] = Lore.list_datacubes(character.id)
      assert has_element?(view, "#lore-tales", "1")
      assert has_element?(view, "#datacube-datacube-828", "2/2")
    end

    test "a journal volume is granted as a volume", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Lore")

      view |> form("#datacube-search", %{"query" => "Deployment Orders"}) |> render_change()
      assert has_element?(view, "#datacube-volume-39")
      view |> element("#datacube-volume-39 button", "Grant") |> render_click()
      assert [%{kind: 2, datacube_id: 39, progress: 1}] = Lore.list_datacubes(character.id)
    end

    test "revoke removes it and is audited", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Lore")
      view |> form("#datacube-search", %{"query" => "Primal Disruptor"}) |> render_change()
      view |> element("#datacube-datacube-5 button", "Grant") |> render_click()

      assert view |> element("#datacube-datacube-5 button", "Revoke") |> render_click() =~ "Revoked"
      assert Lore.list_datacubes(character.id) == []
      assert "character.datacube_revoke" in audit_actions(admin)
    end

    test "a character's own datacubes are listed without searching", %{conn: conn} do
      character = character()
      :ok = Progress.command(character.id, {:grant_datacube, :datacube, 5})

      {_view, html} = open(conn, character, "Lore")
      assert html =~ "datacube-datacube-5"
      assert html =~ "Complete"
    end
  end

  describe "the Galactic Archive" do
    test "unlock an entry, see it, forget the article", %{conn: conn, admin: admin} do
      character = character()
      {view, _} = open(conn, character, "Lore")

      view |> form("#article-search", %{"query" => "Skeech"}) |> render_change()
      assert has_element?(view, "#article-2")
      assert has_element?(view, "#entry-3", "locked")

      assert view |> element("#entry-3 button", "Unlock") |> render_click() =~ "Entry unlocked"
      assert [%{article_id: 2, unlocked_flags: flags}] = Lore.list_archive(character.id)
      assert Bitwise.band(flags, 1) == 1
      assert has_element?(view, "#lore-entries", "1")
      assert has_element?(view, "#entry-3", "unlocked")
      assert "character.archive_unlock" in audit_actions(admin)

      view |> form("#article-search", %{"query" => "Skeech"}) |> render_change()
      assert view |> element("#article-2 button", "Forget article") |> render_click() =~ "Article forgotten"
      assert Lore.list_archive(character.id) == []
      assert "character.archive_revoke" in audit_actions(admin)
    end

    test "finishing an article grants its title", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Lore")
      view |> form("#article-search", %{"query" => "Skeech"}) |> render_change()

      for entry <- [3, 4, 5] do
        view |> element("#entry-#{entry} button", "Unlock") |> render_click()
      end

      # article 2 rewards title 47
      assert {:ok, state} = Progress.state(character.id)
      assert BezgelorWorld.Progress.Titles.owned?(state.titles, 47)
    end
  end

  describe "zone completion" do
    test "lists the zones of the character's faction with their goals", %{conn: conn} do
      character = character()
      {_view, html} = open(conn, character, "Zones")

      assert html =~ "Northern Wilds"
      assert html =~ "zone-1-1"
      # the Exile character does not see the Dominion's Crimson Isle row
      refute html =~ "zone-12-2"
      assert html =~ "0/5"
    end

    test "datacubes and the map count towards a zone; reveal and hide are audited", %{conn: conn, admin: admin} do
      character = character()
      :ok = Progress.command(character.id, {:grant_datacube, :datacube, 5})

      {view, _} = open(conn, character, "Zones")
      assert has_element?(view, "#zone-1-1", "1/5")

      assert view |> element("#zone-1-1 button", "Reveal") |> render_click() =~ "Zone map revealed"
      assert Lore.list_hex_groups(character.id)[1] != nil
      assert has_element?(view, "#zone-1-1", "100%")
      assert "character.map_reveal" in audit_actions(admin)

      assert view |> element("#zone-1-1 button", "Hide") |> render_click() =~ "Zone map hidden"
      assert Lore.list_hex_groups(character.id) == %{}
      assert "character.map_hide" in audit_actions(admin)
    end
  end

  describe "challenges in the zone completion" do
    test "a completed challenge counts towards its zone, one only unlocked or failed does not", %{
      conn: conn
    } do
      character = character()

      {:ok, _} =
        BezgelorDb.Challenges.upsert(character.id, 105, %{completion_count: 4, best_tier: 1})

      {:ok, _} = BezgelorDb.Challenges.upsert(character.id, 103, %{failure_count: 2})

      {view, html} = open(conn, character, "Zones")
      assert has_element?(view, "#zone-1-1", "1/3")
      refute html =~ "not tracked yet"
    end
  end

  describe "tutorials" do
    test "send a zone tutorial, see it sent, reset it", %{conn: conn, admin: admin} do
      character = character()
      {view, html} = open(conn, character, "Tutorials")
      assert html =~ "None sent yet"
      assert has_element?(view, "#tutorial-unsent-332")

      assert view |> element("#tutorial-unsent-332 button", "Send") |> render_click() =~ "Tutorial sent"
      assert Lore.list_tutorials(character.id) == [332]
      assert has_element?(view, "#tutorial-sent-332")
      refute has_element?(view, "#tutorial-unsent-332")
      assert has_element?(view, "#tutorials-sent-count", "1")
      assert "character.tutorial_send" in audit_actions(admin)

      assert view |> element("#tutorial-sent-332 button", "Forget") |> render_click() =~ "Tutorial forgotten"
      assert Lore.list_tutorials(character.id) == []
      assert "character.tutorial_reset" in audit_actions(admin)
    end

    test "reset all", %{conn: conn} do
      character = character()
      :ok = Progress.command(character.id, {:send_tutorial, 332})
      :ok = Progress.command(character.id, {:send_tutorial, 233})

      {view, _} = open(conn, character, "Tutorials")
      assert view |> element("button", "Reset all") |> render_click() =~ "Sent tutorials forgotten"
      assert Lore.list_tutorials(character.id) == []
    end

    test "the other faction's welcome tutorials are not offered", %{conn: conn} do
      character = character()
      {view, _} = open(conn, character, "Tutorials")
      # 302 Welcome to Blighthaven (Dominion), 303 (Exile)
      refute has_element?(view, "#tutorial-unsent-302")
      assert has_element?(view, "#tutorial-unsent-303")
    end
  end

  describe "permissions" do
    @tag permissions: ["characters.view"]
    test "without characters.modify_lore the tabs are read only", %{conn: conn, admin: admin} do
      character = character()
      {view, html} = open(conn, character, "Lore")
      assert html =~ "Read only"

      view |> form("#datacube-search", %{"query" => "Primal Disruptor"}) |> render_change()
      refute has_element?(view, "#datacube-datacube-5 button", "Grant")
      assert audit_actions(admin) == []
    end
  end

  describe "the player's own page" do
    test "shows lore and zones read-only", %{conn: conn, admin: admin} do
      mine = character(admin.id)
      :ok = Progress.command(mine.id, {:grant_datacube, :datacube, 5})

      {:ok, view, _html} = live(conn, ~p"/characters/#{mine.id}")

      html = view |> element(".tab", "Lore") |> render_click()
      assert html =~ "datacube-datacube-5"
      refute html =~ "Grant"
      refute html =~ "Read only"

      html = view |> element(".tab", "Zones") |> render_click()
      assert html =~ "Northern Wilds"
      refute has_element?(view, "#zone-1-1 button")
    end
  end
end
