defmodule BezgelorData.Compiler do
  @moduledoc """
  The compiled game data: the large JSON tables, compiled to Erlang term format (ETF) so the server
  loads them faster.

  ## The contract

  The compiled files live in one directory (`compiled_dir/0`, see `BezgelorData.DataDir.cache_dir/0`),
  next to a `manifest.json` that records the SHA-256 of the source each file was compiled from. A file
  is used only when the manifest lists it. The source is the file the runtime resolves
  (`BezgelorData.DataDir.resolve/1`), so the manifest is what decides whether compiled data is
  current, never the mtimes (those do not survive a release). The smaller tables follow the same rule
  one file at a time (`BezgelorData.JsonCache`).

  `ensure!/2`, run by `BezgelorData.Store` at start, applies these rules:

    * every present source has a manifest entry with its digest and an ETF file: nothing to do;
    * otherwise (absent or stale) and the directory is writable: compile into it;
    * otherwise (absent or stale) and the directory is not writable: raise, naming the directory,
      what is wrong and the fix. A stale file is never used silently.

  The release build runs `mix bezgelor_data.compile` (`deploy/build-release.sh`), which writes the
  files into the app's `priv/compiled` from the committed sources, so a release ships them and the
  server only reads them. In development and tests the directory is the checkout's `priv/compiled`
  (or `extracted/.cache` beside extracted client data, or `BEZGELOR_COMPILED_DIR`), and the first start
  compiles into it.
  """

  require Logger

  alias BezgelorData.DataDir

  @manifest "manifest.json"
  @format 1

  # JSON source file, the key its table is read under, and the compiled file that holds it.
  @data_files [
    {"creatures.json", "creatures", "creatures.etf"},
    {"zones.json", "zones", "zones.etf"},
    {"spells.json", "spells", "spells.etf"},
    {"items.json", "items", "items.etf"},
    {"texts.json", "texts", "texts.etf"},
    {"npc_vendors.json", "npc_vendors", "npc_vendors.etf"}
  ]

  defmodule Error do
    @moduledoc "Raised when the compiled game data is missing or stale and cannot be (re)written."
    defexception [:message]
  end

  @typedoc "Maps a source file name (`creatures.json`) to its path, or `nil` when it is absent."
  @type source :: (String.t() -> String.t() | nil)

  @doc "The directory of the compiled files (`BezgelorData.DataDir.cache_dir/0`)."
  @spec compiled_dir() :: String.t()
  def compiled_dir, do: DataDir.cache_dir()

  @doc "The source a running server reads: extracted data when present, else the committed data."
  @spec runtime_source(String.t()) :: String.t() | nil
  def runtime_source(name), do: existing(DataDir.resolve(name))

  @doc "The committed data only (`priv/data`), which is what the release build compiles."
  @spec designed_source(String.t()) :: String.t() | nil
  def designed_source(name), do: existing(Path.join(DataDir.designed(), name))

  @doc """
  `:current` when every present source is compiled into `dir` with a matching digest, else
  `{:outdated, reasons}` where each reason is `{:absent | :stale, etf_file}`.
  """
  @spec status(String.t(), source()) :: :current | {:outdated, [{:absent | :stale, String.t()}]}
  def status(dir \\ compiled_dir(), source \\ &runtime_source/1) do
    manifest = read_manifest(dir)

    reasons =
      for {json, _key, etf} <- @data_files,
          path <- [source.(json)],
          path != nil,
          reason = problem(manifest, dir, etf, path),
          reason != nil,
          do: {reason, etf}

    if reasons == [], do: :current, else: {:outdated, reasons}
  end

  @doc """
  Makes sure the compiled data in `dir` is current, compiling into `dir` when it is absent or stale and
  `dir` is writable. Returns `:ok`, or raises `BezgelorData.Compiler.Error` when that cannot be done.
  """
  @spec ensure!(String.t(), source()) :: :ok
  def ensure!(dir \\ compiled_dir(), source \\ &runtime_source/1) do
    case status(dir, source) do
      :current ->
        Logger.debug("Compiled game data in #{dir} is current")
        :ok

      {:outdated, reasons} ->
        if writable?(dir) do
          Logger.info("Compiling game data into #{dir} (#{describe(reasons)})")
          build!(dir, source)
          :ok
        else
          raise Error, message: not_writable_message(dir, reasons)
        end
    end
  end

  @doc """
  Compiles every present source into `dir`, overwriting what is there, and writes the manifest last.
  Raises when a source cannot be read or decoded. Returns the compiled file names.
  """
  @spec build!(String.t(), source()) :: [String.t()]
  def build!(dir \\ compiled_dir(), source \\ &runtime_source/1) do
    File.mkdir_p!(dir)
    # Without a manifest nothing is current, so a build that dies half way is never used.
    File.rm(Path.join(dir, @manifest))

    entries =
      for {json, _key, etf} <- @data_files, path <- [source.(json)], path != nil do
        {etf, %{"source" => json, "sha256" => compile_file!(path, Path.join(dir, etf))}}
      end

    # No timestamp here: the same source must give the same bytes, so a release built twice from one
    # commit ships identical files, and the hot-load comparison (bezgelor-release) sees no change.
    manifest = %Jason.OrderedObject{
      values: [
        {"format", @format},
        {"files", %Jason.OrderedObject{values: Enum.sort(entries)}}
      ]
    }

    write_atomic!(Path.join(dir, @manifest), Jason.encode!(manifest, pretty: true))
    Enum.map(entries, &elem(&1, 0))
  end

  @doc """
  Whether files can be created in `dir` (created when missing). False on a read-only file system, a
  directory owned by someone else, or anything else that refuses a write.
  """
  @spec writable?(String.t()) :: boolean()
  def writable?(dir) do
    with :ok <- File.mkdir_p(dir) do
      probe = Path.join(dir, ".write-probe-#{System.unique_integer([:positive])}")

      case File.write(probe, "") do
        :ok ->
          File.rm(probe)
          true

        {:error, _} ->
          false
      end
    else
      _ -> false
    end
  end

  @doc """
  Loads one table from its compiled file when the manifest lists it, else from the JSON source. A
  compiled file that fails to read falls back to the JSON with a warning.
  """
  @spec load_data(String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def load_data(json_file, key) do
    dir = compiled_dir()
    etf_file = String.replace_suffix(json_file, ".json", ".etf")
    json_path = DataDir.resolve(json_file)

    if compiled?(dir, etf_file) do
      case load_etf(Path.join(dir, etf_file), key) do
        {:ok, data} ->
          {:ok, data}

        {:error, reason} ->
          Logger.warning(
            "Compiled #{etf_file} is unreadable (#{inspect(reason)}), reading #{json_file}"
          )

          load_json(json_path, key)
      end
    else
      load_json(json_path, key)
    end
  end

  @doc "Load data from an ETF file."
  @spec load_etf(String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def load_etf(etf_path, key) do
    with {:ok, content} <- File.read(etf_path),
         {:ok, data} <- safe_binary_to_term(content) do
      {:ok, Map.get(data, String.to_atom(key), [])}
    end
  end

  @doc "Load data from a JSON file. Its texts are copies, not parts of the file (`BezgelorData.JsonCache` says why)."
  @spec load_json(String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def load_json(json_path, key) do
    with {:ok, content} <- File.read(json_path),
         {:ok, data} <- Jason.decode(content, keys: :atoms, strings: :copy) do
      {:ok, Map.get(data, String.to_atom(key), [])}
    end
  end

  # Private

  defp problem(manifest, dir, etf, path) do
    entry = manifest && Map.get(manifest, etf)

    cond do
      entry == nil or not File.regular?(Path.join(dir, etf)) -> :absent
      Map.get(entry, "sha256") != digest_file(path) -> :stale
      true -> nil
    end
  end

  defp compiled?(dir, etf_file) do
    case read_manifest(dir) do
      %{^etf_file => _} -> File.regular?(Path.join(dir, etf_file))
      _ -> false
    end
  end

  # The manifest's "files" map, or nil when there is no manifest or it is not this format.
  defp read_manifest(dir) do
    with {:ok, content} <- File.read(Path.join(dir, @manifest)),
         {:ok, %{"format" => @format, "files" => files}} when is_map(files) <-
           Jason.decode(content) do
      files
    else
      _ -> nil
    end
  end

  # Reads the source once: the digest is of the bytes that were compiled.
  defp compile_file!(json_path, etf_path) do
    Logger.info("Compiling #{Path.basename(json_path)} -> #{Path.basename(etf_path)}")

    content =
      case File.read(json_path) do
        {:ok, content} ->
          content

        {:error, reason} ->
          raise Error, message: "cannot read #{json_path}: #{:file.format_error(reason)}"
      end

    data =
      case Jason.decode(content, keys: :atoms) do
        {:ok, data} ->
          data

        {:error, error} ->
          raise Error, message: "#{json_path} is not valid JSON: #{Exception.message(error)}"
      end

    # :deterministic sorts map keys when encoding. Without it, the order of a map with more than 32
    # keys (texts, creatures) is not the same in every VM, so equal data gave different bytes.
    write_atomic!(etf_path, :erlang.term_to_binary(data, [:deterministic, :compressed]))
    digest(content)
  end

  defp digest_file(path), do: path |> File.read!() |> digest()

  defp digest(content), do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  defp write_atomic!(path, content) do
    tmp = path <> ".tmp"
    File.write!(tmp, content)
    File.rename!(tmp, path)
  end

  defp existing(path) do
    if File.regular?(path), do: path
  end

  defp describe(reasons) do
    Enum.map_join(reasons, ", ", fn {reason, etf} -> "#{etf} #{reason}" end)
  end

  defp not_writable_message(dir, reasons) do
    """
    The compiled game data in #{dir} is out of date (#{describe(reasons)}), and #{dir} is not writable, \
    so the server cannot compile it.

    Fix: build the release with deploy/build-release.sh, which compiles the data into the release. \
    Or set BEZGELOR_COMPILED_DIR to a writable directory (on the server: /var/lib/bezgelor/<instance>/compiled), \
    then restart the service; the first start compiles into it.\
    """
  end

  defp safe_binary_to_term(binary) do
    {:ok, :erlang.binary_to_term(binary)}
  rescue
    ArgumentError -> {:error, :invalid_etf}
  end
end
