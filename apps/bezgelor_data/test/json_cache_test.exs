defmodule BezgelorData.JsonCacheTest do
  @moduledoc """
  A parsed copy of a JSON data file is used for the file it was made from and for no other
  (`BezgelorData.JsonCache`). Scratch directories only.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.JsonCache

  @moduletag :no_client_data

  setup do
    base = Path.join(System.tmp_dir!(), "bezgelor_copies_#{System.unique_integer([:positive])}")
    File.mkdir_p!(base)

    on_exit(fn ->
      File.chmod(Path.join(base, "copies"), 0o755)
      File.rm_rf!(base)
    end)

    {:ok,
     json: Path.join(base, "table.json"),
     dir: Path.join(base, "copies"),
     copy: Path.join([base, "copies", "table.etf"])}
  end

  # A copy that holds something else than its file does: what is loaded shows which of the two was read.
  defp plant_copy(ctx, json, data) do
    File.mkdir_p!(ctx.dir)
    File.write!(ctx.copy, JsonCache.encode(json, data))
  end

  test "the first load parses the file and leaves a copy", ctx do
    json = ~s({"rows": [{"id": 1}]})
    File.write!(ctx.json, json)

    assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: [%{id: 1}]}}
    assert File.read!(ctx.copy) == JsonCache.encode(json, %{rows: [%{id: 1}]})
    assert File.ls!(ctx.dir) == ["table.etf"]
  end

  # A longer text cut out of the file keeps the whole file in memory, and every read of it from a table weighs as
  # much as the file: the reader's memory is then cleaned at each.
  test "the texts of a first load hold no part of the file, as those of the copy", ctx do
    text = String.duplicate("long ", 40)

    File.write!(
      ctx.json,
      Jason.encode!(%{
        rows: [%{text: text, names: %{one: text}}],
        rest: String.duplicate("x", 100_000)
      })
    )

    for from <- ["the file", "the copy"] do
      assert {:ok, %{rows: [%{text: ^text = row, names: %{one: ^text = name}}]}} =
               JsonCache.load(ctx.json, ctx.dir)

      held = Enum.map([row, name], &:binary.referenced_byte_size/1)

      assert held == [200, 200],
             "texts of 200 bytes read from #{from} hold #{inspect(held)} bytes"
    end
  end

  test "the copy of this very file is used, also when the file is newer", ctx do
    json = ~s({"rows": "file"})
    File.write!(ctx.json, json)
    plant_copy(ctx, json, %{rows: "copy"})
    File.touch!(ctx.copy, System.os_time(:second) - 3600)

    assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: "copy"}}
  end

  test "the copy of another file is replaced, also when it is newer", ctx do
    json = ~s({"rows": "file"})
    File.write!(ctx.json, json)
    File.touch!(ctx.json, System.os_time(:second) - 3600)
    plant_copy(ctx, ~s({"rows": "another"}), %{rows: "another"})

    assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: "file"}}
    assert File.read!(ctx.copy) == JsonCache.encode(json, %{rows: "file"})
  end

  test "a copy that is cut short, empty or of the format before is made again", ctx do
    json = ~s({"rows": "file"})
    File.write!(ctx.json, json)
    good = JsonCache.encode(json, %{rows: "file"})
    without_digest = :erlang.term_to_binary(%{rows: "copy"}, [:deterministic, :compressed])

    for bad <- [binary_part(good, 0, byte_size(good) - 4), "", without_digest] do
      File.mkdir_p!(ctx.dir)
      File.write!(ctx.copy, bad)
      assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: "file"}}
      assert File.read!(ctx.copy) == good
    end
  end

  test "a file that is absent or not JSON is an error and leaves no copy", ctx do
    assert JsonCache.load(ctx.json, ctx.dir) == {:error, :enoent}

    File.write!(ctx.json, "{")
    assert {:error, %Jason.DecodeError{}} = JsonCache.load(ctx.json, ctx.dir)
    refute File.exists?(ctx.copy)
  end

  test "without a place for the copy the file is read all the same", ctx do
    File.write!(ctx.json, ~s({"rows": 1}))

    # a file where the directory should be (this refuses root too), then a directory in the copy's place
    File.write!(ctx.dir, "")
    assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: 1}}

    File.rm!(ctx.dir)
    File.mkdir_p!(ctx.copy)
    assert JsonCache.load(ctx.json, ctx.dir) == {:ok, %{rows: 1}}
    assert File.ls!(ctx.dir) == ["table.etf"]
  end

  test "two versions of a table loaded at the same time: each reader gets its own, no copy is half written",
       ctx do
    files =
      for version <- 1..2 do
        dir = Path.join(Path.dirname(ctx.json), "v#{version}")
        File.mkdir_p!(dir)
        data = %{version: version, rows: for(n <- 1..20_000, do: rem(n * n * version, 9973))}
        json = Jason.encode!(data)
        path = Path.join(dir, "table.json")
        File.write!(path, json)
        {path, data, JsonCache.encode(json, data)}
      end

    copies = for {_, _, copy} <- files, do: copy

    1..200
    |> Task.async_stream(
      fn n ->
        {path, data, _} = Enum.at(files, rem(n, 2))
        assert JsonCache.load(path, ctx.dir) == {:ok, data}
        assert File.read!(ctx.copy) in copies, "a part of a copy lies in the directory"
      end,
      max_concurrency: 8
    )
    |> Stream.run()

    assert File.ls!(ctx.dir) == ["table.etf"]
  end
end
