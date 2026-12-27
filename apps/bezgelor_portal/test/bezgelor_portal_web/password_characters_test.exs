defmodule BezgelorPortalWeb.PasswordCharactersTest do
  @moduledoc """
  A password that signs in to the game signs in to the website, whatever characters it holds: the same
  password is tried with the game's own handshake (SRP6, the client's side) and through the website's
  sign-in form, as a browser encodes it.

  The game client's password box holds 16 characters (`UI/ClientLoginForms.xml`, `MaxTextLength`).
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.SRP6
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.Account

  Code.require_file("../../../bezgelor_auth/test/support/srp6_client.ex", __DIR__)

  # {name, password, the form body a browser (URLSearchParams) makes of it}
  @passwords [
    {"ampersand", "Aa1&b&amp;c",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%26b%26amp%3Bc"},
    {"angles", "Aa1<b>c</b>",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%3Cb%3Ec%3C%2Fb%3E"},
    {"quotes", "Aa1\"b'c`d",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%22b%27c%60d"},
    {"percent", "Aa1%25%zz+b",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%2525%25zz%2Bb"},
    {"plus", "Aa1+b c+d",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%2Bb+c%2Bd"},
    {"equals", "Aa1=b;c\#d?e/f",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%3Db%3Bc%23d%3Fe%2Ff"},
    {"brackets", "Aa1[b]{c}|d",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%5Bb%5D%7Bc%7D%7Cd"},
    {"backslash", "Aa1\\b\\nc\\u00e4",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%5Cb%5Cnc%5Cu00e4"},
    {"dollar", "Aa1$b!c~d^e*f",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%24b%21c%7Ed%5Ee*f"},
    {"leading_space", "  Aa1bcdef",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=++Aa1bcdef"},
    {"trailing_space", "Aa1bcdef  ",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1bcdef++"},
    {"umlauts", "Aa1\u{E4}\u{F6}\u{FC}\u{DF}\u{C4}\u{D6}\u{DC}",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%C3%A4%C3%B6%C3%BC%C3%9F%C3%84%C3%96%C3%9C"},
    {"decomposed", "Aa1a\u{308}o\u{308}bc",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1a%CC%88o%CC%88bc"},
    {"euro", "Aa1\u{20AC}\u{A3}\u{A7}\u{B0}\u{B5}",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%E2%82%AC%C2%A3%C2%A7%C2%B0%C2%B5"},
    {"cyrillic", "\u{41F}\u{430}\u{440}\u{43E}\u{43B}\u{44C}12\u{410}\u{431}",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=%D0%9F%D0%B0%D1%80%D0%BE%D0%BB%D1%8C12%D0%90%D0%B1"},
    {"chinese", "\u{5BC6}\u{7801}\u{5BC6}\u{7801}\u{5BC6}\u{7801}\u{5BC6}\u{7801}",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=%E5%AF%86%E7%A0%81%E5%AF%86%E7%A0%81%E5%AF%86%E7%A0%81%E5%AF%86%E7%A0%81"},
    {"emoji", "Aa1bcde\u{1F600}f",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1bcde%F0%9F%98%80f"},
    {"mixed_case", "PaSsWoRdXy",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=PaSsWoRdXy"},
    {"sixteen", "Aa1&bcdefgh+ijk%",
     "login%5Bemail%5D=EMAIL&login%5Bpassword%5D=Aa1%26bcdefgh%2Bijk%25"}
  ]

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Hammer.delete_buckets("login:127.0.0.1")
    :ok
  end

  defp account(password) do
    email = "Chars#{System.unique_integer([:positive])}@example.invalid"
    {:ok, account} = Accounts.create_account(email, password)
    account
  end

  defp visitor do
    n = System.unique_integer([:positive])
    build_conn() |> put_req_header("x-forwarded-for", "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}")
  end

  # The game's sign-in: the client proves the password it holds, at most 16 characters of it.
  defp game?(%Account{} = account, typed) do
    account = Repo.get!(Account, account.id)
    salt = Base.decode16!(account.salt)
    {:ok, server} = SRP6.new_server(account.email, salt, Base.decode16!(account.verifier))
    {:ok, b, server} = SRP6.server_credentials(server)
    box = String.slice(typed, 0, 16)
    {a, m1, _key} = BezgelorAuth.Test.Srp6Client.respond(account.email, box, salt, b)
    {:ok, server} = SRP6.calculate_secret(server, a)
    {:ok, _key, server} = SRP6.calculate_session_key(server)
    match?({:ok, _}, SRP6.verify_client_evidence(server, m1))
  end

  # The website's sign-in page; `params` as the socket decodes a browser's form.
  defp website?(params) do
    {:ok, view, _html} = live(visitor(), ~p"/login")
    render_submit(view, "login", params)
    has_element?(view, "#login-callback[phx-trigger-action]")
  end

  defp website?(account, typed), do: website?(%{"login" => %{"email" => account.email, "password" => typed}})

  for {name, password, body} <- @passwords do
    @password password
    @body body
    test "#{name}: the game and the website take the same password" do
      account = account(@password)
      assert game?(account, @password), "the game"
      params = Plug.Conn.Query.decode(String.replace(@body, "EMAIL", URI.encode_www_form(account.email)))
      assert params["login"]["password"] == @password, "the browser's form"
      assert website?(params), "the website"
      # Letter case counts in both.
      other = if String.upcase(@password) == @password, do: String.downcase(@password), else: String.upcase(@password)

      if other != @password do
        refute game?(account, other)
        refute website?(account, other)
      end
    end
  end

  test "set on the reset page from a longer one: the page keeps 16 characters, and what then signs in" do
    long = "Aa1bcdefghijklmnopqrst&uvw"
    account = account("oldpassword1")
    {:ok, account} = Accounts.reset_password(Repo.get!(Account, account.id), String.slice(long, 0, 16))
    IO.puts("RESULT long password: game=#{game?(account, long)} website_full=#{website?(account, long)} website_first16=#{website?(account, String.slice(long, 0, 16))}")
  end
end
