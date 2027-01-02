defmodule BezgelorData.JsonCache do
  @moduledoc """
  The parsed copies of the JSON data files, which load faster than the files themselves.

  A copy, `<name>.etf` in the compiled directory (`BezgelorData.DataDir.cache_dir/0`), starts with the SHA-256 of the
  file it was parsed from and is used only for a file with that digest. File times say nothing here: the checkouts of
  a machine and the releases of an instance share the directory, so a copy can be newer than a file and still come
  from another version of it, and a file can be copied with its old time.

  A copy is written whole or not at all, and one that cannot be read is made again. Where the directory is not
  writable the file is parsed at every start.

  What is parsed gets texts of its own (`strings: :copy`). Jason's default cuts them out of the file: one description of
  a creature then kept the 62 MB it came from in memory, and every read of its row weighed as much, so a zone that
  loaded cleaned its memory after nearly each. The parsed copies never had that.

  The largest tables have copies of their own, with a manifest and stricter rules (`BezgelorData.Compiler`).
  """

  alias BezgelorData.DataDir

  # What a copy starts with, before the digest. Another number when the copy of the same file would differ.
  @format "bezgelor json cache 1\n"

  @doc "The content of a JSON file, with atom keys: from its copy in `dir`, or parsed and copied there."
  @spec load(String.t(), String.t()) :: {:ok, term()} | {:error, term()}
  def load(json_path, dir \\ DataDir.cache_dir()) do
    copy = Path.join(dir, Path.basename(json_path, ".json") <> ".etf")

    with {:ok, json} <- File.read(json_path) do
      with :error <- read(copy, json),
           {:ok, data} <- Jason.decode(json, keys: :atoms, strings: :copy) do
        write(copy, encode(json, data))
        {:ok, data}
      end
    end
  end

  @doc "The bytes of the copy that holds `data` for the file content `json`."
  @spec encode(binary(), term()) :: binary()
  def encode(json, data),
    do: header(json) <> :erlang.term_to_binary(data, [:deterministic, :compressed])

  defp header(json), do: @format <> :crypto.hash(:sha256, json)

  defp read(copy, json) do
    header = header(json)
    size = byte_size(header)

    case File.read(copy) do
      {:ok, <<^header::binary-size(size), term::binary>>} -> {:ok, :erlang.binary_to_term(term)}
      _ -> :error
    end
  rescue
    ArgumentError -> :error
  end

  # Another server may read or write the same copy: it gets this one or the one before, never a part. A copy that
  # cannot be written is not needed.
  defp write(copy, content) do
    part = "#{copy}.#{System.pid()}-#{System.unique_integer([:positive])}.part"

    with :ok <- File.mkdir_p(Path.dirname(copy)),
         :ok <- File.write(part, content),
         :ok <- File.rename(part, copy) do
      :ok
    else
      _ -> File.rm(part)
    end
  end
end
