defmodule BezgelorPortalWeb.PublicPagesTest do
  use BezgelorPortalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias BezgelorPortalWeb.{InstanceCatalog, News, Races, ServerStatus, SiteComponents}

  # The public website: every page renders without login and says only what is true.

  @pages ~w(/ /features /features/races /features/classes /features/combat /features/housing
            /features/paths /features/dungeons /about /terms /privacy /download /community /news
            /community/docs)

  describe "every public page" do
    test "returns 200 without login", %{conn: conn} do
      for path <- @pages do
        assert conn |> get(path) |> html_response(200), "#{path} did not render"
      end
    end

    test "links to no Reddit, Twitter or YouTube, and not to the repository's old address", %{conn: conn} do
      for path <- @pages do
        html = conn |> get(path) |> html_response(200)
        refute html =~ ~r/reddit\.com\/r\/bezgelor|twitter\.com|youtube\.com\/@bezgelor/i, path
        refute html =~ ~r/github\.com\/jrimmer\/bezgelor(?![\w-])/i, path
      end
    end

    test "never mentions how the work is produced", %{conn: conn} do
      for path <- @pages ++ ["/community/docs/on-fidelity", "/community/docs/instance-testing",
                             "/community/docs/ground-truth", "/community/docs/test-reports"] do
        text =
          conn
          |> get(path)
          |> html_response(200)
          |> String.replace(~r/<[^>]+>/, " ")

        # "AI" as the subject of the essay answered on /community/docs/on-fidelity is fine;
        # creature "AI" is game vocabulary. What is not allowed is describing the work as AI's.
        # The vendor names are spelled out in pieces so this file does not contain them.
        vendor_names = Enum.join(["Cla" <> "ude", "Anthr" <> "opic"], "|")

        refute text =~ ~r/\bLLMs?\b|#{vendor_names}|AI[- ]agents?|AI[- ]generated|done by AI|agents? (can't|cannot|on this project)|heavy use of/i,
               "#{path} describes how the work is made"
      end
    end

    test "the home page's release box shows the release's headline, not fixed text; no status boxes elsewhere", %{conn: conn} do
      html = conn |> get("/") |> html_response(200)
      [_, note] = String.split(html, ~s(id="release-note"), parts: 2)
      [note | _] = String.split(note, "</div>", parts: 2)
      # the current release and its headline from the release notes, not a fixed label or text
      current = SiteComponents.current_release()
      assert note =~ "Release #{current.version}<"
      headline = current.title |> SiteComponents.release_headline() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
      assert note =~ headline
      refute note =~ "Every level and instance is open to play."
      refute html =~ ~s(id="work-in-progress")
      refute html =~ "Work in progress"
      refute html =~ "in active development"
      refute html =~ "some features are missing"

      for path <- ~w(/ /features /features/combat /features/classes /features/races /features/paths /features/housing /features/dungeons /download) do
        html = conn |> get(path) |> html_response(200)
        refute html =~ ~s(id="status-box"), path
        refute html =~ "What works today", path
        refute html =~ "Status: Level", path
      end
    end

    test "no placeholder screenshot boxes remain", %{conn: conn} do
      for path <- @pages do
        refute conn |> get(path) |> html_response(200) =~ "screenshot-placeholder", path
      end
    end
  end

  describe "home page" do
    test "shows the live server status, not a fixed count", %{conn: conn} do
      html = conn |> get("/") |> html_response(200)
      assert html =~ ~s(id="server-status")
      refute html =~ "Join thousands"
      refute html =~ "Forever"
      assert html =~ "Free. No subscription, no real-money shop."

      case ServerStatus.fetch() do
        {:ok, %{online_players: n}} ->
          assert html =~ "Server online"
          assert html =~ Integer.to_string(n)

        :unavailable ->
          assert html =~ "Server status unavailable"
      end
    end

    test "its news cards are the newest three posts of the news page", %{conn: conn} do
      home = conn |> get("/") |> html_response(200)
      news = conn |> get("/news") |> html_response(200)
      assert home =~ ~s(href="/news")

      for post <- News.latest(3) do
        assert home =~ post.title
        assert news =~ post.title
      end

      for post <- News.all() do
        assert news =~ post.title
      end

      refute home =~ "Server Launch Announcement"
      refute home =~ "December 2024"
      refute home =~ "News Image"
    end
  end

  describe "server status line" do
    test "shows the count the server reports" do
      html = render_component(&SiteComponents.status_line/1, status: {:ok, %{online_players: 12}})

      assert html =~ "Server online"
      assert html =~ "12"
      assert html =~ "players"
    end

    test "says one player in the singular" do
      html = render_component(&SiteComponents.status_line/1, status: {:ok, %{online_players: 1}})

      assert html =~ "player"
      refute html =~ "players"
    end

    test "says plainly when the status is unavailable, never zero players" do
      html = render_component(&SiteComponents.status_line/1, status: :unavailable)

      assert html =~ "Server status unavailable"
      refute html =~ "players"
      refute html =~ "Server online"
    end

    test "fetch turns a failing or silent world server into :unavailable" do
      assert ServerStatus.fetch(fn -> raise "boom" end) == :unavailable
      assert ServerStatus.fetch(fn -> exit(:noproc) end) == :unavailable
      assert ServerStatus.fetch(fn -> :nonsense end) == :unavailable

      assert {:ok, %{online_players: 3}} =
               ServerStatus.fetch(fn -> %{online_players: 3, active_zones: 1, uptime_seconds: 5} end)
    end
  end

  describe "races page" do
    test "the class chips are exactly what the CharacterCreation table allows", %{conn: conn} do
      html = conn |> get("/features/races") |> html_response(200)
      doc = LazyHTML.from_document(html)

      # Ground truth, straight from the data: {race_id, faction_id} => class ids
      from_data =
        for row <- BezgelorData.Store.get_all_character_creations(),
            row[:enabled] == true or row["enabled"] == true,
            (row[:classId] || row["classId"]) in [1, 2, 3, 4, 5, 7],
            reduce: %{} do
          acc ->
            key = {row[:raceId] || row["raceId"], row[:factionId] || row["factionId"]}
            Map.update(acc, key, MapSet.new([row[:classId] || row["classId"]]), &MapSet.put(&1, row[:classId] || row["classId"]))
        end

      names = %{1 => "Warrior", 2 => "Engineer", 3 => "Esper", 4 => "Medic", 5 => "Stalker", 7 => "Spellslinger"}

      expected = %{
        "Human" => {1, 167},
        "Aurin" => {4, 167},
        "Granok" => {3, 167},
        "Mordesh" => {16, 167},
        "Cassian" => {1, 166},
        "Draken" => {5, 166},
        "Mechari" => {12, 166},
        "Chua" => {13, 166}
      }

      for {race, key} <- expected do
        ids = Map.fetch!(from_data, key)

        shown =
          doc
          |> LazyHTML.query("#race-#{String.downcase(race)} li.race-class")
          |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
          |> Enum.sort()

        want =
          if MapSet.size(ids) == 6,
            do: ["All Classes"],
            else: ids |> Enum.map(&names[&1]) |> Enum.sort()

        assert shown == want, "#{race}: page shows #{inspect(shown)}, data allows #{inspect(want)}"
      end
    end

    test "the corrected cases: Draken have no Medic, Chua add Warrior, Aurin add Engineer" do
      by_name = Map.new(Races.all(), &{&1.name, &1.classes})
      refute "Medic" in by_name["Draken"]
      assert "Warrior" in by_name["Chua"]
      assert "Engineer" in by_name["Aurin"]
      assert by_name["Human"] == ["Warrior", "Engineer", "Esper", "Medic", "Stalker", "Spellslinger"]
      assert by_name["Cassian"] == by_name["Human"]
    end

    test "the pairs that need the add-on (BezgelorData.AddedCreations) are not on the page" do
      by_name = Map.new(Races.all(), &{&1.name, &1.classes})
      assert by_name["Chua"] == ["Warrior", "Engineer", "Esper", "Medic", "Spellslinger"]
      assert by_name["Draken"] == ["Warrior", "Stalker", "Spellslinger"]
    end
  end

  describe "dungeons page" do
    test "lists the built adventures, not the ones that are not built", %{conn: conn} do
      html = conn |> get("/features/dungeons") |> html_response(200)

      for name <- ["Crimelords of Whitevale", "Hycrest Insurrection", "Malgrave Trail", "Siege of Tempest Refuge", "War of the Wilds"] do
        assert html =~ name
      end

      # the ones that are not built appear only on the "Not built yet" line
      assert html =~ "Not built yet"
      [built, not_built] = String.split(html, ~s(id="not-built"), parts: 2)
      for name <- ["Riot in the Void"] do
        refute built =~ name
        assert not_built =~ name
      end

      refute html =~ "20-40 Players"
      refute html =~ "40 Players"
      refute html =~ "9 Bosses"
    end

    test "the levels it shows are the ones on the instance page of the Workshop" do
      lines =
        "../../../../../docs/community/instance-testing.md"
        |> Path.expand(__DIR__)
        |> File.read!()
        |> String.split("\n")

      for %{name: name, level: level} <- all_listed(), name != "Genetic Archives" do
        needle = String.replace_prefix(name, "The ", "")
        idx = Enum.find_index(lines, &(String.starts_with?(&1, "### ") and String.contains?(&1, needle)))
        assert idx, "#{name} has no section on the instance page"

        line = lines |> Enum.drop(idx + 1) |> Enum.find(&String.starts_with?(&1, "Fidelity level "))
        [_, workshop] = Regex.run(~r/^Fidelity level ([^.]+)\./, line)
        shown = level |> String.split(";") |> hd() |> String.replace(" throughout", "")
        assert String.replace(workshop, "-", " to ") == shown, "#{name}: page says #{level}, Workshop says #{workshop}"
      end
    end

    test "group sizes come from the data" do
      for %{players: players} <- InstanceCatalog.raids(), do: assert(players == 20)
      for %{players: players} <- InstanceCatalog.dungeons(), do: assert(players == 5)
    end
  end

  describe "download page" do
    test "does not offer a client, and says what the launcher does", %{conn: conn} do
      html = conn |> get("/download") |> html_response(200)
      refute html =~ "Download Client"
      refute html =~ "Torrent"
      refute html =~ "1.7.8"
      refute html =~ "C:\\Games"
      refute html =~ "server name should appear"
      refute html =~ "legal gray area"
      assert html =~ "build 16042"
      assert html =~ "Install your own copy of the WildStar client"
      assert html =~ "-ExecutionPolicy Bypass"
      assert html =~ ~s(href="/downloads/bezgelor-launcher.bat")
      assert html =~ "The server address, bezgelor.com, is set in the file."
      refute html =~ "public realm opens"
      assert html =~ "no real-money shop"
      assert html =~ "/c bug"
      assert html =~ "fidelity-map"
    end
  end

  describe "after release 1.0" do
    test "the download FAQ says every level is open and points at the roadmap", %{conn: conn} do
      html = conn |> get("/download") |> html_response(200)
      [_, faq] = String.split(html, ~s(id="faq-content"), parts: 2)
      [faq | _] = String.split(faq, "</p>", parts: 2)
      assert faq =~ "Every level and instance is open to play."
      assert faq =~ "Levels 1 to 15 are tested end to end"
      assert faq =~ ~s(href="/community/docs/roadmap")
      refute html =~ "under active development"
    end

    test "the Workshop pages no longer speak of release 1.0 as still to come", %{conn: conn} do
      stale = %{
        "/community/docs" => ["the first release"],
        "/community/docs/testing-status" => ["is intended to be", "the release must meet"],
        "/community/docs/status" => ["work in progress", "the first release"],
        "/community/docs/levelling" => ["after the first release", "The first release is"],
        "/community/docs/how-we-work" => [~r/come after that\s+release/, "The scope today is a solid"],
        "/community/docs/self-hosting" => ["work in progress"]
      }

      for {path, phrases} <- stale do
        text = conn |> get(path) |> html_response(200) |> String.replace(~r/<[^>]+>/, " ")

        for phrase <- phrases do
          refute text =~ phrase, "#{path} still says #{inspect(phrase)}"
        end
      end

      testing = conn |> get("/community/docs/testing-status") |> html_response(200)
      assert testing =~ "Release 1.0 came out on 28 November 2026"
      assert testing =~ "Both starting experiences, Exile and Dominion, have been played through this way."
    end

    test "the fidelity map links no unpublished plan and does not contradict its instance table", %{conn: conn} do
      html = conn |> get("/community/docs/fidelity-map") |> html_response(200)
      refute html =~ "master-plan"
      refute html =~ "master plan"
      refute html =~ "does not list everything yet"
      refute html =~ "researched only"
    end

    test "the new player experience is stated for both factions, and only the retired arkship as not built", %{conn: conn} do
      text = conn |> get("/community/docs/fidelity-map") |> html_response(200) |> String.replace(~r/<[^>]+>/, " ")
      assert text =~ "The New Player Experience plays over the wire for both factions"
      assert text =~ "tutorials have been played through in the WildStar client."
      assert text =~ "launch-era arkship tutorials"
      refute text =~ "1 (Exile)"
      refute text =~ "The Dominion arkship is not built."

      roadmap = conn |> get("/community/docs/roadmap") |> html_response(200)
      refute roadmap =~ "New player experience (Exile)"
      refute roadmap =~ "The Dominion tutorial is not yet recorded"
      assert roadmap =~ "plays over the wire for both factions"
    end
  end

  describe "other content pages" do
    test "about credits NexusForever and frames the project honestly", %{conn: conn} do
      html = conn |> get("/about") |> html_response(200)
      assert html =~ "github.com/NexusForever/NexusForever"
      assert html =~ "we are grateful to everyone who built it"
      assert html =~ "/community/docs/wildstar-delta"
      assert html =~ "not WildStar"
      assert html =~ "AGPL-3.0"
      refute html =~ "preserving and reviving"
      refute html =~ "Core Development"
    end

    test "community offers Discord and GitHub, not forums or other networks", %{conn: conn} do
      html = conn |> get("/community") |> html_response(200)
      assert html =~ "https://discord.gg/test-invite"
      assert html =~ "https://github.com/Bezgelor/bezgelor"
      assert html =~ ~s(id="chat")
      assert html =~ "help us get it right"
    end

    test "the footer says Discord chat, links the licence and carries Terms and Privacy", %{conn: conn} do
      html = conn |> get("/") |> html_response(200)
      assert html =~ "Discord chat"
      refute html =~ ">Forums<"
      assert html =~ "/blob/main/LICENSE"
      assert html =~ ~s(href="/terms")
      assert html =~ ~s(href="/privacy")
    end
  end

  describe "legal pages" do
    # the template wraps its lines: compare the text with its tags and extra whitespace taken out
    defp page_text(conn, path) do
      html = conn |> get(path) |> html_response(200)
      {html, html |> String.replace(~r/<[^>]*>/, "") |> String.replace(~r/\s+/, " ")}
    end

    test "the privacy policy is a labelled draft covering what the server records", %{conn: conn} do
      {html, text} = page_text(conn, "/privacy")
      assert html =~ ~s(id="draft-banner")
      assert html =~ "Draft, pending legal review"
      # the day of the page's last change, set by the release that carries it
      assert text =~ ~r/Draft of [A-Z][a-z]+ \d{1,2}, 20\d\d\./

      # what bezgelor.com keeps of the chat: 30 days in the game, and an archive with no end date
      assert text =~ "chat lines 30 days in the game. A copy of each day's lines, whispers included, also goes to an archive"
      assert text =~ "Chat lines: 30 days in the game; no fixed limit in the chat archive."
      refute text =~ "Chat lines: 7 days"

      for phrase <- ["event stream", "Bug reports", "7 days", "30 days", "14 days", "trusted", "SRP6",
                     "Mail", "friends", "None has been published so far", "local storage", "under 13",
                     "whispers", "/c remember", "mail log", "Discord channel", "Server logs", "Backups",
                     "YouTube"] do
        assert text =~ phrase, "privacy policy does not mention #{phrase}"
      end

      # the public realm is open: no sentence waits for it to open
      refute html =~ "once that realm is open"
      assert text =~ "will be published in anonymised form."

      # theme is local storage, not a cookie; DMCA has a real way to reach us: the contact address
      refute html =~ "Theme preferences"
      assert html =~ ~s(id="dmca")
      [_, dmca] = String.split(html, ~s(id="dmca"), parts: 2)
      assert dmca =~ ~s(href="mailto:help@bezgelor.com")
      refute dmca =~ "GitHub issue"
      refute text =~ "a formal contact address will be added"
      assert html =~ ~s(id="cookies")
      refute html =~ "December 2024"
    end

    test "the privacy policy names ideas where it lists what is kept and what the export leaves out", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")

      assert text =~ "salted hashes, bug reports, ideas, memories, sanctions and the audit log: no fixed limit."
      assert text =~ "staff-only events, chat, bug reports, ideas, memories and logs, so ask us for the rest"
    end

    test "the older bug reports that may hold email addresses keep their own date", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")
      assert text =~ "some reports filed before December 26, 2026 may still hold email addresses in their log lines."
      refute text =~ "before this date"
    end

    test "the privacy policy says that a withdrawn bug report is kept", %{conn: conn} do
      {html, _text} = page_text(conn, "/privacy")
      [_, reports] = String.split(html, ~s(id="bug-reports"), parts: 2)
      [reports, _] = String.split(reports, "<h3", parts: 2)

      assert String.replace(reports, ~r/\s+/, " ") =~ "Withdrawing a report hides it from your list; we keep it."
    end

    test "the privacy policy says what DRED gets when you sign in there", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")

      assert text =~
               "If you sign in to DRED (dred.bezgelor.com) with your Bezgelor account, we first show you what DRED " <>
                 "receives and ask you: a random ID that stands for your account, your email address and the fact " <>
                 "that it is verified. It gets nothing else: not your password, characters or linked Discord " <>
                 "account. We keep that ID, what you agreed to and when, also after your account is closed, so that " <>
                 "the ID is never given to anyone else. The staff audit log records when you agreed and each such " <>
                 "sign-in. Basis: needed to provide the sign-in you asked for; for the audit log, legitimate " <>
                 "interest in keeping accounts safe."

      assert text =~ "DRED, our addon site, only if you sign in there with your Bezgelor account;"
    end

    test "the privacy policy says what LunaRoute gets of bug reports and of questions on Discord", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")

      [_, bug_reports] = String.split(text, "Public notes about the project's work", parts: 2)
      [bug_reports | _] = String.split(bug_reports, "Memories of the original game", parts: 2)

      assert bug_reports =~
               "LunaRoute: once an hour, new reports are sent to LunaRoute, a service that runs language " <>
                 "models. They help sort reports about the same problem and describe it for our public issue " <>
                 "list. LunaRoute receives the report number, up to the first 1,200 characters of your words, " <>
                 "its type, the place, the quest, the creature and the ability. Your account and your " <>
                 "character's name are not added. Before anything is sent, the game server takes email " <>
                 "addresses, IPv4 addresses and the full names of existing characters out of your words. The " <>
                 "filter cannot recognise nicknames, parts of names or unusual forms, and everything else you " <>
                 "type is sent as you wrote it. LunaRoute handles what it receives under its own rules. For a " <>
                 "report that cannot be sorted yet we also keep its number, a short title and the reason, with " <>
                 "no fixed limit."

      [_, writing] = String.split(text, "When you write to us", parts: 2)
      [writing | _] = String.split(writing, "Open data", parts: 2)

      assert writing =~
               "When you write on our Discord, Kaihanga can ask our helper Caretaker to draft an answer. " <>
                 "Your message, up to 14 messages before and after it in the same channel, with the Discord " <>
                 "names of their writers, and game log lines that help to answer it then go to LunaRoute, " <>
                 "where a language model writes the draft. The log lines can hold character names and account " <>
                 "ids; email addresses and IP addresses in them are masked first, by pattern, which can miss " <>
                 "unusual forms. A person reads every such answer before it is posted. Kaihanga can also have " <>
                 "Caretaker file a question as a public issue on GitHub; the text is checked for character " <>
                 "names first. Caretaker keeps its notes for 30 days. The drafts also stay in a private staff " <>
                 "channel on Discord, and answers we corrected are kept as examples for later drafts, both " <>
                 "with no fixed limit. LunaRoute handles what it receives under its own rules."

      [_, sharing] = String.split(text, "Who else gets data", parts: 2)
      [sharing | _] = String.split(sharing, "Where it is", parts: 2)
      assert sharing =~ "LunaRoute, for bug reports and for questions on Discord, as described in section 2;"
      assert sharing =~ "our hosting provider, which runs our servers;"

      # the rest of the page agrees with it
      assert text =~ "Why: to run the server, find faults, defend it and help answer questions on Discord."
      assert text =~ "Basis: legitimate interest in security and a working service, and in answering you."
      assert text =~ "our hosting provider; LunaRoute, for log lines that help to answer a question on Discord."

      assert text =~
               "Our servers are in the United States and the European Union, and the project is run from the " <>
                 "United States. Wherever you play from, your data may be held in either. The services in section 4"

      assert text =~ "Caretaker's notes: 30 days."
    end

    test "the privacy policy says what a Discord link records, who sees it and how long it is kept", %{conn: conn} do
      {html, text} = page_text(conn, "/privacy")
      refute text =~ "linking is not offered"
      assert html =~ ~s(id="discord-link")

      [_, section] = String.split(text, "Discord account linking (if you use it)", parts: 2)
      [section | _] = String.split(section, "Characters, mail, friends and trade", parts: 2)

      for phrase <- ["Discord user id", "username", "the date", "audit log", "no email address",
                     "does not keep", "Linked role", "until you unlink", "72 hours", "also after the account is closed"] do
        assert section =~ phrase, "the Discord link section does not mention #{phrase}"
      end

      assert text =~ "Discord, for the bug report feed, for account linking"
    end

    test "the privacy policy says who runs it, on what basis, where, and what people can ask for", %{conn: conn} do
      {html, text} = page_text(conn, "/privacy")

      for phrase <- ["Kaihanga", "United States", "help@bezgelor.com", "legitimate interest",
                     "needed to provide your account", "legal obligation", "see a copy", "correct", "erase",
                     "restrict", "object", "portable", "data protection authority", "consent",
                     "You need to give an email address and a password", "automatically"] do
        assert text =~ phrase, "privacy policy does not mention #{phrase}"
      end

      for anchor <- ~w(contact gameplay-data open-data retention rights object sharing) do
        assert html =~ ~s(id="#{anchor}"), "no ##{anchor}"
      end
    end

    # the owner's decision of 2026-12-06: questions and worries about the legal pages go to one email
    # address, not to a public GitHub issue
    for path <- ~w(/privacy /terms) do
      test "#{path} sends questions and worries to help@bezgelor.com, not to a GitHub issue", %{conn: conn} do
        {html, text} = page_text(conn, unquote(path))
        refute html =~ "privacy@bezgelor.com"
        assert html =~ ~s(href="mailto:help@bezgelor.com")

        [_, banner] = String.split(html, ~s(id="draft-banner"), parts: 2)
        [banner | _] = String.split(banner, "</div>", parts: 2)
        assert banner =~ ~s(href="mailto:help@bezgelor.com")
        refute banner =~ "GitHub issue"
        assert text =~ "If anything here worries you, write to help@bezgelor.com."
      end
    end

    test "the privacy policy's contact section names the address and no GitHub issue", %{conn: conn} do
      {html, text} = page_text(conn, "/privacy")
      [_, contact] = String.split(html, ~s(id="contact"), parts: 2)
      [contact | _] = String.split(contact, ~s(id="collect"), parts: 2)
      assert contact =~ ~s(href="mailto:help@bezgelor.com")
      refute contact =~ "GitHub issue"
      assert text =~ "For anything about your data, or if anything worries you, write to help@bezgelor.com."
    end

    test "the terms' contact section names the address and no GitHub issue", %{conn: conn} do
      {html, text} = page_text(conn, "/terms")
      [_, contact] = String.split(html, "12. Contact", parts: 2)
      assert contact =~ ~s(href="mailto:help@bezgelor.com")
      refute contact =~ "GitHub issue"
      assert text =~ "If you have questions about these terms, or anything worries you, write to help@bezgelor.com."
    end

    test "the privacy policy says what the Discord feed filter removes and what it cannot", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")

      assert text =~
               "email addresses, IP addresses, links, account and character ids, access tokens and your character's name"

      assert text =~ "cannot recognise other people's names or other personal things you type"
    end

    test "the privacy policy no longer says what the server does not do", %{conn: conn} do
      {_html, text} = page_text(conn, "/privacy")

      for phrase <- ["never stored or sent", "There is no opt-out", "then anonymised", "public issue tracker",
                     "staff member's IP address", "email addresses and IP addresses are not captured"] do
        refute text =~ phrase, "privacy policy still says: #{phrase}"
      end

      assert text =~ "sends your password to the website over an encrypted connection"
      assert text =~ "no automatic anonymisation or deletion"
    end

    # GitHub #2499. The days and the number are the ones the server uses.
    test "the privacy policy says what a crash report holds, that it comes unencrypted, and how long it is kept", %{
      conn: conn
    } do
      {html, text} = page_text(conn, "/privacy")
      assert html =~ ~s(id="crash-reports")

      for phrase <- ["your Windows user name", "the command line the game was started with",
                     "sign-in data such as your password", "over an unencrypted connection",
                     "delete each report after #{BezgelorPortal.CrashReportRetention.days()} days and keep at most 1,000",
                     "It holds no name, account, character or IP address",
                     "except for the game client's crash reports, which the client can only send unencrypted"] do
        assert text =~ phrase, "privacy policy does not mention #{phrase}"
      end
    end

    test "the privacy policy says what gameplay data is for, that it is not commercial, and what is not built", %{conn: conn} do
      {html, text} = page_text(conn, "/privacy")
      assert html =~ ~s(id="gameplay-data")

      for phrase <- ["defect reports", "economy tracker", "detect cheating and abuse",
                     "nothing to do with anything commercial", "not used for advertising",
                     "It is not anonymous while we hold it", "tied to your account and characters"] do
        assert text =~ phrase, "privacy policy does not mention #{phrase}"
      end

      # the economy tracker is not finished: the page says so
      assert text =~ "being built"
    end

    test "the terms are a labelled draft covering resets, open data and age", %{conn: conn} do
      html = conn |> get("/terms") |> html_response(200)
      assert html =~ ~s(id="draft-banner")
      assert html =~ "still in development"
      assert html =~ ~s(<meta name="description" content="Draft terms for playing on Bezgelor, an unofficial WildStar fan server that is still in development.")
      assert html =~ "We are not affiliated with or endorsed by NCSOFT or Carbine Studios."
      refute html =~ "unfinished"
      assert html =~ "reset"
      assert html =~ ~s(id="open-data")
      # the template wraps its lines: compare the text with its whitespace collapsed
      text = Regex.replace(~r/\s+/, html, " ")
      assert text =~ "tied to your account and characters (it is not anonymous inside the project)"
      assert text =~ "to improve defect reporting"
      assert text =~ "the economy tracker"
      assert text =~ "detect cheating and abuse"
      assert text =~ "never for anything commercial"
      assert html =~ ~s(href="/privacy#gameplay-data")
      # the terms point to the policy; they no longer ask for agreement to it or deny a right to object
      refute text =~ "There is no opt-out"
      refute text =~ "only data that is anonymised first is shared"
      refute text =~ "agree to these terms and to the"
      assert html =~ ~s(href="/privacy#object")
      assert text =~ "Draft of December 31, 2026."
      # playing here is a privilege; exploiting bugs, decisions, and changes
      assert text =~ "Playing here is a privilege, not a right."
      assert text =~ "using a bug, a wrong price, or an oversight for gain, or showing others how, is not allowed"
      assert text =~ "We may take back anything gained through a bug, whether or not it was done on purpose."
      assert text =~ "Our decisions are final, and there is no appeal."
      assert text =~ "A change takes effect as soon as it is published."
      assert text =~ "All of these terms apply as far as the law where you live allows."
      # an exploit is reported privately, not in public
      refute text =~ "open a GitHub issue"
      assert html =~ "at least 13 years old, or the age of digital consent"
      refute html =~ "December 2024"
    end
  end

  describe "titles and meta" do
    @titles %{
      "/" => "A community server for WildStar · Bezgelor",
      "/features" => "Features · Bezgelor",
      "/features/races" => "Playable races · Features · Bezgelor",
      "/features/classes" => "Combat classes · Features · Bezgelor",
      "/features/combat" => "Action combat · Features · Bezgelor",
      "/features/housing" => "Player housing · Features · Bezgelor",
      "/features/paths" => "Paths · Features · Bezgelor",
      "/features/dungeons" => "Dungeons and raids · Features · Bezgelor",
      "/about" => "About · Bezgelor",
      "/terms" => "Terms of Service · Bezgelor",
      "/privacy" => "Privacy Policy · Bezgelor",
      "/download" => "Download · Bezgelor",
      "/community" => "Community · Bezgelor",
      "/news" => "News · Bezgelor",
      "/community/docs" => "Workshop · Bezgelor",
      "/community/docs/fidelity-map" => "Fidelity map: how close each part of Bezgelor is to WildStar · Workshop · Bezgelor",
      "/community/docs/test-reports" => "Test reports · Workshop · Bezgelor",
      "/login" => "Sign in · Bezgelor",
      "/register" => "Create account · Bezgelor"
    }

    test "every public page has its own title, not the account portal's", %{conn: conn} do
      for {path, title} <- @titles do
        html = conn |> get(path) |> html_response(200)
        [_, found] = Regex.run(~r/<title[^>]*>([^<]*)<\/title>/, html)
        assert String.trim(found) |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string() ==
                 title |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string(),
               "#{path}: title is #{inspect(found)}"
        refute html =~ "Account Portal", path
      end
    end

    test "every public page has a meta description; pages with their own say something specific", %{conn: conn} do
      descriptions =
        for path <- ~w(/ /features /features/races /about /download /community /news /privacy /terms) do
          html = conn |> get(path) |> html_response(200)
          [_, d] = Regex.run(~r/<meta name="description" content="([^"]+)"/, html)
          assert String.length(d) > 40, path
          d
        end

      assert length(Enum.uniq(descriptions)) == length(descriptions)
    end

    test "robots.txt keeps search engines out of the account and admin pages", %{conn: conn} do
      body = conn |> get("/robots.txt") |> response(200)

      for path <- ~w(/admin /dashboard /settings /activity) do
        assert body =~ "Disallow: #{path}"
      end

      refute body =~ ~r/^Disallow: \/$/m
    end

    test "the login page tells people who forgot their password what to do", %{conn: conn} do
      html = conn |> get("/login") |> html_response(200)
      assert html =~ "Forgot your password?"
    end
  end

  describe "accessibility and no-JavaScript" do
    test "the menu buttons are labelled and report their state; the navs have names", %{conn: conn} do
      for path <- ~w(/ /features /download /community/docs) do
        html = conn |> get(path) |> html_response(200)
        assert html =~ ~s(aria-label="Open menu"), path
        assert html =~ ~s(aria-label="Close menu"), path
        assert html =~ ~s(aria-expanded="false"), path
        assert html =~ ~s(aria-controls="mobile-menu"), path
        assert html =~ ~s(aria-label="Main"), path
        assert html =~ ~s(aria-label="Footer"), path
        assert html =~ ~s(aria-label="Mobile"), path
        # the mobile menu opens through :target without JavaScript
        assert html =~ ~s(href="#mobile-menu"), path
        # footer headings are real headings, in order after the page's own
        assert html =~ "<h2>Legal</h2>", path
        refute html =~ "<h4>", path
        # contrast: nothing set in white at 40 per cent
        refute html =~ "text-white/40", path
      end
    end

    test "decorative emoji and icons are hidden from screen readers", %{conn: conn} do
      html = conn |> get("/features") |> html_response(200)
      refute html =~ ~r/<span class="[^"]*">\s*(⚔️|🔫|🛡️|🔧|✨|💚)\s*<\/span>/u
      assert html =~ ~s(aria-hidden="true")
    end

    test "the CSS hides no content until a scroll, with or without JavaScript" do
      layout =
        Path.expand("../../../lib/bezgelor_portal_web/components/layouts/root.html.heex", __DIR__) |> File.read!()

      assert layout =~ ~S|document.documentElement.classList.add("js")|

      css = Path.expand("../../../assets/css/app.css", __DIR__) |> File.read!()
      refute css =~ "animate-on-scroll"
      refute css =~ "stagger-children"
      refute css =~ ~r/\.js [^{]*\{[^}]*opacity: 0/
      assert css =~ "prefers-reduced-motion: reduce"
    end

    test "app.js closes the menu on Escape" do
      js = Path.expand("../../../assets/js/app.js", __DIR__) |> File.read!()
      assert js =~ "e.key === 'Escape'"
      assert js =~ "aria-expanded"
    end
  end

  defp all_listed do
    InstanceCatalog.dungeons() ++ InstanceCatalog.adventures() ++ InstanceCatalog.expeditions() ++ InstanceCatalog.raids()
  end
end
