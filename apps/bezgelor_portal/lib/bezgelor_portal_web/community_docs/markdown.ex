defmodule BezgelorPortalWeb.CommunityDocs.Markdown do
  @moduledoc false
  # Compile-time helpers of BezgelorPortalWeb.CommunityDocs (Markdown to HTML,
  # link rewriting, titles). A separate module so that it is compiled before
  # CommunityDocs uses it in module attributes.

  alias BezgelorPortalWeb.CommunityDocs.Pages

  @github "https://github.com/Bezgelor/bezgelor/blob/main"
  @routes Pages.routes()

  @doc false
  def rewrite_href(href, base, slugs) do
    uri = URI.parse(href)

    # A link that starts with "/" is a page of this site (/download, /help/...), not a path in the
    # repository: it stays as written.
    if uri.scheme != nil or uri.host != nil or String.starts_with?(href, ["#", "/"]) do
      href
    else
      abs = Path.expand(uri.path || "", Path.join("/docs/community", base))
      rel = String.replace_prefix(abs, "/docs/community/", "") |> String.trim_trailing("/")
      frag = if uri.fragment, do: "#" <> uri.fragment, else: ""

      cond do
        # The release notes have a page of their own, in the Community section.
        abs == "/docs/players/release-notes.md" ->
          "/community/release-notes" <> frag

        String.starts_with?(abs, "/docs/players/") and String.ends_with?(abs, ".md") ->
          "/help/" <> Path.basename(abs, ".md") <> frag

        Map.has_key?(@routes, rel) ->
          "/community/docs/" <> Map.fetch!(@routes, rel) <> frag

        rel in ["test-reports", "test-reports/README.md"] ->
          "/community/docs/test-reports" <> frag

        String.starts_with?(rel, "test-reports/") and String.ends_with?(rel, ".md") and
            Path.basename(rel, ".md") in slugs ->
          "/community/docs/reports/" <> Path.basename(rel, ".md") <> frag

        true ->
          @github <> abs <> frag
      end
    end
  end

  # Earmark 1.4.49 has an unfixed advisory (EEF-CVE-2026-48591: attribute values
  # are written without escaping) and passes raw HTML through. The input is
  # trusted (allowlisted files of this repository), but the output is sanitised
  # anyway: tags and attributes are allowlisted, URLs are restricted to safe
  # schemes and every attribute value is escaped here, before Earmark writes it.
  # See docs/security/dependency-advisories.md.
  @allowed_tags ~w(p br hr h1 h2 h3 h4 h5 h6 ul ol li blockquote pre code em strong del
                   a img table thead tbody tfoot tr th td)
  @drop_with_children ~w(script style iframe object embed form input textarea button)
  @safe_schemes ["http", "https", "mailto"]

  @doc false
  def render(file, base, slugs) do
    {_status, ast, _messages} = file |> File.read!() |> Earmark.Parser.as_ast(gfm: true)

    {nodes, diagrams} =
      ast
      |> walk(base, slugs)
      |> List.flatten()
      |> add_heading_ids()
      |> mark_game_commands()
      |> inline_diagrams(Path.dirname(file))

    nodes
    |> Earmark.Transform.transform()
    |> tighten_image_links()
    |> put_diagrams(diagrams)
  end

  # In-game chat commands. Inline code whose first word is one of the commands
  # the game accepts (below) gets the `game-command` class and a tooltip, which
  # the site's stylesheet (app.css) turns into a chat-icon pill, so that a reader
  # can tell mid-sentence that it is typed in the game's chat and is not a web
  # path or a shell command. Only the class and title are added: the code text
  # is untouched, so copying it gives just the command; the icon and the
  # screen-reader text come from CSS (`code.game-command::before` / `::after`).
  # Code blocks (<pre>) and every other `/word` (`/download`, `/admin`,
  # `/etc/...`, ...) stay as written.
  #
  # The allowlist is the first word of what players type in the chat box:
  #   c            the client's own `/c` command, the server's chat commands
  #                (BezgelorWorld.Handler.ClientChatHandler.run_command/3, slash form)
  #   cc           the client's second name for `/c`, for languages where `/c` is a chat channel
  #   fk, fieldkit the Field Kit add-on (addons/BezgelorFieldKit/Config.lua, SlashCommands)
  #   stuck, reloadui, raidinfo, resetinstances
  #                stock WildStar client commands (docs/research/2026-10-14-slash-commands.md)
  # `/news` and `/help` are not on it: they exist only as `/c news` and `/c help`.
  @game_commands ~w(c cc fk fieldkit stuck reloadui raidinfo resetinstances)
  @game_command_title "Type this in the game's chat"

  @doc "Whether inline code text is an in-game chat command (its first word is on the allowlist)."
  @spec game_command?(term()) :: boolean()
  def game_command?(text) when is_binary(text) do
    case Regex.run(~r{\A/([a-z]+)(?:\s|\z)}, text) do
      [_, word] -> word in @game_commands
      _ -> false
    end
  end

  def game_command?(_), do: false

  @doc "The tooltip of an in-game command (the `game_command/1` component uses it too)."
  def game_command_title, do: @game_command_title

  defp mark_game_commands(nodes) when is_list(nodes), do: Enum.map(nodes, &mark_game_commands/1)
  defp mark_game_commands({"pre", _, _, _} = node), do: node

  defp mark_game_commands({"code", attrs, [text], meta} = node) when is_binary(text) do
    if game_command?(text) do
      classes =
        case List.keyfind(attrs, "class", 0) do
          {"class", c} -> c <> " game-command"
          nil -> "game-command"
        end

      attrs = List.keystore(attrs, "class", 0, {"class", classes})
      {"code", attrs ++ [{"title", @game_command_title}], [text], meta}
    else
      node
    end
  end

  defp mark_game_commands({tag, attrs, children, meta}),
    do: {tag, attrs, mark_game_commands(children), meta}

  defp mark_game_commands(other), do: other

  # Earmark's output indents an image inside a link and puts a newline after it,
  # so the link (and its underline) covers the whitespace around the image, and
  # the space that follows `[![icon](...)](...)` in the source is part of the link.
  # A link whose only content is an image keeps just the image.
  defp tighten_image_links(html),
    do: Regex.replace(~r/(<a [^>]*>)\s*(<img [^>]*>)\s*(<\/a>)/, html, "\\1\\2\\3")

  # Diagrams. A paragraph that is only an image of an `.svg` file in a
  # `diagrams/` folder below docs/community, written `![description](diagrams/x.svg)`,
  # shows as the image on GitHub; here the SVG is inlined, so that its text is
  # real text and the site's stylesheet can colour it (`.doc-diagram` in
  # DocsHTML.doc_styles/1). Every inlined file is checked first
  # (`check_svg!/2`): only drawing elements, no scripts, event handlers or links.
  # Raw HTML never reaches this point as a <div> (walk/3 drops unknown
  # elements), so the placeholder divs below can only be ours.
  @diagram_root Path.expand("../../../../../docs/community", __DIR__)

  defp inline_diagrams(nodes, dir) do
    {nodes, diagrams} =
      Enum.map_reduce(nodes, [], fn
        {"p", _, [{"img", attrs, _, _}], meta} = node, acc ->
          case diagram_file(attrs, dir) do
            nil ->
              {node, acc}

            path ->
              alt = attrs |> List.keyfind("alt", 0, {"alt", ""}) |> elem(1)
              n = length(acc)
              slot = {"div", [{"class", "doc-diagram-slot"}, {"data-n", "#{n}"}], [], meta}
              {slot, [{n, path, alt} | acc]}
          end

        node, acc ->
          {node, acc}
      end)

    {nodes, Enum.reverse(diagrams)}
  end

  defp diagram_file(attrs, dir) do
    with {"src", src} <- List.keyfind(attrs, "src", 0),
         %URI{scheme: nil, host: nil, path: rel} when is_binary(rel) <- URI.parse(src),
         true <- String.ends_with?(rel, ".svg"),
         path = Path.expand(rel, dir),
         true <- String.starts_with?(path, @diagram_root <> "/"),
         "diagrams" <- path |> Path.dirname() |> Path.basename(),
         true <- File.regular?(path) do
      path
    else
      _ -> nil
    end
  end

  defp put_diagrams(html, diagrams) do
    Enum.reduce(diagrams, html, fn {n, path, alt}, html ->
      svg = path |> File.read!() |> check_svg!(path)

      figure =
        ~s(<figure class="doc-diagram"><div class="doc-diagram-scroll" tabindex="0" role="region" aria-label="#{alt}">) <>
          svg <> "</div></figure>"

      String.replace(
        html,
        ~r/<div class="doc-diagram-slot" data-n="#{n}">\s*<\/div>/,
        fn _ -> figure end,
        global: false
      )
    end)
  end

  # Only what the diagrams use: shapes, text and arrowhead markers.
  @svg_elements ~w(svg title desc defs marker rect line polyline path text)
  @svg_attributes ~w(xmlns viewBox width height role aria-labelledby id class font-family
                     x y x1 y1 x2 y2 rx points d fill fill-opacity stroke stroke-opacity
                     stroke-width stroke-dasharray marker-start marker-end markerWidth
                     markerHeight markerUnits refX refY orient text-anchor font-size
                     font-weight font-style)

  @doc """
  Checks a diagram before it is inlined and returns it without its XML
  declaration and comments. Raises when it uses an element or attribute outside
  the allowlists above (so no scripts, styles, event handlers or links), refers
  to anything but its own markers (`url(#id)`), has an entity or a declaration,
  or lacks the `role="img"`, `<title>` and `<desc>` that screen readers need.
  """
  @spec check_svg!(String.t(), String.t()) :: String.t()
  def check_svg!(svg, path) do
    svg =
      svg
      |> String.replace(~r/\A\s*<\?xml[^>]*\?>\s*/, "")
      |> String.replace(~r/<!--.*?-->/s, "")
      |> String.trim()

    fail = fn why -> raise ArgumentError, "diagram #{path}: #{why}" end

    if svg =~ ~r/<!|<\?|&(?!(amp|lt|gt|quot|apos|#\d+);)/,
      do: fail.("declarations, processing instructions and entities are not allowed")

    for [tag, attrs] <- Regex.scan(~r/<\s*([A-Za-z][\w:.-]*)([^>]*)>/, svg, capture: :all_but_first) do
      unless tag in @svg_elements, do: fail.("element <#{tag}> is not allowed")

      for [name, value] <- Regex.scan(~r/([\w:.-]+)\s*=\s*"([^"]*)"/, attrs, capture: :all_but_first) do
        unless name in @svg_attributes, do: fail.("attribute #{name} on <#{tag}> is not allowed")

        if value =~ ~r/url\(/ and not (value =~ ~r/\Aurl\(#[\w-]+\)\z/),
          do: fail.("only url(#id) references are allowed (#{name} on <#{tag}>)")
      end

      leftover = Regex.replace(~r/([\w:.-]+)\s*=\s*"[^"]*"|\/|\s/, attrs, "")
      unless leftover == "", do: fail.("unreadable attributes on <#{tag}>: #{leftover}")
    end

    unless svg =~ ~r/\A<svg\b/, do: fail.("must start with <svg>")
    unless svg =~ ~r/\A<svg[^>]*role="img"/, do: fail.(~s(the <svg> needs role="img"))
    unless svg =~ ~r/\A<svg[^>]*aria-labelledby="/, do: fail.("the <svg> needs aria-labelledby")
    unless svg =~ "<title" and svg =~ "<desc", do: fail.("needs a <title> and a <desc>")
    svg
  end

  # Headings h1 to h4 get an id, made the way GitHub makes it, so that the
  # `#anchor` links written for the GitHub view of these files work here too.
  # A repeated heading gets `-1`, `-2`, ... as on GitHub.
  defp add_heading_ids(nodes) do
    {nodes, _seen} =
      Enum.map_reduce(nodes, %{}, fn
        {tag, attrs, children, meta}, seen when tag in ~w(h1 h2 h3 h4) ->
          base = children |> node_text() |> heading_slug()
          n = Map.get(seen, base, 0)
          id = if n == 0, do: base, else: "#{base}-#{n}"
          {{tag, [{"id", id} | attrs], children, meta}, Map.put(seen, base, n + 1)}

        node, seen ->
          {node, seen}
      end)

    nodes
  end

  defp node_text(nodes) when is_list(nodes), do: nodes |> Enum.map(&node_text/1) |> Enum.join()
  defp node_text({_tag, _attrs, children, _meta}), do: node_text(children)
  defp node_text(text) when is_binary(text), do: text
  defp node_text(_), do: ""

  @doc """
  GitHub's heading anchor: lower case, everything but letters, digits, spaces,
  hyphens and underscores removed, spaces turned into hyphens.
  """
  @spec heading_slug(String.t()) :: String.t()
  def heading_slug(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^\p{L}\p{N}\p{M}_\- ]/u, "")
    |> String.replace(" ", "-")
  end

  defp walk(nodes, base, slugs) when is_list(nodes), do: Enum.map(nodes, &walk(&1, base, slugs))

  defp walk({tag, _attrs, _children, _meta}, _base, _slugs) when tag in @drop_with_children,
    do: []

  # HTML comments (the generators' "do not edit" notes and begin/end markers) are for
  # the files' editors, not readers.
  defp walk({:comment, _attrs, _children, _meta}, _base, _slugs), do: []

  defp walk({tag, attrs, children, meta}, base, slugs) do
    children = walk(children, base, slugs)

    if tag in @allowed_tags do
      attrs =
        attrs
        |> Enum.map(fn {k, v} -> clean_attr(tag, k, to_string(v), base, slugs) end)
        |> Enum.reject(&is_nil/1)

      {tag, attrs, children, meta}
    else
      # Unknown (raw HTML) element: keep its text, drop the element and attributes.
      children
    end
  end

  defp walk(text, _base, _slugs) when is_binary(text), do: text
  defp walk(_other, _base, _slugs), do: []

  defp clean_attr("a", "href", v, base, slugs), do: url_attr("href", rewrite_href(v, base, slugs))
  defp clean_attr("a", "title", v, _, _), do: {"title", escape(v)}
  defp clean_attr("img", "src", v, _, _), do: url_attr("src", v)
  defp clean_attr("img", "alt", v, _, _), do: {"alt", escape(v)}
  defp clean_attr("img", "title", v, _, _), do: {"title", escape(v)}
  defp clean_attr("ol", "start", v, _, _), do: if(v =~ ~r/\A\d{1,6}\z/, do: {"start", v})
  defp clean_attr("code", "class", v, _, _), do: if(v =~ ~r/\A[\w\- ]{1,64}\z/, do: {"class", v})

  defp clean_attr(t, "style", v, _, _) when t in ["th", "td"],
    do: if(v =~ ~r/\Atext-align: (left|right|center);?\z/, do: {"style", v})

  defp clean_attr(_tag, _name, _value, _base, _slugs), do: nil

  # Relative URLs and http(s)/mailto only; anything else (javascript:, data:, ...)
  # becomes an inert fragment.
  defp url_attr(name, url) do
    scheme = URI.parse(url).scheme

    if scheme == nil or String.downcase(scheme) in @safe_schemes,
      do: {name, escape(url)},
      else: {name, "#"}
  end

  defp escape(v) do
    v
    |> String.replace("&", "&amp;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end

  @doc false
  def title(file) do
    file
    |> File.stream!()
    |> Enum.find_value(fn
      "# " <> t -> String.trim(t)
      _ -> nil
    end) || Path.basename(file, ".md")
  end

  @doc false
  def group(slug) do
    cond do
      String.contains?(slug, "-sim-") -> "Encounter simulator"
      String.starts_with?(slug, "day-one") -> "Day one (levelling)"
      String.starts_with?(slug, "combat-audit") -> "Combat audit"
      String.starts_with?(slug, "quest-audit") -> "Quest audit"
      String.starts_with?(slug, "soak") -> "Soak and load"
      String.starts_with?(slug, "zone-tick") -> "Zone tick"
      true -> "Other"
    end
  end
end
