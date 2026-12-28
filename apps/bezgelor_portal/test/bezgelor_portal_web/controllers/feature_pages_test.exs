defmodule BezgelorPortalWeb.FeaturePagesTest do
  @moduledoc """
  The Features pages: status badges from the records (BezgelorPortalWeb.FeatureStatus), the pictures by
  slot name from the picture folder, and each of the seven pages.
  """
  use BezgelorPortalWeb.ConnCase, async: false

  alias BezgelorPortalWeb.{FeatureHTML, FeatureStatus, InstanceCatalog}

  @pages ~w(/features /features/races /features/classes /features/combat /features/housing /features/paths /features/dungeons)
  @labels ["Played by us", "Played through", "Playable, still being checked", "Partly there", "Not built yet"]

  setup do
    dir = Path.join(System.tmp_dir!(), "feature-images-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    previous = System.get_env("BEZGELOR_SITE_IMAGES_DIR")
    System.put_env("BEZGELOR_SITE_IMAGES_DIR", dir)

    on_exit(fn ->
      if previous, do: System.put_env("BEZGELOR_SITE_IMAGES_DIR", previous), else: System.delete_env("BEZGELOR_SITE_IMAGES_DIR")
      File.rm_rf!(dir)
    end)

    %{dir: dir}
  end

  defp badges(html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(".st[data-status]")
    |> Enum.map(&{&1 |> LazyHTML.attribute("data-status") |> hd(), &1 |> LazyHTML.text() |> String.trim()})
  end

  defp badge_in(html, selector) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector <> " .st[data-status]")
    |> Enum.map(&(&1 |> LazyHTML.attribute("data-status") |> hd()))
  end

  describe "the badge data" do
    test "five states with the agreed labels and definitions" do
      assert Enum.map(FeatureStatus.states(), &FeatureStatus.label/1) == @labels
      assert FeatureStatus.definition(:played) == "We have played it in the real game client and it worked."
      assert FeatureStatus.definition(:none) == "It is not in the game yet."
    end

    test "every item resolves, and only a record of maintainers' play in the real client gives 'Played by us'" do
      for key <- FeatureStatus.keys() do
        assert FeatureStatus.state(key) in FeatureStatus.states(), key
      end

      for {_id, record} <- FeatureStatus.played_records() do
        assert record["by"] == "maintainers"
        assert record["client"] == "real game client"
        refute record["what"] =~ ~r/\bbots?\b|automat|headless|simulat|\be2e\b/i
      end
    end

    test "the owner's play of combat basics is recorded; interrupt armor and the missing rules stay partly there" do
      assert %{"what" => what, "on" => "2026-12-03"} = FeatureStatus.played_records()["combat-basics"]
      assert what =~ "fighting, telegraphs and dodging"
      assert FeatureStatus.state("combat.telegraphs") == :played
      assert FeatureStatus.state("combat.dodging") == :played
      assert FeatureStatus.state("combat.interrupt_armor") == :partial
      assert FeatureStatus.state("overview.combat") == :partial
    end

    test "instance badges follow the roadmap: finished by players, at most built by automated runs, in progress partly there" do
      state = %{
        "Stormtalon's Lair" => :finished,
        "Ruins of Kel Voreth" => :finished,
        "Protogames Academy" => :finished,
        "They Came from Fragment Zero!" => :finished,
        "Infestation" => :finished,
        "The Hycrest Insurrection" => :built,
        "Skullcano" => :built,
        "Ultimate Protogames" => :built,
        "Outpost M-13" => :partial,
        "Rage Logic" => :partial,
        "Genetic Archives" => :built
      }

      for {name, want} <- state, do: assert(FeatureStatus.instance_state(name) == want, name)

      for inst <- InstanceCatalog.dungeons() ++ InstanceCatalog.adventures() ++ InstanceCatalog.expeditions() ++
                    InstanceCatalog.raids() ++ InstanceCatalog.world_bosses() do
        assert FeatureStatus.instance_state(inst.name) in [:finished, :built, :partial], inst.name
      end
    end

    test "an unknown item is an error, not a silent badge" do
      assert_raise ArgumentError, fn -> FeatureStatus.state("combat.nonsense") end
    end
  end

  describe "pictures" do
    test "an empty slot shows the 'Screenshot wanted' box with its slot name", %{conn: conn} do
      html = conn |> get("/features/combat") |> html_response(200)
      assert html =~ "Screenshot wanted"
      assert html =~ ~s(<span class="slot">feature-dodge</span>)
      refute html =~ "/media/feature-dodge"
    end

    test "a file named after the slot shows at once, with no code change", %{conn: conn, dir: dir} do
      File.write!(Path.join(dir, "feature-dodge.webp"), "RIFF")
      File.write!(Path.join(dir, "race-human.png"), "png")
      File.write!(Path.join(dir, "feature-dungeon-skullcano.jpg"), "jpg")

      html = conn |> get("/features/combat") |> html_response(200)
      assert html =~ ~r{data-slot="feature-dodge" style="background-image: url\(/media/feature-dodge\.webp\?v=\d+\)"}
      refute html =~ ~s(<span class="slot">feature-dodge</span>)

      assert conn |> get("/features/races") |> html_response(200) =~ ~r{<img src="/media/race-human\.png\?v=\d+" alt="Human"}
      assert conn |> get("/features/dungeons") |> html_response(200) =~ "/media/feature-dungeon-skullcano.jpg"
    end

    test "instance slots follow the folder's names" do
      inst = fn slug, name -> %{slug: slug, name: name} end
      assert FeatureHTML.instance_slot("expedition", inst.("fragment-zero", "They Came from Fragment Zero!")) ==
               "feature-dungeon-they-came-from-fragment-zero"
      assert FeatureHTML.instance_slot("adventure", inst.("x", "The Hycrest Insurrection")) == "feature-dungeon-the-hycrest-insurrection"
      assert FeatureHTML.instance_slot("raid", inst.("datascape", "Datascape")) == "feature-raid-datascape"
      assert FeatureHTML.instance_slot("dungeon", inst.("stormtalons-lair", "Stormtalon's Lair")) == "feature-dungeon-stormtalon"
    end
  end

  describe "each page" do
    test "carries badges only with the five labels, the sub-menu with itself marked, and no motion", %{conn: conn} do
      for path <- @pages do
        html = conn |> get(path) |> html_response(200)
        found = badges(html)
        assert found != [], path

        for {state, label} <- found do
          assert state in ~w(played finished built partial none), path
          assert label in @labels, "#{path}: #{label}"
        end

        # people play on the live server, so no page may say that nobody has
        refute html =~ ~r/untested by people|no person has|played through by people|test players only/, path
        assert html =~ ~s(<nav class="fx-subnav" aria-label="Features">), path
        assert [current] = html |> LazyHTML.from_document() |> LazyHTML.query("nav.fx-subnav a.on") |> Enum.to_list(), path
        assert LazyHTML.attribute(current, "href") == [path], path
        assert LazyHTML.attribute(current, "aria-current") == ["page"], path
        # the page's own markup asks for no animation (the shared layout is checked in site_style_test)
        [_, page] = String.split(html, ~s(<div class="fx">), parts: 2)
        [page | _] = String.split(page, ~s(<footer), parts: 2)
        refute page =~ ~r/\banimate-|data-animate|transition/, path
      end
    end

    test "the overview defines the five labels and invites /c bug", %{conn: conn} do
      html = conn |> get("/features") |> html_response(200)
      [_, key] = String.split(html, ~s(id="status-key"), parts: 2)
      [key | _] = String.split(key, "</dl>", parts: 2)

      for state <- FeatureStatus.states() do
        assert key =~ FeatureStatus.label(state)
        assert key =~ FeatureStatus.definition(state)
      end

      assert html =~ ">/c bug</code>"
      assert badge_in(html, "#races") == ["played"]
      assert badge_in(html, "#combat") == ["partial"]
    end

    test "the sub pages carry a status banner with the /c bug invitation", %{conn: conn} do
      for path <- @pages -- ["/features"] do
        html = conn |> get(path) |> html_response(200)
        [_, banner] = String.split(html, ~s(id="status-banner"), parts: 2)
        [banner | _] = String.split(banner, "</p>", parts: 2)
        assert banner =~ ">/c bug</code>", path
      end
    end

    test "combat: telegraphs and dodging played by us, interrupt armor partly there", %{conn: conn} do
      html = conn |> get("/features/combat") |> html_response(200)
      assert badge_in(html, "#telegraphs") == ["played"]
      assert badge_in(html, "#dodging") == ["played"]
      assert badge_in(html, "#interrupt-armor") == ["partial"]
      assert badge_in(html, "#limited-action-set") == ["built"]
    end

    test "the owner's wording of 3 December", %{conn: conn} do
      paths = conn |> get("/features/paths") |> html_response(200)
      assert length(String.split(paths, "Mission kinds built:")) == 5
      refute paths =~ "Mission kinds that work"

      assert conn |> get("/features/dungeons") |> html_response(200) =~
               "The group content in the game so far. Much of it is still being checked."

      assert conn |> get("/features") |> html_response(200) =~ "Active dodging and movement (some rules are missing)"

      combat = conn |> get("/features/combat") |> html_response(200)
      assert combat =~ "Not every creature has its proper amount yet."
      refute combat =~ "comes from the game's creature data"
    end

    test "races: each race carries a badge beside the class chips", %{conn: conn} do
      html = conn |> get("/features/races") |> html_response(200)

      for race <- ~w(human aurin granok mordesh cassian draken mechari chua) do
        assert badge_in(html, "#race-#{race}") == ["built"], race
      end
    end

    test "classes: the role pills share the status pill's row", %{conn: conn} do
      html = conn |> get("/features/classes") |> html_response(200)
      doc = LazyHTML.from_document(html)

      for class <- ~w(warrior spellslinger stalker engineer esper medic) do
        row = LazyHTML.query(doc, "#class-#{class} .roles")
        assert LazyHTML.query(row, ".st") |> Enum.count() == 1, class
        assert LazyHTML.query(row, ".role") |> Enum.count() == 2, class
      end

      css = Path.expand("../../../assets/css/site.css", __DIR__) |> File.read!()
      assert css =~ ".site .fx .roles .st,\n.site .fx .roles .role { box-sizing: border-box; height: 1.7rem;"
    end

    test "dungeons: every built instance has a badge and a picture slot; Riot in the Void is not built", %{conn: conn} do
      html = conn |> get("/features/dungeons") |> html_response(200)

      for inst <- InstanceCatalog.dungeons() ++ InstanceCatalog.adventures() ++ InstanceCatalog.expeditions() ++ InstanceCatalog.raids() do
        assert [state] = badge_in(html, "#instance-#{inst.slug}")
        assert String.to_existing_atom(state) == FeatureStatus.instance_state(inst.name)
      end

      assert badge_in(html, "#not-built") == ["none"]
      assert badge_in(html, "#instance-rage-logic") == ["partial"]
      assert badge_in(html, "#instance-infestation") == ["finished"]
      assert badge_in(html, "#instance-hycrest-insurrection") == ["built"]
    end

    test "dungeons: an instance is for the level its Roadmap title names", %{conn: conn} do
      html = conn |> get("/features/dungeons") |> html_response(200)
      roadmap = Path.expand("../../../../../docs/community/roadmap-state.json", __DIR__) |> File.read!()

      for inst <- InstanceCatalog.dungeons() ++ InstanceCatalog.adventures() ++ InstanceCatalog.expeditions() do
        [_, level] = Regex.run(~r/"title": "(?:The )?#{Regex.escape(inst.name)} \([a-z]+, level (\d+)/, roadmap)
        card = html |> LazyHTML.from_document() |> LazyHTML.query("#instance-#{inst.slug} .meta") |> LazyHTML.text()
        assert card =~ ~r/For level #{level}\b/, "#{inst.name}: the Roadmap says level #{level}, the card #{inspect(card)}"
      end
    end
  end
end
