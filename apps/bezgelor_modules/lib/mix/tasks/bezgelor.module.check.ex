defmodule Mix.Tasks.Bezgelor.Module.Check do
  @shortdoc "Checks a server module before it ships"

  @moduledoc """
  Checks a compiled-in module (design 3.10):

      mix bezgelor.module.check xp_rates

    * **manifest**: the module declares id, name, version, hook API and summary, and the version and hook API are
      valid;
    * **hook API**: the server's hook API version satisfies the module's requirement;
    * **hooks**: every hook it declares exists, with the callback it needs (`filter/3`, `check/3`,
      `handle_event/3`);
    * **commands**: each chat command is one word with a line of help, and the module defines `command/3`;
    * **settings**: every entry has a known type and a default that passes its own bounds;
    * **migrations**: they apply in a scratch Postgres schema and roll back, which is then dropped;
    * **budgets**: each filter and check runs 2,000 times over every fixture payload of its hook
      (`Bezgelor.Hooks.Fixtures`), with default settings, and its p99 must be inside the hook's budget: 50 µs
      for warm hooks, 5 ms for cold ones (design 3.5). The module's own migrations run first, in its schema
      `mod_<id>`, as enabling it does, so a filter that reads its tables finds them.

  Exits with an error when a check fails. Needs the test or development database for the migration and for filters
  that read it.
  """

  use Mix.Task

  alias Bezgelor.Hooks.Fixtures
  alias Bezgelor.Module.Settings

  @types [:float, :integer, :boolean, :string]
  @cold [:instance_created, :progress_loaded, :player_death, :may_install_rune]
  @runs 2_000

  @impl true
  def run([name]) do
    Mix.Task.run("app.start")

    mod =
      Enum.find(Bezgelor.Modules.compiled(), fn m ->
        Bezgelor.Module.module?(m) and Atom.to_string(Bezgelor.Module.info(m).id) == name
      end) || Mix.raise("no compiled-in module #{name}: is it in config/modules.exs?")

    results = checks(mod)

    for {label, result} <- results do
      case result do
        :ok -> Mix.shell().info("ok      #{label}")
        {:error, why} -> Mix.shell().error("FAILED  #{label}: #{why}")
      end
    end

    failed = Enum.count(results, &match?({_, {:error, _}}, &1))
    if failed > 0, do: Mix.raise("#{failed} check(s) failed")
    Mix.shell().info("#{length(results)} checks passed")
  end

  def run(_), do: Mix.raise("usage: mix bezgelor.module.check <id>")

  @doc "The checks, `[{label, :ok | {:error, reason}}]`. Public so a module's own test can run them."
  def checks(mod) do
    [
      {"manifest", manifest(mod)},
      {"hook API", hook_api(mod)},
      {"hooks", hooks(mod)},
      {"commands", commands(mod)},
      {"settings", settings(mod)},
      {"migrations", migrations(mod)},
      {"filter budgets", budgets(mod)}
    ]
  end

  defp manifest(mod) do
    info = Bezgelor.Module.info(mod)

    cond do
      match?(:error, Version.parse(info.version)) ->
        {:error, "version #{inspect(info.version)} is not a version"}

      not match?({:ok, _}, Version.parse_requirement(info.hook_api)) ->
        {:error, "hook_api #{inspect(info.hook_api)} is not a requirement"}

      not is_atom(info.id) ->
        {:error, "id must be an atom"}

      true ->
        :ok
    end
  end

  defp hook_api(mod) do
    info = Bezgelor.Module.info(mod)

    with {:ok, _} <- Version.parse_requirement(info.hook_api),
         true <- Version.match?(Bezgelor.Hooks.api_version(), info.hook_api) do
      :ok
    else
      _ ->
        {:error,
         "needs hook API #{info.hook_api}, this server has #{Bezgelor.Hooks.api_version()}"}
    end
  end

  defp hooks(mod) do
    declared = mod.hooks()
    filters = Keyword.get(declared, :filter, [])
    checks = Keyword.get(declared, :check, [])
    events = Keyword.get(declared, :event, [])
    known = Fixtures.hooks()

    cond do
      bad = Enum.find(Keyword.keys(filters ++ checks) ++ events, &(&1 not in known)) ->
        {:error, "unknown hook #{inspect(bad)}"}

      bad = Enum.find(Keyword.keys(filters), &(&1 not in Fixtures.filters())) ->
        {:error, "#{inspect(bad)} is not a filter"}

      bad = Enum.find(Keyword.keys(checks), &(&1 not in Fixtures.checks())) ->
        {:error, "#{inspect(bad)} is not a check"}

      bad = Enum.find(events, &(&1 not in Fixtures.events())) ->
        {:error, "#{inspect(bad)} is not an event"}

      bad = Enum.find(filters ++ checks, fn {_, priority} -> not is_integer(priority) end) ->
        {:error, "priority of #{inspect(elem(bad, 0))} is not an integer"}

      filters != [] and not function_exported?(mod, :filter, 3) ->
        {:error, "declares filters but defines no filter/3"}

      checks != [] and not function_exported?(mod, :check, 3) ->
        {:error, "declares checks but defines no check/3"}

      events != [] and not function_exported?(mod, :handle_event, 3) ->
        {:error, "declares events but defines no handle_event/3"}

      true ->
        :ok
    end
  end

  defp commands(mod) do
    declared = if function_exported?(mod, :commands, 0), do: mod.commands(), else: []

    cond do
      bad = Enum.find(declared, &(not command?(&1))) ->
        {:error, "#{inspect(bad)} is not {word, help}, with a word of small letters"}

      declared != [] and not function_exported?(mod, :command, 3) ->
        {:error, "declares commands but defines no command/3"}

      true ->
        :ok
    end
  end

  defp command?({word, help}) when is_binary(word) and is_binary(help), do: word =~ ~r/^[a-z]+$/
  defp command?(_other), do: false

  defp settings(mod) do
    Enum.find_value(mod.settings(), :ok, fn {key, spec} ->
      with true <-
             Keyword.get(spec, :type) in @types || "#{key}: unknown type #{inspect(spec[:type])}",
           true <- Keyword.has_key?(spec, :default) || "#{key}: no default",
           {:ok, _} <- cast(spec) do
        nil
      else
        {:error, why} -> {:error, "#{key}: default #{why}"}
        why when is_binary(why) -> {:error, why}
      end
    end)
  end

  defp cast(spec), do: Settings.cast(spec, spec[:default])

  # The module's migrations directory: `{:ok, path}`, `{:ok, nil}` when it has none, `{:error, reason}` when
  # `migrations_path/0` raises (an app that is not loaded, say).
  defp migrations_dir(mod) do
    path = if function_exported?(mod, :migrations_path, 0), do: mod.migrations_path()
    {:ok, if(path && File.dir?(path), do: path)}
  rescue
    e -> {:error, "migrations_path: " <> Exception.message(e)}
  end

  defp migrations(mod) do
    case migrations_dir(mod) do
      {:ok, nil} -> :ok
      {:ok, path} -> migrations(mod, path)
      error -> error
    end
  end

  defp migrations(mod, path) do
    prefix = "mod_check_#{Bezgelor.Module.info(mod).id}"

    try do
      BezgelorDb.Modules.migrate(path, prefix)

      Ecto.Migrator.run(BezgelorDb.Repo, path, :down,
        all: true,
        prefix: prefix,
        log: false,
        migration_lock: false
      )

      :ok
    rescue
      e -> {:error, Exception.message(e)}
    after
      BezgelorDb.Repo.query!(~s(DROP SCHEMA IF EXISTS "#{prefix}" CASCADE))
    end
  end

  # A filter may read the module's own tables (`progress_loaded` does), so they are brought up to date first,
  # in the module's schema, as enabling the module does.
  defp budgets(mod) do
    with {:ok, path} when is_binary(path) <- migrations_dir(mod),
         do:
           BezgelorDb.Modules.migrate(
             path,
             Bezgelor.Modules.Migrate.prefix(Bezgelor.Module.info(mod).id)
           )

    settings = Settings.defaults(mod.settings())
    ctx = %{settings: settings}

    declared = mod.hooks()

    timed =
      for kind <- [:filter, :check],
          {hook, _} <- Keyword.get(declared, kind, []),
          do: {kind, hook}

    Enum.find_value(timed, :ok, fn {kind, hook} ->
      budget = if hook in @cold, do: 5_000, else: 50

      Enum.find_value(Fixtures.payloads(hook), fn payload ->
        case p99(mod, kind, hook, payload, ctx) do
          {:ok, micros} when micros <= budget ->
            nil

          {:ok, micros} ->
            {:error, "#{hook}: p99 #{Float.round(micros, 1)} µs, budget #{budget} µs"}

          {:error, why} ->
            {:error, "#{hook}: #{why}"}
        end
      end)
    end)
  end

  defp p99(mod, kind, hook, payload, ctx) do
    times =
      for _ <- 1..@runs do
        started = System.monotonic_time(:nanosecond)
        result = apply(mod, kind, [hook, payload, ctx])
        elapsed = System.monotonic_time(:nanosecond) - started

        unless answer?(kind, result, payload),
          do: raise(ArgumentError, "returned #{inspect(result)}, not #{expected(kind, payload)}")

        elapsed
      end

    {:ok, Enum.at(Enum.sort(times), trunc(@runs * 0.99)) / 1_000}
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp answer?(:filter, result, payload), do: is_struct(result, payload.__struct__)
  defp answer?(:check, :ok, _payload), do: true
  defp answer?(:check, {:deny, text}, _payload), do: is_binary(text)
  defp answer?(:check, _result, _payload), do: false

  defp expected(:filter, payload), do: "a #{inspect(payload.__struct__)}"
  defp expected(:check, _payload), do: ":ok or {:deny, text}"
end
