defmodule BezgelorPortalWeb.CommunityDocs do
  @moduledoc """
  The public community documents: an allowlist of `docs/community` pages and
  the Markdown reports in `docs/community/test-reports/`, rendered to HTML
  (Earmark) by the `community_docs` Mix compiler into `priv/community_docs/`
  (`BezgelorPortalWeb.CommunityDocs.Build`) and read from there on use.

  The HTML is not compiled into this module: embedding about 60 MB of
  documents in one module needed several GB to compile and rebuilt all of it
  for a one-line edit. Now the compiler renders only the files that changed,
  and this module holds just the allowlist. Each file is cached in
  `:persistent_term` keyed on its path and modification time, so a re-rendered
  page (a hot deploy, or a new release whose code path is switched) is served
  from the next request on, without a restart and without loading a module.
  The site needs no access to the repository at runtime.

  Only these files are ever read: the pages in `Pages` and the `*.md` files
  directly inside `test-reports/` (not `README.md`, which is the index text).
  Links between them are rewritten to the site's routes; every other relative
  link points at the file in the GitHub repository.
  """

  use Gettext, backend: BezgelorPortalWeb.Gettext

  alias BezgelorPortalWeb.CommunityDocs.Markdown

  alias BezgelorPortalWeb.CommunityDocs.Pages

  # The allowlist (slug, file, group, summary, menu label): CommunityDocs.Pages.
  @pages Pages.all()

  # -- the rendered files -------------------------------------------------------------------------

  defp dir, do: Application.app_dir(:bezgelor_portal, "priv/community_docs")

  # The content of a rendered file, decoded by `decode`; cached while its modification time is the same.
  defp cached(rel, decode) do
    path = Path.join(dir(), rel)

    mtime =
      case File.stat(path, time: :posix) do
        {:ok, %{mtime: mtime, size: size}} -> {mtime, size}
        {:error, reason} -> raise_missing(path, reason)
      end

    key = {__MODULE__, path}

    case :persistent_term.get(key, nil) do
      {^mtime, value} ->
        value

      _ ->
        value = path |> File.read!() |> decode.()
        :persistent_term.put(key, {mtime, value})
        value
    end
  end

  defp raise_missing(path, reason) do
    raise "community docs file #{path} is missing (#{:file.format_error(reason)}); " <>
            "it is rendered by the community_docs compiler: run `mix compile`"
  end

  defp index, do: cached("index.etf", &:erlang.binary_to_term/1)

  defp html(rel), do: cached(rel, & &1)

  defp pages_data do
    titles = index().titles

    for page <- @pages do
      page
      |> Map.put_new(:series, nil)
      |> Map.put_new(:nav, nil)
      |> Map.put(:title, titles[page.slug])
    end
  end

  defp with_html(page), do: Map.put(page, :html, html("pages/#{page.slug}.html"))

  defp reports_data, do: index().reports

  @doc "The allowlisted pages: slug, title, summary, group, series, menu label and HTML."
  def pages, do: Enum.map(pages_data(), &with_html/1)

  @doc "A page by slug, or nil."
  def page(slug) do
    case Enum.find(pages_data(), &(&1.slug == slug)) do
      nil -> nil
      page -> with_html(page)
    end
  end

  @group_titles Map.new(Pages.groups())

  @doc "The pages by group, in display order: `[{title, pages}]` (pages without HTML)."
  def groups do
    for {key, title} <- Pages.groups() do
      {title, for(p <- pages_data(), p.group == key, do: p)}
    end
  end

  @doc "The title of a page's group (\"How Bezgelor works\", ...)."
  def group_title(%{group: group}), do: Map.fetch!(@group_titles, group)

  @doc "The anchor of a group's section on the Workshop index."
  def group_anchor(title), do: Markdown.heading_slug(title)

  @doc "The path of a page's group on the Workshop index (`/community/docs#how-bezgelor-works`)."
  def group_path(page), do: "/community/docs#" <> group_anchor(group_title(page))

  @doc """
  The pages of the series a page belongs to, in order, with the page's place
  and its neighbours: `%{pages: [...], index: i, prev: page | nil, next: page | nil}`
  (pages without HTML), or `nil` for a page outside a series.
  """
  def series(%{series: nil}), do: nil

  def series(%{series: series, slug: slug}) do
    pages = for p <- pages_data(), p.series == series, do: p
    i = Enum.find_index(pages, &(&1.slug == slug))

    %{
      pages: pages,
      index: i,
      prev: if(i > 0, do: Enum.at(pages, i - 1)),
      next: Enum.at(pages, i + 1)
    }
  end

  @doc """
  The Community menu of the top navigation: `[{group title, [{label, path}]}]`.
  The pages with a menu label, by group, then the test reports; the first group
  is the community home and the player help. The Workshop index itself is not
  in the menu: the groups link every page, and the index stays reachable from
  the Community home, the page breadcrumbs and its URL. The labels are in English;
  the menu translates them where it shows them.
  """
  def nav do
    pages =
      for {key, title} <- Pages.groups(), key != :community do
        links =
          for p <- pages_data(), p.group == key, p.nav, do: {p.nav, "/community/docs/" <> p.slug}

        links =
          if key == :testing,
            do: links ++ [{gettext_noop("Test reports"), "/community/docs/test-reports"}],
            else: links

        {title, links}
      end

    community_links =
      for p <- pages_data(),
          p.group == :community,
          p.nav,
          do: {p.nav, "/community/docs/" <> p.slug}

    groups =
      [
        {gettext_noop("Community"),
         [
           {gettext_noop("Community home"), "/community"},
           {gettext_noop("Help for players"), "/help"}
         ] ++ community_links}
      ] ++
        pages

    # The release notes are a page of their own (not a document), listed under the roadmap.
    for {title, links} <- groups do
      {title,
       Enum.flat_map(links, fn
         {_, "/community/docs/roadmap"} = link ->
           [link, {gettext_noop("Release notes"), "/community/release-notes"}]

         link ->
           [link]
       end)}
    end
  end

  @doc "The test reports (without HTML)."
  def reports, do: reports_data()

  @doc "A test report by slug, or nil."
  def report(slug) do
    case Enum.find(reports_data(), &(&1.slug == slug)) do
      nil -> nil
      report -> Map.put(report, :html, html("reports/#{slug}.html"))
    end
  end

  @developer_marker ~s(<h2 id="for-developers">)

  @doc "The public introduction of test-reports/README.md (everything before \"For developers\")."
  def reports_intro,
    do: html("reports-index.html") |> String.split(@developer_marker, parts: 2) |> hd()

  @doc "The developer part of test-reports/README.md (formats and commands), or an empty string."
  def reports_developer_notes do
    case String.split(html("reports-index.html"), @developer_marker, parts: 2) do
      [_, rest] -> @developer_marker <> rest
      _ -> ""
    end
  end

  # The Roadmap page: its data is generated from docs/community/roadmap.json and the test evidence by
  # tools/community/roadmap.py (checked by the docs controller test); the prose is roadmap.md.
  @doc "The Roadmap page's generated state (docs/community/roadmap-state.json)."
  def roadmap, do: cached("roadmap-state.json", &Jason.decode!(&1, keys: :atoms))

  @roadmap_split ~s(<h2 id="how-we-test">)

  @doc """
  The Roadmap page's prose, split around the interactive timeline: `{intro, rest}`. The timeline sits
  before the "How we test" heading, so the intro is everything above it.
  """
  def roadmap_parts do
    case String.split(page("roadmap").html, @roadmap_split, parts: 2) do
      [intro, rest] -> {intro, @roadmap_split <> rest}
      [intro] -> {intro, ""}
    end
  end
end
