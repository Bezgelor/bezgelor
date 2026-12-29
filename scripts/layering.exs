# Which umbrella app calls which. An app may call its own modules and those of the apps it
# depends on (`in_umbrella: true` in its mix.exs, and their dependencies in turn); a call into
# any other app goes against the layering, such as bezgelor_protocol calling bezgelor_world,
# which depends on it. The calls that already do are listed in scripts/layering_baseline.txt,
# so the list can only shrink: a new one is reported, and a listed one that is gone must be
# taken off the list. A line may end with a note, "  # #727" for the pull request that brought
# the call in; --write keeps it. CI runs --check.
#
# Run from the repository root (it compiles every app first):
#
#   mix run --no-start scripts/layering.exs            # print the calls outside the rule (always exits 0)
#   mix run --no-start scripts/layering.exs --check    # exit 1 on a call not in the baseline, or a stale line
#   mix run --no-start scripts/layering.exs --write    # rewrite the baseline from what is compiled now
#
# What counts: every remote call compiled into a module (the `imports` chunk of its .beam
# file), from a module of one app to a module of another. Calls made with apply/3 or through
# a module held in a variable, and compile-time uses (structs, macros) are not seen.
#
# The rule and its baseline are the idea of Genesis Prime's import rule (Jim Daily), checked
# here over the compiled modules instead of the source.

defmodule Layering do
  @baseline Path.join(__DIR__, "layering_baseline.txt")

  def main(args) do
    apps = Mix.Project.apps_paths() || raise "run this from the repository root (the umbrella)"
    allowed = allowed(apps)
    owner = owners(Map.keys(apps))
    calls = calls(owner, allowed)

    case args do
      ["--write"] ->
        write(calls)
        IO.puts("#{length(calls)} calls written to #{Path.relative_to_cwd(@baseline)}")

      ["--check"] ->
        check(calls)

      [] ->
        report(calls)

      _ ->
        IO.puts(:stderr, "usage: mix run --no-start scripts/layering.exs [--check | --write]")
        System.halt(2)
    end
  end

  # For each app, itself and every app it depends on, directly or through another.
  defp allowed(apps) do
    direct =
      Map.new(apps, fn {app, path} ->
        deps = Mix.Project.in_project(app, path, fn _ -> Mix.Project.config()[:deps] || [] end)
        {app, for(dep <- deps, in_umbrella?(dep), do: elem(dep, 0))}
      end)

    Map.new(direct, fn {app, _} -> {app, closure([app], direct, MapSet.new())} end)
  end

  defp in_umbrella?(dep) when is_tuple(dep),
    do: dep |> Tuple.to_list() |> List.last() |> opts_in_umbrella?()

  defp opts_in_umbrella?(opts) when is_list(opts), do: Keyword.get(opts, :in_umbrella, false)
  defp opts_in_umbrella?(_), do: false

  defp closure([], _direct, seen), do: seen

  defp closure([app | rest], direct, seen) do
    if MapSet.member?(seen, app),
      do: closure(rest, direct, seen),
      else: closure(Map.get(direct, app, []) ++ rest, direct, MapSet.put(seen, app))
  end

  defp owners(apps) do
    Enum.each(apps, &Application.load/1)

    for app <- apps, module <- Application.spec(app, :modules) || [], into: %{} do
      {module, app}
    end
  end

  # {caller app, caller module, callee app, callee module}, sorted, one per pair of modules.
  defp calls(owner, allowed) do
    for {module, app} <- owner,
        callee <- callees(module),
        callee_app = Map.get(owner, callee),
        callee_app != nil,
        not MapSet.member?(allowed[app], callee_app),
        uniq: true do
      {app, module, callee_app, callee}
    end
    |> Enum.sort()
  end

  defp callees(module) do
    case :code.which(module) do
      path when is_list(path) ->
        {:ok, {_, [imports: imports]}} = :beam_lib.chunks(path, [:imports])
        imports |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

      _ ->
        raise "no .beam file for #{inspect(module)}: compile the umbrella first"
    end
  end

  defp line({app, module, callee_app, callee}),
    do: "#{app} #{inspect(module)} -> #{callee_app} #{inspect(callee)}"

  defp baseline, do: notes() |> Map.keys() |> MapSet.new()

  # The listed calls, each with its note ("" for none).
  defp notes do
    case File.read(@baseline) do
      {:ok, text} -> text
      {:error, :enoent} -> ""
    end
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Map.new(fn line ->
      case String.split(line, "  # ", parts: 2) do
        [call, note] -> {call, "  # " <> note}
        [call] -> {call, ""}
      end
    end)
  end

  defp write(calls) do
    header = """
    # Calls from one umbrella app into another it does not depend on, as compiled today.
    # Written by `mix run --no-start scripts/layering.exs --write`; checked by `--check`.
    # Take a line off when its call is gone; never add one to let a new call through
    # without saying why in the commit.
    """

    notes = notes()
    lines = Enum.map(calls, &line/1)

    File.write!(
      @baseline,
      header <> Enum.map_join(lines, "", &(&1 <> Map.get(notes, &1, "") <> "\n"))
    )
  end

  defp report(calls) do
    calls
    |> Enum.frequencies_by(fn {app, _, callee_app, _} -> {app, callee_app} end)
    |> Enum.sort()
    |> Enum.each(fn {{from, to}, n} -> IO.puts("#{from} -> #{to}: #{n} module pairs") end)

    known = baseline()
    new = Enum.reject(calls, &MapSet.member?(known, line(&1)))
    Enum.each(new, &IO.puts("warning: not in the baseline: " <> line(&1)))
    IO.puts("#{length(calls)} calls outside the layering, #{length(new)} of them new")
  end

  defp check(calls) do
    lines = MapSet.new(calls, &line/1)
    known = baseline()
    new = lines |> MapSet.difference(known) |> Enum.sort()
    stale = known |> MapSet.difference(lines) |> Enum.sort()

    Enum.each(new, &IO.puts("new call outside the layering: " <> &1))
    Enum.each(stale, &IO.puts("baseline line that no longer holds: " <> &1))

    if new == [] and stale == [] do
      IO.puts("layering: #{MapSet.size(lines)} known calls, none new")
    else
      IO.puts("""
      layering: #{length(new)} new, #{length(stale)} stale. Move a new call into an app the caller depends on
      (or pass the work in as a function or a message); after removing a call, run with --write.
      """)

      System.halt(1)
    end
  end
end

Layering.main(System.argv())
