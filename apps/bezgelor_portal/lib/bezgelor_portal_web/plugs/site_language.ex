defmodule BezgelorPortalWeb.Plugs.SiteLanguage do
  @moduledoc """
  The language of the public pages' frame (header, menus, status line and footer): the one `?lang=`
  names, or else the browser's, out of the languages that have a translation in `priv/gettext`, or else
  English (`BezgelorPortalWeb.Language`). Adding a language is adding its file; nothing here changes
  (docs/design/site-languages.md).

  The choice is not stored: a link that names a language holds for the page it opens.
  """
  import Plug.Conn

  alias BezgelorPortalWeb.Language

  @backend BezgelorPortalWeb.Gettext

  @doc "`:languages` replaces the languages that have a translation."
  def init(opts), do: opts

  def call(conn, opts) do
    case Keyword.get_lazy(opts, :languages, fn -> Gettext.known_locales(@backend) end) do
      [_only] -> conn
      languages -> choose(conn, languages)
    end
  end

  defp choose(conn, languages) do
    conn = fetch_query_params(conn)
    accepted = conn |> get_req_header("accept-language") |> Enum.join(",")
    Gettext.put_locale(@backend, Language.choose(conn.query_params["lang"], accepted, languages))

    # A cache between here and the reader must not give one reader's language to the next.
    put_resp_header(conn, "vary", "accept-language")
  end
end
