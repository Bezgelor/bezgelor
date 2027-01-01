defmodule BezgelorApi.ApiKey do
  @moduledoc """
  The check of an API key (`BezgelorDb.ApiKeys`, docs/design/api-keys.md), as a plug in front of what a program reads:

      plug(BezgelorApi.ApiKey, permission: "runs.read")

  The key comes as `Authorization: Bearer <key>` and only so: one in the address would end up in logs. The answers:

    * 401 for no key, one that is not known, was revoked or has expired: always the same words;
    * 429 with `retry-after` when the key has used up its requests for this minute;
    * 403 when the key works but was not given the permission.

  A request that passes has the key's entry in `conn.assigns.api_key` (`t:BezgelorDb.ApiKeys.entry/0`): who asks and
  what else they may see. No answer and no log line holds the key. The check asks no database.
  """

  @behaviour Plug

  import Plug.Conn

  alias BezgelorDb.ApiKeys

  @impl true
  def init(opts), do: Keyword.get(opts, :permission)

  @impl true
  def call(conn, permission) do
    with {:ok, key} <- bearer(conn),
         {:ok, entry} <- ApiKeys.check(key) do
      if permission == nil or permission in entry.permissions,
        do: assign(conn, :api_key, entry),
        else: conn |> json(403, %{error: "This key may not read this."}) |> halt()
    else
      {:error, {:too_many, seconds}} ->
        conn
        |> put_resp_header("retry-after", to_string(seconds))
        |> json(429, %{error: "This key has used up its requests for this minute."})
        |> halt()

      _ ->
        conn |> json(401, %{error: "This key is not known."}) |> halt()
    end
  end

  defp bearer(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> key] -> {:ok, key}
      _ -> :error
    end
  end

  @doc "An answer in JSON that nobody on the way keeps."
  @spec json(Plug.Conn.t(), pos_integer(), map()) :: Plug.Conn.t()
  def json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, Jason.encode!(body))
  end
end
