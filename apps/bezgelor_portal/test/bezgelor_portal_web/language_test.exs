defmodule BezgelorPortalWeb.LanguageTest do
  @moduledoc "The reader's choice comes first, then the browser's order, then English."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorPortalWeb.Language

  @offered ["en", "fr", "de"]

  test "the chosen language wins over the browser's, when the page offers it" do
    assert Language.choose("de", "fr", @offered) == "de"
    assert Language.choose("en", "fr", @offered) == "en"

    for asked <- [nil, "", "xx", "FR\n", ["de"], %{"a" => "de"}] do
      assert Language.choose(asked, "fr", @offered) == "fr", inspect(asked)
    end
  end

  test "the browser's highest weight that is offered wins, the first of equals" do
    for {header, language} <- [
          {"fr", "fr"},
          {"fr-CA,fr;q=0.9,en;q=0.5", "fr"},
          {"DE-at", "de"},
          {"en;q=0.5, de;q=0.8", "de"},
          {"de,fr", "de"},
          {"es,it;q=0.9,fr;q=0.2", "fr"}
        ] do
      assert Language.choose(nil, header, @offered) == language, header
    end
  end

  test "English when nothing fits, and for a header that is not one" do
    for header <- ["", "es", "*", "fr;q=0", "fr;q=x", ",;,", ";q=1", "-"] do
      assert Language.choose(nil, header, @offered) == "en", header
    end

    assert Language.choose("fr", "fr", ["en"]) == "en"
  end

  test "every language a translation can be in has a name" do
    for code <- [Language.default() | BezgelorWorld.BugReport.ReleaseNotes.Parser.languages()] do
      assert is_binary(Language.name(code))
    end
  end
end
