defmodule BezgelorPortalWeb.ContentHTML do
  @moduledoc """
  This module contains pages rendered by ContentController.
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.Language

  embed_templates "content_html/*"

  # The release notes page: each section's icon and its colour class (assets/css/site.css).
  defp section_icon(:new), do: "hero-sparkles"
  defp section_icon(:improved), do: "hero-arrow-up-circle"
  defp section_icon(:fixed), do: "hero-wrench-screwdriver"
  defp section_icon(:known_issues), do: "hero-exclamation-triangle"

  defp section_class(:new), do: "rel-new"
  defp section_class(:improved), do: "rel-improved"
  defp section_class(:fixed), do: "rel-fixed"
  defp section_class(:known_issues), do: "rel-known"

  defp link_label(%{version: nil, date: date}), do: "Copy a link to the update of #{date}"
  defp link_label(%{version: version}), do: "Copy a link to release #{version}"

  # A symbol for a group heading on the release notes page: one simple outline per class and one for
  # "Everyone", drawn for this site (24 x 24, one stroke, the heading's colour). Other groups (an
  # area such as Quests or World) have none. The in-game News tab and `/c news` show the group's name only.
  @group_icons %{
    "Everyone" => "M12 2l8.5 5v10L12 22l-8.5-5V7L12 2zM12 9.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 0 0 0-5z",
    "Warrior" => "M12 2l2.5 3.5V15h-5V5.5L12 2zM6.5 15h11M12 15v7",
    "Spellslinger" => "M13 2L5 14h6l-1 8 8-12h-6l1-8z",
    "Stalker" => "M5 4l6 16M10 4l6 16M15 4l6 16",
    "Engineer" =>
      "M12 8.5a3.5 3.5 0 1 0 0 7 3.5 3.5 0 0 0 0-7zM12 2v3M12 19v3M2 12h3M19 12h3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M19.1 4.9L17 7M7 17l-2.1 2.1",
    "Esper" =>
      "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z",
    "Medic" => "M10 3h4v7h7v4h-7v7h-4v-7H3v-4h7V3z"
  }

  attr :group, :string, required: true

  defp group_icon(assigns) do
    assigns = assign(assigns, :path, Map.get(@group_icons, assigns.group))

    ~H"""
    <svg
      :if={@path}
      class="rel-group-icon"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width="2"
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      <path d={@path} />
    </svg>
    """
  end

  @doc """
  A section's items as runs of the same group: `[{group | nil, [item]}]`, in order. An item names its group
  in the release notes file ("All classes", a class, an area); a section without groups is one run with no
  heading.
  """
  def grouped_items(items) do
    items
    |> Enum.chunk_by(&display_group/1)
    |> Enum.map(fn [first | _] = run -> {display_group(first), run} end)
  end

  # The Field Kit's own changes are listed under their own heading, not under the game's last group.
  defp display_group(%{field_kit: kit}) when is_binary(kit), do: "Field Kit #{kit}"
  defp display_group(item), do: item.group

  attr :languages, :list, required: true
  attr :language, :string, required: true

  # The languages the release notes have a translation in, each a link under its own name.
  defp language_switch(assigns) do
    ~H"""
    <nav id="release-languages" class="rel-languages" aria-label="Language of the release notes">
      <ul>
        <li :for={code <- @languages}>
          <a
            href={~p"/community/release-notes?#{[lang: code]}"}
            lang={code}
            hreflang={code}
            aria-current={if code == @language, do: "true"}
          >
            {Language.name(code)}
          </a>
        </li>
      </ul>
      <p>A line without a translation is shown in English.</p>
    </nav>
    """
  end

  attr :item, :map, required: true

  # A line and its credit. A translated text names its language, for screen readers and hyphenation; the
  # page and the credit are in English.
  defp note(assigns) do
    ~H"""
    <span :if={@item[:language]} lang={@item.language}>{@item.text}</span>
    {if !@item[:language], do: @item.text}
    <%!-- The text sits right against the tag's edges: a space inside the tag lets the line break
         after its left border and leave a sliver of the tag at the end of the line. --%>
    <span :if={@item.credit} class="credit">{@item.credit}</span>
    """
  end

  defp hotfix_term, do: BezgelorWorld.BugReport.ReleaseNotes.Parser.point_release_term()

  attr :release, :map, required: true

  # A point release as a small box under the release's title: the term, its version and date, then the
  # lines it addressed. The icon is the wrench of the Fixes heading's family; the box is quiet (the plate
  # colour, a thin rule and an orange edge) so the release's own sections stay the page's weight.
  defp hotfix(assigns) do
    ~H"""
    <div class="rel-hotfix" id={"hotfix-#{@release.version}"}>
      <p class="rel-hotfix-head hud">
        <.icon name="hero-wrench" class="size-4 shrink-0 rel-hotfix-icon" />
        <span class="rel-hotfix-term">{hotfix_term()}</span>
        <span class="rel-hotfix-ver">{@release.version}</span>
        <time datetime={@release.date} class="rel-hotfix-date">
          {SiteComponents.release_date(@release.date)}
        </time>
      </p>
      <ul>
        <li :for={item <- @release.items}><.note item={item} /></li>
      </ul>
    </div>
    """
  end

  attr :entry, :map, required: true

  @doc false
  # One release: its version and date on a plate at the left (on a phone, above), then its sections.
  # The release notes page shows it open or inside the "Earlier releases" block.
  def release_entry(assigns) do
    ~H"""
    <article id={"release-#{@entry.date}"} class="release">
      <div class="rel-plate">
        <div class="rel-name">
          <%= if @entry.version do %>
            <span class="rel-ver">{@entry.version}</span>
          <% else %>
            <span class="rel-ver patch hud">Update</span>
          <% end %>
          <%!-- Hidden without JavaScript (assets/js/app.js, initCopyButtons). --%>
          <button
            type="button"
            hidden
            class="rel-link"
            data-copy-link={"#release-#{@entry.date}"}
            aria-label={link_label(@entry)}
            title={link_label(@entry)}
          >
            <.icon name="hero-link" class="size-4 rel-link-chain" />
            <.icon name="hero-check" class="size-4 rel-link-check" />
            <span data-copy-feedback aria-live="polite" class="sr-only"></span>
          </button>
        </div>
        <time datetime={@entry.date} class="hud rel-date">
          {SiteComponents.release_date(@entry.date)}
        </time>
      </div>
      <div class="rel-body">
        <h2 lang={@entry[:language]}>{@entry.title}</h2>

        <.hotfix :for={release <- Map.get(@entry, :point_releases, [])} release={release} />

        <section :for={section <- @entry.sections} class={["rel-sec", section_class(section.key)]}>
          <h3 class="hud">
            <.icon name={section_icon(section.key)} class="size-5 shrink-0" />
            {section.label}
          </h3>
          <%= for {group, items} <- grouped_items(section.items) do %>
            <h4 :if={group} class="rel-group hud">
              <.group_icon group={group} />{group}
            </h4>
            <ul>
              <li :for={item <- items}><.note item={item} /></li>
            </ul>
          <% end %>
        </section>
      </div>
    </article>
    """
  end
end
