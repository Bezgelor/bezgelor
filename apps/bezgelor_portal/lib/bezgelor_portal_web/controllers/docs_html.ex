defmodule BezgelorPortalWeb.DocsHTML do
  @moduledoc """
  Pages rendered by DocsController: the community documents index, a rendered
  document and the test report index, plus the pieces the Help pages share
  with them (the page header with its breadcrumb, and the document styles).
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.CommunityDocs

  embed_templates "docs_html/*"

  @doc """
  The header of a document page: a compact hero band, like the site's other
  sub-pages, with the breadcrumb above the title. It starts below the logo
  that hangs from the top navigation, so nothing sits underneath it.
  """
  attr :title, :string, required: true
  attr :trail, :list, required: true, doc: "`[{label, path}]`, the pages above this one"
  attr :subtitle, :string, default: nil

  def doc_hero(assigns) do
    ~H"""
    <section class="hero-gaming hero-sub gaming-bg-hero doc-hero">
      <div class="hero-gaming-content">
        <.breadcrumb trail={@trail} />
        <h1 id={CommunityDocs.Markdown.heading_slug(@title)} class="hero-gaming-title text-white">
          {@title}
        </h1>
        <p :if={@subtitle} class="hero-gaming-subtitle">{@subtitle}</p>
      </div>
    </section>
    """
  end

  @doc "A breadcrumb trail: `[{label, path}]`, each a link to a page above this one."
  attr :trail, :list, required: true

  def breadcrumb(assigns) do
    ~H"""
    <nav aria-label="Breadcrumb" class="doc-breadcrumb">
      <ol>
        <li :for={{label, path} <- @trail}><a href={path}>{label}</a></li>
      </ol>
    </nav>
    """
  end

  @doc "The contents of a series (the architecture walkthrough), folded, with the current part marked."
  attr :series, :map, required: true

  def series_contents(assigns) do
    ~H"""
    <details class="doc-series">
      <summary>
        <span>Walkthrough contents</span>
        <span class="doc-series-count">Part {@series.index} of {length(@series.pages) - 1}</span>
      </summary>
      <ol>
        <li :for={{p, i} <- Enum.with_index(@series.pages)}>
          <a href={~p"/community/docs/#{p.slug}"} aria-current={if i == @series.index, do: "page"}>
            {if i == 0, do: "Overview", else: p.title}
          </a>
        </li>
      </ol>
    </details>
    """
  end

  @doc "Previous and next links at the end of a series page."
  attr :series, :map, required: true

  def series_pager(assigns) do
    ~H"""
    <nav class="doc-pager" aria-label="Walkthrough">
      <a
        :if={@series.prev}
        href={~p"/community/docs/#{@series.prev.slug}"}
        class="card-gaming doc-pager-prev"
      >
        <span class="doc-pager-label">Previous</span>
        <span class="doc-pager-title">{@series.prev.title}</span>
      </a>
      <a
        :if={@series.next}
        href={~p"/community/docs/#{@series.next.slug}"}
        class="card-gaming doc-pager-next"
      >
        <span class="doc-pager-label">Next</span>
        <span class="doc-pager-title">{@series.next.title}</span>
      </a>
    </nav>
    """
  end

  @doc """
  The subtitle of a page of the architecture walkthrough ("Architecture walkthrough,
  part 2 of 5"), or nil: the other series have no numbered parts.
  """
  def series_subtitle(nil), do: nil
  def series_subtitle(%{index: 0}), do: nil

  def series_subtitle(%{index: i, pages: [%{series: :architecture} | _] = pages}),
    do: "Architecture walkthrough, part #{i} of #{length(pages) - 1}"

  def series_subtitle(_series), do: nil

  @doc """
  A rendered document without its first `<h1>`: the page header shows the title
  (with the same id, so links to it still land).
  """
  def without_title(html),
    do: String.replace(html, ~r/\A\s*<h1\b[^>]*>.*?<\/h1>/s, "", global: false)

  @doc "A state or status as a CSS key: \"in progress\" becomes \"in-progress\"."
  def roadmap_key(text), do: text |> String.downcase() |> String.replace(" ", "-")

  @doc "The tracks in display order, each with its milestones: `[{key, label, milestones}]`."
  def tracks(%{tracks: tracks, milestones: milestones}) do
    for {key, label} <- Enum.sort_by(tracks, fn {k, _} -> k != :pve end) do
      name = Atom.to_string(key)
      {name, label, Enum.filter(milestones, &(&1.track == name))}
    end
  end

  @doc "The label of a track (\"Levels and content\")."
  def track_label(%{tracks: tracks}, key), do: Map.fetch!(tracks, String.to_existing_atom(key))

  @doc "The level-track milestones, in order (the poster's columns)."
  def pve_milestones(%{milestones: milestones}), do: Enum.filter(milestones, &(&1.track == "pve"))

  @doc "The parallel-track milestones, in order (the poster's lane)."
  def pvp_milestones(%{milestones: milestones}), do: Enum.filter(milestones, &(&1.track == "pvp"))

  @doc "The stage word of the poster's axis: Done, Now, Next, Later, In parallel, or the release state."
  def stage_band(%{stage: "release", status: "reached"}), do: "Release 1.0"
  def stage_band(%{stage: "release"}), do: "Release 1.0 candidate"
  def stage_band(%{stage: "done"}), do: "Done"
  def stage_band(%{stage: "current"}), do: "Now"
  def stage_band(%{stage: "next"}), do: "Next"
  def stage_band(%{stage: "parallel"}), do: "In parallel"
  def stage_band(%{stage: "later"}), do: "Later"

  @doc "The width of a poster column, relative to the others: the current stage is wider."
  def column_weight(%{stage: "current"}), do: "1.5"
  def column_weight(_milestone), do: "1"

  @doc "The extra class of a poster column: the current stage, or the release trophy."
  def column_class(%{stage: "current"}, _release_id), do: "rm-col-current"
  def column_class(%{id: id}, id), do: "rm-col-trophy"
  def column_class(_milestone, _release_id), do: nil

  @doc "The share of a milestone's checklist that is validated, as a whole number."
  def percent(%{validated: _, total: 0}), do: 0
  def percent(%{validated: v, total: t}), do: round(v * 100 / t)

  @doc "A count of a milestone's progress as a share of its checklist, as a whole number (0 without items)."
  def share(%{total: 0}, _key), do: 0
  def share(%{total: t} = progress, key), do: round(Map.fetch!(progress, key) * 100 / t)

  @doc "Whether a poster chip is a level (its label is a number): levels get the compact chip."
  def level_chip?(%{label: label}), do: String.match?(label, ~r/\A\d+\z/)

  @doc "The state of a milestone's progress in words, for the progress bar's accessible name (no counts)."
  def status_words(%{
        progress: %{total: t, validated: v, "played through": pt, simulated: s, "in progress": p}
      }) do
    cond do
      t > 0 and v == t -> "validated"
      t > 0 and v + pt == t -> "played through"
      t > 0 and v + pt + s == t -> "simulated"
      v + pt + s + p > 0 -> "in progress"
      true -> "not yet tested"
    end
  end

  # Index helpers: a series shows as one card (its first page) listing its parts.
  defp series_start?(page, pages), do: hd(series_parts(page, pages)).slug == page.slug
  defp series_parts(page, pages), do: Enum.filter(pages, &(&1.series == page.series))

  @doc "Styles for rendered Markdown (the site has no typography plugin) and its diagrams."
  def doc_styles(assigns) do
    ~H"""
    <style>
      .doc-prose { color: rgb(255 255 255 / 0.78); line-height: 1.7; overflow-wrap: break-word; }
      .doc-prose h1 { font-size: 2rem; font-weight: 700; color: #fff; margin: 0 0 1rem; }
      .doc-prose h2 { font-size: 1.5rem; font-weight: 700; color: #fff; margin: 2.5rem 0 0.75rem; }
      .doc-prose h3 { font-size: 1.2rem; font-weight: 700; color: var(--gaming-cyan); margin: 1.75rem 0 0.5rem; }
      .doc-prose h4 { font-weight: 700; color: #fff; margin: 1.25rem 0 0.4rem; }
      .doc-prose p, .doc-prose ul, .doc-prose ol, .doc-prose pre { margin: 0 0 1rem; }
      .doc-prose ul { list-style: disc; padding-left: 1.5rem; }
      .doc-prose ol { list-style: decimal; padding-left: 1.5rem; }
      .doc-prose li { margin-bottom: 0.35rem; }
      .doc-prose a { color: var(--gaming-cyan); text-decoration: underline; }
      .doc-prose img[src$="/images/github-mark.svg"] { display: inline; height: 1em; width: auto; vertical-align: -0.125em; opacity: 0.85; }
      .doc-prose code { background: rgb(255 255 255 / 0.08); padding: 0.1rem 0.35rem; border-radius: 4px; font-size: 0.9em; }
      .doc-prose pre { background: rgb(0 0 0 / 0.4); padding: 1rem; border-radius: 6px; overflow-x: auto; }
      .doc-prose pre code { background: none; padding: 0; }
      .doc-prose table { display: block; overflow-x: auto; border-collapse: collapse; margin: 0 0 1.25rem; font-size: 0.9rem; }
      .doc-prose th, .doc-prose td { border: 1px solid rgb(255 255 255 / 0.15); padding: 0.4rem 0.6rem; text-align: left; vertical-align: top; }
      .doc-prose th { background: rgb(255 255 255 / 0.06); color: #fff; }
      .doc-prose blockquote { border-left: 3px solid var(--gaming-cyan); padding-left: 1rem; color: rgb(255 255 255 / 0.65); }

      /* Page header and breadcrumb */
      .doc-hero .hero-gaming-content { max-width: 56rem; }
      .doc-breadcrumb ol { display: flex; flex-wrap: wrap; justify-content: center; gap: 0.25rem 0.5rem; margin: 0 0 0.75rem; padding: 0; list-style: none; font-size: 0.8rem; font-weight: 600; letter-spacing: 0.08em; text-transform: uppercase; }
      .doc-breadcrumb li + li::before { content: "/"; margin-right: 0.5rem; color: rgb(255 255 255 / 0.35); }
      .doc-breadcrumb a { color: rgb(255 255 255 / 0.6); text-decoration: none; }
      .doc-breadcrumb a:hover, .doc-breadcrumb a:focus-visible { color: var(--gaming-cyan); }

      /* Workshop index */
      .workshop-group-title { font-size: 0.85rem; font-weight: 700; letter-spacing: 0.12em; text-transform: uppercase; color: var(--gaming-cyan); margin-bottom: -0.5rem; scroll-margin-top: 6rem; }
      .workshop-group { scroll-margin-top: 6rem; }
      .workshop-series { list-style: decimal; padding-left: 1.4rem; color: rgb(255 255 255 / 0.5); columns: 2 16rem; column-gap: 2rem; }
      .workshop-series li { margin-bottom: 0.3rem; break-inside: avoid; }
      .workshop-series a { color: rgb(255 255 255 / 0.85); }
      .workshop-series a:hover, .workshop-series a:focus-visible { color: var(--gaming-cyan); text-decoration: underline; }

      /* Series contents and pager */
      .doc-series { border: 1px solid rgb(0 240 255 / 0.2); border-radius: 8px; background: var(--gaming-bg-card); margin: 0 0 2rem; }
      .doc-series summary { display: flex; justify-content: space-between; gap: 1rem; padding: 0.75rem 1rem; cursor: pointer; font-weight: 600; color: #fff; }
      .doc-series summary:focus-visible { outline: 2px solid var(--gaming-cyan); outline-offset: 2px; border-radius: 8px; }
      .doc-series-count { color: rgb(255 255 255 / 0.55); font-weight: 400; }
      .doc-series ol { list-style: decimal; margin: 0; padding: 0 1rem 1rem 2.5rem; }
      .doc-series li { margin: 0.3rem 0; }
      .doc-series a { color: rgb(255 255 255 / 0.8); }
      .doc-series a:hover, .doc-series a:focus-visible { color: var(--gaming-cyan); text-decoration: underline; }
      .doc-series a[aria-current="page"] { color: var(--gaming-cyan); font-weight: 600; }
      .doc-pager { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 1rem; margin-top: 3rem; }
      .doc-pager a { display: block; padding: 1rem 1.25rem; }
      .doc-pager-next { text-align: right; grid-column: -2; }
      .doc-pager-label { display: block; font-size: 0.75rem; font-weight: 700; letter-spacing: 0.1em; text-transform: uppercase; color: var(--gaming-cyan); }
      .doc-pager-title { display: block; color: #fff; font-weight: 600; margin-top: 0.25rem; }

      /* Diagrams: inline SVG; the colours come from the site's tokens. On a
         narrow screen the diagram keeps a legible size and scrolls sideways
         inside its own box; the page itself never scrolls sideways. */
      .doc-diagram { margin: 1.5rem 0 2rem; }
      .doc-diagram-scroll { overflow-x: auto; border: 1px solid rgb(0 240 255 / 0.2); border-radius: 8px; background: var(--gaming-bg-darker); }
      .doc-diagram-scroll:focus-visible { outline: 2px solid var(--gaming-cyan); outline-offset: 2px; }
      .doc-diagram svg { display: block; width: 100%; min-width: 40rem; height: auto; font-family: inherit; }
      .doc-diagram .dg-bg { fill: var(--gaming-bg-darker); }
      .doc-diagram .dg-box { fill: var(--gaming-bg-card); stroke: rgb(0 240 255 / 0.55); }
      .doc-diagram .dg-box-alt { fill: var(--gaming-bg-card); stroke: rgb(255 0 170 / 0.6); }
      .doc-diagram .dg-box-ext { fill: transparent; stroke: rgb(255 255 255 / 0.4); stroke-dasharray: 5 4; }
      .doc-diagram .dg-group { fill: rgb(0 240 255 / 0.04); stroke: rgb(0 240 255 / 0.25); stroke-dasharray: 6 4; }
      .doc-diagram .dg-label { fill: #fff; }
      .doc-diagram .dg-sub { fill: rgb(255 255 255 / 0.65); }
      .doc-diagram .dg-head { fill: var(--gaming-cyan); }
      .doc-diagram .dg-head-alt { fill: var(--gaming-magenta); }
      .doc-diagram .dg-arrow { stroke: var(--gaming-cyan); }
      .doc-diagram .dg-arrow-alt { stroke: var(--gaming-magenta); }
      .doc-diagram .dg-arrow-dim { stroke: rgb(255 255 255 / 0.45); }
      .doc-diagram .dg-tip { fill: var(--gaming-cyan); }
      .doc-diagram .dg-tip-alt { fill: var(--gaming-magenta); }
      .doc-diagram .dg-tip-dim { fill: rgb(255 255 255 / 0.45); }
      .doc-diagram .dg-note { fill: rgb(255 255 255 / 0.55); font-style: italic; }
    </style>
    """
  end
end
