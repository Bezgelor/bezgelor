defmodule BezgelorPortalWeb.ClientEventsTest do
  @moduledoc """
  What the pages ask of the browser's scripts exists there. An event a page pushes (`push_event/3`)
  needs a listener in `assets/js`, and a `phx-hook` needs its hook: without them the browser ignores
  the event or the element, and the page looks as if it had worked.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  @lib Path.expand("../../lib", __DIR__)
  @js Path.expand("../../assets/js", __DIR__)

  test "every event a page pushes has a listener" do
    js = scripts()
    pushed = pushed_events()

    # The scan reads the pages: this one is pushed by the audit log's export.
    assert "download" in Enum.map(pushed, &elem(&1, 0))

    unheard =
      for {event, where} <- pushed,
          not String.contains?(js, [~s("phx:#{event}"), ~s(handleEvent("#{event}")]),
          do: {event, where}

    assert unheard == []
  end

  test "every hook a page names is given to the LiveSocket" do
    [_, registered] = Regex.run(~r/hooks: \{([^}]*)\}/, File.read!(Path.join(@js, "app.js")))
    registered = String.split(registered, [",", " "], trim: true)

    named =
      for file <- sources(),
          [_, hook] <- Regex.scan(~r/phx-hook="([^."][^"]*)"/, File.read!(file)),
          uniq: true,
          do: hook

    assert "HolotableCopy" in named
    assert named -- registered == []
  end

  # {event name, file:line} of each push_event call. A name that is not a plain string is reported as
  # its code, so that it is seen here and not skipped.
  defp pushed_events do
    for file <- sources(),
        {:push_event, meta, args} when is_list(args) <-
          file |> File.read!() |> Code.string_to_quoted!() |> Macro.prewalker() do
      name = Enum.find(args, &is_binary/1) || Macro.to_string(args)
      {name, "#{Path.relative_to(file, @lib)}:#{meta[:line]}"}
    end
  end

  defp sources, do: Path.wildcard(Path.join(@lib, "**/*.ex"))

  defp scripts,
    do: Path.join(@js, "*.js") |> Path.wildcard() |> Enum.map_join("\n", &File.read!/1)
end
