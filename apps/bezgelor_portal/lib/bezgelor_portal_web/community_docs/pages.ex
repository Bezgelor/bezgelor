defmodule BezgelorPortalWeb.CommunityDocs.Pages do
  @moduledoc false
  # The allowlist of Workshop pages: which files below docs/community are
  # published, at which slug, in which group, and with which summary. Read at
  # build time by CommunityDocs.Build (to render the pages) and by
  # BezgelorPortalWeb.CommunityDocs.Markdown (to rewrite links between them), so
  # it is a module of its own, compiled before both.
  #
  # To publish a page: write the Markdown file and add an entry here. `nav`
  # puts it in the Community menu of the site's top navigation; pages of a
  # `series` get "previous / next" links in the order they are listed.
  # `gettext_noop` marks a label of the menu for translation (docs/design/site-languages.md).
  use Gettext, backend: BezgelorPortalWeb.Gettext

  @groups [
    {:community, gettext_noop("Community")},
    {:testing, gettext_noop("How we test")},
    {:built, gettext_noop("How Bezgelor works")},
    {:fidelity, gettext_noop("How close to WildStar")},
    {:hosting, gettext_noop("Run your own")}
  ]

  @pages [
    %{
      slug: "testing-status",
      file: "testing-status.md",
      group: :testing,
      nav: gettext_noop("Testing status"),
      summary:
        "What has and has not been tested for release 1.0: the levelling evidence and the confirming runs against the release bar, with the bug budget, the open known issues, the status of each platform, and how to help test."
    },
    %{
      slug: "roadmap",
      file: "roadmap.md",
      group: :community,
      nav: gettext_noop("Roadmap"),
      summary:
        "What has been validated, what is being tested now and what comes next: the milestones of levels 1 to 30 and beyond, PvP in parallel, and how the states are derived from the test reports."
    },
    %{
      slug: "coverage-matrix",
      file: "coverage-matrix.md",
      group: :testing,
      nav: gettext_noop("Coverage matrix"),
      summary:
        "Every quest on the 1 to 15 path against every class and faction: which test runs have completed it, which found a blocker, and which have not reached it. Detailed evidence, not the release bar; it lists the known broken quests (bug budget)."
    },
    %{
      slug: "architecture",
      file: "architecture/README.md",
      group: :built,
      series: :architecture,
      nav: gettext_noop("Architecture walkthrough"),
      summary:
        "A tour of the server, following a player from launching the client to fighting in a zone: the parts, how they talk, and where each one lives in the code."
    },
    %{
      slug: "architecture-logging-in",
      file: "architecture/1-logging-in.md",
      group: :built,
      series: :architecture,
      summary:
        "Part 1 of the walkthrough: the login server, the realm server and character select."
    },
    %{
      slug: "architecture-the-wire",
      file: "architecture/2-the-wire.md",
      group: :built,
      series: :architecture,
      summary:
        "Part 2: how bytes become packets and packets become actions, and how the real client checks our packets."
    },
    %{
      slug: "architecture-into-the-world",
      file: "architecture/3-into-the-world.md",
      group: :built,
      series: :architecture,
      summary: "Part 3: the world server, zone instances, entities and movement."
    },
    %{
      slug: "architecture-fighting",
      file: "architecture/4-fighting.md",
      group: :built,
      series: :architecture,
      summary: "Part 4: spells, telegraphs, creatures, death, loot and quests."
    },
    %{
      slug: "architecture-behind-the-scenes",
      file: "architecture/5-behind-the-scenes.md",
      group: :built,
      series: :architecture,
      summary:
        "Part 5: the game data in memory, the database, the event system and the website with its admin pages."
    },
    %{
      slug: "why-elixir",
      file: "why-elixir.md",
      group: :built,
      nav: gettext_noop("Why Elixir & OTP"),
      summary:
        "Why the server is written in Elixir: processes, message passing, supervision, binary pattern matching and in-memory tables, and how each shows up in Bezgelor."
    },
    %{
      slug: "how-we-work",
      file: "how-we-work.md",
      group: :built,
      nav: gettext_noop("How we work"),
      summary:
        "How a change travels from a player's report to a published test result: written specs, isolated branches, independent review, seven layers of testing and honest labels."
    },
    %{
      slug: "glossary",
      file: "glossary.md",
      group: :built,
      nav: gettext_noop("Glossary"),
      summary:
        "The words used on these pages, from Elixir and OTP (process, GenServer, supervisor, ETS) to WildStar and Bezgelor (realm, zone instance, opcode, telegraph)."
    },
    %{
      slug: "fidelity-map",
      file: "fidelity-map.md",
      group: :fidelity,
      nav: gettext_noop("Fidelity map"),
      summary:
        "Every game system and zone rated on one scale (Unbuilt, Working, Complete, Checked), with the evidence and what it takes to go further."
    },
    %{
      slug: "wildstar-delta",
      file: "wildstar-delta.md",
      group: :fidelity,
      nav: gettext_noop("Where we differ"),
      summary:
        "Where Bezgelor differs from retail WildStar, and how sure we are of each piece of data."
    },
    %{
      slug: "ground-truth",
      file: "ground-truth.md",
      group: :fidelity,
      nav: gettext_noop("Ground truth"),
      summary:
        "What still exists of how retail WildStar behaved, what each source can settle, and how to help with footage, memory or a citation."
    },
    %{
      slug: "ground-truth-reconciliation",
      file: "ground-truth-reconciliation.md",
      group: :fidelity,
      nav: gettext_noop("Our data against retail"),
      summary:
        "Our creature, vendor, drop and quest data compared with the facts harvested from archived retail sources: confirmed, contradicted, filled."
    },
    %{
      slug: "semantic-registry",
      file: "semantic-registry.md",
      group: :fidelity,
      nav: gettext_noop("Semantic registry"),
      summary:
        "What each quest objective type and prerequisite field means, how sure we are, and how much of the real data our code handles without special cases."
    },
    %{
      slug: "on-fidelity",
      file: "on-fidelity.md",
      group: :fidelity,
      nav: gettext_noop("On fidelity"),
      summary:
        "Our view of a community essay on AI and MMO emulation, where it applies to us, and what we are doing about fidelity."
    },
    %{
      slug: "status",
      file: "status.md",
      group: :testing,
      nav: gettext_noop("Where we stand"),
      summary:
        "How much of levels 1 to 15, the end-to-end tested part of release 1.0, worked in the published quest tests, zone by zone, with their dates: what is ready, what stopped, and what is not done yet."
    },
    %{
      slug: "engineering-notes",
      file: "engineering-notes.md",
      group: :testing,
      nav: gettext_noop("Engineering notes"),
      summary:
        "Short, dated results from the project's engineering, testing and research work: what was tried, what was found, what it costs and what was decided."
    },
    %{
      slug: "instance-testing",
      file: "instance-testing.md",
      group: :testing,
      nav: gettext_noop("Instances and bosses"),
      summary:
        "How instances and bosses are built, tested headless, tuned and compared with retail, and the results for every boss."
    },
    %{
      slug: "levelling",
      file: "levelling.md",
      group: :testing,
      nav: gettext_noop("Levelling tests"),
      summary:
        "How we test levelling: the headless day-one runs, their leaderboards, records and fun facts, rebuilt from the published reports."
    },
    %{
      slug: "levelling-warrior",
      file: "levelling/warrior.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the warrior: its latest results, its abilities and what stops it."
    },
    %{
      slug: "levelling-engineer",
      file: "levelling/engineer.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the engineer: its latest results, its abilities and what stops it."
    },
    %{
      slug: "levelling-esper",
      file: "levelling/esper.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the esper: its latest results, its abilities and what stops it."
    },
    %{
      slug: "levelling-medic",
      file: "levelling/medic.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the medic: its latest results, its abilities and what stops it."
    },
    %{
      slug: "levelling-spellslinger",
      file: "levelling/spellslinger.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the spellslinger: its latest results, its abilities and what stops it."
    },
    %{
      slug: "levelling-stalker",
      file: "levelling/stalker.md",
      group: :testing,
      series: :levelling,
      summary:
        "Every day-one run of the stalker: its latest results, its abilities and what stops it."
    },
    %{
      slug: "self-hosting",
      file: "self-hosting/README.md",
      group: :hosting,
      series: :self_hosting,
      nav: gettext_noop("Running a server"),
      summary:
        "How to run a Bezgelor server of your own: what you need, the game data from your own client, configuration, the database, connecting a client and making yourself an administrator."
    },
    %{
      slug: "self-hosting-admin-commands",
      file: "self-hosting/admin-commands.md",
      group: :hosting,
      series: :self_hosting,
      nav: gettext_noop("Admin commands"),
      summary:
        "Every in-game admin (GM) command, by area, with who may use them and how to give an account the rights."
    },
    %{
      slug: "linux-client",
      file: "linux-client.md",
      group: :hosting,
      summary:
        "Running your own WildStar client on Linux through Proton and umu-launcher: the recipe, the 32-bit libraries, the launch script, and what has and has not been checked."
    },
    %{
      slug: "steam-deck",
      file: "steam-deck.md",
      group: :hosting,
      summary:
        "Untested. Running your own WildStar client on a Steam Deck through Proton: setup steps for Desktop Mode and Game Mode, a controller layout, troubleshooting and a tester checklist."
    },
    %{
      slug: "macos",
      file: "macos.md",
      group: :hosting,
      summary:
        "In testing. Running your own WildStar client on a Mac through Wine with DXVK: an installer script and application, CrossOver and Apple's Game Porting Toolkit as alternatives, troubleshooting and a tester checklist."
    }
  ]

  @doc "The groups, in display order: `{key, title}`."
  def groups, do: @groups

  @doc "Every published page, in display order."
  def all, do: @pages

  @doc "File below docs/community => slug, for link rewriting."
  def routes, do: Map.new(@pages, &{&1.file, &1.slug})
end
