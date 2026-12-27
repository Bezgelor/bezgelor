defmodule BezgelorPortalWeb.FeatureHTML do
  @moduledoc """
  The Features pages rendered by FeatureController: the overview and its six sub pages.

  Each status badge names an item of `BezgelorPortalWeb.FeatureStatus` (the state is never written in a
  template), and each picture names a slot of the site's picture folder (`BezgelorPortalWeb.SiteImages`):
  a file named after the slot shows at once, and an empty slot shows a "Screenshot wanted" box with
  its name. The page wording is plain text in the templates under `feature_html/`.
  """
  use BezgelorPortalWeb, :html

  alias BezgelorPortalWeb.{FeatureStatus, SiteImages}
  import BezgelorPortalWeb.SiteComponents, only: [game_command: 1]

  embed_templates "feature_html/*"

  @sub_pages [
    {"Overview", "/features"},
    {"Races", "/features/races"},
    {"Classes", "/features/classes"},
    {"Combat", "/features/combat"},
    {"Housing", "/features/housing"},
    {"Paths", "/features/paths"},
    {"Dungeons", "/features/dungeons"}
  ]

  @doc "The Features sub-menu, with the current page marked."
  attr :current, :string, required: true

  def feature_nav(assigns) do
    assigns = assign(assigns, :pages, @sub_pages)

    ~H"""
    <nav class="fx-subnav" aria-label="Features">
      <div class="wrap">
        <a
          :for={{name, href} <- @pages}
          href={href}
          class={href == @current && "on"}
          aria-current={href == @current && "page"}
        >{name}</a>
      </div>
    </nav>
    """
  end

  @doc "A status badge, from the item's state (or a state given directly, for the key on the overview)."
  attr :item, :string, default: nil
  attr :state, :atom, default: nil
  attr :label, :string, default: nil

  def status_badge(assigns) do
    state = assigns.state || FeatureStatus.state(assigns.item)
    assigns = assign(assigns, state: state, label: assigns.label || FeatureStatus.label(state))

    ~H"""
    <span class={["st", "st-#{@state}"]} data-status={@state}>{@label}</span>
    """
  end

  @doc "A badge with the item's short note beside it."
  attr :item, :string, required: true

  def status_line(assigns) do
    assigns = assign(assigns, :note, FeatureStatus.note(assigns.item))

    ~H"""
    <div class="stline">
      <.status_badge item={@item} /><span :if={@note}>{@note}</span>
    </div>
    """
  end

  @doc "The status banner under a page's header, with the invitation to report a problem in the game."
  attr :page, :string, required: true

  def status_banner(assigns) do
    assigns = assign(assigns, :banner, FeatureStatus.banner(assigns.page))

    ~H"""
    <div class="statusbanner" id="status-banner">
      <div class="wrap">
        <.status_badge state={@banner.state} label={@banner.label} />
        <p>
          {@banner.text} Found a problem? In the game, type <.game_command>/c bug</.game_command> and tell us.
        </p>
      </div>
    </div>
    """
  end

  @doc "The five states and what each means (the overview)."
  def status_key(assigns) do
    ~H"""
    <dl id="status-key">
      <div :for={state <- FeatureStatus.states()}>
        <dt><.status_badge state={state} /></dt>
        <dd>{FeatureStatus.definition(state)}</dd>
      </div>
    </dl>
    """
  end

  @doc """
  A picture slot: the slot's file from the picture folder as the box's background, or, when the folder
  has none, the "Screenshot wanted" box with the slot's name (and what the picture should show).
  """
  attr :slot, :string, required: true
  attr :class, :string, default: "shot"
  attr :caption, :string, default: nil
  attr :wanted, :string, default: nil, doc: "what a picture for this slot should show"

  def shot(assigns) do
    assigns = assign(assigns, :url, SiteImages.url(assigns.slot))

    ~H"""
    <div :if={@url} class={@class} data-slot={@slot} style={"background-image: url(#{@url})"}>
      <span :if={@caption} class="cap">{@caption}</span>
    </div>
    <div :if={!@url} class={[@class, "wanted"]} data-slot={@slot} data-wanted>
      <b>Screenshot wanted</b><span class="slot">{@slot}</span><span :if={@wanted}>{@wanted}</span>
    </div>
    """
  end

  @doc "A picture slot shown whole (an image element, for portraits and the action bar)."
  attr :slot, :string, required: true
  attr :alt, :string, required: true

  def picture(assigns) do
    assigns = assign(assigns, :url, SiteImages.url(assigns.slot))

    ~H"""
    <img :if={@url} src={@url} alt={@alt} data-slot={@slot} />
    <div :if={!@url} class="wanted" data-slot={@slot} data-wanted>
      <b>Screenshot wanted</b><span class="slot">{@slot}</span>
    </div>
    """
  end

  @doc "A section's background picture, as a style attribute (nil when the slot is empty)."
  def bg(slot) do
    case SiteImages.url(slot) do
      nil -> nil
      url -> "background-image: url(#{url})"
    end
  end

  @doc "One race: its picture, badge, blurb and the classes the game's creation table allows."
  attr :race, :map, required: true

  def race_card(assigns) do
    assigns =
      assign(assigns,
        shown: if(assigns.race.all_classes?, do: ["All Classes"], else: assigns.race.classes),
        key: String.downcase(assigns.race.name)
      )

    ~H"""
    <article class="racecard" id={"race-#{@key}"}>
      <div class="portrait"><.picture slot={"race-#{@key}"} alt={@race.name} /></div>
      <div class="body">
        <h3>{@race.name}</h3>
        <.status_badge item={"races.#{@key}"} />
        <p>{@race.blurb}</p>
        <ul class="chips" aria-label={"Classes for #{@race.name}"}>
          <li :for={class <- @shown} class={["race-class chip", @race.all_classes? && "all"]}>{class}</li>
        </ul>
      </div>
    </article>
    """
  end

  # The first pictures of these instances carry shorter names than the rule below.
  @instance_slots %{
    "stormtalons-lair" => "feature-dungeon-stormtalon",
    "protogames-academy" => "feature-dungeon-protogames",
    "redmoon-terror" => "feature-raid-redmoon",
    "initialization-core-y83" => "feature-raid-y83"
  }

  @doc """
  The picture slot of an instance: `feature-raid-<name>` for a raid, `feature-dungeon-<name>` for a
  dungeon, adventure or expedition, the name as the game data spells it in lower case with dashes (as
  `feature-dungeon-they-came-from-fragment-zero`, `feature-dungeon-the-gauntlet`).
  """
  def instance_slot(kind, inst) do
    Map.get_lazy(@instance_slots, inst.slug, fn ->
      name = inst.name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")
      if kind == "raid", do: "feature-raid-#{name}", else: "feature-dungeon-#{name}"
    end)
  end

  @doc "A group of built instances, each with its picture slot and status."
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :players, :string, required: true
  attr :kind, :string, required: true
  attr :instances, :list, required: true
  slot :inner_block

  def instance_section(assigns) do
    ~H"""
    <div class="dsec" id={@id}>
      <div class="dhead">
        <h2 class="display h2">{@title}</h2>
        <span class={["count", @players == "20 Players" && "big"]}>{@players}</span>
      </div>
      <p :if={@inner_block != []}>{render_slot(@inner_block)}</p>
      <div class="icards">
        <article :for={inst <- @instances} class="icard" id={"instance-#{inst.slug}"}>
          <.shot slot={instance_slot(@kind, inst)} />
          <div class="body">
            <h3>{inst.name}</h3>
            <.status_badge state={FeatureStatus.instance_state(inst.name)} />
            <div :if={@kind == "raid"} class="meta">{inst.players} Players</div>
            <div :if={@kind != "raid"} class="meta">
              <span :if={inst.entry_level}>For level {inst.entry_level}</span>
              <span :if={inst.entry_level && inst.encounters}> / </span>
              <span :if={inst.encounters}>{inst.encounters} {if inst.encounters == 1, do: "encounter", else: "encounters"}</span>
            </div>
            <p>{inst.notes}</p>
          </div>
        </article>
      </div>
    </div>
    """
  end
end
