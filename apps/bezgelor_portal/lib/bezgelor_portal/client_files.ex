defmodule BezgelorPortal.ClientFiles do
  @moduledoc """
  The folders, outside the repository, of the files the game client itself fetches from or sends to the
  website (#2071, #2072). Both live under the server's data folder, as the site pictures do
  (`BezgelorPortalWeb.SiteImages`): `$XDG_DATA_HOME/bezgelor` (default `~/.local/share/bezgelor`).

    * `banners/` : the store and welcome window banners, `banners/data.json` and the pictures in
      `banners/uploads/` (`BezgelorPortalWeb.StoreBannerController`);
    * `crash-reports/` : the client's crash and error reports (`BezgelorPortalWeb.Plugs.CrashReport`).
  """

  @typedoc "Sets a file's or folder's mode, as `File.chmod/2` does."
  @type chmod :: (Path.t(), non_neg_integer() -> :ok | {:error, term()})

  @doc "The server's data folder, `$XDG_DATA_HOME/bezgelor`."
  @spec data_dir() :: String.t()
  def data_dir do
    data_home = System.get_env("XDG_DATA_HOME") || Path.join(System.user_home!(), ".local/share")
    Path.join(data_home, "bezgelor")
  end

  @doc "The banners' folder."
  @spec banners_dir() :: String.t()
  def banners_dir, do: Path.join(data_dir(), "banners")

  @doc "The crash reports' folder."
  @spec crash_reports_dir() :: String.t()
  def crash_reports_dir, do: Path.join(data_dir(), "crash-reports")

  @doc """
  Write one crash report: `files` (`{name, content}`) into the new folder `dir` (`<hash>/<report>`) of `root`. Only the
  server's own account can open them, whatever the umask: the folders are 0700 and the files 0600, set before any
  content is written. When a mode cannot be set, nothing of the report stays and the reason comes back, with no
  content in it. `chmod` sets a mode, as `File.chmod/2` does.
  """
  @spec keep_crash_report(Path.t(), Path.t(), [{String.t(), binary()}], chmod()) :: :ok | {:error, term()}
  def keep_crash_report(root, dir, files, chmod \\ &File.chmod/2) do
    report = Path.join(root, dir)

    with :ok <- File.mkdir_p(Path.dirname(root)),
         :ok <- private_dir(root, chmod),
         :ok <- private_dir(Path.dirname(report), chmod),
         :ok <- private_dir(report, chmod),
         :ok <- private_files(report, files, chmod) do
      :ok
    else
      {:error, reason} ->
        File.rm_rf(report)
        {:error, reason}
    end
  end

  @doc "Make the crash reports' folder private (0700) if it is there: one made before this was the rule."
  @spec close_crash_reports(chmod()) :: :ok | {:error, term()}
  def close_crash_reports(chmod \\ &File.chmod/2) do
    if File.dir?(crash_reports_dir()), do: set_mode(crash_reports_dir(), 0o700, chmod), else: :ok
  end

  defp private_dir(path, chmod) do
    case File.mkdir(path) do
      made when made in [:ok, {:error, :eexist}] -> set_mode(path, 0o700, chmod)
      error -> error
    end
  end

  defp private_files(dir, files, chmod) do
    Enum.reduce_while(files, :ok, fn {name, content}, :ok ->
      path = Path.join(dir, name)

      with :ok <- File.write(path, "", [:exclusive]),
           :ok <- set_mode(path, 0o600, chmod),
           :ok <- File.write(path, content) do
        {:cont, :ok}
      else
        error -> {:halt, error}
      end
    end)
  end

  # Read back: a file system without modes accepts any.
  defp set_mode(path, mode, chmod) do
    with :ok <- chmod.(path, mode),
         {:ok, %{mode: set}} <- File.stat(path) do
      if Bitwise.band(set, 0o777) == mode, do: :ok, else: {:error, :mode_not_set}
    end
  end
end
