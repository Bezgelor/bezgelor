defmodule BezgelorApi.Runs.Router do
  @moduledoc """
  The feed's listener (docs/design/run-feed.md): `GET /hello` and `GET /feed?after=...&wait=...`, which
  clients read runs from. It starts only when the feed is set up (`Bezgelor.Runs.configured?/0`), on its own address
  (`RUN_FEED_LISTEN`, loopback by default). The web server in front passes one path of the public site to it, and nothing
  else of this server is behind it.

  Before anything else, each request passes

    1. **a limit** for each address: 10 requests in a second, else 429;
    2. **the key** (`Authorization: Bearer ...`), compared in constant time, else 401.

  At most four clients read at once and an answer holds about a megabyte (`Bezgelor.Runs.Feed`). Reading touches the
  feed's own database and nothing else. A client that hangs up ends its request.
  """

  use Plug.Router

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Feed, Readers}

  @rate_window_ms 1_000
  @rate_limit 10
  @most_seq 9_007_199_254_740_991

  plug(:match)
  plug(:limit)
  plug(:check_key)
  plug(:fetch_query_params)
  plug(:dispatch)

  get "/hello" do
    json(conn, 200, %{
      protocol: 1,
      realm: BezgelorCore.Realm.name(),
      project: "Bezgelor",
      latest: Readers.latest() || 0
    })
  end

  get "/feed" do
    with {:ok, seq} <- number(conn.query_params["after"]),
         {:ok, wait} <- number(conn.query_params["wait"]) do
      gzip? =
        conn |> get_req_header("accept-encoding") |> Enum.any?(&String.contains?(&1, "gzip"))

      case Feed.read(seq, wait, fn lines ->
             if gzip? and lines != [], do: :zlib.gzip(lines), else: lines
           end) do
        {:ok, answer} ->
          lines(conn, answer, gzip? and answer.lines != [])

        {:error, :full} ->
          conn
          |> put_resp_header("retry-after", "5")
          |> json(429, %{error: "Too many clients are reading. Try again in a moment."})

        {:error, :down} ->
          conn
          |> put_resp_header("retry-after", "10")
          |> json(503, %{error: "The feed is down for the moment."})
      end
    else
      :error -> json(conn, 400, %{error: "`after` and `wait` are whole numbers."})
    end
  end

  match _ do
    json(conn, 404, %{error: "There is nothing here."})
  end

  defp lines(conn, %{lines: lines, latest: latest}, packed?) do
    conn =
      conn
      |> put_resp_header("content-type", "application/x-ndjson")
      |> put_resp_header("feed-latest", to_string(latest))
      |> put_resp_header("cache-control", "no-store")

    conn = if packed?, do: put_resp_header(conn, "content-encoding", "gzip"), else: conn
    send_resp(conn, 200, lines)
  end

  defp number(nil), do: {:ok, 0}

  defp number(text) do
    case Integer.parse(text) do
      {n, ""} when n in 0..@most_seq -> {:ok, n}
      _ -> :error
    end
  end

  # -- what every request passes ----------------------------------------------------------------

  defp limit(conn, _opts) do
    case Hammer.check_rate("runs:" <> address(conn), @rate_window_ms, @rate_limit) do
      {:deny, _} ->
        conn
        |> put_resp_header("retry-after", "1")
        |> json(429, %{error: "Too many requests."})
        |> halt()

      _ ->
        conn
    end
  end

  # The web server in front is on this machine and says for whom it asks. Anybody else speaks for themselves.
  defp address(%{remote_ip: ip} = conn) do
    with true <- ip in [{127, 0, 0, 1}, {0, 0, 0, 0, 0, 0, 0, 1}],
         [_ | _] = said <- get_req_header(conn, "x-forwarded-for") do
      said
      |> List.last()
      |> String.split(",")
      |> List.last()
      |> String.trim()
      |> String.slice(0, 45)
    else
      _ -> ip |> :inet.ntoa() |> to_string()
    end
  end

  defp check_key(conn, _opts) do
    given = conn |> get_req_header("authorization") |> List.first() || ""

    if Plug.Crypto.secure_compare(hash(given), hash("Bearer " <> Runs.key())),
      do: conn,
      else: conn |> json(401, %{error: "This key is not known."}) |> halt()
  end

  defp hash(text), do: :crypto.hash(:sha256, text)

  defp json(conn, status, body),
    do:
      conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
end
