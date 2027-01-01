defmodule BezgelorData.DataDirTest do
  @moduledoc """
  The directory resolution of `BezgelorData.DataDir` and the tags the app test
  helpers derive from it. No client data needed: the extracted directory is a
  scratch one.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorData.DataDir

  # Needs no client data: the directories are scratch ones.
  @moduletag :no_client_data

  @tmp Path.join(
         System.tmp_dir!(),
         "bezgelor_data_dir_test_#{System.unique_integer([:positive])}"
       )
  @designed_tmp Path.join(
                  System.tmp_dir!(),
                  "bezgelor_data_dir_test_designed_#{System.unique_integer([:positive])}"
                )

  setup do
    previous = Application.get_env(:bezgelor_data, :extracted_dir)
    Application.put_env(:bezgelor_data, :extracted_dir, @tmp)
    File.mkdir_p!(@tmp)

    on_exit(fn ->
      if previous do
        Application.put_env(:bezgelor_data, :extracted_dir, previous)
      else
        Application.delete_env(:bezgelor_data, :extracted_dir)
      end

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # Points both directories at scratch ones so the tests are about the resolution
  # rule alone and do not depend on the checkout's extracted or designed files.
  defp isolate_designed do
    File.mkdir_p!(@designed_tmp)
    previous = Application.get_env(:bezgelor_data, :designed_dir)
    Application.put_env(:bezgelor_data, :designed_dir, @designed_tmp)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :designed_dir, previous),
        else: Application.delete_env(:bezgelor_data, :designed_dir)

      File.rm_rf!(@designed_tmp)
    end)
  end

  test "extracted/0 is the app env, then BEZGELOR_DATA_DIR, then the user data home" do
    assert DataDir.extracted() == @tmp

    Application.delete_env(:bezgelor_data, :extracted_dir)

    # Put back the run's own BEZGELOR_DATA_DIR: the tests after this one read the client tables from it.
    previous = System.get_env("BEZGELOR_DATA_DIR")
    on_exit(fn -> restore_env("BEZGELOR_DATA_DIR", previous) end)
    System.put_env("BEZGELOR_DATA_DIR", "/tmp/some-client-data")

    assert DataDir.extracted() == "/tmp/some-client-data"

    System.delete_env("BEZGELOR_DATA_DIR")

    expected =
      case System.get_env("XDG_DATA_HOME") do
        nil -> Path.join([System.user_home!(), ".local", "share", "bezgelor", "data"])
        home -> Path.join(home, "bezgelor/data")
      end

    assert DataDir.extracted() == expected
    refute DataDir.extracted() =~ System.user_home!() <> "/Work"
  end

  test "designed/0 is the app's priv/data" do
    assert DataDir.designed() == Application.app_dir(:bezgelor_data, "priv/data")
    assert File.dir?(DataDir.designed())
  end

  test "resolve/1 prefers the extracted file, falls back to the designed one" do
    Path.join(@tmp, "creatures.json") |> File.write!("[]")

    assert DataDir.resolve("creatures.json") == Path.join(@tmp, "creatures.json")
    # A designed file stays designed when the extracted one is absent; the
    # result does not have to exist.
    assert DataDir.resolve("public_event_definitions.json") ==
             Path.join(DataDir.designed(), "public_event_definitions.json")

    assert DataDir.resolve("nope.json") == Path.join(DataDir.designed(), "nope.json")
  end

  test "available?/0 is the fixed core: creatures, quests and Spell4Effects" do
    isolate_designed()

    # No extracted file and no designed fallback: the core is not there. The
    # BEZGELOR_NO_CLIENT_DATA switch forces the same answer in a full checkout.
    System.put_env("BEZGELOR_NO_CLIENT_DATA", "1")
    on_exit(fn -> System.delete_env("BEZGELOR_NO_CLIENT_DATA") end)
    refute DataDir.available?()

    for file <- DataDir.core_extracted(), do: Path.join(@tmp, file) |> File.write!("[]")
    System.delete_env("BEZGELOR_NO_CLIENT_DATA")
    assert DataDir.available?()

    File.rm!(Path.join(@tmp, "quests.json"))
    refute DataDir.available?()
  end

  test "the extracted and designed file sets do not overlap" do
    # priv/provenance.json classifies every file under priv/data: the extracted client tables are the PascalCase TblExtractor
    # outputs and the lower-case files listed as excluded in priv/provenance.json.
    # The designed set is the registry's record and whole-file entries. Names in
    # the two sets must not collide, or resolve/1 could pick the wrong one.
    # Both sets come from the registry, not from the files present, so this holds
    # in the public repository too (the extracted files are not shipped).
    registry =
      :bezgelor_data
      |> :code.priv_dir()
      |> Path.join("provenance.json")
      |> File.read!()
      |> Jason.decode!()

    designed = MapSet.new(Map.keys(registry["records"]) ++ Map.keys(registry["files"]))

    extracted =
      registry["excluded"]["files"] |> Map.keys() |> Enum.map(&Path.basename/1) |> MapSet.new()

    assert MapSet.size(extracted) > 0
    assert MapSet.disjoint?(designed, extracted)

    # With the extracted dir empty, every designed name resolves under priv/data.
    isolate_designed()

    for name <- designed do
      assert DataDir.resolve(name) == Path.join(DataDir.designed(), name)
    end
  end

  test "test_tags/0 only includes :no_client_data without the client data" do
    # A run with REQUIRE_CLIENT_DATA=1 is about the real data; the scratch directory here is empty on purpose.
    for name <- ["BEZGELOR_NO_CLIENT_DATA", "REQUIRE_CLIENT_DATA"] do
      previous = System.get_env(name)
      on_exit({:env, name}, fn -> restore_env(name, previous) end)
      System.delete_env(name)
    end

    write_extraction()
    # The third-party tags depend on other files (the next test); only the client part here.
    assert {exclude, []} = DataDir.test_tags()
    refute :test in exclude

    # Exercise the fallback even when the suite requires a complete extraction.
    required = System.get_env("REQUIRE_CLIENT_DATA")
    on_exit(fn -> restore_env("REQUIRE_CLIENT_DATA", required) end)
    System.put_env("REQUIRE_CLIENT_DATA", "0")
    System.put_env("BEZGELOR_NO_CLIENT_DATA", "1")

    {exclude, include} = DataDir.test_tags()
    assert :test in exclude
    assert include == [:no_client_data]
  end

  # A complete scratch extraction: the core and the required tables.
  defp write_extraction do
    for file <- DataDir.core_extracted() ++ DataDir.required_extracted(),
        do: Path.join(@tmp, file) |> File.write!("[]")
  end

  test "missing_required/0 names a required table an extraction lacks, and only then" do
    isolate_designed()
    previous = System.get_env("BEZGELOR_NO_CLIENT_DATA")
    on_exit(fn -> restore_env("BEZGELOR_NO_CLIENT_DATA", previous) end)
    System.delete_env("BEZGELOR_NO_CLIENT_DATA")

    # No client data at all: nothing extracted is expected.
    assert DataDir.missing_required() == []

    # The core without PositionalRequirement.json: an older extraction.
    for file <- DataDir.core_extracted(), do: Path.join(@tmp, file) |> File.write!("[]")
    assert "PositionalRequirement.json" in DataDir.required_extracted()

    assert [{"PositionalRequirement.json", consequence}] = DataDir.missing_required()
    assert consequence =~ "type 108"

    write_extraction()
    assert DataDir.missing_required() == []
  end

  test "outdated_extracted/0 names an attack table an older extractor made, and the start logs it" do
    isolate_designed()
    previous = System.get_env("BEZGELOR_NO_CLIENT_DATA")
    on_exit(fn -> restore_env("BEZGELOR_NO_CLIENT_DATA", previous) end)
    System.delete_env("BEZGELOR_NO_CLIENT_DATA")

    write = fn key, id, spell ->
      rows = [%{ID: 2, spell4Id: 5960}, %{ID: id, spell4Id: spell}]
      File.write!(Path.join(@tmp, key <> ".json"), Jason.encode!(%{key => rows}))
    end

    # The old rule's attack (2605), and no client data around it: nothing is expected.
    write.("creature_auto_attacks", 227, 2605)
    write.("creature_display_attacks", 21_480, 2605)
    assert DataDir.outdated_extracted() == []

    write_extraction()

    assert [{"creature_auto_attacks.json", consequence}, {"creature_display_attacks.json", consequence}] =
             DataDir.outdated_extracted()

    # (the server's log formatter is bezgelor_core's, which this app has not got when its tests run alone: a captured line needs
    # a format of its own)
    log = capture_log([format: "$message\n"], fn -> assert DataDir.report_outdated_extracted() == :ok end)
    assert log =~ "creature_auto_attacks.json"
    assert log =~ "attack table older than this build, creatures keep their usual attack"

    # One of the two extracted again
    write.("creature_auto_attacks", 227, 6916)
    assert [{"creature_display_attacks.json", _}] = DataDir.outdated_extracted()

    write.("creature_display_attacks", 21_480, 6916)
    assert DataDir.outdated_extracted() == []
    assert capture_log([format: "$message\n"], fn -> DataDir.report_outdated_extracted() end) == ""

    # Absent or unreadable: not this check's
    File.rm!(Path.join(@tmp, "creature_auto_attacks.json"))
    File.write!(Path.join(@tmp, "creature_display_attacks.json"), "{")
    assert DataDir.outdated_extracted() == []
  end

  # Restores an environment variable to what it was before the test.
  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)

  test "test_tags/0 excludes the third-party tags when their files are absent" do
    isolate_designed()
    # Client data present here, so only the third-party tags show.
    previous = System.get_env("BEZGELOR_NO_CLIENT_DATA")
    on_exit(fn -> restore_env("BEZGELOR_NO_CLIENT_DATA", previous) end)
    System.delete_env("BEZGELOR_NO_CLIENT_DATA")
    write_extraction()

    refute DataDir.ground_truth?()

    {exclude, include} = DataDir.test_tags()
    assert :ground_truth in exclude
    assert include == []
  end

  test "cache_dir/0 sits beside the extracted data when it is used" do
    # The default is under test, so a BEZGELOR_COMPILED_DIR set for the run is set aside.
    previous = System.get_env("BEZGELOR_COMPILED_DIR")
    on_exit(fn -> restore_env("BEZGELOR_COMPILED_DIR", previous) end)
    System.delete_env("BEZGELOR_COMPILED_DIR")

    assert DataDir.cache_dir() == Application.app_dir(:bezgelor_data, "priv/compiled")

    Path.join(@tmp, "creatures.json") |> File.write!("[]")
    assert DataDir.cache_dir() == Path.join(@tmp, ".cache")
  end
end
