defmodule BezgelorDb.ApiKeysTest do
  @moduledoc "Keys for programs that read this server's data: made once, checked without the database, revoked at once."
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Ecto.Query

  alias BezgelorDb.{ApiKeys, Repo}
  alias BezgelorDb.Schema.ApiKey

  # What another test left in memory goes: its rows are rolled back.
  setup do
    :ok = ApiKeys.refresh()
  end

  defp make(attrs \\ %{}) do
    base = %{name: "Run viewer", contact: "its author", permissions: ["runs.read"], per_minute: 5}
    {:ok, row, key} = ApiKeys.issue(Map.merge(base, attrs), nil)
    {row, key}
  end

  defp queries(fun) do
    test = self()
    id = "api-keys-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:bezgelor_db, :repo, :query],
      fn _, _, _, _ -> send(test, :query) end,
      nil
    )

    result = fun.()
    :telemetry.detach(id)
    {result, self() |> Process.info(:messages) |> elem(1) |> Enum.count(&(&1 == :query))}
  end

  test "a key works at once, and only its hash is stored" do
    {row, key} = make()
    assert {:ok, %{id: id, permissions: ["runs.read"]}} = ApiKeys.check(key)
    assert id == row.id

    stored = Repo.one!(from(k in "api_keys", where: k.id == ^row.id, select: k.key_hash))
    assert stored == :crypto.hash(:sha256, key)
    refute inspect(row) =~ Base.encode16(stored)
  end

  test "checking asks no database" do
    {row, key} = make()

    {results, count} =
      queries(fn ->
        {ApiKeys.check(key), ApiKeys.check("bak_unknown"), ApiKeys.working?(row.id)}
      end)

    assert {{:ok, _}, {:error, :unknown}, true} = results
    assert count == 0
  end

  test "a revoked, an expired and an unknown key are refused alike; the others go on" do
    {row, revoked} = make()
    {_, other} = make()
    {_, ends} = make(%{expires_at: DateTime.add(DateTime.utc_now(), 60)})
    test = self()

    :telemetry.attach(
      "revoked",
      [:bezgelor, :api_key, :revoked],
      fn _, _, meta, _ -> send(test, meta) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("revoked") end)

    assert {:ok, _} = ApiKeys.revoke(row.id)
    id = row.id
    assert_received %{key_id: ^id}
    refute ApiKeys.working?(id)

    later = System.os_time(:second) + 61

    for refused <- [
          ApiKeys.check(revoked),
          ApiKeys.check(ends, later),
          ApiKeys.check("bak_x"),
          ApiKeys.check(nil)
        ],
        do: assert(refused == {:error, :unknown})

    assert {:ok, _} = ApiKeys.check(other)
    assert {:ok, _} = ApiKeys.check(ends)
    assert {:error, :not_found} = ApiKeys.revoke(id)
  end

  test "reading the table again keeps what works and drops what was revoked elsewhere" do
    {row, key} = make()
    {_, other} = make()

    Repo.update_all(from(k in ApiKey, where: k.id == ^row.id),
      set: [revoked_at: DateTime.utc_now(:second)]
    )

    :ok = ApiKeys.refresh()
    assert {:error, :unknown} = ApiKeys.check(key)
    assert {:ok, _} = ApiKeys.check(other)
  end

  test "each key has its own number of requests a minute" do
    {_, key} = make(%{per_minute: 2})
    {_, other} = make(%{per_minute: 2})
    minute = 60 * 1_000_000

    assert {:ok, _} = ApiKeys.check(key, minute)
    assert {:ok, _} = ApiKeys.check(key, minute + 1)
    assert {:error, {:too_many, 50}} = ApiKeys.check(key, minute + 10)
    assert {:ok, _} = ApiKeys.check(other, minute + 10)
    assert {:ok, _} = ApiKeys.check(key, minute + 60)
  end

  test "when a key was last used is written by the next round" do
    {row, key} = make()
    {:ok, _} = ApiKeys.check(key)
    assert Repo.get!(ApiKey, row.id).last_used_at == nil
    :ok = ApiKeys.refresh()
    assert %DateTime{} = Repo.get!(ApiKey, row.id).last_used_at
  end

  test "replacing makes a second key with the same permissions; both work until the old one is revoked" do
    {old, old_key} =
      make(%{
        permissions: ["runs.read_public"],
        expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      })

    {:ok, new, new_key} = ApiKeys.replace(old.id, nil)

    assert new.permissions == ["runs.read_public"]
    assert_in_delta DateTime.diff(new.expires_at, DateTime.utc_now()), 30 * 86_400, 60
    assert {:ok, _} = ApiKeys.check(old_key)
    assert {:ok, _} = ApiKeys.check(new_key)

    {:ok, _} = ApiKeys.revoke(old.id)
    assert {:ok, _} = ApiKeys.check(new_key)
    assert {:error, :not_found} = ApiKeys.replace(old.id, nil)
  end

  test "a key needs a name, a contact and a permission there is" do
    good = %{name: "n", contact: "c", permissions: ["runs.read"], per_minute: 5}

    for {field, value} <- [
          name: "",
          contact: nil,
          permissions: [],
          permissions: ["admin"],
          per_minute: 0,
          expires_at: ~U[2020-01-01 00:00:00Z]
        ] do
      assert {:error, %{errors: errors}} = ApiKeys.issue(Map.put(good, field, value), nil)
      assert Keyword.has_key?(errors, field), "#{field} #{inspect(value)}"
    end
  end
end
