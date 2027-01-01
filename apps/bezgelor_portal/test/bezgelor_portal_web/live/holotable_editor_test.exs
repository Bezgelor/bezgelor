defmodule BezgelorPortalWeb.HolotableEditorTest do
  @moduledoc """
  Writing a change file on a Holotable page (docs/design/holotable.md): each kind
  of change, undo, the draft the browser keeps, download and load, heights, what
  a hidden layer records, and that a stranger's words stay words. Needs the
  client tables.
  """
  use BezgelorPortalWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias BezgelorData.{Holotable, InstanceMaps, Instances}
  alias BezgelorDb.Accounts
  alias BezgelorPortal.Holotable.Video

  @moduletag :database

  @totem 32_664
  @island 20
  # Beside Stew-Shaman Tugga, whose height is -978.86.
  @near {515.0, -372.0}
  @tugga "spawn:sk-tugga"
  @tugga_button "button[phx-value-key='spawn:sk-tugga']"

  setup %{conn: conn} = tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)

    {:ok, account} =
      Accounts.create_account(
        "edit#{System.unique_integer([:positive])}@test.local",
        "holotable pass"
      )

    conn = Phoenix.ConnTest.init_test_session(conn, %{current_account_id: account.id})
    {:ok, view, _html} = live(conn, "/holotable/skullcano")
    %{view: view, conn: conn, base: Instances.get("skullcano")}
  end

  defp know(view, seen, note, height \\ ""),
    do:
      view
      |> element("#ht-evidence")
      |> render_change(%{"seen" => seen, "note" => note, "height" => height})

  defp start_adding(view, mode) do
    view |> element("#ht-add button[phx-value-mode='#{mode}']") |> render_click()
  end

  defp pick(view, id) do
    view |> element("#ht-search") |> render_change(%{"q" => to_string(id)})
    view |> element("#ht-results button[phx-value-id='#{id}']") |> render_click()
  end

  # A click on the island's map at a world position.
  defp click_map(view, point \\ @near, level \\ @island) do
    level = Enum.find(InstanceMaps.levels(1263), &(&1.id == level))
    {u, v} = InstanceMaps.to_image(level, point)
    view |> element("#ht-map") |> render_hook("place", %{"u" => u, "v" => v})
  end

  defp add_totem(view, point \\ @near) do
    start_adding(view, "spawn")
    pick(view, @totem)
    click_map(view, point)
  end

  defp downloaded(view) do
    view |> element("#ht-download") |> render_click()

    assert_push_event(view, "download", %{
      content: content,
      filename: name,
      content_type: "application/json"
    })

    assert name =~ ~r/\A\d{4}-\d\d-\d\d-[0-9a-f]{8}\.json\z/
    {content, Jason.decode!(content)}
  end

  defp changes(view), do: view |> downloaded() |> elem(1) |> Map.fetch!("changes")

  defp title(view, text), do: view |> element("#ht-title") |> render_change(%{"title" => text})

  defp select(view, selector \\ @tugga_button), do: view |> element(selector) |> render_click()

  describe "adding" do
    test "a creature lands where clicked, with a borrowed height, and the file passes the check",
         %{view: view, base: base} do
      know(view, "reference", "seen in a recorded run")
      add_totem(view)

      assert has_element?(view, "#ht-map button.ht-draft")
      assert has_element?(view, "#ht-changes", "Add spawn")
      assert has_element?(view, "#ht-problems", "title")

      title(view, "Totems at the pull")
      assert has_element?(view, "#ht-summary", "Add spawn")

      {_, doc} = downloaded(view)
      assert Holotable.problems(doc, base) == []

      assert [
               %{
                 "op" => "add",
                 "kind" => "spawn",
                 "map_zone_id" => @island,
                 "set" => set,
                 "evidence" => evidence
               }
             ] = doc["changes"]

      assert set["creature_id"] == %{"normal" => @totem, "veteran" => 38_592} or
               set["creature_id"] == @totem

      assert [x, y, z] = set["position"]
      assert_in_delta x, 515.0, 0.02
      assert_in_delta z, -372.0, 0.02
      assert_in_delta y, -978.86, 5.0
      assert evidence["height_source"] == "nearby"
      assert evidence["height_from_m"] > 0
      assert evidence["layer_hidden"] == false
      assert evidence["seen"] == "reference"
    end

    test "needs a creature, and a source for what was seen", %{view: view} do
      start_adding(view, "spawn")
      click_map(view)
      assert has_element?(view, "#ht-message", "Pick a creature first")

      pick(view, @totem)
      know(view, "reference", "  ")
      click_map(view)
      assert has_element?(view, "#ht-message", "Name your source")
      refute has_element?(view, "#ht-changes")
    end

    test "records that the layer was hidden, and keeps the new marker in view", %{view: view} do
      view |> element("#ht-layer-spawn") |> render_click()
      add_totem(view)

      assert has_element?(view, "#ht-map button.ht-draft")
      refute has_element?(view, @tugga_button)
      assert [%{"evidence" => %{"layer_hidden" => true}}] = changes(view)
    end

    test "with no known height nearby, asks for one", %{view: view, base: base} do
      add_totem(view, {-1_300.0, -1_100.0})

      assert has_element?(view, "#ht-message", "No known height")
      assert has_element?(view, "#ht-height-0", "Needs a height")
      assert has_element?(view, "#ht-map button.ht-needs-height")
      title(view, "No height yet")
      assert has_element?(view, "#ht-problems", "no height")

      view |> element("#ht-height-0") |> render_submit(%{"index" => "0", "y" => "-940.5"})

      refute has_element?(view, "#ht-height-0")
      {_, doc} = downloaded(view)

      assert [
               %{
                 "set" => %{"position" => [_, -940.5, _]},
                 "evidence" => %{"height_source" => "typed"}
               }
             ] = doc["changes"]

      assert Holotable.problems(doc, base) |> Enum.reject(&(&1 =~ "outside every map level")) ==
               []
    end

    test "uses a height read in game when one is typed", %{view: view} do
      know(view, "guess", "", "-975.25")
      add_totem(view)

      assert [
               %{
                 "set" => %{"position" => [_, -975.25, _]},
                 "evidence" => %{"height_source" => "typed"}
               }
             ] = changes(view)
    end

    test "a door and a note", %{view: view, base: base} do
      [door | _] = base["doors"]
      start_adding(view, "door")
      pick(view, door["creature_id"])
      click_map(view)

      know(view, "guess", "a lever stands here")
      start_adding(view, "note")
      click_map(view)
      title(view, "A door and a note")

      assert [
               %{"op" => "add", "kind" => "door"},
               %{"op" => "note", "evidence" => %{"note" => "a lever stands here"}}
             ] =
               changes(view)

      {_, doc} = downloaded(view)
      assert Holotable.problems(doc, base) == []
    end
  end

  describe "changing what the server has" do
    test "confirm is never blind, and says it once", %{view: view} do
      view |> element("#ht-layer-spawn") |> render_click()
      view |> element("#ht-layer-spawn") |> render_click()
      select(view)
      view |> element("#ht-actions button", "It is right") |> render_click()
      view |> element("#ht-actions button", "It is right") |> render_click()

      assert [%{"op" => "confirm", "id" => "sk-tugga", "evidence" => %{"layer_hidden" => false}}] =
               changes(view)

      assert has_element?(view, "#{@tugga_button}.ht-confirmed")
    end

    test "move, then edit, stay one change with the first position as was", %{
      view: view,
      base: base
    } do
      select(view)
      view |> element("#ht-actions button", "Move") |> render_click()
      click_map(view, {505.0, -366.0})

      assert has_element?(view, "#{@tugga_button}.ht-draft")

      view |> element("#ht-edit") |> render_submit(%{"role" => "miniboss", "yaw" => "90"})
      title(view, "Tugga stands elsewhere")

      assert [%{"op" => "update", "id" => "sk-tugga", "was" => was, "set" => set}] = changes(view)
      assert was["position"] == [508.51, -978.86, -367.9]
      assert was["role"] == "boss"
      assert set["role"] == "miniboss"
      assert set["yaw"] == 90
      assert [505.0, _, -366.0] = set["position"]

      {_, doc} = downloaded(view)
      assert Holotable.problems(doc, base) == []
    end

    test "an edit that changes nothing writes nothing", %{view: view} do
      select(view)
      view |> element("#ht-edit") |> render_submit(%{})
      refute has_element?(view, "#ht-changes")
    end

    test "remove keeps a ghost, and undo brings it back", %{view: view, base: base} do
      select(view)
      view |> element("#ht-actions button", "Remove") |> render_click()

      assert has_element?(view, "#{@tugga_button}.ht-removed")
      title(view, "No Tugga")
      {_, doc} = downloaded(view)
      assert [%{"op" => "remove", "id" => "sk-tugga"}] = doc["changes"]
      assert Holotable.problems(doc, base) == []

      view |> element("#ht-change-0 button", "Undo") |> render_click()
      refute has_element?(view, "#{@tugga_button}.ht-removed")
      assert has_element?(view, @tugga_button)
    end

    test "removing what the draft added just drops it", %{view: view} do
      add_totem(view)
      view |> element("#ht-actions button", "Remove") |> render_click()
      refute has_element?(view, "#ht-changes")
      refute has_element?(view, "#ht-map button.ht-draft")
    end

    test "a door moves and is removed as one change", %{view: view, base: base} do
      {:ok, page} = BezgelorPortal.Holotable.page("skullcano")
      door = Enum.find(page.items, &(&1.kind == :door and &1.level_id == @island))
      select(view, "button[phx-value-key='#{door.key}']")
      view |> element("#ht-actions button", "Move") |> render_click()
      [x, _, z] = door.position
      click_map(view, {x + 4.0, z})
      title(view, "A door")

      {_, doc} = downloaded(view)

      assert [
               %{
                 "op" => "update",
                 "kind" => "door",
                 "was" => %{"creature_id" => _, "position" => _}
               }
             ] = doc["changes"]

      assert Holotable.problems(doc, base) == []

      view |> element("#ht-actions button", "Remove") |> render_click()
      {_, doc} = downloaded(view)

      assert [%{"op" => "remove", "kind" => "door", "was" => %{"position" => position}}] =
               doc["changes"]

      assert position == door.position
      assert Holotable.problems(doc, base) == []
    end

    test "a note about an objective", %{view: view} do
      view |> element("#ht-objectives button", "Defeat Stew-Shaman Tugga") |> render_click()
      view |> element("#ht-actions button", "Add a note") |> render_click()
      assert has_element?(view, "#ht-message", "Write the note")

      know(view, "guess", "he starts the fight seated")
      view |> element("#ht-actions button", "Add a note") |> render_click()

      assert [%{"op" => "note", "target" => "objective:321"}] = changes(view)
    end
  end

  describe "the recording" do
    @video "https://www.youtube.com/watch?v=dQw4w9WgXcQ"

    defp add_video(view, url),
      do: view |> element("#ht-video-add") |> render_submit(%{"url" => url})

    test "nothing is loaded from YouTube until asked", %{view: view} do
      add_video(view, @video)

      refute has_element?(view, "[phx-hook='HolotableVideo']")
      view |> element("#ht-video-v1 button", "Load video") |> render_click()
      assert has_element?(view, "[phx-hook='HolotableVideo'][data-youtube='dQw4w9WgXcQ']")
    end

    test "a time marked in the player goes with the next change", %{view: view, base: base} do
      add_video(view, @video)
      view |> element("#ht-video-v1 button", "Load video") |> render_click()

      view
      |> element("[phx-hook='HolotableVideo']")
      |> render_hook("video_time", %{"id" => "v1", "seconds" => 214.7})

      add_totem(view)
      title(view, "From a recording")

      {_, doc} = downloaded(view)
      assert doc["videos"] == [%{"id" => "v1", "url" => @video}]

      assert [%{"evidence" => %{"seen" => "reference", "video" => "v1", "seconds" => 214}}] =
               doc["changes"]

      assert Holotable.problems(doc, base) == []

      view |> element("#ht-change-0 button", "at 3:34") |> render_click()
      assert_push_event(view, "ht:seek", %{id: "v1", seconds: 214})
    end

    test "another site's link takes a typed time", %{view: view} do
      add_video(view, "https://clips.example/run/42")
      refute has_element?(view, "#ht-video-v1 button", "Load video")

      view |> element("#ht-at") |> render_change(%{"at" => "1:02:03"})
      add_totem(view)
      assert [%{"evidence" => %{"video" => "v1", "seconds" => 3723}}] = changes(view)

      view |> element("#ht-at") |> render_change(%{"at" => "soon"})
      click_map(view)
      assert has_element?(view, "#ht-message", "A video time looks like")
    end

    test "only https links, and a cited video stays", %{view: view} do
      for url <- [
            "http://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "javascript:alert(1)",
            "not a link"
          ] do
        add_video(view, url)
        assert has_element?(view, "#ht-message", "https://")
        refute has_element?(view, "#ht-video-v1")
      end

      add_video(view, @video)
      add_totem(view)
      view |> element("#ht-video-v1 button", "Remove") |> render_click()
      assert has_element?(view, "#ht-message", "A change cites that video")

      view |> element("#ht-change-0 button", "Undo") |> render_click()
      view |> element("#ht-video-v1 button", "Remove") |> render_click()
      refute has_element?(view, "#ht-video-v1")
    end

    test "video links are read strictly" do
      for url <- [
            "https://youtu.be/dQw4w9WgXcQ",
            "https://www.youtube.com/shorts/dQw4w9WgXcQ",
            @video <> "&t=3s"
          ] do
        assert Video.youtube_id(url) == "dQw4w9WgXcQ", url
      end

      for url <- [
            "https://evil.example/watch?v=dQw4w9WgXcQ",
            "https://www.youtube.com/watch?v=short",
            "https://youtu.be/"
          ] do
        assert Video.youtube_id(url) == nil, url
      end

      assert Video.seconds("3:34") == {:ok, 214}
      assert Video.seconds("") == {:ok, nil}
      assert Video.seconds("3:99") == :error
    end
  end

  describe "proposing" do
    defp github_link(view) do
      html = view |> element("#ht-github") |> render()
      [_, href] = Regex.run(~r/href="([^"]+)"/, html)
      URI.parse(String.replace(href, "&amp;", "&"))
    end

    test "a good draft links to GitHub's new-file page, filled in", %{view: view} do
      add_totem(view)
      refute has_element?(view, "#ht-propose")
      title(view, "Totems & more")

      uri = github_link(view)
      query = URI.decode_query(uri.query, %{}, :rfc3986)

      assert uri.host == "github.com"
      assert uri.path == "/Bezgelor/bezgelor/new/main"

      assert query["filename"] =~
               ~r"\Aapps/bezgelor_data/priv/data/instances/holotable/skullcano/\d{4}-\d\d-\d\d-[0-9a-f]{8}\.json\z"

      {content, _} = downloaded(view)
      assert query["value"] == content
    end

    test "a long draft links without the content", %{view: view} do
      know(view, "guess", String.duplicate("long words ", 40))
      start_adding(view, "spawn")
      pick(view, @totem)
      for n <- 1..20, do: click_map(view, {500.0 + n, -372.0})
      title(view, "Many")

      assert has_element?(view, "#ht-propose", "too long for a link")
      refute Map.has_key?(URI.decode_query(github_link(view).query, %{}, :rfc3986), "value")
    end
  end

  describe "keeping the draft" do
    test "the browser is given it after each change, and gives it back", %{view: view, conn: conn} do
      add_totem(view)
      assert_push_event(view, "ht:draft", %{slug: "skullcano", text: text})
      assert is_binary(text)

      {:ok, fresh, _} = live(conn, "/holotable/skullcano")
      refute has_element?(fresh, "#ht-changes")
      fresh |> element("#ht-page") |> render_hook("restore", %{"text" => text})

      assert has_element?(fresh, "#ht-changes", "Add spawn")
      assert has_element?(fresh, "#ht-map button.ht-draft")
    end

    test "discard empties it, in the browser too", %{view: view} do
      add_totem(view)
      assert_push_event(view, "ht:draft", %{text: _})
      render_click(view, "discard")

      assert_push_event(view, "ht:draft", %{text: nil})
      refute has_element?(view, "#ht-changes")
    end

    test "download then load gives the identical file", %{view: view, conn: conn} do
      know(view, "reference", "seen")
      add_totem(view)
      select(view)
      view |> element("#ht-actions button", "Remove") |> render_click()
      title(view, "Two changes")
      {content, _} = downloaded(view)

      {:ok, fresh, _} = live(conn, "/holotable/skullcano")
      fresh |> element("#ht-load") |> render_hook("load", %{"text" => content})
      {again, _} = downloaded(fresh)

      assert again == content
    end

    test "a file that is not one, is for elsewhere or is malformed is refused and changes nothing",
         %{view: view} do
      add_totem(view)
      {content, doc} = downloaded(view)

      for {text, reason} <- [
            {"nonsense", "not valid JSON"},
            {Jason.encode!(%{doc | "instance" => "datascape"}), "it is for"},
            {Jason.encode!(%{doc | "changes" => [%{"op" => "paint"}]}), "unknown op"},
            {Jason.encode!(%{doc | "videos" => [%{"id" => "v", "url" => "javascript:alert(1)"}]}),
             "https link"},
            {content <> String.duplicate(" ", 262_144), "larger than"}
          ] do
        view |> element("#ht-load") |> render_hook("load", %{"text" => text})
        assert has_element?(view, "#ht-message", reason), reason
        assert has_element?(view, "#ht-changes", "Add spawn")
      end
    end

    test "script in a title or a note is shown as words", %{view: view} do
      script = ~s|<script>alert("x")</script>|
      know(view, "guess", script)
      add_totem(view)
      start_adding(view, "note")
      click_map(view)
      title(view, script)

      html = render(view)
      refute html =~ "<script>alert"
      assert html =~ "&lt;script&gt;"
    end

    test "nonsense from the page changes nothing", %{view: view} do
      render_click(view, "place", %{"u" => "left", "v" => 2})
      render_click(view, "undo", %{"index" => "nine"})
      render_click(view, "remove", %{})
      render_click(view, "mode", %{"mode" => "move"})
      render_click(view, "select", %{"key" => @tugga <> "x"})
      render_click(view, "something-else", %{})

      refute has_element?(view, "#ht-changes")
      assert has_element?(view, @tugga_button)
    end
  end
end
