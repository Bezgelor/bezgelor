defmodule BezgelorPortalWeb.SiteStyleTest do
  @moduledoc """
  The public website's look (assets/css/site.css) must not reach the signed-in and admin pages: every
  rule is scoped under `.site`, which only the public layouts carry; and nothing on the public pages
  moves or waits for a scroll to appear.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  @assets Path.expand("../../assets", __DIR__)
  @lib Path.expand("../../lib/bezgelor_portal_web", __DIR__)

  defp read(path), do: File.read!(path)

  # The selectors of every style rule in `css`, with the at-rule they sit in (nil at the top level).
  defp selectors(css) do
    css
    |> String.replace(~r{/\*.*?\*/}s, "")
    |> blocks()
    |> Enum.flat_map(fn
      {"@font-face" <> _, _body} ->
        []

      {"@media" <> _ = media, body} ->
        body |> blocks() |> Enum.map(fn {sel, _} -> {media, sel} end)

      {sel, _body} ->
        [{nil, sel}]
    end)
    |> Enum.flat_map(fn {at, sel} ->
      sel |> String.split(",") |> Enum.map(&{at, String.trim(&1)})
    end)
  end

  # Top-level `prelude { body }` pairs of a stylesheet, matching nested braces.
  defp blocks(text), do: blocks(String.trim(text), [])
  defp blocks("", acc), do: Enum.reverse(acc)

  defp blocks(text, acc) do
    [prelude, rest] = String.split(text, "{", parts: 2)
    {body, rest} = take_body(rest, 1, "")
    blocks(String.trim(rest), [{String.trim(prelude), body} | acc])
  end

  defp take_body("}" <> rest, 1, acc), do: {acc, rest}
  defp take_body("}" <> rest, n, acc), do: take_body(rest, n - 1, acc <> "}")
  defp take_body("{" <> rest, n, acc), do: take_body(rest, n + 1, acc <> "{")
  defp take_body(<<c::utf8, rest::binary>>, n, acc), do: take_body(rest, n, acc <> <<c::utf8>>)

  test "every rule of the public look is scoped under .site" do
    selectors = selectors(read(Path.join(@assets, "css/site.css")))
    assert length(selectors) > 100

    for {at, sel} <- selectors do
      assert sel == ".site" or String.starts_with?(sel, ".site "),
             "#{sel} (#{at || "top level"}) is not scoped under .site"
    end
  end

  test "the stylesheet is part of the app's bundle and loads its fonts from this site" do
    app = read(Path.join(@assets, "css/app.css"))
    assert app =~ ~s(@import "./site.css";)

    site = read(Path.join(@assets, "css/site.css"))
    refute site =~ "googleapis"

    for [file] <-
          Regex.scan(~r{url\("/fonts/([a-z0-9-]+\.woff2)"\)}, site, capture: :all_but_first) do
      assert File.regular?(Path.expand("../../priv/static/fonts/#{file}", __DIR__)), file
    end

    assert File.read!(Path.expand("../../priv/static/fonts/OFL.txt", __DIR__)) =~
             "SIL Open Font License"
  end

  test "only the public layouts carry the .site class" do
    layouts = read(Path.join(@lib, "components/layouts.ex"))
    [_, public] = String.split(layouts, "def auth(assigns)", parts: 2)
    [signed_in, _] = String.split(layouts, "def auth(assigns)", parts: 2)

    refute signed_in =~ ~r/class="site[ "]/, "the signed-in or admin layout has the .site class"
    assert length(Regex.scan(~r/class="site gaming-bg/, public)) == 2

    others =
      Path.wildcard(Path.join(@lib, "**/*.{ex,heex}"))
      |> Enum.reject(&String.ends_with?(&1, "components/layouts.ex"))
      |> Enum.filter(&(read(&1) =~ ~r/class="site[ "]/))

    assert others == []
  end

  test "a long credit in the release notes wraps on a phone and never widens the page" do
    site = read(Path.join(@assets, "css/site.css"))

    for box <- ["rel-body", "rel-sec ul"] do
      assert site =~
               ~r/^\.site \.#{box} \{[^}]*grid-template-columns: minmax\(0, 1fr\);/m,
             ".#{box} has no column that can shrink"
    end

    # After the tag's own nowrap, which would win over a rule that stands before it.
    [_, after_tag] = String.split(site, ".site .credit { color:", parts: 2)

    assert after_tag =~
             ~r/@media \(max-width: 760px\) \{ \.site \.credit \{[^}]*white-space: normal;/
  end

  test "nothing on the public pages is hidden until a scroll, and nothing moves" do
    app = read(Path.join(@assets, "css/app.css"))
    js = read(Path.join(@assets, "js/app.js"))
    site = read(Path.join(@assets, "css/site.css"))

    for gone <-
          ~w(animate-on-scroll stagger-children gaming-starfield gaming-mesh text-glow-pulse btn-shimmer hero-float) do
      refute app =~ gone, "app.css still has #{gone}"
      refute js =~ gone, "app.js still has #{gone}"
    end

    refute js =~ "initScrollAnimations"
    refute js =~ "initParallax"

    # The public layouts' whole subtree: no animation and no transition.
    assert site =~
             ~r/\.site \*,\s*\.site \*::before,\s*\.site \*::after \{\s*animation: none !important;\s*transition: none !important;/

    templates =
      Path.wildcard(Path.join(@lib, "controllers/**/*.heex")) ++
        Path.wildcard(Path.join(@lib, "controllers/*.ex")) ++
        [Path.join(@lib, "components/site_components.ex")]

    for file <- templates do
      refute read(file) =~
               ~r/animate-on-scroll|stagger-children|gaming-starfield|gaming-mesh|text-glow-pulse|btn-shimmer|hero-float|animate-bounce|animate-pulse/,
             "#{Path.relative_to(file, @lib)} still has a motion class"
    end
  end
end
