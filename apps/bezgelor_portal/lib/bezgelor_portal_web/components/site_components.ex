defmodule BezgelorPortalWeb.SiteComponents do
  @moduledoc """
  Pieces shared by the public pages: the header's status line (live server
  status and current release), news posts, chat commands, platform badges and
  the draft banner of the legal pages.
  """
  use Phoenix.Component
  use Gettext, backend: BezgelorPortalWeb.Gettext

  alias BezgelorPortalWeb.{Community, News, ServerStatus}
  alias BezgelorPortalWeb.CommunityDocs.Markdown

  @doc """
  The status line in the header of every public page: `Server online · 12 players · Release 1.1.1,
  1 December 2026`, the release linking to its release notes. The count is what the world server
  reports, never a fixed number; when it does not answer the line says "Server status unavailable"
  (never "0 players"). The release is the newest numbered one in the release notes
  (`current_release/1`).
  """
  attr :status, :any, required: true, doc: "`{:ok, status}` or `:unavailable`"
  attr :release, :map, default: nil, doc: "`current_release/1`, or nil to leave the release out"

  def status_line(assigns) do
    ~H"""
    <p id="server-status" class="site-status">
      <%= case @status do %>
        <% {:ok, %{online_players: players}} -> %>
          <span><span class="live-dot" aria-hidden="true"></span><b>{gettext("Server online")}</b></span>
          <span class="sep" aria-hidden="true">·</span>
          <span><span class="num">{players}</span> {ngettext("player", "players", players)}</span>
        <% _ -> %>
          <span><span class="live-dot off" aria-hidden="true"></span>{gettext("Server status unavailable")}</span>
      <% end %>
      <%= if @release do %>
        <span class="sep sep-release" aria-hidden="true">·</span>
        <a id="current-release" href={@release.href}>{gettext("Release %{version}, %{date}",
          version: @release.version,
          date: frame_date(@release.date)
        )}</a>
      <% end %>
    </p>
    """
  end

  # The months as `frame_date/1` shows them, January first.
  @months [
    gettext_noop("January"),
    gettext_noop("February"),
    gettext_noop("March"),
    gettext_noop("April"),
    gettext_noop("May"),
    gettext_noop("June"),
    gettext_noop("July"),
    gettext_noop("August"),
    gettext_noop("September"),
    gettext_noop("October"),
    gettext_noop("November"),
    gettext_noop("December")
  ]

  # A release date in the language of the header. `release_date/1` is for the pages, which are in English.
  defp frame_date(date) do
    %Date{year: year, month: month, day: day} = Date.from_iso8601!(date)
    name = Gettext.gettext(BezgelorPortalWeb.Gettext, Enum.at(@months, month - 1))
    gettext("%{day} %{month} %{year}", day: day, month: name, year: year)
  end

  @doc """
  The unofficial-project notice, the last line of every public page (the footer, and the sign-in
  pages). The owner's words; keep them in this one place.
  """
  attr :class, :string, default: "footer-disclaimer"

  def unofficial_notice(assigns) do
    ~H"""
    <p id="unofficial" class={@class}>
      {gettext(
        "Bezgelor is an unofficial fan project, not associated with, endorsed by or sponsored by NCSOFT or Carbine Studios. WildStar and its artwork, trademarks and copyrights are the property of NCSOFT Corporation and their respective owners."
      )}
    </p>
    """
  end

  @doc """
  The release box on the home page (`id="release-note"`): the current release's version tag and its
  headline, the title of its entry in the release notes (`release_headline/1`), both linking to that
  release on the release notes page. When the entry has no title, or no release has a number, the box
  keeps the fixed text it had before (the tag only when there is a release).
  """
  attr :release, :map,
    default: nil,
    doc: "`current_release/1`, or nil when no release has a number"

  def release_note(assigns) do
    title = assigns.release && Map.get(assigns.release, :title)
    headline = release_headline(title)

    assigns =
      assign(assigns,
        headline: headline,
        full_title: if(headline && headline != String.trim(title), do: title)
      )

    ~H"""
    <div id="release-note" class="dispatch">
      <a :if={@release} href={@release.href} class="hud tag">Release {@release.version}</a>
      <%= if @headline do %>
        <p class="release-headline">
          <a href={@release.href} title={@full_title}>{@headline}</a>
        </p>
      <% else %>
        <p>
          Every level and instance is open to play. The
          <a href="/community/docs/roadmap">roadmap</a>
          says how well each part is tested. To report a problem, type <.game_command>/c bug</.game_command> in the game.
          <a href="/news">Development news</a>
        </p>
      <% end %>
    </div>
    """
  end

  @headline_max 140

  @doc """
  A release title as the home page shows it: whole when it is #{@headline_max} characters or fewer;
  longer, cut at the last word boundary that leaves room for an ellipsis, without a dangling comma
  or colon, then "…". Nil for no title or a blank one.
  """
  @spec release_headline(String.t() | nil) :: String.t() | nil
  def release_headline(nil), do: nil

  def release_headline(title) do
    title = String.trim(title)

    cond do
      title == "" ->
        nil

      String.length(title) <= @headline_max ->
        title

      true ->
        head = String.slice(title, 0, @headline_max)

        cut =
          case Regex.run(~r/^(.*\S)\s/u, head) do
            [_, words] -> words
            nil -> String.slice(title, 0, @headline_max - 1)
          end

        String.replace(cut, ~r/[\s,;:]+$/u, "") <> "…"
    end
  end

  @doc """
  The newest release that has a version number in the release notes the server ships
  (`BezgelorWorld.BugReport.ReleaseNotes`), as `%{version, date, date_label, href, title}`, the link
  going to that release on the release notes page and the title being its entry's (the headline on
  the home page); nil when none has a number.
  """
  @spec current_release([map()]) :: map() | nil
  def current_release(entries \\ BezgelorWorld.BugReport.ReleaseNotes.entries()) do
    case Enum.find(entries, & &1.version) do
      nil ->
        nil

      entry ->
        %{
          version: entry.version,
          date: entry.date,
          date_label: release_date(entry.date),
          href: "/community/release-notes#release-#{entry.date}",
          title: Map.get(entry, :title)
        }
    end
  end

  @doc ~S|A release date as shown: `"2026-11-30"` as `"30 November 2026"`.|
  @spec release_date(String.t()) :: String.t()
  def release_date(date), do: date |> Date.from_iso8601!() |> Calendar.strftime("%-d %B %Y")

  @doc "The paragraphs of a news post."
  attr :post, :map, required: true
  attr :class, :string, default: "text-white/70 mb-4"

  def news_body(assigns) do
    # No whitespace between the parts of a paragraph: a space after a link or code
    # span would show before the punctuation that follows it ("name ;").
    ~H"""
    <p :for={parts <- @post.paragraphs} class={@class}><%= for part <- parts do %><%= case part do %><% {:code, text} -> %><code>{text}</code><% {:link, href, text} -> %><a href={href} class="text-[var(--gaming-cyan)] underline">{text}</a><% {:discord, text} -> %><%= if Community.discord?() do %><a href={Community.discord_url()} target="_blank" rel="noopener" class="text-[var(--gaming-cyan)] underline">{text}</a><% else %>{text}<% end %><% text -> %>{text}<% end %><% end %></p>
    """
  end

  @doc "The category badge of a news post."
  attr :post, :map, required: true

  def news_badge(assigns) do
    ~H"""
    <span class={["px-2 py-1 rounded", tone_class(@post.tone)]}>{@post.category}</span>
    """
  end

  @doc "A post's date as shown (for example `October 13, 2026`)."
  attr :post, :map, required: true

  def news_date(assigns) do
    ~H"""
    <time datetime={Date.to_iso8601(@post.date)}>{News.date_label(@post.date)}</time>
    """
  end

  defp tone_class(:magenta), do: "bg-[var(--gaming-magenta)]/20 text-[var(--gaming-magenta)]"
  defp tone_class(:cyan), do: "bg-[var(--gaming-cyan)]/20 text-[var(--gaming-cyan)]"
  defp tone_class(:orange), do: "bg-[var(--gaming-orange)]/20 text-[var(--gaming-orange)]"
  defp tone_class(_), do: "bg-white/10 text-white/70"

  @doc """
  The contact address (`Community.contact_email/0`) as a mailto link, inside a sentence.
  """
  attr :class, :string, default: "underline"

  def contact_email(assigns) do
    assigns = assign(assigns, :email, Community.contact_email())

    ~H"""
    <a href={"mailto:" <> @email} class={@class}>{@email}</a>
    """
  end

  @doc """
  Inline "where to ask" words: `Discord or a GitHub issue` while a Discord invite is set,
  `a GitHub issue` (and, with `bug`, `/c bug` in the game) while it is not. Reads
  `BezgelorPortalWeb.Community`.
  """
  attr :class, :string, default: "underline"

  attr :bug, :boolean,
    default: true,
    doc: "mention the in-game /c bug command when there is no Discord"

  def contact_links(assigns) do
    ~H"""
    <%= if url = Community.discord_url() do %>
      <a href={url} class={@class} target="_blank" rel="noopener">Discord</a>
      or a <a href={Community.issues_url()} class={@class} rel="noopener">GitHub issue</a>
    <% else %>
      a <a href={Community.issues_url()} class={@class} rel="noopener">GitHub issue</a>
      <%= if @bug do %>
        , or <.game_command>/c bug</.game_command> in the game
      <% end %>
    <% end %>
    """
  end

  @doc """
  A command typed in the game's chat box, inside a sentence: `<.game_command>/c bug</.game_command>`.
  It shows as a code pill with a chat icon and a dotted underline (`code.game-command` in app.css),
  so that it reads as something to type in the game, not a web path. The icon and the screen-reader
  text ("type in game chat") are CSS, so copying the command copies just the command. The Markdown
  documents get the same markup from `BezgelorPortalWeb.CommunityDocs.Markdown`.
  """
  slot :inner_block, required: true

  def game_command(assigns) do
    assigns = assign(assigns, :title, Markdown.game_command_title())

    ~H"""
    <code class="game-command" title={@title}>{render_slot(@inner_block)}</code>
    """
  end

  @doc """
  One line that explains the chat-command style: shown at the top of the pages where
  `game_command/1` and the Markdown commands first appear.
  """
  attr :class, :string, default: "text-white/60 text-sm"

  def game_command_legend(assigns) do
    ~H"""
    <p class={@class}>
      Commands that start with / and carry the chat icon, such as
      <.game_command>/c bug</.game_command>, are typed in the game's chat box.
    </p>
    """
  end

  @doc """
  The status label on a client platform: `:supported` (fully tested), `:in_testing`
  (works on the configurations listed; more reports wanted) or `:untested` (not yet run).
  """
  attr :status, :atom, required: true, values: [:supported, :in_testing, :untested]

  def platform_badge(assigns) do
    assigns = assign(assigns, :label, platform_badge_label(assigns.status))

    ~H"""
    <span
      class={[
        "ml-2 align-middle text-xs font-semibold uppercase tracking-wide px-2 py-1 rounded-full whitespace-nowrap",
        platform_badge_class(@status)
      ]}
      data-status={@status}
    >
      {@label}
    </span>
    """
  end

  @doc "The words on a platform badge, for `platform_badge/1` and the legend."
  def platform_badge_label(:supported), do: "Supported"
  def platform_badge_label(:in_testing), do: "In testing"
  def platform_badge_label(:untested), do: "Untested"

  defp platform_badge_class(:supported),
    do: "bg-[var(--gaming-green)]/20 text-[var(--gaming-green)]"

  defp platform_badge_class(:in_testing),
    do: "bg-[var(--gaming-cyan)]/20 text-[var(--gaming-cyan)]"

  defp platform_badge_class(:untested),
    do: "bg-[var(--gaming-orange)]/20 text-[var(--gaming-orange)]"

  @doc """
  The banner on the privacy policy and terms: both are drafts until they have
  been reviewed.
  """
  def draft_banner(assigns) do
    ~H"""
    <div
      id="draft-banner"
      class="card-gaming p-4 mb-6 border border-[var(--gaming-orange)]/60"
      role="note"
    >
      <p class="text-[var(--gaming-orange)] font-bold">Draft, pending legal review</p>
      <p class="text-white/70 text-sm mt-1">
        This text describes what the server does today, in plain words. It has not been reviewed by a
        lawyer and may change. If anything here worries you, write to <.contact_email />.
      </p>
    </div>
    """
  end

  @doc "Players-online text for a status (used by tests and the navbar)."
  def players_label(n), do: ServerStatus.players_label(n)
end
