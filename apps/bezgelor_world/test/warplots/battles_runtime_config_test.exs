defmodule BezgelorWorld.Warplots.BattlesRuntimeConfigTest do
  @moduledoc """
  WARPLOT_BATTLES is a setting of the running server: config.exs is read when a release is built, so it is read in
  config/runtime.exs. Unset, the battles are as config.exs has them: closed.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  @config Path.expand("../../../../config", __DIR__)
  @name "WARPLOT_BATTLES"

  setup do
    saved = System.get_env(@name)

    on_exit(fn ->
      if saved, do: System.put_env(@name, saved), else: System.delete_env(@name)
    end)

    System.delete_env(@name)
  end

  defp setting(file, env \\ :dev) do
    @config
    |> Path.join(file)
    |> Config.Reader.read!(env: env, target: :host)
    |> get_in([:bezgelor_world, :warplot_battles])
  end

  test "unset, the battles stay closed" do
    assert setting("config.exs") == false
    assert setting("runtime.exs") == nil
  end

  test "on and off set it when the server starts" do
    System.put_env(@name, "on")
    assert setting("runtime.exs") == true

    System.put_env(@name, " OFF ")
    assert setting("runtime.exs") == false
  end

  test "a value that is not understood stops the start" do
    System.put_env(@name, "maybe")

    assert_raise RuntimeError, ~r/WARPLOT_BATTLES is not on or off/, fn ->
      setting("runtime.exs")
    end
  end
end
