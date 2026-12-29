defmodule BezgelorWorld.RetiredSettingsRuntimeConfigTest do
  @moduledoc """
  CREATURE_TICK_CULL and CREATURE_CHASE_TERRAIN were settings of the server until what they turned on became the
  rule. A server whose environment still has them starts as one without them, whatever they are set to.
  """
  use ExUnit.Case, async: false

  @config Path.expand("../../../config", __DIR__)
  @names ["CREATURE_TICK_CULL", "CREATURE_CHASE_TERRAIN"]

  setup do
    saved = Map.new(@names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      for {name, value} <- saved,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)

    Enum.each(@names, &System.delete_env/1)
  end

  # The world's settings as config.exs (read when a release is built) and runtime.exs (at its start) give them.
  defp settings do
    for file <- ["config.exs", "runtime.exs"] do
      @config
      |> Path.join(file)
      |> Config.Reader.read!(env: :dev, target: :host)
      |> Keyword.get(:bezgelor_world)
    end
  end

  for names <- [["CREATURE_TICK_CULL"], ["CREATURE_CHASE_TERRAIN"], @names],
      value <- ["on", "off", "maybe", ""] do
    test "a server that still sets #{Enum.join(names, " and ")} to #{inspect(value)} starts as one that does not" do
      without = settings()
      Enum.each(unquote(names), &System.put_env(&1, unquote(value)))

      # (a file that refused the value would raise here)
      assert settings() == without
    end
  end
end
