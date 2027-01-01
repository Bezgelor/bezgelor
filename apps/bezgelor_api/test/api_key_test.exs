defmodule BezgelorApi.ApiKeyTest do
  @moduledoc "The check in front of what a program reads with its API key (`BezgelorApi.ApiKey`)."
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Plug.Conn
  import Plug.Test

  alias BezgelorApi.{ApiKey, Router}
  alias BezgelorDb.ApiKeys

  setup do
    :ok = ApiKeys.refresh()
  end

  defp make(attrs \\ %{}) do
    base = %{name: "Run viewer", contact: "x", permissions: ["runs.read_public"], per_minute: 60}
    {:ok, row, key} = ApiKeys.issue(Map.merge(base, attrs), nil)
    {row, key}
  end

  defp ask(header) do
    conn = conn(:get, "/api/v1/key")
    conn = if header, do: put_req_header(conn, "authorization", header), else: conn
    Router.call(conn, Router.init([]))
  end

  test "the holder of a key sees what it may do" do
    {_, key} = make()
    conn = ask("Bearer " <> key)
    assert conn.status == 200

    assert Jason.decode!(conn.resp_body) == %{
             "name" => "Run viewer",
             "permissions" => ["runs.read_public"],
             "requests_per_minute" => 60,
             "expires_at" => nil
           }
  end

  test "no key, a wrong one and a revoked one get the same answer, and another program reads on" do
    {row, key} = make()
    {_, other} = make()
    assert ask("Bearer " <> key).status == 200
    {:ok, _} = ApiKeys.revoke(row.id)

    answers =
      for header <- [nil, "Bearer bak_nothing", "Basic " <> other, "Bearer " <> key],
          do: ask(header)

    assert [{401, body}] = answers |> Enum.map(&{&1.status, &1.resp_body}) |> Enum.uniq()
    refute body =~ "revoked"
    assert ask("Bearer " <> other).status == 200
  end

  test "a key in the address is not read" do
    {_, key} = make()
    assert Router.call(conn(:get, "/api/v1/key?key=" <> key), Router.init([])).status == 401
  end

  test "a key opens only what it was given" do
    {_, key} = make()
    request = :get |> conn("/runs") |> put_req_header("authorization", "Bearer " <> key)

    passed = ApiKey.call(request, ApiKey.init(permission: "runs.read_public"))
    refute passed.halted
    assert passed.assigns.api_key.permissions == ["runs.read_public"]

    refused = ApiKey.call(request, ApiKey.init(permission: "runs.read"))
    assert refused.halted
    assert refused.status == 403
  end

  test "a key that used up its minute is told when to come back" do
    {_, key} = make(%{per_minute: 1})
    # The second of two requests in one minute; a third, in case the minute ends between them.
    conn = Enum.find(for(_ <- 1..3, do: ask("Bearer " <> key)), &(&1.status == 429))
    assert [seconds] = get_resp_header(conn, "retry-after")
    assert String.to_integer(seconds) in 1..60
  end
end
