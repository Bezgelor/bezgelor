defmodule BezgelorPortalWeb.SiteLanguageTest do
  @moduledoc """
  The frame of the public pages (header, menus, status line, footer) can be translated: each of its
  words is in the template `priv/gettext/default.pot`, a reader gets the language they ask for when it
  has a translation, and a translation keeps the placeholders of the English.
  """
  use BezgelorPortalWeb.ConnCase, async: true
  @moduletag :no_client_data

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias BezgelorPortalWeb.Layouts
  alias BezgelorPortalWeb.Plugs.SiteLanguage
  alias Expo.{Message, PO}

  @backend BezgelorPortalWeb.Gettext
  @portal Path.expand("../..", __DIR__)
  @template Path.join(@portal, "priv/gettext/default.pot")

  # Names, which stay as they are in every language.
  @names ~w(Discord GitHub BEZGELOR)

  defp texts(%Message.Singular{msgid: id}), do: [IO.iodata_to_binary(id)]

  defp texts(%Message.Plural{msgid: one, msgid_plural: many}),
    do: [IO.iodata_to_binary(one), IO.iodata_to_binary(many)]

  defp template_texts, do: Enum.map(PO.parse_file!(@template).messages, &texts/1)

  describe "the template" do
    test "has the texts of the code, no more and no fewer" do
      in_code =
        for path <- Path.wildcard(Path.join(@portal, "lib/**/*.{ex,heex}")),
            Path.basename(path) != "gettext.ex",
            [_call, plural, one | many] <-
              Regex.scan(
                ~r/\b(n?)gettext(?:_noop)?\(\s*"([^"]*)"(?:,\s*"([^"]*)")?/,
                File.read!(path)
              ),
            uniq: true,
            do: if(plural == "n", do: [one | many], else: [one])

      hint = "run `mix gettext.extract` in apps/bezgelor_portal"
      assert in_code -- template_texts() == [], hint
      assert template_texts() -- in_code == [], hint
    end

    test "has every word a reader sees in the frame" do
      known =
        template_texts() |> List.flatten() |> Enum.reject(&(&1 == "%{day} %{month} %{year}"))

      patterns =
        for text <- known do
          words = text |> String.split(~r/%\{\w+\}/) |> Enum.map_join(".+", &Regex.escape/1)
          Regex.compile!("^#{words}$", "u")
        end

      for account <- [nil, %{id: 1}], status <- [{:ok, %{online_players: 12}}, :unavailable] do
        words = frame_words(account, status)
        assert "Features" in words and "Roadmap" in words and "Terms of Service" in words

        unknown =
          Enum.reject(words, fn word ->
            word in @names or Enum.any?(patterns, &Regex.match?(&1, word))
          end)

        assert unknown == [], "not marked for translation (docs/design/site-languages.md)"
      end
    end
  end

  # The texts and the spoken labels of the layout around an empty page.
  defp frame_words(account, status) do
    html =
      render_component(&Layouts.gaming/1,
        flash: %{},
        current_account: account,
        server_status: status,
        inner_content: "1"
      )
      |> String.replace(~r/<!--.*?-->/s, "")

    labels = for [_, label] <- Regex.scan(~r/aria-label="([^"]*)"/, html), do: label

    # A command is part of its sentence.
    texts = html |> String.replace(~r/<\/?code[^>]*>/, "") |> String.split(~r/<[^>]*>/)

    (labels ++ texts)
    |> Enum.map(&(&1 |> unescape() |> String.replace(~r/\s+/, " ") |> String.trim()))
    |> Enum.filter(&(&1 =~ ~r/\p{L}/u))
    |> Enum.uniq()
  end

  defp unescape(text), do: text |> String.replace("&#39;", "'") |> String.replace("&amp;", "&")

  describe "the reader's language" do
    test "is the one asked for, or else the browser's, when it has a translation", %{conn: conn} do
      for {query, browser, language} <- [
            {"", "fr-CA,fr;q=0.9,en;q=0.5", "fr"},
            {"", "es,de;q=0.4", "de"},
            {"?lang=de", "fr", "de"},
            {"?lang=en", "fr", "en"},
            {"?lang=xx", "fr", "fr"},
            {"?lang[]=de", "fr", "fr"},
            {"", "es", "en"}
          ] do
        conn =
          %{conn | query_string: String.trim_leading(query, "?")}
          |> put_req_header("accept-language", browser)
          |> SiteLanguage.call(languages: ["en", "fr", "de"])

        assert Gettext.get_locale(@backend) == language, "#{query} #{browser}"
        # a cache keeps the languages apart
        assert get_resp_header(conn, "vary") == ["accept-language"]
      end
    end

    test "is English, with nothing to keep apart, while there is no translation", %{conn: conn} do
      conn =
        conn |> put_req_header("accept-language", "fr") |> SiteLanguage.call(languages: ["en"])

      assert Gettext.get_locale(@backend) == "en"
      assert get_resp_header(conn, "vary") == []
    end

    test "is chosen for the public pages, not for the live views" do
      for path <- ~w(/ /features /news /download /community /community/docs /help /about /privacy) do
        assert :site_language in pipelines(path), path
      end

      for path <- ~w(/login /register /dashboard /admin),
          do: refute(:site_language in pipelines(path), path)
    end

    test "is named on the parts of the page that are in it", %{conn: conn} do
      english = conn |> get("/about") |> html_response(200)
      assert english =~ ~s(<header class="navbar-gaming">)
      assert english =~ ~s(<footer class="footer-gaming">)

      Gettext.put_locale(@backend, "fr")
      french = conn |> get("/about?lang=fr") |> html_response(200)
      assert french =~ ~s(<html lang="en">)
      assert french =~ ~s(<header class="navbar-gaming" lang="fr">)
      assert french =~ ~r/<div\s+id="mobile-menu"\s+lang="fr"/
      assert french =~ ~s(<footer class="footer-gaming" lang="fr">)
    end
  end

  defp pipelines(path),
    do: Phoenix.Router.route_info(BezgelorPortalWeb.Router, "GET", path, "localhost").pipe_through

  describe "a translation" do
    test "keeps the placeholders, and nobody's guess is left in it" do
      for path <- Path.wildcard(Path.join(@portal, "priv/gettext/*/LC_MESSAGES/default.po")) do
        assert problems(PO.parse_file!(path)) == [], path
      end
    end

    test "with a fault is named" do
      assert problems(
               PO.parse_string!(~S"""
               msgid "News"
               msgstr "N"

               msgid "Roadmap"
               msgstr ""

               msgid "Release %{version}, %{date}"
               msgstr "R %{version} (%{date})"

               msgid "player"
               msgid_plural "players"
               msgstr[0] "p"
               msgstr[1] "%{count} p"
               """)
             ) == []

      assert problems(
               PO.parse_string!(~S"""
               msgid "Release %{version}, %{date}"
               msgstr "R %{versoin}, %{date}"

               msgid "In the game, type %{command}"
               msgstr "T"

               #, fuzzy
               msgid "News"
               msgstr "N"

               msgid "Not on the site"
               msgstr "N"
               """)
             ) == [
               {"Release %{version}, %{date}", "other placeholders than the English"},
               {"In the game, type %{command}", "other placeholders than the English"},
               {"News", "a guess of the merge (fuzzy): read it, then take the mark away"},
               {"Not on the site", "not in the template: run `mix gettext.merge priv/gettext`"}
             ]
    end
  end

  # A text without a translation is no fault: it shows in English.
  defp problems(%{messages: messages}) do
    known = template_texts()

    for message <- messages, not message.obsolete, problem = problem(message, known) do
      {message |> texts() |> hd(), problem}
    end
  end

  defp problem(message, known) do
    cond do
      texts(message) not in known ->
        "not in the template: run `mix gettext.merge priv/gettext`"

      Message.has_flag?(message, "fuzzy") ->
        "a guess of the merge (fuzzy): read it, then take the mark away"

      not Enum.all?(translations(message), &same_placeholders?(message, &1)) ->
        "other placeholders than the English"

      true ->
        nil
    end
  end

  defp translations(%{msgstr: %{} = forms}), do: forms |> Map.values() |> written()
  defp translations(%{msgstr: text}), do: written([text])

  defp written(texts), do: texts |> Enum.map(&IO.iodata_to_binary/1) |> Enum.reject(&(&1 == ""))

  # A plural form may leave the number out ("one player") or name it: gettext always passes `count`.
  defp same_placeholders?(%Message.Plural{} = message, translation) do
    allowed = ["%{count}" | message |> texts() |> Enum.flat_map(&placeholders/1)]
    placeholders(translation) -- allowed == []
  end

  defp same_placeholders?(message, translation),
    do: placeholders(translation) == message |> texts() |> hd() |> placeholders()

  defp placeholders(text),
    do: ~r/%\{\w+\}/ |> Regex.scan(text) |> List.flatten() |> Enum.uniq() |> Enum.sort()
end
