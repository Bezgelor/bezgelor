defmodule BezgelorData.CompilerTest do
  @moduledoc """
  The contract of `BezgelorData.Compiler`: compiled data is used only when its manifest matches the
  source, is built where the release build says, and is never silently stale. Scratch directories
  only, so no client data is needed.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Compiler
  alias BezgelorData.Compiler.Error

  @moduletag :no_client_data

  setup do
    base =
      Path.join(System.tmp_dir!(), "bezgelor_compiler_test_#{System.unique_integer([:positive])}")

    src = Path.join(base, "src")
    dir = Path.join(base, "compiled")
    empty = Path.join(base, "extracted")
    File.mkdir_p!(src)
    File.mkdir_p!(empty)

    previous_designed = Application.get_env(:bezgelor_data, :designed_dir)
    previous_extracted = Application.get_env(:bezgelor_data, :extracted_dir)
    previous_env = System.get_env("BEZGELOR_COMPILED_DIR")
    Application.put_env(:bezgelor_data, :designed_dir, src)
    Application.put_env(:bezgelor_data, :extracted_dir, empty)
    System.delete_env("BEZGELOR_COMPILED_DIR")

    on_exit(fn ->
      restore(:designed_dir, previous_designed)
      restore(:extracted_dir, previous_extracted)
      # Unset again when it was unset: a test here sets it, and a leftover value
      # leaks into later modules (DataDirTest's cache_dir/0 test, by seed).
      if previous_env,
        do: System.put_env("BEZGELOR_COMPILED_DIR", previous_env),
        else: System.delete_env("BEZGELOR_COMPILED_DIR")
      File.chmod(dir, 0o755)
      File.rm_rf!(base)
    end)

    %{src: src, dir: dir, source: &Compiler.designed_source/1}
  end

  defp restore(key, nil), do: Application.delete_env(:bezgelor_data, key)
  defp restore(key, value), do: Application.put_env(:bezgelor_data, key, value)

  defp write_json(src, name, data), do: File.write!(Path.join(src, name), Jason.encode!(data))

  defp creatures(name), do: %{creatures: [%{id: 1, name: name}]}

  # Root writes into a read-only directory, so the read-only cases only mean something otherwise.
  defp can_test_read_only? do
    dir = Path.join(System.tmp_dir!(), "compiler_probe_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.chmod!(dir, 0o555)
    result = not Compiler.writable?(dir)
    File.chmod!(dir, 0o755)
    File.rm_rf!(dir)
    result
  end

  describe "build!/2" do
    test "compiles the sources that are present and writes a manifest that matches them", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))

      assert ["creatures.etf"] = Compiler.build!(ctx.dir, ctx.source)

      assert File.regular?(Path.join(ctx.dir, "creatures.etf"))

      assert {:ok, [%{id: 1, name: "Grit"}]} =
               Compiler.load_etf(Path.join(ctx.dir, "creatures.etf"), "creatures")

      assert %{"format" => 1, "files" => %{"creatures.etf" => %{"source" => "creatures.json"}}} =
               ctx.dir |> Path.join("manifest.json") |> File.read!() |> Jason.decode!()

      assert Compiler.status(ctx.dir, ctx.source) == :current
    end

    test "a source that is absent is not an error and not compiled", ctx do
      assert [] = Compiler.build!(ctx.dir, ctx.source)
      assert Compiler.status(ctx.dir, ctx.source) == :current
      refute File.exists?(Path.join(ctx.dir, "creatures.etf"))
    end

    test "invalid JSON fails the build", ctx do
      File.write!(Path.join(ctx.src, "creatures.json"), "{not json")

      assert_raise Error, ~r/creatures.json is not valid JSON/, fn ->
        Compiler.build!(ctx.dir, ctx.source)
      end
    end
  end

  describe "status/2" do
    test "an empty directory is outdated: every present source is absent", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))

      assert Compiler.status(ctx.dir, ctx.source) == {:outdated, [{:absent, "creatures.etf"}]}
    end

    test "a source changed after the build is stale, not current", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      Compiler.build!(ctx.dir, ctx.source)

      write_json(ctx.src, "creatures.json", creatures("Changed"))

      assert Compiler.status(ctx.dir, ctx.source) == {:outdated, [{:stale, "creatures.etf"}]}
    end

    test "a manifest of another format is no manifest", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      Compiler.build!(ctx.dir, ctx.source)

      ctx.dir |> Path.join("manifest.json") |> File.write!(~s({"format": 99, "files": {}}))

      assert Compiler.status(ctx.dir, ctx.source) == {:outdated, [{:absent, "creatures.etf"}]}
    end

    test "a compiled file deleted after the build is absent", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      Compiler.build!(ctx.dir, ctx.source)

      File.rm!(Path.join(ctx.dir, "creatures.etf"))

      assert Compiler.status(ctx.dir, ctx.source) == {:outdated, [{:absent, "creatures.etf"}]}
    end
  end

  describe "ensure!/2" do
    test "absent and writable: compiles into the directory, as the first start does", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))

      assert :ok = Compiler.ensure!(ctx.dir, ctx.source)
      assert Compiler.status(ctx.dir, ctx.source) == :current
    end

    test "stale and writable: recompiles, so stale data is never used", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      Compiler.ensure!(ctx.dir, ctx.source)
      write_json(ctx.src, "creatures.json", creatures("Changed"))

      assert :ok = Compiler.ensure!(ctx.dir, ctx.source)

      assert {:ok, [%{name: "Changed"}]} =
               Compiler.load_etf(Path.join(ctx.dir, "creatures.etf"), "creatures")
    end

    test "current and read-only: loads without writing anything (the release)", ctx do
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      Compiler.build!(ctx.dir, ctx.source)
      before = File.ls!(ctx.dir) |> Enum.sort()
      File.chmod!(ctx.dir, 0o555)

      assert :ok = Compiler.ensure!(ctx.dir, ctx.source)
      assert File.ls!(ctx.dir) |> Enum.sort() == before
    end

    test "stale and read-only: raises, naming the directory and the fix", ctx do
      if can_test_read_only?() do
        write_json(ctx.src, "creatures.json", creatures("Grit"))
        Compiler.build!(ctx.dir, ctx.source)
        write_json(ctx.src, "creatures.json", creatures("Changed"))
        File.chmod!(ctx.dir, 0o555)

        error = assert_raise Error, fn -> Compiler.ensure!(ctx.dir, ctx.source) end

        assert error.message =~ ctx.dir
        assert error.message =~ "creatures.etf stale"
        assert error.message =~ "deploy/build-release.sh"
        assert error.message =~ "BEZGELOR_COMPILED_DIR"
      end
    end

    test "absent and read-only: raises rather than serving JSON from nowhere", ctx do
      if can_test_read_only?() do
        write_json(ctx.src, "creatures.json", creatures("Grit"))
        File.mkdir_p!(ctx.dir)
        File.chmod!(ctx.dir, 0o555)

        assert_raise Error, ~r/is not writable/, fn -> Compiler.ensure!(ctx.dir, ctx.source) end
      end
    end
  end

  describe "reproducible output" do
    # A release built twice from one commit must ship the same bytes, or the hot-load comparison
    # (bezgelor-release) refuses every hot deploy. The texts table has 300 keys: a map that large
    # is encoded in a different order in each VM unless the encoding is :deterministic. Each build
    # runs in a fresh VM (mix run), as the release build and the server's start do.
    @tag timeout: 180_000
    test "the same source compiled in two fresh VMs gives identical files, manifest included",
         ctx do
      base = Path.dirname(ctx.src)
      source = Path.join(base, "repro_src")
      File.mkdir_p!(source)
      write_texts(source, Enum.map(1..300, &to_string/1))
      write_creatures(source)

      first = fresh_build(base, "repro_first", source)
      second = fresh_build(base, "repro_second", source)

      assert File.ls!(first) |> Enum.sort() == ~w(creatures.etf manifest.json texts.etf)
      assert File.ls!(second) |> Enum.sort() == File.ls!(first) |> Enum.sort()

      for file <- File.ls!(first) do
        assert File.read!(Path.join(first, file)) == File.read!(Path.join(second, file)),
               "#{file} differs between two builds of the same source"
      end

      refute File.read!(Path.join(first, "manifest.json")) =~ "built"
    end

    @tag timeout: 180_000
    test "the key order of a JSON object does not change the compiled bytes", ctx do
      base = Path.dirname(ctx.src)
      ids = Enum.map(1..300, &to_string/1)
      ordered = Path.join(base, "order_ascending")
      reversed = Path.join(base, "order_descending")
      File.mkdir_p!(ordered)
      File.mkdir_p!(reversed)
      write_texts(ordered, ids)
      write_texts(reversed, Enum.reverse(ids))

      a = fresh_build(base, "order_out_a", ordered)
      b = fresh_build(base, "order_out_b", reversed)

      # The sources differ in bytes (so the manifest's digests do), the compiled table must not.
      refute File.read!(Path.join(ordered, "texts.json")) ==
               File.read!(Path.join(reversed, "texts.json"))

      assert File.read!(Path.join(a, "texts.etf")) == File.read!(Path.join(b, "texts.etf"))
    end
  end

  defp write_texts(dir, ids) do
    body = Enum.map_join(ids, ",", fn id -> ~s("#{id}":"text #{id}") end)
    File.write!(Path.join(dir, "texts.json"), ~s({"texts":{#{body}}}))
  end

  defp write_creatures(dir) do
    write_json(dir, "creatures.json", %{
      creatures: [%{id: 1, name: "Grit"}, %{id: 2, name: "Vow"}]
    })
  end

  # Compiles `source` in a fresh VM into a new directory under `base`, and returns that directory.
  defp fresh_build(base, name, source) do
    out = Path.join(base, name)

    expr =
      ~s|BezgelorData.Compiler.build!(System.fetch_env!("OUT_DIR"), fn name -> | <>
        ~s|path = Path.join(System.fetch_env!("SRC_DIR"), name); if File.regular?(path), do: path end)|

    {output, status} =
      System.cmd("mix", ["run", "--no-start", "-e", expr],
        cd: File.cwd!(),
        env: [{"OUT_DIR", out}, {"SRC_DIR", source}],
        stderr_to_stdout: true
      )

    assert status == 0, "mix run failed:\n#{output}"
    out
  end

  describe "cache_dir/0" do
    test "BEZGELOR_COMPILED_DIR names the directory outright", ctx do
      System.put_env("BEZGELOR_COMPILED_DIR", ctx.dir)
      assert BezgelorData.DataDir.cache_dir() == ctx.dir
      assert Compiler.compiled_dir() == ctx.dir
    end

    test "without it, the app's priv/compiled", _ctx do
      assert BezgelorData.DataDir.cache_dir() ==
               Application.app_dir(:bezgelor_data, "priv/compiled")
    end
  end

  test "load_json/2: the texts hold no part of the file they were read from", ctx do
    name = String.duplicate("long ", 40)

    write_json(ctx.src, "creatures.json", %{
      creatures: [%{id: 1, name: name}],
      rest: String.duplicate("x", 100_000)
    })

    assert {:ok, [%{name: ^name = read}]} =
             Compiler.load_json(Path.join(ctx.src, "creatures.json"), "creatures")

    assert :binary.referenced_byte_size(read) == 200
  end

  describe "load_data/2 reads the compiled file only when the manifest lists it" do
    setup ctx do
      # The outer setup restores the environment after each test.
      System.put_env("BEZGELOR_COMPILED_DIR", ctx.dir)
      write_json(ctx.src, "creatures.json", creatures("Grit"))
      :ok
    end

    test "a listed, matching compiled file is the one read", ctx do
      Compiler.build!(ctx.dir, ctx.source)
      # Same manifest, different content: proves the compiled file is what is read.
      File.write!(
        Path.join(ctx.dir, "creatures.etf"),
        :erlang.term_to_binary(%{creatures: [%{id: 2}]})
      )

      assert {:ok, [%{id: 2}]} = Compiler.load_data("creatures.json", "creatures")
    end

    test "an unlisted compiled file is ignored in favour of the JSON", ctx do
      Compiler.build!(ctx.dir, ctx.source)

      File.write!(
        Path.join(ctx.dir, "creatures.etf"),
        :erlang.term_to_binary(%{creatures: [%{id: 2}]})
      )

      File.write!(Path.join(ctx.dir, "manifest.json"), ~s({"format": 1, "files": {}}))

      assert {:ok, [%{id: 1, name: "Grit"}]} = Compiler.load_data("creatures.json", "creatures")
    end
  end
end
