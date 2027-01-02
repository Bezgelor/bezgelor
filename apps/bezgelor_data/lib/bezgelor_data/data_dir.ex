defmodule BezgelorData.DataDir do
  @moduledoc """
  Where the data files live.

  Two sets of files are read at runtime:

    * **extracted** - tables pulled out of a WildStar client by the extractors
      (`tools/extract/README.md`). They are not part of this repository; each
      player runs the extractors on their own client. The directory is
      `config :bezgelor_data, :extracted_dir`, else `BEZGELOR_DATA_DIR`, else
      `$XDG_DATA_HOME/bezgelor/data` (`~/.local/share/bezgelor/data` when unset).
    * **designed** - the files committed to this repository for this server:
      hand-written design, derived rules, captures and archived third-party
      pages. The directory is the app's `priv/data`.

  `resolve/1` reads a file from the extracted directory when it is there, and
  from `priv/data` otherwise. The two sets of file names do not overlap
  (`DataDirTest` checks that against the data map), so the overlay is
  unambiguous. Set `BEZGELOR_NO_CLIENT_DATA=1` to treat the extracted data as
  absent (the test helpers use it).
  """

  require Logger

  @doc "The directory holding the extracted client tables (see the module doc)."
  @spec extracted() :: String.t()
  def extracted do
    Application.get_env(:bezgelor_data, :extracted_dir) ||
      System.get_env("BEZGELOR_DATA_DIR") ||
      Path.join([user_data_home(), "bezgelor", "data"])
  end

  @doc "The directory holding the data committed to this repository."
  @spec designed() :: String.t()
  def designed do
    Application.get_env(:bezgelor_data, :designed_dir) ||
      Application.app_dir(:bezgelor_data, "priv/data")
  end

  @doc """
  The path of `name` under the extracted directory when the file exists there,
  else its path under the designed directory. The result may not exist: readers
  keep their existing missing-file behaviour.
  """
  @spec resolve(String.t()) :: String.t()
  def resolve(name) do
    extracted_path = Path.join(extracted(), name)

    if File.exists?(extracted_path) do
      extracted_path
    else
      Path.join(designed(), name)
    end
  end

  # The fixed core of the extracted tables: Creature2 (creatures.json), Quest2
  # (quests.json) and Spell4 effects (Spell4Effects.json). If these resolve, the
  # client extraction ran; if they do not, no extracted table is expected to be
  # there. A larger set would only report a partial extraction as missing.
  @core_extracted ~w(creatures.json quests.json Spell4Effects.json)

  @doc """
  Whether the extracted client data is present (the fixed core above resolves).

  `BEZGELOR_NO_CLIENT_DATA=1` forces this to `false`, so a checkout that still
  has the data can run as a public one does.
  """
  @spec available?() :: boolean()
  def available? do
    not no_client_data_env?() and Enum.all?(@core_extracted, &File.exists?(resolve(&1)))
  end

  @doc "The fixed core files `available?/0` checks (documented choice)."
  @spec core_extracted() :: [String.t()]
  def core_extracted, do: @core_extracted

  # Extracted tables that the server reads and that an extraction made before the
  # extractor listed them lacks, each with what goes wrong without it. A missing one
  # does not stop the start (the rest of the data still serves), but it must not pass
  # unnoticed: the Store logs an error for each at start and the client-data tests fail.
  @required_extracted [
    {"PositionalRequirement.json",
     "prerequisite type 108 (positional cones) never meets Equal and always meets " <>
       "NotEqual, so abilities that ask where the caster stands (the Stalker's Impale " <>
       "from behind) misfire"}
  ]

  @doc "The required extracted table files (see `missing_required/0`)."
  @spec required_extracted() :: [String.t()]
  def required_extracted, do: Enum.map(@required_extracted, &elem(&1, 0))

  @doc """
  The required extracted tables (see `@required_extracted`) that do not resolve, as
  `{file, consequence}`, when the extracted client data is otherwise present
  (`available?/0`). Empty without client data: then nothing extracted is expected.
  """
  @spec missing_required() :: [{String.t(), String.t()}]
  def missing_required do
    if available?() do
      Enum.reject(@required_extracted, fn {file, _} -> File.exists?(resolve(file)) end)
    else
      []
    end
  end

  @doc "Logs one error per required extracted table that is missing (called at start)."
  @spec report_missing_required() :: :ok
  def report_missing_required do
    for {file, consequence} <- missing_required() do
      Logger.error(
        "[DataDir] #{file} is missing from #{extracted()}: #{consequence}. Extract it " <>
          "from your client (tools/extract/README.md; one table: " <>
          "tools/tbl_extractor/extract_game_data.py --only #{Path.rootname(file)}.tbl) " <>
          "and restart."
      )
    end

    :ok
  end

  # Extracted tables an older extractor worked out by another rule, each with one row that tells the two apart
  # ({key in the file, row ID, field, value of the present rule}) and what goes wrong with the old one. The server runs
  # with an old table, so the Store logs a warning for each at start. A change of a table's rule in
  # tools/tbl_extractor/extract_game_data.py that the server needs adds its row here.
  @old_attacks "attack table older than this build, creatures keep their usual attack: many families strike with a " <>
                 "swing their model cannot show"

  @dated_extracted [
    {"creature_auto_attacks.json", {"creature_auto_attacks", 227, "spell4Id", 6916}, @old_attacks},
    {"creature_display_attacks.json", {"creature_display_attacks", 21_480, "spell4Id", 6916}, @old_attacks}
  ]

  @doc """
  The extracted tables that are there but were made by an older extractor (see `@dated_extracted`), as
  `{file, consequence}`. Empty without client data; a table that is absent or unreadable is not listed.
  """
  @spec outdated_extracted() :: [{String.t(), String.t()}]
  def outdated_extracted do
    if available?(),
      do: for({file, row, consequence} <- @dated_extracted, outdated?(resolve(file), row), do: {file, consequence}),
      else: []
  end

  defp outdated?(path, {key, id, field, value}) do
    with {:ok, content} <- File.read(path),
         {:ok, %{^key => rows}} when is_list(rows) <- Jason.decode(content) do
      not Enum.any?(rows, &match?(%{"ID" => ^id, ^field => ^value}, &1))
    else
      _ -> false
    end
  end

  @doc "Logs one warning per extracted table that is older than this build (called at start)."
  @spec report_outdated_extracted() :: :ok
  def report_outdated_extracted do
    for {file, consequence} <- outdated_extracted() do
      Logger.warning(
        "[DataDir] #{file} in #{extracted()}: #{consequence}. Extract the tables from your client again " <>
          "(tools/extract/README.md) and restart."
      )
    end

    :ok
  end

  @doc """
  The directory of the generated ETF cache (`BezgelorData.Compiler`, `BezgelorData.JsonCache`). `BEZGELOR_COMPILED_DIR`
  names it outright; else it lives beside the extracted data when that is used, and in the app's
  `priv/compiled` otherwise (where the release build puts it).
  """
  @spec cache_dir() :: String.t()
  def cache_dir do
    case String.trim(System.get_env("BEZGELOR_COMPILED_DIR", "")) do
      "" -> default_cache_dir()
      dir -> dir
    end
  end

  defp default_cache_dir do
    if File.exists?(Path.join(extracted(), "creatures.json")) do
      Path.join(extracted(), ".cache")
    else
      Application.app_dir(:bezgelor_data, "priv/compiled")
    end
  end

  @doc "Whether the archived third-party pages (`priv/data/ground_truth`) are present."
  @spec ground_truth?() :: boolean()
  def ground_truth? do
    File.dir?(Path.join(designed(), "ground_truth"))
  end

  @doc "Whether the generated terrain height files are present (`BezgelorData.Terrain.dir/0`)."
  @spec terrain?() :: boolean()
  def terrain? do
    BezgelorData.Terrain.dir() |> Path.join("*.bzt") |> Path.wildcard() |> Enum.any?()
  end

  @doc "Whether the generated zone map files are present (`BezgelorData.ZoneMap`)."
  @spec zone_map?() :: boolean()
  def zone_map?, do: BezgelorData.ZoneMap.available?()

  @doc "Logs one clear error when the extracted data is missing (called at start)."
  @spec report_missing() :: :ok
  def report_missing do
    dir = extracted()

    Logger.error(
      "[DataDir] no extracted client data in #{dir}: the server starts with empty " <>
        "creatures, quests, spells and items. Extract your own client with the " <>
        "commands in tools/extract/README.md, writing to that directory (or set " <>
        "BEZGELOR_DATA_DIR)."
    )
  end

  @doc """
  ExUnit options for an app's `test_helper.exs`, as `{exclude, include}`.

    * when the extracted client data is absent, `include` is `[:no_client_data]`
      (and `exclude` gains `:test`): only the tests that say they need no client
      data run, with a loud notice. Set `REQUIRE_CLIENT_DATA=1` to fail instead of
      skipping (CI).
    * `exclude` names the tags whose data is absent: `:ground_truth` when the
      archived third-party pages are gone (the public repository does not ship
      them), `:terrain` when the terrain height files
      (`BezgelorData.Terrain.dir/0`, generated by
      `tools/terrain/extract_terrain.py`) are not there, and `:zone_map` when its
      zone files (`BezgelorData.ZoneMap`) are not.

  Both are empty when everything is present.
  """
  @spec test_tags() :: {[atom()], [atom()]}
  def test_tags do
    {client_data_exclude, client_data_include} = client_data_tags()
    {client_data_exclude ++ optional_exclude(), client_data_include}
  end

  defp client_data_tags do
    if available?() do
      report_required_for_tests(missing_required())
      {[], []}
    else
      if System.get_env("REQUIRE_CLIENT_DATA") in ["1", "true"] do
        raise "REQUIRE_CLIENT_DATA is set but no extracted client data is in #{extracted()} " <>
                "(extract one with the commands in tools/extract/README.md)"
      end

      IO.puts(
        :stderr,
        "\n*** No extracted client data in #{extracted()}: only the :no_client_data " <>
          "tests run, everything else is skipped. Provide it with BEZGELOR_DATA_DIR, " <>
          "extracted by the commands in tools/extract/. ***\n"
      )

      # Every test carries the implicit :test tag, so excluding it leaves nothing
      # and the include brings back only the modules that need no client data.
      {[:test], [:no_client_data]}
    end
  end

  defp report_required_for_tests([]), do: :ok

  defp report_required_for_tests(missing) do
    files = Enum.map_join(missing, ", ", &elem(&1, 0))

    if System.get_env("REQUIRE_CLIENT_DATA") in ["1", "true"] do
      raise "REQUIRE_CLIENT_DATA is set but the extraction in #{extracted()} lacks #{files} " <>
              "(extract it with the commands in tools/extract/README.md)"
    end

    IO.puts(
      :stderr,
      "\n*** The extraction in #{extracted()} lacks #{files}: the tests that read it fail. " <>
        "Extract it with the commands in tools/extract/. ***\n"
    )
  end

  defp optional_exclude do
    missing =
      [
        {ground_truth?(), :ground_truth, "priv/data/ground_truth"},
        {terrain?(), :terrain, "terrain heights in #{BezgelorData.Terrain.dir()}"},
        {zone_map?(), :zone_map, "zone maps in #{BezgelorData.Terrain.dir()}"}
      ]
      |> Enum.reject(&elem(&1, 0))

    if missing != [] do
      names = Enum.map_join(missing, ", ", &elem(&1, 2))
      tags = Enum.map_join(missing, ", ", &(":" <> Atom.to_string(elem(&1, 1))))

      IO.puts(
        :stderr,
        "\n*** Optional data is absent (#{names}): the #{tags} tests are skipped. ***\n"
      )
    end

    Enum.map(missing, &elem(&1, 1))
  end

  defp no_client_data_env? do
    System.get_env("BEZGELOR_NO_CLIENT_DATA") in ["1", "true", "yes"]
  end

  defp user_data_home do
    System.get_env("XDG_DATA_HOME") || Path.join(System.user_home!(), ".local/share")
  end
end
